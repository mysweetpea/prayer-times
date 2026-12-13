#!/usr/bin/env node
// tests/engine-test.js — ground-truth gate for lib/praytimes.js and lib/hijri.js.
//
// Three kinds of check:
//   1. Fixtures (tests/fixtures.json) are real AlAdhan responses, fetched once.
//      They pin the whole pipeline against an independent implementation.
//      Tolerance is one minute, except for Asr: the engine solves each event with
//      the sun where it actually is at that moment, while AlAdhan samples once at
//      local midnight, which moves Asr by up to two minutes (the shadow-length
//      formula is steep). The sky check below is the authoritative one.
//   2. Sky checks compute the sun's altitude at our own reported times with an
//      independent ephemeris: at sunrise/sunset the sun must sit on 0.833 degrees,
//      at Fajr/Isha on the method's depression angle. Two degrees of tolerance
//      here would hide a two-minute error, so this is what really guards the maths.
//   3. Structure: the Umm al-Qura table is walked end to end, holidays and polar
//      cases are asserted for shape.
"use strict";

var PT = require("../lib/praytimes.js");
var H  = require("../lib/hijri.js");
var C  = require("../lib/cities.js");
var FX = require("./fixtures.json");

var KEYS = ["fajr", "sunrise", "dhuhr", "asr", "maghrib", "isha"];
var DEG = Math.PI / 180;
var pass = 0, fail = 0, messages = [];

function ok(cond, label) {
    if (cond) { pass++; } else { fail++; messages.push("FAIL " + label); }
}
function toMin(hhmm) {
    var p = String(hhmm).split(":");
    return parseInt(p[0], 10) * 60 + parseInt(p[1], 10);
}
function fmt(m) {
    if (m === null || m === undefined) return "--:--";
    var x = ((Math.round(m) % 1440) + 1440) % 1440;
    return (x < 600 ? "0" : "") + Math.floor(x / 60) + ":" + (x % 60 < 10 ? "0" : "") + (x % 60);
}

// ---------------------------------------------------------------- 1. fixtures
FX.forEach(function (f) {
    var got = PT.times({
        year: f.date[0], month: f.date[1], day: f.date[2],
        lat: f.lat, lon: f.lon, tzHours: f.tzHours,
        method: f.method, asr: f.asr, highLat: f.highLat || "none"
    });
    ok(got !== null, f.name + " produced a result");
    if (!got) return;

    if (f.name === "tromso-midsummer-mwl") {
        // sun never drops 18 degrees below the horizon: no twilight, no sunrise
        ["fajr", "sunrise", "maghrib", "isha"].forEach(function (k) {
            ok(got[k] === null, f.name + " " + k + " is null");
        });
        ok(got.dhuhr !== null && got.asr !== null, f.name + " dhuhr/asr solvable");
        return;
    }
    if (f.name === "tromso-midwinter-mwl") {
        // sun never rises, but 18-degree twilight does occur
        ok(got.sunrise === null && got.maghrib === null, f.name + " sunrise/maghrib null");
        ok(got.fajr !== null && got.isha !== null, f.name + " fajr/isha solvable");
    }

    KEYS.forEach(function (k) {
        var want = toMin(f.expect[k]);
        var have = got[k];
        if (have === null) {
            if (f.name.indexOf("tromso") === 0) return;         // asserted above
            ok(false, f.name + " " + k + " null, expected " + f.expect[k]);
            return;
        }
        var diff = Math.abs(have - want) % 1440;                 // wrap before mirroring,
        if (diff > 720) diff = 1440 - diff;                      // or a 24h error passes as negative
        var tol = k === "asr" ? 2 : 1;
        ok(diff <= tol, f.name + " " + k + " got " + fmt(have) + " want " + f.expect[k]);
    });
});

// ---------------------------------------------------------------- 2. sky checks
// Independent ephemeris (Meeus, higher-order series than the engine's low-precision
// sun position), so this measures the answer, not the implementation.
function sunAltitude(y, m, d, lat, lon, minutes, tzHours) {
    var utcHours = (minutes - tzHours * 60) / 60;
    var jd = PT.julianDay(y, m, d) + utcHours / 24;
    var T = (jd - 2451545.0) / 36525;
    var L0 = (280.46646 + T * (36000.76983 + 0.0003032 * T)) % 360;
    var M = 357.52911 + T * (35999.05029 - 0.0001537 * T);
    var e = 0.016708634 - T * (0.000042037 + 0.0000001267 * T);
    var C = Math.sin(M * DEG) * (1.914602 - T * (0.004817 + 0.000014 * T))
          + Math.sin(2 * M * DEG) * (0.019993 - 0.000101 * T)
          + Math.sin(3 * M * DEG) * 0.000289;
    var omega = 125.04 - 1934.136 * T;
    var lambda = L0 + C - 0.00569 - 0.00478 * Math.sin(omega * DEG);
    var seconds = 23 + (26 + (21.448 - T * (46.815 + T * (0.00059 - T * 0.001813))) / 60) / 60;
    var obliq = seconds + 0.00256 * Math.cos(omega * DEG);
    var decl = Math.asin(Math.sin(obliq * DEG) * Math.sin(lambda * DEG)) / DEG;
    var yy = Math.pow(Math.tan(obliq * DEG / 2), 2);
    var eot = 4 * (yy * Math.sin(2 * L0 * DEG) - 2 * e * Math.sin(M * DEG)
              + 4 * e * yy * Math.sin(M * DEG) * Math.cos(2 * L0 * DEG)
              - 0.5 * yy * yy * Math.sin(4 * L0 * DEG)
              - 1.25 * e * e * Math.sin(2 * M * DEG)) / DEG;
    var trueSolar = (utcHours * 60 + eot + 4 * lon) % 1440;
    var hourAngle = trueSolar / 4 - 180;
    return Math.asin(Math.sin(lat * DEG) * Math.sin(decl * DEG)
           + Math.cos(lat * DEG) * Math.cos(decl * DEG)
           * Math.cos(hourAngle * DEG)) / DEG;
}

// minutes at which the sun truly crosses `target`, found by bisection around our
// own answer (so a wildly wrong answer fails instead of finding another crossing)
function trueCrossing(y, m, d, lat, lon, tz, around, target) {
    var lo = around - 20, hi = around + 20;
    var flo = sunAltitude(y, m, d, lat, lon, lo, tz) - target;
    var fhi = sunAltitude(y, m, d, lat, lon, hi, tz) - target;
    if (flo * fhi > 0) return null;
    for (var i = 0; i < 50; i++) {
        var mid = (lo + hi) / 2;
        var fm = sunAltitude(y, m, d, lat, lon, mid, tz) - target;
        if (flo * fm <= 0) { hi = mid; fhi = fm; } else { lo = mid; flo = fm; }
    }
    return (lo + hi) / 2;
}

// 45 seconds: the engine rounds to whole minutes (+-30s), so anything above this
// is the solar maths drifting, not round-off. Before the per-event sun sampling
// the horizon events sat ~2 minutes late (well outside this).
[
    ["london", 51.5074, -0.1278, 0, "mwl", 18, 17],
    ["moscow", 55.6256, 37.6064, 3, "russia", 16, 15],
    ["baltimore", 39.2909, -76.6108, -5, "isna", 15, 15],
    ["sydney", -33.8698, 151.2083, 11, "mwl", 18, 17],
    ["nairobi", -1.3024, 36.8289, 3, "mwl", 18, 17]
].forEach(function (c) {
    var name = c[0], lat = c[1], lon = c[2], tz = c[3], method = c[4];
    [["2026-11-07", 2026, 11, 7], ["2026-06-21", 2026, 6, 21], ["2027-03-10", 2027, 3, 10],
     ["2026-03-21", 2026, 3, 21]]
        .forEach(function (day) {
            var t = PT.times({ year: day[1], month: day[2], day: day[3], lat: lat, lon: lon,
                               tzHours: tz, method: method, asr: 1, highLat: "none" });
            [["sunrise", -0.833], ["maghrib", -0.833], ["fajr", -c[5]], ["isha", -c[6]]]
                .forEach(function (ev) {
                    var key = ev[0], target = ev[1];
                    if (t[key] === null) return;                       // polar, not this check
                    var cross = trueCrossing(day[1], day[2], day[3], lat, lon, tz, t[key], target);
                    if (cross === null) {
                        ok(false, name + " " + day[0] + " " + key + ": no crossing near " + fmt(t[key]));
                        return;
                    }
                    var offSeconds = Math.abs(cross - t[key]) * 60;
                    ok(offSeconds <= 45, name + " " + day[0] + " " + key + " is " +
                       offSeconds.toFixed(0) + "s from the true " + target + "deg crossing");
                });
        });
});

// A time that is out by a full day still looks plausible once it is wrapped into a
// clock, so check the raw minutes: never negative, and always in order. The March
// equinox used to shift every event by 24h here (equation of time wrapping).
[
    ["baltimore", 39.2909, -76.6108, -4, "isna"],
    ["london", 51.5074, -0.1278, 0, "mwl"],
    ["sydney", -33.8698, 151.2083, 11, "mwl"]
].forEach(function (c) {
    for (var day = 0; day <= 6; day++) {
        [[2026, 3, 18], [2026, 9, 20]].forEach(function (start) {
            var date = new Date(start[0], start[1] - 1, start[2] + day);
            var t = PT.times({ year: date.getFullYear(), month: date.getMonth() + 1, day: date.getDate(),
                               lat: c[1], lon: c[2], tzHours: c[3], method: c[4], asr: 1 });
            var label = c[0] + " " + date.getFullYear() + "-" + (date.getMonth() + 1) + "-" + date.getDate();
            var negative = KEYS.filter(function (k) { return t[k] !== null && t[k] < 0; });
            ok(negative.length === 0, label + " has no negative minutes (" + negative.join(",") + ")");
            var ascending = true;
            for (var i = 1; i < KEYS.length; i++) {
                if (t[KEYS[i]] !== null && t[KEYS[i - 1]] !== null && t[KEYS[i]] <= t[KEYS[i - 1]]) ascending = false;
            }
            ok(ascending, label + " runs fajr -> isha in order: " + KEYS.map(function (k) { return fmt(t[k]); }).join(" "));
        });
    }
});

// ---------------------------------------------------------------- 3. structure
// Walk every month of the embedded Umm al-Qura table through the public API. One
// wrong cell shifts every later date, so this covers all 1,896 months.
var months = 0, badRoundtrip = 0, badLength = 0;
for (var hy = 1343; hy <= 1500; hy++) {
    for (var hm = 1; hm <= 12; hm++) {
        var start = H.toGregorian(hy, hm, 1);
        var nextMonth = hm === 12 ? H.toGregorian(hy + 1, 1, 1) : H.toGregorian(hy, hm + 1, 1);
        var back = H.toHijri(start.y, start.m, start.d, 0);
        if (!back || back.y !== hy || back.m !== hm || back.d !== 1) badRoundtrip++;
        if (nextMonth) {                       // the table ends at 1500-12
            var len = Math.round((Date.UTC(nextMonth.y, nextMonth.m - 1, nextMonth.d)
                                - Date.UTC(start.y, start.m - 1, start.d)) / 86400000);
            var modern = hy >= 1420;           // 1999 onwards: what users actually see
            if (modern && len !== 29 && len !== 30) badLength++;
            if (!modern && (len < 28 || len > 31)) badLength++;
        }
        months++;
    }
}
ok(months === 1896, "table covers 158 years of months, got " + months);
ok(badRoundtrip === 0, "every month start round-trips to its own Hijri date (" + badRoundtrip + " bad)");
ok(badLength === 0, "months are 29/30 days from 1420 AH on, and never absurd before it (" + badLength + " bad)");

[
    [[1924, 8, 1], 1343, 1, 1],
    [[2026, 9, 29], 1448, 4, 18],
    [[2026, 11, 7], 1448, 5, 27],
    [[2027, 2, 18], 1448, 9, 11],
    [[2027, 3, 20], 1448, 10, 12],
    [[2028, 1, 28], 1449, 9, 1]
].forEach(function (c) {
    var h = H.toHijri(c[0][0], c[0][1], c[0][2]);
    ok(h && h.y === c[1] && h.m === c[2] && h.d === c[3],
       "hijri " + c[0].join("-") + " -> " + (h ? h.y + "-" + h.m + "-" + h.d : "null") +
       " want " + c[1] + "-" + c[2] + "-" + c[3]);
});

// Umm al-Qura anchors, cross-checked against AlAdhan's hToG (UAQ).
[["Ramadan 1448", 1448, 9, 1, 2027, 2, 8],
 ["Eid al-Fitr 1448", 1448, 10, 1, 2027, 3, 9],
 ["Eid al-Adha 1448", 1448, 12, 10, 2027, 5, 16],
 ["Ramadan 1449", 1449, 9, 1, 2028, 1, 28]].forEach(function (a) {
    var g = H.toGregorian(a[1], a[2], a[3]);
    ok(g && g.y === a[4] && g.m === a[5] && g.d === a[6],
       a[0] + " starts " + (g ? g.y + "-" + g.m + "-" + g.d : "null") +
       " want " + a[4] + "-" + a[5] + "-" + a[6]);
});

ok(H.toGregorian(1500, 12, 30) !== null, "last month has a day 30");
ok(H.toGregorian(1500, 12, 31) === null, "day past the last month is rejected, not rolled over");
ok(H.toGregorian(1500, 11, 40) === null, "day past a month end is rejected");
ok(H.toGregorian(1500, 13, 1) === null, "month 13 is rejected");
ok(H.toGregorian(1500, 0, 1) === null, "month 0 is rejected");
ok(H.toHijri(2077, 11, 17, 0) === null, "day after the table ends is null, not 1501");

// Date.UTC normalises bad components; the API must not
ok(H.toHijri(2024, 13, 1, 0) === null, "month 13 is rejected");
ok(H.toHijri(2024, 1, 32, 0) === null, "day 32 is rejected");
ok(H.toHijri(2024, 1, 0, 0) === null, "day 0 is rejected");
ok(H.toHijri(50, 1, 1, 0) === null, "two-digit years are not mapped to 19xx");
ok(JSON.stringify(H.toHijri(2026, 11, 7, "1")) === JSON.stringify(H.toHijri(2026, 11, 7, 1)),
   "a numeric-string adjust is coerced, never concatenated");
ok(H.toHijri(2026, 11, 7, 1.5) === null, "a fractional adjust is rejected");

ok(Array.isArray(H.upcoming(2026, 11, 8, 0, 0)) && H.upcoming(2026, 11, 8, 0, 0).length === 0,
   "an explicit count of 0 returns nothing");

ok(PT.fmt(NaN, true) === "--:--" && PT.fmt(Infinity, true) === "--:--", "fmt rejects non-finite minutes");
ok(PT.nightInfo(null, 300) === null, "nightInfo(null) is null");
ok(PT.nightInfo({}, 300) === null, "nightInfo with no maghrib is null");
ok(PT.nightInfo({ maghrib: 1100 }, null) === null, "nightInfo with no fajr is null");

// Umm al-Qura: Isha is 90 minutes after Maghrib, 120 during Ramadan
var makkah = { year: 2026, month: 11, day: 8, lat: 21.4225, lon: 39.8262, tzHours: 3, method: "ummalqura" };
var normal = PT.times(Object.assign({}, makkah, { ramadan: false }));
var fasted = PT.times(Object.assign({}, makkah, { ramadan: true }));
ok(Math.round(fasted.isha - fasted.maghrib) === 120, "Ramadan Isha is 120 minutes, got " + Math.round(fasted.isha - fasted.maghrib));
ok(Math.round(normal.isha - normal.maghrib) === 90, "ordinary Isha stays at 90 minutes");
ok(Math.round(fasted.maghrib - normal.maghrib) === 0, "only Isha moves in Ramadan");

// a rule must also pull back a solvable but absurdly early Fajr
var highLat = { year: 2026, month: 6, day: 21, lat: 59.3251, lon: 18.0711, tzHours: 2, method: "mwl", asr: 1 };
var mid = PT.times(Object.assign({}, highLat, { highLat: "middle" }));
var nightMin = 1440 - (mid.maghrib - mid.sunrise);          // minutes between sunset and sunrise
ok(mid.fajr >= mid.sunrise - nightMin / 2 - 1, "middle rule caps Fajr inside the night half");
ok(mid.isha <= mid.maghrib + nightMin / 2 + 1, "middle rule caps Isha inside the night half");
ok(mid.fajr < mid.sunrise && mid.isha > mid.maghrib, "caps never invert the day");

var polarNoAngle = PT.times({ year: 2026, month: 6, day: 21, lat: 69.6492, lon: 18.9553,
                              tzHours: 2, method: "mwl", asr: 1, highLat: "angle", ishaAngle: null });
ok(polarNoAngle.isha === null, "angle rule does not invent an isha when the method has no angle");

var back = H.toGregorian(1448, 5, 27);
ok(back && back.y === 2026 && back.m === 11 && back.d === 7, "hijri roundtrip 1448-05-27");
ok(H.holidayFor({ y: 1448, m: 10, d: 1 }) === "Eid al-Fitr", "holiday 10-1 = Eid al-Fitr");
ok(H.holidayFor({ y: 1448, m: 5, d: 27 }) === null, "no holiday on 5-27");
var nh = H.nextHoliday(2026, 11, 7);
ok(nh && nh.name === "Isra & Mi'raj" && nh.inDays === 59, "next holiday from 2026-11-07 is Isra & Mi'raj in 59d");

// ---------------------------------------------------------------- 4. derived
var t = PT.times({ year: 2026, month: 11, day: 7, lat: 39.2909, lon: -76.6108,
                   tzHours: -5, method: "isna", asr: 1 });
var ni = PT.nightInfo(t, 326);
ok(ni && ni.midnight > t.maghrib && ni.midnight < 1440, "nightInfo midnight between maghrib and midnight");
ok(ni && ni.lastThird > ni.midnight, "nightInfo lastThird after midnight");

var q = PT.qibla(51.5074, -0.1278);
ok(q > 117 && q < 121, "qibla from London ~119deg, got " + q.toFixed(1));
var guessed = C.guess("America/New_York");
ok(guessed.city !== null && guessed.city.id === "new-york", "zone resolves to a starter city");
ok(guessed.exact === false, "a timezone guess is never reported as an exact city");
ok(C.guess("America/New_York").matched === true, "a known zone reports a match");
var unknown = C.guess("Asia/Kathmandu");
ok(unknown.exact === false && unknown.matched === false, "an unknown zone reports no match");

ok(PT.compassPoint(45) === "NE" && PT.compassPoint(0) === "N" && PT.compassPoint(292.5) === "WNW", "compassPoint");

ok(PT.fmt(325, true) === "05:25" && PT.fmt(325, false) === "5:25 AM", "fmt 12h/24h");
ok(PT.fmt(null, true) === "--:--", "fmt null");

// methods are just angle pairs: check the pairs the national authorities use
[["seasia", 20, 18], ["russia", 16, 15], ["isna", 15, 15], ["egypt", 19.5, 17.5]].forEach(function (m) {
    var named = PT.times({ year: 2026, month: 11, day: 7, lat: 3.1517, lon: 101.6942,
                          tzHours: 8, method: m[0], asr: 1 });
    var explicit = PT.times({ year: 2026, month: 11, day: 7, lat: 3.1517, lon: 101.6942,
                              tzHours: 8, method: "mwl", fajrAngle: m[1], ishaAngle: m[2], asr: 1 });
    ok(named && explicit && named.fajr === explicit.fajr && named.isha === explicit.isha,
       m[0] + " is " + m[1] + "/" + m[2]);
});

// high-latitude rules only fill what the angle could not reach
var highLatBase = { year: 2026, month: 6, day: 21, lat: 59.3251, lon: 18.0711,
                    tzHours: 2, method: "mwl", asr: 1 };
var noRule = PT.times(highLatBase);
var withRule = PT.times({ year: 2026, month: 6, day: 21, lat: 59.3251, lon: 18.0711,
                          tzHours: 2, method: "mwl", asr: 1, highLat: "angle" });
ok(noRule.fajr === null && noRule.isha === null, "Stockholm midsummer has no 18deg twilight");
ok(withRule.fajr !== null && withRule.isha !== null, "angle rule fills it");
var foldedRule = PT.times({ year: 2026, month: 6, day: 21, lat: 59.3251, lon: 18.0711,
                            tzHours: 2, method: "mwl", asr: 1, highLat: "ANGLE" });
ok(foldedRule.fajr === withRule.fajr && foldedRule.isha === withRule.isha,
   "a high-latitude rule is case-insensitive");
ok(Math.abs(withRule.fajr - 114) <= 1 && Math.abs(withRule.isha - 1420) <= 1,
   "angle rule matches the reference (01:54 / 23:40), got " + fmt(withRule.fajr) + " / " + fmt(withRule.isha));
var polar = PT.times({ year: 2026, month: 6, day: 21, lat: 69.6492, lon: 18.9553,
                      tzHours: 2, method: "mwl", asr: 1, highLat: "angle" });
ok(polar.maghrib === null && polar.fajr === null, "no sunset means no invented fajr at 69N");

// upcoming holidays: ordered, includes today, and names come from the table
var up = H.upcoming(2026, 11, 8, 6, 0);
ok(up.length === 6, "upcoming returns the requested count, got " + up.length);
var ordered = true;
for (var ui = 1; ui < up.length; ui++)
    if (up[ui].inDays <= up[ui - 1].inDays) ordered = false;
ok(ordered, "upcoming holidays are in date order");
ok(up[0].name === "Isra & Mi'raj" && up[0].inDays === 58, "first holiday after 8 Nov 2026, got " + up[0].name);
var d0 = up[0].date;
var same = H.upcoming(d0.y, d0.m, d0.d, 1, 0)[0];
ok(same.inDays === 0 && same.name === up[0].name, "a holiday that is today reports inDays 0");

// ---------------------------------------------------------------- 4. a tuned masjid
// Ground truth: the Islamic Society of Baltimore's own 2026 prayer calendar
// (isb.org/wp-content/uploads/2026/02/2026-Calendar-for-Review-ISB.pdf).
// A masjid is user data, not shipped data: this is exactly what someone enters
// in the panel — ISNA at the city's coordinates plus the masjid's precaution
// minutes — and every value must land within one minute of their printed table.
// If the offset maths drifts, this fails.
var MASJID = { lat: 39.2909, lon: -76.6108 };
var MASJID_OFFSETS = { fajr: 1, dhuhr: 1, asr: 1, maghrib: 3, isha: 1 };
var ISB_TABLE = [
    { date: [2026, 1, 1],   tz: -5, times: ["6:07", "7:26", "12:11", "2:37", "4:57", "6:15"] },
    { date: [2026, 3, 1],   tz: -5, times: ["5:26", "6:39", "12:20", "3:30", "6:02", "7:14"] },
    { date: [2026, 6, 1],   tz: -4, times: ["4:10", "5:42", "1:05", "5:01", "8:29", "10:00"] },
    { date: [2026, 6, 15],  tz: -4, times: ["4:05", "5:39", "1:08", "5:05", "8:37", "10:10"] },
    { date: [2026, 11, 1],  tz: -5, times: ["5:21", "6:34", "11:51", "2:42", "5:08", "6:21"] },
    { date: [2026, 11, 15], tz: -5, times: ["5:35", "6:50", "11:52", "2:32", "4:55", "6:10"] }
];
ISB_TABLE.forEach(function (row) {
    var label = row.date.join("-");
    var got = PT.times({
        year: row.date[0], month: row.date[1], day: row.date[2],
        lat: MASJID.lat, lon: MASJID.lon, tzHours: row.tz,
        method: "isna", asr: 1, highLat: "none", offsets: MASJID_OFFSETS
    });
    var bad = "";
    for (var i = 0; i < KEYS.length; ++i) {
        var raw = row.times[i].split(":");
        var h = parseInt(raw[0], 10), mm = parseInt(raw[1], 10);
        // dhuhr is 11:xx in winter and 12:xx/1:xx in summer; the rest of the
        // afternoon column is always PM
        var want = (i === 2 ? (h <= 6 ? h + 12 : h) : (i > 2 && h < 12 ? h + 12 : h)) * 60 + mm;
        if (Math.abs(got[KEYS[i]] - want) > 1)
            bad += " " + KEYS[i] + " " + fmt(got[KEYS[i]]) + " vs " + row.times[i];
    }
    ok(bad === "", "a masjid tuned to ISB " + label + " matches their calendar" + bad);
});

// ---------------------------------------------------------------- 5. hardening
// OCR pass: a malformed call and a hostile method name must not poison the day.
ok(PT.times(null) === null, "times(null) returns null instead of throwing");
var proto = PT.times({ year: 2026, month: 11, day: 15, lat: 39.2909, lon: -76.6108,
                       tzHours: -5, method: "constructor", asr: 1 });
var stock = PT.times({ year: 2026, month: 11, day: 15, lat: 39.2909, lon: -76.6108,
                       tzHours: -5, method: "isna", asr: 1 });
ok(proto && proto.fajr === stock.fajr && proto.isha === stock.isha,
   "an Object.prototype method name falls back to ISNA");
ok(C.guess("Etc/Nowhere").city !== null, "an unknown zone still returns a city");


// ---------------------------------------------------------------- 6. calibration
// The user types today's five times; fit() must recover a configuration that
// reproduces the masjid's table, and it must hold across daylight saving.
function hhmm(i) {
    var raw = ISB_TABLE[i].times.join(":").split(":");
    // reuse the same winter/summer reading the section above uses
    var h = parseInt(raw[2], 10), mm = parseInt(raw[3], 10);
    return (h <= 6 ? h + 12 : h) * 60 + mm;
}
var rowIdx = 5;                                   // 2026-11-15, a winter date
var obs = {};
["fajr", "dhuhr", "asr", "maghrib", "isha"].forEach(function (k, i) {
    var idx = [0, 2, 3, 4, 5][i];
    var raw = ISB_TABLE[rowIdx].times[idx].split(":");
    var h = parseInt(raw[0], 10), mm = parseInt(raw[1], 10);
    obs[k] = (idx === 2 ? (h <= 6 ? h + 12 : h) : (idx > 2 && h < 12 ? h + 12 : h)) * 60 + mm;
});
var fit = PT.fit({ year: 2026, month: 11, day: 15, lat: MASJID.lat, lon: MASJID.lon,
                   tzHours: -5, observed: obs });
ok(fit && fit.ok, "fit from one day succeeds");
ok(fit && fit.model === "method", "a masjid on the method's angles keeps them, got " + (fit && fit.model));
ok(fit && fit.residual && fit.residual.fajr === 0 && fit.residual.isha === 0,
   "the fit reproduces the entered day exactly");
// the real test: the same configuration against the whole year, DST included
ISB_TABLE.forEach(function (row) {
    var label = row.date.join("-");
    var f = PT.times({
        year: row.date[0], month: row.date[1], day: row.date[2],
        lat: MASJID.lat, lon: MASJID.lon, tzHours: row.tz,
        method: fit.method, highLat: "none",
        fajrAngle: fit.fajrAngle || null, ishaAngle: fit.ishaAngle || null,
        asr: fit.asr, offsets: fit.offsets
    });
    var bad = "";
    for (var i = 0; i < KEYS.length; ++i) {
        var raw = row.times[i].split(":");
        var h = parseInt(raw[0], 10), mm = parseInt(raw[1], 10);
        var want = (i === 2 ? (h <= 6 ? h + 12 : h) : (i > 2 && h < 12 ? h + 12 : h)) * 60 + mm;
        if (Math.abs(f[KEYS[i]] - want) > 2)
            bad += " " + KEYS[i] + " " + fmt(f[KEYS[i]]) + " vs " + row.times[i];
    }
    ok(bad === "", "one-day fit still holds in " + label + " (DST included)" + bad);
});

// a masjid on different angles than the selected method: solve them
var mwl = PT.times({ year: 2026, month: 11, day: 15, lat: MASJID.lat, lon: MASJID.lon,
                     tzHours: -5, method: "mwl", highLat: "none" });
var fit2 = PT.fit({ year: 2026, month: 11, day: 15, lat: MASJID.lat, lon: MASJID.lon,
                    tzHours: -5, method: "isna",
                    observed: { fajr: mwl.fajr, dhuhr: mwl.dhuhr, asr: mwl.asr,
                                maghrib: mwl.maghrib, isha: mwl.isha } });
ok(fit2 && fit2.ok && fit2.model === "angles", "a different-angle masjid falls back to solving angles");
ok(fit2 && Math.abs(fit2.fajrAngle - 18) < 0.4 && Math.abs(fit2.ishaAngle - 17) < 0.4,
   "solved angles land on the masjid's own 18/17, got " + (fit2 && fit2.fajrAngle) + "/" + (fit2 && fit2.ishaAngle));
var june = PT.times({ year: 2026, month: 6, day: 15, lat: MASJID.lat, lon: MASJID.lon, tzHours: -4,
                      method: fit2.method, highLat: "none",
                      fajrAngle: fit2.fajrAngle, ishaAngle: fit2.ishaAngle,
                      asr: fit2.asr, offsets: fit2.offsets });
var juneWant = PT.times({ year: 2026, month: 6, day: 15, lat: MASJID.lat, lon: MASJID.lon, tzHours: -4,
                          method: "mwl", highLat: "none" });
ok(Math.abs(june.fajr - juneWant.fajr) <= 1 && Math.abs(june.isha - juneWant.isha) <= 1,
   "the solved angles still hold in June, got fajr " + fmt(june.fajr) + " vs " + fmt(juneWant.fajr));

// the fit refuses nonsense instead of moving every prayer by an hour
ok(PT.fit({ year: 2026, month: 11, day: 15, lat: MASJID.lat, lon: MASJID.lon, tzHours: -5,
            observed: { fajr: 500, dhuhr: 300, asr: 400, maghrib: 500, isha: 600 } }).reason === "order",
   "times out of order are refused");
ok(PT.fit({ year: 2026, month: 11, day: 15, lat: MASJID.lat, lon: MASJID.lon, tzHours: -5,
            observed: { fajr: obs.fajr, dhuhr: obs.dhuhr } }).reason === "missing",
   "an incomplete entry is refused");
var shifted = {};
Object.keys(obs).forEach(function (k) { shifted[k] = obs[k] + 60; });
ok(PT.fit({ year: 2026, month: 11, day: 15, lat: MASJID.lat, lon: MASJID.lon, tzHours: -5,
            observed: shifted }).reason === "offset",
   "an hour out is refused, not absorbed as a 60 minute correction");

// parseTime: what a user actually types
[["5:35", 335], ["5:35am", 335], ["5:35 PM", 1055], ["17:35", 1055], ["12:05", 725],   // bare 12:xx is noon, as every masjid table prints it
 ["12:05 pm", 725], ["535p", 1055], ["06:07", 367], ["4:10a", 250],
 ["5:35:00", 335], ["5:35 p.m.", 1055], ["  5:35 pm  ", 1055]].forEach(function (c) {
    ok(PT.parseTime(c[0]) === c[1], "parseTime('" + c[0] + "') = " + PT.parseTime(c[0]) + ", want " + c[1]);
});
["", "25:00", "13:00 pm", "noon", null].forEach(function (badText) {
    ok(PT.parseTime(badText) === null, "parseTime(" + JSON.stringify(badText) + ") is null");
});
ok(PT.parseClock("5:35 PM").explicit === true && PT.parseClock("5:35").explicit === false,
   "only a written AM/PM is explicit");

// a summer timetable printed without PM, the way a masjid sheet actually looks
var summerSheet = { fajr: "4:05", dhuhr: "1:08", asr: "5:05", maghrib: "8:37", isha: "10:10" };
var summerRead = PT.readTimetable(summerSheet);
ok(summerRead.ok && summerRead.observed.dhuhr === 13 * 60 + 8 && summerRead.observed.isha === 22 * 60 + 10,
   "afternoon columns without PM are read as afternoon");
ok(PT.readTimetable({ fajr: "5:35 PM", dhuhr: "12:15", asr: "3:45", maghrib: "5:10", isha: "6:30" }).reason === "order",
   "an explicit PM on Fajr is not silently rewritten");
var summerFit = PT.fit({ year: 2026, month: 6, day: 15, lat: MASJID.lat, lon: MASJID.lon,
                         tzHours: -4, method: "isna", observed: summerSheet });
ok(summerFit && summerFit.ok, "a PM-less summer sheet still fits");

// coordinates: decimal, hemisphere, DMS, and a maps paste
ok(PT.parseCoord("39.2909", "lat") === 39.2909, "plain latitude");
ok(PT.parseCoord("39.2909 N", "lat") === 39.2909, "north latitude");
ok(PT.parseCoord("76.6108 W", "lon") === -76.6108, "west longitude");
ok(PT.parseCoord("39.29 E", "lat") === null, "an east/west mark is not a latitude");
ok(PT.parseCoord("91", "lat") === null && PT.parseCoord("181", "lon") === null, "out-of-range coordinates are rejected");
ok(Math.abs(PT.parseCoord("39°17'27\" N", "lat") - 39.290833) < 0.000001, "DMS latitude");
var pasted = PT.parseCoordPair("(39.2909, -76.6108)");
ok(pasted && pasted.lat === 39.2909 && pasted.lon === -76.6108, "a maps paste splits into lat and lon");
var pastedHemi = PT.parseCoordPair("39.2909 N, 76.6108 W");
ok(pastedHemi && pastedHemi.lat === 39.2909 && pastedHemi.lon === -76.6108, "a hemisphere pair splits");

ok(PT.times({ year: 2026, month: 11, day: 7, lat: 91, lon: 0, tzHours: 0, method: "isna" }) === null,
   "latitude 91 produces no times");
ok(PT.times({ year: 2026, month: 2, day: 31, lat: 39, lon: -76, tzHours: -5, method: "isna" }) === null,
   "31 February produces no times");

// angle fits must residual-check the method that gets saved, not the one that was selected
var dubaiFit = PT.fit({ year: 2026, month: 11, day: 15, lat: MASJID.lat, lon: MASJID.lon,
                        tzHours: -5, method: "dubai",
                        observed: { fajr: mwl.fajr, dhuhr: mwl.dhuhr, asr: mwl.asr,
                                    maghrib: mwl.maghrib, isha: mwl.isha } });
ok(dubaiFit && dubaiFit.ok, "fitting MWL times while Dubai is selected still succeeds");
var dubaiWorst = 0;
["fajr", "dhuhr", "asr", "maghrib", "isha"].forEach(function (k) {
    if (dubaiFit && dubaiFit.residual && Math.abs(dubaiFit.residual[k]) > dubaiWorst)
        dubaiWorst = Math.abs(dubaiFit.residual[k]);
});
ok(dubaiWorst === 0, "the reported residual matches the saved configuration, worst " + dubaiWorst);
var dubaiAgain = dubaiFit && PT.times({
    year: 2026, month: 11, day: 15, lat: MASJID.lat, lon: MASJID.lon, tzHours: -5,
    method: dubaiFit.method, highLat: "none",
    fajrAngle: dubaiFit.fajrAngle || null, ishaAngle: dubaiFit.ishaAngle || null,
    ishaInterval: dubaiFit.ishaInterval || undefined,
    asr: dubaiFit.asr, offsets: dubaiFit.offsets
});
ok(dubaiAgain && dubaiAgain.fajr === mwl.fajr && dubaiAgain.isha === mwl.isha,
   "the saved Dubai-selected fit reproduces the entered times");

var manifest = require("../manifest.json");
function setting(key) {
    var list = manifest.metadata.settings;
    for (var i = 0; i < list.length; i++) if (list[i].key === key) return list[i];
    return null;
}
var manifestCities = setting("city").options.map(function (o) { return o.value; })
    .filter(function (v) { return v !== "auto" && v !== "custom"; });
ok(manifestCities.join(",") === C.ids().join(","), "manifest cities stay in lockstep with lib/cities.js");
var manifestMethods = setting("method").options.map(function (o) { return o.value; })
    .filter(function (v) { return v !== "auto"; });
ok(manifestMethods.join(",") === Object.keys(PT.METHODS).join(","),
   "manifest methods stay in lockstep with the engine");

// ---------------------------------------------------------------- 7. input edges
ok(PT.parseTime("5.35") === 335 && PT.parseTime("5:35 pm.") === 1055, "dot clocks and a trailing period");
ok(PT.parseTime("24:00") === 1440 && PT.parseTime("24:01") === null && PT.parseTime("24:00 pm") === null,
   "24:00 is the end of the day, and nothing past it");
var midnight = PT.readTimetable({ fajr: "5:30", dhuhr: "12:15", asr: "3:30", maghrib: "5:10", isha: "12:20 AM" });
ok(midnight.ok && midnight.observed.isha === 1440 + 20 && midnight.observed.asr === 15 * 60 + 30,
   "12:20 AM stays after Maghrib, got " + (midnight.observed && midnight.observed.isha));
ok(PT.readTimetable({ fajr: "  ", dhuhr: "12:00", asr: "3:00", maghrib: "6:00", isha: "7:00" }).reason === "missing",
   "a blank prayer is missing, not zero");
var equator = PT.times({ year: 2026, month: 3, day: 20, lat: 0, lon: 0, tzHours: 0, method: "MWL", asr: 1 });
ok(equator && equator.fajr < equator.dhuhr && equator.dhuhr < equator.maghrib && equator.maghrib < equator.isha,
   "the equator on a mixed-case method still runs in order");
ok(PT.times({ year: 2024, month: 2, day: 29, lat: 21.42, lon: 39.83, tzHours: 3, method: "isna" }) !== null,
   "29 February 2024 is a real day");
ok(PT.times({ year: 2023, month: 2, day: 29, lat: 21.42, lon: 39.83, tzHours: 3, method: "isna" }) === null,
   "29 February 2023 is rejected");
ok(PT.times({ year: 1900, month: 2, day: 29, lat: 21.42, lon: 39.83, tzHours: 3, method: "isna" }) === null,
   "1900 is not a leap year");
ok(PT.times({ year: 2000, month: 2, day: 29, lat: 21.42, lon: 39.83, tzHours: 3, method: "isna" }) !== null,
   "2000 is a leap year");
var pole = PT.times({ year: 2026, month: 6, day: 21, lat: 90, lon: 0, tzHours: 0, method: "isna", asr: 1 });
ok(pole === null || pole.dhuhr === null || typeof pole.dhuhr === "number", "the pole does not throw");
ok(PT.parseCoord("90", "lat") === 90 && PT.parseCoord("-180", "lon") === -180, "the coordinate limits are included");
ok(PT.parseCoord("90.0001", "lat") === null && PT.parseCoord("-180.0001", "lon") === null, "just past the limits is rejected");
var words = PT.parseCoordPair("39.2909 N 76.6108 W");
ok(words && words.lat === 39.2909 && words.lon === -76.6108, "a hemisphere pair without a comma");
ok(PT.parseCoordPair("39.29") === null && PT.parseCoordPair("") === null, "a single coordinate is not a pair");
// ISB's own sheet for 13 Dec 2026. The Baltimore preset is a few minutes
// earlier; the fit, and the anchor for that day, must print the sheet.
var isbSheet = { fajr: "5:59", dhuhr: "12:02", asr: "2:27 PM", maghrib: "4:47 PM", isha: "6:05 PM" };
var isbRead = PT.readTimetable(isbSheet);
var isbFit = PT.fit({ year: 2026, month: 12, day: 13, lat: 39.2909, lon: -76.6108, tzHours: -5,
                      method: "isna", observed: isbSheet });
ok(isbFit && isbFit.ok && isbFit.offsets.fajr === 2 && isbFit.offsets.maghrib === 3,
   "ISB 13 Dec resolves to fajr +2 and maghrib +3");
var isbAgain = PT.times({ year: 2026, month: 12, day: 13, lat: 39.2909, lon: -76.6108, tzHours: -5,
                          method: isbFit.method, asr: isbFit.asr, highLat: "none", offsets: isbFit.offsets });
var isbAnchor = { y: 2026, m: 12, d: 13, fajr: isbRead.observed.fajr, dhuhr: isbRead.observed.dhuhr,
                  asr: isbRead.observed.asr, maghrib: isbRead.observed.maghrib, isha: isbRead.observed.isha };
var isbShown = PT.withAnchor(isbAgain, isbAnchor, 2026, 12, 13);
ok(isbShown.fajr === isbRead.observed.fajr && isbShown.dhuhr === isbRead.observed.dhuhr
   && isbShown.asr === isbRead.observed.asr && isbShown.maghrib === isbRead.observed.maghrib
   && isbShown.isha === isbRead.observed.isha,
   "the day the sheet was typed is shown exactly");
ok(PT.withAnchor(isbAgain, isbAnchor, 2026, 12, 14).fajr === isbAgain.fajr,
   "the anchor does not rewrite the next day");

// Daylight saving moves the wall clock by an hour and leaves the precaution
// minutes alone. Offsets are the ones solved from ISB's 13 Dec sheet.
function localNoonOffset(y, m, d) {
    return -new Date(y, m - 1, d, 12).getTimezoneOffset() / 60;
}
function isbDhuhr(y, m, d) {
    return PT.times({
        year: y, month: m, day: d, lat: 39.2909, lon: -76.6108,
        tzHours: localNoonOffset(y, m, d), method: "isna", asr: 1, highLat: "none",
        offsets: isbFit.offsets
    }).dhuhr;
}
ok(isbDhuhr(2026, 3, 8) - isbDhuhr(2026, 3, 7) === 60,
   "spring forward moves Dhuhr by one hour, got " + (isbDhuhr(2026, 3, 8) - isbDhuhr(2026, 3, 7)));
ok(isbDhuhr(2026, 10, 31) - isbDhuhr(2026, 11, 1) === 60,
   "fall back moves Dhuhr by one hour, got " + (isbDhuhr(2026, 10, 31) - isbDhuhr(2026, 11, 1)));
ok(Math.abs(isbDhuhr(2026, 11, 2) - isbDhuhr(2026, 11, 1)) <= 2,
   "the day after fall back only drifts with the sun");

ok(PT.fit({ year: 2026, month: 11, day: 15, lat: 91, lon: 0, tzHours: -5,
            observed: { fajr: "5:30", dhuhr: "12:00", asr: "3:00", maghrib: "5:00", isha: "6:30" } }).reason === "nosolve",
   "a fit at latitude 91 cannot invent a day");

// ---------------------------------------------------------------- report
console.log(messages.join("\n") || "all checks passed");
console.log((pass + fail) + " checks, " + pass + " pass, " + fail + " fail");
process.exit(fail === 0 ? 0 : 1);
