Render a translated label in a Rails view with the `i18n_t` helper.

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

<%# dates, numbers, money, lists and "3 days ago" in the profile's locale %>
<td><%= i18n_format.date(order.placed_at) %></td>
<td><%= i18n_format.currency(order.total, "EUR") %></td>
```
