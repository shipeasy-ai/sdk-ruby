require_relative "../logging"
require_relative "../modules"
require_relative "see_event"

module Shipeasy
  module SDK
    # Convenience constructor for a heavyweight Engine. Reads api_key + base_url
    # from the gem-wide config when omitted. Most apps should prefer
    # `Shipeasy.configure { … }` + `Shipeasy::Client.new(user)` instead.
    def self.new_client(api_key: Shipeasy.config.api_key, base_url: Shipeasy.config.base_url)
      Shipeasy::Engine.new(api_key: api_key, base_url: base_url)
    end

    # ---- see() module-level facade --------------------------------------
    #
    # Backed by a default client, registered when an Engine is constructed
    # (last constructed wins). Mirrors the package-level see() in the TS/Python
    # SDKs so callers can `Shipeasy::SDK.see(e).causes_the(...).to(...)` without
    # threading a client reference through every call site. A call before any
    # client exists warns and returns a no-op chain (NEVER raises).
    #
    # The facade is core so the names always exist; the reporting itself is
    # the errors module (`require "shipeasy/errors"`). Without it these warn
    # once, naming the module, and return the no-op chain.

    @see_default_client = nil
    @see_default_mutex  = Mutex.new

    # Register the client backing the module-level see() funcs. Called
    # automatically from Engine#initialize; also exposed for explicit use.
    def self.set_default_client(client)
      @see_default_mutex.synchronize { @see_default_client = client }
      client
    end

    def self.default_client
      @see_default_mutex.synchronize { @see_default_client }
    end

    # Report a caught exception via the default client. Use client.see to
    # target a specific client.
    def self.see(problem)
      client = errors_client("see")
      client ? client.see(problem) : See::NullChain.new
    end

    # Report a non-exception problem via the default client.
    def self.see_violation(name)
      client = errors_client("see_violation")
      client ? client.see_violation(name) : See::NullChain.new
    end

    # Mark an exception as expected control flow (reports nothing). Works
    # without a client — it only stamps the exception object.
    def self.control_flow_exception(err)
      unless Shipeasy::Modules.loaded?(:errors)
        Shipeasy::Modules.warn_missing(:errors, "control_flow_exception")
        return See::NullChain.new
      end
      See::ControlFlowChain.new(err)
    end

    # ---- ambient per-request see() extras -------------------------------
    #
    # Attach context that merges into every see() report firing later in this
    # request, from anywhere — no need to thread it into the rescue block:
    #
    #   Shipeasy::SDK.add_extras(order_id: order.id, tenant: tenant.slug)
    #   # ...later, somewhere else in the same request...
    #   rescue => e
    #     Shipeasy::SDK.see(e).causes_the("checkout").to("use cached prices")
    #     # ^ report carries order_id + tenant automatically
    #
    # Fiber-local, so concurrent requests never bleed. The Rack middleware
    # clears the buffer per request (Rails auto-mounts it); outside Rack, call
    # `clear_extras` when a unit of work ends. Accepts a hash and/or keywords.
    # Works with no client configured (it only writes the buffer); never raises.
    def self.add_extras(extras = nil, **kwargs)
      unless Shipeasy::Modules.loaded?(:errors)
        Shipeasy::Modules.warn_missing(:errors, "add_extras")
        return nil
      end
      merged = {}
      merged.merge!(extras) if extras.is_a?(Hash)
      merged.merge!(kwargs) unless kwargs.empty?
      See::Context.add(merged)
      nil
    end

    # Drop the ambient extras buffer for the current request/context.
    def self.clear_extras
      See::Context.clear
      nil
    end

    # The default client when it can report; else warn (no client yet, or no
    # errors module) and return nil.
    def self.errors_client(fn_name)
      client = default_client
      if client.nil?
        Shipeasy::Logging.warn "[shipeasy] #{fn_name}() called before a client was created — error dropped"
        return nil
      end
      if client.respond_to?(:module_enabled?) && !client.module_enabled?(:errors)
        Shipeasy::Modules.warn_missing(:errors, fn_name)
        return nil
      end
      client
    end
    private_class_method :errors_client
  end
end
