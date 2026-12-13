# Prayer Times

Local prayer times, Hijri dates, Islamic holidays and Qibla for the Ryoku QS Bar.

![Bar widget](assets/preview-widget.png)

![Panel](assets/preview-panel.png)

## What it does

- Shows the next prayer and a live countdown in the bar.
- Opens a panel built like a timetable board: one band for the prayer you are
  waiting on (name, clock time, second-precision countdown, progress across the
  window), one rail with the whole day in six cells, then the tables.
- Seven-day and whole-month tables, Umm al-Qura Hijri dates, and the next six
  Islamic holidays with day counts.
- Settings live in the panel itself (the sliders glyph in the header): a
  searchable city list, calculation method, Asr school, high-latitude rule,
  clock, Hijri shift and per-prayer minute offsets. The host's own settings
  page in Ryoku Hub renders the same keys, but nobody finds it from the bar.
- 45 preset cities and ten calculation methods (MWL, ISNA, Egyptian, Karachi,
  Umm al-Qura, Dubai, Diyanet, Southeast Asia, Russia). Each preset defaults to
  the convention that country actually uses.
- **Any local masjid, matched from its own timetable.** Settings → Location →
  "New masjid…" takes a name, a place and today's five times. Coordinates can
  be `39.29`, `39.29 N` or a maps paste (`39.29, -76.61`) into either field.
  Afternoon times can be typed the way a timetable prints them (`1:08`, `5:05`,
  `8:37`) and the panel shows the clock it will actually use before you save.
  The widget solves the two twilight angles and the minute corrections that
  reproduce that table, saves the masjid, and uses it from then on. Several
  masjids can be saved and switched between from the same searchable list.
- **Daylight saving is not a setting.** The solve is geometry plus whole
  minutes of precaution, and each date is computed on its own offset, so the
  same saved masjid is correct in January and in July — a fall-back morning
  moves the clock, not the fit.
- Honest about its own limits: a timezone no preset covers says so instead of
  quietly showing another city's times, and a date with no twilight says that
  instead of printing six dashes.
- A Node CLI and a Waybar module example.

## Accuracy

The maths is the PrayTimes.org algorithm, but solved properly: every event is
solved with the sun where it actually is at that moment, not once for the whole
day. Sampling once a day is what most implementations do, and it leaves the
horizon events up to two minutes late at mid latitudes — by the time the sun
reaches the angle, the declination has already moved.

`tests/engine-test.js` checks three things:

1. **The sky.** An independent ephemeris computes the sun's altitude at the times
   this engine reports; every Fajr, Sunrise, Maghrib and Isha must land within 45
   seconds of the true crossing of its angle. That is the real gate: it fails if
   the maths drifts, whatever a reference app happens to print.
2. **A reference implementation.** 23 canned AlAdhan responses across eight
   methods, five cities, a DST boundary and both polar cases, within one minute
   (two for Asr, where this engine's per-event sampling is deliberately more
   precise than the reference's once-a-day sample). One fixture pins the
   high-latitude angle rule against AlAdhan's own default at Stockholm midsummer.
3. **The calendar.** Every one of the 1,896 months in the embedded Umm al-Qura
   table is walked and round-tripped, with 1420 AH onwards required to be 29 or 30
   days. The Islamic holidays are pinned to AlAdhan's Umm al-Qura conversions.
4. **A tuned masjid.** Six days from the Islamic Society of Baltimore's own 2026
   prayer calendar, entered the way a user would: ISNA at Baltimore's coordinates
   plus the masjid's precaution minutes (Fajr +1, Dhuhr +1, Asr +1, Maghrib +3,
   Isha +1). Every value within one minute — that is the worked example for
   adding your own masjid.

## Install

```sh
ryoku plugin add <git-url> --bar --yes
```

## Settings

| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `city` | choice | `auto` | Preset city, `custom` for your own masjid, or `auto` to detect from the system timezone. |
| `placeName` | text | `""` | The masjid's name, shown in the header when `city` is `custom`. |
| `latitude` | text | `""` | Latitude override; empty uses the city. Required for `custom`. |
| `longitude` | text | `""` | Longitude override; empty uses the city. Required for `custom`. |
| `method` | choice | `auto` | Calculation method; `auto` uses the city's convention. |
| `asr` | choice | `standard` | Standard or Hanafi Asr calculation. |
| `highLat` | choice | `none` | What to do when the sun never reaches the twilight angle: `middle`, `seventh` or `angle`. |
| `offsetFajr` | int | `0` | Fajr adjustment in minutes, from -30 to 30. |
| `offsetSunrise` | int | `0` | Sunrise adjustment in minutes, from -30 to 30. |
| `offsetDhuhr` | int | `0` | Dhuhr adjustment in minutes, from -30 to 30. |
| `offsetAsr` | int | `0` | Asr adjustment in minutes, from -30 to 30. |
| `offsetMaghrib` | int | `0` | Maghrib adjustment in minutes, from -30 to 30. |
| `offsetIsha` | int | `0` | Isha adjustment in minutes, from -30 to 30. |
| `display` | choice | `full` | Bar content: `full`, `time` or `name`. |
| `clock24` | toggle | `false` | Use a 24-hour clock instead of AM/PM. |
| `hijriAdjust` | int | `0` | Shift the Hijri date by -1, 0 or 1 day. |

Above roughly 48 degrees of latitude the sun sometimes never reaches 18 degrees
below the horizon. On `none` those times are simply absent and the panel says so;
pick `angle` (the usual choice) or one of the night-fraction rules under
Settings → High latitude. The rules only fill what the angle could not reach —
they never invent a sunset.

A preset city in another timezone is rendered on your own clock, with the
countdown still correct; the panel says "Shown on your clock" so the converted
times do not look like a bug.

## Panel segments

Clicking the glyph opens a 380 px panel:

- **TODAY** - the next-prayer band (name, time, countdown, progress), the day rail
  with all six times, Islamic midnight, the last third of the night, Qibla
  bearing, and the next holiday as a jump link.
- **WEEK** - the next seven days, one row per day, holidays dotted.
- **MONTH** - the whole month, today highlighted and auto-scrolled into view,
  holidays dotted, a visible position bar on the right.
- **HOLIDAYS** - the next six Islamic holidays with Gregorian date, Hijri date and
  a day countdown. Holidays within 30 days are marked in gold.
- **SETTINGS** - the sliders glyph in the header. Location opens a searchable
  list: saved masjids, "New masjid…", and the preset cities. The masjid that is
  already selected can be edited from that same list. Calculation and the
  high-latitude rule open scrollable lists; Asr, clock and Hijri shift are
  segmented; the six prayer offsets are steppers. While a saved masjid is live,
  the method, Asr school and offsets shown are that masjid's own, and editing
  them edits the masjid. The Asr and method controls keep the value you just
  picked, including before Done.
- **The panel writes nothing while it is open.** Every control (city, method,
  Asr, clock, Hijri shift, offsets, the masjid form) is staged; Done commits it
  and Match times saves the masjid and closes the panel. A settings write makes
  the host re-derive the bar and tear down the slot the panel is bound to, so
  writing from inside the panel is what used to make it vanish mid-setup.

While the panel is open the clock ticks once a second so the countdown runs;
collapsed, it wakes twice a minute.

The city header shows an `AUTO` tag while the location comes from the system
timezone — a zone is not a city, so that is a starting point, not an answer.

## Matching a masjid's own timetable

Mosques publish a table, not an angle. Type today's five times once — `5:35`,
`5:35 PM`, `17:35` and `5:35 p.m.` are the same clock, and an afternoon column
printed as `1:08` is read as 1:08 PM when that is what keeps the day in order.
An explicit AM or PM is never rewritten. The line under the row shows the five
clocks that will be saved. Then the fit does the rest:

1. The method you selected (ISNA by default) is tried first, with whole minutes
   of precaution added — that is how most masjids publish, and it holds in
   every season.
2. If the table disagrees by more than five minutes, the two twilight angles are
   solved instead (bisection over the same solar solver), which reproduces a
   masjid on different angles — 18/17, 19.5/17.5 — to the minute.
3. Asr is matched to the standard or the Hanafi shadow ratio, whichever the
   table is closer to.
4. A masjid that holds Isha a fixed interval after Maghrib (60–120 minutes)
   has no angle: pick Umm al-Qura under Calculation first, then calibrate, and
   the interval is kept.

The fit refuses input that is out of order or an hour away from the calculated
times — that is a wrong clock or a wrong AM/PM, not a correction — instead of
silently moving every prayer.

One day cannot tell a 0.2° angle apart from a one-minute precaution; the fit is
within about two minutes of a printed table all year. Entering the times again
replaces the saved masjid with the same name.

## Command line

```sh
bin/prayer-times --text --city london --24     # Fajr 05:11 ... Isha 18:10
bin/prayer-times --json --city jakarta         # JSON, city convention applied
bin/prayer-times --json --lat "21.4208 N" --lon "39.8269 E" --tz-hours 3
bin/prayer-times --waybar                      # waybar module JSON
bin/prayer-times --cities                      # every preset id
bin/prayer-times --method seasia --high-lat angle
```

`--lat` and `--lon` are checked before any time is printed. A value outside
-90..90 or -180..180 is refused, and one without the other is refused. `39.29 N`
and `76.61 W` are accepted. `--tz-hours` is the clock offset for a place that
is not a preset city; without it, the machine's own zone is used.

`--city` works on that city's own clock (`--date` defaults to today there), so a
preset in another country prints that country's times. See `contrib/waybar/` for
the module snippet.

## Security and privacy

The plugin runs inside the shell process with your own privileges. What it can and cannot do:

- **No network.** No sockets, no `fetch`, no `curl`, no telemetry — the times are pure arithmetic.
- **No file writes.** Nothing is stored on disk; settings live in Ryoku's own plugin store.
- **No shell.** The only external command is `readlink -f /etc/localtime`, run once as an argv array (never through a shell) to guess the city.
- **No dynamic code.** No `eval`, no `new Function`, no QML created from strings.
- **Plain text only.** Nothing is rendered as rich text or HTML, so a setting value cannot inject markup.
- **Settings are range-checked.** Latitude, longitude, timezone offset, the calendar date, per-prayer offsets and the Hijri shift outside their valid ranges are rejected instead of feeding nonsense into the maths.
- **No dependencies.** Zero npm packages, so there is no supply chain to compromise.

CI pins both GitHub Actions to commit SHAs, runs with `contents: read`, and fails the build if a network, shell or `eval` call ever appears in the shipped code.

## Credits

- Prayer algorithm: PrayTimes.org.
- Umm al-Qura table: [dralshehri/hijri-converter](https://github.com/dralshehri/hijri-converter), MIT.
  The upstream copyright and permission notice is reproduced in `lib/hijri.js` (the
  store does not install README/LICENSE for plugins, so the notice ships with the module).
- City coordinates: OpenStreetMap.

## Licence

MIT
