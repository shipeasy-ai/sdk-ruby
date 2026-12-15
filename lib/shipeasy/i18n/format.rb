require "time"
require "date"

module Shipeasy
  module I18n
    # Locale-bound formatters for server-written copy — emails, SMS, PDFs,
    # notification text. The Ruby counterpart of `i18n.format` in the
    # TypeScript SDK, with the same defaults, so a string formatted on the
    # server reads the same as one formatted in the browser:
    #
    #   Shipeasy::I18n.format.date(order.created_at, profile: "ru:prod")   # "11.12.2026"
    #   Shipeasy::I18n.format.currency(10, "EUR", profile: "de:prod")      # "10,00 €"
    #   Shipeasy::I18n.format.list(%w[SMS email], profile: "ru:prod")      # "SMS и email"
    #   Shipeasy::I18n.format.relative(-3, unit: :day, profile: "ru:prod") # "3 дня назад"
    #
    # The locale comes from the profile name (`<locale>:<env>`), as the CDN
    # loader and the TS SDK read it; `profile:` defaults to `config.profile`
    # and `locale:` overrides both. A locale CLDR has no data for falls back to
    # its language (`pt-BR` → `pt`), then to `en`. Locale data comes from the
    # `twitter_cldr` gem (ICU's CLDR tables), loaded on the first call.
    #
    # Never raises on bad input: an unparseable date renders "Invalid Date",
    # like `Date#toLocaleString` in the browser.
    def format
      Formatter
    end
    module_function :format

    # The BCP 47 locale a profile renders in (`"ru:prod"` → `"ru"`,
    # `"pt-BR:prod"` → `"pt-BR"`), defaulting to `config.profile`; `"en"` when
    # the profile names no locale (a custom `marketing` profile). Same rule as
    # `i18n.locale` in the TS SDK and the CDN loader, so code that hands the
    # locale to another library (`I18n.l`, a PDF renderer) agrees with what
    # `t` and `format` render. Needs no network and no CLDR data.
    def locale(profile: nil)
      Formatter.locale_from_profile(profile || Shipeasy.config.profile) || "en"
    end
    module_function :locale

    module Formatter
      module_function

      INVALID_DATE = "Invalid Date".freeze

      # Same rule as the TS SDK's localeFromProfile and the CDN loader: a
      # profile whose head isn't BCP 47-shaped (a custom `marketing` profile)
      # names no locale.
      LOCALE_TAG = /\A[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*\z/.freeze

      # Largest unit first; a date is shown in the first unit it reaches one of
      # (same table as the TS SDK).
      RELATIVE_UNITS = [
        [:year, 365 * 24 * 3600],
        [:month, 30 * 24 * 3600],
        [:week, 7 * 24 * 3600],
        [:day, 24 * 3600],
        [:hour, 3600],
        [:minute, 60],
        [:second, 1],
      ].freeze

      DATE_STYLES = %i[short medium long full].freeze

      # The locale tag a profile serves (`"pt-BR:prod"` → `"pt-BR"`), or nil.
      def locale_from_profile(profile)
        head = profile.to_s.split(":").first.to_s
        LOCALE_TAG.match?(head) ? head : nil
      end

      # A date in the profile's locale. Default: the locale's numeric date
      # ("12/11/2026", "11.12.2026"). `date_style:` :short / :medium / :long /
      # :full picks a CLDR style, like JS `dateStyle`.
      #
      # Or name the fields, with the same keys and values as
      # `Intl.DateTimeFormat` options, so the server renders what the browser
      # does:
      #
      #   date(t, weekday: :short, month: :short, day: :numeric) # "Mon, Dec 21"
      #   date(t, month: :short, day: :numeric)                  # "Dec 21"
      #
      # `weekday` / `era` (:narrow, :short, :long), `year` / `day` / `hour` /
      # `minute` / `second` (:numeric, :"2-digit"), `month` (also :narrow,
      # :short, :long), `hour12` (true / false; default the locale's clock).
      # `skeleton:` takes a CLDR skeleton directly (`"MMMEd"`).
      def date(value, profile: nil, locale: nil, date_style: nil, time_zone: nil, skeleton: nil, **fields)
        t = to_time(value, time_zone)
        return INVALID_DATE unless t

        loc = resolve(profile, locale)
        sk = skeleton || skeleton_from(fields, loc)
        return format_skeleton(t, sk, loc) if sk

        ld = localize_time(t, loc).to_date
        style = DATE_STYLES.include?(date_style&.to_sym) ? date_style.to_sym : nil
        style ? ld.public_send("to_#{style}_s") : ld.to_additional_s("yMd")
      end

      # Time of day in the profile's locale. Default: hour and minute ("12:00
      # PM", "12:00"). `time_style:` :short / :medium / :long / :full picks a
      # CLDR style, like JS `timeStyle`. Takes the same `Intl.DateTimeFormat`
      # field options and `skeleton:` as `date` (`time(t, hour: :numeric)` →
      # "12 PM").
      def time(value, profile: nil, locale: nil, time_style: nil, time_zone: nil, skeleton: nil, **fields)
        t = to_time(value, time_zone)
        return INVALID_DATE unless t

        loc = resolve(profile, locale)
        sk = skeleton || skeleton_from(fields, loc)
        return format_skeleton(t, sk, loc) if sk

        lt = localize_time(t, loc).to_time
        style = DATE_STYLES.include?(time_style&.to_sym) ? time_style.to_sym : :short
        lt.public_send("to_#{style}_s")
      end

      # A number in the profile's locale ("1 234 567,5"). Rounds to
      # `maximum_fraction_digits` (default 3, as `Intl.NumberFormat`).
      # `style: :percent` multiplies by 100 ("26%", default 0 fraction digits).
      def number(value, profile: nil, locale: nil, style: :decimal,
                 minimum_fraction_digits: nil, maximum_fraction_digits: nil)
        loc = resolve(profile, locale)
        num = numeric(value)
        if style.to_s == "percent"
          scaled = num * 100
          digits = fraction_digits(scaled, minimum_fraction_digits || 0, maximum_fraction_digits || 0)
          rounded = scaled.round(digits)
          digits.zero? ? rounded.round.localize(loc).to_percent.to_s : rounded.to_f.localize(loc).to_percent.to_s(precision: digits)
        else
          digits = fraction_digits(num, minimum_fraction_digits || 0, maximum_fraction_digits || 3)
          rounded = num.round(digits)
          digits.zero? ? rounded.round.localize(loc).to_s : rounded.to_f.localize(loc).to_s(precision: digits)
        end
      end

      # A money amount in the profile's locale: `currency(10, "EUR")` →
      # "€10.00" / "10,00 €". Uses the currency's own minor units (JPY → 0).
      def currency(value, currency, profile: nil, locale: nil)
        numeric(value).localize(resolve(profile, locale)).to_currency.to_s(currency: currency.to_s.upcase)
      end

      # A list in the profile's locale. Default `type: :conjunction` ("a, b
      # and c"); `:disjunction` ("a, b or c") and `:unit` ("a, b, c") as in
      # `Intl.ListFormat`. `style:` :long (default) / :short / :narrow.
      def list(items, profile: nil, locale: nil, type: :conjunction, style: :long)
        items = Array(items).map(&:to_s)
        base = { "conjunction" => "standard", "disjunction" => "or", "unit" => "unit" }.fetch(type.to_s, "standard")
        key = style.to_s == "long" ? base : "#{base}-#{style}"
        key = "default" if key == "standard"
        formatter = TwitterCldr::Formatters::ListFormatter.new(resolve(profile, locale))
        formatter.format(items, key.to_sym)
      rescue StandardError
        TwitterCldr::Formatters::ListFormatter.new(resolve(profile, locale)).format(items, :default)
      end

      # "3 days ago" / "in 2 hours" in the profile's locale. Pass a date (the
      # unit is picked from its distance to `now:`, default the current time)
      # or an amount with `unit:` (`relative(-3, unit: :day)`). Default
      # `numeric: :auto`, so a day back reads "yesterday"; `numeric: :always`
      # gives "1 day ago". `style:` :long (default) / :short / :narrow.
      def relative(value, profile: nil, locale: nil, unit: nil, now: nil, numeric: :auto, style: :long)
        loc = resolve(profile, locale)
        if unit
          amount = numeric(value)
          unit = unit.to_s.sub(/s\z/, "").to_sym
        else
          target = to_time(value, nil)
          ref = now.nil? ? Time.now : to_time(now, nil)
          return INVALID_DATE unless target && ref

          diff = target.to_f - ref.to_f
          unit, size = RELATIVE_UNITS.find { |(u, s)| diff.abs >= s || u == :second }
          amount = (diff / size).round
        end
        relative_phrase(amount, unit, loc, numeric.to_s != "always", style.to_s)
      end

      # ---- internals --------------------------------------------------------

      # `Intl.DateTimeFormat` field options → CLDR skeleton symbols. Order is
      # the canonical skeleton order (era, year, month, weekday, day, time).
      INTL_FIELDS = {
        era: ["G", { "narrow" => 5, "short" => 1, "long" => 4 }],
        year: ["y", { "numeric" => 1, "2-digit" => 2 }],
        month: ["M", { "numeric" => 1, "2-digit" => 2, "short" => 3, "long" => 4, "narrow" => 5 }],
        weekday: ["E", { "short" => 3, "long" => 4, "narrow" => 5 }],
        day: ["d", { "numeric" => 1, "2-digit" => 2 }],
        hour: ["j", { "numeric" => 1, "2-digit" => 2 }],
        minute: ["m", { "numeric" => 1, "2-digit" => 2 }],
        second: ["s", { "numeric" => 1, "2-digit" => 2 }],
      }.freeze

      # Pattern letters a skeleton field may appear as in a CLDR pattern
      # (stand-alone month `L`, stand-alone weekday `c`).
      PATTERN_ALIASES = { "M" => "ML", "E" => "Ec", "y" => "y", "d" => "d", "G" => "G",
                          "h" => "hK", "H" => "Hk", "m" => "m", "s" => "s" }.freeze

      # A CLDR skeleton ("MMMEd") from Intl-style options, or nil when none
      # were given. A value Intl doesn't know is ignored; an unknown option
      # name raises ArgumentError, as any unknown keyword would.
      def skeleton_from(fields, loc)
        unknown = fields.keys.map(&:to_sym) - INTL_FIELDS.keys - [:hour12]
        raise ArgumentError, "unknown format option(s): #{unknown.join(", ")}" unless unknown.empty?

        sk = +""
        INTL_FIELDS.each do |name, (letter, widths)|
          width = widths[fields[name].to_s]
          next unless width

          letter = hour_letter(fields[:hour12], loc) if letter == "j"
          sk << letter * width
        end
        sk.empty? ? nil : sk
      end

      def hour_letter(hour12, loc)
        return "h" if hour12 == true
        return "H" if hour12 == false

        gregorian(loc)[:formats][:time][:short][:pattern].include?("H") ? "H" : "h"
      end

      def gregorian(loc)
        TwitterCldr.get_locale_resource(loc, :calendars)[loc][:calendars][:gregorian]
      end

      # {"M" => 3, "E" => 3, "d" => 1} for "MMMEd".
      def skeleton_fields(skeleton)
        skeleton.to_s.scan(/(([A-Za-z])\2*)/).each_with_object({}) { |(run, l), h| h[l] = run.length }
      end

      # Format a time with the locale's pattern for `skeleton`, matched the way
      # ICU's DateTimePatternGenerator does it: pick the available format with
      # the same fields (text vs numeric month kept apart), then stretch each
      # field to the width asked for, so "MMMMEEEEd" uses the "MMMEd" pattern
      # with a long month and weekday ("Monday, December 21").
      def format_skeleton(t, skeleton, loc)
        want = skeleton_fields(skeleton)
        formats = gregorian(loc)[:additional_formats]
        best = nil
        formats.each do |key, pattern|
          have = skeleton_fields(key)
          next unless have.keys.sort == want.keys.sort

          score = want.sum do |l, w|
            hw = have[l]
            (l == "M" && (w >= 3) != (hw >= 3) ? 100 : 0) + (w - hw).abs
          end
          best = [score, key, pattern] if best.nil? || score < best[0]
        end
        wall = Time.utc(t.year, t.month, t.day, t.hour, t.min, t.sec)
        return wall.localize(loc).to_additional_s(skeleton) unless best

        render_pattern(stretch(best[2], skeleton_fields(best[1]), want), wall, loc)
      rescue StandardError
        localize_time(t, loc).to_date.to_additional_s("yMd")
      end

      # Widen/narrow each field in a CLDR pattern to the requested width,
      # leaving quoted literals ('г.') alone.
      def stretch(pattern, have, want)
        pattern.split(/('[^']*')/).map do |part|
          next part if part.start_with?("'")

          want.reduce(part) do |acc, (l, w)|
            next acc if have[l] == w

            letters = PATTERN_ALIASES.fetch(l, l)
            acc.gsub(/([#{letters}])\1*/) { |run| run[0] * w }
          end
        end.join
      end

      def render_pattern(pattern, wall, loc)
        reader = TwitterCldr::DataReaders::DateTimeDataReader.new(
          loc, type: :additional, additional_format: "yMd", calendar_type: :gregorian
        )
        tokens = reader.tokenizer.full_tokenize(pattern)
        reader.formatter.format(tokens, wall.to_datetime, calendar_type: :gregorian, timezone: "UTC")
      end


      def resolve(profile, locale)
        load_cldr
        tag = locale&.to_s
        tag = nil if tag && tag.empty?
        tag ||= locale_from_profile(profile || Shipeasy.config.profile)
        supported_locale(tag)
      end

      def supported_locale(tag)
        return :en unless tag

        candidates = [tag, tag.split("-").first]
        candidates.each do |c|
          sym = TwitterCldr.convert_locale(c.to_sym)
          return sym if TwitterCldr.supported_locale?(sym)
        end
        :en
      end

      def load_cldr
        return if defined?(::TwitterCldr::Formatters::ListFormatter)

        begin
          require "twitter_cldr"
        rescue LoadError => e
          raise LoadError, "Shipeasy::I18n number/date formatting (format, and the ICU {n, number} / " \
                           "plural # / {d, date} arguments in t) needs the `twitter_cldr` gem — add " \
                           "`gem \"twitter_cldr\"` to your Gemfile. (#{e.message})"
        end
      end

      def numeric(value)
        value.is_a?(Numeric) ? value : Float(value)
      end

      def fraction_digits(num, min, max)
        max = [max, min].max
        rounded = num.round(max)
        actual = rounded.is_a?(Integer) ? 0 : rounded.to_s.split(".")[1].to_s.sub(/0+\z/, "").length
        actual = max if actual > max # float noise / exponent forms
        [actual, min].max
      end

      def to_time(value, time_zone)
        t = case value
            when Time then value
            when DateTime then value.to_time
            when Date then Time.utc(value.year, value.month, value.day)
            when Numeric then Time.at(value / 1000.0) # epoch ms, as `new Date(ms)`
            when String then Time.parse(value)
            else value.respond_to?(:to_time) ? value.to_time : nil
            end
        return nil unless t

        if time_zone
          t = t.respond_to?(:in_time_zone) ? t.in_time_zone(time_zone) : t.getlocal(time_zone)
        end
        t
      rescue ArgumentError, TypeError, RangeError
        nil
      end

      # twitter_cldr renders a Time in UTC. Hand it the wall-clock fields of
      # the caller's own zone instead, so `9:05 +03:00` renders "9:05".
      def localize_time(t, loc)
        wall = Time.utc(t.year, t.month, t.day, t.hour, t.min, t.sec)
        wall.localize(loc)
      end

      def relative_phrase(amount, unit, loc, auto, style)
        fields = TwitterCldr.get_locale_resource(loc, :fields)[loc][:fields]
        field = fields[style == "long" ? unit : :"#{unit}-#{style}"] || fields[unit] || {}
        if auto && (amount.to_f % 1).zero?
          exact = (field[:relative] || fields.dig(unit, :relative) || {})[amount.to_i]
          return exact if exact
        end
        rt = field[:relative_time] || fields.dig(unit, :relative_time)
        return "#{amount} #{unit}" unless rt

        past = amount.negative? || (amount.zero? && (1.0 / amount.to_f).negative?)
        forms = rt[past ? :past : :future]
        abs = amount.abs
        rule = TwitterCldr::Formatters::Plurals::Rules.rule_for(abs, loc)
        pattern = forms[rule] || forms[:other]
        pattern.sub("{0}", abs.localize(loc).to_s)
      end
    end
  end
end
