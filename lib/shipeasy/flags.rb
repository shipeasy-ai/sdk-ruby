# The flags module — `require "shipeasy/flags"`: feature flags (gates),
# dynamic configs, kill switches, their local overrides and on_change.
#
#   Shipeasy.configure { |c| c.api_key = ...; c.modules = [Shipeasy::Flags] }
#   flags = Shipeasy::Client.new(current_user)
#   flags.get_flag("new_checkout")
#
# Fetches /sdk/flags. Loads the shared rules evaluator, never the experiments,
# events, errors or i18n code.
require_relative "core"
require_relative "engine/flags"

module Shipeasy
  module Flags
    def self.module_name
      :flags
    end
  end
end

Shipeasy::Modules.register(:flags, Shipeasy::Flags)
