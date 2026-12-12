require_relative "plurals"
require_relative "locale"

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

      # BCP 47 locale the profile renders in (blob `locale`, else the profile's
      # language, else "en") — e.g. for `<html lang="<%= i18n_locale %>">`.
      def i18n_locale(profile: nil)
        Shipeasy::I18n.locale(profile: profile)
      end

      # Formatters bound to i18n_locale(profile:):
      #   <%= i18n_format.date(order.placed_at) %>
      #   <%= i18n_format(profile: "ru:prod").currency(9.99, "EUR") %>
      # Memoized per profile for the life of the view (one render), so a table
      # formatting a column of cells resolves the locale once, not per cell.
      def i18n_format(profile: nil)
        @shipeasy_i18n_formats ||= {}
        @shipeasy_i18n_formats[profile || Shipeasy.config.profile] ||=
          Shipeasy::I18n.format(profile: profile)
      end

      # Variables may be a positional hash or bare keywords
      # (`i18n_t("q.count", count: 5)`); on Ruby 3 the keyword form used to
      # raise ArgumentError (unknown keyword) because only `profile:` was declared.
      def i18n_t(key, variables = {}, profile: nil, **keyword_variables)
        variables = variables.merge(keyword_variables) unless keyword_variables.empty?
        config = Shipeasy.config
        # render_keys_only (default: env==test): return the key verbatim,
        # skipping value resolution + interpolation so tests assert stable data.
        return key if config.render_keys_only?

        label_file = Shipeasy::I18n::LabelFetcher.new.fetch(
          profile: profile || config.profile,
        )
        return key unless label_file && label_file["strings"]

        strings = label_file["strings"]
        locale  = label_file["locale"] || (profile || config.profile).to_s.split(":").first
        # Plurals: a numeric `count` tries key.<category>, key.other, then key.
        found = Shipeasy::I18n::Plurals.candidate_keys(key, variables, locale).find { |k| strings[k] }
        value = found ? strings[found] : key
        variables.each { |k, v| value = value.gsub("{{#{k}}}", v.to_s) }
        Shipeasy::I18n::Plurals.format(value, variables, locale)
      end
    end
  end
end
