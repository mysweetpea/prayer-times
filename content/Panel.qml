pragma ComponentBehavior: Bound

import QtQuick
import Ryoku.PluginKit
import Ryoku.PluginKit.Singletons
import "../lib/praytimes.js" as PT

// The panel is a timetable board, not a dashboard: one band for the prayer you
// are waiting on, one horizontal rail for the whole day, then the tables. The
// gear in the header opens settings, because the host's own settings renderer
// lives two clicks away in Ryoku Hub and nobody finds it from the bar.
Item {
    id: root

    property var pluginApi
    property string density: "full"
    property real s: 1
    property real widthBudget: 380
    property bool active: false
    property string tab: "today"            // today | week | month | holidays
    property bool settingsOpen: false
    property string picker: ""              // "" | city | method | custom
    // the five times the user reads off their masjid's timetable, held until
    // they press Match so a half-typed row never writes anything
    property var calTimes: ({ fajr: "", dhuhr: "", asr: "", maghrib: "", isha: "" })
    // typed, not yet written: blurring a field must not cost a settings write,
    // because every write makes the host re-derive the bar and drop the panel
    property string formName: ""
    property string formLat: ""
    property string formLon: ""
    property var pending: ({})        // settings staged, not yet written
    property var pendingMasjid: null  // the active masjid's staged copy
    property string calMsg: ""
    property bool calGood: false
    property string cityFilter: ""
    property string coordMsg: ""
    // the host can hand the panel an api whose service is still reloading (any
    // settings write rebuilds the entry); a flash of "unavailable" over a live
    // board is worse than saying nothing for a second
    property bool serviceSettled: false
    Timer {
        interval: 1200
        running: true
        onTriggered: root.serviceSettled = true
    }

    // every dimension the panel draws comes from here, so the week, month and
    // settings blocks cannot drift apart from each other
    readonly property QtObject m: QtObject {
        readonly property real s: root.s
        readonly property real pad: 14 * s
        readonly property real gap: 10 * s
        readonly property real rowH: 21 * s
        readonly property real headH: 16 * s
        readonly property real dayCol: 46 * s
        readonly property real heroH: 72 * s
        readonly property real stripH: 44 * s
        readonly property real ctrlH: 20 * s
        readonly property int visibleMonthRows: 13
        readonly property int glide: 420
        readonly property int fade: 220
        readonly property real passed: 0.65
    }

    readonly property var tabs: [
        { value: "today", label: "Today" },
        { value: "week", label: "Week" },
        { value: "month", label: "Month" },
        { value: "holidays", label: "Holidays" }
    ]

    readonly property var service: (pluginApi && pluginApi.mainInstance) ? pluginApi.mainInstance : null
    readonly property var st: (pluginApi && pluginApi.pluginSettings) ? pluginApi.pluginSettings : ({})
    readonly property bool ready: service !== null && service.hasTimes
    readonly property int todayIndex: service ? service.todayIndex : 0
    readonly property bool board: root.tab === "today" && !root.settingsOpen && root.ready

    // the panel is the only view that needs seconds: while it is open the service
    // ticks once a second instead of once a minute
    onActiveChanged: if (service) service.panelOpen = active
    // the service can finish loading after the host has already opened the panel
    onServiceChanged: if (service) service.panelOpen = root.active
    Component.onDestruction: if (service) service.panelOpen = false
    Component.onCompleted: {
        if (!root.service)
            return;
        root.settingsOpen = root.service.uiSettingsOpen;
        root.picker = root.service.uiPicker;
        if (root.service.uiTab !== "")
            root.tab = root.service.uiTab;
        if (root.picker === "custom")
            root.loadForm();
    }

    // Nothing is written while this panel is open. A settings write makes the
    // host re-derive the bar and tear down the slot the panel is bound to, which
    // is what made the panel vanish mid-setup. Everything is staged here and
    // written after the panel has closed.
    function val(key, dflt) {
        return (root.pending[key] !== undefined) ? root.pending[key] : root.sVal(key, dflt);
    }
    function stage(key, value) {
        var p = {};
        for (var k in root.pending) p[k] = root.pending[k];
        p[key] = value;
        root.pending = p;
    }
    // the panel's view survives a reopen
    function syncUi() {
        if (!root.service)
            return;
        root.service.uiSettingsOpen = root.settingsOpen;
        root.service.uiPicker = root.picker;
        root.service.uiTab = root.tab;
    }
    onSettingsOpenChanged: root.syncUi()
    onPickerChanged: {
        root.syncUi();
        if (root.picker !== "city")
            root.cityFilter = "";
        if (root.picker === "custom")
            root.loadForm();
    }
    onTabChanged: root.syncUi()

    implicitWidth: root.widthBudget
    // NOTE: never read `unavailable` here — it is declared at the end of the file,
    // so a binding that touches it while the panel is still constructing throws
    // once and then stays stuck at its first value (the whole panel collapses).
    implicitHeight: root.m.pad * 2 + (root.service !== null ? col.implicitHeight : 20)
    Behavior on implicitHeight { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

    function sVal(key, dflt) {
        var v = st[key];
        return (v === undefined || v === "" || v === null) ? dflt : v;
    }
    // every control goes through stage(); commitPending() does the writing
    function clone(o) {
        return JSON.parse(JSON.stringify(o));
    }
    // a stored 0 is a real coordinate; only a missing value is empty
    function coordText(v) {
        return (v === undefined || v === null) ? "" : String(v);
    }
    function activeMasjid() {
        return root.service ? root.service.activeMasjid : null;
    }
    function offsetSetting(key) {
        return "offset" + key.charAt(0).toUpperCase() + key.slice(1);
    }
    // the masjid the open settings are actually editing. Switching to a preset
    // or to "New masjid" must not keep writing the one that was saved before.
    function selectedMasjid() {
        var id = String(root.val("city", "auto"));
        if (id.indexOf("masjid:") !== 0)
            return null;
        var masjidId = id.substring(7);
        if (root.pendingMasjid && String(root.pendingMasjid.id) === masjidId)
            return root.pendingMasjid;
        return root.service ? root.service.masjidById(id) : null;
    }
    // the steppers edit whichever layer is live: a saved masjid's own
    // corrections, or the flat settings for everyone else
    function offsetValue(key) {
        var m = root.selectedMasjid();
        if (m && m.offsets && m.offsets[key] !== undefined && m.offsets[key] !== null)
            return Number(m.offsets[key]);
        if (m)
            return 0;
        return Number(root.val(root.offsetSetting(key), 0));
    }
    // the ±30 range matches the service's bounded(); keep the two in step
    function bumpOffset(key, delta) {
        var span = PT.LIMITS.offsetMinutes;
        var v = Math.max(-span, Math.min(span, root.offsetValue(key) + delta));
        var m = root.selectedMasjid();
        if (m) {
            var copy = root.clone(m);
            var offs = {};
            offs.fajr = Number(m.offsets && m.offsets.fajr) || 0;
            offs.sunrise = Number(m.offsets && m.offsets.sunrise) || 0;
            offs.dhuhr = Number(m.offsets && m.offsets.dhuhr) || 0;
            offs.asr = Number(m.offsets && m.offsets.asr) || 0;
            offs.maghrib = Number(m.offsets && m.offsets.maghrib) || 0;
            offs.isha = Number(m.offsets && m.offsets.isha) || 0;
            offs[key] = v;
            copy.offsets = offs;
            root.pendingMasjid = copy;
            return;
        }
        root.stage(root.offsetSetting(key), v);
    }
    // the form opens on whatever is live and then edits only its own copy
    function loadForm() {
        var m = root.selectedMasjid();
        root.formName = m ? String(m.name || "") : String(root.val("placeName", ""));
        root.formLat = m ? root.coordText(m.lat) : String(root.val("latitude", ""));
        root.formLon = m ? root.coordText(m.lon) : String(root.val("longitude", ""));
    }
    // written by Done (or by Match times), never on blur
    function commitForm() {
        var name = String(root.formName).trim();
        var latText = String(root.formLat).trim();
        var lonText = String(root.formLon).trim();
        var lat = latText === "" ? "" : PT.parseCoord(latText, "lat");
        var lon = lonText === "" ? "" : PT.parseCoord(lonText, "lon");
        var latStored = lat === null || lat === "" ? "" : String(lat);
        var lonStored = lon === null || lon === "" ? "" : String(lon);
        var m = root.selectedMasjid();
        if (m) {
            if (String(m.name || "") === name && root.coordText(m.lat) === latStored && root.coordText(m.lon) === lonStored)
                return;
            var copy = root.clone(m);
            copy.name = name === "" ? "My masjid" : name;
            copy.lat = latStored;
            copy.lon = lonStored;
            root.pendingMasjid = copy;
            return;
        }
        root.stage("placeName", name);
        root.stage("latitude", latStored);
        root.stage("longitude", lonStored);
    }
    function calSet(key, text) {
        if (root.calTimes[key] === text)
            return;
        var c = {};
        for (var k in root.calTimes) c[k] = root.calTimes[k];
        c[key] = text;
        root.calTimes = c;
    }
    // read their timetable once; the engine solves what reproduces it all year
    function freshMasjidId(name) {
        var base = String(name || "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");
        if (base === "")
            base = "masjid";
        var taken = {};
        var list = root.service ? root.service.masjidList : [];
        for (var i = 0; i < list.length; ++i) {
            if (list[i] && list[i].id)
                taken[String(list[i].id)] = true;
        }
        if (!taken[base])
            return base;
        var n = 2;
        while (taken[base + "-" + n])
            n = n + 1;
        return base + "-" + n;
    }
    function calibrate() {
        var svc = root.service;
        if (!svc)
            return;
        var lat = PT.parseCoord(String(root.formLat).trim(), "lat");
        var lon = PT.parseCoord(String(root.formLon).trim(), "lon");
        root.calGood = false;
        root.coordMsg = "";
        if (lat === null || lon === null) {
            // the place already on screen is enough; coordinates are only
            // required when nothing has been chosen yet
            if (svc.placeLat !== 0 || svc.placeLon !== 0) {
                lat = svc.placeLat;
                lon = svc.placeLon;
            }
        }
        if (lat === null || lon === null) {
            root.coordMsg = "Set the masjid's latitude and longitude first. 39.29 N and a maps paste both work.";
            root.calMsg = "";
            return;
        }
        // calTimes is updated on every keystroke, including the field that
        // still has focus — a button press does not finish editing first
        var read = PT.readTimetable(root.calTimes);
        if (!read.ok) {
            root.calMsg = read.reason === "order"
                ? "Those times are out of order. Add AM or PM where the clock is ambiguous."
                : "Type all five times, like 5:35, 5:35 PM, or 17:35.";
            return;
        }
        var chosen = root.liveMethod();
        var fit = svc.fitFrom(lat, lon, read.observed, chosen);
        if (!fit || !fit.ok) {
            root.calMsg = fit && fit.reason === "offset"
                ? "That is an hour from the calculated times. Check the clock and AM/PM."
                : "Could not match these times to this location.";
            return;
        }
        var name = String(root.formName).trim() || (svc.cityName || "My masjid");
        var editing = root.selectedMasjid();
        var id = (editing && editing.id) ? String(editing.id) : root.freshMasjidId(name);
        var today = new Date();
        var anchor = {
            y: today.getFullYear(), m: today.getMonth() + 1, d: today.getDate(),
            fajr: read.observed.fajr, dhuhr: read.observed.dhuhr, asr: read.observed.asr,
            maghrib: read.observed.maghrib, isha: read.observed.isha
        };
        // location is stored on the masjid. Keep any other draft (clock, Hijri,
        // high latitude) so matching does not throw those away.
        var staged = {};
        for (var sk in root.pending) {
            if (sk !== "city" && sk !== "placeName" && sk !== "latitude" && sk !== "longitude")
                staged[sk] = root.pending[sk];
        }
        root.pending = ({});
        root.pendingMasjid = null;
        var entry = {
            id: id, name: name, lat: String(lat), lon: String(lon),
            method: fit.method,
            asr: fit.asr === 2 ? "hanafi" : "standard",
            fajrAngle: fit.fajrAngle || 0,
            ishaAngle: fit.ishaAngle || 0,
            ishaInterval: fit.ishaInterval || 0,
            anchor: anchor,
            offsets: {
                fajr: fit.offsets.fajr, sunrise: 0, dhuhr: fit.offsets.dhuhr,
                asr: fit.offsets.asr, maghrib: fit.offsets.maghrib, isha: fit.offsets.isha
            }
        };
        // adopt first so the bar shows the typed clocks before the host
        // rebuilds the slot, then persist
        var saved = svc.putMasjid(entry);
        root.settingsOpen = false;
        root.picker = "";
        svc.closePanelNow();
        if (!saved)
            return;
        svc.commitPending(staged, null);
        root.calGood = true;
        root.calMsg = fit.model === "angles"
            ? "Matched your masjid's own angles (Fajr " + fit.fajrAngle + "°, Isha " + fit.ishaAngle + "°)."
            : "Matched to the minute with " + root.methodLabel(fit.method) + ". Saved as " + name + ".";
    }
    function methodLabel(id) {
        var opts = root.service ? root.service.methodOptions : [];
        for (var i = 0; i < opts.length; ++i)
            if (opts[i].value === id)
                return opts[i].label;
        return id;
    }
    function openSettings() {
        root.settingsOpen = true;
        root.picker = "";
    }
    function pageTitle() {
        if (!root.settingsOpen)
            return root.service ? root.service.cityName : "";
        if (root.picker === "city")
            return "Places";
        if (root.picker === "method")
            return "Calculation";
        if (root.picker === "highlat")
            return "High latitude";
        if (root.picker === "custom")
            return root.selectedMasjid() ? "Edit masjid" : "New masjid";
        return "Setup";
    }
    function backLabel() {
        return root.picker === "custom" ? "Places" : "Setup";
    }
    // Back keeps a valid draft. A masjid form returns to the place list;
    // every other page returns to Setup. An invalid coordinate is dropped
    // so the list is never blocked.
    function leavePicker() {
        if (root.picker === "custom") {
            if (root.formCoordsOk())
                root.commitForm();
            root.coordMsg = "";
            root.picker = "city";
            return;
        }
        root.coordMsg = "";
        root.picker = "";
    }
    function closeSettings() {
        if (root.picker === "custom") {
            if (!root.formCoordsOk()) {
                root.coordMsg = "Latitude is -90 to 90 and longitude is -180 to 180. 39.29 N, 76.61 W, or a maps paste.";
                return;
            }
            root.coordMsg = "";
            root.commitForm();
        }
        var svc = root.service;
        var staged = root.pending;
        var entry = root.pendingMasjid;
        root.pending = ({});
        root.pendingMasjid = null;
        root.settingsOpen = false;
        root.picker = "";
        if (!svc)
            return;
        // close first: a write tears down the bar slot this panel is bound to
        svc.closePanelNow();
        svc.commitPending(staged, entry);
    }
    function labelOf(options, value) {
        for (var i = 0; i < options.length; ++i)
            if (options[i].value === value)
                return options[i].label;
        return value;
    }
    function cityValue() {
        var id = root.val("city", "auto");
        if (id === "custom") {
            var name = String(root.val("placeName", "")).trim();
            return name !== "" ? name : "New masjid";
        }
        var selected = root.selectedMasjid();
        if (selected)
            return String(selected.name || "Masjid");
        return root.labelOf(root.service ? root.service.cityOptions : [], id);
    }
    function flagOn(v) {
        return v === true || v === 1 || v === "1" || v === "true";
    }
    function liveMethod() {
        var m = root.selectedMasjid();
        if (m && m.method)
            return String(m.method);
        return String(root.val("method", "auto"));
    }
    function stageAsr(value) {
        var m = root.selectedMasjid();
        if (m) {
            var copy = root.clone(m);
            copy.asr = value;
            root.pendingMasjid = copy;
            return;
        }
        root.stage("asr", value);
    }
    function methodValue() {
        return root.labelOf(root.service ? root.service.methodOptions : [], root.liveMethod());
    }
    // switching the method must also drop the angles a calibration solved, or
    // the new method appears to do nothing
    function saveMethod(value) {
        var m = root.selectedMasjid();
        if (m) {
            var copy = root.clone(m);
            copy.method = value;
            copy.fajrAngle = 0;
            copy.ishaAngle = 0;
            copy.ishaInterval = 0;
            root.pendingMasjid = copy;
            return;
        }
        root.stage("method", value);
        root.stage("fajrAngle", 0);
        root.stage("ishaAngle", 0);
    }
    function asrValue() {
        var m = root.selectedMasjid();
        return m ? String(m.asr || "standard") : String(root.val("asr", "standard"));
    }
    function locationOptions() {
        var svc = root.service;
        if (!svc)
            return [];
        var all = svc.masjidOptions.concat(svc.cityOptions);
        var q = String(root.cityFilter || "").toLowerCase().trim();
        var out = [];
        if (q === "" && root.selectedMasjid())
            out.push({ value: "edit", label: "Edit " + String(root.selectedMasjid().name || "masjid") });
        for (var i = 0; i < all.length; ++i) {
            var label = String(all[i].label).toLowerCase();
            var value = String(all[i].value).toLowerCase();
            if (q === "" || label.indexOf(q) !== -1 || value.indexOf(q) !== -1)
                out.push(all[i]);
        }
        return out;
    }
    function timetableHint() {
        var keys = ["fajr", "dhuhr", "asr", "maghrib", "isha"];
        var any = false;
        var all = true;
        for (var i = 0; i < keys.length; ++i) {
            var text = String(root.calTimes[keys[i]] || "");
            if (text !== "")
                any = true;
            else
                all = false;
        }
        if (!any)
            return "Type today's five times. 5:35, 5:35 PM and 17:35 all work. Afternoon times can leave off PM.";
        if (!all)
            return "Fill in all five. Afternoon times can leave off PM.";
        var read = PT.readTimetable(root.calTimes);
        if (!read.ok && read.reason === "order")
            return "Those times are out of order. Add AM or PM where the clock is ambiguous.";
        if (!read.ok)
            return "One of those is not a clock time.";
        var bits = [];
        var clock24 = root.flagOn(root.val("clock24", false));
        for (var j = 0; j < keys.length; ++j)
            bits.push(PT.fmt(read.observed[keys[j]], clock24));
        var nowBits = [];
        var rows = root.service ? root.service.rows : [];
        for (var n = 0; n < rows.length; ++n) {
            if (rows[n].key !== "sunrise")
                nowBits.push(rows[n].time);
        }
        var next = bits.join("   ");
        var current = nowBits.join("   ");
        if (current !== "" && current !== next)
            return "On screen now:  " + current + "\nThese replace them:  " + next;
        return "Will use  " + next;
    }
    function cellHint(key) {
        var text = String(root.calTimes[key] || "");
        if (text === "")
            return "";
        if (!PT.parseClock(text))
            return "Check";
        var read = PT.readTimetable(root.calTimes);
        if (!read.ok)
            return "";
        return PT.fmt(read.observed[key], root.flagOn(root.val("clock24", false)));
    }
    function formCoordsOk() {
        var lat = String(root.formLat).trim();
        var lon = String(root.formLon).trim();
        if (lat === "" && lon === "")
            return true;
        return PT.parseCoord(lat, "lat") !== null && PT.parseCoord(lon, "lon") !== null;
    }

    // the next prayer is "today's" only while its minute-of-day is still ahead;
    // after Isha the service reports tomorrow's Fajr and no rail cell is current
    // nextAt is minute-of-day, shifted by a day when the next prayer is tomorrow's
    function isNextToday(row) {
        return !!root.service
            && row.at !== null && row.at !== undefined
            && row.key === root.service.nextKey
            && root.service.nextAt <= 1440;
    }
    function cellPassed(row) {
        if (!root.service || row.at === null || row.at === undefined)
            return false;
        if (root.isNextToday(row))
            return false;
        return row.at <= root.service.now;
    }
    function cellColor(row) {
        if (!root.service || row.at === null || row.at === undefined)
            return Theme.faint;
        if (root.isNextToday(row))
            return root.service.isNow ? Theme.accent : Theme.bright;
        return row.at <= root.service.now ? Theme.faint : Theme.dim;
    }

    // stored coordinates are the custom masjid's, so they must be numbers in range
    function validLat(text) {
        return PT.parseCoord(text, "lat") !== null;
    }
    function validLon(text) {
        return PT.parseCoord(text, "lon") !== null;
    }

    // ---------------------------------------------------------------- building blocks

    component Rule: Rectangle {
        width: parent ? parent.width : 0
        height: 1
        color: Theme.hair
    }

    component Hit: HoverHandler {
        cursorShape: Qt.PointingHandCursor
    }

    // one settings line: label left, value right, chevron when it opens a list
    component SettingRow: Item {
        id: srow
        property string label: ""
        property string value: ""
        property bool opens: true
        signal tapped()
        width: parent ? parent.width : 0
        height: 26 * root.s
        Rectangle {
            anchors.fill: parent
            color: srowHover.hovered ? Theme.ghost : "transparent"
            opacity: 0.35
        }
        Text {
            id: srowLabel
            anchors.left: parent.left
            anchors.leftMargin: 6 * root.s
            anchors.verticalCenter: parent.verticalCenter
            text: srow.label
            color: Theme.dim
            font.family: Theme.font
            font.pixelSize: 10.5 * root.s
        }
        GlyphIcon {
            id: srowArrow
            visible: srow.opens
            anchors.right: parent.right
            anchors.rightMargin: 2 * root.s
            anchors.verticalCenter: parent.verticalCenter
            width: 11 * root.s
            height: 11 * root.s
            name: "chevron-right"
            color: Theme.faint
            stroke: 1.6
        }
        Text {
            id: srowValue
            anchors.right: srowArrow.visible ? srowArrow.left : parent.right
            anchors.rightMargin: (srowArrow.visible ? 4 : 6) * root.s
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, srow.width - srowLabel.implicitWidth - 34 * root.s)
            text: srow.value
            color: Theme.bright
            font.family: Theme.mono
            font.pixelSize: 10 * root.s
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideMiddle
            maximumLineCount: 1
        }
        Rule { anchors.bottom: parent.bottom }
        TapHandler { onTapped: srow.tapped() }
        Hit { id: srowHover }
    }

    // two or three exclusive chips; the current one is outlined in the accent
    component Segmented: Row {
        id: seg
        property var options: []
        property string current: ""
        signal picked(string value)
        spacing: 2 * root.s
        Repeater {
            model: seg.options
            delegate: Rectangle {
                required property var modelData
                width: segText.implicitWidth + 14 * root.s
                height: root.m.ctrlH
                color: modelData.value === seg.current
                    ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.14) : "transparent"
                border.width: 1 * root.s
                border.color: modelData.value === seg.current ? Theme.accent : Theme.hair
                Text {
                    id: segText
                    anchors.centerIn: parent
                    text: modelData.label
                    color: modelData.value === seg.current ? Theme.bright : Theme.dim
                    font.family: Theme.mono
                    font.pixelSize: 9 * root.s
                }
                TapHandler { onTapped: seg.picked(modelData.value) }
                Hit {}
            }
        }
    }

    // a whole-minute offset control: [-] +4 [+]
    component Stepper: Item {
        id: step
        property string label: ""
        property int value: 0
        signal stepped(int delta)
        width: parent ? parent.width : 0
        height: 24 * root.s
        Text {
            anchors.left: parent.left
            anchors.leftMargin: 6 * root.s
            anchors.verticalCenter: parent.verticalCenter
            text: step.label
            color: Theme.dim
            font.family: Theme.font
            font.pixelSize: 10 * root.s
        }
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.hair
        }
        Row {
            anchors.right: parent.right
            anchors.rightMargin: 6 * root.s
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2 * root.s
            Rectangle {
                width: root.m.ctrlH
                height: root.m.ctrlH
                color: minusHover.hovered ? Theme.ghost : "transparent"
                border.width: 1 * root.s
                border.color: Theme.hair
                Text {
                    anchors.centerIn: parent
                    text: "−"
                    color: Theme.dim
                    font.family: Theme.mono
                    font.pixelSize: 11 * root.s
                }
                TapHandler { onTapped: step.stepped(-1) }
                Hit { id: minusHover }
            }
            Text {
                width: 30 * root.s
                height: root.m.ctrlH
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: (step.value > 0 ? "+" : "") + step.value
                color: step.value === 0 ? Theme.faint : Theme.bright
                font.family: Theme.mono
                font.pixelSize: 10 * root.s
            }
            Rectangle {
                width: root.m.ctrlH
                height: root.m.ctrlH
                color: plusHover.hovered ? Theme.ghost : "transparent"
                border.width: 1 * root.s
                border.color: Theme.hair
                Text {
                    anchors.centerIn: parent
                    text: "+"
                    color: Theme.dim
                    font.family: Theme.mono
                    font.pixelSize: 11 * root.s
                }
                TapHandler { onTapped: step.stepped(1) }
                Hit { id: plusHover }
            }
        }
    }

    // one text setting. Commits on Enter or when focus leaves, so the form has
    // no save button and nothing half-typed is ever stored.
    component Field: Item {
        id: field
        property string label: ""
        property string value: ""
        property string placeholder: ""
        property bool grabFocus: false
        signal committed(string text)
        width: parent ? parent.width : 0
        height: 30 * root.s

        Text {
            id: fieldLabel
            x: 6 * root.s
            anchors.verticalCenter: parent.verticalCenter
            text: field.label
            color: Theme.dim
            font.family: Theme.font
            font.pixelSize: 10.5 * root.s
        }

        TextInput {
            id: fieldInput
            x: 96 * root.s
            width: Math.max(0, field.width - x - 6 * root.s)
            anchors.verticalCenter: parent.verticalCenter
            focus: field.grabFocus
            text: field.value
            color: Theme.bright
            selectionColor: Theme.accent
            selectedTextColor: Theme.cardBot
            font.family: Theme.mono
            font.pixelSize: 11 * root.s
            selectByMouse: true
            inputMethodHints: Qt.ImhNoPredictiveText
            onEditingFinished: {
                field.committed(text.trim());
                // re-arm the binding: editing destroys it
                text = Qt.binding(function () { return field.value });
            }
        }

        Text {
            visible: fieldInput.text.length === 0
            x: fieldInput.x
            anchors.verticalCenter: parent.verticalCenter
            text: field.placeholder
            color: Theme.faint
            opacity: 0.55
            font.family: Theme.mono
            font.pixelSize: 11 * root.s
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: fieldInput.activeFocus ? 1.5 * root.s : 1
            color: fieldInput.activeFocus ? Theme.accent : Theme.faint
            opacity: fieldInput.activeFocus ? 1 : (fieldHover.hovered ? 0.7 : 0.4)
        }
        HoverHandler { id: fieldHover; cursorShape: Qt.IBeamCursor }
    }

    // one shape that means "press me": hairline pill, accent label, fills on
    // hover. Every real action in the panel uses it, so a plain word is never
    // mistaken for one.
    component ActionButton: Item {
        id: btn
        property string label: ""
        property bool ghost: false
        signal tapped()
        width: btnText.implicitWidth + 26 * root.s
        height: 26 * root.s

        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: Theme.ghost
            opacity: btnHover.hovered ? 0.55 : 0.22
            Behavior on opacity { NumberAnimation { duration: 90 } }
        }
        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: "transparent"
            border.width: 1
            border.color: btnHover.hovered ? Theme.accent : Theme.hair
        }
        Text {
            id: btnText
            anchors.centerIn: parent
            text: btn.label
            color: btn.ghost ? Theme.dim : Theme.accent
            font.family: Theme.font
            font.pixelSize: 10 * root.s
        }
        HoverHandler { id: btnHover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: btn.tapped() }
    }

    // a masjid's timetable is read as a row, so the input is a row too
    component TimeCell: Column {
        id: cell
        property string label: ""
        property string value: ""
        property string hint: ""
        readonly property string inputText: cellInput.text
        signal committed(string text)
        signal edited(string text)
        width: (root.widthBudget - 2 * root.m.pad - 4 * root.m.gap) / 5
        spacing: 2 * root.s

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: cell.label
            color: Theme.dim
            font.family: Theme.font
            font.pixelSize: 8.5 * root.s
        }
        Item {
            width: parent.width
            height: 24 * root.s
            TextInput {
                id: cellInput
                anchors.fill: parent
                text: cell.value
                color: Theme.bright
                selectionColor: Theme.accent
                selectedTextColor: Theme.cardBot
                font.family: Theme.mono
                font.pixelSize: 11 * root.s
                horizontalAlignment: TextInput.AlignHCenter
                selectByMouse: true
                inputMethodHints: Qt.ImhNoPredictiveText
                onTextChanged: if (text !== cell.value) cell.edited(text)
                onEditingFinished: {
                    cell.committed(text.trim());
                    text = Qt.binding(function () { return cell.value });
                }
            }
            Text {
                visible: cellInput.text.length === 0
                anchors.centerIn: parent
                text: "–:––"
                color: Theme.faint
                opacity: 0.55
                font.family: Theme.mono
                font.pixelSize: 11 * root.s
            }
            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: cellInput.activeFocus ? 1.5 * root.s : 1
                color: cell.hint === "Check" ? Theme.gold : (cellInput.activeFocus ? Theme.accent : Theme.faint)
                opacity: cellInput.activeFocus ? 1 : (cellHover.hovered ? 0.7 : 0.4)
            }
            HoverHandler { id: cellHover; cursorShape: Qt.IBeamCursor }
        }
        Text {
            width: parent.width
            visible: cell.hint !== ""
            horizontalAlignment: Text.AlignHCenter
            text: cell.hint
            color: cell.hint === "Check" ? Theme.gold : Theme.faint
            font.family: Theme.mono
            font.pixelSize: 8 * root.s
            elide: Text.ElideRight
            maximumLineCount: 1
        }
    }

    // the sub-view behind Location / Calculation: a scrollable radio list
    component OptionList: Flickable {
        id: olist
        property var options: []
        property string current: ""
        signal picked(string value)
        width: parent ? parent.width : 0
        height: Math.min(contentHeight, 250 * root.s)
        contentHeight: ocol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
            id: ocol
            width: olist.width
            Repeater {
                model: olist.options
                delegate: Item {
                    required property var modelData
                    width: ocol.width
                    height: 24 * root.s
                    Rectangle {
                        anchors.fill: parent
                        color: orowHover.hovered ? Theme.ghost : "transparent"
                        opacity: 0.35
                    }
                    Rectangle {
                        visible: modelData.value === olist.current
                        width: 2 * root.s
                        height: 12 * root.s
                        color: Theme.accent
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 8 * root.s
                        anchors.right: parent.right
                        anchors.rightMargin: 6 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: modelData.value === olist.current ? Theme.bright : Theme.dim
                        font.family: Theme.font
                        font.pixelSize: 10.5 * root.s
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }
                    Rule { anchors.bottom: parent.bottom }
                    TapHandler { onTapped: olist.picked(modelData.value) }
                    Hit { id: orowHover }
                }
            }
        }
    }

    // ---------------------------------------------------------------- panel

    Column {
        id: col
        x: root.m.pad
        y: root.m.pad
        width: Math.max(0, root.width - 2 * root.m.pad)
        spacing: root.m.gap
        visible: root.service !== null

        // One header for every page. On the board it names the place and
        // offers Setup. Inside Setup the left side is the way back, and Done
        // is the only control that writes.
        Item {
            id: header
            width: parent.width
            height: 26 * root.s

            Row {
                id: backBtn
                visible: root.settingsOpen && root.picker !== ""
                width: visible ? implicitWidth : 0
                height: parent.height
                spacing: 3 * root.s
                anchors.verticalCenter: parent.verticalCenter

                Mark {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 12 * root.s
                    height: 12 * root.s
                    role: "back"
                    color: Theme.accent
                }
                Text {
                    id: backText
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.backLabel()
                    color: Theme.accent
                    font.family: Theme.font
                    font.pixelSize: 11 * root.s
                }
                TapHandler { onTapped: root.leavePicker() }
                Hit {}
            }

            Text {
                id: headerTitle
                anchors.left: backBtn.right
                anchors.leftMargin: backBtn.visible ? 10 * root.s : 0
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - headerRight.width - backBtn.width - (backBtn.visible ? 16 : 8) * root.s)
                text: root.pageTitle()
                color: Theme.bright
                font.family: Theme.display
                font.pixelSize: root.settingsOpen && root.picker !== "" ? 15 * root.s : 17 * root.s
                elide: Text.ElideRight
                maximumLineCount: 1
                TapHandler {
                    acceptedButtons: Qt.LeftButton
                    onTapped: if (!root.settingsOpen) root.openSettings()
                }
                Hit {}
            }

            Row {
                id: headerRight
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10 * root.s

                Rectangle {
                    visible: !root.settingsOpen && root.service && root.service.cityEstimated
                    width: autoText.implicitWidth + 10 * root.s
                    height: 14 * root.s
                    anchors.verticalCenter: parent.verticalCenter
                    color: "transparent"
                    border.width: 1 * root.s
                    border.color: Theme.hair
                    Text {
                        id: autoText
                        anchors.centerIn: parent
                        text: "auto"
                        color: Theme.faint
                        font.family: Theme.font
                        font.pixelSize: 8.5 * root.s
                    }
                }

                Text {
                    id: headerAction
                    visible: !root.settingsOpen
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.service ? root.service.monthShort : ""
                    color: Theme.faint
                    font.family: Theme.mono
                    font.pixelSize: 9.5 * root.s
                }

                Text {
                    visible: !root.settingsOpen
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Setup"
                    color: setupHover.hovered ? Theme.bright : Theme.accent
                    font.family: Theme.font
                    font.pixelSize: 11 * root.s
                    HoverHandler { id: setupHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: root.openSettings() }
                    Hit {}
                }

                ActionButton {
                    visible: root.settingsOpen
                    anchors.verticalCenter: parent.verticalCenter
                    label: "Done"
                    onTapped: root.closeSettings()
                }
            }
        }

        Item {
            id: dateLine
            width: parent.width
            height: 14 * root.s
            visible: !root.settingsOpen

            Text {
                id: gregorian
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: root.service ? root.service.gregorianText : ""
                color: Theme.dim
                font.family: Theme.font
                font.pixelSize: 10.5 * root.s
            }
            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - gregorian.width - 12 * root.s)
                horizontalAlignment: Text.AlignRight
                text: root.service ? root.service.hijriText : ""
                color: Theme.faint
                font.family: Theme.font
                font.pixelSize: 10.5 * root.s
                elide: Text.ElideLeft
                maximumLineCount: 1
            }
        }


        // ---- tabs: one bar, four equal pages, always in the same place
        Row {
            id: tabRow
            width: parent.width
            height: 26 * root.s
            spacing: 0
            visible: !root.settingsOpen

            Repeater {
                model: root.tabs
                delegate: Item {
                    required property var modelData
                    width: tabRow.width / Math.max(1, root.tabs.length)
                    height: tabRow.height

                    Row {
                        id: tabText
                        anchors.centerIn: parent
                        spacing: 4 * root.s
                        Mark {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 11 * root.s
                            height: 11 * root.s
                            role: modelData.value
                            color: root.tab === modelData.value ? Theme.accent : Theme.faint
                            Behavior on color { ColorAnimation { duration: root.m.fade } }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.label
                            color: root.tab === modelData.value ? Theme.bright
                                 : (tabHover.hovered ? Theme.dim : Theme.faint)
                            font.family: Theme.font
                            font.pixelSize: 10.5 * root.s
                        }
                    }

                    Rectangle {
                        visible: root.tab === modelData.value
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Math.min(parent.width - 8 * root.s, tabText.implicitWidth + 8 * root.s)
                        height: 2 * root.s
                        color: Theme.accent
                    }

                    HoverHandler { id: tabHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler {
                        onTapped: {
                            root.settingsOpen = false;
                            root.tab = modelData.value;
                        }
                    }
                    Hit {}
                }
            }
        }

        // the calculation ran and produced nothing (a polar day with no rule, a
        // place whose sun never rises): say so instead of an empty board
        Text {
            id: noTimes
            width: parent.width
            height: visible ? implicitHeight : 0
            visible: root.service !== null && root.service.currentDayKey !== ""
                     && !root.ready && !root.settingsOpen
            text: "No prayer times for this location."
            color: Theme.gold
            font.family: Theme.font
            font.pixelSize: 10 * root.s
        }

        // honest about the city: no preset for this zone, or a city whose clock
        // is not yours (gold is the only colour the panel raises)
        Text {
            id: cityHint
            width: parent.width
            visible: !root.settingsOpen && text.length > 0
            text: root.service ? root.service.cityHint : ""
            color: Theme.gold
            opacity: 0.9
            font.family: Theme.font
            font.pixelSize: 9.5 * root.s
            elide: Text.ElideRight
            maximumLineCount: 1
        }

        // ---- the band: what you are waiting for
        Item {
            id: hero
            width: parent.width
            height: root.m.heroH
            visible: root.board

            Rectangle {
                anchors.top: parent.top
                width: parent.width
                height: 1
                color: Theme.hair
            }

            Rectangle {
                y: 8 * root.s
                width: 3 * root.s
                height: parent.height - 16 * root.s
                color: root.service && root.service.isNow ? Theme.accent
                     : (root.service && root.service.nextIsNight ? Theme.moonGlow : Theme.sunGold)
            }

            Mark {
                id: heroMark
                x: 12 * root.s
                y: 12 * root.s
                width: 22 * root.s
                height: 22 * root.s
                role: root.service && root.service.nextKey ? root.service.nextKey : "dhuhr"
                live: root.service && root.service.isNow
                color: root.service && root.service.nextIsNight ? Theme.moonGlow : Theme.sunGold
                Behavior on color { ColorAnimation { duration: root.m.fade } }
            }

            Text {
                id: heroName
                x: heroMark.x + heroMark.width + 8 * root.s
                y: 8 * root.s
                width: Math.max(0, parent.width - x - heroCount.implicitWidth - 10 * root.s)
                text: root.service ? root.service.nextLabel : ""
                elide: Text.ElideRight
                color: root.service && root.service.isNow ? Theme.accent : Theme.bright
                font.family: Theme.display
                font.pixelSize: 26 * root.s
                font.weight: Font.Medium
            }

            Text {
                id: heroCount
                anchors.right: parent.right
                anchors.baseline: heroName.baseline
                text: root.service
                    ? (root.service.panelOpen ? root.service.countdownPrecise : root.service.countdownText)
                    : ""
                color: root.service && root.service.isNow ? Theme.accent : Theme.bright
                font.family: Theme.mono
                font.pixelSize: 14 * root.s
            }

            Row {
                id: heroMeta
                x: heroName.x
                y: heroName.y + heroName.height + 2 * root.s
                spacing: 10 * root.s
                Text {
                    text: root.service ? root.service.nextTimeText : ""
                    color: Theme.dim
                    font.family: Theme.mono
                    font.pixelSize: 10 * root.s
                }
                Text {
                    visible: root.service && root.service.nextAt > 1440
                    text: "tomorrow"
                    color: Theme.faint
                    font.family: Theme.font
                    font.pixelSize: 10 * root.s
                }
            }

            Rectangle {
                id: heroTrack
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: Theme.hair
            }

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width * Math.max(0, Math.min(1, root.service ? root.service.progress : 0))
                height: 3 * root.s
                color: root.service && root.service.isNow ? Theme.accent : Theme.sunGold
                Behavior on width { NumberAnimation { duration: root.m.glide; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: root.m.fade } }
            }
        }

        // ---- the rail: the whole day, six cells, one row
        Item {
            id: strip
            width: parent.width
            height: root.m.stripH
            visible: root.board

            Repeater {
                model: root.service ? root.service.rows : []
                delegate: Item {
                    required property var modelData
                    required property int index
                    x: index * (strip.width / 6)
                    width: strip.width / 6
                    height: strip.height

                    Rectangle {
                        visible: root.isNextToday(modelData)
                        anchors.top: parent.top
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: parent.width - 8 * root.s
                        height: 2 * root.s
                        color: root.service && root.service.isNow ? Theme.accent : Theme.sunGold
                    }

                    Row {
                        id: cellLabel
                        anchors.top: parent.top
                        anchors.topMargin: 5 * root.s
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 2 * root.s
                        Mark {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 9 * root.s
                            height: 9 * root.s
                            role: modelData.key || ""
                            color: root.isNextToday(modelData)
                                   ? (root.service && root.service.nextIsNight ? Theme.moonGlow : Theme.sunGold)
                                   : Theme.faint
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.label || ""
                            color: root.isNextToday(modelData) ? Theme.bright : Theme.faint
                            font.family: Theme.font
                            font.pixelSize: 9 * root.s
                        }
                    }

                    Text {
                        anchors.top: cellLabel.bottom
                        anchors.topMargin: 4 * root.s
                        x: (strip.width / 6 - width) / 2
                        text: modelData.timeShort
                        color: root.cellColor(modelData)
                        opacity: root.cellPassed(modelData) ? root.m.passed : 1
                        Behavior on opacity { NumberAnimation { duration: root.m.fade } }
                        Behavior on color { ColorAnimation { duration: root.m.fade } }
                        font.family: Theme.mono
                        font.pixelSize: 11 * root.s
                    }
                }
            }
        }

        Text {
            id: twilightNote
            width: parent.width
            height: visible ? implicitHeight : 0
            visible: root.board && root.service && root.service.twilightMissing
            text: "The sun does not reach the twilight angle today."
            color: Theme.gold
            opacity: 0.9
            font.family: Theme.font
            font.pixelSize: 9.5 * root.s
            wrapMode: Text.WordWrap
        }

        // ---- tables
        Item {
            id: weekSection
            width: parent.width
            height: root.tab === "week" && !root.settingsOpen
                ? root.m.headH + (root.service ? root.service.weekRows.length : 0) * root.m.rowH : 0
            visible: root.tab === "week" && !root.settingsOpen

            Column {
                width: parent.width
                spacing: 0

                Item {
                    width: parent.width
                    height: root.m.headH
                    Repeater {
                        model: root.service ? root.service.prayerLabels : []
                        delegate: Text {
                            required property var modelData
                            required property int index
                            x: root.m.dayCol + index * ((weekSection.width - root.m.dayCol) / 6)
                            width: (weekSection.width - root.m.dayCol) / 6
                            y: (root.m.rowH - height) / 2
                            text: modelData
                            color: Theme.faint
                            font.family: Theme.font
                            font.pixelSize: 9 * root.s
                            horizontalAlignment: Text.AlignRight
                            rightPadding: 6 * root.s
                        }
                    }
                }

                Repeater {
                    model: root.service ? root.service.weekRows : []
                    delegate: Item {
                        id: weekRow
                        required property var modelData
                        readonly property bool isToday: modelData.today
                        width: weekSection.width
                        height: root.m.rowH
                        Rectangle {
                            visible: modelData.today
                            width: 2 * root.s
                            height: 12 * root.s
                            color: Theme.accent
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Rectangle {
                            visible: modelData.holiday !== ""
                            width: 3 * root.s
                            height: 3 * root.s
                            color: Theme.gold
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 8 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.day
                            color: modelData.today ? Theme.bright : Theme.dim
                            font.family: Theme.font
                            font.pixelSize: 10 * root.s
                        }
                        Repeater {
                            model: [modelData.fajr, modelData.sunrise, modelData.dhuhr,
                                    modelData.asr, modelData.maghrib, modelData.isha]
                            delegate: Text {
                                required property var modelData
                                required property int index
                                x: root.m.dayCol + index * ((weekSection.width - root.m.dayCol) / 6)
                                width: (weekSection.width - root.m.dayCol) / 6
                                y: (root.m.rowH - height) / 2
                                text: modelData
                                color: weekRow.isToday ? Theme.bright : Theme.dim
                                font.family: Theme.mono
                                font.pixelSize: 9.5 * root.s
                                horizontalAlignment: Text.AlignRight
                                rightPadding: 6 * root.s
                            }
                        }
                        Rule { anchors.bottom: parent.bottom }
                    }
                }
            }
        }

        Item {
            id: monthSection
            width: parent.width
            height: root.tab === "month" && !root.settingsOpen
                ? root.m.headH + root.m.visibleMonthRows * root.m.rowH : 0
            visible: root.tab === "month" && !root.settingsOpen

            Item {
                id: monthHead
                width: parent.width
                height: root.m.headH
                Repeater {
                    model: root.service ? root.service.prayerLabels : []
                    delegate: Text {
                        required property var modelData
                        required property int index
                        x: root.m.dayCol + index * ((monthSection.width - root.m.dayCol) / 6)
                        width: (monthSection.width - root.m.dayCol) / 6
                        y: (root.m.rowH - height) / 2
                        text: modelData
                        color: Theme.faint
                        font.family: Theme.font
                        font.pixelSize: 9 * root.s
                        horizontalAlignment: Text.AlignRight
                        rightPadding: 6 * root.s
                    }
                }
            }

            Flickable {
                id: monthFlick
                y: root.m.headH
                width: parent.width
                height: root.m.visibleMonthRows * root.m.rowH
                contentHeight: monthCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                function centre() {
                    var maxY = Math.max(0, contentHeight - height);
                    contentY = Math.max(0, Math.min(maxY, (root.todayIndex - 6) * root.m.rowH));
                }
                onVisibleChanged: if (visible) Qt.callLater(centre)
                onContentHeightChanged: if (visible) Qt.callLater(centre)
                Component.onCompleted: Qt.callLater(centre)

                Column {
                    id: monthCol
                    width: monthFlick.width
                    spacing: 0
                    Repeater {
                        model: root.service ? root.service.monthRows : []
                        delegate: Item {
                            id: monthRow
                            required property var modelData
                            required property int index
                            readonly property bool isToday: modelData.today
                            width: monthCol.width
                            height: root.m.rowH
                            Rectangle {
                                visible: modelData.today
                                width: 2 * root.s
                                height: 12 * root.s
                                color: Theme.accent
                                x: 0
                                y: (root.m.rowH - height) / 2
                            }
                            Rectangle {
                                visible: modelData.holiday !== ""
                                width: 4 * root.s
                                height: 4 * root.s
                                color: Theme.gold
                                x: parent ? parent.width - width - 2 * root.s : 0
                                y: (root.m.rowH - height) / 2
                            }
                            Text {
                                x: 8 * root.s
                                y: (root.m.rowH - height) / 2
                                text: modelData.day
                                color: modelData.today ? Theme.bright : Theme.dim
                                font.family: Theme.font
                                font.pixelSize: 10 * root.s
                            }
                            Repeater {
                                model: [modelData.fajr, modelData.sunrise, modelData.dhuhr,
                                        modelData.asr, modelData.maghrib, modelData.isha]
                                delegate: Text {
                                    required property var modelData
                                    required property int index
                                    x: root.m.dayCol + index * ((monthSection.width - root.m.dayCol) / 6)
                                    width: (monthSection.width - root.m.dayCol) / 6
                                    y: (root.m.rowH - height) / 2
                                    text: modelData
                                    color: monthRow.isToday ? Theme.bright : Theme.dim
                                    font.family: Theme.mono
                                    font.pixelSize: 9.5 * root.s
                                    horizontalAlignment: Text.AlignRight
                                    rightPadding: 6 * root.s
                                }
                            }
                            Rectangle { width: monthCol.width; y: root.m.rowH - 1; height: 1; color: Theme.hair }
                        }
                    }
                }
            }

            // the month scrolls; say so instead of letting the last row look cut
            Item {
                visible: monthFlick.contentHeight > monthFlick.height
                width: 2 * root.s
                x: parent.width + 4 * root.s
                y: root.m.headH
                height: monthFlick.height
                Rectangle {
                    anchors.fill: parent
                    color: Theme.hair
                    opacity: 0.7
                }
                Rectangle {
                    width: parent.width
                    height: Math.max(20 * root.s, monthFlick.height * monthFlick.height / Math.max(1, monthFlick.contentHeight))
                    y: (monthFlick.height - height) * (monthFlick.contentY / Math.max(1, monthFlick.contentHeight - monthFlick.height))
                    color: Theme.dim
                }
            }
        }

        // ---- holidays
        Item {
            id: holidaySection
            width: parent.width
            height: root.tab === "holidays" && !root.settingsOpen
                ? (root.service ? root.service.holidayRows.length : 0) * 38 * root.s : 0
            visible: root.tab === "holidays" && !root.settingsOpen

            Column {
                width: parent.width
                spacing: 0
                Repeater {
                    model: root.service ? root.service.holidayRows : []
                    delegate: Item {
                        required property var modelData
                        width: holidaySection.width
                        height: 38 * root.s
                        Text {
                            id: hName
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.topMargin: 5 * root.s
                            anchors.right: hWhen.left
                            anchors.rightMargin: 8 * root.s
                            text: modelData.name
                            color: modelData.soon ? Theme.gold : Theme.bright
                            font.family: Theme.font
                            font.pixelSize: 11.5 * root.s
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }
                        Text {
                            id: hWhen
                            anchors.right: parent.right
                            anchors.baseline: hName.baseline
                            text: modelData.when
                            color: Theme.dim
                            font.family: Theme.mono
                            font.pixelSize: 9 * root.s
                        }
                        Text {
                            id: hDate
                            anchors.left: parent.left
                            anchors.top: hName.bottom
                            anchors.topMargin: 3 * root.s
                            text: modelData.date
                            color: Theme.faint
                            font.family: Theme.font
                            font.pixelSize: 9.5 * root.s
                        }
                        Text {
                            anchors.right: parent.right
                            anchors.baseline: hDate.baseline
                            text: modelData.hijri
                            color: Theme.faint
                            font.family: Theme.font
                            font.pixelSize: 9.5 * root.s
                        }
                        Rule { anchors.bottom: parent.bottom }
                    }
                }
            }
        }

        // ---- settings
        Item {
            id: settingsSection
            width: parent.width
            height: root.settingsOpen ? settingsCol.implicitHeight : 0
            visible: root.settingsOpen

            Column {
                id: settingsCol
                width: parent.width
                spacing: root.m.gap

                Item {
                    width: parent.width
                    height: root.picker === "city" ? 28 * root.s : 0
                    visible: root.picker === "city"

                    TextInput {
                        id: citySearch
                        anchors.fill: parent
                        anchors.leftMargin: 6 * root.s
                        anchors.rightMargin: 6 * root.s
                        text: root.cityFilter
                        color: Theme.bright
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.cardBot
                        font.family: Theme.mono
                        font.pixelSize: 11 * root.s
                        selectByMouse: true
                        inputMethodHints: Qt.ImhNoPredictiveText
                        onTextChanged: if (root.cityFilter !== text) root.cityFilter = text
                    }
                    Text {
                        visible: citySearch.text.length === 0
                        x: 6 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Search places"
                        color: Theme.faint
                        opacity: 0.55
                        font.family: Theme.mono
                        font.pixelSize: 11 * root.s
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: citySearch.activeFocus ? 1.5 * root.s : 1
                        color: citySearch.activeFocus ? Theme.accent : Theme.hair
                    }
                    onVisibleChanged: if (!visible) citySearch.text = ""
                }

                Text {
                    width: parent.width
                    visible: root.picker === "city" && root.cityFilter === ""
                    topPadding: 6 * root.s
                    text: "Saved masjids first, then cities."
                    color: Theme.faint
                    font.family: Theme.font
                    font.pixelSize: 9 * root.s
                }

                Text {
                    width: parent.width
                    visible: root.picker === "city" && root.locationOptions().length === 0
                    text: "No place matches that."
                    color: Theme.faint
                    font.family: Theme.font
                    font.pixelSize: 10 * root.s
                    topPadding: 8 * root.s
                }

                OptionList {
                    // the custom form is a sibling view, not a list
                    visible: root.picker === "city" || root.picker === "method" || root.picker === "highlat"
                    options: root.picker === "city" ? root.locationOptions()
                           : root.picker === "highlat"
                             ? (root.service ? root.service.highLatOptions : [])
                             : (root.service ? root.service.methodOptions : [])
                    current: root.picker === "city" ? root.val("city", "auto")
                           : root.picker === "highlat" ? String(root.val("highLat", "none"))
                           : root.liveMethod()
                    onPicked: function (value) {
                        if (root.picker === "method") {
                            // a saved masjid owns its method; the flat setting is
                            // what a custom location uses
                            root.saveMethod(value);
                            root.picker = "";
                            return;
                        }
                        if (root.picker === "highlat") {
                            root.stage("highLat", value);
                            root.picker = "";
                            return;
                        }
                        if (value === "edit") {
                            root.picker = "custom";
                            return;
                        }
                        if (value === "custom") {
                            root.pendingMasjid = null;
                            root.stage("city", "custom");
                            root.stage("placeName", "");
                            root.stage("latitude", "");
                            root.stage("longitude", "");
                            root.coordMsg = "";
                            root.calMsg = "";
                            root.calTimes = ({ fajr: "", dhuhr: "", asr: "", maghrib: "", isha: "" });
                            root.picker = "custom";
                            return;
                        }
                        // tapping the masjid that is already selected opens its form
                        if (String(value).indexOf("masjid:") === 0 && value === root.val("city", "")) {
                            root.picker = "custom";
                            return;
                        }
                        root.pendingMasjid = null;
                        if (root.service) root.service.releaseMasjid();
                        root.stage("city", value);
                        if (String(value).indexOf("masjid:") !== 0) {
                            root.stage("latitude", "");
                            root.stage("longitude", "");
                            root.stage("placeName", "");
                        }
                        root.picker = "";
                    }
                }

                // two steps: where the masjid is, then the timetable it prints
                Column {
                    width: parent.width
                    spacing: 0
                    visible: root.picker === "custom"

                    Text {
                        width: parent.width
                        text: "1   Place"
                        color: Theme.dim
                        font.family: Theme.font
                        font.pixelSize: 10 * root.s
                        bottomPadding: 4 * root.s
                    }

                    Field {
                        label: "Name"
                        placeholder: "Masjid an-Nur"
                        grabFocus: true
                        value: root.formName
                        onCommitted: function (text) { root.formName = text }
                    }
                    Field {
                        label: "Latitude"
                        placeholder: "39.29 N"
                        value: root.formLat
                        onCommitted: function (text) {
                            var pair = PT.parseCoordPair(text);
                            if (pair) {
                                root.formLat = String(pair.lat);
                                root.formLon = String(pair.lon);
                                root.coordMsg = "";
                                return;
                            }
                            if (text === "") {
                                root.formLat = "";
                                root.coordMsg = "";
                                return;
                            }
                            var lat = PT.parseCoord(text, "lat");
                            if (lat === null) {
                                root.formLat = text;
                                root.coordMsg = "Latitude must be between -90 and 90, like 39.29 or 39.29 N.";
                                return;
                            }
                            root.formLat = String(lat);
                            root.coordMsg = "";
                        }
                    }
                    Field {
                        label: "Longitude"
                        placeholder: "76.61 W"
                        value: root.formLon
                        onCommitted: function (text) {
                            var pair = PT.parseCoordPair(text);
                            if (pair) {
                                root.formLat = String(pair.lat);
                                root.formLon = String(pair.lon);
                                root.coordMsg = "";
                                return;
                            }
                            if (text === "") {
                                root.formLon = "";
                                root.coordMsg = "";
                                return;
                            }
                            var lon = PT.parseCoord(text, "lon");
                            if (lon === null) {
                                root.formLon = text;
                                root.coordMsg = "Longitude must be between -180 and 180, like -76.61 or 76.61 W.";
                                return;
                            }
                            root.formLon = String(lon);
                            root.coordMsg = "";
                        }
                    }

                    Text {
                        width: parent.width
                        topPadding: 8 * root.s
                        text: root.coordMsg !== ""
                              ? root.coordMsg
                              : "Paste both coordinates from a map into either field, or leave them blank to use the place already on screen. Nothing is saved until Use these times or Done."
                        color: root.coordMsg !== "" ? Theme.gold : Theme.faint
                        font.family: Theme.font
                        font.pixelSize: 9 * root.s
                        wrapMode: Text.WordWrap
                    }

                    Text {
                        width: parent.width
                        topPadding: 14 * root.s
                        text: "2   Today's times"
                        color: Theme.dim
                        font.family: Theme.font
                        font.pixelSize: 10 * root.s
                    }
                    Text {
                        width: parent.width
                        topPadding: 2 * root.s
                        bottomPadding: 2 * root.s
                        text: "Type them once, as printed. 5:35, 5:35 PM and 17:35 are the same clock. Daylight saving and the rest of the year follow from this day. The line below is what will be saved."
                        color: Theme.faint
                        font.family: Theme.font
                        font.pixelSize: 9 * root.s
                        wrapMode: Text.WordWrap
                        lineHeight: 1.25
                    }
                    Item {
                        width: parent.width
                        height: timeRow.height + 8 * root.s
                        Row {
                            id: timeRow
                            y: 8 * root.s
                            width: parent.width
                            spacing: root.m.gap
                            TimeCell {
                                id: fajrCell
                                label: "Fajr"
                                value: root.calTimes.fajr
                                hint: root.cellHint("fajr")
                                onEdited: function (text) { root.calSet("fajr", text) }
                                onCommitted: function (text) { root.calSet("fajr", text) }
                            }
                            TimeCell {
                                id: dhuhrCell
                                label: "Dhuhr"
                                value: root.calTimes.dhuhr
                                hint: root.cellHint("dhuhr")
                                onEdited: function (text) { root.calSet("dhuhr", text) }
                                onCommitted: function (text) { root.calSet("dhuhr", text) }
                            }
                            TimeCell {
                                id: asrCell
                                label: "Asr"
                                value: root.calTimes.asr
                                hint: root.cellHint("asr")
                                onEdited: function (text) { root.calSet("asr", text) }
                                onCommitted: function (text) { root.calSet("asr", text) }
                            }
                            TimeCell {
                                id: maghribCell
                                label: "Maghrib"
                                value: root.calTimes.maghrib
                                hint: root.cellHint("maghrib")
                                onEdited: function (text) { root.calSet("maghrib", text) }
                                onCommitted: function (text) { root.calSet("maghrib", text) }
                            }
                            TimeCell {
                                id: ishaCell
                                label: "Isha"
                                value: root.calTimes.isha
                                hint: root.cellHint("isha")
                                onEdited: function (text) { root.calSet("isha", text) }
                                onCommitted: function (text) { root.calSet("isha", text) }
                            }
                        }
                    }
                    Item {
                        width: parent.width
                        height: 40 * root.s
                        ActionButton {
                            x: 2 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                            label: "Use these times"
                            onTapped: root.calibrate()
                        }
                        Text {
                            visible: root.selectedMasjid() !== null
                            anchors.right: parent.right
                            anchors.rightMargin: 6 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Forget this masjid"
                            color: forgetHover.hovered ? Theme.dim : Theme.faint
                            font.family: Theme.font
                            font.pixelSize: 9 * root.s
                            HoverHandler { id: forgetHover; cursorShape: Qt.PointingHandCursor }
                            TapHandler {
                                onTapped: {
                                    var m = root.selectedMasjid();
                                    if (!m)
                                        return;
                                    root.service.closePanelNow();
                                    root.service.dropMasjid(m.id);
                                    root.calMsg = "";
                                    root.calGood = false;
                                    root.calTimes = ({ fajr: "", dhuhr: "", asr: "", maghrib: "", isha: "" });
                                    root.picker = "";
                                }
                            }
                            Hit {}
                        }
                    }
                    Text {
                        width: parent.width
                        topPadding: 4 * root.s
                        text: root.timetableHint()
                        color: root.timetableHint().indexOf("replace") !== -1 ? Theme.bright
                             : (root.timetableHint().indexOf("out of order") !== -1
                               || root.timetableHint().indexOf("not a clock") !== -1 ? Theme.gold : Theme.faint)
                        font.family: Theme.font
                        font.pixelSize: 9 * root.s
                        wrapMode: Text.WordWrap
                    }
                    Text {
                        width: parent.width
                        visible: root.calMsg !== ""
                        text: root.calMsg
                        color: root.calGood ? Theme.accent : Theme.gold
                        font.family: Theme.font
                        font.pixelSize: 9.5 * root.s
                        wrapMode: Text.WordWrap
                    }
                }

                // main settings list
                Column {
                    width: parent.width
                    spacing: 0
                    visible: root.picker === ""

                    Text {
                        width: parent.width
                        bottomPadding: 8 * root.s
                        text: "Done saves this page and closes the panel."
                        color: Theme.faint
                        font.family: Theme.font
                        font.pixelSize: 9.5 * root.s
                        wrapMode: Text.WordWrap
                    }

                    Row {
                        spacing: 5 * root.s
                        bottomPadding: 2 * root.s
                        Mark {
                            width: 11 * root.s
                            height: 11 * root.s
                            role: "place"
                            color: Theme.faint
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            text: "Place"
                            color: Theme.faint
                            font.family: Theme.font
                            font.pixelSize: 9 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                    SettingRow {
                        label: "Location"
                        value: root.cityValue()
                        onTapped: root.picker = "city"
                    }
                    SettingRow {
                        label: "Today's sheet"
                        value: "Set once"
                        onTapped: root.picker = "custom"
                    }

                    Row {
                        spacing: 5 * root.s
                        topPadding: 12 * root.s
                        bottomPadding: 2 * root.s
                        Mark {
                            width: 11 * root.s
                            height: 11 * root.s
                            role: "calc"
                            color: Theme.faint
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            text: "Calculation"
                            color: Theme.faint
                            font.family: Theme.font
                            font.pixelSize: 9 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                    SettingRow {
                        label: "Method"
                        value: root.methodValue()
                        onTapped: root.picker = "method"
                    }

                    Item {
                        width: parent.width
                        height: 26 * root.s
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 6 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Asr"
                            color: Theme.dim
                            font.family: Theme.font
                            font.pixelSize: 10.5 * root.s
                        }
                        Segmented {
                            anchors.right: parent.right
                            anchors.rightMargin: 6 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                            options: [{ value: "standard", label: "Standard" },
                                      { value: "hanafi", label: "Hanafi" }]
                            current: root.asrValue()
                            onPicked: function (value) { root.stageAsr(value) }
                        }
                        Rule { anchors.bottom: parent.bottom }
                    }
                    SettingRow {
                        label: "High latitude"
                        value: root.labelOf(root.service ? root.service.highLatOptions : [], String(root.val("highLat", "none")))
                        onTapped: root.picker = "highlat"
                    }

                    Row {
                        spacing: 5 * root.s
                        topPadding: 12 * root.s
                        bottomPadding: 2 * root.s
                        Mark {
                            width: 11 * root.s
                            height: 11 * root.s
                            role: "display"
                            color: Theme.faint
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            text: "Display"
                            color: Theme.faint
                            font.family: Theme.font
                            font.pixelSize: 9 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                    Item {
                        width: parent.width
                        height: 26 * root.s
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 6 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Clock"
                            color: Theme.dim
                            font.family: Theme.font
                            font.pixelSize: 10.5 * root.s
                        }
                        Segmented {
                            anchors.right: parent.right
                            anchors.rightMargin: 6 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                            options: [{ value: "12", label: "12h" },
                                      { value: "24", label: "24h" }]
                            current: root.flagOn(root.val("clock24", false)) ? "24" : "12"
                            onPicked: function (value) { root.stage("clock24", value === "24") }
                        }
                        Rule { anchors.bottom: parent.bottom }
                    }

                    Item {
                        width: parent.width
                        height: 26 * root.s
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 6 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Hijri date"
                            color: Theme.dim
                            font.family: Theme.font
                            font.pixelSize: 10.5 * root.s
                        }
                        Segmented {
                            anchors.right: parent.right
                            anchors.rightMargin: 6 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                            options: [{ value: "-1", label: "−1" },
                                      { value: "0", label: "0" },
                                      { value: "1", label: "+1" }]
                            current: String(root.val("hijriAdjust", 0))
                            onPicked: function (value) { root.stage("hijriAdjust", Number(value)) }
                        }
                        Rule { anchors.bottom: parent.bottom }
                    }
                }

                // offsets, one minute per press: the knob for matching a masjid
                // that prints its own timetable
                Column {
                    width: parent.width
                    spacing: 0
                    visible: root.picker === ""

                    Item {
                        width: parent.width
                        height: 20 * root.s
                        Row {
                            anchors.left: parent.left
                            anchors.leftMargin: 6 * root.s
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 4 * root.s
                            spacing: 5 * root.s
                            Mark {
                                width: 11 * root.s
                                height: 11 * root.s
                                role: "adjust"
                                color: Theme.faint
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            Text {
                                text: "Adjustments, in minutes"
                                color: Theme.faint
                                font.family: Theme.font
                                font.pixelSize: 9.5 * root.s
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }

                    Stepper {
                        label: "Fajr"
                        value: root.offsetValue("fajr")
                        onStepped: function (delta) { root.bumpOffset("fajr", delta) }
                    }
                    Stepper {
                        label: "Sunrise"
                        value: root.offsetValue("sunrise")
                        onStepped: function (delta) { root.bumpOffset("sunrise", delta) }
                    }
                    Stepper {
                        label: "Dhuhr"
                        value: root.offsetValue("dhuhr")
                        onStepped: function (delta) { root.bumpOffset("dhuhr", delta) }
                    }
                    Stepper {
                        label: "Asr"
                        value: root.offsetValue("asr")
                        onStepped: function (delta) { root.bumpOffset("asr", delta) }
                    }
                    Stepper {
                        label: "Maghrib"
                        value: root.offsetValue("maghrib")
                        onStepped: function (delta) { root.bumpOffset("maghrib", delta) }
                    }
                    Stepper {
                        label: "Isha"
                        value: root.offsetValue("isha")
                        onStepped: function (delta) { root.bumpOffset("isha", delta) }
                    }
                }

                Text {
                    width: parent.width
                    visible: root.picker === "" && root.service && root.service.twilightMissing
                    text: "The sun does not reach this angle today. Open High latitude above and pick Angle based."
                    color: Theme.gold
                    opacity: 0.9
                    font.family: Theme.font
                    font.pixelSize: 9 * root.s
                    wrapMode: Text.WordWrap
                }
            }
        }

        // ---- footer: the night, the qibla, the next holiday
        Item {
            id: footer
            width: parent.width
            height: visible ? (root.service && root.service.nightMidnight !== "" ? 40 * root.s : 22 * root.s) : 0
            visible: !root.settingsOpen

            Rectangle {
                anchors.top: parent.top
                width: parent.width
                height: 1
                color: Theme.hair
            }

            Row {
                id: nightRow
                anchors.top: parent.top
                anchors.topMargin: 6 * root.s
                width: parent.width
                spacing: 14 * root.s

                Text {
                    text: root.service ? root.service.nightMidnight : ""
                    color: Theme.faint
                    font.family: Theme.mono
                    font.pixelSize: 9 * root.s
                }
                Text {
                    text: root.service ? root.service.nightThird : ""
                    color: Theme.faint
                    font.family: Theme.mono
                    font.pixelSize: 9 * root.s
                }
            }

            Row {
                id: qiblaText
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                spacing: 4 * root.s
                Mark {
                    width: 12 * root.s
                    height: 12 * root.s
                    role: "qibla"
                    bearing: root.service ? root.service.qiblaDeg : 0
                    color: Theme.faint
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.service ? root.service.qiblaText : ""
                    color: Theme.faint
                    font.family: Theme.mono
                    font.pixelSize: 9 * root.s
                }
            }

            Row {
                id: holidayLink
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                spacing: 4 * root.s
                visible: textItem.text.length > 0
                Mark {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 10 * root.s
                    height: 10 * root.s
                    role: "holiday"
                    color: root.service && root.service.holidaySoon ? Theme.gold : Theme.dim
                }
                Text {
                    id: textItem
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.service ? root.service.nextHolidayText : ""
                    color: root.service && root.service.holidaySoon ? Theme.gold : Theme.dim
                    font.family: Theme.mono
                    font.pixelSize: 9 * root.s
                }
                GlyphIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 10 * root.s
                    height: 10 * root.s
                    name: "chevron-right"
                    color: root.service && root.service.holidaySoon ? Theme.gold : Theme.dim
                    stroke: 1.6
                }

                TapHandler {
                    acceptedButtons: Qt.LeftButton
                    onTapped: {
                        root.settingsOpen = false;
                        root.tab = "holidays";
                    }
                }
                Hit {}
            }
        }
    }

    Text {
        id: unavailable
        anchors.centerIn: parent
        visible: root.service === null && root.serviceSettled
        text: "Prayer times unavailable — close and reopen the panel"
        color: Theme.faint
        font.family: Theme.font
        font.pixelSize: 11 * root.s
    }
}
