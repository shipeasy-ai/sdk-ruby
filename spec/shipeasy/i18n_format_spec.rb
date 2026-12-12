# frozen_string_literal: true

require "spec_helper"
require "set"
require "shipeasy/i18n/view_helpers"

# i18n_locale / i18n_format (shipeasy #743): copy rendered in Russian must come
# with Russian dates, numbers and lists. Vectors ported from sdk-ts
# src/__tests__/i18n-format.test.ts where Ruby can match them; the rest pin the
# locale-neutral fallback, which is what a Ruby app without locale data gets.
RSpec.describe "Shipeasy i18n locale + formatters" do
  let(:d)   { Time.utc(2026, 12, 11, 12, 0, 0) }
  let(:now) { d }
  let(:ru)  { Shipeasy::I18n::Formatter.new("ru") }
  let(:en)  { Shipeasy::I18n::Formatter.new("en") }

  after { Shipeasy.reset_config! }

  describe "Shipeasy::I18n.locale" do
    before { Shipeasy.config.public_key = "sdk_client_abc" }

    it "prefers the fetched blob's locale" do
      allow_any_instance_of(Shipeasy::I18n::LabelFetcher)
        .to receive(:fetch).and_return({ "locale" => "pt-BR", "strings" => {} })
      expect(Shipeasy::I18n.locale(profile: "pt:prod")).to eq("pt-BR")
    end

    it "falls back to the profile's language when the blob has none or the fetch fails" do
      allow_any_instance_of(Shipeasy::I18n::LabelFetcher).to receive(:fetch).and_return(nil)
      expect(Shipeasy::I18n.locale(profile: "ru:prod")).to eq("ru")
      expect(Shipeasy::I18n.locale(profile: "zh-Hant:prod")).to eq("zh-Hant")
    end

    it "is en for a profile that names no locale" do
      allow_any_instance_of(Shipeasy::I18n::LabelFetcher).to receive(:fetch).and_return(nil)
      expect(Shipeasy::I18n.locale(profile: "marketing")).to eq("en")
      expect(Shipeasy::I18n.locale(profile: "")).to eq("en")
      expect(Shipeasy::I18n.locale).to eq("en") # config.profile defaults to "default"
    end

    it "reads config.profile when no profile is given" do
      Shipeasy.config.profile = "ru:prod"
      allow_any_instance_of(Shipeasy::I18n::LabelFetcher).to receive(:fetch).and_return(nil)
      expect(Shipeasy::I18n.locale).to eq("ru")
    end

    it "ignores a blob locale that isn't a BCP 47 tag" do
      allow_any_instance_of(Shipeasy::I18n::LabelFetcher)
        .to receive(:fetch).and_return({ "locale" => "<script>", "strings" => {} })
      expect(Shipeasy::I18n.locale(profile: "ru:prod")).to eq("ru")
    end

    it "fetches nothing under render_keys_only or without a public key" do
      expect_any_instance_of(Shipeasy::I18n::LabelFetcher).not_to receive(:fetch)
      Shipeasy.config.render_keys_only = true
      expect(Shipeasy::I18n.locale(profile: "ru:prod")).to eq("ru")
      Shipeasy.config.render_keys_only = false
      Shipeasy.config.public_key = nil
      expect(Shipeasy::I18n.locale(profile: "ru:prod")).to eq("ru")
    end

    it "never raises" do
      allow_any_instance_of(Shipeasy::I18n::LabelFetcher).to receive(:fetch).and_raise("boom")
      expect(Shipeasy::I18n.locale(profile: "ru:prod")).to eq("en")
    end

    it "binds Shipeasy::I18n.format to the same locale" do
      allow_any_instance_of(Shipeasy::I18n::LabelFetcher).to receive(:fetch).and_return(nil)
      f = Shipeasy::I18n.format(profile: "ru:prod")
      expect(f.locale).to eq("ru")
      expect(f.list(%w[a b])).to eq("a и b")
    end
  end

  describe "view helpers" do
    let(:helper) { Class.new { include Shipeasy::I18n::ViewHelpers }.new }

    before do
      Shipeasy.config.public_key = "sdk_client_abc"
      Shipeasy.config.profile    = "en:prod"
    end

    it "i18n_locale / i18n_format honour a per-call profile" do
      seen = []
      allow_any_instance_of(Shipeasy::I18n::LabelFetcher).to receive(:fetch) do |_, profile:|
        seen << profile
        nil
      end
      expect(helper.i18n_locale).to eq("en")
      expect(helper.i18n_locale(profile: "ru:prod")).to eq("ru")
      expect(helper.i18n_format(profile: "ru:prod").relative(-1, unit: :day)).to eq("вчера")
      expect(helper.i18n_format.relative(-1, unit: :day)).to eq("yesterday")
      expect(seen).to eq(["en:prod", "ru:prod", "ru:prod", "en:prod"])
    end

    it "resolves the locale once per profile for the life of the view" do
      expect_any_instance_of(Shipeasy::I18n::LabelFetcher).to receive(:fetch).once.and_return(nil)
      3.times { helper.i18n_format(profile: "ru:prod").number(1) }
    end
  end

  describe "Formatter (built-in data, no ::I18n locale data)" do
    # Other specs load ActiveSupport, whose `en` data (Oxford-comma list,
    # "%u%n" currency) would otherwise answer for English here; this block pins
    # what an app WITHOUT locale data gets.
    before do
      allow_any_instance_of(Shipeasy::I18n::Formatter).to receive(:i18n_locale_for).and_return(nil)
    end

    it "formats relative time from a date or an amount (sdk-ts vectors)" do
      expect(ru.relative(now - 31 * 86_400, now: now)).to eq("в прошлом месяце")
      expect(ru.relative(now - 3 * 86_400, now: now)).to eq("3 дня назад")
      expect(ru.relative(now + 2 * 3600, now: now)).to eq("через 2 часа")
      expect(ru.relative(now, now: now)).to eq("сейчас")
      expect(ru.relative(-1, unit: :day)).to eq("вчера")
      expect(ru.relative(-1, unit: :day, numeric: :always)).to eq("1 день назад")
    end

    it "uses the locale's plural form for the unit" do
      expect(ru.relative(-5, unit: :day)).to eq("5 дней назад")
      expect(ru.relative(-21, unit: :day)).to eq("21 день назад")
      expect(en.relative(-3, unit: "days")).to eq("3 days ago")
      expect(en.relative(1, unit: :hour)).to eq("in 1 hour")
      expect(en.relative(1, unit: :day)).to eq("tomorrow")
      expect(Shipeasy::I18n::Formatter.new("de").relative(-3, unit: :day)).to eq("vor 3 Tagen")
    end

    it "accepts epoch ms, ISO strings, Date and Time for relative" do
      expect(en.relative(now.to_i * 1000 - 3_600_000, now: now)).to eq("1 hour ago")
      expect(en.relative((now - 120).iso8601, now: now.iso8601)).to eq("2 minutes ago")
      expect(en.relative(now + 400 * 86_400, now: now)).to eq("next year")
    end

    it "joins lists in the locale (sdk-ts vectors)" do
      expect(ru.list(["портале пациента", "email"])).to eq("портале пациента и email")
      expect(ru.list(Set.new(%w[a b]), type: :disjunction)).to eq("a или b")
      expect(ru.list(%w[a b c])).to eq("a, b и c")
      expect(en.list(%w[a b c])).to eq("a, b, and c")
      expect(Shipeasy::I18n::Formatter.new("en-GB").list(%w[a b c])).to eq("a, b and c")
      expect(en.list(%w[a b c], type: :unit)).to eq("a, b, c")
      expect(en.list(["a"])).to eq("a")
      expect(en.list([])).to eq("")
    end

    it "falls back to English for a locale it has no data for" do
      xx = Shipeasy::I18n::Formatter.new("xx")
      expect(xx.list(%w[a b c])).to eq("a, b, and c")
      expect(xx.relative(-1, unit: :day)).to eq("yesterday")
    end

    it "renders numbers with neutral separators and Intl's default precision" do
      expect(en.number(1_234_567.5)).to eq("1,234,567.5")
      expect(en.number(1.0005)).to eq("1.001") # decimal rounding, not binary
      expect(en.number(-42)).to eq("-42")
      expect(en.number(3.14159, maximum_fraction_digits: 2)).to eq("3.14")
      expect(en.number(3, minimum_fraction_digits: 2)).to eq("3.00")
      expect(en.number(1234, use_grouping: false)).to eq("1234")
      expect(en.number(0.256, style: :percent)).to eq("26%")
    end

    it "formats currency with the code's symbol and minor units" do
      expect(en.currency(10, "EUR")).to eq("€10.00")
      expect(en.currency(-1234.5, "usd")).to eq("-$1,234.50")
      expect(en.currency(1234.5, "JPY")).to eq("¥1,235")
      expect(en.currency(1, "CHF")).to eq("CHF 1.00")
    end

    it "formats dates ISO and times by the locale's clock" do
      expect(en.date(d)).to eq("2026-12-11")
      expect(en.date(d, format: "%d %B %Y")).to eq("11 December 2026")
      expect(en.time(d)).to eq("12:00 PM")
      expect(ru.time(d)).to eq("12:00")
      expect(en.time(d, hour12: false)).to eq("12:00")
      expect(ru.time(d, time_zone: "+03:00")).to eq("15:00")
      # accepts epoch ms and ISO strings too
      expect(en.date(d.to_i * 1000, time_zone: "UTC")).to eq(en.date(d.iso8601, time_zone: "UTC"))
      expect(en.date("2026-12-11")).to eq("2026-12-11")
      expect(en.date(Date.new(2026, 12, 11))).to eq("2026-12-11")
    end

    it "never raises on bad input" do
      expect(ru.date("not a date")).to eq("Invalid Date")
      expect(ru.time(nil)).to eq("Invalid Date")
      expect(ru.relative("not a date")).to eq("Invalid Date")
      expect(ru.number("abc")).to eq("NaN")
      expect(ru.number(Float::NAN)).to eq("NaN")
      expect(ru.number(Float::INFINITY)).to eq("∞")
      expect(ru.currency(1, "not a code")).to eq("1")
      expect(ru.relative(1, unit: :fortnight)).to eq("1")
      expect(ru.date(d, bogus_option: true)).to eq("2026-12-11")
      bad = Shipeasy::I18n::Formatter.new("not_a_locale!")
      expect { bad.number(1) }.not_to raise_error
      expect(bad.number(1.5)).to eq("1.5")
    end
  end

  i18n_available =
    begin
      require "i18n"
      true
    rescue LoadError
      false
    end

  # With rails-i18n-style data in ::I18n, dates, separators, the currency
  # pattern and list connectors come from it — and only for the locale that
  # actually has the data (no fallback to English separators on a ru page).
  describe "Formatter over ::I18n locale data", if: i18n_available do
    before do
      ::I18n.backend.store_translations(
        :ru,
        date: {
          formats: { default: "%d.%m.%Y", long: "%-d %B %Y" },
          month_names: [nil, "января", "февраля", "марта", "апреля", "мая", "июня",
                        "июля", "августа", "сентября", "октября", "ноября", "декабря"],
        },
        number: { format: { separator: ",", delimiter: " " },
                  currency: { format: { format: "%n %u" } } },
        support: { array: { words_connector: ", ", two_words_connector: " и ",
                            last_word_connector: " и " } },
      )
      # ::I18n memoizes the available-locales set the first time anything asks
      # (an earlier spec, here); a booted Rails app loads its locale files
      # before that, so mimic it — otherwise :ru is "unavailable" and skipped.
      ::I18n.config.clear_available_locales_set
    end

    after do
      ::I18n.backend.reload!
      ::I18n.config.clear_available_locales_set
    end

    it "localizes dates, numbers, currency and lists" do
      expect(ru.date(d)).to eq("11.12.2026")
      expect(ru.date(d, format: :long)).to eq("11 декабря 2026")
      expect(ru.number(1_234_567.5)).to eq("1 234 567,5")
      expect(ru.currency(10, "EUR")).to eq("10,00 €")
      expect(ru.list(%w[a b c])).to eq("a, b и c")
      expect(ru.relative(1.5, unit: :hour)).to eq("через 1,5 часа")
    end

    it "uses the bare language's data for a regional locale" do
      expect(Shipeasy::I18n::Formatter.new("ru-RU").date(d)).to eq("11.12.2026")
    end

    it "doesn't render 'translation missing' for names the locale lacks" do
      # ru has month names but no time.am/pm, so the whole string falls back
      # to plain strftime rather than "Translation missing: ru.time.pm".
      expect(ru.date(d, format: "%d %B %p")).to eq("11 December AM")
    end
  end
end
