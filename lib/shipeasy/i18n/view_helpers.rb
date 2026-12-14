require_relative "translate"

module Shipeasy
  module I18n
    module ViewHelpers
      def i18n_head_tags(profile: nil)
        safe_join([
          i18n_inline_data(profile: profile),
          # Same profile on both halves: the loader re-fetches whatever its
          # data-profile names, so a loader left on config.profile would
          # replace the inlined per-user language with the default one.
          i18n_script_tag(profile: profile),
        ], "\n")
      end

      def i18n_inline_data(profile: nil)
        config = Shipeasy.config
        label_file = Shipeasy::I18n::LabelFetcher.new.fetch(
          profile: profile || config.profile,
        )
        return "".html_safe unless label_file

        json_content = JSON.generate(label_file)
        content_tag(:script, json_content.html_safe, id: "i18n-data", type: "application/json")
      end

      def i18n_script_tag(hide_until_ready: false, profile: nil)
        config = Shipeasy.config
        attrs  = {
          src: config.loader_url,
          "data-key":     config.public_key,
          "data-profile": profile || config.profile,
          async: true,
        }
        attrs[:"data-hide-until-ready"] = "true" if hide_until_ready
        # `content_tag`, NOT `tag` — the latter renders a self-closing
        # `<script … />`, which HTML has no such thing as: the parser treats
        # everything up to the next `</script>` as this script's body, silently
        # swallowing whatever the layout puts after us in the <head> (the
        # bootstrap tag, most often). An explicit close tag is required.
        content_tag(:script, "", attrs)
      end

      # The profile's BCP 47 locale (`"ru"` for `ru:prod`) — see
      # Shipeasy::I18n.locale. For `<html lang>` and for libraries that format
      # in a locale of their own.
      def i18n_locale(profile: nil)
        Shipeasy::I18n.locale(profile: profile)
      end

      # Variables may be a positional hash or bare keywords
      # (`i18n_t("q.count", count: 5)`); on Ruby 3 the keyword form used to
      # raise ArgumentError (unknown keyword) because only `profile:` was declared.
      def i18n_t(key, variables = {}, profile: nil, **keyword_variables)
        variables = variables.merge(keyword_variables) unless keyword_variables.empty?
        # Same resolution as the module-level Shipeasy::I18n.t (translate.rb),
        # minus the fallback: a missing key renders the key.
        Shipeasy::I18n.translate(key, nil, variables, profile)
      end
    end
  end
end
