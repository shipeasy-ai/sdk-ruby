# The all-in-one barrel — `require "shipeasy-sdk"` (what Bundler requires for
# `gem "shipeasy-sdk"`). Loads core and every module, and an unset
# `c.modules` starts all of them, so integrations written before the SDK went
# modular (4.15) behave exactly as before.
#
# To load only what you use, require core and the modules instead — see
# lib/shipeasy/core.rb.
require_relative "shipeasy/core"
require_relative "shipeasy/flags"
require_relative "shipeasy/experiments"
require_relative "shipeasy/events"
require_relative "shipeasy/errors"
require_relative "shipeasy/i18n"
require_relative "shipeasy/bug_reports"

Shipeasy::Modules.barrel!
