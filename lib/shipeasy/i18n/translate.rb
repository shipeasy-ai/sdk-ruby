require_relative "plurals"
require_relative "label_fetcher"

module Shipeasy
  module I18n
    module_function

    # Translate a key from the published profile — usable anywhere, not just in
    # views: mailers, ActiveJob, service objects, scripts. Same contract as
    # `i18n.t(key, fallback, vars)` in the TypeScript SDK:
    #
    #   Shipeasy::I18n.t("email.welcome.subject", "Welcome, {{name}}", name: user.name)
    #   Shipeasy::I18n.t("q.count", "{{count}} questions", count: 5, profile: "ru:prod")
    #
    # - A missing key (or an unreachable profile) returns `fallback`, rendered
    #   with the same variables and plural rules; with no fallback, the key.
    # - Variables may be a positional hash or bare keywords; a numeric `count`
    #   picks a plural form (key.<category> → key.other → key) and expands ICU
    #   `{count, plural, …}` blocks.
    # - `profile:` defaults to `config.profile`.
    # - With `render_keys_only` (default under the test env) it returns the key,
    #   unless the profile has test strings (`Shipeasy.override_strings` /
    #   `configure_for_testing(strings:)`), which then render as published.
    #
    # A hash in the fallback position is taken as the variables, so
    # `t("k", { count: 2 })` reads like `i18n_t("k", { count: 2 })`.
    def t(key, fallback = nil, variables = {}, profile: nil, **keyword_variables)
      if fallback.is_a?(Hash)
        variables = fallback.merge(variables || {})
        fallback = nil
      end
      variables = (variables || {}).merge(keyword_variables) unless keyword_variables.empty?
      translate(key, fallback, variables || {}, profile)
    end

    # Shared by `t` and the `i18n_t` view helper.
    def translate(key, fallback, variables, profile)
      config = Shipeasy.config
      profile ||= config.profile
      return key if config.render_keys_only? && !Shipeasy::I18n::LabelFetcher.overrides_for(profile)

      label_file = Shipeasy::I18n::LabelFetcher.new(config).fetch(profile: profile)
      strings = label_file.is_a?(Hash) ? label_file["strings"] : nil
      locale = (label_file.is_a?(Hash) && label_file["locale"]) || profile.to_s.split(":").first

      found = strings && Plurals.candidate_keys(key, variables, locale).find { |k| strings[k] }
      value = if found then strings[found]
              elsif fallback then fallback.to_s
              else key
              end
      variables.each { |k, v| value = value.gsub("{{#{k}}}", v.to_s) }
      Plurals.format(value, variables, locale)
    end
  end
end
