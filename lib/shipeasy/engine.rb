require "net/http"
require "uri"
require "json"
require "thread"
require "cgi"
require_relative "logging"
require_relative "modules"
require_relative "sdk/version"
require_relative "sdk/env"
require_relative "sdk/telemetry"
require_relative "sdk/anon_id"
require_relative "sdk/assignment"
require_relative "sdk/see_event"
require_relative "sdk/internal_report"
require_relative "sdk/facade"

module Shipeasy
  # The heavyweight engine: owns the api key, HTTP transport, the background
  # poll timer, init/init_once and the shared /collect transport. Was
  # `Shipeasy::SDK::FlagsClient` before 2.0; renamed to a clean top-level
  # `Shipeasy::Engine` when the lightweight user-bound `Shipeasy::Client`
  # became the primary front door.
  #
  # This file is CORE only. Every feature method (get_flag, assign_universe,
  # track, see, i18n_script_tag, …) is mixed in by its module's entry file —
  # `require "shipeasy/flags"` adds the flag methods, and so on — so loading
  # core never loads a module's code. `require "shipeasy-sdk"` loads every
  # module, which composes the full Engine exactly as before 4.15.
  #
  # Modules hook into the lifecycle through the small `Hooks` chain below
  # (each override calls `super`): per-engine state, what to fetch, how to
  # load a snapshot, what clear_overrides clears, and the SSR bootstrap
  # payload. Core fetches nothing a configured module does not need.
  #
  # Most apps never construct an Engine directly — `Shipeasy.configure { … }`
  # builds and registers the one global engine for you. Construct one explicitly
  # only for advanced/serverless flows (multiple keys, offline snapshots).
  class Engine
    # Base cases of the module hook chain. Included FIRST, so each module's
    # mixin (included later) sits above it in the ancestors and reaches these
    # through `super`. Methods defined in the Engine class body itself are
    # deliberately NOT part of the chain (a class method would shadow every
    # mixin), which also keeps `allow_any_instance_of(Shipeasy::Engine)`
    # stubbing working for every public method.
    module Hooks
      # Drop every local override. Returns self. (Public.)
      def clear_overrides
        self
      end

      private

      # Per-engine state a module needs (called once from #initialize).
      def setup_module_state; end

      # Method names (Symbols) fetched by init / init_once / the poll, in
      # order. Each returns the server's poll interval (Integer) or nil.
      def fetch_tasks
        []
      end

      # Load a parsed snapshot ({ flags blob, experiments blob }).
      def load_blobs(_flags, _experiments); end

      # SSR bootstrap payload parts: [flags, configs] and [experiments, universes].
      def evaluate_flags(_user)
        [{}, {}]
      end

      def evaluate_experiments(_user)
        [{}, {}]
      end
    end
    include Hooks

    # Internal collaborators still live under Shipeasy::SDK; alias them so the
    # body below (and the module mixins, nested lexically in this class) can
    # refer to them unqualified.
    Eval      = Shipeasy::SDK::Eval # the namespace; the evaluator itself is loaded by flags/experiments
    Telemetry = Shipeasy::SDK::Telemetry
    AnonId    = Shipeasy::SDK::AnonId
    See       = Shipeasy::SDK::See

    DEFAULT_BASE_URL = "https://api.shipeasy.ai"
    # CDN origin serving the static loader scripts (/sdk/runtime.js,
    # /sdk/i18n/loader.js) — distinct from the edge API the blobs are fetched from.
    DEFAULT_CDN_BASE = "https://cdn.shipeasy.ai"

    # Flag evaluation with the reason the value was reached. :value is the
    # boolean result; :reason is one of the REASON_* constants below. Defined in
    # core (a return TYPE, not logic) so Shipeasy::Client can hand back the
    # "not ready" detail when the flags module is absent.
    FlagDetail = Struct.new(:value, :reason, keyword_init: true)

    # Reason constants for FlagDetail#reason / get_flag_detail.
    REASON_CLIENT_NOT_READY = "CLIENT_NOT_READY" # no blob fetched/loaded yet
    REASON_FLAG_NOT_FOUND   = "FLAG_NOT_FOUND"   # blob present, gate absent
    REASON_OFF              = "OFF"              # gate present but disabled/killed
    REASON_OVERRIDE         = "OVERRIDE"         # answered by a local override
    REASON_RULE_MATCH       = "RULE_MATCH"       # evaluated true
    REASON_DEFAULT          = "DEFAULT"          # evaluated false (rollout/rule)

    # The module names this engine started (see Shipeasy::Modules).
    attr_reader :modules

    # +modules+: the module names to start (Symbols, or the module constants).
    # nil (the default for a directly-constructed engine) starts every module
    # whose code is loaded — under `require "shipeasy-sdk"` that is all six,
    # i.e. the pre-4.15 behaviour. `Shipeasy.configure` passes the resolved
    # `c.modules` list.
    def initialize(api_key:, base_url: nil, env: "prod", is_network_enabled: nil, disable_telemetry: nil, telemetry_url: nil, test_mode: false, private_attributes: nil, sticky_store: nil, log_level: nil, disable_internal_error_reporting: false, clean_backtrace: true, dev_overrides: false, modules: nil)
      # SDK-wide diagnostic verbosity. Set the leveled logger from the passed
      # level (default :warn; unknown falls back to :warn). The logger is
      # module-scoped, so the last-built engine wins — mirrors the TS SDK,
      # where the last configure() sets the level.
      Shipeasy::Logging.set_level(log_level || Shipeasy::Logging::DEFAULT_LEVEL)
      @modules     = (modules.nil? ? Shipeasy::Modules.loaded_names : Shipeasy::Modules.resolve(modules)).freeze
      @api_key     = api_key
      @base_url    = (base_url || DEFAULT_BASE_URL).chomp("/")
      # Read-env tag. Used by telemetry below and stamped onto see() error
      # events so reports are attributable to an environment.
      @env         = env
      # Attribute names usable for targeting but stripped from every outbound
      # /collect payload (LD/Statsig privateAttributes). The server evaluates
      # locally so private attrs never leave for evaluation; the only egress is
      # track() and see(), where the listed keys are dropped from the props bag.
      @private_attributes = (private_attributes || []).map(&:to_s)
      # When true (default), see() error stacks are passed through the host
      # framework's own backtrace cleaner (errors module).
      @clean_backtrace = clean_backtrace != false
      # Pluggable sticky-bucketing store (doc 20 §2), read by the experiments
      # module. Absent ⇒ deterministic.
      @sticky_store = sticky_store
      # Test mode: no network, ever. init/init_once/track become no-ops and
      # evaluation answers come purely from local overrides. Built via the
      # Engine.for_testing factory; see clear_overrides / override_*.
      @test_mode   = test_mode
      # Environment-derived egress default. Both the master network switch and
      # usage telemetry default ON in production and OFF everywhere else, so an
      # app that embeds the SDK is quiet by default on a dev machine or in CI.
      # The production decision consults native env vars first (SHIPEASY_ENV /
      # RAILS_ENV / RACK_ENV / APP_ENV), then falls back to the configured `env`
      # tag. See sdk/env.rb.
      prod = Shipeasy::SDK::Env.is_production_env(env)
      @production = prod
      self.dev_overrides = dev_overrides
      # Master network gate. test_mode always forces the SDK fully offline;
      # otherwise honour an explicit is_network_enabled, else default to
      # prod-on. When @offline, every fetch / track / exposure / see() / poll /
      # telemetry send is a no-op — reads answer from overrides / in-code
      # defaults only.
      network_enabled = @test_mode ? false : (is_network_enabled.nil? ? prod : (is_network_enabled ? true : false))
      @offline = !network_enabled
      # Per-evaluation usage telemetry. Honour an explicit disable_telemetry,
      # else default to prod-on (off outside production). Forced off whenever
      # the master network switch is off. See telemetry.rb.
      telemetry_disabled = @offline || (disable_telemetry.nil? ? !prod : (disable_telemetry ? true : false))
      @telemetry = Telemetry.new(
        endpoint: telemetry_url || Telemetry::DEFAULT_TELEMETRY_URL,
        sdk_key: api_key,
        side: "server",
        env: env,
        disabled: telemetry_disabled,
      )
      @poll_interval = 30
      @mutex       = Mutex.new
      @timer       = nil
      @initialized = false
      # Self-monitoring channel: when safe_run swallows one of the SDK's OWN
      # internal errors, it also ships a see event to Shipeasy's own project
      # (a baked-in destination, distinct from the consumer's see() path) so
      # the SDK team can track SDK bugs across every app. Fire-and-forget,
      # never raises. On by default; forced off in test mode (no network) and
      # opt-out-able via disable_internal_error_reporting. Module-scoped, so
      # the last-built engine wins — mirrors set_level / the TS reference.
      Shipeasy::SDK::InternalReport.set_context(
        side: "server",
        sdk_version: Shipeasy::SDK::VERSION,
        enabled: !@offline && !disable_internal_error_reporting,
      )
      # Each loaded module's per-engine state (overrides, blobs, limiters).
      setup_module_state
      # Register as the default client backing the module-level Shipeasy::SDK
      # .see/.see_violation funcs (last constructed wins — the server-SDK
      # analog of TS's shipeasy({key}) configure call).
      Shipeasy::SDK.set_default_client(self)
    end

    # Build a no-network, immediately-usable client for tests. Telemetry is
    # disabled, init/init_once/track are no-ops (never fetch), and no api_key
    # is required. The client is immediately READY against an empty blob (so a
    # missing gate resolves FLAG_NOT_FOUND, not CLIENT_NOT_READY — parity with
    # the other SDKs). Seed it with override_flag / override_config /
    # override_experiment, then call the normal getters.
    def self.for_testing(env: "prod", modules: nil)
      client = new(
        api_key: "test",
        env: env,
        disable_telemetry: true,
        test_mode: true,
        modules: modules,
      )
      client.send(:load_snapshot, {}, {})
      client
    end

    # Build an offline client from a JSON snapshot file. The file holds the
    # raw response bodies of the two SDK endpoints under "flags" and
    # "experiments" keys:
    #
    #   { "flags": <body of /sdk/flags>, "experiments": <body of /sdk/experiments> }
    #
    # The returned client does ZERO network (reuses test_mode plumbing:
    # init/init_once/track are no-ops, telemetry off) but, unlike a bare
    # for_testing client, runs the REAL evaluator against the loaded blobs.
    # Local overrides still apply on top. Handy for CI, air-gapped runs, and
    # reproducing a production decision from a captured blob.
    def self.from_file(path, env: "prod", modules: nil)
      data = JSON.parse(File.read(path))
      from_snapshot(flags: data["flags"], experiments: data["experiments"], env: env, modules: modules)
    end

    # Build an offline client directly from already-parsed blobs (same shape
    # as the /sdk/flags and /sdk/experiments response bodies). See from_file.
    def self.from_snapshot(flags: nil, experiments: nil, env: "prod", modules: nil)
      client = for_testing(env: env, modules: modules)
      client.send(:load_snapshot, flags, experiments)
      client
    end

    # True when +name+ (a module name or constant) was started on this engine.
    def module_enabled?(name)
      name = Shipeasy::Modules.name_of(name)
      !name.nil? && @modules.include?(name)
    end

    # Fetch what the configured modules need, then start the background poll.
    # With nothing to fetch (e.g. only errors/events configured) this marks the
    # engine ready and starts no thread.
    def init
      return if @offline
      if fetch_tasks.empty?
        @initialized = true
        return
      end
      fetch_all
      @initialized = true
      start_poll
    end

    def init_once
      return if @offline
      return if @initialized
      fetch_all
      @initialized = true
    end

    # Opt-in `dev_overrides` (default false): also honour the UNSIGNED
    # `se_ov_dev` cookie the browser SDK writes from `?se_gate_x=true` URL
    # params. Honoured only on a non-production process (test mode counts as
    # non-production); on in production it is ignored with ONE warning.
    def dev_overrides=(value)
      @dev_overrides = value ? true : false
      if @dev_overrides && @production && !@test_mode && !@dev_overrides_warned
        @dev_overrides_warned = true
        Shipeasy::Logging.warn "[shipeasy] dev_overrides is enabled in a production process — ignored"
      end
      value
    end

    def dev_overrides_active?
      @dev_overrides && (@test_mode || !@production) ? true : false
    end

    def destroy
      @timer&.kill
      @timer = nil
    end

    # Public hook for the bound Shipeasy::Client: normalise an attribute hash
    # and apply the request-scoped anonymous_id merge ONCE, at Client
    # construction, exactly as every per-call getter does internally.
    def bind_attributes(user)
      with_anon_id(user)
    end

    # Return the devtools overlay <script> tag. se-devtools.js is a hosted,
    # self-executing bundle — nothing to install — that reads its project and
    # public client key off the tag. The overlay opens with Shift+Alt+S or on
    # any page loaded with `?se=1`.
    #
    # Every argument is OPTIONAL and falls back to `Shipeasy.configure`:
    # `project_id` to `config.project_id`, `client_key:` to
    # `config.public_key`, `base_url:` to `config.cdn_base_url`. `defer:`
    # (default true) keeps the overlay off the critical rendering path — the
    # overlay is a developer tool, never needed for first paint.
    def devtools_script_tag(project_id = nil, client_key: nil, base_url: nil, defer: true)
      base = cdn_base(base_url || Shipeasy.config.cdn_base_url)
      pid  = project_id || Shipeasy.config.project_id
      key  = client_key || Shipeasy.config.public_key
      warn_missing("devtools_script_tag", "project_id", pid)
      warn_missing("devtools_script_tag", "public_key", key)
      attrs = [attr("data-project-id", pid), attr("data-client-api-key", key)]
      attrs << "defer" if defer
      html %(<script src="#{CGI.escapeHTML("#{base}/se-devtools.js")}" #{attrs.join(' ')}></script>)
    end

    private

    # Last-resort guard that makes a public RUNTIME method (get_flag /
    # get_config / assign_universe / get_killswitch / track) unable to raise
    # into product code, even if an internal invariant is
    # violated. Runs the block; on any StandardError it logs at :error and
    # returns +fallback+ (the method's documented safe default). +label+ names
    # the method for the log line.
    def safe_run(label, fallback)
      yield
    rescue StandardError => e
      Shipeasy::Logging.error "[shipeasy] #{label} failed — returning safe default: #{e.message}"
      # A caught error here is by definition "on our end" — an internal SDK
      # failure, not the caller's — so in addition to logging locally it is
      # reported to Shipeasy's own project via the self-monitoring channel
      # (fire-and-forget, never raises). The label's stable stem (e.g.
      # "get_flag" from "get_flag('new_checkout')") is the issue subject, so
      # occurrences of the same bug dedupe regardless of the resource name.
      Shipeasy::SDK::InternalReport.report(internal_subject(label), e)
      fallback
    end

    # The stable subject for an internal-error report: strip the variable
    # "('resource')" argument off a safe_run label so the fingerprint carries
    # no variable data and identical bugs dedupe into one issue.
    def internal_subject(label)
      label.to_s.sub(/\(.*\)\z/, "")
    end

    # Drop caller-marked private attributes from an outbound props bag. Handles
    # both string and symbol keys against the stringified private list.
    def strip_private(props)
      return props if props.nil? || props.empty? || @private_attributes.empty?
      props.reject { |k, _| @private_attributes.include?(k.to_s) }
    end

    # Load a parsed snapshot into the local blobs and mark the client ready,
    # without any network. Used by from_snapshot / from_file on a test_mode
    # client so the real evaluator runs against captured data.
    def load_snapshot(flags, experiments)
      load_blobs(flags, experiments)
      @initialized = true
      self
    end

    # Normalise the user hash to string keys and, when the caller passed no
    # explicit unit, default anonymous_id to the request's __se_anon_id (set by
    # RackMiddleware). Lets `get_flag("x", {})` bucket anonymous traffic with
    # zero per-call wiring. A caller-supplied user_id/anonymous_id always wins.
    def with_anon_id(user)
      u = user.transform_keys(&:to_s)
      has_unit = !blank?(u["user_id"]) || !blank?(u["anonymous_id"])
      unless has_unit
        anon = AnonId.current
        u["anonymous_id"] = anon if anon
      end
      u
    end

    def blank?(v)
      v.nil? || v == ""
    end

    def cdn_base(override)
      (override && !override.empty? ? override : DEFAULT_CDN_BASE).chomp("/")
    end

    def attr(name, value)
      %(#{name}="#{CGI.escapeHTML(value.to_s)}")
    end

    # Mark a tag we built ourselves (every interpolated value is already
    # HTML-escaped) as safe, so `<%= Shipeasy.i18n_script_tag %>` renders the
    # markup instead of escaping it — no `.html_safe` at the callsite. Plain
    # String outside Rails, where nothing defines html_safe.
    def html(tag)
      tag.respond_to?(:html_safe) ? tag.html_safe : tag
    end

    # The i18n profile a tag should carry: an explicit argument wins, then the
    # configured profile, then the platform default.
    def resolved_profile(profile)
      p = profile || Shipeasy.config.profile
      p.nil? || p.to_s.empty? ? "en:prod" : p
    end

    # A tag built with no key/id is not an error — it renders, and the browser
    # bundle reports what it needs — but it is never what the caller wanted.
    # Logged once per (helper, setting): a tag helper runs on every render, and
    # one misconfiguration must not fill the log with a line per request.
    def warn_missing(fn_name, setting, value)
      return unless value.nil? || value.to_s.empty?

      @warned_missing ||= {}
      return if @warned_missing["#{fn_name}.#{setting}"]

      @warned_missing["#{fn_name}.#{setting}"] = true
      Shipeasy::Logging.warn "[shipeasy] #{fn_name}: no #{setting} — set c.#{setting} " \
                             "in Shipeasy.configure (or pass it explicitly); the tag " \
                             "will render without it"
    end

    # Serialize the server-identified user's traits for the SSR bootstrap tag's
    # data-user attribute: the request user minus `anonymous_id`, dropping
    # nil values only (empty strings and other present values are kept, to
    # match the cross-SDK contract). Returns a stable-keyed JSON object, or nil when nothing
    # identified remains (a purely anonymous request) so data-user is omitted.
    # The browser SDK adopts this identity on first paint, killing the
    # anon->identified flip. See experiment-platform/18-identity-bucketing.md.
    def identity_attrs(user)
      return nil unless user.is_a?(Hash)

      traits = {}
      user.each do |k, v|
        next if k.to_s == "anonymous_id"
        next if v.nil?

        traits[k.to_s] = v
      end
      return nil if traits.empty?

      JSON.generate(traits.sort.to_h)
    end

    def start_poll
      @timer = Thread.new do
        loop do
          sleep(@poll_interval)
          begin
            fetch_all
          rescue => e
            Shipeasy::Logging.error "[shipeasy] background poll failed: #{e.message}"
          end
        end
      end
      @timer.abort_on_exception = false
    end

    # Run every module's fetch task concurrently (all but the last on their own
    # thread) and adopt the poll interval the server returned.
    def fetch_all
      tasks = fetch_tasks
      return if tasks.empty?

      threads = tasks[0...-1].map { |task| Thread.new { send(task) } }
      last = send(tasks.last)
      results = threads.map(&:value) + [last]
      interval = results.find { |r| r.is_a?(Integer) }
      if interval && interval != @poll_interval
        @poll_interval = interval
      end
    end

    # Fire-and-forget POST of one /collect payload — the shared event
    # transport for track, exposures and see(). +what+ names the send in the
    # warning when it fails. Never raises.
    def send_collect(payload, what)
      Thread.new do
        post("/collect", payload)
      rescue => e
        Shipeasy::Logging.warn "[shipeasy] #{what} failed: #{e.message}"
      end
      nil
    end

    def http_get(path, headers = {})
      uri  = URI.parse("#{@base_url}#{path}")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl     = (uri.scheme == "https")
      http.open_timeout = 5
      http.read_timeout = 10
      http.get(uri.request_uri, headers)
    end

    def post(path, body)
      uri  = URI.parse("#{@base_url}#{path}")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl      = (uri.scheme == "https")
      http.open_timeout = 5
      http.read_timeout = 10
      http.post(uri.request_uri, body, { "X-SDK-Key" => @api_key, "Content-Type" => "text/plain" })
    end
  end
end
