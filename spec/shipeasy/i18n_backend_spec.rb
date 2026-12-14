require "spec_helper"
require "shipeasy/i18n/backend"

# Rails' I18n reading the published strings first, the app's YAML second.
RSpec.describe Shipeasy::I18n::Backend do
  around do |ex|
    saved_backend = ::I18n.backend
    saved_enforce = ::I18n.enforce_available_locales
    saved_env = ENV["SHIPEASY_ENV"]
    ENV["SHIPEASY_ENV"] = "production"
    Shipeasy.configure { |c| c.public_key = "sdk_client_test" }
    ::I18n.enforce_available_locales = false
    ex.run
  ensure
    ::I18n.locale = nil
    ::I18n.backend = saved_backend
    ::I18n.enforce_available_locales = saved_enforce
    ENV["SHIPEASY_ENV"] = saved_env
    Shipeasy.reset_config!
  end

  let(:yaml) do
    ::I18n::Backend::Simple.new.tap do |simple|
      simple.store_translations(:en, greeting: "Hello from YAML", only_yaml: "YAML only %{name}",
                                      errors: { messages: { blank: "can't be blank" } },
                                      sizes: %w[S M L])
      simple.store_translations(:ru, greeting: "Привет из YAML")
    end
  end

  # profile => strings; nil means the fetch failed.
  def publish(profiles)
    fetcher = instance_double(Shipeasy::I18n::LabelFetcher)
    allow(fetcher).to receive(:fetch) do |profile:|
      strings = profiles.fetch(profile, {})
      strings && { "locale" => profile.split(":").first, "strings" => strings }
    end
    allow(Shipeasy::I18n::LabelFetcher).to receive(:new).and_return(fetcher)
    fetcher
  end

  def install
    ::I18n.backend = yaml
    described_class.install!
  end

  it "reads a published key before the YAML one, in Rails' interpolation" do
    publish("en:prod" => { "greeting" => "Hi {{name}}, from Shipeasy" })
    install
    expect(::I18n.t(:greeting, name: "Ann")).to eq("Hi Ann, from Shipeasy")
  end

  it "falls through to the YAML for keys and values the profile doesn't hold" do
    publish("en:prod" => { "greeting" => "Hi" })
    install
    expect(::I18n.t(:only_yaml, name: "Ann")).to eq("YAML only Ann")
    expect(::I18n.t(:sizes)).to eq(%w[S M L])
  end

  it "falls through to the YAML when the profile can't be fetched" do
    publish("en:prod" => nil)
    install
    expect(::I18n.t(:greeting)).to eq("Hello from YAML")
  end

  it "reads the profile named after the locale and the configured profile's env" do
    fetcher = publish("ru:prod" => { "greeting" => "Привет" }, "ru:staging" => { "greeting" => "Привет со стейджа" })
    install
    expect(::I18n.t(:greeting, locale: :ru)).to eq("Привет")
    expect(fetcher).to have_received(:fetch).with(profile: "ru:prod")

    Shipeasy.configure { |c| c.profile = "en:staging" }
    ::I18n.reload!
    expect(::I18n.t(:greeting, locale: :ru)).to eq("Привет со стейджа")
  end

  it "honours scopes and lazy-lookup style dotted keys" do
    publish("en:prod" => { "users.show.title" => "Profile" })
    install
    expect(::I18n.t("users.show.title")).to eq("Profile")
    expect(::I18n.t(:title, scope: %i[users show])).to eq("Profile")
  end

  it "picks the locale's plural form from suffix keys" do
    publish("ru:prod" => { "q.count.one" => "{{count}} вопрос", "q.count.few" => "{{count}} вопроса",
                           "q.count.many" => "{{count}} вопросов", "q.count" => "вопросы" })
    install
    expect(::I18n.t("q.count", count: 1, locale: :ru)).to eq("1 вопрос")
    expect(::I18n.t("q.count", count: 3, locale: :ru)).to eq("3 вопроса")
    expect(::I18n.t("q.count", count: 5, locale: :ru)).to eq("5 вопросов")
    expect(::I18n.t("q.count", locale: :ru)).to eq("вопросы")
  end

  it "expands ICU plural blocks" do
    publish("en:prod" => { "files" => "{count, plural, =0 {No files} one {# file} other {# files}}" })
    install
    expect(::I18n.t(:files, count: 0)).to eq("No files")
    expect(::I18n.t(:files, count: 2)).to eq("2 files")
  end

  it "renders ICU select, selectordinal and numbers alongside Rails' %{var}" do
    publish("en:prod" => {
      "reply" => "{g, select, female {She} other {They}} replied to %{name}",
      "place" => "{{name}} came {n, selectordinal, one {#st} two {#nd} few {#rd} other {#th}}",
      "files" => "{count, plural, one {{{count}} file} other {# files}} for {{name}}",
      "total" => "{n, number} users",
    })
    install
    expect(::I18n.t(:reply, g: "female", name: "Ann")).to eq("She replied to Ann")
    expect(::I18n.t(:place, n: 3, name: "Ann")).to eq("Ann came 3rd")
    expect(::I18n.t(:files, count: 1, name: "Ann")).to eq("1 file for Ann")
    expect(::I18n.t(:files, count: 1200, name: "Ann")).to eq("1,200 files for Ann")
    expect(::I18n.t(:total, n: 1234567)).to eq("1,234,567 users")
  end

  it "merges namespace lookups across both halves" do
    publish("en:prod" => { "errors.messages.taken" => "is already used" })
    install
    expect(::I18n.t("errors.messages")).to include(blank: "can't be blank", taken: "is already used")
  end

  it "fetches each locale once per cache period" do
    fetcher = publish("en:prod" => { "greeting" => "Hi" })
    install
    3.times { ::I18n.t(:greeting) }
    ::I18n.t(:only_yaml, name: "x")
    expect(fetcher).to have_received(:fetch).once
  end

  it "stores runtime translations in the app's backend" do
    publish({})
    install
    ::I18n.backend.store_translations(:en, added: "Added")
    expect(::I18n.t(:added)).to eq("Added")
    expect(yaml.send(:translations)[:en][:added]).to eq("Added")
  end

  it "installs once" do
    install
    backend = ::I18n.backend
    described_class.install!
    expect(::I18n.backend).to be(backend)
    expect(backend.backends.last).to be(yaml)
  end

  context "with render_keys_only" do
    before { Shipeasy.configure { |c| c.render_keys_only = true } }

    it "fetches nothing, keeps the YAML, and renders a missing key as the key" do
      fetcher = publish("en:prod" => { "greeting" => "Hi" })
      install
      expect(::I18n.t(:greeting)).to eq("Hello from YAML")
      expect(::I18n.t("checkout.cta")).to eq("checkout.cta")
      expect(::I18n.t(:cta, scope: :checkout)).to eq("checkout.cta")
      expect(fetcher).not_to have_received(:fetch)
    end
  end
end

rails_available =
  begin
    require "rails"
    require "shipeasy/i18n/railtie"
    true
  rescue LoadError
    false
  end

RSpec.describe "Shipeasy::I18n::Railtie.install_backend!", if: rails_available do
  around do |ex|
    saved = ::I18n.backend
    ::I18n.backend = ::I18n::Backend::Simple.new
    ex.run
  ensure
    ::I18n.backend = saved
    Shipeasy.reset_config!
  end

  it "installs the backend when a client key is configured" do
    Shipeasy.configure { |c| c.public_key = "sdk_client_test" }
    Shipeasy::I18n::Railtie.install_backend!
    expect(::I18n.backend).to be_a(Shipeasy::I18n::Backend)
  end

  it "leaves I18n alone without a client key" do
    Shipeasy::I18n::Railtie.install_backend!
    expect(::I18n.backend).to be_a(::I18n::Backend::Simple)
  end

  it "leaves I18n alone when i18n_backend is off" do
    Shipeasy.configure do |c|
      c.public_key = "sdk_client_test"
      c.i18n_backend = false
    end
    Shipeasy::I18n::Railtie.install_backend!
    expect(::I18n.backend).to be_a(::I18n::Backend::Simple)
  end
end
