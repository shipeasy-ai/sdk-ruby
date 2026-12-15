# see() wire format — the CORE half of structured error reporting.
#
# The `type: "error"` event shape accepted by POST /collect, the per-process
# spam limiter, the request-local context (correlation id + ambient extras
# buffer the Rack middleware clears per request), and the no-op chain the
# package-level facade hands back when no client / no errors module exists.
#
# It lives in core because core itself reports errors: the SDK self-monitoring
# channel (Shipeasy::SDK::InternalReport) builds the same event. The
# user-facing fluent API — `see(e).causes_the(...).to(...)`,
# `control_flow_exception` — is the errors module (sdk/see.rb, loaded by
# `require "shipeasy/errors"`).

require "thread"
require "json"
require_relative "version"

module Shipeasy
  module SDK
    module See
      # ---- Limits (mirror core.ts; kept in sync with the worker's /collect) ----
      SEE_MAX_MESSAGE     = 500
      SEE_MAX_STACK       = 8000
      SEE_MAX_SUBJECT     = 200 # used for subject, outcome, error_type
      SEE_MAX_EXTRA_VALUE = 200
      SEE_MAX_EXTRA_KEYS  = 20
      SEE_DEDUP_WINDOW_MS = 30_000
      SEE_MAX_PER_PROCESS = 25

      # Default consequence parts when a chain omits them.
      DEFAULT_SUBJECT = "app".freeze
      DEFAULT_OUTCOME = "hit an error".freeze

      # Marker attribute stamped onto an exception by control_flow_exception().
      EXPECTED_IVAR = :@__shipeasy_see_expected

      module_function

      def truncate(str, limit)
        s = str.to_s
        s.length <= limit ? s : s[0, limit]
      end

      # Drop nil values, keep only String/Numeric(finite)/boolean, truncate
      # string values to 200 chars, cap at 20 keys (insertion order). Returns
      # nil if nothing is kept. Keys are stringified.
      def sanitize_extras(extras)
        return nil unless extras.is_a?(Hash)
        return nil if extras.empty?

        out = {}
        extras.each do |k, v|
          break if out.size >= SEE_MAX_EXTRA_KEYS
          next if v.nil?

          case v
          when true, false
            out[k.to_s] = v
          when String
            out[k.to_s] = truncate(v, SEE_MAX_EXTRA_VALUE)
          when Numeric
            # Reject NaN / Infinity (not representable in JSON).
            next if v.respond_to?(:finite?) && !v.finite?

            out[k.to_s] = v
          else
            next
          end
        end
        out.empty? ? nil : out
      end

      # Best-effort stamp marking an exception as expected control flow.
      def mark_expected(err, because, extras = nil)
        mark = { "because" => because.to_s }
        clean = sanitize_extras(extras)
        mark["extras"] = clean if clean
        err.instance_variable_set(EXPECTED_IVAR, mark)
      rescue StandardError
        # Frozen / builtin objects that reject ivars: best effort only.
        nil
      end

      def expected?(err)
        err.instance_variable_defined?(EXPECTED_IVAR) &&
          !err.instance_variable_get(EXPECTED_IVAR).nil?
      rescue StandardError
        false
      end

      # A non-exception problem. The name is a stable fingerprint key — put
      # variable data in `.extras`, never in the name.
      class Violation
        attr_reader :name

        def initialize(name)
          @name = name.to_s
        end
      end

      # ---- Wire event construction ----

      # Build the type:"error" event accepted by POST /collect.
      #
      # `backtrace_cleaner` (optional) is a callable that takes the raw backtrace
      # array and returns an application-only subset (framework/gem frames
      # stripped) — e.g. `->(bt) { Rails.backtrace_cleaner.clean(bt) }`. It is
      # applied before the stack is joined; if it strips every frame (a stack
      # that is purely framework/gem code) we fall back to the raw backtrace so
      # an error is never left with an empty stack. We never invent the filtering
      # rules — the callable is supplied by the framework's own cleaner.
      def build_event(problem, subject, outcome, extras, sdk_version:, env:, backtrace_cleaner: nil,
                      correlation_id: nil)
        stack = nil

        if problem.is_a?(Violation)
          error_type = problem.name
          message    = problem.name
          kind       = "violation"
        elsif problem.is_a?(Exception)
          error_type = problem.class.name || "Error"
          message    = (problem.message.to_s.empty? ? error_type : problem.message)
          bt = clean_backtrace(problem.backtrace, backtrace_cleaner)
          stack = bt.join("\n") if bt && !bt.empty?
          kind = "caught"
        else
          error_type = "Error"
          message    = problem.to_s
          kind       = "caught"
        end

        ev = {
          "type"        => "error",
          "kind"        => kind,
          "error_type"  => truncate(error_type, SEE_MAX_SUBJECT),
          "message"     => truncate(message, SEE_MAX_MESSAGE),
          "subject"     => truncate(subject, SEE_MAX_SUBJECT),
          "outcome"     => truncate(outcome, SEE_MAX_SUBJECT),
          "side"        => "server",
          "sdk_version" => sdk_version,
          "ts"          => (Time.now.to_f * 1000).to_i,
        }
        ev["stack"] = truncate(stack, SEE_MAX_STACK) if stack
        clean = sanitize_extras(extras)
        ev["extras"] = clean if clean
        ev["env"] = env if env && !env.to_s.empty?
        corr = Context.clean_correlation(correlation_id)
        ev["correlation_id"] = corr if corr
        ev
      end

      # Apply the framework-provided backtrace cleaner to a raw backtrace,
      # returning an application-only frame array. No cleaner (or no backtrace)
      # ⇒ the input is returned untouched. If the cleaner raises, or strips every
      # frame, fall back to the raw backtrace — a cleaned-to-empty stack would
      # lose all debugging signal for an error that lives entirely in framework
      # code. Never raises.
      def clean_backtrace(bt, cleaner)
        return bt if cleaner.nil? || bt.nil? || bt.empty?

        cleaned = cleaner.call(bt)
        cleaned && !cleaned.empty? ? cleaned : bt
      rescue StandardError
        bt
      end

      # ---- Spam limiter (mirror SeeLimiter) ----

      # Per-process spam guard: identical events within 30s collapse to one
      # send; a hard cap bounds total sends. Thread-safe. The worker dedupes by
      # fingerprint anyway — this only bounds network chatter from a hot loop.
      class Limiter
        def initialize(max_per_process: SEE_MAX_PER_PROCESS, dedup_window_ms: SEE_DEDUP_WINDOW_MS)
          @max    = max_per_process
          @window = dedup_window_ms
          @last   = {}
          @sent   = 0
          @mutex  = Mutex.new
        end

        def should_send?(ev)
          @mutex.synchronize do
            return false if @sent >= @max

            key = [
              ev["kind"],
              ev["error_type"],
              ev["message"].to_s[0, 200],
              See.top_stack_line(ev["stack"]),
            ].join("|")
            now = (Time.now.to_f * 1000).to_i
            prev = @last[key]
            return false if prev && (now - prev) < @window

            @last[key] = now
            @sent += 1
            true
          end
        end
      end

      def top_stack_line(stack)
        return "" if stack.nil? || stack.empty?

        stack.each_line do |line|
          s = line.strip
          return s[0, 200] if s.start_with?("File ") || s.start_with?("at ") || s.include?("line ") || s.include?(":in ")
        end
        ""
      end

      # A no-op chain returned by the module-level see() when no client exists.
      # Every method returns self so the full grammar — including a trailing
      # `.extras` after `.to` — chains without ever raising.
      class NullChain
        def causes_the(_subject)
          self
        end
        alias causesThe causes_the

        def extras(_extras)
          self
        end

        def to(_outcome, _extras = nil)
          self
        end

        # Also stands in for a control_flow_exception tail when the errors
        # module is absent.
        def because(_reason)
          self
        end
      end

      # ---- Ambient per-request extras -------------------------------------

      # A per-request buffer of extras that merge into EVERY see() report firing
      # later in the same execution context. Lets a request attach context
      # (order id, route, tenant) from anywhere without threading it into the
      # rescue block: `Shipeasy.add_extras(order_id: oid)` here, and any
      # subsequent `see()` in this request carries it.
      #
      # Fiber-local (like AnonId), so concurrent requests never bleed into each
      # other. The Rack middleware clears it in an `ensure` at the end of each
      # request; outside a Rack request (jobs, scripts) call
      # `Shipeasy.clear_extras` yourself when a logical unit of work ends.
      #
      # Values are stored raw and sanitized (scalar-only, truncated, 20-key cap,
      # private-attribute stripped) at build time, exactly like chained extras.
      module Context
        THREAD_KEY = :shipeasy_see_ambient_extras
        CORRELATION_KEY = :shipeasy_see_correlation_id
        # Same shape the collector accepts; anything else is dropped, never sent.
        CORRELATION_RE = /\A[A-Za-z0-9-]{8,64}\z/.freeze

        module_function

        # The browser SDK mints one token per same-origin request and sends it
        # on `X-SE-Correlation`. Parking it here makes every see() fired while
        # serving that request carry it as `correlation_id`, which is what lets
        # the platform link the browser's error to this server exception.
        # Invalid / blank values clear it. Never raises.
        def correlation_id=(value)
          Thread.current[CORRELATION_KEY] = clean_correlation(value)
        end

        def correlation_id
          Thread.current[CORRELATION_KEY]
        end

        def clean_correlation(value)
          s = value.to_s.strip
          CORRELATION_RE.match?(s) ? s : nil
        rescue StandardError
          nil
        end

        # Merge fields into the current context's buffer (string keys, later
        # wins). Non-hash / empty input is ignored. Never raises.
        def add(extras)
          return unless extras.is_a?(Hash) && !extras.empty?

          buf = (Thread.current[THREAD_KEY] ||= {})
          extras.each { |k, v| buf[k.to_s] = v }
          nil
        rescue StandardError
          nil
        end

        # A copy of the current context's buffer, or {} when empty.
        def current
          buf = Thread.current[THREAD_KEY]
          buf.nil? || buf.empty? ? {} : buf.dup
        end

        # Drop the current context's buffer so extras never leak to the next
        # request handled by this thread/fiber.
        def clear
          Thread.current[THREAD_KEY] = nil
          Thread.current[CORRELATION_KEY] = nil
        end
      end
    end
  end
end
