require "spec_helper"

# Test strings: serve a profile's i18n strings from memory so a suite can check
# a translated render with no CDN and no LabelFetcher patch.
RSpec.describe "i18n test strings" do
  after { Shipeasy.reset_config! }

  it "configure_for_testing(strings:) serves a profile without the network" do
    expect(Net::HTTP).not_to receive(:new)
    Shipeasy.configure_for_testing(strings: { "ru:prod" => { "mail.hi" => "Привет, {{name}}" } })
    expect(Shipeasy::I18n.t("mail.hi", "Hi, {{name}}", name: "Аня", profile: "ru:prod")).to eq("Привет, Аня")
    expect(Shipeasy::I18n::LabelFetcher.new.fetch(profile: "ru:prod"))
      .to eq("locale" => "ru", "strings" => { "mail.hi" => "Привет, {{name}}" })
  end

  it "renders test strings even under render_keys_only" do
    Shipeasy.configure { |c| c.render_keys_only = true }
    Shipeasy.override_strings("ru:prod", "q.few" => "{{count}} вопроса")
    expect(Shipeasy::I18n.t("q", "{{count}} questions", count: 3, profile: "ru:prod")).to eq("3 вопроса")
    # A profile without test strings still renders keys.
    expect(Shipeasy::I18n.t("q", "{{count}} questions", count: 3, profile: "de:prod")).to eq("q")
  end

  it "override_strings merges per test and clear_overrides drops them" do
    Shipeasy.configure_for_testing(strings: { "ru:prod" => { "a" => "А" } })
    Shipeasy.override_strings("ru:prod", "b" => "Б")
    expect(Shipeasy::I18n.t("a", profile: "ru:prod")).to eq("А")
    expect(Shipeasy::I18n.t("b", profile: "ru:prod")).to eq("Б")
    Shipeasy.clear_overrides
    expect(Shipeasy::I18n::LabelFetcher.overrides_for("ru:prod")).to be_nil
  end

  it "configure_for_testing replaces earlier test strings" do
    Shipeasy.override_strings("ru:prod", "a" => "А")
    Shipeasy.configure_for_testing
    expect(Shipeasy::I18n::LabelFetcher.overrides_for("ru:prod")).to be_nil
  end
end

# A failed fetch keeps returning nil (callers render the fallback) but is
# reported through see() with the profile and the HTTP status.
RSpec.describe Shipeasy::I18n::LabelFetcher do
  after do
    Shipeasy.reset_config!
    Shipeasy::SDK.set_default_client(nil)
  end

  let(:chain) { instance_double(Shipeasy::SDK::See::Chain) }

  before { allow(Shipeasy::Logging).to receive(:warn) }

  def expect_see(extras)
    expect(Shipeasy::SDK).to receive(:see) do |err|
      expect(err).to be_a(StandardError)
      chain
    end
    expect(chain).to receive(:causes_the).with("i18n strings").and_return(chain)
    expect(chain).to receive(:to).with("render the fallback copy", hash_including(extras))
  end

  it "reports a missing public_key without making a request" do
    Shipeasy.configure { |c| c.public_key = nil }
    expect(Net::HTTP).not_to receive(:new)
    expect_see(profile: "ru:prod", error: "Shipeasy::I18n::LabelFetcher::FetchError")
    expect(described_class.new.fetch(profile: "ru:prod")).to be_nil
  end

  it "reports a non-2xx answer with its HTTP status" do
    Shipeasy.configure { |c| c.public_key = "pk_test" }
    http = instance_double(Net::HTTP).as_null_object
    res = Net::HTTPUnauthorized.new("1.1", "401", "Unauthorized")
    allow(Net::HTTP).to receive(:new).and_return(http)
    allow(http).to receive(:get).and_return(res)
    expect_see(profile: "ru:prod", http_status: 401)
    expect(described_class.new.fetch(profile: "ru:prod")).to be_nil
  end

  it "reports a timeout and still returns nil" do
    Shipeasy.configure { |c| c.public_key = "pk_test" }
    http = instance_double(Net::HTTP).as_null_object
    allow(Net::HTTP).to receive(:new).and_return(http)
    allow(http).to receive(:get).and_raise(Net::ReadTimeout)
    expect_see(profile: "ru:prod", error: "Net::ReadTimeout")
    expect(described_class.new.fetch(profile: "ru:prod")).to be_nil
  end

  it "skips the report (and its missing-module warning) when errors is not configured" do
    Shipeasy.configure do |c|
      c.public_key = nil
      c.modules = [Shipeasy::I18n]
    end
    expect(Shipeasy::SDK).not_to receive(:see)
    expect(Shipeasy::Modules).not_to receive(:warn_missing)
    expect(described_class.new.fetch(profile: "ru:prod")).to be_nil
  end

  it "never raises when see() itself fails" do
    Shipeasy.configure { |c| c.public_key = nil }
    allow(Shipeasy::SDK).to receive(:see).and_raise("boom")
    expect(described_class.new.fetch(profile: "ru:prod")).to be_nil
  end
end
