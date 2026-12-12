module Shipeasy
  module I18n
    # Plural selection for i18n_t, mirroring sdk-ts's `i18n.t()`:
    #
    # 1. Suffix keys — with a numeric `count`, `i18n_t("q.count", count: 5)`
    #    looks up `q.count.<category>` (zero/one/two/few/many/other), then
    #    `q.count.other`, then `q.count`.
    # 2. ICU blocks in a value — `{count, plural, =0 {…} one {# …} other {# …}}`;
    #    `#` is the count and an exact `=N` branch wins over the category.
    #
    # Ruby has no Intl.PluralRules, so the CLDR cardinal rules for common
    # locales are inlined below; any other locale uses the English rule.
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
        "da" => ONE_OTHER, "nb" => ONE_OTHER, "no" => ONE_OTHER, "fi" => ONE_OTHER,
        "et" => ONE_OTHER, "it" => ONE_OTHER, "es" => ONE_OTHER, "ca" => ONE_OTHER,
        "el" => ONE_OTHER, "hu" => ONE_OTHER, "tr" => ONE_OTHER, "bg" => ONE_OTHER,
        "he" => ONE_OTHER,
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

      HEAD = /\{\s*(\w+)\s*,\s*plural\s*,/

      # Expand ICU plural blocks; malformed blocks or a non-numeric variable
      # leave the text verbatim.
      def format(text, variables, locale)
        return text unless text.is_a?(String) && text.include?("plural")
        out  = +""
        last = 0
        pos  = 0
        while (m = HEAD.match(text, pos))
          start = m.begin(0)
          pos = m.end(0)
          block_end = balanced_end(text, start)
          v = lookup(variables, m[1])
          next unless block_end && v.is_a?(Numeric) && v.finite?

          branches = parse_branches(text[m.end(0)...(block_end - 1)])
          next unless branches

          chosen = branches["=#{fmt_num(v)}"] || branches[category(locale, v)] || branches["other"]
          next unless chosen

          out << text[last...start] << format(chosen, variables, locale).gsub("#", fmt_num(v))
          last = pos = block_end
        end
        last.zero? ? text : out << text[last..]
      end

      def lookup(variables, name)
        variables[name.to_sym] || variables[name]
      rescue NoMethodError
        nil
      end

      def fmt_num(v)
        v.is_a?(Float) && v == v.floor ? v.to_i.to_s : v.to_s
      end

      # Index just past the `}` closing the `{` at `open`, or nil.
      def balanced_end(s, open)
        depth = 0
        i = open
        while i < s.length
          case s[i]
          when "{" then depth += 1
          when "}"
            depth -= 1
            return i + 1 if depth.zero?
          end
          i += 1
        end
        nil
      end

      def parse_branches(spec)
        branches = {}
        i = 0
        loop do
          i += 1 while i < spec.length && spec[i] =~ /\s/
          break if i >= spec.length
          sel_start = i
          i += 1 while i < spec.length && spec[i] != "{" && spec[i] !~ /\s/
          selector = spec[sel_start...i]
          i += 1 while i < spec.length && spec[i] =~ /\s/
          return nil if selector.empty? || spec[i] != "{"
          close = balanced_end(spec, i)
          return nil unless close
          branches[selector] = spec[(i + 1)...(close - 1)]
          i = close
        end
        branches
      end
    end
  end
end
