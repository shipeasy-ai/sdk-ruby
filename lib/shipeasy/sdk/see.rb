# see — shipeasy error. Structured error reporting for the server SDK.
#
# Mirrors `@shipeasy/sdk` (packages/ts-sdk/src/see/core.ts) and the Python
# reference (packages/server-sdks/sdk-python/shipeasy/_see.py). Every handled
# exception documents its product *consequence*, not just its stack:
#
#   begin
#     charge_card(order)
#   rescue => e
#     Shipeasy::SDK.see(e).causes_the("checkout").to("use the backup processor")
#   end
#
# Dispatch model (differs from TS, which uses a microtask): `.to(outcome)` is
# the terminal — it builds the wire event and fire-and-forgets the POST to
# /collect. `causes_the` and `.to` are two halves of one sentence and must stay
# adjacent, so pass the extras inline on the terminal:
#
#   client.see(e).causes_the("checkout").to("use cached prices")
#   client.see(e).causes_the("checkout").to("use cached prices", { order_id: oid })
#
# `extras` remains a chainable setter callable before `.to`, but do NOT wedge it
# between the subject and the outcome — it splits the consequence in half and is
# hard to read.
#
# `.extras` chained AFTER `.to` is ignored with a warning (the report already
# went out) — it never raises into the rescue block, but its extras are dropped.
#
# To attach context from anywhere in a request without threading it into the
# rescue block, use the ambient buffer (see `Context` below):
# `Shipeasy.add_extras(order_id: oid)` merges into EVERY see() report that fires
# later in the same request. It is fiber-local (concurrent requests never bleed)
# and the Rack middleware clears it at the end of each request.
#
# If you don't know the consequence of an exception, don't catch it.

require_relative "see_event"

# The fluent chains below are the errors module; the wire event, limiter,
# context and NullChain they build on are core (see_event.rb).
module Shipeasy
  module SDK
    module See
      # ---- Fluent chains ----

      # Accumulates consequence + extras; `.to(outcome)` dispatches once.
      class Chain
        def initialize(problem, dispatch)
          @problem  = problem
          @dispatch = dispatch
          @subject  = nil
          @outcome  = nil
          @extras   = nil
          @done     = false
        end

        def causes_the(subject)
          @subject = subject.to_s
          self
        end
        alias causesThe causes_the

        # Attach debugging metadata. Chainable — call repeatedly (keys merge,
        # later wins) *before* `.to`. Called after `.to` it is a no-op with a
        # warning: the report already shipped, so there is nothing to amend and,
        # crucially, it must not raise into the caller's rescue block. Use
        # `.to(outcome, extras)` or `Shipeasy.add_extras` for late/scattered
        # context instead.
        def extras(extras)
          if @done
            Shipeasy::Logging.warn(
              "[shipeasy] see() .extras(...) called after .to(...) is ignored — " \
              "pass extras to .to(outcome, extras) or call .extras before .to"
            )
            return self
          end
          merge_extras(extras)
          self
        end

        # Terminal: build the event and fire-and-forget the report. Idempotent.
        # `extras` may be passed inline here as the trailing form
        # `.to(outcome, { order_id: oid })` — merged like a final `.extras` call.
        # Returns self so a stray trailing `.extras` chains harmlessly.
        def to(outcome, extras = nil)
          return self if @done

          merge_extras(extras) unless extras.nil?
          @done = true
          @outcome = outcome.to_s
          begin
            @dispatch.call(
              Built.new(@problem, @subject || DEFAULT_SUBJECT, @outcome.empty? ? DEFAULT_OUTCOME : @outcome, resolved_extras)
            )
          rescue StandardError
            # Reporting must never raise into caller code.
            nil
          end
          self
        end

        private

        def merge_extras(extras)
          return unless extras.is_a?(Hash) && !extras.empty?

          @extras = (@extras || {}).merge(extras)
        end

        # The chain's own extras merged OVER the ambient per-request buffer, so a
        # chained key of the same name wins over an ambient one. Keys normalized
        # to strings only when a merge actually happens; sanitize_extras
        # stringifies the rest at build time.
        def resolved_extras
          ambient = Context.current
          return @extras if ambient.empty?
          return ambient if @extras.nil? || @extras.empty?

          out = ambient.dup
          @extras.each { |k, v| out[k.to_s] = v }
          out
        end
      end

      # Plain carrier of a finalized chain handed to the client dispatcher.
      Built = Struct.new(:problem, :subject, :outcome, :extras)

      # `control_flow_exception(e).because("because ...")` — marks the exception
      # expected and reports NOTHING. `.extras` is stored for local debugging
      # only (an expected exception is never transmitted).
      class ControlFlowChain
        def initialize(err)
          @err = err
        end

        def because(reason)
          See.mark_expected(@err, reason)
          ControlFlowTail.new(@err, reason)
        end
      end

      class ControlFlowTail
        def initialize(err, reason)
          @err = err
          @reason = reason
        end

        def extras(extras)
          See.mark_expected(@err, @reason, extras)
          self
        end
      end
    end
  end
end
