require "spec_helper"
require "json"
require "shipeasy/i18n/message"

# Cross-renderer golden vectors for i18n message formatting.
#
# spec/fixtures/i18n-message-vectors.json is copied byte-for-byte from the
# shipeasy monorepo's packages/core/src/i18n/__fixtures__/message-vectors.json
# (never edit the copy — re-`cp` it). Every renderer — sdk-ts `i18n.t`, the CDN
# loader's `window.i18n.t`, and each server SDK — must turn `message` + `vars`
# in `locale` into exactly `expected`, so a string reads the same on the
# server and in the browser.
RSpec.describe "i18n message golden vectors" do
  fixture = JSON.parse(File.read(File.expand_path("../fixtures/i18n-message-vectors.json", __dir__)))

  it "carries the full vector set" do
    expect(fixture["version"]).to eq(1)
    expect(fixture["cases"].length).to eq(64)
  end

  fixture["cases"].each do |c|
    it c["name"] do
      expect(Shipeasy::I18n::Message.format(c["message"], c["vars"], c["locale"])).to eq(c["expected"])
    end
  end
end
