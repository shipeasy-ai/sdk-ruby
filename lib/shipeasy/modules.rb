require_relative "logging"

module Shipeasy
  # The module registry — what makes the SDK modular.
  #
  # Core (`require "shipeasy/core"`) carries only shared infrastructure. Each of
  # the six feature modules is its own require path and registers itself here
  # when loaded:
  #
  #   require "shipeasy/core"
  #   require "shipeasy/flags"      # Shipeasy::Flags
  #   require "shipeasy/errors"     # Shipeasy::Errors
  #
  #   Shipeasy.configure do |c|
  #     c.api_key = ENV["SHIPEASY_SERVER_KEY"]
  #     c.modules = [Shipeasy::Flags, Shipeasy::Errors]
  #   end
  #
  # `c.modules` is the explicit list of modules the configured engine starts
  # (fetches for, answers through). Left nil it defaults to every module when
  # the full barrel (`require "shipeasy-sdk"`) is loaded, and to none under
  # `require "shipeasy/core"` — so existing integrations are unchanged and a
  # modular integration names exactly what it uses.
  #
  # A call into a module that is not configured never raises: it logs ONE
  # warning naming the module to add, then returns the same default as a
  # client that has not fetched yet.
  module Modules
    # Canonical names, shared with every other Shipeasy SDK.
    NAMES = %i[errors i18n experiments flags bug_reports events].freeze

    # name => [require path, public constant] — used to word the warnings.
    ENTRY = {
      errors:      ["shipeasy/errors",      "Shipeasy::Errors"],
      i18n:        ["shipeasy/i18n",        "Shipeasy::I18n"],
      experiments: ["shipeasy/experiments", "Shipeasy::Experiments"],
      flags:       ["shipeasy/flags",       "Shipeasy::Flags"],
      bug_reports: ["shipeasy/bug_reports", "Shipeasy::BugReports"],
      events:      ["shipeasy/events",      "Shipeasy::Events"],
    }.freeze

    @loaded = {}
    @warned = {}
    @barrel = false
    @mutex  = Mutex.new

    class << self
      # Called by each module entry file once its code is loaded.
      def register(name, mod)
        name = name.to_sym
        raise ArgumentError, "unknown Shipeasy module #{name.inspect}" unless NAMES.include?(name)

        @mutex.synchronize { @loaded[name] = mod }
        mod
      end

      # True when the module's code has been required.
      def loaded?(name)
        @mutex.synchronize { @loaded.key?(name.to_sym) }
      end

      # The loaded module names, in canonical order.
      def loaded_names
        @mutex.synchronize { NAMES.select { |n| @loaded.key?(n) } }
      end

      # Marked by `require "shipeasy-sdk"` (the all-in-one barrel): an unset
      # `c.modules` then means "every module".
      def barrel!
        @barrel = true
      end

      def barrel?
        @barrel
      end

      # The canonical name of one `c.modules` entry: a module constant
      # (Shipeasy::Flags), a Symbol (:flags) or a String ("flags"). nil when it
      # names nothing we know.
      def name_of(entry)
        name =
          if entry.respond_to?(:module_name)
            entry.module_name
          elsif entry.is_a?(Symbol) || entry.is_a?(String)
            entry.to_s.strip.downcase.tr("-", "_").to_sym
          end
        NAMES.include?(name) ? name : nil
      end

      # Resolve a `c.modules` value to the list of module names to start.
      # nil ⇒ the default (all loaded modules under the barrel, none under
      # core). Unknown entries and modules whose code was never required are
      # dropped with a warning — never an exception (+quiet+ skips the
      # warnings, for a re-resolve of a list already warned about).
      def resolve(list, quiet: false)
        if list.nil?
          return loaded_names if barrel?

          unlisted = loaded_names
          unless unlisted.empty? || quiet
            Shipeasy::Logging.warn(
              "[shipeasy] c.modules is not set, so no module is started — required but unlisted: " \
              "#{unlisted.map { |n| ENTRY[n][1] }.join(', ')}. List them: " \
              "c.modules = [#{unlisted.map { |n| ENTRY[n][1] }.join(', ')}]"
            )
          end
          return []
        end

        names = []
        Array(list).each do |entry|
          name = name_of(entry)
          if name.nil?
            next if quiet

            Shipeasy::Logging.warn "[shipeasy] c.modules: #{entry.inspect} is not a Shipeasy module — ignored " \
                                   "(known: #{NAMES.join(', ')})"
            next
          end
          unless loaded?(name)
            next if quiet

            Shipeasy::Logging.warn "[shipeasy] c.modules lists #{name} but its code is not loaded — " \
                                   "add `require \"#{ENTRY[name][0]}\"`"
            next
          end
          names << name unless names.include?(name)
        end
        NAMES & names
      end

      # Log ONE warning per module (per process) for a call into a module that
      # is not configured. +api+ names what the caller invoked.
      def warn_missing(name, api)
        name = name.to_sym
        first = @mutex.synchronize do
          next false if @warned[name]

          @warned[name] = true
        end
        return nil unless first

        path, const = ENTRY.fetch(name)
        how =
          if loaded?(name)
            "add #{const} to c.modules in Shipeasy.configure"
          else
            "add `require \"#{path}\"` and list #{const} in c.modules in Shipeasy.configure"
          end
        Shipeasy::Logging.warn "[shipeasy] #{api} needs the #{name} module, which is not configured — " \
                               "#{how}. Returning the default."
        nil
      end

      # Forget which modules have warned (tests; Shipeasy.reset_config!).
      def reset_warnings!
        @mutex.synchronize { @warned = {} }
      end
    end
  end
end
