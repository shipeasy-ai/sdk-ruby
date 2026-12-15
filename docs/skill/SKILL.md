---
name: shipeasy-ruby
description: Use Shipeasy (feature flags, configs, kill switches, A/B experiments, i18n) from Ruby. Covers Shipeasy.configure + Client.new(user), modular requires (c.modules), get_flag/get_config/universe(name).assign/get_killswitch, track, testing, OpenFeature.
---

# Shipeasy Ruby SDK

Server-side Ruby gem (`shipeasy-sdk`) for Shipeasy: feature gates, dynamic
configs, kill switches, A/B experiments, metrics, `see()` error reporting, and
Rails i18n view helpers. Server-key only — never embed in a browser. Ruby 3.0+.

Two things only: **`Shipeasy.configure`** once at boot, then
**`Shipeasy::Client.new(user)`** per request.

> **Pulling deeper docs.** Each section below links its full reference page and
> copy-paste snippets — fetch any of them as raw Markdown when you need more than
> this summary. Discover the whole tree from the manifest:
> `https://shipeasy-ai.github.io/sdk-ruby/manifest.json` (lists every
> `pages/<key>.md` and `snippets/<group>/<leaf>.md`). All URLs below are
> `https://shipeasy-ai.github.io/sdk-ruby/…`.

## Configure once (boot)

```ruby
# config/initializers/shipeasy.rb
Shipeasy.configure do |c|
  c.api_key    = ENV.fetch("SHIPEASY_SERVER_KEY")
  # Optional: map your user object → the attribute hash (runs once in Client.new).
  c.attributes = ->(u) { { "user_id" => u.id, "plan" => u.plan } }
  # i18n only (public client key + profile):
  c.public_key = ENV.fetch("SHIPEASY_CLIENT_KEY")
  c.profile    = "default"
end
```

Omit `c.attributes` if your user object is already the attribute hash. For a
long-running server set `c.poll = true` to keep the blob fresh in the background;
the default (one-shot fetch, no thread) is serverless-friendly.

**Rails:** don't write the initializer by hand — run the generator:
`bin/rails generate shipeasy:install` (add `--i18n` to also inject
`<%= i18n_head_tags %>` into the app layout, `--no-poll` for serverless).

→ More: `pages/installation.md` (per-framework setup + generator),
`pages/configuration.md` (every option).

## Modules — load only what you use

`gem "shipeasy-sdk"` loads every module and starts them all (no change needed).
To load less, require core + the modules you use and list them — nothing else
(or the gems it needs) is loaded, and only what they need is fetched:

```ruby
# Gemfile
gem "shipeasy-sdk", require: %w[shipeasy/core shipeasy/flags shipeasy/errors]

# config/initializers/shipeasy.rb
Shipeasy.configure do |c|
  c.api_key = ENV.fetch("SHIPEASY_SERVER_KEY")
  c.modules = [Shipeasy::Flags, Shipeasy::Errors]
end
```

| Module | require | Covers |
| --- | --- | --- |
| `Shipeasy::Flags` | `shipeasy/flags` | get_flag / get_flag_detail / get_config / get_killswitch, flag+config overrides, on_change |
| `Shipeasy::Experiments` | `shipeasy/experiments` | universe(name).assign, exposures, override_experiment |
| `Shipeasy::Events` | `shipeasy/events` | track |
| `Shipeasy::Errors` | `shipeasy/errors` | see / see_violation / control_flow_exception, add_extras |
| `Shipeasy::I18n` | `shipeasy/i18n` | t, format, locale, i18n tags, Rails helpers + I18n backend |
| `Shipeasy::BugReports` | `shipeasy/bug_reports` | `create_bug` / `create_feature_request` (client key; needs `gem "faraday"`) |

Under `shipeasy/core`, an unset `c.modules` starts nothing. Calling a module that
is not configured never raises: it warns once (naming the module to add) and
returns the not-ready default (`get_flag` → `default`, `track` → nil, `see` →
no-op). → More: `pages/modules.md`.

## Evaluate (bound `Client.new(user)` — NO user arg)

Bind the user once per request, then call without re-passing it — experiments
are read by **universe** (a mutual-exclusion pool: the unit lands in <=1
experiment), and `track` is on the same bound client, so experiments are
end-to-end here:

```ruby
flags = Shipeasy::Client.new(current_user)   # runs the attributes transform once

flags.get_flag("new_checkout")               # bool; default: only when unresolved
flags.get_config("button_color", default: "blue")
flags.get_killswitch("payments")             # true = killed; optional switch_key

# Ask the UNIVERSE, not the experiment. Returns an Assignment (never raises):
#   .name / .group  → nil when not enrolled ·  .enrolled?  → group non-nil
#   .get(field, fallback = nil, exposure: true) → variant override ?? universe default ?? fallback
assignment = flags.universe("checkout").assign   # side-effect free; exposure fires on first get read
render_cta(assignment.get("label", "Buy now"))    # first read logs one deduped exposure (exposure: false to peek)

flags.track("purchase", { revenue: 49 })     # conversion / metric event
```

`get_flag_detail` returns a `FlagDetail` (`.value`, `.reason`: `RULE_MATCH`,
`DEFAULT`, `OFF`, `OVERRIDE`, `FLAG_NOT_FOUND`, `CLIENT_NOT_READY`).

→ More: pages `pages/flags.md` · `pages/configs.md` · `pages/killswitches.md`
(incl. named switches) · `pages/experiments.md`. Snippets
`snippets/release/{flags,configs,killswitches,experiments}.md` and
`snippets/metrics/track.md`.

## Testing (no network)

Use the `configure` siblings — seed overrides, read through the same `Client`:

```ruby
Shipeasy.configure_for_testing(
  flags:       { "new_checkout" => true },
  configs:     { "billing_copy" => { "title" => "Welcome" } },
  experiments: { "checkout_button" => ["treatment", { "color" => "green" }] },
)
Shipeasy::Client.new({ "user_id" => "u_123" }).get_flag("new_checkout") # => true

# flip a value on the spot, mid-test:
Shipeasy.override_flag("new_checkout", false)
Shipeasy.clear_overrides

# i18n: serve a profile's strings from memory (renders even under render_keys_only)
Shipeasy.configure_for_testing(strings: { "ru:prod" => { "mail.hi" => "Привет" } })
Shipeasy.override_strings("ru:prod", "mail.bye" => "Пока")
```

Offline (real rules from a snapshot / file):

```ruby
Shipeasy.configure_for_offline(path: "snapshot.json")
# or snapshot: { "flags" => {...}, "experiments" => {...} }, plus optional overrides
```

→ More: `pages/testing.md` (override helpers + a working example
`shipeasy-snapshot.json`).

## OpenFeature

```ruby
require "open_feature/sdk"          # optional dep: gem "openfeature-sdk" (Ruby ≥ 3.4)
require "shipeasy/sdk/openfeature"

Shipeasy.configure { |c| c.api_key = ENV.fetch("SHIPEASY_SERVER_KEY"); c.poll = true }
OpenFeature::SDK.configure { |c| c.set_provider(Shipeasy::OpenFeature::Provider.new) } # uses the global
```

Boolean → gate; string/number/object → config.

→ More: `pages/openfeature.md` (reason mapping, type routing).

## Error reporting — see()

```ruby
begin
  charge_card(order)
rescue => e
  Shipeasy.see(e).causes_the("checkout").to("use the backup processor")
end
```

Attach context inline on the terminal — `.to(outcome, {...})`. Never
`.causes_the(x).extras({...}).to(y)`: it splits the consequence sentence in half.
A stray `.extras` **after** `.to` is ignored with a warning (the report already
shipped), so the extras are dropped. To attach context from anywhere without
threading it into the rescue, buffer it earlier with
`Shipeasy.add_extras(order_id: id)` — it merges into every see() report later in
the same (fiber-local, per-request) scope.

The Rack middleware also reads the browser SDK's `X-SE-Correlation` header, so
every see() in that request carries `correlation_id` and Shipeasy links the
browser's error to this server exception — no code needed.

`Shipeasy.see_violation(name)` for non-exception problems;
`Shipeasy.control_flow_exception(e).because(...)` marks expected control flow
(reports nothing).

→ More: `pages/error-reporting.md` · snippets `snippets/ops/see.md`
(`.extras`, `add_extras`, violations, control-flow exceptions).

## i18n (Rails)

Rails' own `t` / `I18n.t` (lazy lookups, model names, validation messages)
read Shipeasy first, then `config/locales/*.yml` — installed automatically once
`c.public_key` is set; `c.i18n_backend = false` opts out. `I18n.locale` picks the
profile `<locale>:<env>` (env from `config.profile`, else `prod`); `{{var}}` reads
as `%{var}`. Keep using `t` — no call-site rewrite to `i18n_t` needed.

```erb
<h1><%= t(".title", name: current_user.name) %></h1>
<%= i18n_head_tags %>
<h1><%= i18n_t("hero.title", name: current_user.name) %></h1>
<%# plurals: count picks q.count.one/.few/.many/.other, or an ICU block %>
<p><%= i18n_t("q.count", count: @questions.size) %></p>
```

Outside views (mailers, jobs, services — Rails optional), with the JS SDK's
`(key, fallback, vars)` shape; a missing key returns the fallback:

```ruby
Shipeasy::I18n.t("email.welcome.subject", "Welcome, {{name}}", name: user.name, profile: "ru:prod")
```

Values and fallbacks are ICU messages, rendered the same as the JS SDK and the
CDN loader: `{{name}}` / `{name}`, `{n, number}` (`integer`, `percent`),
`{d, date}` / `{d, time}` (`short` … `full`; a `Time`, `Date`, epoch ms or ISO
string), `{n, plural, offset:1 =0 {…} one {# …} other {# …}}`,
`{n, selectordinal, one {#st} two {#nd} few {#rd} other {#th}}`,
`{g, select, female {…} other {…}}`. A missing variable or a broken block
renders as its source text; it never raises. No apostrophe quoting.

```ruby
Shipeasy::I18n.t("reply", "{g, select, female {She} other {They}} replied", g: user.gender)
Shipeasy::I18n.t("due", "Due {d, date}", d: task.due_at, profile: "ru:prod") # "Due 05.03.2026"
```

Dates, numbers, money and lists in the profile's locale (same strings as the JS
SDK's `i18n.format`; Rails optional):

```ruby
Shipeasy::I18n.format.date(order.created_at, profile: "ru:prod")   # "11.12.2026"
Shipeasy::I18n.format.date(t, weekday: :short, month: :short, day: :numeric) # Intl.DateTimeFormat keys: "Mon, Dec 21"
Shipeasy::I18n.format.currency(10, "EUR", profile: "ru:prod")      # "10,00 €"
Shipeasy::I18n.format.list(%w[SMS email], profile: "ru:prod")      # "SMS и email"
Shipeasy::I18n.format.relative(-3, unit: :day, profile: "ru:prod") # "3 дня назад"
```

`Shipeasy::I18n.locale(profile:)` (view: `i18n_locale`) returns the profile's BCP 47
locale (`"ru"` for `ru:prod`, `"en"` when it names none) for `<html lang>` or another library.

Anywhere (Rails or not): `<%= Shipeasy.i18n_script_tag %>` emits the loader tag
(public client key). Every argument is optional — key, profile and CDN base come
from `configure`; pass one only to override it for that tag.

→ More: `pages/i18n.md` · snippets `snippets/i18n/{setup,render,format}.md`.

## Other surfaces

- Anon bucketing: `Shipeasy::SDK::RackMiddleware` mints the shared `__se_anon_id`
  cookie (Rails Railtie auto-mounts it); anonymous `get_flag` then just works.
- DevTools overrides on the server: the same middleware (Rails auto-mounts it)
  verifies the signed `se_ov` cookie once per request, so a signed-in DevTools
  user's overrides apply to `Client` reads (programmatic override > cookie >
  normal). Outside Rack: `Shipeasy.with_request_overrides(cookie_header) { ... }`.
  Fail closed (needs the override key Shipeasy serves, a valid unexpired
  signature); the `X-Shipeasy-Overrides` header (browser `getOverrideHeaders()`)
  is read as a fallback for APIs on a sibling subdomain, and
  `with_request_overrides(cookie, overrides_header: h)` takes it manually; unsigned `?se_gate_` URL params stay client-only unless you opt in to
  the dev-only `se_ov_dev` cookie with `c.dev_overrides = true` (ignored in production).
- `c.private_attributes = ["email"]` strips keys from outbound events.
- `c.clean_backtrace` (default on) filters `see()` stacks to app frames via `Rails.backtrace_cleaner`; set `false` for raw backtraces.
- `c.sticky_store = Shipeasy::SDK::InMemoryStickyStore.new` pins experiment assignment.
- SSR tags — all arguments optional (defaults from `configure`), html_safe under Rails:
  `Shipeasy.bootstrap_script_tag(user)`, `Shipeasy.i18n_script_tag`,
  `Shipeasy.devtools_script_tag` (overlay; needs `c.project_id` + `c.public_key`;
  opens with Shift+Alt+S or `?se=1`).
- `Shipeasy.on_change { ... }` (requires `c.poll = true`) fires after a poll fetches new data.

→ More: `pages/advanced.md`.
