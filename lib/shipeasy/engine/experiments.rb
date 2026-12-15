require_relative "rules"
require_relative "../sdk/sticky_store"

module Shipeasy
  class Engine
    # The experiments module's engine methods: universe assignment, the
    # experiment classify pipeline, exposures, experiment overrides, and the
    # /sdk/experiments blob. Mixed into Shipeasy::Engine by
    # `require "shipeasy/experiments"`. Builds on the shared Rules piece (the
    # flags blob + gate evaluator, for targeting / holdout gates) — never on
    # the flags module's public API.
    module ExperimentsMethods
      def override_experiment(name, group, params)
        @mutex.synchronize do
          @exp_overrides[name.to_s] = { group: group, params: params }
        end
        self
      end

      def clear_overrides
        @mutex.synchronize { @exp_overrides.clear }
        super
      end

      # Assign +user+ within +universe_name+. A universe is a mutual-exclusion
      # pool, so a unit lands in AT MOST ONE experiment; the returned
      # Eval::Assignment exposes the variant + resolved params and auto-logs a
      # single exposure when enrolled. An un-enrolled unit still resolves get()
      # to the universe defaults. Never raises. This is the sole experiment read
      # path — there is no get_experiment (a caller asks a universe, not an
      # experiment). Internal: the public surface is universe(name).assign(user).
      def assign_universe(universe_name, user)
        empty = Eval::Assignment.new(nil, nil, {})
        safe_run("assign_universe('#{universe_name}')", empty) do
          @telemetry.emit("experiment", universe_name)
          u = with_anon_id(user)
          flags_blob, exps_blob = @mutex.synchronize { [@flags_blob, @exps_blob] }

          universe = exps_blob&.dig("universes", universe_name.to_s)
          param_defaults = Eval.param_defaults_from_schema(
            universe && (universe["param_schema"] || universe[:param_schema])
          )
          not_enrolled = Eval::Assignment.new(nil, nil, param_defaults || {})
          next not_enrolled unless exps_blob

          # Candidate running experiments in this universe. Deterministic order:
          # pool-slice offset asc (slices are disjoint so <=1 matches under
          # pooling), then name. A universe-held-out or unallocated unit falls
          # through to the defaults-only handle.
          candidates = (exps_blob["experiments"] || {}).select do |_name, exp|
            exp["universe"] == universe_name.to_s && exp["status"] == "running"
          end.sort_by { |name, exp| [(exp["poolOffsetBp"] || 0), name] }

          landed = nil
          candidates.each do |name, exp|
            result = eval_experiment(name, exp, u, flags_blob, exps_blob)
            next unless result.in_experiment
            group = result.group
            # On-read exposure (spec step 7): defer the single exposure to the
            # first param read via the callback, instead of firing it here at
            # assign time.
            landed = Eval::Assignment.new(name, group, result.params || {}, lambda {
              post_exposure(u, name, group)
            })
            break
            # not enrolled: try the next candidate — under pooling only one slice
            # can match, so the loop lands on the winner (or falls through).
          end

          landed || not_enrolled
        end
      end

      # A reusable handle bound to one universe. +assign(user)+ picks the <=1
      # experiment the unit is pooled into and auto-logs a single exposure. See
      # assign_universe.
      def universe(name)
        UniverseHandle.new(self, name)
      end

      private

      def setup_module_state
        super
        @exps_blob     = nil
        @exps_etag     = nil
        @exp_overrides = {}
        # Auto-exposure dedup set: assign() logs a single exposure per
        # (unit, experiment, group) so repeated assigns in one process don't spam
        # /collect. Bounded — cleared when it grows past ~5000 keys.
        @exposure_seen = {}
      end

      def fetch_tasks
        tasks = super
        tasks += [:fetch_exps] if module_enabled?(:experiments)
        tasks
      end

      def load_blobs(flags, experiments)
        super
        @mutex.synchronize { @exps_blob = experiments }
      end

      # The experiments + universes half of the SSR bootstrap payload. Per-
      # experiment result carries the universe name; a top-level universes map
      # exposes each universe's param defaults so the client can resolve
      # universe(name).get() to a default even when the unit is not enrolled.
      def evaluate_experiments(user)
        return super unless module_enabled?(:experiments)

        flags_blob, exps_blob = @mutex.synchronize { [@flags_blob, @exps_blob] }
        experiments = {}
        universes = {}
        (exps_blob&.dig("experiments") || {}).each do |name, exp|
          uni_name = exp["universe"]
          unless universes.key?(uni_name)
            uni = exps_blob&.dig("universes", uni_name)
            universes[uni_name] = {
              "defaults" => Eval.param_defaults_from_schema(uni && (uni["param_schema"] || uni[:param_schema])) || {},
            }
          end
          r = eval_experiment(name, exp, user, flags_blob, exps_blob, emit_telemetry: false)
          experiments[name] = {
            "inExperiment" => r.in_experiment,
            "group" => r.in_experiment ? r.group : "control",
            "params" => r.in_experiment ? (r.params || {}) : {},
            "universe" => uni_name,
          }
        end
        [experiments, universes]
      end

      # Evaluate one experiment by name for +user+ — override -> full classify
      # pipeline (targeting -> universe holdout -> holdout gate -> sticky ->
      # allocation -> group), merging the universe defaults under the assigned
      # variant. Returns an Eval::ExperimentResult. Reused by assign_universe and
      # the SSR evaluate() bootstrap (keyed by experiment name). Emits the
      # per-experiment telemetry beacon exactly once (never on the override
      # short-circuit), unless +emit_telemetry+ is false (the batch evaluate()
      # path is not a per-experiment exposure). +user+ is expected pre-normalised
      # (with_anon_id).
      def eval_experiment(name, exp, user, flags_blob, exps_blob, emit_telemetry: true)
        key = name.to_s
        override = @mutex.synchronize { @exp_overrides[key] }
        if override
          universe = exps_blob&.dig("universes", exp && exp["universe"])
          param_defaults = Eval.param_defaults_from_schema(
            universe && (universe["param_schema"] || universe[:param_schema])
          )
          return Eval::ExperimentResult.new(
            in_experiment: true,
            group: override[:group],
            params: Eval.merge_params(param_defaults, override[:params]),
          )
        end

        signed_group = request_override("exps", key)
        if signed_group
          universe = exps_blob&.dig("universes", exp && exp["universe"])
          param_defaults = Eval.param_defaults_from_schema(
            universe && (universe["param_schema"] || universe[:param_schema])
          )
          variant = ((exp && exp["groups"]) || []).find { |g| g["name"] == signed_group }
          return Eval::ExperimentResult.new(
            in_experiment: true,
            group: signed_group,
            params: Eval.merge_params(param_defaults, variant && variant["params"]),
          )
        end

        @telemetry.emit("experiment", name) if emit_telemetry
        Eval.eval_experiment(
          exp, flags_blob, exps_blob, user,
          exp_name: key, sticky_store: @sticky_store,
        )
      end

      # POST a single exposure for an enrolled (user, experiment, group). Deduped
      # per process (bounded set) so repeated assign() calls in one server don't
      # spam /collect. Fire-and-forget; no-op in test mode. This is how
      # assign_universe auto-logs — the browser's auto-exposure parity for SSR.
      def post_exposure(user, experiment, group)
        return if @offline
        u = user.transform_keys(&:to_s)
        uid = u["user_id"] || u["anonymous_id"]
        dedup_key = "#{uid}:#{experiment}:#{group}"
        @mutex.synchronize do
          return if @exposure_seen.key?(dedup_key)
          @exposure_seen.clear if @exposure_seen.size > 5000
          @exposure_seen[dedup_key] = true
        end

        payload = JSON.generate({
          events: [{
            type: "exposure",
            experiment: experiment.to_s,
            group: group,
            user_id: uid.to_s,
            ts: (Time.now.to_f * 1000).to_i,
          }],
        })

        send_collect(payload, "exposure send")
      end

      def fetch_exps
        headers = { "X-SDK-Key" => @api_key }
        headers["If-None-Match"] = @exps_etag if @exps_etag
        res = http_get("/sdk/experiments", headers)
        return if res.code == "304"
        raise "GET /sdk/experiments returned #{res.code}" unless res.is_a?(Net::HTTPSuccess)
        etag = res["ETag"]
        blob = JSON.parse(res.body)
        @mutex.synchronize do
          @exps_etag = etag if etag
          @exps_blob = blob
        end
        nil
      end
    end
    include ExperimentsMethods

    # Returned by Engine#universe. Binds a universe name so callers can reuse
    # the handle: `engine.universe("checkout").assign(user)`.
    class UniverseHandle
      def initialize(engine, name)
        @engine = engine
        @name   = name
      end

      def assign(user)
        @engine.assign_universe(@name, user)
      end
    end
  end
end
