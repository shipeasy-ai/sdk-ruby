require "time"
require "date"
require_relative "plurals"
require_relative "format"

module Shipeasy
  module I18n
    # Message formatting for `t` / `i18n_t` / the Rails backend — the ICU
    # MessageFormat subset every Shipeasy renderer implements identically: the
    # TypeScript SDK's `i18n.t()` (src/client/i18n-message.ts), the CDN loader's
    # `window.i18n.t`, and each server SDK. The cross-renderer contract is the
    # golden vectors in spec/fixtures/i18n-message-vectors.json (vendored
    # byte-for-byte from the shipeasy monorepo's
    # packages/core/src/i18n/__fixtures__/message-vectors.json — never edit the
    # copy).
    #
    #   {{name}}                         legacy interpolation (the value as text)
    #   {name}                           ICU simple argument (the value as text)
    #   {n, number}                      locale number; styles: integer, percent
    #   {d, date} / {d, time}            locale date / time of day; styles:
    #                                    short, medium, long, full
    #   {n, plural, [offset:k] =0 {…} one {…} other {…}}
    #   {n, selectordinal, one {#st} two {#nd} few {#rd} other {#th}}
    #   {g, select, female {…} male {…} other {…}}
    #   #                                inside a plural/selectordinal branch: the
    #                                    number (minus offset), locale-formatted
    #
    # Branch bodies are messages themselves, so blocks nest. Variable VALUES are
    # never parsed — a value containing braces renders as-is.
    #
    # Never raises. An argument whose variable is missing (nil/absent), whose
    # value can't be formatted, or whose block doesn't parse (unbalanced braces,
    # unknown type, no matching branch and no `other`) renders as its own source
    # text, verbatim — the rule `{{name}}` has always followed. Braces that don't
    # open an argument (`{"a":1}`, a lone `{`) are literal text. There is no
    # apostrophe quoting: `'{'` is a quote, a brace and a quote.
    #
    # Numbers and dates go through Shipeasy::I18n.format (CLDR via
    # twitter_cldr); plural categories come from Plurals.
    module Message
      module_function

      LOCALE_TAG = /\A[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*\z/.freeze

      # `ru:prod` → `ru`; a missing or malformed tag → `en`.
      def locale(tag)
        head = tag.to_s.split(":").first.to_s
        LOCALE_TAG.match?(head) ? head : "en"
      end

      # Format one message: interpolate `{{name}}` / `{name}` and expand ICU
      # number/date/time/plural/selectordinal/select arguments for `locale`
      # (a BCP 47 tag or a `<locale>:<env>` profile name).
      #
      # `rails: true` (the Rails I18n backend) leaves `%{name}` to Rails' own
      # interpolation: a `{` right after `%` never opens an argument.
      def format(message, variables, locale_tag, rails: false)
        return message unless message.is_a?(String) && message.include?("{")

        ctx = Ctx.new(variables.is_a?(Hash) ? variables : {}, locale(locale_tag), rails)
        render(message.chars, ctx, nil)
      rescue StandardError
        message
      end

      Ctx = Struct.new(:vars, :locale, :rails)

      DATE_STYLES = %w[short medium long full].freeze
      # The head of an argument: `name`, optionally `, type`, optionally `, rest`.
      ARG_HEAD = /\A[[:space:]]*(\w+)[[:space:]]*(?:,[[:space:]]*(\w+)[[:space:]]*(?:,(.*))?)?\z/m.freeze
      LEGACY_NAME = /\A\w+\z/.freeze
      WS = /[[:space:]]/.freeze

      def render(s, ctx, pound)
        out = +""
        i = 0
        n = s.length
        while i < n
          ch = s[i]
          if ch == "#" && pound
            out << pound
            i += 1
            next
          end
          if ch != "{" || (ctx.rails && i.positive? && s[i - 1] == "%")
            # Copy the run of plain text up to the next special character.
            j = i + 1
            j += 1 while j < n && s[j] != "{" && !(s[j] == "#" && pound)
            out << s[i...j].join
            i = j
            next
          end

          if (legacy = legacy_at(s, i))
            name, stop = legacy
            v = lookup(ctx.vars, name)
            out << (v.nil? ? s[i...stop].join : text(v))
            i = stop
            next
          end

          close = read_braced(s, i)
          rendered = close && render_arg(s[(i + 1)...(close - 1)].join, s[i...close].join, ctx, pound)
          if rendered
            out << rendered
            i = close
          else
            out << "{"
            i += 1
          end
        end
        out
      end

      # `{{name}}` at `i`: [name, index past it], or nil.
      def legacy_at(s, i)
        return nil unless s[i + 1] == "{"

        j = i + 2
        j += 1 while j < s.length && s[j].match?(/\w/)
        return nil if j == i + 2 || s[j] != "}" || s[j + 1] != "}"

        [s[(i + 2)...j].join, j + 2]
      end

      # Index just past the `}` closing the `{` at `open`, or nil if unbalanced.
      def read_braced(s, open)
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

      # The rendered argument; its source on any failure; nil when `body`
      # isn't an argument at all (the caller then treats `{` as text).
      def render_arg(body, source, ctx, pound)
        head = ARG_HEAD.match(body) or return nil
        name, type, rest = head.captures
        v = lookup(ctx.vars, name)
        return source if v.nil?

        style = rest.to_s.strip
        case type
        when nil
          rest.nil? ? text(v) : source
        when "number"
          num = to_number(v) or return source
          opts = case style
                 when "integer" then { maximum_fraction_digits: 0 }
                 when "percent" then { style: :percent }
                 else {}
                 end
          Formatter.number(num, locale: ctx.locale, **opts)
        when "date", "time"
          t = to_time(v) or return source
          st = DATE_STYLES.include?(style) ? style.to_sym : nil
          if type == "date"
            Formatter.date(t, locale: ctx.locale, date_style: st)
          else
            Formatter.time(t, locale: ctx.locale, time_style: st)
          end
        when "plural", "selectordinal"
          num = to_number(v)
          return source if num.nil? || rest.nil?

          parsed = parse_branches(rest, type == "plural") or return source
          branches, offset = parsed
          shown = num - offset
          category = if type == "plural"
                       Plurals.category(ctx.locale, shown)
                     else
                       Plurals.ordinal_category(ctx.locale, shown)
                     end
          chosen = branches["=#{text(num)}"] || branches[category] || branches["other"]
          return source unless chosen

          render(chosen.chars, ctx, Formatter.number(shown, locale: ctx.locale))
        when "select"
          return source if rest.nil?

          parsed = parse_branches(rest, false) or return source
          chosen = parsed[0][text(v)] || parsed[0]["other"]
          return source unless chosen

          render(chosen.chars, ctx, pound)
        else
          source
        end
      rescue StandardError
        source
      end

      # `selector {body}` pairs of a plural/select block as [branches, offset],
      # or nil if malformed. The first branch with a selector wins.
      def parse_branches(spec, allow_offset)
        s = spec.chars
        branches = {}
        offset = 0
        i = 0
        while i < s.length
          i += 1 while i < s.length && s[i].match?(WS)
          break if i >= s.length

          sel_start = i
          i += 1 while i < s.length && s[i] != "{" && !s[i].match?(WS)
          selector = s[sel_start...i].join
          if allow_offset && branches.empty? && selector.start_with?("offset:")
            k = js_number(selector[7..]) or return nil
            offset = k
            next
          end
          i += 1 while i < s.length && s[i].match?(WS)
          close = s[i] == "{" ? read_braced(s, i) : nil
          return nil if selector.empty? || close.nil?

          branches[selector] ||= s[(i + 1)...(close - 1)].join
          i = close
        end
        branches.empty? ? nil : [branches, offset]
      end

      def lookup(vars, name)
        return vars[name.to_sym] if vars.key?(name.to_sym)

        vars[name]
      end

      # The value as text, numbers the way JavaScript's String(n) writes them
      # (2.0 → "2"), so `=N` / select branches and `{n}` agree with the browser.
      def text(v)
        case v
        when Integer then v.to_s
        when Float
          v.finite? && v == v.floor && v.abs < 1e21 ? v.to_i.to_s : v.to_s
        when Numeric
          text(v.to_f)
        else v.to_s
        end
      end

      # A finite number from a Numeric or a numeric string ("2500", " 1.5 "),
      # else nil. Integral values come back as Integers.
      def to_number(v)
        n = case v
            when Integer then v
            when Numeric then v.to_f
            when String then v.strip.empty? ? nil : js_number(v)
            end
        return nil if n.nil? || (n.is_a?(Float) && !n.finite?)

        n.is_a?(Float) && n == n.floor && n.abs < 2**53 ? n.to_i : n
      end

      DECIMAL = /\A[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?\z/.freeze
      RADIX = { "x" => 16, "o" => 8, "b" => 2 }.freeze

      # JavaScript's Number(string): decimal, 0x/0o/0b, blank → 0; else nil.
      def js_number(str)
        s = str.to_s.strip
        return 0 if s.empty?
        return Float(s) if DECIMAL.match?(s)

        m = /\A0([xob])([0-9a-f]+)\z/i.match(s) or return nil
        Integer(m[2], RADIX.fetch(m[1].downcase))
      rescue ArgumentError
        nil
      end

      ISO = /\A(\d{4})-(\d\d)-(\d\d)(?:[T ](\d\d):(\d\d)(?::(\d\d)(\.\d+)?)?(Z|[+-]\d\d:?\d\d)?)?\z/i.freeze

      # A Time from a Time/Date/DateTime (or anything with #to_time, like
      # ActiveSupport::TimeWithZone), epoch milliseconds, or an ISO-8601
      # string; nil when it isn't one.
      def to_time(v)
        case v
        when Time then v
        when DateTime then v.to_time
        when Date then Time.utc(v.year, v.month, v.day)
        when Numeric
          f = v.to_f
          f.finite? && f.abs <= 8.64e15 ? Time.at(Rational(v) / 1000) : nil
        when String then parse_iso(v.strip)
        else v.respond_to?(:to_time) ? v.to_time : nil
        end
      rescue StandardError
        nil
      end

      # Same reading as JavaScript's Date: a date alone is UTC midnight, a
      # date-time with no offset is local time.
      def parse_iso(str)
        m = ISO.match(str) or return nil
        y, mo, d = m[1].to_i, m[2].to_i, m[3].to_i
        return nil unless Date.valid_date?(y, mo, d)
        return Time.utc(y, mo, d) unless m[4]

        h, mi, sec = m[4].to_i, m[5].to_i, m[6].to_i
        return nil if h > 23 || mi > 59 || sec > 59

        sec += Rational(m[7]) if m[7]
        zone = m[8]
        if zone.nil? then Time.new(y, mo, d, h, mi, sec)
        elsif zone.casecmp?("z") then Time.utc(y, mo, d, h, mi, sec)
        else Time.new(y, mo, d, h, mi, sec, zone.include?(":") ? zone : "#{zone[0, 3]}:#{zone[3, 2]}")
        end
      end
    end
  end
end
