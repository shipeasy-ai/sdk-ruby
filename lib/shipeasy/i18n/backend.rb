require "i18n"
require_relative "plurals"
require_relative "message"
require_relative "label_fetcher"

module Shipeasy
  module I18n
    # Rails `I18n` backed by the published Shipeasy strings.
    #
    # Inside a Rails app the Railtie installs this in front of whatever backend
    # the app already has (normally the YAML `I18n::Backend::Simple`), so every
    # existing `t(".title")`, `I18n.t`, `model_name.human`, validation message
    # and `l()` format reads the published profile first and falls through to
    # `config/locales/*.yml` for anything the profile doesn't hold (Rails'
    # built-in date names, arrays, procs, keys not migrated yet):
    #
    #   I18n.backend  # => Shipeasy::I18n::Backend[RemoteBackend, <the app's backend>]
    #
    # A Rails locale reads the profile `<locale>:<env>`, the env being the tail
    # of `config.profile` (`ru:staging` → `:staging`), or `prod` when the
    # profile has none (the default `"default"` resolves to `en:prod`, which
    # every project has).
    #
    # Opt out with `c.i18n_backend = false` in `Shipeasy.configure`.
    class Backend < ::I18n::Backend::Chain
      def self.install!
        return ::I18n.backend if ::I18n.backend.is_a?(self)

        ::I18n.backend = new(::I18n.backend)
      end

      def initialize(fallback_backend = ::I18n::Backend::Simple.new)
        super(RemoteBackend.new, fallback_backend)
      end

      # The original backend owns anything stored at runtime: published strings
      # are read-only from here, and `store_translations` on a stock Chain goes
      # to the FIRST backend, which would silently drop it.
      def store_translations(locale, data, options = ::I18n::EMPTY_HASH)
        backends.last.store_translations(locale, data, options)
      end

      # Under `render_keys_only` (default in the test env) the remote half reads
      # nothing, and a key neither half holds renders as the key — the same
      # stable string `i18n_t` gives — instead of "Translation missing".
      def translate(locale, key, options = ::I18n::EMPTY_HASH)
        return super unless Shipeasy.config.render_keys_only?

        catch(:exception) { return super }
        ::I18n.normalize_keys(nil, key, options[:scope], options[:separator]).join(".")
      end
    end

    # The published half of the chain: one Shipeasy profile per Rails locale.
    class RemoteBackend
      include ::I18n::Backend::Base

      # A fetch that failed is retried after this many seconds, not after the
      # full cache TTL.
      FAILURE_TTL = 30

      STORE = {}
      STORE_LOCK = Mutex.new

      def self.clear_cache!
        STORE_LOCK.synchronize { STORE.clear }
      end

      # The profile a Rails locale reads: `<locale>:<env>`.
      def self.profile_for(locale)
        base = Shipeasy.config.profile.to_s
        env = base.include?(":") ? base.split(":", 2).last : "prod"
        "#{locale}:#{env}"
      end

      # Published profiles can't be listed with the client key; locales come
      # from `config.i18n.available_locales` and the YAML half.
      def available_locales
        []
      end

      def initialized?
        true
      end

      def reload!
        self.class.clear_cache!
        super
      end

      protected

      def init_translations; end

      # The locales fetched so far, nested — what Chain#translations merges.
      def translations
        STORE_LOCK.synchronize do
          STORE.each_with_object({}) do |((_key, locale), (_exp, table)), memo|
            memo[locale.to_sym] = table[:tree] if table
          end
        end
      end

      def lookup(locale, key, scope = [], options = ::I18n::EMPTY_HASH)
        return nil if Shipeasy.config.render_keys_only?

        table = table_for(locale) or return nil
        parts = ::I18n.normalize_keys(nil, key, scope, options[:separator])
        dotted = parts.join(".")
        node = parts.empty? ? nil : table[:tree].dig(*parts)
        # `q.count` with a count reads its plural forms (`q.count.one`, …) even
        # when a bare `q.count` exists too; without one the bare value wins.
        if node.is_a?(Hash) && (options[:count] || !table[:flat].key?(dotted))
          node
        else
          table[:flat][dotted]
        end
      end

      # CLDR categories from the SDK's own rules (Rails ships English only
      # without the rails-i18n gem). An explicit `zero` wins for 0, as in Rails.
      def pluralize(locale, entry, count)
        return entry unless entry.is_a?(Hash) && count

        key = :zero if count == 0 && entry.key?(:zero)
        key ||= Plurals.category(locale, count).to_sym
        entry.key?(key) ? entry[key] : entry[:other]
      end

      # ICU arguments (`{name}`, `{n, number}`, `{d, date}`, plural,
      # selectordinal, select — Shipeasy::I18n::Message, the renderer `t` and
      # the browser use), then Rails' own `%{var}` interpolation, which the
      # first pass leaves alone.
      def interpolate(locale, subject, values = ::I18n::EMPTY_HASH)
        subject = Message.format(subject, values, locale.to_s, rails: true) if subject.is_a?(String)
        super
      end

      private

      def table_for(locale)
        config = Shipeasy.config
        cache_key = [config.public_key.to_s, locale.to_s]
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        hit = STORE_LOCK.synchronize { STORE[cache_key] }
        return hit[1] if hit && hit[0] > now

        blob = LabelFetcher.new(config).fetch(profile: self.class.profile_for(locale))
        strings = blob.is_a?(Hash) ? blob["strings"] : nil
        table = strings.is_a?(Hash) ? build_table(strings) : nil
        ttl = table ? config.label_file_cache_ttl.to_f : FAILURE_TTL
        STORE_LOCK.synchronize { STORE[cache_key] = [now + ttl, table] }
        table
      end

      # `flat` answers exact keys; `tree` answers subtrees (plural forms and
      # namespace lookups like `t("errors.messages")`). Values move from the
      # Shipeasy `{{var}}` form to Rails' `%{var}` once, here.
      def build_table(strings)
        flat = {}
        tree = {}
        strings.each do |key, value|
          next unless value.is_a?(String)

          value = value.gsub(/\{\{\s*(\w+)\s*\}\}/, '%{\1}')
          flat[key] = value
          parts = key.split(".").map(&:to_sym)
          leaf = parts.pop
          node = parts.reduce(tree) do |n, part|
            n[part] = {} unless n[part].is_a?(Hash)
            n[part]
          end
          node[leaf] = value unless node[leaf].is_a?(Hash)
        end
        { flat: flat, tree: tree }
      end
    end
  end
end
