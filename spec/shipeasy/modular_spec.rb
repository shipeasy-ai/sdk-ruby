require "spec_helper"
require "json"
require "open3"
require "rbconfig"

# The SDK is modular: core + only the modules you require. These specs prove
# it in a FRESH Ruby process per module (the suite itself loads the full
# barrel, so isolation can only be observed from outside).
RSpec.describe "modular SDK" do
  MODULAR_LIB = File.expand_path("../../lib", __dir__)

  # What each module (and the shared rules piece) loads — none of it may
  # appear in a process that did not ask for that module.
  MODULAR_FILES = {
    "flags"       => %w[shipeasy/flags.rb shipeasy/engine/flags.rb],
    "experiments" => %w[shipeasy/experiments.rb shipeasy/engine/experiments.rb shipeasy/sdk/sticky_store.rb],
    "errors"      => %w[shipeasy/errors.rb shipeasy/engine/errors.rb shipeasy/sdk/see.rb],
    "events"      => %w[shipeasy/events.rb shipeasy/engine/events.rb],
    "i18n"        => %w[shipeasy/i18n.rb shipeasy/engine/i18n.rb shipeasy/i18n/],
    "bug_reports" => %w[shipeasy/bug_reports.rb shipeasy/admin.rb shipeasy_admin],
  }.freeze
  # Shared by flags + experiments only.
  MODULAR_RULES_FILES = %w[shipeasy/engine/rules.rb shipeasy/sdk/eval.rb shipeasy/sdk/murmur3.rb shipeasy/sdk/override_cookie.rb].freeze
  # Third-party gems a module would drag in.
  MODULAR_THIRD_PARTY = { "i18n" => %w[twitter_cldr gems/i18n-], "bug_reports" => %w[faraday] }.freeze
  MODULAR_CONSTANTS = {
    "flags" => "Shipeasy::Flags", "experiments" => "Shipeasy::Experiments", "errors" => "Shipeasy::Errors",
    "events" => "Shipeasy::Events", "i18n" => "Shipeasy::I18n", "bug_reports" => "Shipeasy::BugReports",
  }.freeze

  # Run +body+ in a fresh interpreter after requiring core + +mods+; the body
  # returns a Hash that comes back parsed, alongside what was loaded and what
  # the SDK logged.
  def run_isolated(mods, body = "{}")
    script = <<~RUBY
      require "json"
      require "stringio"
      log = StringIO.new
      $stderr = log
      require "shipeasy/core"
      #{mods.map { |m| %(require "shipeasy/#{m}") }.join("\n")}
      out = (#{body})
      $stderr = STDERR
      puts JSON.generate(
        "features" => $LOADED_FEATURES,
        "defined" => #{MODULAR_CONSTANTS.values.inspect}.select { |c| Object.const_defined?(c) },
        "eval_loaded" => Shipeasy::SDK::Eval.respond_to?(:eval_gate),
        "log" => log.string,
        "out" => out,
      )
    RUBY
    # Network off (non-production) so nothing ever leaves the subprocess.
    env = { "SHIPEASY_ENV" => "test", "RAILS_ENV" => nil, "RACK_ENV" => nil, "APP_ENV" => nil }
    stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-I", MODULAR_LIB, "-e", script)
    raise "subprocess failed: #{stderr}" unless status.success?

    JSON.parse(stdout.lines.last)
  end

  def loaded?(features, fragment)
    features.any? { |f| f.include?(fragment) }
  end

  # Calls every module's API through Client + the package facades, with only
  # +mod+ configured. Returns what each call answered.
  def probe_body(mod)
    <<~RUBY
      begin
        Shipeasy.configure do |c|
          c.api_key = "sdk_server_test"
          c.init = false
          c.modules = [#{MODULAR_CONSTANTS.fetch(mod)}]
        end
        client = Shipeasy::Client.new({ "user_id" => "u_1" })
        assignment = client.universe("checkout").assign
        chain = Shipeasy.see(RuntimeError.new("boom")).causes_the("checkout").to("use cached prices")
        {
          "modules" => Shipeasy.engine.modules.map(&:to_s),
          "get_flag" => client.get_flag("x", default: "dflt"),
          "get_flag_again" => client.get_flag("y", default: "dflt"),
          "get_flag_detail" => client.get_flag_detail("x").reason,
          "get_config" => client.get_config("c", default: "cfg"),
          "get_killswitch" => client.get_killswitch("k"),
          "assign_enrolled" => assignment.enrolled?,
          "assign_get" => assignment.get("color", "blue"),
          "track" => client.track("clicked").inspect,
          "see_chain" => chain.class.name,
          "override_flag" => Shipeasy.override_flag("x", true).inspect,
          "on_change" => Shipeasy.on_change { }.class.name,
          "bootstrap_script_tag" => Shipeasy.bootstrap_script_tag.to_s.empty?,
          "i18n_script_tag" => Shipeasy.i18n_script_tag.to_s.empty?,
          "fetch_tasks" => Shipeasy.engine.send(:fetch_tasks).map(&:to_s),
          "raised" => nil,
        }
      rescue Exception => e
        { "raised" => "\#{e.class}: \#{e.message}" }
      end
    RUBY
  end

  %w[errors flags experiments events i18n bug_reports].each do |mod|
    context "require \"shipeasy/core\" + \"shipeasy/#{mod}\"" do
      let(:result) { run_isolated([mod], probe_body(mod)) }
      let(:features) { result["features"] }

      it "loads no other module's code and no third-party gem it does not need" do
        (MODULAR_FILES.keys - [mod]).each do |other|
          MODULAR_FILES[other].each do |file|
            expect(loaded?(features, "lib/#{file}")).to be(false), "#{mod} loaded #{other}'s #{file}"
          end
          (MODULAR_THIRD_PARTY[other] || []).each do |gem_file|
            next if MODULAR_THIRD_PARTY.fetch(mod, []).include?(gem_file)

            expect(loaded?(features, gem_file)).to be(false), "#{mod} loaded #{gem_file}"
          end
        end
        expect(result["defined"]).to eq([MODULAR_CONSTANTS.fetch(mod)])
        # Even i18n defers twitter_cldr to the first formatting call.
        expect(loaded?(features, "twitter_cldr")).to be(false)
      end

      it "loads the shared rules evaluator only for flags / experiments" do
        uses_rules = %w[flags experiments].include?(mod)
        MODULAR_RULES_FILES.each do |file|
          expect(loaded?(features, "lib/#{file}")).to eq(uses_rules), file
        end
        expect(result["eval_loaded"]).to eq(uses_rules)
      end

      it "answers every other module's API with its default and a warning, never an exception" do
        out = result["out"]
        expect(out["raised"]).to be_nil
        expect(out["modules"]).to eq([mod])

        unless mod == "flags"
          expect(out["get_flag"]).to eq("dflt")
          expect(out["get_flag_again"]).to eq("dflt")
          expect(out["get_flag_detail"]).to eq("CLIENT_NOT_READY")
          expect(out["get_config"]).to eq("cfg")
          expect(out["get_killswitch"]).to be(false)
          expect(out["override_flag"]).to eq("nil")
          expect(out["on_change"]).to eq("Proc")
          # ONE warning for the flags module across all those calls.
          expect(result["log"].scan("needs the flags module").size).to eq(1)
          expect(result["log"]).to include(%(require "shipeasy/flags"))
        end
        unless mod == "experiments"
          expect(out["assign_enrolled"]).to be(false)
          expect(out["assign_get"]).to eq("blue")
          expect(result["log"].scan("needs the experiments module").size).to eq(1)
        end
        unless mod == "events"
          expect(out["track"]).to eq("nil")
          expect(result["log"]).to include("needs the events module")
        end
        unless mod == "errors"
          expect(out["see_chain"]).to eq("Shipeasy::SDK::See::NullChain")
          expect(result["log"]).to include("needs the errors module")
        end
        unless mod == "i18n"
          expect(out["i18n_script_tag"]).to be(true)
          expect(result["log"]).to include("needs the i18n module")
        end
        expect(out["bootstrap_script_tag"]).to eq(!%w[flags experiments].include?(mod))
      end

      it "plans only the fetches the configured module needs" do
        expected = { "flags" => ["fetch_flags"], "experiments" => %w[fetch_flags fetch_exps] }.fetch(mod, [])
        expect(result["out"]["fetch_tasks"]).to eq(expected)
      end

      it "answers its own API without a missing-module warning" do
        expect(result["log"]).not_to include("needs the #{mod} module")
      end
    end
  end

  it "core alone starts nothing and answers every read with its default" do
    result = run_isolated([], <<~RUBY)
      Shipeasy.configure { |c| c.api_key = "k"; c.init = false }
      client = Shipeasy::Client.new({ "user_id" => "u_1" })
      { "modules" => Shipeasy.engine.modules, "flag" => client.get_flag("x"), "track" => client.track("e").inspect }
    RUBY
    expect(result["defined"]).to eq([])
    expect(result["eval_loaded"]).to be(false)
    MODULAR_FILES.values.flatten.each { |f| expect(loaded?(result["features"], "lib/#{f}")).to be(false), f }
    expect(result["out"]).to eq("modules" => [], "flag" => false, "track" => "nil")
  end

  it "warns when modules are required but c.modules is left unset under core" do
    result = run_isolated(%w[flags], <<~RUBY)
      Shipeasy.configure { |c| c.api_key = "k"; c.init = false }
      { "modules" => Shipeasy.engine.modules }
    RUBY
    expect(result["out"]["modules"]).to eq([])
    expect(result["log"]).to include("c.modules is not set").and include("Shipeasy::Flags")
  end

  it "the barrel loads every module and starts them all by default" do
    script = <<~RUBY
      require "shipeasy-sdk"
      Shipeasy.configure { |c| c.api_key = "k"; c.init = false }
      puts Shipeasy.engine.modules.join(",")
      puts $LOADED_FEATURES.grep(/twitter_cldr|faraday/).size
    RUBY
    stdout, stderr, status = Open3.capture3({ "SHIPEASY_ENV" => "test" }, RbConfig.ruby, "-I", MODULAR_LIB, "-e", script)
    expect(status).to be_success, stderr
    names, third_party = stdout.lines.map(&:strip)
    expect(names.split(",")).to eq(%w[errors i18n experiments flags bug_reports events])
    expect(third_party).to eq("0")
  end

  describe "in-process (barrel loaded)" do
    before { Shipeasy.reset_config! }
    after { Shipeasy.reset_config! }

    def engine(modules)
      Shipeasy::Engine.new(api_key: "k", is_network_enabled: true, disable_telemetry: true, modules: modules)
    end

    it "fetches /sdk/flags for flags, both blobs for experiments, nothing for errors/events" do
      { [:flags] => ["/sdk/flags"],
        [:experiments] => ["/sdk/experiments", "/sdk/flags"],
        [:errors, :events] => [], } .each do |mods, paths|
        e = engine(mods)
        got = []
        lock = Mutex.new
        allow(e).to receive(:http_get) do |path, _headers|
          lock.synchronize { got << path }
          Net::HTTPNotModified.new("1.1", "304", "Not Modified")
        end
        e.init_once
        expect(got.sort).to eq(paths.sort), mods.inspect
      end
    end

    it "init starts no poll thread when no configured module fetches" do
      e = engine([:errors])
      expect(e).not_to receive(:http_get)
      e.init
      expect(e.instance_variable_get(:@timer)).to be_nil
    end

    it "resolves c.modules from constants, symbols and strings; drops unknown with a warning" do
      expect(Shipeasy::Modules.resolve([Shipeasy::Flags, :events, "errors"])).to eq(%i[errors flags events])
      expect { expect(Shipeasy::Modules.resolve([:nope])).to eq([]) }
        .to output(/not a Shipeasy module/).to_stderr
      expect(Shipeasy::Modules.resolve(nil)).to eq(Shipeasy::Modules::NAMES & Shipeasy::Modules.loaded_names)
    end

    describe "Shipeasy::BugReports (door to the Admin intake)" do
      it "warns once and files nothing when bug_reports is not in c.modules" do
        Shipeasy.configure { |c| c.public_key = "sdk_client_x"; c.modules = [Shipeasy::Flags] }
        expect(Shipeasy::BugReports).not_to receive(:intake)
        expect { expect(Shipeasy::BugReports.create_bug(title: "t")).to be_nil }
          .to output(/needs the bug_reports module/).to_stderr
      end

      it "files through Shipeasy::Admin's public intake with the configured client key" do
        begin
          require "faraday"
        rescue LoadError
          skip "faraday not installed"
        end
        if defined?(Rails) && !Rails.respond_to?(:logger)
          require "logger"
          Rails.define_singleton_method(:logger) { Logger.new(IO::NULL) }
        end
        Shipeasy.configure { |c| c.public_key = "sdk_client_x"; c.modules = [:bug_reports] }
        intake = Shipeasy::BugReports.intake
        expect(intake).to be_a(Shipeasy::Admin::Client)
        expect(intake.api_client.config.api_key["clientSdkKey"]).to eq("sdk_client_x")

        ops = double("ops")
        allow(Shipeasy::BugReports).to receive(:intake).and_return(double(ops: ops))
        expect(ops).to receive(:create_public_bug) do |req|
          expect(req).to be_a(Shipeasy::Admin::Generated::CreatePublicBugRequest)
          expect(req.title).to eq("Checkout 500s")
          expect(req.to_hash[:scope]).to eq({ attr: "org_id", value: "acme" })
          :filed
        end
        scope = { attr: "org_id", value: "acme" }
        expect(Shipeasy::BugReports.create_bug(title: "Checkout 500s", scope: scope)).to eq(:filed)
      end
    end

    it "an explicit list under the barrel starts only those modules" do
      Shipeasy.configure do |c|
        c.api_key = "k"
        c.init = false
        c.modules = [Shipeasy::Flags]
      end
      client = Shipeasy::Client.new({ "user_id" => "u" })
      expect(Shipeasy.engine.modules).to eq([:flags])
      expect { expect(client.track("e")).to be_nil }
        .to output(/Client#track needs the events module.*add Shipeasy::Events to c\.modules/).to_stderr
      # Once per module, not per call.
      expect { client.track("e") }.not_to output.to_stderr
    end
  end
end
