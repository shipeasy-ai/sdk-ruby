# frozen_string_literal: true

require "spec_helper"
require "shipeasy/i18n/label_fetcher"

# Outside Rails there is no Rails.cache; the fetcher must still cache in-process
# so repeated i18n_t / Shipeasy::I18n.locale calls don't each make a request.
RSpec.describe Shipeasy::I18n::LabelFetcher, "in-process cache" do
  let(:config) do
    double("config", public_key: "sdk_client_x", profile: "ru:prod",
                     cdn_base_url: "https://cdn.example", http_timeout: 1,
                     label_file_cache_ttl: ttl)
  end
  let(:ttl) { 60 }
  let(:blob) { { "locale" => "ru", "strings" => { "a" => "б" } } }
  let(:fetcher) { described_class.new(config) }

  before do
    described_class.clear_cache!
    hide_const("Rails") if defined?(::Rails)
  end

  after { described_class.clear_cache! }

  it "fetches once per profile within the TTL" do
    expect(fetcher).to receive(:http_get_json).once.and_return(blob)
    2.times { expect(fetcher.fetch(profile: "ru:prod")).to eq(blob) }
  end

  it "shares the cache across fetcher instances" do
    other = described_class.new(config)
    expect(fetcher).to receive(:http_get_json).once.and_return(blob)
    expect(other).not_to receive(:http_get_json)
    fetcher.fetch(profile: "ru:prod")
    expect(other.fetch(profile: "ru:prod")).to eq(blob)
  end

  it "keys by profile" do
    expect(fetcher).to receive(:http_get_json).twice.and_return(blob)
    fetcher.fetch(profile: "ru:prod")
    fetcher.fetch(profile: "de:prod")
  end

  it "does not cache a failed fetch" do
    calls = 0
    allow(fetcher).to receive(:http_get_json) do
      calls += 1
      raise "boom" if calls == 1
      blob
    end
    expect(fetcher.fetch(profile: "ru:prod")).to be_nil
    expect(fetcher.fetch(profile: "ru:prod")).to eq(blob)
  end

  context "with a zero TTL" do
    let(:ttl) { 0 }

    it "never caches" do
      expect(fetcher).to receive(:http_get_json).twice.and_return(blob)
      2.times { fetcher.fetch(profile: "ru:prod") }
    end
  end
end
