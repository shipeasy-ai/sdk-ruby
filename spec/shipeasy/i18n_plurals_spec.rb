require "spec_helper"
require "shipeasy/i18n/view_helpers"

# Plural selection in i18n_t: suffix keys (key.one/.few/.many/.other) chosen by
# the profile locale's CLDR rule, plus ICU `{count, plural, …}` blocks.
RSpec.describe "i18n plurals" do
  let(:helper) { Class.new { include Shipeasy::I18n::ViewHelpers }.new }

  around do |ex|
    saved = ENV["SHIPEASY_ENV"]
    ENV["SHIPEASY_ENV"] = "production"
    ex.run
  ensure
    ENV["SHIPEASY_ENV"] = saved
    Shipeasy.reset_config!
  end

  def stub_labels(locale, strings)
    fetcher = instance_double(Shipeasy::I18n::LabelFetcher, fetch: { "locale" => locale, "strings" => strings })
    allow(Shipeasy::I18n::LabelFetcher).to receive(:new).and_return(fetcher)
  end

  RU = {
    "q.count.one" => "{{count}} вопрос",
    "q.count.few" => "{{count}} вопроса",
    "q.count.many" => "{{count}} вопросов",
    "q.count.other" => "{{count}} вопроса",
  }.freeze

  it "picks the Russian one/few/many form by count" do
    stub_labels("ru", RU)
    expect(helper.i18n_t("q.count", count: 1)).to eq("1 вопрос")
    expect(helper.i18n_t("q.count", count: 3)).to eq("3 вопроса")
    expect(helper.i18n_t("q.count", "count" => 5)).to eq("5 вопросов")
    expect(helper.i18n_t("q.count", count: 11)).to eq("11 вопросов")
    expect(helper.i18n_t("q.count", count: 21)).to eq("21 вопрос")
    expect(helper.i18n_t("q.count", count: 1.5)).to eq("1.5 вопроса")
  end

  it "falls back to key.other, then the bare key; ignores non-numeric count" do
    stub_labels("en", { "a.other" => "{{count}} things", "b" => "{{count}} b" })
    expect(helper.i18n_t("a", count: 1)).to eq("1 things")
    expect(helper.i18n_t("b", count: 2)).to eq("2 b")
    expect(helper.i18n_t("b", count: "2")).to eq("2 b")
  end

  it "expands ICU plural blocks with the locale's rule" do
    stub_labels("ru", {
      "q" => "У вас {count, plural, =0 {нет вопросов} one {# вопрос} few {# вопроса} many {# вопросов} other {# вопроса}}",
    })
    expect(helper.i18n_t("q", count: 0)).to eq("У вас нет вопросов")
    expect(helper.i18n_t("q", count: 2)).to eq("У вас 2 вопроса")
    expect(helper.i18n_t("q", count: 25)).to eq("У вас 25 вопросов")
  end

  it "leaves malformed blocks and missing variables verbatim" do
    expect(Shipeasy::I18n::Plurals.format("{n, plural, one {x}", { n: 1 }, "en")).to eq("{n, plural, one {x}")
    expect(Shipeasy::I18n::Plurals.format("{n, plural, one {x} other {y}}", {}, "en")).to eq("{n, plural, one {x} other {y}}")
    expect(Shipeasy::I18n::Plurals.format("{n, plural, one {a {m, plural, one {# m} other {# ms}}} other {# n}}", { n: 1, m: 3 }, "en"))
      .to eq("a 3 ms")
  end

  it "covers other locale families" do
    p = Shipeasy::I18n::Plurals
    expect(p.category("pl", 22)).to eq("few")
    expect(p.category("pl", 25)).to eq("many")
    expect(p.category("cs", 3)).to eq("few")
    expect(p.category("fr", 0)).to eq("one")
    expect(p.category("ar", 2)).to eq("two")
    expect(p.category("ja", 1)).to eq("other")
    expect(p.category("xx-unknown", 1)).to eq("one")
    expect(p.category("ru:prod", 5)).to eq("many")
  end
end
