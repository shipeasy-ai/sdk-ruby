require "spec_helper"

# Shipeasy::I18n.t — module-level translate for mailers, jobs and services,
# with the JS SDK's (key, fallback, variables) shape.
RSpec.describe "Shipeasy::I18n.t" do
  around do |ex|
    saved = ENV["SHIPEASY_ENV"]
    ENV["SHIPEASY_ENV"] = "production"
    ex.run
  ensure
    ENV["SHIPEASY_ENV"] = saved
    Shipeasy.reset_config!
  end

  def stub_labels(label_file)
    fetcher = instance_double(Shipeasy::I18n::LabelFetcher)
    allow(fetcher).to receive(:fetch) { |profile:| label_file.respond_to?(:call) ? label_file.call(profile) : label_file }
    allow(Shipeasy::I18n::LabelFetcher).to receive(:new).and_return(fetcher)
    fetcher
  end

  it "is defined without Rails or a view helper" do
    expect(Shipeasy::I18n).to respond_to(:t)
  end

  it "returns the published value with variables interpolated" do
    stub_labels("locale" => "en", "strings" => { "mail.hi" => "Hi {{name}}" })
    expect(Shipeasy::I18n.t("mail.hi", "Hello {{name}}", name: "Ann")).to eq("Hi Ann")
    expect(Shipeasy::I18n.t("mail.hi", "Hello {{name}}", { name: "Ann" })).to eq("Hi Ann")
  end

  it "returns the fallback, interpolated, when the key is absent" do
    stub_labels("locale" => "en", "strings" => {})
    expect(Shipeasy::I18n.t("mail.missing", "Hello {{name}}", name: "Ann")).to eq("Hello Ann")
  end

  it "returns the fallback when the profile can't be fetched" do
    stub_labels(nil)
    expect(Shipeasy::I18n.t("mail.missing", "Hello")).to eq("Hello")
  end

  it "returns the key when there is no fallback" do
    stub_labels("locale" => "en", "strings" => {})
    expect(Shipeasy::I18n.t("mail.missing")).to eq("mail.missing")
  end

  it "takes a hash in the fallback position as the variables" do
    stub_labels("locale" => "en", "strings" => { "a" => "{{n}} a" })
    expect(Shipeasy::I18n.t("a", { n: 2 })).to eq("2 a")
  end

  it "applies plurals to values and to the fallback" do
    stub_labels("locale" => "ru", "strings" => { "q.one" => "{{count}} вопрос", "q.many" => "{{count}} вопросов" })
    expect(Shipeasy::I18n.t("q", "{{count}} questions", count: 1)).to eq("1 вопрос")
    expect(Shipeasy::I18n.t("q", "{{count}} questions", count: 5)).to eq("5 вопросов")
    expect(Shipeasy::I18n.t("absent", "{count, plural, one {# file} other {# files}}", count: 2)).to eq("2 files")
  end

  it "uses the profile's locale and the profile: argument" do
    fetcher = stub_labels(->(profile) { profile == "ru:prod" ? { "strings" => { "x.few" => "{{count}} файла" } } : nil })
    expect(Shipeasy::I18n.t("x", "{{count}} files", count: 3, profile: "ru:prod")).to eq("3 файла")
    expect(fetcher).to have_received(:fetch).with(profile: "ru:prod")
  end

  it "renders ICU select in values and fallbacks" do
    stub_labels("locale" => "en", "strings" => { "reply" => "{g, select, female {She} male {He} other {They}} replied" })
    expect(Shipeasy::I18n.t("reply", "x", g: "female")).to eq("She replied")
    expect(Shipeasy::I18n.t("reply", "x", g: :robot)).to eq("They replied")
    expect(Shipeasy::I18n.t("absent", "{tier, select, 1 {Gold} other {Basic}}", tier: 1)).to eq("Gold")
    expect(Shipeasy::I18n.t("reply", "x")).to eq("{g, select, female {She} male {He} other {They}} replied")
  end

  it "renders ICU dates in the profile's locale" do
    stub_labels(->(profile) { { "locale" => profile.split(":").first, "strings" => { "due" => "Due {d, date}" } } })
    due = Time.utc(2026, 3, 5, 12)
    expect(Shipeasy::I18n.t("due", d: due, profile: "ru:prod")).to eq("Due 05.03.2026")
    expect(Shipeasy::I18n.t("due", d: Date.new(2026, 3, 5), profile: "de:prod")).to eq("Due 5.3.2026")
    expect(Shipeasy::I18n.t("due", d: "2026-03-05T12:00:00Z", profile: "en:prod")).to eq("Due 3/5/2026")
    expect(Shipeasy::I18n.t("due", d: due.to_f * 1000, profile: "en:prod")).to eq("Due 3/5/2026")
    expect(Shipeasy::I18n.t("absent", "On {d, date, long}", d: due, profile: "en:prod")).to eq("On March 5, 2026")
    expect(Shipeasy::I18n.t("due", d: "soon", profile: "en:prod")).to eq("Due {d, date}")
  end

  it "renders numbers, ordinals and simple arguments" do
    stub_labels("locale" => "en", "strings" => {
      "place" => "You finished {n, selectordinal, one {#st} two {#nd} few {#rd} other {#th}}",
      "users" => "{n, number} users, {p, number, percent} active",
    })
    expect(Shipeasy::I18n.t("place", n: 22)).to eq("You finished 22nd")
    expect(Shipeasy::I18n.t("users", n: 1234, p: 0.5)).to eq("1,234 users, 50% active")
    expect(Shipeasy::I18n.t("absent", "Hi {name}, {{name}}", name: "Ann")).to eq("Hi Ann, Ann")
    expect(Shipeasy::I18n.t("absent", "Hi {name}", name: "{other}", other: "no")).to eq("Hi {other}")
  end

  it "leaves a missing variable verbatim" do
    stub_labels("locale" => "en", "strings" => {})
    expect(Shipeasy::I18n.t("absent", "Hello {{name}}")).to eq("Hello {{name}}")
    expect(Shipeasy::I18n.t("absent", "Hello {{name}}", name: nil)).to eq("Hello {{name}}")
  end

  it "returns the key under render_keys_only" do
    Shipeasy.configure { |c| c.render_keys_only = true }
    expect(Shipeasy::I18n.t("mail.hi", "Hello")).to eq("mail.hi")
  end
end

RSpec.describe Shipeasy::I18n::LabelFetcher do
  after { Shipeasy.reset_config! }

  it "caches a profile in process when Rails.cache is unavailable" do
    calls = 0
    Shipeasy.configure { |c| c.public_key = "pk_test" }
    fetcher = described_class.new(Shipeasy.config)
    allow(fetcher).to receive(:http_get_json) { calls += 1; { "strings" => {} } }
    hide_const("Rails")
    2.times { fetcher.fetch(profile: "en:prod") }
    expect(calls).to eq(1)
  end
end
