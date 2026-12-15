# The errors module — `require "shipeasy/errors"`: the see() family
# (`see` / `see_violation` / `control_flow_exception`), ambient extras and
# framework backtrace cleaning.
#
#   Shipeasy.configure { |c| c.api_key = ...; c.modules = [Shipeasy::Errors] }
#   rescue => e
#     Shipeasy.see(e).causes_the("checkout").to("use cached prices")
#
# Fetches nothing; reports go out on the shared /collect transport.
require_relative "core"
require_relative "engine/errors"

module Shipeasy
  module Errors
    def self.module_name
      :errors
    end
  end
end

Shipeasy::Modules.register(:errors, Shipeasy::Errors)
