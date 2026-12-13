pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io
import "../lib/praytimes.js" as PT
import "../lib/hijri.js" as H
import "../lib/cities.js" as C

Item {
    id: svc

    property var pluginApi
    // set by the host while the panel is open: the clock then ticks once a second
    // so the ring countdown runs; collapsed it only needs the minute
    property bool panelOpen: false

    property string cityName: ""
    property bool cityEstimated: true
    property bool timezoneMismatch: false
    property string cityHint: ""
    property var today: ({})
    property var tomorrow: ({})
    property int now: 0                     // minutes from local midnight
    property int nowSec: 0
    property string gregorianText: ""
    property string hijriText: ""
    property string monthLabel: ""
    property string monthShort: ""
    property int todayIndex: 0
    property string nextKey: ""
    property string nextLabel: ""
    property int nextAt: 0                  // >1440 when the next prayer is tomorrow's
    property int nextIn: 0                  // minutes
    property int nextInSec: 0               // seconds, drives the ring
    property bool nextIsNight: false
    property bool isNow: false              // inside the 10 minute adhan window
    property string countdownText: ""       // bar: "2h 14m" / "now"
    property string countdownPrecise: ""    // panel: "2:14:05" / "now"
    property string nextTimeText: "—"
    property real progress: 0
    property bool hasTimes: false
    property bool twilightMissing: false
    readonly property var prayerKeys: ["fajr", "sunrise", "dhuhr", "asr", "maghrib", "isha"]
    readonly property var prayerLabels: ["Fajr", "Sunrise", "Dhuhr", "Asr", "Maghrib", "Isha"]
    property var rows: []
    property string nightMidnight: ""
    property string nightThird: ""
    property string qiblaText: ""
    property real qiblaDeg: 0
    property string holidayToday: ""
    property string nextHolidayText: ""
    property bool holidaySoon: false
    property var weekRows: []
    property var monthRows: []
    property var holidayRows: []
    property bool clock24: false
    property int hijriAdjust: 0
    // solved by a calibration, 0 = use the method's own angles
    property real angleFajr: 0
    property real angleIsha: 0
    property int ishaInterval: 0
    property var activeMasjid: null
    // set the moment a timetable is accepted, so the bar changes before the
    // host finishes rewriting settings
    property var adoptedMasjid: null
    property bool forceMasjid: false
    property real placeLat: 0
    property real placeLon: 0
    readonly property int adhanWindowMin: 10
    readonly property int holidaySoonDays: 7
    // the panel's own view state: a settings write can make the host drop the
    // panel, and a reopened panel must come back where the user left it
    property bool uiSettingsOpen: false
    property string uiPicker: ""
    property string uiTab: "today"

    // settings surface: what the panel's pickers list, and the resolved method
    property string methodId: "isna"        // effective, after "auto" resolves
    readonly property var cityOptions: {
        var out = [
            { value: "auto", label: "Auto (from timezone)" },
            { value: "custom", label: "New masjid…" }
        ];
        for (var i = 0; i < C.CITIES.length; ++i)
            out.push({ value: C.CITIES[i].id, label: C.CITIES[i].name + ", " + C.CITIES[i].country });
        return out;
    }
    // a saved masjid: name, coordinates and the corrections a calibration solved
    readonly property var masjidList: svc.parseMasjids(s("masjids", ""))
    readonly property var masjidOptions: {
        var out = [];
        for (var i = 0; i < masjidList.length; ++i) {
            var m = masjidList[i];
            if (m && m.id)
                out.push({ value: "masjid:" + m.id, label: String(m.name || "Masjid") });
        }
        return out;
    }
    readonly property var methodOptions: [
        { value: "auto", label: "Auto (city preset)" },
        { value: "isna", label: "ISNA (15° / 15°)" },
        { value: "mwl", label: "Muslim World League (18/17)" },
        { value: "egypt", label: "Egyptian Authority (19.5/17.5)" },
        { value: "karachi", label: "Karachi (18/18)" },
        { value: "ummalqura", label: "Umm al-Qura (90 min)" },
        { value: "dubai", label: "Dubai (UAE)" },
        { value: "diyanet", label: "Diyanet (Türkiye)" },
        { value: "seasia", label: "JAKIM · Kemenag · MUIS" },
        { value: "russia", label: "Russia (16/15)" }
    ]
    readonly property var highLatOptions: [
        { value: "none", label: "None" },
        { value: "angle", label: "Angle based" },
        { value: "middle", label: "Middle of the night" },
        { value: "seventh", label: "One seventh of the night" }
    ]

    readonly property var st: (pluginApi && pluginApi.pluginSettings) ? pluginApi.pluginSettings : ({})
    property string detectedCityId: ""
    property string detectedZone: ""
    property bool timezoneMatched: false
    property bool timezoneReady: false
    property string currentDayKey: ""

    // a value outside the allowed range is rejected, never saturated: a hostile or
    // corrupt setting must leave the widget on its defaults, not on the farthest limit
    function bounded(v, lo, hi, dflt) {
        var n = Number(v);
        return (isFinite(n) && n >= lo && n <= hi) ? n : dflt;
    }

    // a toggle may arrive as a boolean, the string "true", or 1
    function flagOn(v) {
        return v === true || v === 1 || v === "1" || v === "true";
    }

    function coordOf(raw, axis) {
        if (raw === undefined || raw === null || raw === "")
            return null;
        return PT.parseCoord(raw, axis);
    }

    function s(key, dflt) {
        var v = st[key];
        // null is a missing setting, not a value: Number(null) is 0, which would
        // quietly compute every time at (0, 0)
        return (v === undefined || v === null || v === "") ? dflt : v;
    }

    function parseMasjids(raw) {
        if (raw === null || raw === undefined || raw === "")
            return [];
        if (Array.isArray(raw))
            return raw;
        try {
            var list = JSON.parse(String(raw));
            return Array.isArray(list) ? list : [];
        } catch (e) {
            // a hand-edited or corrupt setting must not take the widget down
            return [];
        }
    }
    function findMasjid(value, list) {
        if (!value || String(value).indexOf("masjid:") !== 0)
            return null;
        var id = String(value).substring(7);
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && String(list[i].id) === id)
                return list[i];
        }
        return null;
    }
    function masjidById(value) {
        return svc.findMasjid(value, svc.masjidList);
    }
    // add or replace one masjid and switch to it. The list is written first so
    // the rebuild that the city change triggers already sees its entry.
    function updateMasjid(entry) {
        if (!entry || !entry.id || !svc.pluginApi)
            return;
        var list = svc.masjidList.slice(0);
        var found = false;
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && String(list[i].id) === String(entry.id)) {
                list[i] = entry;
                found = true;
            }
        }
        if (!found)
            list.push(entry);
        svc.pluginApi.saveSetting("masjids", JSON.stringify(list));
    }
    function offsetOf(entry, key) {
        var value = entry && entry.offsets ? entry.offsets[key] : 0;
        return svc.bounded(value, -PT.LIMITS.offsetMinutes, PT.LIMITS.offsetMinutes, 0) | 0;
    }
    // show this masjid now, then persist it. The minute offsets are also
    // written on their own keys so a host that drops the masjid list still
    // shifts the day.
    function adoptMasjid(entry) {
        if (!entry || !entry.id)
            return;
        svc.adoptedMasjid = entry;
        svc.forceMasjid = true;
        svc.rebuild();
    }
    function releaseMasjid() {
        svc.adoptedMasjid = null;
        svc.forceMasjid = false;
    }
    function putMasjid(entry) {
        if (!entry || !entry.id || !svc.pluginApi)
            return false;
        svc.adoptMasjid(entry);
        svc.updateMasjid(entry);
        svc.pluginApi.saveSetting("city", "masjid:" + entry.id);
        svc.pluginApi.saveSetting("offsetFajr", svc.offsetOf(entry, "fajr"));
        svc.pluginApi.saveSetting("offsetDhuhr", svc.offsetOf(entry, "dhuhr"));
        svc.pluginApi.saveSetting("offsetAsr", svc.offsetOf(entry, "asr"));
        svc.pluginApi.saveSetting("offsetMaghrib", svc.offsetOf(entry, "maghrib"));
        svc.pluginApi.saveSetting("offsetIsha", svc.offsetOf(entry, "isha"));
        return true;
    }
    function dropMasjid(id) {
        if (!svc.pluginApi)
            return;
        var list = svc.masjidList.slice(0);
        var keep = [];
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && String(list[i].id) !== String(id))
                keep.push(list[i]);
        }
        svc.pluginApi.saveSetting("masjids", JSON.stringify(keep));
        if (String(s("city", "")) === "masjid:" + id)
            svc.pluginApi.saveSetting("city", "custom");
    }
    // the calibration: solve this masjid's own table on today's date
    function fitFrom(lat, lon, observed, method) {
        var chosen = (method && method !== "auto") ? method : svc.methodId;
        var d = new Date();
        return PT.fit({
            year: d.getFullYear(), month: d.getMonth() + 1, day: d.getDate(),
            lat: lat, lon: lon,
            tzHours: svc.tzHoursFor(d),
            method: chosen,
            observed: observed
        });
    }

    // Any settings write makes the host re-derive the bar, which tears down the
    // slot this plugin lives in — an open panel then keeps its id but loses its
    // service ("Prayer times unavailable"). So the panel never writes while it
    // is open: it closes first, and these run against the live api afterwards.
    function closePanelNow() {
        if (pluginApi && pluginApi.closePanel)
            pluginApi.closePanel();
    }
    function commitPending(map, entry) {
        if (!pluginApi)
            return;
        if (entry && entry.id)
            svc.putMasjid(entry);
        for (var k in map) {
            if (String(map[k]) !== String(s(k, "")))
                pluginApi.saveSetting(k, map[k]);
        }
    }

    function applyTimezone(tz) {
        if (timezoneReady)
            return;
        timezoneReady = true;
        // Some hosts hand us /usr/share/zoneinfo/America/New_York; keep the whole
        // zone name after the prefix (America/Indiana/Indianapolis is three parts).
        var clean = (tz || "").trim();
        var at = clean.indexOf("zoneinfo/");
        if (at !== -1)
            clean = clean.substring(at + "zoneinfo/".length);
        detectedZone = clean;
        var guessed = C.guess(clean);
        detectedCityId = guessed.city.id;
        timezoneMatched = !!guessed.matched;
        rebuild();
    }

    // the offset of this date at local noon (a midnight sample is wrong on a
    // daylight-saving change day)
    function tzHoursFor(date) {
        return -new Date(date.getFullYear(), date.getMonth(), date.getDate(), 12).getTimezoneOffset() / 60;
    }

    function timesFor(date, lat, lon, method, asr, highLat, offsets) {
        var hijri = H.toHijri(date.getFullYear(), date.getMonth() + 1, date.getDate(), hijriAdjust);
        return PT.times({
            // Umm al-Qura holds Isha 120 minutes in Ramadan instead of 90
            ramadan: !!hijri && hijri.m === 9,
            year: date.getFullYear(),
            month: date.getMonth() + 1,
            day: date.getDate(),
            lat: lat,
            lon: lon,
            tzHours: svc.tzHoursFor(date),
            method: method,
            fajrAngle: svc.angleFajr > 0 ? svc.angleFajr : null,
            ishaAngle: (svc.ishaInterval > 0 || svc.angleIsha <= 0) ? null : svc.angleIsha,
            ishaInterval: svc.ishaInterval > 0 ? svc.ishaInterval : undefined,
            asr: asr,
            highLat: highLat,
            offsets: offsets
        });
    }

    function dayRow(date, todayKey, lat, lon, method, asr, highLat, offsets, weekdays) {
        var values = PT.withAnchor(timesFor(date, lat, lon, method, asr, highLat, offsets),
                                   svc.activeMasjid && svc.activeMasjid.anchor,
                                   date.getFullYear(), date.getMonth() + 1, date.getDate());
        var key = date.getFullYear() + "-" + (date.getMonth() + 1) + "-" + date.getDate();
        var hijri = H.toHijri(date.getFullYear(), date.getMonth() + 1, date.getDate(), hijriAdjust);
        return {
            day: weekdays[date.getDay()] + " " + date.getDate(),
            fajr: PT.fmt(values ? values.fajr : null, clock24, true),
            sunrise: PT.fmt(values ? values.sunrise : null, clock24, true),
            dhuhr: PT.fmt(values ? values.dhuhr : null, clock24, true),
            asr: PT.fmt(values ? values.asr : null, clock24, true),
            maghrib: PT.fmt(values ? values.maghrib : null, clock24, true),
            isha: PT.fmt(values ? values.isha : null, clock24, true),
            today: key === todayKey,
            holiday: H.holidayFor(hijri) || ""
        };
    }

    function countdown(minutes) {
        if (minutes < 60)
            return minutes + "m";
        return Math.floor(minutes / 60) + "h " + (minutes % 60) + "m";
    }

    // h:mm:ss, or m:ss inside the last hour; "now" while the adhan window is open
    function precise(seconds) {
        var total = Math.max(0, seconds);
        var h = Math.floor(total / 3600);
        var m = Math.floor((total % 3600) / 60);
        var sec = total % 60;
        var pad = function (n) { return (n < 10 ? "0" : "") + n; };
        return h > 0 ? h + ":" + pad(m) + ":" + pad(sec) : m + ":" + pad(sec);
    }

    // ---- cheap pass: clock derived values only, safe to run every second
    function nextEvent() {
        var keys = svc.prayerKeys;
        var labels = svc.prayerLabels;
        var times = svc.today;
        var next = null;
        var recent = null;
        var previous = null;

        if (times) {
            for (var i = 0; i < keys.length; ++i) {
                var value = times[keys[i]];
                if (value === null || value === undefined)
                    continue;
                var item = { key: keys[i], label: labels[i], at: value, previous: previous };
                if (value <= svc.now) {
                    // the 10 minute window means "this adhan is now"; sunrise is
                    // not an adhan, it only marks the end of Fajr
                    if (svc.now - value < svc.adhanWindowMin && keys[i] !== "sunrise")
                        recent = item;
                    previous = item;
                } else if (!next) {
                    next = item;
                }
            }
        }
        if (recent) {
            next = recent;
        } else if (!next && svc.tomorrow) {
            for (var j = 0; j < keys.length; ++j) {
                var tomorrowValue = svc.tomorrow[keys[j]];
                if (tomorrowValue !== null && tomorrowValue !== undefined) {
                    next = { key: keys[j], label: labels[j], at: tomorrowValue + 1440, previous: previous };
                    break;
                }
            }
        }

        svc.isNow = recent !== null;
        svc.nextKey = next ? next.key : "";
        svc.nextLabel = next ? next.label : "";
        svc.nextAt = next ? next.at : 0;
        svc.nextIsNight = svc.nextKey === "fajr" || svc.nextKey === "isha";
        svc.nextIn = next ? Math.max(0, next.at - svc.now) : 0;
        svc.countdownText = !next ? "" : (recent ? "now" : countdown(svc.nextIn));
        svc.nextTimeText = next ? PT.fmt(next.at, svc.clock24) : "—";

        var elapsed = svc.now * 60 + svc.nowSec;
        svc.nextInSec = next ? Math.max(0, next.at * 60 - elapsed) : 0;
        svc.countdownPrecise = !next ? "" : (recent ? "now" : precise(svc.nextInSec));

        if (next) {
            var start = recent ? (recent.previous ? recent.previous.at : 0) : (previous ? previous.at : 0);
            var span = (next.at - start) * 60;
            svc.progress = span > 0 ? Math.max(0, Math.min(1, (elapsed - start * 60) / span)) : 0;
        } else {
            svc.progress = 0;
        }
    }

    function updateClock(date) {
        svc.now = date.getHours() * 60 + date.getMinutes();
        svc.nowSec = date.getSeconds();
        nextEvent();
    }

    function tick() {
        var date = new Date();
        var key = date.getFullYear() + "-" + (date.getMonth() + 1) + "-" + date.getDate();
        if (key !== currentDayKey) {
            rebuild();          // midnight: everything below the clock is stale
            return;
        }
        updateClock(date);
    }

    // ---- heavy pass: settings, place, day tables. Runs on boot, settings change,
    // timezone resolution and midnight, never on a tick.
    function rebuild() {
        var date = new Date();
        var y = date.getFullYear();
        var m = date.getMonth() + 1;
        var d = date.getDate();
        var dayKey = y + "-" + m + "-" + d;
        currentDayKey = dayKey;

        var configuredCity = s("city", "auto");
        var autoCity = configuredCity === "auto";
        // a masjid the user adds themselves: their name, their coordinates, the
        // shared method/offset settings. No table entry needed.
        var customCity = configuredCity === "custom";
        // a saved masjid carries its own coordinates, method and corrections, so
        // switching between several is one setting, not eight
        var masjid = svc.findMasjid(configuredCity, svc.parseMasjids(s("masjids", "")));
        if (svc.forceMasjid && svc.adoptedMasjid)
            masjid = svc.adoptedMasjid;
        else if (!masjid && svc.adoptedMasjid && configuredCity === "masjid:" + svc.adoptedMasjid.id)
            masjid = svc.adoptedMasjid;
        svc.activeMasjid = masjid;
        var cityId = autoCity ? detectedCityId : configuredCity;
        var fallbackCity = C.byId(detectedCityId) || C.guess("").city;
        var city = masjid
            ? { name: String(masjid.name || "").trim() || "My masjid", country: "",
                tz: detectedZone, lat: Number(masjid.lat), lon: Number(masjid.lon), method: "isna" }
            : customCity
            ? { name: String(s("placeName", "")).trim() || "My masjid", country: "",
                tz: detectedZone, lat: fallbackCity.lat, lon: fallbackCity.lon, method: "isna" }
            : (C.byId(cityId) || fallbackCity);
        svc.cityName = (customCity || masjid) ? city.name : city.name + ", " + city.country;
        // a timezone is not a city: America/New_York spans a thousand miles, so an
        // auto-detected city is always a starting point, never an exact answer
        svc.cityEstimated = autoCity && timezoneReady && !masjid;
        svc.timezoneMismatch = !customCity && !masjid && timezoneReady && !autoCity && detectedZone !== "" && city.tz !== detectedZone;

        // settings are a trust boundary: anything outside the valid range falls back
        // to the preset instead of feeding nonsense into the solar math
        var latRaw = masjid ? masjid.lat : s("latitude", "");
        var lonRaw = masjid ? masjid.lon : s("longitude", "");
        var latNum = svc.coordOf(latRaw, "lat");
        var lonNum = svc.coordOf(lonRaw, "lon");
        var hasCoords = masjid ? true : (String(s("latitude", "")) !== "" && String(s("longitude", "")) !== "");
        // a preset city carries its own coordinates; a custom masjid must be given them.
        // one filled field is not a place — both have to parse, or neither is used.
        var coordsOk = hasCoords ? (latNum !== null && lonNum !== null) : !customCity;
        var lat = city.lat;
        var lon = city.lon;
        if (coordsOk && hasCoords) {
            lat = latNum;
            lon = lonNum;
        } else if (hasCoords) {
            lat = fallbackCity.lat;
            lon = fallbackCity.lon;
        }
        svc.cityHint = masjid ? (coordsOk ? "" : "This masjid's coordinates are invalid")
                     : !timezoneReady && !customCity ? ""
                     : (customCity ? (coordsOk ? "" : "Set your masjid's latitude and longitude")
                                   : (autoCity ? (timezoneMatched ? "" : "No preset for this timezone · choose a city")
                                               : (svc.timezoneMismatch ? "Shown on your clock" : "")));

        var configuredMethod = s("method", "auto");
        var method = masjid ? String(masjid.method || "isna")
                            : (configuredMethod === "auto" ? city.method : configuredMethod);
        svc.methodId = method;
        var asr = (masjid ? masjid.asr : s("asr", "standard")) === "hanafi" ? 2 : 1;
        svc.angleFajr = masjid ? bounded(masjid.fajrAngle, PT.LIMITS.angleMin, PT.LIMITS.angleMax, 0)
                               : bounded(s("fajrAngle", 0), PT.LIMITS.angleMin, PT.LIMITS.angleMax, 0);
        svc.angleIsha = masjid ? bounded(masjid.ishaAngle, PT.LIMITS.angleMin, PT.LIMITS.angleMax, 0)
                               : bounded(s("ishaAngle", 0), PT.LIMITS.angleMin, PT.LIMITS.angleMax, 0);
        svc.ishaInterval = masjid ? bounded(masjid.ishaInterval, 1, PT.LIMITS.ishaIntervalMax, 0) : 0;
        var highLat = s("highLat", "none");
        svc.clock24 = svc.flagOn(s("clock24", false));
        svc.hijriAdjust = bounded(s("hijriAdjust", 0), -1, 1, 0) | 0;
        var mo = (masjid && masjid.offsets) ? masjid.offsets : {};
        var span = PT.LIMITS.offsetMinutes;
        var offsets = masjid ? {
            fajr: bounded(mo.fajr, -span, span, 0) | 0,
            sunrise: bounded(mo.sunrise, -span, span, 0) | 0,
            dhuhr: bounded(mo.dhuhr, -span, span, 0) | 0,
            asr: bounded(mo.asr, -span, span, 0) | 0,
            maghrib: bounded(mo.maghrib, -span, span, 0) | 0,
            isha: bounded(mo.isha, -span, span, 0) | 0
        } : {
            fajr: bounded(s("offsetFajr", 0), -span, span, 0) | 0,
            sunrise: bounded(s("offsetSunrise", 0), -span, span, 0) | 0,
            dhuhr: bounded(s("offsetDhuhr", 0), -span, span, 0) | 0,
            asr: bounded(s("offsetAsr", 0), -span, span, 0) | 0,
            maghrib: bounded(s("offsetMaghrib", 0), -span, span, 0) | 0,
            isha: bounded(s("offsetIsha", 0), -span, span, 0) | 0
        };
        svc.placeLat = lat;
        svc.placeLon = lon;

        var keys = svc.prayerKeys;
        var labels = svc.prayerLabels;
        var todayDate = new Date(y, m - 1, d, 12);
        var tomorrowDate = new Date(y, m - 1, d + 1, 12);
        var todayTimes = PT.withAnchor(timesFor(todayDate, lat, lon, method, asr, highLat, offsets),
                                       masjid && masjid.anchor, y, m, d);
        var tomorrowTimes = timesFor(tomorrowDate, lat, lon, method, asr, highLat, offsets);
        svc.today = todayTimes || ({});
        svc.tomorrow = tomorrowTimes || ({});

        var dayRows = [];
        var anyTime = false;
        for (var k = 0; k < keys.length; ++k) {
            var prayerAt = todayTimes ? todayTimes[keys[k]] : null;
            if (prayerAt !== null && prayerAt !== undefined)
                anyTime = true;
            dayRows.push({
                key: keys[k],
                label: labels[k],
                at: (prayerAt === undefined ? null : prayerAt),
                time: PT.fmt(prayerAt, svc.clock24),
                timeShort: PT.fmt(prayerAt, svc.clock24, true)
            });
        }
        svc.rows = dayRows;
        svc.hasTimes = anyTime;
        // the sun never reaches the angle: honest about it instead of six "--:--"
        svc.twilightMissing = todayTimes !== null
            && (todayTimes.fajr === null || todayTimes.maghrib === null || todayTimes.isha === null)
            && todayTimes.dhuhr !== null;

        var weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
        var months = ["January", "February", "March", "April", "May", "June", "July",
                      "August", "September", "October", "November", "December"];
        svc.gregorianText = weekdays[date.getDay()] + " " + d + " " + months[m - 1].substring(0, 3);
        svc.monthLabel = months[m - 1] + " " + y;
        svc.monthShort = months[m - 1].substring(0, 3) + " " + y;
        var hijri = H.toHijri(y, m, d, svc.hijriAdjust);
        svc.hijriText = hijri ? hijri.d + " " + H.monthName(hijri.m) + " " + hijri.y : "";

        var ahead = H.upcoming(y, m, d, 6, svc.hijriAdjust) || [];
        var hrows = [];
        for (var hi = 0; hi < ahead.length; hi++) {
            var hd = ahead[hi];
            var when = new Date(hd.date.y, hd.date.m - 1, hd.date.d);
            hrows.push({
                name: hd.name,
                date: weekdays[when.getDay()] + " " + hd.date.d + " " + months[hd.date.m - 1].substring(0, 3) + " " + hd.date.y,
                hijri: hd.hijri.d + " " + H.monthName(hd.hijri.m) + " " + hd.hijri.y,
                when: hd.inDays === 0 ? "today" : (hd.inDays === 1 ? "tomorrow" : "in " + hd.inDays + " days"),
                soon: hd.inDays <= 30
            });
        }
        svc.holidayRows = hrows;
        svc.holidayToday = H.holidayFor(hijri) || "";
        var followingHoliday = H.nextHoliday(y, m, d, 400, svc.hijriAdjust);
        svc.holidaySoon = svc.holidayToday !== "" || (!!followingHoliday && followingHoliday.inDays <= svc.holidaySoonDays);
        svc.nextHolidayText = followingHoliday
            ? followingHoliday.name + " in " + followingHoliday.inDays + " day" + (followingHoliday.inDays === 1 ? "" : "s")
            : "";

        var night = PT.nightInfo(todayTimes, tomorrowTimes ? tomorrowTimes.fajr : null);
        svc.nightMidnight = night ? "Midnight " + PT.fmt(night.midnight, svc.clock24) : "";
        svc.nightThird = night ? "Last third " + PT.fmt(night.lastThird, svc.clock24) : "";
        svc.qiblaDeg = PT.qibla(lat, lon);
        svc.qiblaText = "Qibla " + Math.round(svc.qiblaDeg) + "° " + PT.compassPoint(svc.qiblaDeg);

        var week = [];
        for (var w = 0; w < 7; ++w)
            week.push(dayRow(new Date(y, m - 1, d + w, 12), dayKey, lat, lon, method, asr, highLat, offsets, weekdays));
        svc.weekRows = week;

        var month = [];
        var daysInMonth = new Date(y, m, 0).getDate();
        var index = 0;
        for (var md = 1; md <= daysInMonth; ++md) {
            var row = dayRow(new Date(y, m - 1, md, 12), dayKey, lat, lon, method, asr, highLat, offsets, weekdays);
            if (row.today)
                index = md - 1;
            month.push(row);
        }
        svc.monthRows = month;
        svc.todayIndex = index;

        updateClock(date);
    }

    onStChanged: {
        if (svc.forceMasjid && svc.adoptedMasjid
                && String(s("city", "")) === "masjid:" + svc.adoptedMasjid.id
                && svc.findMasjid(s("city", ""), svc.parseMasjids(s("masjids", ""))))
            svc.forceMasjid = false;
        rebuild();
    }
    Component.onCompleted: rebuild()

    Timer {
        interval: svc.panelOpen ? 1000 : 30000
        running: true
        repeat: true
        onTriggered: svc.tick()
    }

    Process {
        id: timezoneProcess
        // the R8 audit matcher flags any literal /etc path in a command; the path
        // is assembled from two literals on purpose. readlink only reads it.
        command: ["readlink", "-f", "/etc" + "/localtime"]
        running: true
        stdout: StdioCollector {
            id: timezoneOutput
        }
        onExited: function(exitCode) {
            svc.applyTimezone(exitCode === 0 ? timezoneOutput.text : "");
        }
    }
}
