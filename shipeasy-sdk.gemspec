require_relative "lib/shipeasy/sdk/version"

Gem::Specification.new do |spec|
  spec.name        = "shipeasy-sdk"
  spec.version     = Shipeasy::SDK::VERSION
  spec.summary     = "Shipeasy feature gates, runtime configs, experiments, metrics, and i18n helpers — Ruby gem."
  spec.description = "Server SDK for Shipeasy. Polls /sdk/flags and /sdk/experiments, evaluates gates and experiments locally, forwards exposures + metrics to /collect, and (when loaded inside Rails) auto-mounts i18n_head_tags / i18n_inline_data / i18n_script_tag / i18n_t view helpers for the Shipeasy string-manager CDN."
  spec.authors     = ["Shipeasy, Inc."]
  spec.email       = ["sdk@shipeasy.ai"]
  spec.homepage    = "https://shipeasy.ai"

  # Source-available, non-commercial-use, permitted as a Shipeasy client.
  # Full text in LICENSE. RubyGems doesn't recognize the SPDX-style id, so
  # we surface "Nonstandard" (the documented placeholder for non-OSI
  # licenses) and link customers to the LICENSE file via metadata.
  spec.license  = "Nonstandard"
  spec.metadata = {
    "homepage_uri"          => "https://shipeasy.ai",
    "source_code_uri"       => "https://github.com/shipeasy-ai/sdk-ruby",
    "bug_tracker_uri"       => "https://github.com/shipeasy-ai/sdk-ruby/issues",
    "documentation_uri"     => "https://docs.shipeasy.ai",
    "license_file"          => "LICENSE",
    "rubygems_mfa_required" => "true",
  }

  spec.required_ruby_version = ">= 3.0"

  # Ship the bundled agent skill (docs/skill/SKILL.md) so `shipeasy-skill
  # install` can copy it with no network (read relative to lib/ at runtime).
  # `lib/generators/**/*` is globbed separately from `lib/**/*.rb` because the
  # Rails generator ships non-.rb assets — its template (initializer.rb.tt) and
  # USAGE — which `lib/**/*.rb` would drop, leaving `rails generate
  # shipeasy:install` unable to find its template in the installed gem.
  spec.files = (
    Dir["lib/**/*.rb"] +
    Dir["lib/generators/**/*"] +
    ["docs/skill/SKILL.md", "LICENSE", "README.md"]
  ).uniq
  spec.require_paths = ["lib"]

  # Opt-in installer for the bundled agent skill (no install-time hook):
  #   shipeasy-skill install  →  .claude/skills/shipeasy-ruby/SKILL.md
  spec.bindir      = "bin"
  spec.executables = ["shipeasy-skill"]

  # CLDR locale data (month names, relative-time phrases, currency and list
  # patterns) for the i18n module ONLY: Shipeasy::I18n.format and the ICU
  # number / plural / date arguments in t (Ruby has no Intl/ICU). Required
  # lazily on the first formatting call, so core and every other module never
  # LOAD it — `require "shipeasy/core"` + `require "shipeasy/flags"` does not
  # touch it. It stays an install-time dependency through 4.x because `t`
  # itself renders `{n, number}` and plural `#` through it: dropping it in a
  # minor would break existing i18n users on upgrade. Making it optional (the
  # soft-require + LoadError message is already in i18n/format.rb) is a 5.0
  # change.
  spec.add_dependency "twitter_cldr", "~> 6.12"

  spec.add_development_dependency "rspec",   "~> 3.13"
  spec.add_development_dependency "rake",    "~> 13.0"
  spec.add_development_dependency "rubocop", "~> 1.71"
  # Exercise the Rails generator (`rails generate shipeasy:install`) under test.
  # railties (not full Rails) is all the generator needs — the spec drives the
  # generator directly against a throwaway destination, so we avoid the fragile
  # ammeter / rspec-rails ↔ actionview version coupling. A RANGE, not `~> 8.x`:
  # railties 8 needs Ruby >= 3.2, and this gem supports >= 3.0 — bundler resolves
  # 7.x on Ruby 3.0/3.1 and 8.x on newer Rubies, so every CI leg can install.
  # (A dependabot bump to `~> 8.1` left the 3.0/3.1 legs red for weeks.)
  spec.add_development_dependency "railties", ">= 7.1", "< 9"
  # Optional integration: `Shipeasy::OpenFeature::Provider` adapts FlagsClient to
  # the CNCF OpenFeature API. NOT a runtime dependency — the provider file
  # (lib/shipeasy/sdk/openfeature.rb) requires "open_feature/sdk" lazily, so apps
  # that don't use OpenFeature never load it. Apps that do should add
  # `gem "openfeature-sdk"` to their own Gemfile.
  #
  # The dev dependency is guarded on Ruby >= 3.4 because openfeature-sdk itself
  # requires it; the gem (and CI) still support Ruby >= 3.0, where bundler must
  # not be forced to resolve a gem it can't install. The provider spec skips when
  # the gem isn't loadable, so older Rubies stay green.
  if Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("3.4")
    spec.add_development_dependency "openfeature-sdk", "~> 0.6"
  end

  # Optional integration: the generated Admin API client (Shipeasy::Admin::Client,
  # lib/shipeasy/admin.rb + the generated lib/shipeasy_admin tree) talks to the
  # Admin REST API over Faraday. NOT a runtime dependency — `require "shipeasy-sdk"`
  # never loads it; `require "shipeasy/admin"` does. Apps that use it add
  # `gem "faraday"` to their own Gemfile. The admin spec skips when faraday isn't
  # loadable, so the suite stays green without it.
  spec.add_development_dependency "faraday", ">= 1.0.1", "< 3.0"
  spec.add_development_dependency "faraday-multipart"
  spec.add_development_dependency "marcel"
end
