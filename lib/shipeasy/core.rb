# Shipeasy core — `require "shipeasy/core"`.
#
# Shared infrastructure only, no feature logic: configuration (key, base URL,
# env), the network gate, logging, usage telemetry, the SDK's internal error
# reporting, user identity (attributes transform, anonymous id + its Rack
# middleware), the shared HTTP + /collect transport, the Shipeasy::Client
# handle, the module registry, and the engine lifecycle (init / poll /
# destroy).
#
# Add the modules you use, each its own require, and list them in configure:
#
#   require "shipeasy/core"
#   require "shipeasy/flags"        # flags, configs, kill switches
#   require "shipeasy/experiments"  # universes, assign, exposures
#   require "shipeasy/events"       # track
#   require "shipeasy/errors"       # see()
#   require "shipeasy/i18n"         # t, format, Rails i18n
#   require "shipeasy/bug_reports"  # public bug / feature intake
#
#   Shipeasy.configure do |c|
#     c.api_key = ENV["SHIPEASY_SERVER_KEY"]
#     c.modules = [Shipeasy::Flags, Shipeasy::Errors]
#   end
#
# `require "shipeasy-sdk"` loads core + every module (the pre-4.15 behaviour).
require_relative "sdk/version"
require_relative "logging"
require_relative "modules"
require_relative "config"
require_relative "engine"
require_relative "client"
require_relative "sdk/anon_id"
require_relative "sdk/rack_middleware"

# Rails: auto-mount the anonymous-id / request-context middleware. Skipped on
# plain Ruby so the gem stays usable without Rails.
require_relative "sdk/railtie" if defined?(::Rails)
