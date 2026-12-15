require_relative "rules"

module Shipeasy
  class Engine
    # The flags module's engine methods: feature flags (gates), dynamic
    # configs, kill switches and their local overrides. Mixed into
    # Shipeasy::Engine by `require "shipeasy/flags"`.
    module FlagsMethods
      # --- Local overrides -------------------------------------------------
      # An override wins over the fetched blob in the matching getter. Setters
      # are mutex-guarded so they're safe to call alongside background polling
      # on a live client.

      def override_flag(name, value)
        @mutex.synchronize { @flag_overrides[name.to_s] = (value ? true : false) }
        self
      end

      def override_config(name, value)
        @mutex.synchronize { @config_overrides[name.to_s] = value }
        self
      end

      def clear_overrides
        @mutex.synchronize do
          @flag_overrides.clear
          @config_overrides.clear
        end
        super
      end

      # Evaluate a flag and return why. Telemetry ("gate" beacon) is emitted
      # exactly once here (steps 2–5), never on the OVERRIDE short-circuit.
      def get_flag_detail(name, user)
        safe_run("get_flag_detail('#{name}')", FlagDetail.new(value: false, reason: REASON_CLIENT_NOT_READY)) do
          get_flag_detail_inner(name, user)
        end
      end

      def get_flag_detail_inner(name, user)
        key = name.to_s

        # 1. Override short-circuits before any telemetry (mirrors get_config).
        override = @mutex.synchronize { @flag_overrides[key] if @flag_overrides.key?(key) }
        return FlagDetail.new(value: override, reason: REASON_OVERRIDE) unless override.nil?

        # 1b. Signed request-scoped (DevTools cookie) override: below the
        #     programmatic override, above normal evaluation. Same short-circuit
        #     (no telemetry) as the programmatic path.
        signed = request_override("gates", key)
        return FlagDetail.new(value: signed, reason: REASON_OVERRIDE) unless signed.nil?

        @telemetry.emit("gate", name)

        flags_blob, gate = @mutex.synchronize { [@flags_blob, @flags_blob&.dig("gates", name)] }

        # 2. Not initialized — no blob fetched or loaded yet.
        return FlagDetail.new(value: false, reason: REASON_CLIENT_NOT_READY) if flags_blob.nil?

        # 3. Blob present but this gate isn't in it.
        return FlagDetail.new(value: false, reason: REASON_FLAG_NOT_FOUND) unless gate

        # 4. Gate present but disabled (or killswitched) — eval_gate would also
        #    return false here, but the reason is OFF, not a rollout DEFAULT.
        if Eval.enabled?(gate["killswitch"]) || !Eval.enabled?(gate["enabled"])
          return FlagDetail.new(value: false, reason: REASON_OFF)
        end

        # 5. Run the canonical evaluator; reason follows the boolean result.
        result = Eval.eval_gate(gate, with_anon_id(user))
        FlagDetail.new(value: result, reason: result ? REASON_RULE_MATCH : REASON_DEFAULT)
      end

      def get_flag(name, user, default: false)
        safe_run("get_flag('#{name}')", default) do
          detail = get_flag_detail(name, user)
          if detail.reason == REASON_CLIENT_NOT_READY || detail.reason == REASON_FLAG_NOT_FOUND
            default
          else
            detail.value
          end
        end
      end

      def get_config(name, decode = nil, default: nil)
        safe_run("get_config('#{name}')", default) do
          key = name.to_s
          has_override, override = @mutex.synchronize do
            [@config_overrides.key?(key), @config_overrides[key]]
          end
          unless has_override
            ov = request_overrides_map
            if ov && ov["configs"].key?(key)
              has_override = true
              override = ov["configs"][key]
            end
          end
          if has_override
            begin
              next(decode ? decode.call(override) : override)
            rescue => e
              Shipeasy::Logging.warn "[shipeasy] get_config('#{name}') decode failed: #{e.message}"
              next default
            end
          end

          @telemetry.emit("config", name)
          entry = @mutex.synchronize { @flags_blob&.dig("configs", name) }
          next default unless entry
          value = entry["value"]
          begin
            decode ? decode.call(value) : value
          rescue => e
            Shipeasy::Logging.warn "[shipeasy] get_config('#{name}') decode failed: #{e.message}"
            default
          end
        end
      end

      # Read a killswitch from the cached flags blob. Without +switch_key+,
      # returns true when the whole killswitch is killed. With +switch_key+,
      # returns true when that specific named per-key switch is on — and when
      # the key isn't configured on the killswitch, FALLS BACK to the top-level
      # value (so an unconfigured key behaves exactly like the no-key call).
      # Unknown killswitches return false. Not user-scoped.
      def get_killswitch(name, switch_key = nil)
        safe_run("get_killswitch('#{name}')", false) do
          if switch_key.nil?
            signed = request_override("gates", name.to_s)
            next signed unless signed.nil?
          end
          @telemetry.emit("ks", name)
          ks = @mutex.synchronize { @flags_blob&.dig("killswitches", name.to_s) }
          next false unless ks
          unless switch_key.nil?
            switches = ks["switches"] || {}
            key = switch_key.to_s
            next Eval.enabled?(switches[key]) if switches.key?(key)
            # key not configured → fall through to the top-level value
          end
          Eval.enabled?(ks["killed"])
        end
      end

      private

      def setup_module_state
        super
        # Statsig-style local overrides. Keyed by resource name; an override,
        # when present, short-circuits the corresponding getter. Usable on any
        # client (test or live) for deterministic tests / local development.
        @flag_overrides   = {}
        @config_overrides = {}
      end

      # The flags + configs half of the SSR bootstrap payload.
      def evaluate_flags(user)
        return super unless module_enabled?(:flags)

        flags_blob, flag_ov, config_ov = @mutex.synchronize do
          [@flags_blob, @flag_overrides.dup, @config_overrides.dup]
        end

        flags = {}
        (flags_blob&.dig("gates") || {}).each do |name, gate|
          flags[name] = flag_ov.key?(name) ? flag_ov[name] : Eval.eval_gate(gate, user)
        end

        configs = {}
        (flags_blob&.dig("configs") || {}).each do |name, entry|
          configs[name] = config_ov.key?(name) ? config_ov[name] : entry["value"]
        end
        [flags, configs]
      end
    end
    include FlagsMethods
  end
end
