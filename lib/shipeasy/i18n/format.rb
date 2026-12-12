require "date"
require "time"
require_relative "plurals"
require_relative "format_data"

module Shipeasy
  module I18n
    # Locale-bound formatters — the Ruby side of sdk-ts's `i18n.format`
    # (src/client/i18n-format.ts). Copy rendered in Russian must come with
    # Russian dates, numbers and lists, not the server's defaults (shipeasy #743).
    #
    #   f = Shipeasy::I18n.format(profile: "ru:prod")   # or i18n_format in a view
    #   f.date(Time.now)              # => "11.12.2026" (with rails-i18n ru data)
    #   f.list(%w[a b c])             # => "a, b и c"
    #   f.relative(-1, unit: :day)    # => "вчера"
    #
    # Ruby has no Intl, so the locale data comes from, in order:
    #   1. ::I18n (rails-i18n / your app's locale files) when it has data for
    #      THIS locale — dates, times, number separators, the currency pattern,
    #      the list connectors Rails' Array#to_sentence uses;
    #   2. the built-in FormatData tables (lists, relative time, currency
    #      symbols) — what Rails locale files don't carry at all;
    #   3. locale-neutral output: ISO dates, 24h times, "1,234.5", English
    #      list/relative phrasing.
    #
    # Never raises (an unknown option keyword is ignored too): a bad value in
    # one table cell must not take the page down. An unparseable date renders
    # "Invalid Date" (what sdk-ts — i.e. `Date#toLocaleString` — returns), a
    # non-numeric number "NaN".
    #
    # Numbers given where a date is expected are epoch MILLISECONDS, as in the
    # TS SDK, so a timestamp from the browser or a JSON API passes through as-is.
    class Formatter
      INVALID_DATE = "Invalid Date".freeze
      NEUTRAL_DATE = "%Y-%m-%d".freeze
      TIME_24H     = "%H:%M".freeze
      TIME_12H     = "%-l:%M %p".freeze

      # Largest unit first; a value is shown in the first unit it reaches one of
      # (same table as sdk-ts RELATIVE_UNITS).
      RELATIVE_UNITS = [
        ["year", 365 * 24 * 3600],
        ["month", 30 * 24 * 3600],
        ["week", 7 * 24 * 3600],
        ["day", 24 * 3600],
        ["hour", 3600],
        ["minute", 60],
        ["second", 1],
      ].freeze

      attr_reader :locale

      def initialize(locale)
        @locale = locale.to_s.empty? ? "en" : locale.to_s
        @lang   = @locale.split(/[-_]/).first.to_s.downcase
      end

      # The locale's date. `format:` is an ::I18n date format name (:default,
      # :short, :long, …) or a strftime string. Default: the locale's
      # `date.formats.default` ("11.12.2026" in ru), else ISO "2026-12-11".
      # `time_zone:` ("UTC", "+03:00", or an ActiveSupport zone name) converts a
      # Time before its date is taken; otherwise the Time's own zone is used.
      def date(value, format: :default, time_zone: nil, **_ignored)
        t = coerce_time(value)
        return INVALID_DATE unless t

        d = in_zone(t, time_zone)
        # A DateTime would localize under `time.formats` (::I18n picks the
        # scope by whether the object has seconds), so hand over a plain Date.
        d = d.to_date unless d.instance_of?(::Date)
        localize(d, format, "date", NEUTRAL_DATE)
      rescue StandardError
        INVALID_DATE
      end

      # Time of day. Default: hour + minute ("12:00 PM" in en, "12:00" in ru).
      # `format:` is an ::I18n time format name or a strftime string; `hour12:`
      # forces the 12/24-hour clock for the default format.
      def time(value, format: nil, time_zone: nil, hour12: nil, **_ignored)
        t = coerce_time(value)
        return INVALID_DATE unless t

        t = in_zone(t, time_zone)
        t = t.to_time if t.is_a?(::Date) && !t.is_a?(::DateTime)
        return localize(t, format, "time", TIME_24H) if format

        twelve = hour12.nil? ? twelve_hour_locale? : hour12
        t.strftime(twelve ? TIME_12H : TIME_24H)
      rescue StandardError
        INVALID_DATE
      end

      # A number with the locale's separators, at most 3 fraction digits by
      # default (Intl.NumberFormat's default). `style: :percent` multiplies by
      # 100 and appends "%" (0 fraction digits by default).
      def number(value, minimum_fraction_digits: nil, maximum_fraction_digits: nil,
                 use_grouping: true, style: :decimal, **_ignored)
        n = coerce_number(value)
        return special(n) if n.nil? || !n.finite?

        percent = style.to_s == "percent"
        n *= 100 if percent
        min, max = fraction_digits(minimum_fraction_digits, maximum_fraction_digits, 0, percent ? 0 : 3)
        out = digits(n, min, max, use_grouping)
        percent ? "#{out}%" : out
      rescue StandardError
        value.to_s
      end

      # A money amount in ISO 4217 `code` ("EUR"): the currency's minor units
      # (2, or 0 for JPY …), its symbol, placed per the locale's
      # `number.currency.format.format` ("%u%n" → "€10.00", "%n %u" → "10,00 €").
      # A malformed code renders the bare number rather than raising.
      def currency(value, code, minimum_fraction_digits: nil, maximum_fraction_digits: nil,
                   use_grouping: true, **_ignored)
        n = coerce_number(value)
        return special(n) if n.nil? || !n.finite?

        iso = code.to_s.upcase
        return number(n) unless iso.match?(/\A[A-Z]{3}\z/)

        minor = FormatData::CURRENCY_DIGITS.fetch(iso, 2)
        min, max = fraction_digits(minimum_fraction_digits, maximum_fraction_digits, minor, minor)
        amount = digits(n.abs, min, max, use_grouping)
        unit   = FormatData::CURRENCY_SYMBOLS.fetch(iso, iso)
        pattern = i18n_string("number.currency.format.format") || "%u%n"
        # A bare ISO code never touches the digits ("CHF 1.00", as Intl renders
        # it), even under a symbol-hugging locale pattern like en's "%u%n".
        pattern = pattern.sub("%u%n", "%u %n").sub("%n%u", "%n %u") if unit.match?(/\A[A-Z]+\z/)
        body = pattern.sub("%u", unit).sub("%n", amount).strip
        n.negative? && amount.match?(/[1-9]/) ? "-#{body}" : body
      rescue StandardError
        value.to_s
      end

      # Join items in the locale: `type: :conjunction` (default, "a, b and c"
      # — "a, b, and c" in English, as Intl and Rails' to_sentence render it),
      # `:disjunction` ("a, b or c"), or `:unit` ("a, b, c").
      def list(items, type: :conjunction, **_ignored)
        arr = (items.respond_to?(:to_a) ? items.to_a : [items]).map(&:to_s)
        return arr.first.to_s if arr.length <= 1

        case type.to_s
        when "unit" then arr.join(", ")
        when "disjunction" then join_list(arr, :or)
        else conjunction(arr)
        end
      rescue StandardError
        items.to_s
      end

      # "3 days ago" / "in 2 hours" / "yesterday". Pass a date (Time, Date,
      # epoch ms, ISO string — the unit is picked from its distance to `now:`,
      # default Time.now) or an amount with `unit:` (`relative(-3, unit: :day)`).
      # `numeric: :auto` (default) uses words where the locale has them
      # ("yesterday", "last month", "now"); `numeric: :always` never does.
      def relative(value, unit: nil, now: nil, numeric: :auto, **_ignored)
        if unit
          u = normalize_unit(unit)
          n = coerce_number(value)
          return value.to_s unless u && n && n.finite?

          return phrase(n, u, numeric)
        end

        target = coerce_time(value)
        ref    = now.nil? ? Time.now : coerce_time(now)
        return INVALID_DATE unless target && ref

        diff = to_seconds(target) - to_seconds(ref)
        RELATIVE_UNITS.each do |u, secs|
          next unless diff.abs >= secs || u == "second"

          # Math.round semantics (half up toward +∞), as sdk-ts does.
          return phrase((diff / secs.to_f + 0.5).floor, u, numeric)
        end
      rescue StandardError
        INVALID_DATE
      end

      private

      # ---- value coercion ----------------------------------------------------

      def coerce_time(value)
        case value
        when ::Time, ::DateTime, ::Date then value
        when ::Numeric
          value.to_f.finite? ? ::Time.at(value.to_r / 1000) : nil
        when ::String
          s = value.strip
          return ::Date.iso8601(s) if s.match?(/\A\d{4}-\d{2}-\d{2}\z/)

          begin
            ::Time.iso8601(s)
          rescue ArgumentError
            ::Time.parse(s)
          end
        else
          value.respond_to?(:to_time) ? value.to_time : nil
        end
      rescue ArgumentError, RangeError, TypeError
        nil
      end

      def coerce_number(value)
        case value
        when ::Integer, ::Float, ::Rational then value
        when ::Numeric then value.to_r
        when ::String then Float(value.strip, exception: false)
        end
      end

      def special(n)
        return "NaN" if n.nil? || (n.is_a?(Float) && n.nan?)

        n.positive? ? "∞" : "-∞"
      end

      def to_seconds(t)
        (t.is_a?(::Date) ? t.to_time : t).to_r
      end

      def in_zone(t, zone)
        return t if zone.nil? || t.is_a?(::Date) && !t.is_a?(::DateTime)

        t = t.to_time if t.is_a?(::DateTime)
        z = zone.to_s
        if %w[UTC Etc/UTC GMT Z].include?(z) then t.getutc
        elsif (m = z.match(/\A([+-])(\d{2}):?(\d{2})\z/)) then t.getlocal("#{m[1]}#{m[2]}:#{m[3]}")
        elsif t.respond_to?(:in_time_zone) then t.in_time_zone(z)
        else t
        end
      rescue StandardError
        t
      end

      # ---- ::I18n locale data ------------------------------------------------

      # The ::I18n locale to read `key` from: this locale or its bare language,
      # and only when ::I18n holds that key for it WITHOUT falling back to
      # another language (a fallbacks backend would happily answer a Russian
      # page with English separators).
      def i18n_locale_for(key)
        return nil unless defined?(::I18n) && ::I18n.respond_to?(:exists?)

        [@locale, @lang].uniq.each do |cand|
          sym = cand.to_sym
          begin
            return sym if ::I18n.exists?(key, locale: sym, fallback: false)
          rescue StandardError
            # ::I18n::InvalidLocale under enforce_available_locales — the
            # regional tag may be unknown while its bare language is not.
            next
          end
        end
        nil
      end

      def i18n_string(key)
        loc = i18n_locale_for(key)
        return nil unless loc

        v = ::I18n.t(key, locale: loc, fallback: false)
        v.is_a?(String) ? v : nil
      rescue StandardError
        nil
      end

      # Format `obj` with an ::I18n format name or strftime string under
      # `scope` ("date" / "time"), falling back to plain strftime.
      def localize(obj, format, scope, neutral)
        if format.is_a?(String)
          # A strftime string: ::I18n.l translates %b/%B, %a/%A and %p from the
          # locale's names — but only use it when the locale HAS the names the
          # string asks for; ::I18n renders a missing one as "Translation
          # missing: …" text instead of raising.
          needs = { /%-?[bB]/ => "date.month_names", /%-?[aA]/ => "date.day_names", /%-?[pP]/ => "time.am" }
          keys  = needs.select { |re, _| format.match?(re) }.values
          loc   = i18n_locale_for(keys.first || "date.month_names")
          loc   = nil if loc && keys.any? { |k| !::I18n.exists?(k, locale: loc, fallback: false) }
          return loc ? ::I18n.l(obj, format: format, locale: loc) : obj.strftime(format)
        end

        name = (format || :default).to_sym
        loc  = i18n_locale_for("#{scope}.formats.#{name}")
        loc ? ::I18n.l(obj, format: name, locale: loc) : obj.strftime(neutral)
      rescue StandardError
        obj.strftime(neutral)
      end

      # CLDR: the 12-hour clock is the default in English outside the British
      # Isles (and a handful of other locales not covered here).
      def twelve_hour_locale?
        return false unless @lang == "en"

        region = @locale.split(/[-_]/)[1].to_s.upcase
        !%w[GB IE].include?(region)
      end

      # ---- numbers -----------------------------------------------------------

      def fraction_digits(min, max, default_min, default_max)
        min = min.nil? ? nil : min.to_i.clamp(0, 20)
        max = max.nil? ? nil : max.to_i.clamp(0, 20)
        min ||= max.nil? ? default_min : [default_min, max].min
        max ||= [default_max, min].max
        [min, [max, min].max]
      end

      # Round half away from zero on the DECIMAL value (as Intl does) — via
      # Rational so 1.0005 rounds to 1.001, not the 1.0 binary floats give.
      def digits(n, min, max, grouping)
        r = n.is_a?(Float) ? Rational(n.to_s) : n.to_r
        r = r.round(max, half: :up)
        scale = 10**max
        scaled = (r.abs * scale).round
        int_part = (scaled / scale).to_s
        frac = max.zero? ? "" : (scaled % scale).to_s.rjust(max, "0")
        frac = frac.sub(/0+\z/, "").ljust(min, "0")

        separator = i18n_string("number.format.separator") || "."
        delimiter = grouping ? (i18n_string("number.format.delimiter") || ",") : ""
        int_part = int_part.reverse.scan(/\d{1,3}/).join(delimiter.reverse).reverse unless delimiter.empty?
        out = frac.empty? ? int_part : "#{int_part}#{separator}#{frac}"
        r.negative? && scaled.positive? ? "-#{out}" : out
      end

      # ---- lists -------------------------------------------------------------

      def conjunction(arr)
        # The connectors Rails' Array#to_sentence reads — rails-i18n ships them
        # for most locales, so an app's own locale data wins over our table.
        key = "support.array.last_word_connector"
        if (loc = i18n_locale_for(key))
          words = ::I18n.t("support.array.words_connector", locale: loc, fallback: false)
          two   = ::I18n.t("support.array.two_words_connector", locale: loc, fallback: false)
          last  = ::I18n.t(key, locale: loc, fallback: false)
          if [words, two, last].all?(String)
            return arr.length == 2 ? "#{arr[0]}#{two}#{arr[1]}" : "#{arr[0..-2].join(words)}#{last}#{arr[-1]}"
          end
        end
        join_list(arr, :and)
      end

      def join_list(arr, kind)
        data = FormatData::LIST[@lang] || FormatData::LIST["en"]
        word = data[kind]
        sep  = data[:sep] || ", "
        if data[:tight]
          return "#{arr[0]}#{word}#{arr[1]}" if arr.length == 2

          return "#{arr[0..-2].join(sep)}#{word}#{arr[-1]}"
        end
        return "#{arr[0]} #{word} #{arr[1]}" if arr.length == 2

        region = @locale.split(/[-_]/)[1].to_s.upcase
        serial = data[:serial_comma] && !Array(data[:no_serial_regions]).include?(region)
        comma  = serial ? sep.rstrip : ""
        "#{arr[0..-2].join(sep)}#{comma} #{word} #{arr[-1]}"
      end

      # ---- relative ----------------------------------------------------------

      def normalize_unit(unit)
        u = unit.to_s.downcase.sub(/s\z/, "")
        FormatData::UNITS.include?(u) ? u : nil
      end

      def phrase(amount, unit, numeric)
        data = FormatData::RELATIVE[@lang] || FormatData::RELATIVE["en"]
        if numeric.to_s != "always" && amount == amount.to_i
          word = data.dig(:auto, unit, amount.to_i)
          return word if word
        end

        forms = data[:units][unit]
        noun  = forms[Plurals.category(@lang, amount.abs)] || forms["other"]
        n     = number(amount.abs)
        (amount.negative? ? data[:past] : data[:future]) % { n: n, unit: noun }
      end
    end
  end
end
