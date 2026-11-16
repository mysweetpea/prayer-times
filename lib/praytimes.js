// lib/praytimes.js — solar prayer-time engine.
// ES5, no dependencies, no Qt/DOM. Runs inside QML (`import "lib/praytimes.js" as PT`)
// and in node (`require("./lib/praytimes.js")`).
//
// All output values are MINUTES FROM LOCAL MIDNIGHT, or null when the sun never
// reaches the required depression angle (polar latitudes).
//
// Algorithm: PrayTimes.org (Hamid Zarrabi-Zadeh), verified minute-exact against
// the AlAdhan reference for 7 calculation methods across 3 cities, plus a DST
// boundary day and two polar cases.

var DEG = Math.PI / 180;

var METHODS = {
    mwl:       { fajr: 18.0, isha: 17.0 },
    isna:      { fajr: 15.0, isha: 15.0 },
    egypt:     { fajr: 19.5, isha: 17.5 },
    karachi:   { fajr: 18.0, isha: 18.0 },
    ummalqura: { fajr: 18.5, isha: null, ishaInterval: 90, ramadanInterval: 120 },
    // Regional authorities apply their own few-minute tuning on top of the angles;
    // these reproduce AlAdhan's published times for these two methods exactly.
    dubai:     { fajr: 18.2, isha: 18.2, tune: { dhuhr: 3, maghrib: 3 } },
    diyanet:   { fajr: 18.0, isha: 17.0, tune: { sunrise: -7, dhuhr: 5, asr: 5, maghrib: 7 } },
    // Kemenag (Indonesia), JAKIM (Malaysia) and MUIS (Singapore) all use 20/18;
    // checked minute-exact against AlAdhan methods 20, 17 and 11.
    seasia:    { fajr: 20.0, isha: 18.0 },
    // AlAdhan method 14.
    russia:    { fajr: 16.0, isha: 15.0 }
};

function julianDay(y, m, d) {
    if (m <= 2) { y -= 1; m += 12; }
    var a = Math.floor(y / 100);
    var b = 2 - a + Math.floor(a / 4);
    return Math.floor(365.25 * (y + 4716)) + Math.floor(30.6001 * (m + 1)) + d + b - 1524.5;
}

// Sun declination (degrees) and equation of time (hours) for a Julian day.
function sunPosition(jd) {
    var D = jd - 2451545.0;
    var g = (357.529 + 0.98560028 * D) % 360;
    var q = (280.459 + 0.98564736 * D) % 360;
    var L = (q + 1.915 * Math.sin(g * DEG) + 0.020 * Math.sin(2 * g * DEG)) % 360;
    var e = 23.439 - 0.00000036 * D;
    var ra = Math.atan2(Math.cos(e * DEG) * Math.sin(L * DEG), Math.cos(L * DEG)) / DEG / 15;
    var decl = Math.asin(Math.sin(e * DEG) * Math.sin(L * DEG)) / DEG;
    // q wraps at 360 and right ascension wraps at its own zero, a day apart around
    // the March equinox: for two days a year the raw difference is out by 24 hours
    // and every time lands a day off. Fold it into the real -12..12 hour range.
    var eqt = q / 15 - ((ra + 24) % 24);
    eqt = ((eqt + 12) % 24 + 24) % 24 - 12;
    return { decl: decl, eqt: eqt };
}

// Hours from solar noon to the given depression angle. null when unsolvable.
function angleHour(angle, lat, decl) {
    var x = (-Math.sin(angle * DEG) - Math.sin(decl * DEG) * Math.sin(lat * DEG)) /
            (Math.cos(decl * DEG) * Math.cos(lat * DEG));
    if (x > 1 || x < -1) return null;
    return Math.acos(x) / DEG / 15;
}

function asrHour(factor, lat, decl) {
    var alt = Math.atan(1 / (factor + Math.tan(Math.abs(lat - decl) * DEG))) / DEG;
    var x = (Math.sin(alt * DEG) - Math.sin(decl * DEG) * Math.sin(lat * DEG)) /
            (Math.cos(decl * DEG) * Math.cos(lat * DEG));
    if (x > 1 || x < -1) return null;
    return Math.acos(x) / DEG / 15;
}

function toMinutes(hoursLocal) {
    if (hoursLocal === null || isNaN(hoursLocal)) return null;
    return Math.round(hoursLocal * 60);
}

// opts: { year, month(1-12), day, lat, lon, tzHours, method, asr(1|2),
//         highLat("none"|"middle"|"seventh"|"angle"), offsets{fajr..isha}, fajrAngle, ishaAngle }
function times(opts) {
    if (!opts || typeof opts !== "object") return null;
    var y = opts.year, m = opts.month, d = opts.day;
    var lat = opts.lat, lon = opts.lon;
    var tz = Number(opts.tzHours);
    if (!isFinite(tz)) tz = 0;
    if (typeof lat !== "number" || typeof lon !== "number" || isNaN(lat) || isNaN(lon)) return null;

    // an unknown method falls back to ISNA, but only for strings that are not
    // Object.prototype members ("constructor" would otherwise hand back garbage)
    var base = (typeof opts.method === "string"
                && Object.prototype.hasOwnProperty.call(METHODS, opts.method))
        ? METHODS[opts.method] : METHODS.isna;
    var fajrAngle = (opts.fajrAngle === undefined || opts.fajrAngle === null) ? base.fajr : Number(opts.fajrAngle);
    var ishaAngle  = (opts.ishaAngle === undefined || opts.ishaAngle === null) ? base.isha : Number(opts.ishaAngle);
    // a masjid may hold Isha at a fixed interval instead of an angle
    var ishaInterval = (opts.ishaInterval === undefined || opts.ishaInterval === null)
        ? (base.ishaInterval || 0) : Number(opts.ishaInterval);
    var asrFactor = opts.asr === 2 ? 2 : 1;

    // Julian day at 0h UTC (the solver works in UTC hours from there) and at local
    // midnight, which is where the first guess samples the sun.
    var jdUtc = julianDay(y, m, d);
    var jd = jdUtc - lon / (15 * 24);
    var sun = sunPosition(jd);

    // Solve the whole day from one sun position.
    function solve(at) {
        var noon = 12 - at.eqt - lon / 15;          // hours UTC at solar noon
        var riseSet = angleHour(0.833, lat, at.decl);
        var asr = asrHour(asrFactor, lat, at.decl);
        var fajrH = fajrAngle === null ? null : angleHour(fajrAngle, lat, at.decl);
        var ishaH = ishaAngle === null ? null : angleHour(ishaAngle, lat, at.decl);
        return {
            fajr:    fajrH === null ? null : noon - fajrH,
            sunrise: riseSet === null ? null : noon - riseSet,
            dhuhr:   noon,
            asr:     asr === null ? null : noon + asr,
            maghrib: riseSet === null ? null : noon + riseSet,
            isha:    ishaInterval ? null : (ishaH === null ? null : noon + ishaH)
        };
    }

    // One sample per day is what PrayTimes does, and it is up to two minutes late
    // on the horizon events: by the time the sun reaches the angle the declination
    // has already moved. Re-solve each event with the sun where it actually is.
    var first = solve(sun);
    var out = {};
    for (var key in first) {
        var guess = first[key];
        out[key] = null;
        if (guess === null || guess === undefined)
            continue;
        var exact = solve(sunPosition(jdUtc + guess / 24));
        out[key] = exact[key] === null ? guess : exact[key];
    }

    // Interval-based Isha (Umm al-Qura): 90 minutes after Maghrib, 120 in Ramadan.
    if (ishaInterval && out.maghrib !== null) {
        var interval = opts.ramadan && base.ramadanInterval ? base.ramadanInterval : ishaInterval;
        out.isha = out.maghrib + interval / 60;
    }

    // High-latitude rules: replace a missing angle AND pull back a solvable one that
    // falls outside the night portion the rule allows (adhan-js does the same).
    var rule = opts.highLat || "none";
    if (rule !== "none" && out.sunrise !== null && out.maghrib !== null) {
        var night = 24 - (out.maghrib - out.sunrise);   // hours between sunset and next sunrise
        var fajrPart = rule === "middle" ? night / 2 : rule === "seventh" ? night / 7
                     : rule === "angle" && typeof fajrAngle === "number" ? night * (fajrAngle / 60) : null;
        if (fajrPart !== null && (out.fajr === null || out.fajr < out.sunrise - fajrPart))
            out.fajr = out.sunrise - fajrPart;
        var ishaPart = rule === "middle" ? night / 2 : rule === "seventh" ? night / 7
                     : rule === "angle" && typeof ishaAngle === "number" ? night * (ishaAngle / 60) : null;
        if (!ishaInterval && ishaPart !== null && (out.isha === null || out.isha > out.maghrib + ishaPart))
            out.isha = out.maghrib + ishaPart;
    }

    var off = opts.offsets || {};
    var tune = base.tune || {};
    var res = {};
    for (var k in out) {
        if (out[k] === null) { res[k] = null; continue; }
        res[k] = toMinutes(out[k] + tz + ((Number(tune[k]) || 0) + (Number(off[k]) || 0)) / 60);
    }
    return res;
}

// Islamic midnight and the last third of the night, in minutes from local midnight.
// night = Maghrib -> next Fajr. Uses tomorrow's fajr when given, else today's.
function nightInfo(today, tomorrowFajr) {
    if (!today || typeof today.maghrib !== "number" || !isFinite(today.maghrib)) return null;
    var fajr = tomorrowFajr;
    if (typeof fajr !== "number" || !isFinite(fajr)) fajr = today.fajr;
    if (typeof fajr !== "number" || !isFinite(fajr)) return null;
    var night = (fajr <= today.maghrib ? fajr + 1440 : fajr) - today.maghrib;
    return {
        midnight: today.maghrib + Math.round(night / 2),
        lastThird: today.maghrib + Math.round(night * 2 / 3),
        nightMinutes: night
    };
}

// Initial great-circle bearing to the Kaaba, degrees from true north.
function qibla(lat, lon) {
    var kLat = 21.4225, kLon = 39.8262;
    var dLon = (kLon - lon) * DEG;
    var y = Math.sin(dLon);
    var x = Math.cos(lat * DEG) * Math.tan(kLat * DEG) - Math.sin(lat * DEG) * Math.cos(dLon);
    var b = Math.atan2(y, x) / DEG;
    return (b + 360) % 360;
}

function compassPoint(deg) {
    var pts = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
               "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"];
    return pts[Math.round(((deg % 360) + 360) % 360 / 22.5) % 16];
}

// 12h / 24h formatting of a minutes-from-midnight value.
function fmt(mins, clock24, compact) {
    if (typeof mins !== "number" || !isFinite(mins)) return "--:--";
    var m = ((Math.round(mins) % 1440) + 1440) % 1440;
    var h = Math.floor(m / 60), mm = m % 60;
    if (clock24) return (h < 10 ? "0" : "") + h + ":" + (mm < 10 ? "0" : "") + mm;
    var ap = h < 12 ? "AM" : "PM";
    var h12 = h % 12; if (h12 === 0) h12 = 12;
    var suffix = compact ? (h < 12 ? "a" : "p") : " " + ap;
    return h12 + ":" + (mm < 10 ? "0" : "") + mm + suffix;
}


// ---- calibration -------------------------------------------------------------
// A masjid's table is not a calculation method; it is their own printed answer.
// The user types today's five times and we solve the two angles and the minute
// corrections that reproduce it. Angles are geometry, so the fit is the same in
// January and July: daylight saving changes the clock, never the sun.

// "5:35", "5:35 am", "05:35", "17:35", "535p" -> minutes from midnight, or null
function parseTime(text) {
    if (text === null || text === undefined) return null;
    var m = String(text).toLowerCase().trim().match(/^(\d{1,2})[:.]?(\d{2})?\s*([ap])?\.?m?\.?$/);
    if (!m) return null;
    var h = parseInt(m[1], 10);
    var mi = m[2] === undefined ? 0 : parseInt(m[2], 10);
    if (mi > 59) return null;
    var p = m[3];
    if (p) {
        if (h > 12) return null;
        if (h === 12) h = 0;
        if (p === "p") h += 12;
    }
    return h > 23 ? null : h * 60 + mi;
}

// Solve the configuration that makes times() reproduce `observed` on one date.
// Returns { ok:false, reason } or { ok:true, ... } with the fit and its residual.
//
// Two models, because one day cannot tell a 0.2 degree angle apart from a one
// minute ihtiyat. Preferred: the method's own angles plus whole ihtiyat minutes
// (that is how masjids publish, and it holds in every season). Only when the
// table disagrees with the method by more than a few minutes do we solve the
// angles themselves, which is what a masjid on different angles needs.
function fit(opts) {
    var o = opts && opts.observed;
    if (!o) return { ok: false, reason: "missing" };
    var seq = ["fajr", "dhuhr", "asr", "maghrib", "isha"];
    for (var i = 0; i < seq.length; ++i) {
        var v = o[seq[i]];
        if (typeof v !== "number" || isNaN(v)) return { ok: false, reason: "missing" };
        if (i > 0 && v <= o[seq[i - 1]]) return { ok: false, reason: "order" };
    }
    var base = {
        year: opts.year, month: opts.month, day: opts.day,
        lat: opts.lat, lon: opts.lon,
        tzHours: opts.tzHours === undefined ? 0 : opts.tzHours,
        method: (typeof opts.method === "string" && Object.prototype.hasOwnProperty.call(METHODS, opts.method))
            ? opts.method : "isna",
        highLat: "none"
    };
    function at(fajrAngle, ishaAngle, asr, method) {
        var o2 = {};
        for (var k in base) o2[k] = base[k];
        if (method) o2.method = method;
        if (fajrAngle !== undefined) o2.fajrAngle = fajrAngle;
        if (ishaAngle !== undefined) o2.ishaAngle = ishaAngle;
        o2.asr = asr;
        return times(o2);
    }
    var plain = at(undefined, undefined, 1);
    if (!plain || plain.dhuhr === null) return { ok: false, reason: "nosolve" };
    // asr is a shadow ratio, not an angle: 1 (standard) or 2 (hanafi)
    var asr = 1;
    var hanafi = at(undefined, undefined, 2);
    if (hanafi && hanafi.asr !== null && Math.abs(o.asr - hanafi.asr) < Math.abs(o.asr - plain.asr))
        asr = 2;
    var method = at(undefined, undefined, asr);

    function deltas(model) {
        var d = {};
        for (var k = 0; k < seq.length; ++k) {
            if (model[seq[k]] === null || model[seq[k]] === undefined) return null;
            d[seq[k]] = Math.round(o[seq[k]] - model[seq[k]]);
        }
        return d;
    }
    function verify(fajrAngle, ishaAngle, ishaInterval, offsets) {
        var check = times({
            year: base.year, month: base.month, day: base.day, lat: base.lat, lon: base.lon,
            tzHours: base.tzHours, method: base.method, highLat: "none",
            fajrAngle: fajrAngle, ishaAngle: ishaAngle,
            ishaInterval: ishaInterval || undefined, asr: asr, offsets: offsets
        });
        var residual = {};
        for (var r = 0; r < seq.length; ++r) {
            var key = seq[r];
            residual[key] = (check && check[key] !== null && check[key] !== undefined)
                ? Math.round(check[key] - o[key]) : null;
        }
        return residual;
    }

    var simple = deltas(method);
    if (simple) {
        var maxDelta = 0;
        for (var m1 = 0; m1 < seq.length; ++m1)
            maxDelta = Math.max(maxDelta, Math.abs(simple[seq[m1]]));
        if (maxDelta <= 5) {
            var offA = {
                fajr: simple.fajr, sunrise: 0, dhuhr: simple.dhuhr, asr: simple.asr,
                maghrib: simple.maghrib, isha: simple.isha
            };
            return {
                ok: true, model: "method", method: base.method,
                fajrAngle: 0, ishaAngle: 0, ishaInterval: 0, asr: asr,
                offsets: offA, residual: verify(null, null, 0, offA)
            };
        }
    }

    // monotonic bisection: a larger fajr angle is earlier, a larger isha angle later
    function solveAngle(key) {
        var lo = 8, hi = 25, best = null, bestErr = 99;
        for (var it = 0; it < 60; ++it) {
            var mid = (lo + hi) / 2;
            var t = key === "fajr" ? at(mid, 15, asr, "isna").fajr : at(15, mid, asr, "isna").isha;
            // a null sample means the angle is too deep for this date: walk
            // toward the solvable side so the interval fallback can still run
            if (t === null || t === undefined) { hi = mid; continue; }
            var err = Math.abs(t - o[key]);
            if (err < bestErr) { bestErr = err; best = mid; }
            if (err === 0) break;
            var later = t > o[key];
            if (key === "fajr") { if (later) lo = mid; else hi = mid; }
            else { if (later) hi = mid; else lo = mid; }
        }
        return best === null ? null : Math.round(best * 100) / 100;
    }
    // 0 in the result means "keep the method's angle": times() treats an explicit
    // number as real, so the caller maps 0 to null before feeding it back
    var fajrAngle = solveAngle("fajr");
    var ishaAngle = solveAngle("isha");
    if (fajrAngle === null || ishaAngle === null) return { ok: false, reason: "nosolve" };

    var solved = at(fajrAngle, ishaAngle, asr, "isna");
    // a masjid that holds Isha a fixed number of minutes after Maghrib has no
    // angle: the solved one matches today and drifts by twenty minutes by June
    var ishaInterval = 0;
    if (solved.isha === null || Math.abs(solved.isha - o.isha) > 3)
        ishaInterval = Math.max(0, Math.round(o.isha - o.maghrib));
    if (ishaInterval > 180) return { ok: false, reason: "offset" };

    var d2 = deltas(solved);
    if (!d2) return { ok: false, reason: "nosolve" };
    var offB = {
        fajr: 0, sunrise: 0, dhuhr: d2.dhuhr, asr: d2.asr,
        maghrib: d2.maghrib, isha: ishaInterval ? 0 : d2.isha
    };
    for (var j = 0; j < seq.length; ++j) {
        if (Math.abs(offB[seq[j]]) > 30) return { ok: false, reason: "offset" };
    }
    return {
        ok: true, model: "angles", method: "isna",
        fajrAngle: fajrAngle, ishaAngle: ishaInterval ? 0 : ishaAngle, ishaInterval: ishaInterval,
        asr: asr, offsets: offB,
        residual: verify(fajrAngle, ishaInterval ? null : ishaAngle, ishaInterval, offB)
    };
}

if (typeof module !== "undefined" && module.exports) {
    module.exports = {
        METHODS: METHODS,
        times: times,
        nightInfo: nightInfo,
        qibla: qibla,
        compassPoint: compassPoint,
        fmt: fmt,
        parseTime: parseTime,
        fit: fit,
        julianDay: julianDay,
        sunPosition: sunPosition
    };
}
