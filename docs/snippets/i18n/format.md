Format dates, numbers, money and lists in a profile's locale with
`Shipeasy::I18n.format` — the same strings as `i18n.format` in the JS SDK.
Works anywhere: views, mailers, jobs, services.

> Assumes `Shipeasy.configure` ran at startup — see Installation.

```ruby
f = Shipeasy::I18n.format
profile = "{{PROFILE}}" # defaults to config.profile when omitted

f.date(order.created_at, profile: profile)                  # locale's numeric date
f.date(order.created_at, profile: profile, date_style: :long)
# Intl.DateTimeFormat field options: weekday/era (:narrow/:short/:long),
# year/day/hour/minute/second (:numeric/:"2-digit"), month (also :short/:long/:narrow)
f.date(order.created_at, profile: profile, weekday: :short, month: :short, day: :numeric) # "Mon, Dec 21"
f.time(order.created_at, profile: profile)                  # hour + minute
f.number(1234567.5, profile: profile)
f.currency(order.total, "EUR", profile: profile)
f.list(%w[SMS email], profile: profile)                     # "SMS and email"
f.relative(comment.created_at, profile: profile)            # "yesterday", "3 days ago"
f.relative(-3, unit: :day, profile: profile)                # "3 days ago"
```
