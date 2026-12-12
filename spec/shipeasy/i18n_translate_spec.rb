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
