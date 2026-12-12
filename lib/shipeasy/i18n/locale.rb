require_relative "label_fetcher"
require_relative "format"

module Shipeasy
  # NB: inside this namespace a bare `I18n` is Shipeasy::I18n — Ruby's i18n gem
  # is always spelled `::I18n` here.
  module I18n
    # Profiles are named `<locale>:<env>` (`ru:prod`, `pt-BR:staging`), so the
    # profile says which language it serves. Same rule as sdk-ts's
    # localeFromProfile and the CDN loader: a head that isn't a BCP 47-shaped
    # tag (a custom `marketing` profile, the `default` placeholder) names no
    # locale.
    LOCALE_TAG = /\A[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*\z/.freeze

    module_function

    # BCP 47 locale a profile renders in — the `locale` of its published blob
    # when it can be fetched, else the profile's language (`ru` for `ru:prod`),
    # else "en". Usable anywhere (Rails or not); views call `i18n_locale`.
    #
    # Under render_keys_only (default in test envs) nothing is fetched, so
    # tests get a deterministic locale straight from the profile name — the
    # same no-network guarantee i18n_t gives.
    def locale(profile: nil)
      prof = (profile || Shipeasy.config.profile).to_s
      blob_locale(prof) || locale_from_profile(prof) || "en"
    rescue StandardError
      "en"
    end

    # A Formatter bound to locale(profile:) — date, time, number, currency,
    # list, relative. Views call `i18n_format`.
    def format(profile: nil)
      Formatter.new(locale(profile: profile))
    end

    def locale_from_profile(profile)
      head = profile.to_s.split(":").first.to_s
      LOCALE_TAG.match?(head) ? head : nil
    end

    def blob_locale(profile)
      config = Shipeasy.config
      return nil if config.render_keys_only?
      # No client key means no fetch can succeed; don't pay a request for it.
      return nil if config.public_key.to_s.empty? || profile.empty?

      blob = LabelFetcher.new(config).fetch(profile: profile)
      loc  = blob.is_a?(Hash) ? blob["locale"] : nil
      loc.is_a?(String) && LOCALE_TAG.match?(loc) ? loc : nil
    end
  end
end
