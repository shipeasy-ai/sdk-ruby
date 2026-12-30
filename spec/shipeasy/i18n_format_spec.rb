require "spec_helper"

# Shipeasy::I18n.format — locale-bound formatters with the TS SDK's
# `i18n.format` defaults. Expected strings are what `Intl` returns in Node for
# the same locale + options, so server and browser copy match.
RSpec.describe "Shipeasy::I18n.format" do
  let(:f) { Shipeasy::I18n.format }
  let(:at) { Time.utc(2026, 12, 11, 12, 0, 0) }
  let(:nbsp) { " " }

  after { Shipeasy.reset_config! }

  it "reads the locale from the profile name" do
    expect(f.locale_from_profile("pt-BR:prod")).to eq("pt-BR")
    expect(f.locale_from_profile("ru:prod")).to eq("ru")
    expect(f.locale_from_profile("marketing campaign")).to be_nil
  end

  describe "date / time" do
    it "defaults to the locale's numeric date" do
      expect(f.date(at, profile: "en:prod")).to eq("12/11/2026")
      expect(f.date(at, profile: "ru:prod")).to eq("11.12.2026")
      expect(f.date(at, profile: "en-GB:prod")).to eq("11/12/2026")
    end

    it "takes a CLDR date_style" do
      expect(f.date(at, profile: "en:prod", date_style: :full)).to eq("Friday, December 11, 2026")
      expect(f.date(at, profile: "de:prod", date_style: :long)).to eq("11. Dezember 2026")
    end

    # twitter_cldr 6.15.2 took CLDR's narrow no-break space before AM/PM; earlier
    # 6.x has a plain one. Both are right, and the gemspec allows both.
    it "formats the time of day in the value's own zone" do
      expect(f.time(at, profile: "en:prod")).to match(/\A12:00[ \u202F]PM\z/)
      expect(f.time(at, profile: "ru:prod")).to eq("12:00")
      expect(f.time(Time.new(2026, 12, 11, 9, 5, 0, "+03:00"), locale: "en")).to match(/\A9:05[ \u202F]AM\z/)
      expect(f.time(at, locale: "en", time_zone: "+03:00")).to match(/\A3:00[ \u202F]PM\z/)
    end

    it "accepts a Date, an ISO string and epoch milliseconds" do
      expect(f.date(Date.new(2026, 1, 2), locale: "en")).to eq("1/2/2026")
      expect(f.date("2026-12-11T12:00:00Z", locale: "en")).to eq("12/11/2026")
      expect(f.date(at.to_i * 1000, locale: "en", time_zone: "+00:00")).to eq("12/11/2026")
    end

    it "takes Intl.DateTimeFormat field options, as the JS i18n.format.date does" do
      d = Time.utc(2099, 12, 21, 9, 5)
      expect(f.date(d, locale: "en", weekday: :short, month: :short, day: :numeric)).to eq("Mon, Dec 21")
      expect(f.date(d, locale: "en", month: :short, day: :numeric)).to eq("Dec 21")
      expect(f.date(d, locale: "en", weekday: "long", year: "numeric", month: "long", day: "numeric"))
        .to eq("Monday, December 21, 2099")
      expect(f.date(d, locale: "en", year: :numeric, month: :"2-digit", day: :"2-digit")).to eq("12/21/2099")
      expect(f.date(d, profile: "ru:prod", weekday: :short, month: :short, day: :numeric)).to eq("пн, 21 дек.")
      expect(f.date(d, profile: "ru:prod", month: :long, day: :numeric)).to eq("21 декабря")
      expect(f.date(d, profile: "de:prod", weekday: :short, month: :short, day: :numeric)).to eq("Mo., 21. Dez.")
    end

    it "takes a CLDR skeleton directly" do
      expect(f.date(Time.utc(2099, 12, 21), locale: "en", skeleton: "MMMEd")).to eq("Mon, Dec 21")
    end

    it "takes Intl hour/minute options for time, with the locale's clock" do
      expect(f.time(at, locale: "en", hour: :numeric)).to eq("12 PM")
      expect(f.time(at, locale: "en", hour: :numeric, minute: :"2-digit")).to eq("12:00 PM")
      expect(f.time(at, locale: "de", hour: :numeric, minute: :"2-digit")).to eq("12:00")
      expect(f.time(at, locale: "en", hour: :numeric, minute: :"2-digit", hour12: false)).to eq("12:00")
    end

    it "raises on an unknown option name" do
      expect { f.date(at, locale: "en", wekday: :short) }.to raise_error(ArgumentError, /wekday/)
    end

    it "renders an unparseable value as Invalid Date instead of raising" do
      expect(f.date("not a date", locale: "en")).to eq("Invalid Date")
      expect(f.time(nil, locale: "en")).to eq("Invalid Date")
    end
  end

  describe "number / currency" do
    it "groups and rounds to 3 fraction digits by default" do
      expect(f.number(1_234_567.5, profile: "en:prod")).to eq("1,234,567.5")
      expect(f.number(1_234_567.5, profile: "ru:prod")).to eq("1#{nbsp}234#{nbsp}567,5")
      expect(f.number(1.23456, profile: "en:prod")).to eq("1.235")
      expect(f.number(5, profile: "en:prod")).to eq("5")
    end

    it "honours fraction digit bounds and percent" do
      expect(f.number(5, locale: "en", minimum_fraction_digits: 2)).to eq("5.00")
      expect(f.number(1.5, locale: "en", maximum_fraction_digits: 0)).to eq("2")
      expect(f.number(0.256, locale: "en", style: :percent)).to eq("26%")
    end

    it "formats money with the currency's own placement and minor units" do
      expect(f.currency(10, "EUR", profile: "en:prod")).to eq("€10.00")
      expect(f.currency(10, "EUR", profile: "ru:prod")).to eq("10,00#{nbsp}€")
      expect(f.currency(10.5, "JPY", locale: "ja")).to eq("¥11")
    end
  end

  describe "list" do
    it "joins as a conjunction by default" do
      expect(f.list(%w[SMS email], profile: "ru:prod")).to eq("SMS и email")
      expect(f.list(%w[a b c], profile: "en:prod")).to eq("a, b, and c")
    end

    it "supports disjunction" do
      expect(f.list(%w[a b c], profile: "en:prod", type: :disjunction)).to eq("a, b, or c")
    end
  end

  describe "relative" do
    it "formats an amount of a unit, numeric: :auto by default" do
      expect(f.relative(-3, unit: :day, profile: "ru:prod")).to eq("3 дня назад")
      expect(f.relative(-1, unit: :day, profile: "en:prod")).to eq("yesterday")
      expect(f.relative(-1, unit: :day, profile: "en:prod", numeric: :always)).to eq("1 day ago")
      expect(f.relative(2, unit: :hours, profile: "en:prod")).to eq("in 2 hours")
    end

    it "picks the unit from a date's distance to now:" do
      expect(f.relative(at - 40 * 86_400, now: at, profile: "ru:prod")).to eq("в прошлом месяце")
      expect(f.relative(at + 7200, now: at, profile: "en:prod")).to eq("in 2 hours")
      expect(f.relative(at, now: at, profile: "en:prod")).to eq("now")
    end
  end

  describe "locale resolution" do
    it "falls back to the language, then English" do
      expect(f.date(at, profile: "pt-BR:prod")).to eq("11/12/2026")
      expect(f.date(at, profile: "xx:prod")).to eq("12/11/2026")
      expect(f.date(at, profile: "marketing")).to eq("12/11/2026")
    end

    it "defaults to config.profile" do
      Shipeasy.configure { |c| c.profile = "de:prod" }
      expect(f.list(%w[a b])).to eq("a und b")
    end
  end
end

RSpec.describe "Shipeasy::I18n.locale" do
  before { Shipeasy.reset_config! }
  after { Shipeasy.reset_config! }

  it "reads the profile's locale tag" do
    expect(Shipeasy::I18n.locale(profile: "ru:prod")).to eq("ru")
    expect(Shipeasy::I18n.locale(profile: "pt-BR:staging")).to eq("pt-BR")
  end

  it "falls back to en when the profile names no locale" do
    expect(Shipeasy::I18n.locale(profile: "marketing")).to eq("en")
  end

  it "defaults to config.profile" do
    Shipeasy.configure { |c| c.profile = "de:prod" }
    expect(Shipeasy::I18n.locale).to eq("de")
  end
end
