module Shipeasy
  module I18n
    # Plural selection for i18n_t, mirroring sdk-ts's `i18n.t()`:
    #
    # 1. Suffix keys — with a numeric `count`, `i18n_t("q.count", count: 5)`
    #    looks up `q.count.<category>` (zero/one/two/few/many/other), then
    #    `q.count.other`, then `q.count`.
    # 2. ICU blocks in a value (`{count, plural, …}`, `selectordinal`) are
    #    rendered by Shipeasy::I18n::Message, which asks this module for the
    #    category.
    #
    # Ruby has no Intl.PluralRules, so the CLDR cardinal and ordinal rules for
    # common locales are inlined below; any other locale uses the English rule.
    module Plurals
      module_function

      # i = integer part, v = has a fraction (CLDR `v != 0`).
      def category(locale, n)
        lang = locale.to_s.split(/[:_\-]/).first.to_s.downcase
        int  = n.is_a?(Integer) || (n.is_a?(Numeric) && n == n.floor)
        i    = n.abs.floor
        RULES.fetch(lang, RULES["en"]).call(n.abs, i, int)
      end

      ONE_OTHER = ->(_n, i, int) { int && i == 1 ? "one" : "other" }
      OTHER     = ->(_n, _i, _int) { "other" }
      ZERO_ONE  = ->(_n, i, _int) { i == 0 || i == 1 ? "one" : "other" } # fr, pt
      # da: one — n = 1, or a fraction with i = 0,1 (0.5, 1.5).
      DANISH    = ->(n, i, int) { n == 1 || (!int && (i == 0 || i == 1)) ? "one" : "other" }
      # he: one — i = 1 (integer) or a fraction below 1; two — exactly 2.
      HEBREW = lambda do |_n, i, int|
        if (int && i == 1) || (!int && i == 0) then "one"
        elsif int && i == 2 then "two"
        else "other"
        end
      end
      EAST_SLAVIC = lambda do |_n, i, int|
        next "other" unless int
        m10 = i % 10
        m100 = i % 100
        if m10 == 1 && m100 != 11 then "one"
        elsif (2..4).cover?(m10) && !(12..14).cover?(m100) then "few"
        else "many"
        end
      end
      POLISH = lambda do |_n, i, int|
        next "other" unless int
        m10 = i % 10
        m100 = i % 100
        if i == 1 then "one"
        elsif (2..4).cover?(m10) && !(12..14).cover?(m100) then "few"
        else "many"
        end
      end
      CZECH = lambda do |_n, i, int|
        next "many" unless int
        if i == 1 then "one"
        elsif (2..4).cover?(i) then "few"
        else "other"
        end
      end
      ARABIC = lambda do |_n, i, int|
        next "other" unless int
        m100 = i % 100
        if i == 0 then "zero"
        elsif i == 1 then "one"
        elsif i == 2 then "two"
        elsif (3..10).cover?(m100) then "few"
        elsif (11..99).cover?(m100) then "many"
        else "other"
        end
      end

      RULES = {
        "en" => ONE_OTHER, "de" => ONE_OTHER, "nl" => ONE_OTHER, "sv" => ONE_OTHER,
        "da" => DANISH, "nb" => ONE_OTHER, "no" => ONE_OTHER, "fi" => ONE_OTHER,
        "et" => ONE_OTHER, "it" => ONE_OTHER, "es" => ONE_OTHER, "ca" => ONE_OTHER,
        "el" => ONE_OTHER, "hu" => ONE_OTHER, "tr" => ONE_OTHER, "bg" => ONE_OTHER,
        "he" => HEBREW,
        "fr" => ZERO_ONE, "pt" => ZERO_ONE,
        "ru" => EAST_SLAVIC, "uk" => EAST_SLAVIC, "be" => EAST_SLAVIC,
        "pl" => POLISH,
        "cs" => CZECH, "sk" => CZECH,
        "ar" => ARABIC,
        "ja" => OTHER, "zh" => OTHER, "ko" => OTHER, "vi" => OTHER, "th" => OTHER,
        "id" => OTHER, "ms" => OTHER,
      }.freeze

      # Numeric `count` from a variables hash (string or symbol key), else nil.
      def count_of(variables)
        c = variables[:count] || variables["count"]
        c.is_a?(Numeric) && c.finite? ? c : nil
      rescue NoMethodError
        nil
      end

      # Keys to try, in order, for `key` given the variables.
      def candidate_keys(key, variables, locale)
        n = count_of(variables)
        return [key] unless n
        cat = category(locale, n)
        cat == "other" ? ["#{key}.other", key] : ["#{key}.#{cat}", "#{key}.other", key]
      end

      # Expand ICU blocks in `text` — kept for callers of the old name; the
      # renderer is Shipeasy::I18n::Message.format (one code path).
      def format(text, variables, locale)
        require_relative "message" unless defined?(Shipeasy::I18n::Message)
        Shipeasy::I18n::Message.format(text, variables, locale)
      end

      # CLDR ORDINAL category of `n` for `locale` — what `selectordinal`
      # picks (`Intl.PluralRules` with `type: "ordinal"` in the browser).
      # Covers every locale the cardinal table does; most have no ordinal
      # forms (`other` only). Any other locale uses the English rule.
      def ordinal_category(locale, n)
        lang = locale.to_s.split(/[:_\-]/).first.to_s.downcase
        ORDINAL_RULES.fetch(lang, ORDINAL_RULES["en"]).call(n.abs)
      end

      ORD_OTHER = ->(_n) { "other" }
      ORD_ONE   = ->(n) { n == 1 ? "one" : "other" } # fr, vi, ms
      ORD_EN = lambda do |n|
        m10 = n % 10
        m100 = n % 100
        if m10 == 1 && m100 != 11 then "one"
        elsif m10 == 2 && m100 != 12 then "two"
        elsif m10 == 3 && m100 != 13 then "few"
        else "other"
        end
      end
      ORD_SV = lambda do |n|
        m10 = n % 10
        m100 = n % 100
        (m10 == 1 || m10 == 2) && m100 != 11 && m100 != 12 ? "one" : "other"
      end
      ORD_IT = ->(n) { [11, 8, 80, 800].include?(n) ? "many" : "other" }
      ORD_CA = lambda do |n|
        if n == 1 || n == 3 then "one"
        elsif n == 2 then "two"
        elsif n == 4 then "few"
        else "other"
        end
      end
      ORD_HU = ->(n) { n == 1 || n == 5 ? "one" : "other" }
      ORD_UK = ->(n) { n % 10 == 3 && n % 100 != 13 ? "few" : "other" }
      ORD_BE = ->(n) { [2, 3].include?(n % 10) && ![12, 13].include?(n % 100) ? "few" : "other" }

      ORDINAL_RULES = {
        "en" => ORD_EN, "sv" => ORD_SV, "it" => ORD_IT, "ca" => ORD_CA, "hu" => ORD_HU,
        "uk" => ORD_UK, "be" => ORD_BE,
        "fr" => ORD_ONE, "vi" => ORD_ONE, "ms" => ORD_ONE,
        "de" => ORD_OTHER, "nl" => ORD_OTHER, "da" => ORD_OTHER, "nb" => ORD_OTHER,
        "no" => ORD_OTHER, "fi" => ORD_OTHER, "et" => ORD_OTHER, "es" => ORD_OTHER,
        "el" => ORD_OTHER, "tr" => ORD_OTHER, "bg" => ORD_OTHER, "he" => ORD_OTHER,
        "pt" => ORD_OTHER, "ru" => ORD_OTHER, "pl" => ORD_OTHER, "cs" => ORD_OTHER,
        "sk" => ORD_OTHER, "ar" => ORD_OTHER, "ja" => ORD_OTHER, "zh" => ORD_OTHER,
        "ko" => ORD_OTHER, "th" => ORD_OTHER, "id" => ORD_OTHER,
      }.freeze
    end
  end
end
