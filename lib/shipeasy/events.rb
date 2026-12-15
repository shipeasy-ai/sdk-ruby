# The events module — `require "shipeasy/events"`: track() metric events.
#
#   Shipeasy.configure { |c| c.api_key = ...; c.modules = [Shipeasy::Events] }
#   Shipeasy::Client.new(current_user).track("checkout_completed", { "plan" => "pro" })
#
# Fetches nothing; events go out on the shared /collect transport.
require_relative "core"
require_relative "engine/events"

module Shipeasy
  module Events
    def self.module_name
      :events
    end
  end
end

Shipeasy::Modules.register(:events, Shipeasy::Events)
