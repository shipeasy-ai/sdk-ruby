Render a translated label in a Rails view. Rails' own `t` reads the published
profile for `I18n.locale` first, then `config/locales/*.yml` (automatic once
`c.public_key` is set):

```erb
<h1><%= t(".title", name: current_user.name) %></h1>
```

Or with the `i18n_t` helper, which reads only the configured profile:

> Assumes `Shipeasy.configure` ran at startup — see Installation.

```erb
<%= i18n_head_tags %>

<%# i18n_t(key, variables = {}, profile: nil)
      key       — the translation key
      variables — interpolation values for the string
      profile   — locale profile override (defaults to the configured profile) %>
<h1><%= i18n_t("hero.title", name: current_user.name) %></h1>

<%# plurals: a numeric count picks q.count.one / .few / .many / .other
      for the profile locale, or an ICU {count, plural, …} block in the value %>
<p><%= i18n_t("q.count", count: @questions.size) %></p>

<%# values are ICU messages: {name}, {n, number}, {d, date}, plural,
      selectordinal and select, rendered in the profile locale %>
<p><%= i18n_t("reply", gender: @author.gender) %></p>   <%# "{gender, select, female {She} other {They}} replied" %>
<p><%= i18n_t("due", d: @task.due_at) %></p>            <%# "Due {d, date}" → "Due 05.03.2026" in ru %>
```
