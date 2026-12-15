require_relative "../engine"

module Shipeasy
  class Engine
    # The i18n module's engine method: the framework-agnostic loader tag.
    # Mixed into Shipeasy::Engine by `require "shipeasy/i18n"`.
    module I18nMethods
      # Return the i18n loader <script> tag (framework-agnostic; the Rails view
      # helper Shipeasy::I18n::ViewHelpers#i18n_script_tag is separate). The
      # loader fetches translations for the profile using the PUBLIC client key.
      #
      # Every argument is OPTIONAL and falls back to `Shipeasy.configure`:
      # `client_key` to `config.public_key`, `profile:` to `config.profile`,
      # `base_url:` to `config.cdn_base_url`.
      def i18n_script_tag(client_key = nil, profile: nil, base_url: nil)
        base = cdn_base(base_url || Shipeasy.config.cdn_base_url)
        key  = client_key || Shipeasy.config.public_key
        warn_missing("i18n_script_tag", "public_key", key)
        html %(<script src="#{CGI.escapeHTML("#{base}/sdk/i18n/loader.js")}" ) +
             %(#{attr('data-key', key)} #{attr('data-profile', resolved_profile(profile))}></script>)
      end
    end
    include I18nMethods
  end
end
