# Single configuration object for the Shipeasy gem.
#
# Covers both subsystems:
#   - SDK / experimentation (api_key, base_url) — drives Engine
#   - i18n / string manager (public_key, profile, cdn_base_url, ...) — drives
#     the Rails view helpers and label fetcher
#
# Usage:
#
#   Shipeasy.configure do |c|
#     c.api_key    = ENV["SHIPEASY_SERVER_KEY"]
#     c.public_key = ENV["SHIPEASY_CLIENT_KEY"]
#     c.profile    = "default"
#   end
#
# Anything not set falls back to the defaults below. The same Shipeasy.config
# is read by Engine and the Rails helpers, so there is one place to
# point environment variables at.

module Shipeasy
  class Configuration
    # ---- experimentation / SDK ----
    attr_accessor :api_key, :base_url

    # Advanced `configure` options — threaded into the global Engine `configure`
    # builds, so callers never construct an Engine themselves:
    #   - env (default "prod"): deployment tag on see() events + usage telemetry.
    #   - is_network_enabled (default: environment-derived): master switch for ALL
    #     outbound requests (flag/experiment/config fetch, track, exposure logging,
    #     see() reports, AND telemetry). Defaults ON in production and OFF in every
    #     other environment, so a dev machine / CI run stays fully offline unless
    #     you opt in. Explicit true/false always overrides. "Production" is decided
    #     from SHIPEASY_ENV / RAILS_ENV / RACK_ENV / APP_ENV, then the `env` tag
    #     (see sdk/env.rb). When off, reads answer from overrides / in-code
    #     defaults and nothing is sent.
    #   - disable_telemetry (default: environment-derived — off in prod, i.e.
    #     telemetry ON in prod / OFF outside prod): opt out of per-eval usage
    #     telemetry. Explicit true/false overrides; forced off when the network is
    #     disabled.
    #   - telemetry_url: override the telemetry endpoint (rarely needed).
    #   - private_attributes: attribute keys stripped from every outbound event
    #     before it leaves the process (they still drive targeting locally).
    #   - sticky_store: pin a user's experiment group across re-buckets.
    #   - disable_internal_error_reporting (default false): opt out of the
    #     SDK's self-monitoring channel. When the SDK's last-resort guard
    #     swallows one of its OWN internal errors it normally ships a structured
    #     see event to Shipeasy's own project (NOT yours) so the SDK team can
    #     track SDK bugs; set true to disable that entirely.
    #   - clean_backtrace (default true): pass see() error backtraces through the
    #     host framework's own backtrace cleaner so reports carry only your
    #     application frames (gem/framework noise stripped). We do not invent the
    #     filtering rules — this leverages `Rails.backtrace_cleaner` and is a
    #     no-op outside Rails. Set false to always report the raw backtrace.
    attr_accessor :env, :is_network_enabled, :disable_telemetry, :telemetry_url,
                  :private_attributes, :sticky_store,
                  :disable_internal_error_reporting, :clean_backtrace

    # Opt-in (default false), dev only: also honour the unsigned `se_ov_dev`
    # cookie so `?se_gate_x=true` URL params reach server reads without DevTools
    # sign-in. Ignored (with one warning) in a production process.
    attr_accessor :dev_overrides

    # SDK-wide diagnostic verbosity for the leveled logger (Shipeasy::Logging).
    # One of :silent, :error, :warn (default), :info, :debug (strings accepted
    # and downcased; unknown falls back to :warn). Controls the stderr output of
    # every caught-error diagnostic the SDK emits — the public runtime reads
    # (get_flag/get_config/…) never raise, so this only tunes how loud they are
    # about a recovered failure. Threaded into the global Engine by configure.
    attr_accessor :log_level

    # Fetch lifecycle for the global engine `configure` builds:
    #   - init (default true): fire a one-shot fetch fire-and-forget so the first
    #     `Shipeasy::Client.new(user).get_flag(...)` resolves against real rules
    #     (ideal for serverless / short-lived processes).
    #   - poll (default false): start the background poll (initial fetch +
    #     periodic refresh) for a long-running server, so flags stay fresh
    #     without a redeploy. Configuration owns the lifecycle — you never call
    #     `engine.init` yourself.
    attr_accessor :init, :poll

    # The modules this process starts — the explicit list that makes the SDK
    # modular (see Shipeasy::Modules). Each entry is a module constant
    # (Shipeasy::Flags, Shipeasy::Experiments, Shipeasy::Events,
    # Shipeasy::Errors, Shipeasy::I18n, Shipeasy::BugReports) or its Symbol
    # name (:flags). Only listed modules fetch, poll and answer; a call into an
    # unlisted one warns once and returns its default.
    #
    #   require "shipeasy/core"
    #   require "shipeasy/flags"
    #   Shipeasy.configure do |c|
    #     c.api_key = ENV["SHIPEASY_SERVER_KEY"]
    #     c.modules = [Shipeasy::Flags]
    #   end
    #
    # nil (default): every module under `require "shipeasy-sdk"` (the barrel —
    # unchanged behaviour), none under `require "shipeasy/core"`.
    attr_accessor :modules

    # Optional transform from YOUR user object (any shape) to the Shipeasy
    # attribute hash every flag/experiment evaluation uses. A callable
    # (lambda/proc or anything responding to #call). Default = identity (the
    # user object is assumed to already BE the attribute hash). Runs once, in
    # the Shipeasy::Client constructor.
    #
    #   Shipeasy.configure do |c|
    #     c.api_key    = ENV["SHIPEASY_SERVER_KEY"]
    #     c.attributes = ->(u) { { "user_id" => u.id, "plan" => u.plan } }
    #   end
    attr_accessor :attributes

    # ---- i18n / string manager ----
    attr_accessor :public_key, :profile,
                  :cdn_base_url, :loader_url,
                  :label_file_cache_ttl, :http_timeout

    # Your Shipeasy project id (`proj_…`). Read by the SSR tag helpers — the
    # devtools overlay tag needs it to know which project it is wired to — so
    # setting it here is what makes `Shipeasy.devtools_script_tag` an
    # argument-free call.
    attr_accessor :project_id

    # When true, `i18n_t` renders the translation KEY verbatim instead of
    # resolving its value, so tests/snapshots assert against stable data instead
    # of copy that changes when a translation is edited. nil (default) ⇒
    # env-derived: on when the native env is "test" (RAILS_ENV / RACK_ENV /
    # SHIPEASY_ENV / APP_ENV), off otherwise. Set true/false to override.
    attr_accessor :render_keys_only

    # Rails only: when true (default) and `public_key` is set, the Railtie puts
    # the published strings in front of the app's `I18n.backend`, so `t`,
    # `I18n.t`, model/attribute names and validation messages read Shipeasy
    # first and fall through to `config/locales/*.yml`. Set false to leave
    # Rails' I18n alone.
    attr_accessor :i18n_backend

    def initialize
      @base_url             = "https://api.shipeasy.ai"
      @attributes           = nil
      @init                 = true
      @poll                 = false
      @env                  = "prod"
      # nil ⇒ environment-derived default (see Engine / sdk/env.rb). An explicit
      # true/false set in the configure block always overrides.
      @is_network_enabled   = nil
      @disable_telemetry    = nil
      @disable_internal_error_reporting = false
      @clean_backtrace      = true
      @dev_overrides        = false
      @telemetry_url        = nil
      @private_attributes   = nil
      @sticky_store         = nil
      @log_level            = :warn
      @modules              = nil

      @project_id           = nil
      @profile              = "default"
      # The single CDN host the worker actually serves i18n from. The historical
      # `cdn.i18n.shipeasy.ai` manifest host was never wired up.
      @cdn_base_url         = "https://cdn.shipeasy.ai"
      @loader_url           = "https://cdn.shipeasy.ai/sdk/i18n/loader.js"
      @label_file_cache_ttl = 3600
      @http_timeout         = 1
      # nil ⇒ env-derived (on under RAILS_ENV/…=="test"); true/false overrides.
      @render_keys_only     = nil
      @i18n_backend         = true
    end

    # Resolve the effective render_keys_only decision: an explicit true/false set
    # in the configure block wins; otherwise default to env==test.
    def render_keys_only?
      return @render_keys_only unless @render_keys_only.nil?

      Shipeasy::SDK::Env.is_test_env
    end
  end

  class << self
    def config
      @config ||= Configuration.new
    end

    # Configure the gem once at boot. In addition to populating the shared
    # Configuration, this builds and registers the ONE global Shipeasy::Engine
    # (first-config-wins) from the api_key/base_url and kicks off its one-shot
    # fetch (fire-and-forget) so `Shipeasy::Client.new(user).get_flag(...)`
    # resolves against real rules with no explicit init call.
    #
    #   Shipeasy.configure do |c|
    #     c.api_key    = ENV["SHIPEASY_SERVER_KEY"]
    #     c.attributes = ->(u) { { "user_id" => u.id, "plan" => u.plan } }
    #   end
    #
    #   Shipeasy::Client.new(current_user).get_flag("new_checkout")
    #
    # Long-running servers that also want the background poll can call
    # `Shipeasy.engine.init` after configure.
    def configure
      yield config
      register_engine!(config) if config.api_key
      config
    end

    # The resolved attributes transform (callable). Default = identity, so a
    # user object that is already the attribute hash is used verbatim.
    def attributes_transform
      transform = config.attributes
      if transform.nil?
        ->(user) { user }
      elsif transform.respond_to?(:call)
        transform
      else
        raise Error, "Shipeasy.configure { |c| c.attributes = … } must be a callable (e.g. a lambda)"
      end
    end

    # The single global engine registered by configure, or nil if configure has
    # not run (or ran without an api_key). Shipeasy::Client reads this.
    def engine
      pid = Process.pid
      if @engine && @engine_pid != pid
        # Post-fork: the parent's poll thread didn't survive. Rebuild lazily
        # from the stored config in this child process.
        @engine = nil
        register_engine!(config) if config.api_key
      end
      @engine
    end

    # Build + register the one global engine (first-config-wins). Kicks off the
    # configured fetch lifecycle (one-shot by default; the background poll when
    # `c.poll = true`) fire-and-forget. Idempotent within a process.
    def register_engine!(cfg)
      return @engine if @engine && @engine_pid == Process.pid
      @engine_pid = Process.pid
      engine = Engine.new(
        api_key:            cfg.api_key,
        base_url:           cfg.base_url,
        env:                cfg.env,
        is_network_enabled: cfg.is_network_enabled,
        disable_telemetry:  cfg.disable_telemetry,
        telemetry_url:      cfg.telemetry_url,
        private_attributes: cfg.private_attributes,
        sticky_store:       cfg.sticky_store,
        log_level:          cfg.log_level,
        disable_internal_error_reporting: cfg.disable_internal_error_reporting,
        clean_backtrace:    cfg.clean_backtrace,
        dev_overrides:      cfg.dev_overrides,
        modules:            Shipeasy::Modules.resolve(cfg.modules),
      )
      @engine = engine
      # Capture +engine+ in the closure (not the @engine ivar, which a concurrent
      # reset/reconfigure could nil out before the thread runs).
      if cfg.poll
        @boot_thread = Thread.new do
          engine.init   # initial fetch + background poll thread
        rescue => e
          Shipeasy::Logging.error "[shipeasy] configure(poll) background poll failed: #{e.message}"
        end
      elsif cfg.init
        @boot_thread = Thread.new do
          engine.init_once
        rescue => e
          Shipeasy::Logging.error "[shipeasy] configure() one-shot fetch failed: #{e.message}"
        end
      end
      engine
    end

    # ---- configure() test/offline siblings -----------------------------------
    #
    # Drop-in siblings of `Shipeasy.configure` for tests and offline evaluation.
    # Unlike `configure` (first-config-wins), these REPLACE the registered global
    # engine, so a suite can reconfigure between cases. After either, you read the
    # same way: `Shipeasy::Client.new(user)`.

    # Configure Shipeasy in TEST MODE — no api key, zero network, ever. Seed the
    # values your code under test should see via the override args, then read
    # through the ordinary `Shipeasy::Client.new(user)`:
    #
    #   Shipeasy.configure_for_testing(flags: { "new_checkout" => true })
    #   Shipeasy::Client.new({ "user_id" => "u_1" }).get_flag("new_checkout") # => true
    #
    #   flags:       { name => bool }              forced get_flag results
    #   configs:     { name => value }             forced get_config results
    #   experiments: { name => [group, params] }   forced enrolments
    #   strings:     { profile => { key => value } }  i18n strings served for
    #                that profile instead of the CDN (see override_strings)
    #   attributes:  same transform as configure (default identity)
    def configure_for_testing(flags: nil, configs: nil, experiments: nil, strings: nil, attributes: nil)
      engine = Engine.for_testing(modules: offline_modules)
      apply_overrides(engine, flags, configs, experiments)
      clear_test_strings
      (strings || {}).each { |profile, table| override_strings(profile, table) }
      install_global_engine(engine, attributes)
    end

    # Configure Shipeasy OFFLINE — evaluate the REAL rules from an in-memory
    # snapshot or a JSON file, with no network. Provide exactly one source:
    #
    #   snapshot: { "flags" => <body of /sdk/flags>, "experiments" => <body of /sdk/experiments> }
    #   path:     "snapshot.json"   (a JSON file of the same shape)
    #
    # Optional flags/configs/experiments overrides layer on top (same shapes as
    # configure_for_testing). Replaces any previously-configured engine.
    def configure_for_offline(snapshot: nil, path: nil, flags: nil, configs: nil, experiments: nil, attributes: nil)
      engine =
        if path
          Engine.from_file(path, modules: offline_modules)
        elsif snapshot
          s = snapshot.transform_keys(&:to_s)
          Engine.from_snapshot(flags: s["flags"], experiments: s["experiments"], modules: offline_modules)
        else
          raise Error, "Shipeasy.configure_for_offline requires snapshot: or path:"
        end
      apply_overrides(engine, flags, configs, experiments)
      install_global_engine(engine, attributes)
    end

    # ---- package-level helpers (so callers never name the Engine) -------------

    # On-the-spot overrides layered on top of whatever configure_for_testing /
    # configure_for_offline (or a live configure) set up — they win over the blob
    # until clear_overrides. Require a prior configure* call.
    def override_flag(name, value)
      module_engine(:flags, "override_flag")&.override_flag(name, value)
      nil
    end

    def override_config(name, value)
      module_engine(:flags, "override_config")&.override_config(name, value)
      nil
    end

    def override_experiment(name, group, params)
      module_engine(:experiments, "override_experiment")&.override_experiment(name, group, params)
      nil
    end

    # Serve i18n strings for a profile from memory instead of the CDN, so a
    # test can check a translated render (`Shipeasy::I18n.t`, `i18n_t`,
    # `i18n_inline_data`) with no network and no fetcher patch:
    #
    #   Shipeasy.override_strings("ru:prod", "email.subject" => "Привет")
    #
    # Merges into the profile's existing test strings. A profile with test
    # strings renders them even under `render_keys_only`. Needs no configure
    # call; cleared by clear_overrides and by configure_for_testing.
    def override_strings(profile, strings)
      unless defined?(Shipeasy::I18n::LabelFetcher)
        Shipeasy::Modules.warn_missing(:i18n, "Shipeasy.override_strings")
        return nil
      end
      Shipeasy::I18n::LabelFetcher.override_strings(profile, strings)
    end

    # Drop EVERY override — including the seed from configure_for_testing (test
    # mode has no blob beneath) and test i18n strings; under
    # configure_for_offline it reverts to the snapshot.
    def clear_overrides
      clear_test_strings
      require_engine("clear_overrides").clear_overrides
      nil
    end

    # Scope the signed DevTools overrides from a request's Cookie header (or the
    # bare `se_ov` value) to the block, so every Shipeasy::Client read inside it
    # honours them (programmatic override > signed cookie > normal evaluation).
    # For apps NOT using Shipeasy::SDK::RackMiddleware (jobs, GraphQL executors,
    # Sinatra without the middleware, ...). Verified once on entry, fail closed
    # (no override key served / bad or expired signature => plain evaluation),
    # cleared on exit, returns the block's value. Without a configured engine it
    # just yields.
    #
    # +overrides_header+ (optional keyword): the `X-Shipeasy-Overrides` header
    # value, for APIs on a sibling subdomain / token-auth APIs the cookie does not
    # reach. The Cookie header wins per cookie name; the header fills in.
    def with_request_overrides(cookie_header, overrides_header: nil)
      # The signed-override plumbing belongs to the flags/experiments rules
      # piece; with neither loaded there is nothing to scope.
      return yield unless defined?(Shipeasy::SDK::RequestOverrides)

      eng = engine
      map = eng.respond_to?(:verify_request_overrides) ? eng.verify_request_overrides(cookie_header, overrides_header) : nil
      Shipeasy::SDK::RequestOverrides.scope(map) { yield }
    end

    # Register a poll listener fired after a background poll fetches NEW data
    # (HTTP 200, not 304). Requires configure(poll: true). Returns an unsubscribe
    # proc. Accepts a block or any callable.
    def on_change(callable = nil, &block)
      eng = module_engine(:flags, "on_change")
      return proc {} if eng.nil? # no-op unsubscribe

      eng.on_change(callable, &block)
    end

    # SSR tag helpers — delegate to the configured global engine, so you never
    # touch it. i18n_script_tag and devtools_script_tag carry the PUBLIC client
    # key (never the server key); bootstrap_script_tag embeds no key.
    #
    # EVERY argument is optional: each falls back to what `Shipeasy.configure`
    # already set (public_key / project_id / profile / cdn_base_url), so the
    # normal call is the bare helper — `<%= Shipeasy.i18n_script_tag %>`. Pass an
    # argument only to override the configured value for one tag. The returned
    # tag is html_safe under Rails, so no `.html_safe` at the callsite.
    def i18n_script_tag(client_key = nil, profile: nil, base_url: nil)
      eng = module_engine(:i18n, "i18n_script_tag")
      return "" if eng.nil?

      eng.i18n_script_tag(client_key, profile: profile, base_url: base_url)
    end

    def bootstrap_script_tag(user = nil, anon_id: nil, i18n_profile: nil, base_url: nil)
      eng = require_engine("bootstrap_script_tag")
      # The payload is the flags + experiments evaluation; with neither
      # module there is nothing to bootstrap.
      unless eng.module_enabled?(:flags) || eng.module_enabled?(:experiments)
        Shipeasy::Modules.warn_missing(:flags, "Shipeasy.bootstrap_script_tag")
        return ""
      end

      eng.bootstrap_script_tag(
        user, anon_id: anon_id, i18n_profile: i18n_profile, base_url: base_url
      )
    end

    # The devtools overlay tag (hosted se-devtools.js; opens with Shift+Alt+S or
    # `?se=1`). Needs the project id + public client key, both taken from
    # configure unless passed.
    def devtools_script_tag(project_id = nil, client_key: nil, base_url: nil, defer: true)
      require_engine("devtools_script_tag").devtools_script_tag(
        project_id, client_key: client_key, base_url: base_url, defer: defer
      )
    end

    # see() structured error reporting — package-level, dispatched through the
    # last-constructed default client (the engine configure built). Never raises
    # into caller code; a call before any client exists warns and no-ops.
    def see(problem)
      Shipeasy::SDK.see(problem)
    end

    def see_violation(name)
      Shipeasy::SDK.see_violation(name)
    end

    def control_flow_exception(err)
      Shipeasy::SDK.control_flow_exception(err)
    end

    # Ambient per-request see() extras — attach context from anywhere that
    # merges into every see() report firing later in the same request, so you
    # never thread it into the rescue block. See Shipeasy::SDK.add_extras.
    def add_extras(extras = nil, **kwargs)
      Shipeasy::SDK.add_extras(extras, **kwargs)
    end

    def clear_extras
      Shipeasy::SDK.clear_extras
    end

    # Replace the registered global engine + attributes transform (used by the
    # configure_for_* siblings — unlike configure, they replace so a test suite
    # can reconfigure between cases). Returns the engine.
    def install_global_engine(engine, attributes)
      config.attributes = attributes
      engine.dev_overrides = config.dev_overrides
      @engine = engine
      @engine_pid = Process.pid
      engine
    end

    # Apply the configure_for_* override args onto an engine.
    def apply_overrides(engine, flags, configs, experiments)
      (flags || {}).each { |name, value| engine.override_flag(name, value) }
      (configs || {}).each { |name, value| engine.override_config(name, value) }
      (experiments || {}).each do |name, spec|
        group, params = spec   # spec is [group, params]
        engine.override_experiment(name, group, params)
      end
    end

    # The module names the configured process runs: the global engine's list
    # when one exists, else `c.modules` resolved (an i18n-only app configures
    # only a public_key, so it has no engine). Used by the Rails i18n railtie.
    def configured_modules
      e = engine
      return e.modules if e

      Shipeasy::Modules.resolve(config.modules, quiet: true)
    end

    def module_enabled?(name)
      n = Shipeasy::Modules.name_of(name)
      !n.nil? && configured_modules.include?(n)
    end

    # The modules a configure_for_testing / configure_for_offline engine runs:
    # c.modules when set, else every loaded module (a test seeds whatever the
    # code under test reads).
    def offline_modules
      config.modules.nil? ? nil : Shipeasy::Modules.resolve(config.modules)
    end

    # The global engine when +name+ was started on it; otherwise warn once
    # (naming the module to add) and return nil so the facade no-ops. Still
    # raises before any configure*, like require_engine.
    # Test i18n strings live in the i18n module; core only clears them when that
    # module is loaded.
    def clear_test_strings
      Shipeasy::I18n::LabelFetcher.clear_overrides if defined?(Shipeasy::I18n::LabelFetcher)
    end

    def module_engine(name, fn_name)
      eng = require_engine(fn_name)
      return eng if eng.module_enabled?(name)

      Shipeasy::Modules.warn_missing(name, "Shipeasy.#{fn_name}")
      nil
    end

    # The global engine, or raise a helpful error naming the package-level fn the
    # caller used before any configure*.
    def require_engine(fn_name)
      e = engine
      return e unless e.nil?

      raise Error, "Shipeasy.#{fn_name} called before Shipeasy.configure " \
                   "{ |c| c.api_key = … } (or configure_for_testing / " \
                   "configure_for_offline). Call one once at app boot."
    end

    # Reset the config back to defaults — primarily for tests.
    def reset_config!
      Shipeasy::I18n::LabelFetcher.clear_memory_cache! if defined?(Shipeasy::I18n::LabelFetcher)
      Shipeasy::I18n::LabelFetcher.clear_overrides if defined?(Shipeasy::I18n::LabelFetcher)
      Shipeasy::I18n::RemoteBackend.clear_cache! if defined?(Shipeasy::I18n::RemoteBackend)
      # Reap the fire-and-forget boot thread first: it holds its own engine
      # reference, so left alive it can call init/init_once during the NEXT
      # test example and trip any_instance expectations armed there.
      if (t = @boot_thread)
        t.join(1) || t.kill
        @boot_thread = nil
      end
      Shipeasy::Modules.reset_warnings!
      @config = nil
      @flags_pid = nil
      @flags&.destroy
      @flags = nil
      @engine&.destroy
      @engine = nil
      @engine_pid = nil
    end

    # Lazy, fork-safe singleton Engine. The first call from each
    # process spawns a fresh client + poll thread — including post-fork
    # workers under Puma's preload_app!. Callers can `Shipeasy.flags.get_flag(...)`
    # straight from a controller without holding a constant or worrying
    # about `before_worker_boot` hooks.
    #
    # Initializers stay minimal:
    #
    #   # config/initializers/shipeasy.rb
    #   Shipeasy.configure { |c| c.api_key = ENV["SHIPEASY_SERVER_KEY"] }
    #
    # The first request that touches `Shipeasy.flags.*` triggers init().
    # For serverless / Lambda where you want a single fetch with no thread,
    # build the engine explicitly: `Shipeasy::Engine.new(...).init_once`.
    #
    # NOTE: this remains a separate, polling engine from the one configure()
    # registers (Shipeasy.engine). New code should prefer the
    # Shipeasy.configure + Shipeasy::Client.new(user) front door; `Shipeasy.flags`
    # is retained for the legacy `Shipeasy.flags.get_flag(name, user)` style.
    def flags
      pid = Process.pid
      if @flags && @flags_pid != pid
        # Post-fork: parent's poll thread didn't survive. Don't destroy
        # @flags (its mutex/state is invalid in this child anyway); just
        # rebuild from scratch.
        @flags = nil
      end
      @flags ||= begin
        @flags_pid = pid
        client = Engine.new(
          api_key:  config.api_key,
          base_url: config.base_url,
        )
        client.init
        client
      end
    end
  end
end
