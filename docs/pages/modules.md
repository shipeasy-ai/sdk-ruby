# Modules — load only what you use

The gem is one core plus six modules. Require core and the modules you use, list
them in `Shipeasy.configure`, and nothing else is loaded — no flag evaluator in
an errors-only app, no CLDR formatter outside i18n, no HTTP client for bug
intake unless you file bugs.

```ruby
# Gemfile — Bundler requires these paths at boot (Rails needs this so the
# Railties load before the app initializes)
gem "shipeasy-sdk", require: %w[shipeasy/core shipeasy/flags shipeasy/errors]
```

```ruby
# config/initializers/shipeasy.rb
Shipeasy.configure do |c|
  c.api_key = ENV.fetch("SHIPEASY_SERVER_KEY")
  c.modules = [Shipeasy::Flags, Shipeasy::Errors]   # the modules to start
end
```

Outside Bundler's auto-require (plain Ruby, Sinatra, scripts), require them
yourself:

```ruby
require "shipeasy/core"
require "shipeasy/flags"
require "shipeasy/errors"
```

Reads are unchanged — `Shipeasy::Client.new(user)` and the package-level helpers
work exactly as before.

## The six modules

| Module | `require` | Constant | Covers | Fetches |
| --- | --- | --- | --- | --- |
| flags | `shipeasy/flags` | `Shipeasy::Flags` | `get_flag`, `get_flag_detail`, `get_config`, `get_killswitch`, `override_flag` / `override_config`, `on_change` | `/sdk/flags` |
| experiments | `shipeasy/experiments` | `Shipeasy::Experiments` | `universe(name).assign`, exposures, `override_experiment`, sticky bucketing | `/sdk/experiments` and `/sdk/flags` (targeting and holdout gates) |
| events | `shipeasy/events` | `Shipeasy::Events` | `track` | nothing |
| errors | `shipeasy/errors` | `Shipeasy::Errors` | `see` / `see_violation` / `control_flow_exception`, `add_extras`, backtrace cleaning | nothing |
| i18n | `shipeasy/i18n` | `Shipeasy::I18n` | `t`, `format`, `locale`, `i18n_script_tag`, Rails view helpers and `I18n` backend | the label file, on first render |
| bug_reports | `shipeasy/bug_reports` | `Shipeasy::BugReports` | public bug / feature-request intake (client key) | nothing |

**Core** (`shipeasy/core`) is the shared part every module builds on:
configuration, the network switch, logging, usage telemetry, the SDK's own error
reporting, user identity (the `attributes` transform, the anonymous id and its
Rack middleware), the `/collect` transport, `Shipeasy::Client`, and the
init / poll lifecycle. It holds no feature logic.

`experiments` evaluates targeting and holdout gates with the same internal
evaluator as `flags`, so it fetches the flags blob too — but it never loads the
flags module, and `Client#get_flag` still needs `Shipeasy::Flags`.

## `c.modules`

`c.modules` is the explicit list of modules to start. Entries are the module
constants (`Shipeasy::Flags`) or their names (`:flags`). Only listed modules
fetch, poll and answer.

| You require | `c.modules` unset means |
| --- | --- |
| `shipeasy-sdk` (the all-in-one entry) | every module — the behaviour before modules existed |
| `shipeasy/core` + modules | none: list what you use (the SDK warns once at configure, naming the required-but-unlisted modules) |

A module you list but never required, or an entry that is not a module, is
dropped with a warning.

### Calling a module you did not configure

Nothing raises. The call logs **one** warning per module, naming the require and
the `c.modules` entry to add, and returns the same default as a client that has
not fetched yet:

| Call | Without its module |
| --- | --- |
| `get_flag(name, default:)` | `default` |
| `get_flag_detail(name)` | `value: false`, reason `CLIENT_NOT_READY` |
| `get_config(name, default:)` | `default` |
| `get_killswitch(name)` | `false` |
| `universe(name).assign` | a not-enrolled assignment (`get` returns the fallback) |
| `track(...)` | `nil`, nothing sent |
| `Shipeasy.see(e)...` | a no-op chain, nothing sent |
| `Shipeasy.on_change` | a no-op unsubscribe proc |
| `Shipeasy.override_flag` / `override_experiment` | ignored |
| `Shipeasy.override_strings` | ignored |
| `Shipeasy.i18n_script_tag` / `bootstrap_script_tag` | `""` |

## Keep the all-in-one entry

`gem "shipeasy-sdk"` (Bundler's default `require "shipeasy-sdk"`) still loads
core and all six modules, and starts them all when `c.modules` is unset. Every
existing integration keeps working without a change:

```ruby
# Gemfile
gem "shipeasy-sdk"
```

```ruby
Shipeasy.configure { |c| c.api_key = ENV.fetch("SHIPEASY_SERVER_KEY") }
```

You can still narrow it: setting `c.modules` under the all-in-one entry starts
only the listed modules (the others' code is loaded, but they fetch and answer
nothing).

## Third-party gems

- **`twitter_cldr`** — used only by i18n number and date formatting (`format`,
  and the ICU `{n, number}` / plural `#` / `{d, date}` arguments in `t`). It is
  loaded on the first formatting call, never by core or any other module. It is
  still installed with the gem in 4.x so existing i18n apps keep working.
- **`faraday`** — used only by `bug_reports` (and the optional Admin API
  client). It is not installed with the gem: add `gem "faraday"` if you use
  `Shipeasy::BugReports`. The first intake call loads it and raises a clear
  `LoadError` if it is missing.
- **`openfeature-sdk`** — only for the OpenFeature provider, which needs
  `Shipeasy::Flags` (and `Shipeasy::Events` for OpenFeature `track`). See
  [openfeature](openfeature.md).

## Rails

`shipeasy/core` mounts the anonymous-id Rack middleware. `shipeasy/i18n` adds
the view helpers and puts the published strings in front of Rails' `I18n`
backend — only when `Shipeasy::I18n` is configured. Put the requires in the
Gemfile `require:` list (above) so these Railties load before Rails initializes.

## Bug and feature intake

`Shipeasy::BugReports` files onto your project's ops queue with the **client**
key (`c.public_key`, scope `tickets:public_create`). It is a thin door to the
public intake in the [Admin API client](admin-api.md):

```ruby
# Gemfile: gem "shipeasy-sdk", require: %w[shipeasy/core shipeasy/bug_reports]
#          gem "faraday"
Shipeasy.configure do |c|
  c.public_key = ENV.fetch("SHIPEASY_CLIENT_KEY")
  c.modules    = [Shipeasy::BugReports]
end

Shipeasy::BugReports.create_bug(
  title: "Checkout 500s on Safari",          # required
  steps_to_reproduce: "Open the cart, tap the price row",
  priority: "high",                          # optional
  tags: ["ios", "checkout"],                 # optional — matched to existing tags
  user: { user_id: "u_1", plan: "pro" },     # optional — attaches what the reporter had on
)
Shipeasy::BugReports.create_feature_request(title: "Dark mode", use_case: "Reading at night")
```

When a report is for one of your customers only, name them with `scope`. Triage can
then limit the change to them, behind a feature flag Shipeasy creates:

```ruby
Shipeasy::BugReports.create_feature_request(
  title: "PO number on invoices",
  scope: { attr: "org_id", value: org.id, label: org.name },
)
```

Both return the created ticket. `Shipeasy::BugReports.intake` returns the
underlying client for the raw calls.

## Tests

`Shipeasy.configure_for_testing` and `configure_for_offline` start every
**loaded** module unless `c.modules` is set, so a test seeds whatever the code
under test reads.
