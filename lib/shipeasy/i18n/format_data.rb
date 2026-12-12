module Shipeasy
  module I18n
    # Built-in locale data for Formatter, used when the app has no ::I18n
    # (rails-i18n) data for the active locale. Ruby has no Intl, and these are
    # the pieces Rails' locale files don't carry at all (relative-time phrasing,
    # disjunctions, currency symbols), so a Russian page would otherwise get
    # "3 days ago" next to Russian copy. Deliberately small: the languages whose
    # phrasing is stable and well known. Anything missing falls back to English.
    module FormatData
      # List joiners: `and`/`or` words, plus whether a comma precedes the last
      # item ("a, b, and c" — CLDR/Intl for English) and the item separator.
      LIST = {
        # British-family English drops the serial comma ("a, b and c").
        "en" => { and: "and", or: "or", serial_comma: true, no_serial_regions: %w[GB IE AU NZ] },
        "de" => { and: "und", or: "oder" },
        "nl" => { and: "en", or: "of" },
        "sv" => { and: "och", or: "eller" },
        "da" => { and: "og", or: "eller" },
        "nb" => { and: "og", or: "eller" },
        "no" => { and: "og", or: "eller" },
        "fi" => { and: "ja", or: "tai" },
        "et" => { and: "ja", or: "või" },
        "it" => { and: "e", or: "o" },
        "es" => { and: "y", or: "o" },
        "ca" => { and: "i", or: "o" },
        "el" => { and: "και", or: "ή" },
        "hu" => { and: "és", or: "vagy" },
        "tr" => { and: "ve", or: "veya" },
        "bg" => { and: "и", or: "или" },
        "fr" => { and: "et", or: "ou" },
        "pt" => { and: "e", or: "ou" },
        "ru" => { and: "и", or: "или" },
        "uk" => { and: "і", or: "або" },
        "pl" => { and: "i", or: "lub" },
        "cs" => { and: "a", or: "nebo" },
        "sk" => { and: "a", or: "alebo" },
        "vi" => { and: "và", or: "hoặc" },
        "id" => { and: "dan", or: "atau" },
        "ms" => { and: "dan", or: "atau" },
        "ko" => { and: "및", or: "또는" },
        # CJK join with the ideographic comma and no spaces around the word.
        "ja" => { and: "、", or: "または", sep: "、", tight: true },
        "zh" => { and: "和", or: "或", sep: "、", tight: true },
      }.freeze

      UNITS = %w[year month week day hour minute second].freeze

      # Relative time: `past`/`future` templates around "%{n} %{unit}", unit
      # nouns keyed by Plurals category (missing category → "other"), and the
      # `numeric: :auto` words ("yesterday", "last month", "now") keyed by
      # [unit][amount]. A missing auto word just renders numerically.
      RELATIVE = {
        "en" => {
          past: "%{n} %{unit} ago", future: "in %{n} %{unit}",
          units: {
            "year" => { "one" => "year", "other" => "years" },
            "month" => { "one" => "month", "other" => "months" },
            "week" => { "one" => "week", "other" => "weeks" },
            "day" => { "one" => "day", "other" => "days" },
            "hour" => { "one" => "hour", "other" => "hours" },
            "minute" => { "one" => "minute", "other" => "minutes" },
            "second" => { "one" => "second", "other" => "seconds" },
          },
          auto: {
            "year" => { -1 => "last year", 0 => "this year", 1 => "next year" },
            "month" => { -1 => "last month", 0 => "this month", 1 => "next month" },
            "week" => { -1 => "last week", 0 => "this week", 1 => "next week" },
            "day" => { -1 => "yesterday", 0 => "today", 1 => "tomorrow" },
            "hour" => { 0 => "this hour" },
            "minute" => { 0 => "this minute" },
            "second" => { 0 => "now" },
          },
        },
        "ru" => {
          past: "%{n} %{unit} назад", future: "через %{n} %{unit}",
          units: {
            "year" => { "one" => "год", "few" => "года", "many" => "лет", "other" => "года" },
            "month" => { "one" => "месяц", "few" => "месяца", "many" => "месяцев", "other" => "месяца" },
            "week" => { "one" => "неделю", "few" => "недели", "many" => "недель", "other" => "недели" },
            "day" => { "one" => "день", "few" => "дня", "many" => "дней", "other" => "дня" },
            "hour" => { "one" => "час", "few" => "часа", "many" => "часов", "other" => "часа" },
            "minute" => { "one" => "минуту", "few" => "минуты", "many" => "минут", "other" => "минуты" },
            "second" => { "one" => "секунду", "few" => "секунды", "many" => "секунд", "other" => "секунды" },
          },
          auto: {
            "year" => { -1 => "в прошлом году", 0 => "в этом году", 1 => "в следующем году" },
            "month" => { -1 => "в прошлом месяце", 0 => "в этом месяце", 1 => "в следующем месяце" },
            "week" => { -1 => "на прошлой неделе", 0 => "на этой неделе", 1 => "на следующей неделе" },
            "day" => { -1 => "вчера", 0 => "сегодня", 1 => "завтра" },
            "hour" => { 0 => "в этот час" },
            "minute" => { 0 => "в эту минуту" },
            "second" => { 0 => "сейчас" },
          },
        },
        "uk" => {
          past: "%{n} %{unit} тому", future: "через %{n} %{unit}",
          units: {
            "year" => { "one" => "рік", "few" => "роки", "many" => "років", "other" => "року" },
            "month" => { "one" => "місяць", "few" => "місяці", "many" => "місяців", "other" => "місяця" },
            "week" => { "one" => "тиждень", "few" => "тижні", "many" => "тижнів", "other" => "тижня" },
            "day" => { "one" => "день", "few" => "дні", "many" => "днів", "other" => "дня" },
            "hour" => { "one" => "годину", "few" => "години", "many" => "годин", "other" => "години" },
            "minute" => { "one" => "хвилину", "few" => "хвилини", "many" => "хвилин", "other" => "хвилини" },
            "second" => { "one" => "секунду", "few" => "секунди", "many" => "секунд", "other" => "секунди" },
          },
          auto: {
            "day" => { -1 => "вчора", 0 => "сьогодні", 1 => "завтра" },
            "second" => { 0 => "зараз" },
          },
        },
        "pl" => {
          past: "%{n} %{unit} temu", future: "za %{n} %{unit}",
          units: {
            "year" => { "one" => "rok", "few" => "lata", "many" => "lat", "other" => "roku" },
            "month" => { "one" => "miesiąc", "few" => "miesiące", "many" => "miesięcy", "other" => "miesiąca" },
            "week" => { "one" => "tydzień", "few" => "tygodnie", "many" => "tygodni", "other" => "tygodnia" },
            "day" => { "one" => "dzień", "few" => "dni", "many" => "dni", "other" => "dnia" },
            "hour" => { "one" => "godzinę", "few" => "godziny", "many" => "godzin", "other" => "godziny" },
            "minute" => { "one" => "minutę", "few" => "minuty", "many" => "minut", "other" => "minuty" },
            "second" => { "one" => "sekundę", "few" => "sekundy", "many" => "sekund", "other" => "sekundy" },
          },
          auto: {
            "day" => { -1 => "wczoraj", 0 => "dzisiaj", 1 => "jutro" },
            "second" => { 0 => "teraz" },
          },
        },
        # German takes the dative after both "vor" and "in", so one noun set.
        "de" => {
          past: "vor %{n} %{unit}", future: "in %{n} %{unit}",
          units: {
            "year" => { "one" => "Jahr", "other" => "Jahren" },
            "month" => { "one" => "Monat", "other" => "Monaten" },
            "week" => { "one" => "Woche", "other" => "Wochen" },
            "day" => { "one" => "Tag", "other" => "Tagen" },
            "hour" => { "one" => "Stunde", "other" => "Stunden" },
            "minute" => { "one" => "Minute", "other" => "Minuten" },
            "second" => { "one" => "Sekunde", "other" => "Sekunden" },
          },
          auto: {
            "year" => { -1 => "letztes Jahr", 0 => "dieses Jahr", 1 => "nächstes Jahr" },
            "month" => { -1 => "letzten Monat", 0 => "diesen Monat", 1 => "nächsten Monat" },
            "week" => { -1 => "letzte Woche", 0 => "diese Woche", 1 => "nächste Woche" },
            "day" => { -1 => "gestern", 0 => "heute", 1 => "morgen" },
            "second" => { 0 => "jetzt" },
          },
        },
        "fr" => {
          past: "il y a %{n} %{unit}", future: "dans %{n} %{unit}",
          units: {
            "year" => { "one" => "an", "other" => "ans" },
            "month" => { "one" => "mois", "other" => "mois" },
            "week" => { "one" => "semaine", "other" => "semaines" },
            "day" => { "one" => "jour", "other" => "jours" },
            "hour" => { "one" => "heure", "other" => "heures" },
            "minute" => { "one" => "minute", "other" => "minutes" },
            "second" => { "one" => "seconde", "other" => "secondes" },
          },
          auto: {
            "year" => { -1 => "l’année dernière", 0 => "cette année", 1 => "l’année prochaine" },
            "month" => { -1 => "le mois dernier", 0 => "ce mois-ci", 1 => "le mois prochain" },
            "week" => { -1 => "la semaine dernière", 0 => "cette semaine", 1 => "la semaine prochaine" },
            "day" => { -1 => "hier", 0 => "aujourd’hui", 1 => "demain" },
            "second" => { 0 => "maintenant" },
          },
        },
        "es" => {
          past: "hace %{n} %{unit}", future: "dentro de %{n} %{unit}",
          units: {
            "year" => { "one" => "año", "other" => "años" },
            "month" => { "one" => "mes", "other" => "meses" },
            "week" => { "one" => "semana", "other" => "semanas" },
            "day" => { "one" => "día", "other" => "días" },
            "hour" => { "one" => "hora", "other" => "horas" },
            "minute" => { "one" => "minuto", "other" => "minutos" },
            "second" => { "one" => "segundo", "other" => "segundos" },
          },
          auto: {
            "year" => { -1 => "el año pasado", 0 => "este año", 1 => "el próximo año" },
            "month" => { -1 => "el mes pasado", 0 => "este mes", 1 => "el próximo mes" },
            "week" => { -1 => "la semana pasada", 0 => "esta semana", 1 => "la próxima semana" },
            "day" => { -1 => "ayer", 0 => "hoy", 1 => "mañana" },
            "second" => { 0 => "ahora" },
          },
        },
        "it" => {
          past: "%{n} %{unit} fa", future: "tra %{n} %{unit}",
          units: {
            "year" => { "one" => "anno", "other" => "anni" },
            "month" => { "one" => "mese", "other" => "mesi" },
            "week" => { "one" => "settimana", "other" => "settimane" },
            "day" => { "one" => "giorno", "other" => "giorni" },
            "hour" => { "one" => "ora", "other" => "ore" },
            "minute" => { "one" => "minuto", "other" => "minuti" },
            "second" => { "one" => "secondo", "other" => "secondi" },
          },
          auto: {
            "day" => { -1 => "ieri", 0 => "oggi", 1 => "domani" },
            "second" => { 0 => "ora" },
          },
        },
        "pt" => {
          past: "há %{n} %{unit}", future: "em %{n} %{unit}",
          units: {
            "year" => { "one" => "ano", "other" => "anos" },
            "month" => { "one" => "mês", "other" => "meses" },
            "week" => { "one" => "semana", "other" => "semanas" },
            "day" => { "one" => "dia", "other" => "dias" },
            "hour" => { "one" => "hora", "other" => "horas" },
            "minute" => { "one" => "minuto", "other" => "minutos" },
            "second" => { "one" => "segundo", "other" => "segundos" },
          },
          auto: {
            "day" => { -1 => "ontem", 0 => "hoje", 1 => "amanhã" },
            "second" => { 0 => "agora" },
          },
        },
        "nl" => {
          past: "%{n} %{unit} geleden", future: "over %{n} %{unit}",
          units: {
            "year" => { "one" => "jaar", "other" => "jaar" },
            "month" => { "one" => "maand", "other" => "maanden" },
            "week" => { "one" => "week", "other" => "weken" },
            "day" => { "one" => "dag", "other" => "dagen" },
            "hour" => { "one" => "uur", "other" => "uur" },
            "minute" => { "one" => "minuut", "other" => "minuten" },
            "second" => { "one" => "seconde", "other" => "seconden" },
          },
          auto: {
            "day" => { -1 => "gisteren", 0 => "vandaag", 1 => "morgen" },
            "second" => { 0 => "nu" },
          },
        },
        "ja" => {
          past: "%{n} %{unit}前", future: "%{n} %{unit}後",
          units: {
            "year" => { "other" => "年" }, "month" => { "other" => "か月" },
            "week" => { "other" => "週間" }, "day" => { "other" => "日" },
            "hour" => { "other" => "時間" }, "minute" => { "other" => "分" },
            "second" => { "other" => "秒" },
          },
          auto: {
            "day" => { -1 => "昨日", 0 => "今日", 1 => "明日" },
            "second" => { 0 => "今" },
          },
        },
        "zh" => {
          past: "%{n}%{unit}前", future: "%{n}%{unit}后",
          units: {
            "year" => { "other" => "年" }, "month" => { "other" => "个月" },
            "week" => { "other" => "周" }, "day" => { "other" => "天" },
            "hour" => { "other" => "小时" }, "minute" => { "other" => "分钟" },
            "second" => { "other" => "秒钟" },
          },
          auto: {
            "day" => { -1 => "昨天", 0 => "今天", 1 => "明天" },
            "second" => { 0 => "现在" },
          },
        },
      }.freeze

      # Currency symbols (CLDR's narrow-ish forms). An unlisted ISO code renders
      # as the code itself ("CHF 10.00"), which is what Intl does too.
      CURRENCY_SYMBOLS = {
        "USD" => "$", "EUR" => "€", "GBP" => "£", "JPY" => "¥", "CNY" => "CN¥",
        "INR" => "₹", "KRW" => "₩", "RUB" => "₽", "UAH" => "₴", "PLN" => "zł",
        "BRL" => "R$", "CAD" => "CA$", "AUD" => "A$", "ILS" => "₪", "TRY" => "₺",
        "VND" => "₫", "MXN" => "MX$", "NZD" => "NZ$", "HKD" => "HK$",
      }.freeze

      # ISO 4217 minor units that are not 2.
      CURRENCY_DIGITS = {
        "JPY" => 0, "KRW" => 0, "VND" => 0, "CLP" => 0, "ISK" => 0, "UGX" => 0,
        "PYG" => 0, "XAF" => 0, "XOF" => 0,
        "BHD" => 3, "KWD" => 3, "OMR" => 3, "JOD" => 3, "TND" => 3, "IQD" => 3, "LYD" => 3,
      }.freeze
    end
  end
end
