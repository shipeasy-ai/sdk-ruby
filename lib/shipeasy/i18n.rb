# The i18n module — `require "shipeasy/i18n"`: t / translate, format, ICU
# messages, the label fetcher, the loader tag, and (under Rails) the view
# helpers + the I18n backend railtie.
#
#   Shipeasy.configure { |c| c.public_key = ...; c.modules = [Shipeasy::I18n] }
#   Shipeasy::I18n.t("checkout.title")
#
# Fetches the published label file only when a string is rendered. Number and
# date formatting loads the `twitter_cldr` gem lazily, on the first call.
require_relative "core"
require_relative "engine/i18n"
require_relative "i18n/label_fetcher"
require_relative "i18n/translate"
require_relative "i18n/format"

# Rails-only surface. Skipped on plain Ruby.
if defined?(::Rails)
  require_relative "i18n/view_helpers"
  require_relative "i18n/railtie"
end

module Shipeasy
  module I18n
    def self.module_name
      :i18n
    end
  end
end

Shipeasy::Modules.register(:i18n, Shipeasy::I18n)
