require_relative "../engine"
require_relative "../sdk/see"

module Shipeasy
  class Engine
    # The errors module's engine methods: see() structured error reporting and
    # framework backtrace cleaning. Mixed into Shipeasy::Engine by
    # `require "shipeasy/errors"`.
    module ErrorsMethods
      # Report a caught exception (or thrown non-exception). Fire-and-forget;
      # never blocks or throws into the request path. Terminate with
      # `.to(outcome)`:
      #
      #   client.see(e).causes_the("checkout").to("use cached prices")
      def see(problem)
        See::Chain.new(problem, method(:dispatch_see))
      end

      # Report a non-exception problem. The name is a stable fingerprint key —
      # put variable data in `.extras`, never in the name.
      def see_violation(name)
        See::Chain.new(See::Violation.new(name), method(:dispatch_see))
      end
      alias seeViolation see_violation

      # Mark an exception as expected control flow — reports nothing. Returns a
      # `.because(reason)` tail (with optional `.extras` for local debug only).
      def control_flow_exception(err)
        See::ControlFlowChain.new(err)
      end
      alias controlFlowException control_flow_exception

      private

      def setup_module_state
        super
        # Per-process spam guard, bound here so repeated reports of the same
        # issue collapse to one send. See see_event.rb.
        @see_limiter = See::Limiter.new
      end

      # Build the wire event and fire-and-forget POST it to /collect. No-op in
      # test mode (mirrors track). Spam-guarded. Never raises into caller code.
      def dispatch_see(built)
        return if @offline

        ev = See.build_event(
          built.problem,
          built.subject,
          built.outcome,
          strip_private(built.extras),
          sdk_version: Shipeasy::SDK::VERSION,
          env: @env,
          backtrace_cleaner: see_backtrace_cleaner,
          correlation_id: See::Context.correlation_id,
        )
        return unless @see_limiter.should_send?(ev)

        send_collect(JSON.generate({ events: [ev] }), "see() send")
      rescue => e
        Shipeasy::Logging.error "[shipeasy] see() failed: #{e.message}"
      end

      # The framework-provided backtrace cleaner used to strip gem/framework
      # frames from see() stacks, or nil to send the raw backtrace. Resolved
      # lazily (not memoized) because Rails installs its cleaner during boot,
      # which can finish after Shipeasy.configure runs. Today the only supported
      # cleaner is Rails' own `ActiveSupport::BacktraceCleaner` — we leverage it
      # rather than reimplementing the app-vs-gem frame rules ourselves. Returns
      # nil when disabled (c.clean_backtrace = false) or when not running under
      # Rails.
      def see_backtrace_cleaner
        return nil unless @clean_backtrace
        return nil unless defined?(::Rails) && ::Rails.respond_to?(:backtrace_cleaner)

        cleaner = ::Rails.backtrace_cleaner
        return nil unless cleaner.respond_to?(:clean)

        ->(bt) { cleaner.clean(bt) }
      rescue StandardError
        # Rails present but the cleaner blew up while resolving: fall back to raw.
        nil
      end
    end
    include ErrorsMethods
  end
end
