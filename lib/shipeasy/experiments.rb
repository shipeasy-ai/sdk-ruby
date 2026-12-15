# The experiments module — `require "shipeasy/experiments"`: universes,
# assign(), exposures and sticky bucketing.
#
#   Shipeasy.configure { |c| c.api_key = ...; c.modules = [Shipeasy::Experiments] }
#   Shipeasy::Client.new(current_user).universe("checkout").assign
#
# Fetches /sdk/experiments, plus /sdk/flags for targeting and holdout gates.
# It shares the internal rules evaluator with flags but never loads the flags
# module's API.
require_relative "core"
require_relative "engine/experiments"

module Shipeasy
  module Experiments
    def self.module_name
      :experiments
    end
  end
end

Shipeasy::Modules.register(:experiments, Shipeasy::Experiments)
