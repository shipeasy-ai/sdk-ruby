# Changelog

## 4.16.1 (2026-12-30)

### Fix: the public intake now receives the client key

- `Shipeasy::BugReports.create_bug` / `create_feature_request` and
  `Shipeasy::Admin::Client#ops.create_public_bug` / `create_public_feature_request`
  sent an empty `X-SDK-Key` header: the client key was stored under the auth
  scheme's name (`clientSdkKey`) but the generated client reads it under the
  header name (`X-SDK-Key`), so the intake never saw the key.

## 4.16.0 (2026-12-30)

### Say which customer a report is for

- **Admin client:** `ErrorCode` gains `PUBLISHER_NOT_CONNECTED`, resynced from the admin API spec.
- **Admin client:** a public bug or feature request takes `scope`, the one user or account of
  yours it is for (`PublicTicketScope`: `attr`, `value`, `label`). Triage can then limit the
  change to them, behind a feature flag Shipeasy creates.
- `Shipeasy::BugReports.create_bug` / `create_feature_request` take it as a hash.

## 4.15.0 (2026-12-15)

### Modular: load only the modules you use

The gem is now one core plus six modules, each its own require path:
`shipeasy/flags`, `shipeasy/experiments`, `shipeasy/events`,
`shipeasy/errors`, `shipeasy/i18n`, `shipeasy/bug_reports`. Require
`shipeasy/core` and the modules you use, and list them in the one configure
call:

```ruby
# Gemfile
gem "shipeasy-sdk", require: %w[shipeasy/core shipeasy/flags shipeasy/errors]

Shipeasy.configure do |c|
  c.api_key = ENV.fetch("SHIPEASY_SERVER_KEY")
  c.modules = [Shipeasy::Flags, Shipeasy::Errors]
end
```

No other module's code, and no gem only another module needs, is loaded. The
SDK fetches only what the listed modules use: `/sdk/flags` for flags or
experiments (experiments evaluates targeting and holdout gates), and
`/sdk/experiments` only for experiments; with only errors or events it
fetches nothing and starts no poll thread. A call into a module you did not
configure never raises: it warns once, naming the module to add, and returns
the not-ready default (`get_flag` → `default`, `track` → `nil`, `see` → a
no-op chain).

`Shipeasy::BugReports.create_bug` / `create_feature_request` file onto the ops
queue with the client key — a thin door to the existing public intake in
`Shipeasy::Admin` (needs `gem "faraday"`).

**No change for existing apps.** `require "shipeasy-sdk"` (Bundler's default
for `gem "shipeasy-sdk"`) still loads every module and starts them all when
`c.modules` is unset. Every public constant and method — including
`Shipeasy::Engine`, `Shipeasy::SDK.see` and `Shipeasy.flags` — keeps working.

**`twitter_cldr` stays a dependency in 4.x.** It is used only by the i18n
module and is loaded lazily on the first formatting call, so core and the
other modules never load it. It is not made optional yet because `t` itself
renders `{n, number}` and plural `#` through it: removing it from the gemspec
in a minor would break existing i18n apps on upgrade. A missing
`twitter_cldr` now raises a `LoadError` that says which gem to add; making it
optional is a 5.0 change.

### i18n: Intl date options, test strings, and reported fetch failures (shipeasy ops #749)

- **`Shipeasy::I18n.format.date` / `time` take `Intl.DateTimeFormat` field
  options** — `weekday`, `era`, `year`, `month`, `day`, `hour`, `minute`,
  `second`, `hour12` — with the same values as JS, or a CLDR `skeleton:`. Only
  the named fields render, in the locale's order: `date(t, weekday: :short,
  month: :short, day: :numeric)` is "Mon, Dec 21", as in the browser. Before,
  only `date_style:` / `time_style:` existed, so a short date without the year
  had no Ruby equivalent.
- **Test strings.** `Shipeasy.configure_for_testing(strings: { "ru:prod" => {
  key => value } })` and `Shipeasy.override_strings(profile, strings)` serve a
  profile's i18n strings from memory, so a test can check a translated render
  without patching `LabelFetcher`. They render even under `render_keys_only`;
  `clear_overrides` drops them.
- **A failed strings fetch is reported.** `LabelFetcher#fetch` used to log a
  Rails warning and return nil, so a missing `public_key`, a 401 or a timeout
  silently rendered every server string in its fallback. It still returns nil,
  but now reports through `see()` ("i18n strings" → "render the fallback copy")
  with the `profile`, `http_status` and `error` class, and logs outside Rails
  too. A missing `public_key` is caught before any request is made.

### Admin client: three new error codes

- **Admin client:** `ErrorCode` gains `GENERATOR_NOT_CONNECTED`, `GENERATOR_BALANCE`
  and `SPEND_LIMIT`, resynced from the admin API spec.

## 4.14.0 (2026-12-13)

### ICU message formatting, identical to the browser

`t`, `i18n_t` and the Rails backend only expanded `{count, plural, …}` blocks
(plus `{{var}}`), so a string using any other ICU argument rendered differently
on the server than in the browser. Values and fallbacks now go through
`Shipeasy::I18n::Message`, the same ICU subset and output as sdk-ts `i18n.t()`
and the CDN loader: `{name}`, `{n, number}` (`integer` / `percent`),
`{d, date}` / `{d, time}` (`short` … `full`), `plural` with `offset:k` and
`=N`, `selectordinal` (a CLDR ordinal table next to the cardinal one), and
`select`; `#` is the locale-formatted number of the innermost plural. It is
checked against the platform's 64 golden vectors
(`spec/fixtures/i18n-message-vectors.json`, vendored byte-for-byte).

Behaviour changes: a `{{var}}` whose variable is `nil` or absent now stays
verbatim (it used to become an empty string when `nil`), `{name}` is now
interpolated, a numeric string counts as a number in `plural`, and a broken
block renders as its source text. Numbers and dates use
`Shipeasy::I18n.format`; no new dependency. The cardinal rules for Hebrew
(`two`) and Danish (fractions) now match CLDR.

## 4.13.0 (2026-12-12)

### Rails `t` / `I18n.t` read the published Shipeasy strings

Rails apps had to rewrite every `t(...)` into `i18n_t(...)` to get Shipeasy
copy, and model names, validation messages and mailer subjects never saw it.
The Railtie now puts `Shipeasy::I18n::Backend` in front of the app's
`I18n.backend` once `c.public_key` is set: the published profile answers first
and anything it doesn't hold falls through to `config/locales/*.yml`.
`I18n.locale` picks the profile `<locale>:<env>` (env from `config.profile`,
else `prod`), Shipeasy `{{var}}` reads as Rails `%{var}`, plurals use the gem's
CLDR rules, and each locale is fetched once per `label_file_cache_ttl`. Under
`render_keys_only` nothing is fetched and a key no backend holds renders as
the key. Opt out with `c.i18n_backend = false`.

## 4.12.0 (2026-12-12)

### `Shipeasy::I18n.locale` / `i18n_locale` (shipeasy ops #743 parity)

`i18n.locale` in the TypeScript SDK had no Ruby counterpart, so code that
hands the locale to another library (`I18n.l`, a PDF renderer, `<html lang>`)
had to parse the profile name itself. `Shipeasy::I18n.locale(profile: nil)`
and the `i18n_locale(profile: nil)` view helper return the BCP 47 locale the
profile renders in (`ru` for `ru:prod`, `pt-BR` for `pt-BR:prod`), or `en`
when the profile names none. Same rule `t` and `format` use. Additive.

## 4.11.0 (2026-12-12)

### `Shipeasy::I18n.format` — dates, numbers, money and lists in the profile's locale (shipeasy ops #747)

Server-written copy (emails, SMS, PDFs, notifications) had no way to format
values in the profile's locale. `Shipeasy::I18n.format.date / time / number /
currency / list / relative(value, profile:, **opts)` is the Ruby counterpart of
`i18n.format` in the TypeScript SDK, with the same defaults (numeric date, hour
and minute, up to 3 fraction digits, conjunction lists, `numeric: :auto`
relative time), so server and browser render the same strings. The locale is
the profile name's head (`ru:prod` → `ru`). Locale data is CLDR via the new
runtime dependency `twitter_cldr`, loaded on the first call.

## 4.10.0 (2026-12-12)

### `Shipeasy::I18n.t` translates outside views, with a fallback (shipeasy ops #747)

`i18n_t` existed only as a view helper, so mailers, jobs and services had to
include `Shipeasy::I18n::ViewHelpers` to translate, and a missing key rendered
the key itself. `Shipeasy::I18n.t(key, fallback = nil, variables = {}, profile:)`
works anywhere, Rails or not, with the same arguments as `i18n.t()` in the
TypeScript SDK. A missing key, or a profile that can't be fetched, returns the
fallback rendered with the same variables and plural rules. Variables take
keywords or a hash, and a numeric `count` selects a plural form as in 4.9.0.
`i18n_t` now resolves through the same code. Without `Rails.cache`, fetched
profiles are now cached in process for `label_file_cache_ttl`, so a plain-Ruby
caller does not refetch the profile on every call.

## 4.9.1 (2026-12-12)

### `i18n_head_tags(profile:)` loads the profile it inlines (shipeasy ops #740)

`i18n_head_tags(profile:)` passed the profile only to the inline label data;
the loader `<script>` still carried `config.profile`, so the loader replaced
the inlined per-user language with the default one. The view helper
`i18n_script_tag` now takes `profile:` (default `config.profile`) and
`i18n_head_tags` forwards it, so both halves name the same profile.

## 4.9.0 (2026-12-12)

### Plural forms in `i18n_t` (shipeasy ops #744)

A numeric `count` now selects a plural form for the profile's locale.
`i18n_t` looks up `key.<category>` (`zero`/`one`/`two`/`few`/`many`/`other`),
then `key.other`, then `key`. ICU blocks (`{count, plural, =0 {…} one {# …}
other {# …}}`) in values are expanded. The CLDR cardinal rules for common
locales are built in, and any other locale uses the English rule. The behaviour
matches `i18n.t()` in sdk-ts 9.6.0.

`i18n_t` also accepts variables as bare keywords (`i18n_t("hero.title",
name: n)`), which is the form the docs show. On Ruby 3 that form raised
`ArgumentError` (unknown keyword) before this release.

## 4.8.0 (2026-11-21)

### Overrides reach APIs on sibling subdomains (shipeasy ops #714)

`RackMiddleware` now also reads the `X-Shipeasy-Overrides` request header
(cookie-header syntax, sent by the browser SDK's `getOverrideHeaders()`) as a
fallback for `se_ov` / `se_ov_dev`, for an API on a different subdomain or a
token-auth API the cookie does not reach. Same verification and dev guards; the
`Cookie` header wins per cookie name. `Shipeasy.with_request_overrides` takes an
optional `overrides_header:` keyword. Additive.

## 4.7.0 (2026-11-21)

### Dev-only `se_ov_dev` URL override cookie for server reads (shipeasy ops #714)

Opt-in `c.dev_overrides = true` (default false) makes the Rack middleware and
`Shipeasy.with_request_overrides` also honour the unsigned `se_ov_dev` cookie
the browser SDK writes from `?se_gate_x=true` style URL params, so URL overrides
reach server reads on a dev machine without DevTools sign-in. Honoured on
non-production processes only (`SHIPEASY_ENV`, then `RAILS_ENV` / `RACK_ENV` /
`APP_ENV`; unset means production; test mode counts as non-production); ignored
with one warning in production, where the cookie is never read. Precedence:
programmatic > signed `se_ov` > `se_ov_dev` > evaluation. Additive.

## 4.6.0 (2026-11-21)

### Signed DevTools overrides reach server-side reads (shipeasy ops #714)

A signed-in DevTools overlay mirrors its overrides (including `?se_gate_x=true`)
into a signed `se_ov` cookie, but server reads ignored it. `RackMiddleware`
(auto-mounted by the Railtie) now verifies the cookie once per request against
the project override key served in `/sdk/flags` and scopes it to the request;
`Shipeasy::Client` reads then resolve programmatic override > signed cookie >
normal evaluation (`get_flag`/`get_flag_detail` with reason `OVERRIDE`,
kill switches, configs, experiment groups). New
`Shipeasy.with_request_overrides(cookie_header) { ... }` does the same outside
Rack. Fail closed: no served key, bad/expired signature or key-id mismatch means
no overrides. Unsigned `?se_gate_` URL params stay client-only. Additive.

## 4.5.0 (2026-11-19)

### see() reports carry the browser's request correlation token

`Shipeasy::SDK::RackMiddleware` (auto-mounted by the Railtie) now reads the
`X-SE-Correlation` header the browser SDK sends on every same-origin request,
and every `see()` fired while serving that request carries it as
`correlation_id`. Shipeasy joins on it to record the server exception as the
cause of the browser error it produced. Before this no Ruby report carried the
token, so a client error was never linked to the Rails exception behind it.
Malformed tokens are dropped; the token is cleared with the rest of the
request context.

## 4.4.0 (2026-11-08)

### Public tickets carry the reporter's identity (`user`)

`CreatePublicBugRequest` and `CreatePublicFeatureRequestRequest` take an optional
`user` — the same user attributes you pass the SDK to evaluate flags. Shipeasy
evaluates every flag, kill switch and running experiment for that user when the
ticket is filed and stores what they had on as `context.reporter`, which the
dashboard and the agent working the ticket read. `OpsItemContext` gains the
typed `reporter` block (`OpsReporterContext`, `OpsReporterFlag`,
`OpsReporterKillswitch`, `OpsReporterExperiment`). Additive; regenerated from the
SDK spec.

## 4.3.0 (2026-11-03)

- Admin API client: `list_ops_items` — list the ops queue, with the new `reporter`
  (filer's email, case-insensitive) and `closed_since` filters; every item now
  carries `closed_at`. Regenerated from the server-SDK spec, which gains
  `GET /api/admin/ops`.

- Gem metadata: `homepage` / `homepage_uri` are `https://shipeasy.ai` instead
  of the GitHub repo (`source_code_uri` still points there).

## 4.2.0 (2026-10-26)

### Public tickets accept `tags`

`create_public_bug` / `create_public_feature_request` bodies now validate their
`tags` field (at most 50 names, each 1–64 characters), and the edge worker now
honours it: each name is matched case-insensitively against the project's
existing tags — reused when it matches, created when it doesn't — and attached
to the filed ticket. Previously the field was accepted and silently dropped.

## 4.1.0 (2026-08-14)

### A public ticket can name its own dedupe key

`Ops#create_public_bug` and `Ops#create_public_feature_request` accept a
`dedup_key`. Without one, the intake derives a ticket's dedupe identity from
(title, `context.step`) — a grain that fits a retried installer and little else,
so a caller that already knows what "the same failure" means either filed
near-duplicates (any wording change misses) or had its repeat swallowed as a
no-op that left the ticket stale.

With one, the caller owns that grain: a repeat carrying the same key re-triggers
the open ticket holding it. Its fields are refreshed from the new payload and a
"re-triggered" comment records the occurrence, so one recurring failure stays one
ticket with its history intact. The response then carries `updated: true`
alongside `deduped`. Triage state a human owns — status, priority, assignee,
tags — is untouched, and a resolved ticket no longer holds the key, so a failure
that comes back after being closed files fresh.

Additive: omit `dedup_key` and behaviour is unchanged.

### Fixed

The README generator's license footer still cited `experiment-platform/…`, a
private-repo path no reader could open. It now links the public Rollouts &
bucketing page — the same fix `4.0.0`'s successor applied to `README.md` itself,
which the generator promptly overwrote (and which turned CI red).

## 4.0.0 (2026-07-27)

### BREAKING: the optional Admin API client is now seven purpose-built operations

`admin/openapi.json` is no longer a copy of the full Shipeasy admin spec. It is
the dedicated **server-SDK contract** — 7 of 127 operations, 18 of 256 schemas —
hand-authored in the monorepo as `marketplace/openapi/spec/openapi-sdk.yaml` and
bundled to `openapi-sdk.json`. The vendored spec drops from ~912 KB to ~59 KB and
the generated client shrinks accordingly.

The client now exposes **three** resource groups instead of seventeen:
`flags`, `killswitch`, `ops`. Between them they carry three capabilities:

- **File a public ticket** — `create_public_bug`, `create_public_feature_request`
- **Toggle a kill switch** — `toggle_killswitch`
- **Manage a flag's whitelist** — `get_gate_whitelist`, `set_gate_whitelist`, `add_to_gate_whitelist`,
  `remove_from_gate_whitelist`

These are new, purpose-built endpoints, not the generic CRUD routes with a
narrower keep-set. Filing a bug no longer means setting a `type` discriminator on
a union body; flipping a kill switch no longer means reading it first and PUTting
the value back; managing a whitelist no longer means GETting a gate, splicing its
gatekeeper `stack`, and PATCHing the whole thing (a lost-update waiting to
happen). Each is one call.

Everything else — listing, generic CRUD, experiments, metrics, events, configs,
universes, attributes, i18n (keys/drafts/profiles), errors, alerts, connectors,
projects, api keys, ops comments — was removed. Those operations remain fully
available through the Shipeasy CLI and MCP, which consume the complete spec. The
base SDK (flag/config/experiment evaluation, `track`, `see()`) is **unaffected**:
it never used the admin client.

The two public ticket operations are **not** admin-API calls. They are served by
the Shipeasy edge worker (`api.shipeasy.ai`) and authenticate with a **client**
SDK key carrying the `tickets:public_create` scope — the credential a CLI, an
installer, or a browser bundle can safely embed. Items are filed as
`pending_approval` and dedupe by title against the open ticket already tracking
them. The generated client routes those two to the edge host on its own; supply
the client key with `Client.new(..., client_key:)` and it is sent as `X-SDK-Key`.

A monorepo pre-commit hook now blocks any commit that changes the admin spec
while this vendored copy is stale, so the two can no longer silently drift — the
condition that had let the vendored spec fall 41 operations behind.

### Docs: where `see()` extras go in the chain

`causes_the(subject)` and `.to(outcome)` are two halves of one sentence, so the
docs no longer teach `causes_the(x).extras({...}).to(y)` — wedging the debug
payload between the subject and the outcome splits the consequence in half and
is hard to read. That shape is now a documented hard ban.

`.to` fires synchronously here, so a trailing `.extras` after `.to` is still
warned-and-ignored (it never raises into the rescue block) and its extras are
dropped. Pass them inline as `.to(outcome, extras)`, or buffer them earlier with
`Shipeasy.add_extras` when the context already exists above the rescue. Docs,
snippet, skill and the `see.rb` header comment updated to match.

## 3.8.0 (2026-07-26)

### The SSR bootstrap tag loads `/sdk/runtime.js`

`bootstrapScriptTag` now points at `/sdk/runtime.js` instead of the retired
`/sdk/bootstrap.js`, and emits both marker attributes (`data-se-bootstrap` for
the npm client SDK, `data-se-boot` for the runtime). The `data-*` payload is
unchanged, so this is a drop-in — but the emitted markup differs, so snapshot
tests asserting the old `src` need updating.

`bootstrap.js` did two things beyond relaying attributes: minting the
`__se_anon_id` cookie and publishing `window.__SE_BOOTSTRAP`. The runtime now
does both, and additionally installs a working `window.shipeasy` from the SSR
payload — so an SSR page gets the vanilla-JS API for free, with one request
fewer than before.

**`/sdk/bootstrap.js` no longer exists.** Pages served by an older version of
this SDK will 404 on that tag and lose the anon cookie, so upgrade before the
next deploy.

## 3.7.0 (2026-07-26)

### feat: the SSR tag helpers take every argument from `configure`, plus a devtools tag

- **`Shipeasy.i18n_script_tag` and `Shipeasy.bootstrap_script_tag` now take no
  required arguments.** Each falls back to what `Shipeasy.configure` already
  set — `client_key` → `config.public_key`, `profile` / `i18n_profile` →
  `config.profile`, `base_url` → `config.cdn_base_url`, and `bootstrap_script_tag`'s
  `user` → an anonymous request. Every argument is still accepted, and an
  explicit one wins, so this is for one-off overrides rather than repeating your
  configuration at each callsite:

  ```erb
  <%= Shipeasy.i18n_script_tag %>
  ```

- **New `Shipeasy.devtools_script_tag`** emits the hosted devtools overlay bundle
  (`se-devtools.js`) with `data-project-id` + `data-client-api-key`, `defer` by
  default. The overlay opens with **Shift+Alt+S** or on any page loaded with
  `?se=1`. Its arguments are optional the same way.
- **New `c.project_id` configure option** (`proj_…`) — what the devtools tag
  reads. A tag built with a missing project id / public key still renders, and
  the SDK logs a warning naming the setting to fill in.
- **The returned tags are `html_safe` under Rails**, so `<%= Shipeasy.i18n_script_tag %>`
  renders markup with no `.html_safe` at the callsite. Every interpolated value
  was already HTML-escaped as the tag was built. Outside Rails they are plain
  Strings, unchanged.
- **Behaviour change:** the profile a tag carries when you don't pass one is now
  `config.profile` (default `"default"`) instead of the hard-coded `"en:prod"`.
  A call that relied on the old implicit `"en:prod"` should either set
  `c.profile` or pass the profile explicitly. This makes the package-level tags
  agree with the Rails `i18n_head_tags` view helper, which already read
  `config.profile`.

## 3.6.1 (2026-07-25)

### fix: `i18n_head_tags` no longer swallows the markup after it

- **The i18n loader `<script>` is now closed properly.** The Rails view helper
  `i18n_script_tag` built its tag with ActionView's `tag(:script, …)`, which
  renders a self-closing `<script … />`. HTML has no self-closing script: the
  parser treats everything up to the next `</script>` as that script's body, so
  whatever the layout emitted after `i18n_head_tags` in the `<head>` — the
  `bootstrap_script_tag`, most often — was silently swallowed and never ran. It
  now renders `<script …></script>`.
- Only the Rails view helper was affected. The framework-agnostic
  `Shipeasy.i18n_script_tag` / `bootstrap_script_tag` write their own closing
  tags and were always correct.

## 3.6.0 (2026-07-19)

### feat: carry the server-identified user on the SSR bootstrap tag as `data-user`

- **`bootstrap_script_tag` now emits `data-user`** — the request user's identity
  traits (minus `anonymous_id`, dropping nil/empty values) as HTML-escaped JSON,
  right after `data-anon-id`. The browser SDK reads it via
  `JSON.parse(el.getAttribute("data-user"))` and adopts the identity on first
  paint, so a Ruby-backend + JS-frontend app never flips from anonymous to
  identified after hydration — both sides bucket on the same identity from the
  first render. See `experiment-platform/18-identity-bucketing.md`.
- **Anonymous requests are unaffected** — a user with only `anonymous_id` (or an
  empty user) emits no `data-user`. Traits are serialized with deterministic key
  ordering for stable output.
- Mirrors `@shipeasy/sdk` (TS) 7.9.0 and the Python SDK 0.20.0.

## 3.5.1 (2026-07-19)

### fix: honor the gatekeeper stack in local gate evaluation

- **Local gate eval now evaluates a gate's ordered gatekeeper `stack`** (the
  modern KV shape) instead of only the flat `rules` + `rolloutPct` columns.
  Entries are tried top-to-bottom and the gate passes on the first whose rules
  match **and** whose rollout bucket hits — each entry buckets at its own
  rollout %, with linear time ramps supported. This mirrors `@shipeasy/core`'s
  `evalGatekeeper` and the edge worker.
- **Fixes a wrong `false` for whitelisted callers.** The flat columns are lossy:
  a whitelist condition at 100% followed by a 0% public rollout flattens to
  `rules: [project_id in [...]]`, `rolloutPct: 0`, which the old flat path read
  as "matches whitelist AND in the 0% bucket" = never true. The stack now
  short-circuits on the matching 100% condition.
- **No behaviour change for stack-less gates** — they keep the exact legacy flat
  evaluation.

### see(): cleaned, application-only backtraces on Rails

- **`c.clean_backtrace` (default `true`)** — `see()` error stacks are now
  filtered to your **application** frames, with gem/framework noise stripped, so
  a report reads like the part of the stack you can act on. This leverages
  Rails' own `Rails.backtrace_cleaner` (`ActiveSupport::BacktraceCleaner`) — the
  SDK does not invent its own frame-filtering rules, it reuses the cleaner Rails
  already uses for its error pages.
- **No-op outside Rails.** With no Rails backtrace cleaner present, the raw
  backtrace is sent unchanged.
- **Never loses the whole stack.** If the cleaner would strip *every* frame (an
  error that lives entirely in framework/gem code), or it raises, the SDK falls
  back to the raw backtrace.
- Set `c.clean_backtrace = false` to always report the full, unfiltered
  backtrace.

## 3.4.0 (2026-07-13)

### see(): inline extras on `.to`, ambient per-request extras, no ordering footgun

- **`.to(outcome, extras)`** — the terminal now takes the extras inline, e.g.
  `see(e).causes_the("checkout").to("use cached prices", { order_id: oid })`.
  Equivalent to a final `.extras(...)`; folds under any earlier `.extras` (later
  wins). So there is no longer an order to remember.
- **A `.extras` chained AFTER `.to` no longer raises.** Previously it ran on
  `.to`'s return value and raised `NoMethodError` — inside your rescue block, the
  worst place. `.to` now returns the chain; a post-`.to` `.extras` is ignored
  with a warning (the report already shipped). Use `.to(outcome, extras)` or
  `Shipeasy.add_extras` for late context.
- **`Shipeasy.add_extras(...)` / `Shipeasy.clear_extras`** — an ambient
  per-request extras buffer. Call `Shipeasy.add_extras(order_id: id, tenant: t)`
  from anywhere (any layer, not just the rescue) and every `see()` report that
  fires later in the same request merges it in. The buffer is **fiber-local**
  (concurrent requests never bleed), attaches to *every* report in scope, and is
  cleared per request by the Rack middleware (Rails auto-mounts it; outside Rack,
  call `Shipeasy.clear_extras` at the end of a unit of work). A chained
  `.extras` / `.to` extra overrides an ambient key of the same name; ambient
  extras are sanitized and private-attribute-stripped like any other.

## 3.3.0 (2026-07-10)

### i18n render-keys-only mode (testing)

- **i18n:** new `render_keys_only` config makes the `i18n_t` view helper return
  the translation **key** verbatim instead of resolving its value (no fetch, no
  interpolation), so specs/snapshots assert against stable data instead of copy
  that changes when a translation is edited. **Defaults on when the native env
  is `"test"`** (`RAILS_ENV` / `RACK_ENV` / `SHIPEASY_ENV` / `APP_ENV`), off
  otherwise. Set `c.render_keys_only = true/false` in `Shipeasy.configure` to
  override. Adds `Shipeasy::SDK::Env.is_test_env` and
  `Shipeasy.config.render_keys_only?`.

### Experiment exposure now fires on read, with a peek opt-out

`universe(name).assign` is now **side-effect free** — it picks the experiment and
resolves the params but logs nothing. The single (deduped) exposure fires on the
**first `assignment.get(...)` read** of an enrolled assignment: reading *is* the
exposure. Two behaviours change:

- **`Assignment#get` gains an `exposure:` keyword** —
  `get(field, fallback = nil, exposure: true)`. Pass `exposure: false` to read a
  param *without* logging an exposure (peek for a log line / debug view). The
  default keeps the read-logs-the-exposure behaviour.
- **Exposure dedup is now durable** — still deduped once per process, and now
  also durably per `(unit, experiment, group)` server-side, so re-reads and
  repeat runs never double-count.

### Durable forced-but-gated ID / cohort overrides

The experiment resolver now honours durable **ID overrides** and **cohort/gate
overrides** that are *forced but still gated*: a matched override pins the group
only when the unit passes targeting and isn't held out, and ID overrides beat
cohort overrides. This is consumed via the experiments blob — no new user-facing
SDK API. Running experiments are byte-identical; the new ordering rides
`hash_version: 3`.

## 3.1.1 (2026-07-08)

### Rails generator pins network egress to the environment

`rails generate shipeasy:install` now writes
`c.is_network_enabled = Rails.env.production?` into the generated
`config/initializers/shipeasy.rb`, so a freshly-scaffolded Rails app is fully
active in production and completely quiet in development / test. Set it to `true`
to load flags in development, or remove the line to let the SDK infer production
from `RAILS_ENV`/`RACK_ENV`/`APP_ENV`.

## 3.1.0 (2026-07-08)

### Environment-derived network & telemetry (egress) defaults

The SDK is now **quiet by default outside production**. Two egress controls
default **ON in production and OFF in every other environment**, so an app that
embeds `shipeasy-sdk` makes **no outbound request from a dev machine or CI**
unless it opts in:

- **`is_network_enabled`** (new `configure` option) — the master switch for ALL
  outbound requests: flag/experiment/config fetch, `track`, exposure logging,
  `see()` reports, SDK self-monitoring, **and** telemetry. When off the SDK is
  fully offline: reads answer from your overrides / in-code defaults and nothing
  is sent.
- **`disable_telemetry`** (existing option) — its **default is now
  environment-derived** rather than always-on: telemetry is ON in production and
  OFF outside it. Forced off whenever `is_network_enabled` is off.

"Production" is decided by a new `Shipeasy::SDK::Env.is_production_env` helper
with this precedence:

1. A native runtime env var, checked in order: `SHIPEASY_ENV`, `RAILS_ENV`,
   `RACK_ENV`, `APP_ENV`. `"production"`/`"prod"` (case-insensitive) ⇒ production;
   any other present value ⇒ not production.
2. If none is set, fall back to the SDK's own `env` option (defaults to `"prod"`),
   so a real production deploy stays ON by default.

**Behaviour change / how to restore the old always-on behaviour.** Existing apps
that ran the SDK in a non-production environment and relied on live network/
telemetry will now be offline there. To keep the previous behaviour, either set a
production env var (e.g. `RAILS_ENV=production` / `SHIPEASY_ENV=production`) in
that environment, or opt in explicitly:

```ruby
Shipeasy.configure do |c|
  c.api_key            = ENV.fetch("SHIPEASY_SERVER_KEY")
  c.is_network_enabled = true   # force the network on regardless of environment
end
```

Explicitly-passed `is_network_enabled` / `disable_telemetry` values always
override the environment-derived default. Test mode (`configure_for_testing` /
`configure_for_offline`) is unchanged — it forces the SDK fully offline as before.

## 3.0.0 (2026-07-08)

### Breaking — experiments are now read by universe, not by name

The whole experiment read surface is replaced. A **universe is a mutual-exclusion
pool**: a unit is enrolled in **at most one** experiment in it, so you ask a
universe for an assignment instead of naming an experiment. `get_experiment` and
`log_exposure` are **removed** from both `Shipeasy::Client` and `Shipeasy::Engine`.

```ruby
# Before (removed):
result = flags.get_experiment("checkout_color", { button_color: "red" })
if result.in_experiment && result.group == "treatment"
  render(result.params[:button_color])
end
flags.log_exposure("checkout_color")

# After — bound Client (user bound at construction, no user arg):
exp = flags.universe("checkout").assign
render(exp.get("button_color", "red"))   # auto-logs a single exposure when enrolled

# After — Engine (advanced; pass the user):
exp = engine.universe("checkout").assign(user)
```

- **`universe(name).assign`** returns an `Shipeasy::SDK::Eval::Assignment`:
  - `#name` — the experiment the unit landed in, or `nil` when not enrolled.
  - `#group` — the assigned variant, or `nil` when not enrolled.
  - `#enrolled?` — boolean (`group` is non-nil).
  - `#get(field, fallback = nil)` — resolves **variant override ?? universe
    default ?? fallback**. Works even when not enrolled (you get the universe
    default), because the universe now owns the param schema + defaults. No more
    `default_params`/`decode`.
- **Auto-exposure.** `assign` logs a single exposure when the unit is enrolled
  (deduped per process). The manual `log_exposure` primitive is gone — reading
  *is* the exposure. Still a no-op in test/offline mode.
- **Mutual exclusion (pooled assignment), per-experiment holdout gates, reserved
  headroom, and universe-default ⊕ variant param merge** are now honoured by
  local eval, matching the edge. The `evaluate` / `bootstrap_script_tag` SSR
  payload gains a top-level `universes` defaults map and a `universe` field per
  experiment.
- The internal `Shipeasy.override_experiment` / `override_experiment` test seams
  are unchanged (still experiment-keyed) and surface through `assign` when the
  experiment exists in the loaded blob.

## 2.5.0 (2026-07-08)

### Added

- **SDK self-monitoring for internal errors.** When the SDK's last-resort guard
  (`Engine#safe_run`, which wraps every public runtime read) swallows an internal
  failure — a bug on Shipeasy's side, not the caller's — it now also reports that
  error to Shipeasy's own project so we can track and fix SDK bugs across every
  app the SDK runs in. This is a dedicated, baked-in destination (a public
  client-key ingest credential), entirely separate from your `see()` reporting:
  internal errors never land in your project or Errors tab. The report carries
  only the error itself plus a stable, deduped consequence (subject = the guarded
  operation, e.g. `get_flag`) and is fire-and-forget on a background thread — it
  can never slow down or break a read. On by default; opt out with
  `c.disable_internal_error_reporting = true` in the `Shipeasy.configure` block.

## 2.4.1 (2026-07-07)

### Fixed

- **Default API host now resolves.** The default `base_url` pointed at the
  unregistered domain `https://edge.shipeasy.dev`, so every `configure` one-shot
  fetch and every `get_flag`/`get_config`/`get_experiment`/`track`/`see()` call
  failed with a DNS error (`getaddrinfo`) unless `base_url` was set explicitly.
  Corrected to the real edge origin `https://api.shipeasy.ai` — the host the
  docs, CLI, and curl snippets already use. Explicit `base_url` overrides are
  unaffected.

## 2.4.0 (2026-07-07)

- **Fail-safe runtime reads + a `log_level` config option.** The public runtime
  reads and side-effect calls — `get_flag` / `get_flag_detail` / `get_config` /
  `get_experiment` / `get_killswitch` / `track` / `log_exposure` (on both
  `Shipeasy::Client` and the `Engine`) — now **never raise** into caller code.
  On any internal error they rescue, log a diagnostic, and return the documented
  safe default (`get_flag`/`get_config` → your `default`; `get_experiment` → a
  not-enrolled `control` result with your `default_params`; `get_killswitch` →
  `false`; `track`/`log_exposure` → `nil`). This closes gaps where a user
  `decode` block in `get_config`, or a synchronous `JSON.generate` in
  `track`/`log_exposure`, could raise before the background thread. Setup and
  lifecycle calls (`Client.new` before `configure`, a non-callable `attributes`,
  `configure_for_offline` with no source, `Engine.from_file` on a bad path,
  `on_change` with no callable, …) still raise loudly — those are boot-time
  misconfiguration.
- New **`c.log_level`** on `Shipeasy.configure` (default `:warn`; also
  `:silent`, `:error`, `:info`, `:debug` — strings accepted and downcased,
  unknown falls back to `:warn`). It tunes the SDK's stderr diagnostics through
  a small leveled logger (`Shipeasy::Logging`); `:silent` mutes them entirely.
  Ordering: `silent < error < warn < info < debug` (a message at level L is
  emitted iff the configured level is at least as verbose as L). Logging is
  best-effort and never raises.

## 2.3.1 (2026-06-29)

- **Admin API client regenerated from the canonical OpenAPI spec (2.0.0).** The
  2.3.0 client was generated from a stale 1.0.0 subset; this regenerates it from
  the full spec, adding the connectors, errors, keys, drafts, profiles and
  api-keys endpoints. `Shipeasy::Admin::Client` readers now track the spec tags:
  `flags`, `configs`, `killswitch`, `experiments`, `universes`, `attributes`,
  `metrics`, `events`, `ops`, `alerts`, `projects`, `profiles`, `keys`, `drafts`,
  `errors`, `connectors`, `api_keys` (renamed from `gates`/`killswitches`/
  `alert_rules`, plus the new groups).

## 2.3.0 (2026-06-29)

- **Optional Admin API client** — a new opt-in `Shipeasy::Admin::Client` for
  *administering* resources (create gates, start experiments, manage configs/
  killswitches/universes/metrics/events, …) from server code. It is a raw client
  **generated from the Shipeasy OpenAPI spec** (1:1 with the REST API — id-based,
  basis-points, snake_case; no name→id or percent→bp ergonomics, which stay in
  the CLI/MCP).
  - Off by default: the `shipeasy-sdk` entrypoint never loads it, and its HTTP
    dependency (`faraday`) is optional. Opt in with `gem "faraday"` +
    `require "shipeasy/admin"` (mirrors the OpenFeature provider gating).
  - `Shipeasy::Admin::Client.new(api_key:, project_id:)` wires bearer auth +
    `X-Project-Id` scoping (base URL defaults to `https://shipeasy.ai`); resource
    groups are reached as `admin.gates`, `admin.experiments`, … (gates, configs,
    killswitches, experiments, universes, metrics, events, alert_rules, attributes,
    projects, ops, i18n).
  - Regenerate after a contract change: refresh `admin/openapi.json` then run
    `bash scripts/gen_admin.sh` (only the generated `lib/shipeasy_admin*` tree is
    rewritten; the `Client` shim is preserved). Generator pinned via `openapitools.json`.

## 2.2.0 (2026-06-28)

**Rails generator — `rails generate shipeasy:install`.** Scaffolds Shipeasy into
a Rails app the Rails way instead of pasting an initializer from the docs.

- **`rails generate shipeasy:install`** writes `config/initializers/shipeasy.rb`
  with the single `Shipeasy.configure` call (server key from the environment,
  background poll on by default), then prints the keys / Rails-credentials next
  steps. The gem's Railties already mount the anon-id Rack middleware and the
  i18n view helpers, so the generator only creates what the app must own.
- **`--i18n`** also sets the public client key in the initializer and injects
  `<%= i18n_head_tags %>` into `app/views/layouts/application.html.erb` (before
  `</head>`; idempotent, skips cleanly when the layout is missing or already
  wired).
- **`--no-poll`** generates a serverless one-shot-fetch initializer instead of
  the background poll.
- Generator templates (`initializer.rb.tt`, `USAGE`) are now packaged in the gem
  (`lib/generators/**/*`) so the generator works from the installed gem.

## 2.1.0 (2026-06-27)

**Uniform SDK DX standard (experiment-platform doc 23) — parity with the Python
reference. The documented surface is now exactly `Shipeasy.configure` (+ test/
offline siblings) and the bound `Shipeasy::Client.new(user)`; the `Engine` stays
public but is undocumented.** All changes are additive and backward compatible.

- **`Shipeasy.configure_for_testing(flags:, configs:, experiments:, attributes:)`**
  — a no-network, no-api-key sibling of `configure` that seeds overrides and
  registers the global engine so `Shipeasy::Client.new(user)` reads them.
  **Replaces** any prior config (so a suite can reconfigure between cases).
- **`Shipeasy.configure_for_offline(snapshot:|path:, flags:, configs:,
  experiments:, attributes:)`** — evaluates the **real** rules from an in-memory
  snapshot or a JSON file, overrides layered on top. Also replaces prior config.
- **`c.poll` / `c.init` configure options.** `c.poll = true` starts the
  background poll from `configure` (no more `Shipeasy.engine.init`); the default
  (one-shot fetch, no thread) is serverless-friendly.
- **Advanced `configure` options threaded into the global engine** — `c.env`,
  `c.disable_telemetry`, `c.telemetry_url`, `c.private_attributes`,
  `c.sticky_store` — so private attributes / sticky bucketing / env tagging no
  longer require constructing an `Engine` by hand.
- **Package-level helpers** so callers never name the `Engine`:
  `Shipeasy.override_flag/override_config/override_experiment/clear_overrides`,
  `Shipeasy.on_change`, `Shipeasy.i18n_script_tag`, `Shipeasy.bootstrap_script_tag`,
  and `Shipeasy.see` / `see_violation` / `control_flow_exception` (delegating to
  the configured global / last-constructed default client).
- **`get_killswitch(name, switch_key)` now falls back to the top-level value**
  when `switch_key` isn't a configured named switch (matching the cross-SDK
  contract), instead of returning `false`.
- **OpenFeature provider global form.** `Shipeasy::OpenFeature::Provider.new`
  (no argument) resolves the engine configured via `Shipeasy.configure`, so the
  provider is constructed after `configure(...)`, never from an `Engine` handle.
- **`Engine.for_testing` is now READY against an empty blob** (matching the other
  SDKs): a missing gate resolves `FLAG_NOT_FOUND` instead of `CLIENT_NOT_READY`.
  `get_flag` results are unchanged (a missing gate still returns the default).
- **OpenFeature `track` now folds the evaluation-context attributes** (minus the
  identity keys) into the metric properties, with the tracking-event details
  merged on top. (These two fixes also let the OpenFeature suite run green on the
  new Ruby 3.4 CI row, where the optional `openfeature-sdk` is installed.)
- **`shipeasy-skill` command** (`bin/shipeasy-skill`) — opt-in installer that
  copies the bundled `docs/skill/SKILL.md` into `.claude/skills/shipeasy-ruby/`
  (`install [--dir] [--force]` / `print`). The skill is shipped inside the gem.
- **README is now generated** from `docs/` by `scripts/gen_readme.rb` (`rake
  readme`); CI's `readme` job fails on drift. The test matrix covers Ruby
  3.0–3.4 and the README carries a Tests status badge.
- **Docs rewritten Engine-free** around `configure` + `Client`, with new
  `metrics/track` + `ops/see` snippet groups, specific placeholders, and a
  validated offline snapshot example. Added repo-root + `docs/` `CLAUDE.md`.

## 2.0.0 (2026-06-25)

**BREAKING: new `Shipeasy.configure` + `Shipeasy::Client.new(user)` front door.**

- **Rename `Shipeasy::SDK::FlagsClient` → `Shipeasy::Engine`.** The
  heavyweight class (owns the api key, HTTP transport, blob cache, poll timer,
  `init`/`init_once`, local overrides, `track`, `see()`/default-client wiring)
  is now a clean top-level `Shipeasy::Engine`. Its public surface is otherwise
  unchanged — `for_testing` / `from_snapshot` / `from_file`, `override_*`,
  `on_change`, `track`, `log_exposure`, `evaluate`, `bootstrap_script_tag`,
  `i18n_script_tag`, `see`/`see_violation`/`control_flow_exception` all keep the
  same signatures. `Shipeasy::SDK.new_client` and `Shipeasy.flags` now return an
  `Engine`. Update any direct `Shipeasy::SDK::FlagsClient` references (including
  the `REASON_*` constants and `FlagDetail`, which moved to `Shipeasy::Engine`).

- **New `Shipeasy::Client` — a lightweight, user-bound handle built via its
  real constructor.** `Shipeasy::Client.new(user)`:
  - reads the api key from the global config (NO key argument),
  - runs the configured `attributes` transform on `user` **once at
    construction**, then applies the existing `__se_anon_id` request-context
    merge, and stores the resulting attribute hash,
  - exposes `get_flag(name, default:)`, `get_flag_detail(name)`,
    `get_config(name, decode, default:)`, `get_experiment(name, default_params,
    decode)`, `get_killswitch(name, switch_key)` — all with **NO user
    argument** — forwarding to the single global engine.
  - is cheap: it never opens its own connection, fetches, or polls.

  The end-state call is literally `Shipeasy::Client.new(user).get_flag("name")`.
  Constructing a `Client` before `Shipeasy.configure` raises `Shipeasy::Error`.

- **`Shipeasy.configure { |c| … }` now also accepts `c.attributes`** — a
  callable mapping your own user object (any shape) to the Shipeasy attribute
  hash (default = identity). On `configure`, the gem builds and registers the
  ONE global engine (`Shipeasy.engine`, first-config-wins) from `api_key` /
  `base_url` and kicks off its one-shot fetch fire-and-forget, so a bound
  `Client` resolves against real rules with no explicit `init` call.

- **New `Shipeasy::Engine#get_killswitch(name, switch_key = nil)`** — reads a
  killswitch from the cached blob (whole-switch `killed`, or a named per-key
  `switches` entry). Surfaced on `Shipeasy::Client` too.

Migration: `Shipeasy.flags.get_flag(name, user)` still works (the legacy
singleton is retained). New code should prefer
`Shipeasy.configure { |c| c.api_key = …; c.attributes = ->(u){ … } }` then
`Shipeasy::Client.new(user).get_flag("name")`.

## 1.7.0 (2026-06-20)

- **SSR bootstrap script-tag helpers.** New `FlagsClient#evaluate(user)`
  batch-evaluate (every gate/config/experiment → a `{ "flags", "configs",
  "experiments", "killswitches" }` payload) plus `bootstrap_script_tag` and a
  framework-agnostic `i18n_script_tag`, which emit the cross-platform declarative
  `<script>` tags carrying the SSR payload as `data-*` attributes. The static
  `se-bootstrap.js` loader hydrates `window.__SE_BOOTSTRAP` and writes the
  `__se_anon_id` cookie so the browser buckets identically to the server. **No
  SDK key is embedded** in the bootstrap tag. The Rails
  `Shipeasy::I18n::ViewHelpers#i18n_script_tag` view helper is unchanged.

- **OpenFeature provider.** Added `Shipeasy::OpenFeature::Provider`, an adapter
  that plugs `FlagsClient` into the CNCF OpenFeature Ruby API (`openfeature-sdk`
  gem, module `OpenFeature::SDK::Provider`). Metadata name is `"shipeasy"`.
  `fetch_boolean_value` maps onto a gate via `get_flag_detail` — building the
  user from the evaluation context (`targeting_key` → `user_id`, other fields →
  user attributes) — and translates the Shipeasy reason to OpenFeature:
  `RULE_MATCH → TARGETING_MATCH`, `DEFAULT → DEFAULT`, `OFF → DISABLED`,
  `OVERRIDE → STATIC`, `FLAG_NOT_FOUND → ERROR`/`FLAG_NOT_FOUND`,
  `CLIENT_NOT_READY → ERROR`/`PROVIDER_NOT_READY`, returning the default on any
  error reason. `fetch_string/number/integer/float/object_value` route to
  `get_config`: absent key → default with `DEFAULT`; present but wrong type →
  default with `TYPE_MISMATCH`; present and well-typed → value with
  `TARGETING_MATCH`. `init`/`shutdown` and `track` are bridged to the client.
  The provider lives in `lib/shipeasy/sdk/openfeature.rb` and is **not** loaded
  by the main entrypoint — it `require`s `open_feature/sdk` lazily, so
  `openfeature-sdk` stays an optional (development-only) dependency that apps add
  to their own Gemfile. (`openfeature-sdk` requires Ruby >= 3.4.)

## 1.6.0

- **`see()` structured error reporting.** New error-reporting grammar mirroring
  `@shipeasy/sdk`. Every handled exception documents its product *consequence*,
  not just its stack. Available both as instance methods on `FlagsClient` and as
  a module-level facade backed by the last-constructed client:

  ```ruby
  begin
    charge_card(order)
  rescue => e
    Shipeasy::SDK.see(e).causes_the("checkout").extras(order_id: id).to("use cached prices")
  end

  # non-exception problem (stable fingerprint name, variable data in extras):
  client.see_violation("large query").causes_the("search results").to("be trimmed")

  # expected control flow — marks the exception and reports NOTHING:
  Shipeasy::SDK.control_flow_exception(e).because("because it wasn't an encoded Foo")
  ```

  `.to(outcome)` is the terminal: it builds the wire event and fire-and-forgets a
  POST to `/collect` (in a background `Thread`, exactly like `track`), and is
  idempotent. `causes_the` and `extras` are chainable setters callable in any
  order before `.to`; `extras` merges on repeat. The event is the cross-SDK
  shape `{ type: "error", kind, error_type, message, stack?, subject, outcome,
  extras?, side: "server", env?, sdk_version, ts }`. Extras are sanitized (≤20
  keys, ≤200-char string values, nil dropped, only String/Numeric/boolean kept)
  and the client's `private_attributes` are stripped. A per-process spam limiter
  (30s dedup, 25-send cap) bounds network chatter. No-op in test/offline mode
  (`for_testing`/`from_file`/`from_snapshot`); a module-level `see()` before any
  client warns and no-ops instead of raising. `sdk_version` is now sent on these
  events. The client also stores its `env` so reports are environment-tagged.

## 1.5.0 (2026-06-18)

- **Private attributes.** `FlagsClient.new(..., private_attributes: [...])` takes
  an array of attribute names (LD/Statsig `privateAttributes`) that are usable for
  local targeting but stripped from every outbound `track()` properties bag before
  it is POSTed to `/collect`. String and symbol keys are both matched. When the
  strip empties the bag, the `properties` key is omitted entirely. No
  `private_attributes` = previous behavior.
- **Manual exposure (server).** Added `log_exposure(user_or_user_id,
  experiment_name)`. The server is stateless and never auto-logs exposures, so
  call this when you actually present a treatment. It re-evaluates the experiment
  (a bare user_id string is wrapped as `{ "user_id" => id }`) and, if the user is
  enrolled, POSTs one `{type:"exposure", experiment:, group:, user_id:, ts:}`
  event to `/collect`. No-op in test mode or when the user isn't enrolled.
- **Sticky bucketing (server).** New `sticky_store:` option taking a duck-typed
  store — `get(unit) -> { exp => {"g"=>group, "s"=>salt8} }` or nil, and
  `set(unit, exp, entry)`. Threaded into experiment eval after the holdout, before
  allocation: when a stored entry for `(unit, exp)` has `s == salt[0,8]`, the
  allocation gate is skipped and the stored group is returned without a re-pick
  (so shrinking allocation keeps an enrolled unit in). A salt-prefix mismatch or a
  vanished stored group re-buckets and overwrites; a fresh pick is persisted via
  `set`. `unit` is the `pick_identifier`-resolved id. A built-in
  `Shipeasy::SDK::InMemoryStickyStore` (optionally seeded) is provided. Absent
  store ⇒ deterministic behavior (fully backward compatible).
- **Per-experiment `bucketBy`.** Experiment evaluation now honors an optional
  `bucketBy` attribute (read from the experiment's JSON `bucketBy` field). When
  set and the user carries that attribute as a non-empty string (or any number,
  stringified), all three experiment hashes — holdout, allocation, and group —
  bucket on that value instead of the unit id, so a whole company/org lands on
  one variant. When the attribute is absent it falls back to `user_id`, then
  `anonymous_id` (matching gate bucketing). No `bucketBy` = previous behavior.
  Mirrors the canonical `packages/core` `pickIdentifier`.

## 1.4.0 (2026-06-18)

- **Default values on `get_flag` / `get_config`.** Both getters now take an
  optional `default:` keyword returned only when the value cannot be resolved —
  for `get_flag`, when the client isn't ready or the gate is missing (never when
  a flag evaluates to `false`); for `get_config`, when the config key is absent.
  A `decode` proc still runs on a present config value. Backward compatible:
  `default` is `false` / `nil` respectively, matching the old behavior.
- **Flag evaluation detail.** Added `get_flag_detail(name, user)` returning a
  `FlagDetail` struct (`.value`, `.reason`) plus `REASON_*` constants
  (`CLIENT_NOT_READY`, `FLAG_NOT_FOUND`, `OFF`, `OVERRIDE`, `RULE_MATCH`,
  `DEFAULT`). The reason is computed at the boundary without touching the
  canonical evaluator. `get_flag` is re-implemented on top of it. The `gate`
  usage beacon fires exactly once per call (never on the `OVERRIDE`
  short-circuit).
- **Change listeners.** Added `on_change { ... }` (also accepts a callable),
  returning an unsubscribe proc. Listeners fire after a background poll fetches
  new flag/config data (HTTP 200, not 304); they never fire in test/offline
  mode. A raising listener is isolated (warned, not propagated).
- **Offline file/snapshot data source.** Added `FlagsClient.from_file(path)` and
  `FlagsClient.from_snapshot(flags:, experiments:)`. Loads a captured snapshot
  (`{ "flags": …, "experiments": … }`) into a no-network client (reuses the
  `for_testing` plumbing: telemetry off, `init`/`init_once`/`track` no-ops) that
  runs the real evaluator against the snapshot. Local `override_*` apply on top.
- **Local-override test utility.** Added `FlagsClient.for_testing`, a factory
  that returns a no-network, immediately-usable client (telemetry disabled,
  `init`/`init_once`/`track` are no-ops, no api_key required), plus Statsig-style
  override setters usable on any client: `override_flag(name, value)`,
  `override_config(name, value)`, `override_experiment(name, group, params)`, and
  `clear_overrides`. An override wins over the fetched blob in the matching
  getter; `override_experiment` makes `get_experiment` return an in-experiment
  `Eval::ExperimentResult`. Existing behavior is unchanged when no overrides are
  set and the client is not in test mode.

## 1.3.0

- **Anonymous bucketing (`__se_anon_id`).** Added `Shipeasy::SDK::RackMiddleware`,
  a Rack middleware that mints the shared `__se_anon_id` first-party cookie for
  any request without one and exposes it via `request.env["shipeasy.anon_id"]`.
  In Rails it is auto-mounted by a Railtie; gate/experiment evaluations with no
  explicit `user_id`/`anonymous_id` now default to the cookie id, so anonymous
  visitors bucket consistently across server renders and the browser with no
  per-call wiring. Implements the cross-SDK contract in
  `18-identity-bucketing.md`.
- **Eval fix (no-unit gate rule).** A request with no `user_id`/`anonymous_id`
  now resolves a fully-rolled (100%) gate as **on** instead of always off; a
  fractional gate is still off until a stable unit exists. Brings Ruby in line
  with the TypeScript reference SDK. Targeting rules are still evaluated first.

## 1.2.0

- Prior release (feature gates, configs, experiments, metrics, Rails i18n
  helpers).
