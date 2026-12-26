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
- **Setup** in the header is the only door to settings. It opens on four
  groups: Place, Calculation, Display, and minute adjustments. Place is a
  searchable list (saved masjids, then cities). A new masjid is two steps —
  where it is, then today's times — and Back returns to that list. Done (or
  Use these times in the masjid form) is the only control that writes, and it
  closes the panel. Today, Week, Month
  and Holidays stay in one bar under the date, in the same place on every page.
- 45 preset cities and nine calculation methods (MWL, ISNA, Egyptian, Karachi,
  Umm al-Qura, Dubai, Diyanet, Southeast Asia, Russia), plus Auto to use the
  convention of the chosen place. Each preset defaults to the convention that
  country actually uses.
- **Any local masjid, matched from its own timetable.** Setup → Place →
  "New masjid…" takes a name, a place and today's five times. Coordinates can
  be `39.29`, `39.29 N` or a maps paste (`39.29, -76.61`) into either field.
  Afternoon times can be typed the way a timetable prints them (`1:08`, `5:05`,
  `8:37`) and the panel shows the clock it will actually use before you save.
  The widget solves the two twilight angles and the minute corrections that
  reproduce that table, saves the masjid, and uses it from then on. Several
  masjids can be saved and switched between from the same searchable list.
- **Set the sheet once.** The five times you type fix that day exactly and
  solve the angles and precaution minutes for every other date. Daylight
  saving is not a setting: each date is drawn on that date's own clock, so
  the spring-forward morning jumps one hour and the fall-back morning comes
  back one hour. The minutes of precaution stay put. January and July use
  the same saved masjid.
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

`tests/engine-test.js` checks four things:

1. **The sky.** An independent ephemeris computes the sun's altitude at the times
   this engine reports; every Fajr, Sunrise, Maghrib and Isha must land within 45
   seconds of the true crossing of its angle. That is the real gate: it fails if
   the maths drifts, whatever a reference app happens to print.
2. **A reference implementation.** 25 canned AlAdhan responses across nine
   methods and eleven cities — London and Karachi to Sydney, Auckland, Denver and
   Tromsø — including a DST boundary and both polar cases, within one minute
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

Ryoku's store no longer lists bar plugins — its v1 plugins catalogue is frozen
at 1.4.0 on the `old` branch — so install from this repository:

```sh
ryoku plugin add https://github.com/mysweetpea/prayer-times --bar --yes
```

That validates the plugin, installs it through Ryostore's receipted install, and
puts it on the QS Bar next to the clock; it then shows under **Ryoku Settings →
Apps → Add-ons**. It needs a bar style that hosts `topbarGlyph` plugins (QS Bar
or Karuma).

- Update: `ryoku plugin remove prayer-times`, then run the same command again.
- Remove: `ryoku plugin remove prayer-times`.
- The command refuses when the id is already installed, so remove first. Removing
  also forgets the plugin's placement and settings in `~/.config/ryoku/plugins.json`.

## Settings

| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `city` | choice | `auto` | `auto` (system timezone), `custom` (a new masjid), a preset city id, or `masjid:<id>` for a saved masjid. |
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
| `fajrAngle` | number | `0` | Fajr twilight angle solved from a masjid's timetable; `0` uses the method's angle. |
| `ishaAngle` | number | `0` | Isha twilight angle solved from a masjid's timetable; `0` uses the method's angle. |
| `masjids` | text | `""` | Saved masjids (name, coordinates, angles, anchor day, offsets) as JSON; written by the panel. |
| `display` | choice | `full` | Bar content: `full` (name, time and countdown), `time` (name and time) or `name` (name only). |
| `clock24` | toggle | `false` | Use a 24-hour clock instead of AM/PM. |
| `hijriAdjust` | int | `0` | Shift the Hijri date by -1, 0 or 1 day. |

Above roughly 48 degrees of latitude the sun sometimes never reaches 18 degrees
below the horizon. On `none` those times are simply absent and the panel says so;
pick `angle` (the usual choice) or one of the night-fraction rules under
Setup → High latitude. The rules only fill what the angle could not reach —
they never invent a sunset.

A preset city in another timezone is rendered on your own clock, with the
countdown still correct; the panel says "Shown on your clock" so the converted
times do not look like a bug.

## Panel segments

Clicking the glyph opens a 380 px panel. Today, Week, Month and Holidays sit in one bar under the date:

- **TODAY** - the next-prayer band (name, time, countdown, progress), the day rail
  with all six times, Islamic midnight, the last third of the night, Qibla
  bearing, and the next holiday as a jump link.
- **WEEK** - the next seven days, one row per day, holidays dotted.
- **MONTH** - the whole month, today highlighted and auto-scrolled into view,
  holidays dotted, a visible position bar on the right.
- **HOLIDAYS** - the next six Islamic holidays with Gregorian date, Hijri date and
  a day countdown. Holidays within 30 days are marked in gold.
- **SETUP** - the word in the header, and a tap on the place name. The page
  is four groups: Place, Calculation (method, Asr, high latitude), Display
  (clock and Hijri shift), and minute adjustments. Place opens a searchable
  list. Calculation and high latitude open their own lists. Back from a list
  returns to Setup. Back from a masjid returns to Places. Done writes and
  closes. While a saved masjid is live, method, Asr and the offsets belong to
  that masjid, and the controls keep the value you just picked.
- **The panel writes nothing while it is open.** Every control (city, method,
  Asr, clock, Hijri shift, offsets, the masjid form) is staged; Done commits it
  and Use these times saves the masjid and closes the panel. A settings write makes
  the host re-derive the bar and tear down the slot the panel is bound to, so
  writing from inside the panel is what used to make it vanish mid-setup.

While the panel is open the clock ticks once a second so the countdown runs;
collapsed, it wakes twice a minute.

The city header shows an `auto` tag while the location comes from the system
timezone — a zone is not a city, so that is a starting point, not an answer.

## Matching a masjid's own timetable

A preset city is the calculated time for that point on the map. A masjid's
printed sheet is that calculation plus a few minutes of precaution, so
Baltimore the city and the Islamic Society of Baltimore are not the same
clock. On 13 December 2026 the city is a minute or two earlier than ISB's
own sheet (Fajr 5:59, Dhuhr 12:02, Asr 2:27, Maghrib 4:47, Isha 6:05).

Setup → Place → the masjid (or New masjid) → type those five times → **Use
these times**. The line under the row shows what is on screen now and what
will replace it. The day you type is kept exactly; every other date follows
from that fit. Empty coordinate fields use the place already selected, so
you do not have to look up a latitude to correct today.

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
- **No shell.** The plugin itself runs one external command: `readlink -f /etc/localtime`, run once as an argv array (never through a shell) to guess the city. The optional `bin/prayer-times` CLI is a Node script for Waybar users; the widget never runs it.
- **No dynamic code.** No `eval`, no `new Function`, no QML created from strings.
- **Plain text only.** Nothing is rendered as rich text or HTML, so a setting value cannot inject markup.
- **Settings are range-checked.** Latitude, longitude, timezone offset, the calendar date, per-prayer offsets and the Hijri shift outside their valid ranges are rejected instead of feeding nonsense into the maths.
- **No dependencies.** Zero npm packages, so there is no supply chain to compromise.

CI pins both GitHub Actions to commit SHAs, runs with `contents: read`, and fails the build if a network, shell or `eval` call ever appears in the shipped code.

## Credits

- Prayer algorithm: PrayTimes.org.
- Umm al-Qura table: [dralshehri/hijri-converter](https://github.com/dralshehri/hijri-converter), MIT.
  The upstream copyright and permission notice is reproduced inside `lib/hijri.js` so
  it travels with the module wherever the plugin is installed.
- City coordinates: OpenStreetMap.

## Licence

MIT
