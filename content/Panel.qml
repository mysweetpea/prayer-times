pragma ComponentBehavior: Bound

import QtQuick
import Ryoku.PluginKit
import Ryoku.PluginKit.Singletons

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
    property string picker: ""              // "" | city | method

    // every dimension the panel draws comes from here, so the week, month and
    // settings blocks cannot drift apart from each other
    readonly property QtObject m: QtObject {
        readonly property real s: root.s
        readonly property real pad: 14 * s
        readonly property real gap: 10 * s
        readonly property real rowH: 21 * s
        readonly property real headH: 16 * s
        readonly property real dayCol: 46 * s
        readonly property real heroH: 60 * s
        readonly property real stripH: 44 * s
        readonly property real ctrlH: 20 * s
        readonly property int visibleMonthRows: 13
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
    function save(key, value) {
        if (root.pluginApi)
            root.pluginApi.saveSetting(key, value);
    }
    // the ±30 range matches the service's bounded(); keep the two in step
    function bumpOffset(key, delta) {
        var v = Number(root.sVal(key, 0)) + delta;
        root.save(key, Math.max(-30, Math.min(30, v)));
    }
    function openSettings() {
        root.settingsOpen = true;
        root.picker = "";
    }
    function closeSettings() {
        root.settingsOpen = false;
        root.picker = "";
    }
    function labelOf(options, value) {
        for (var i = 0; i < options.length; ++i)
            if (options[i].value === value)
                return options[i].label;
        return value;
    }
    function cityValue() {
        var id = root.sVal("city", "auto");
        if (id === "custom")
            return root.service ? root.service.cityName : "Custom masjid";
        return root.labelOf(root.service ? root.service.cityOptions : [], id);
    }
    function methodValue() {
        var id = root.sVal("method", "auto");
        return root.labelOf(root.service ? root.service.methodOptions : [], id);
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
        var v = Number(text);
        return text !== "" && isFinite(v) && v >= -90 && v <= 90;
    }
    function validLon(text) {
        var v = Number(text);
        return text !== "" && isFinite(v) && v >= -180 && v <= 180;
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
            color: fieldInput.activeFocus ? Theme.accent : Theme.hair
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

        // header: the city is the door to settings, the gear is the bell
        Item {
            id: header
            width: parent.width
            height: 22 * root.s

            Text {
                id: headerTitle
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - headerRight.width - 30 * root.s)
                text: root.settingsOpen ? "Settings" : (root.service ? root.service.cityName : "")
                color: Theme.bright
                font.family: Theme.display
                font.pixelSize: 17 * root.s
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
                spacing: 8 * root.s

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
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.settingsOpen ? "Done" : (root.service ? root.service.monthShort : "")
                    color: root.settingsOpen ? Theme.accent : Theme.faint
                    font.family: root.settingsOpen ? Theme.font : Theme.mono
                    font.pixelSize: root.settingsOpen ? 10 * root.s : 9.5 * root.s
                    TapHandler {
                        enabled: root.settingsOpen
                        onTapped: root.closeSettings()
                    }
                    Hit { enabled: root.settingsOpen }
                }

                Item {
                    id: gearBtn
                    width: 18 * root.s
                    height: 18 * root.s
                    anchors.verticalCenter: parent.verticalCenter
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: -2 * root.s
                        color: gearHover.hovered ? Theme.ghost : "transparent"
                        opacity: 0.4
                    }
                    // three sliders, drawn here: the kit ships no settings glyph
                    Item {
                        anchors.centerIn: parent
                        width: 13 * root.s
                        height: 13 * root.s
                        transform: Scale {
                            xScale: 13 * root.s / 24
                            yScale: 13 * root.s / 24
                            origin.x: 0
                            origin.y: 0
                        }
                        Repeater {
                            model: [
                                { y: 5, from: 3, to: 21, knob: 8 },
                                { y: 12, from: 3, to: 21, knob: 16 },
                                { y: 19, from: 3, to: 21, knob: 12 }
                            ]
                            delegate: Item {
                                required property var modelData
                                width: 24
                                height: 24
                                Rectangle {
                                    x: modelData.from
                                    y: modelData.y
                                    width: modelData.to - modelData.from
                                    height: 1.6
                                    color: root.settingsOpen ? Theme.bright : Theme.dim
                                }
                                Rectangle {
                                    x: modelData.knob - 1.6
                                    y: modelData.y - 3
                                    width: 3.2
                                    height: 7
                                    color: root.settingsOpen ? Theme.bright : Theme.dim
                                }
                            }
                        }
                    }
                    TapHandler {
                        onTapped: root.settingsOpen ? root.closeSettings() : root.openSettings()
                    }
                    Hit { id: gearHover }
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

            Text {
                id: heroName
                x: 0
                y: 6 * root.s
                text: root.service ? root.service.nextLabel : ""
                color: Theme.bright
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
                x: 0
                y: heroName.y + heroName.height + 1 * root.s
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
                height: 2 * root.s
                color: Theme.accent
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

                    Text {
                        id: cellLabel
                        anchors.top: parent.top
                        anchors.topMargin: 6 * root.s
                        x: (strip.width / 6 - cellLabel.implicitWidth) / 2
                        text: modelData.label || ""
                        color: Theme.faint
                        font.family: Theme.font
                        font.pixelSize: 9 * root.s
                    }

                    Text {
                        anchors.top: cellLabel.bottom
                        anchors.topMargin: 4 * root.s
                        x: (strip.width / 6 - width) / 2
                        text: modelData.timeShort
                        color: root.cellColor(modelData)
                        opacity: root.cellPassed(modelData) ? 0.65 : 1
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

        // ---- tabs
        Row {
            id: tabRow
            width: parent.width
            height: 22 * root.s
            spacing: 16 * root.s
            visible: !root.settingsOpen

            Repeater {
                model: root.tabs
                delegate: Item {
                    required property var modelData
                    width: tabText.implicitWidth
                    height: tabRow.height

                    Text {
                        id: tabText
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: root.tab === modelData.value ? Theme.bright : Theme.faint
                        font.family: Theme.font
                        font.pixelSize: 10.5 * root.s
                    }

                    Rectangle {
                        visible: root.tab === modelData.value
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 2 * root.s
                        color: Theme.accent
                    }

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

                // sub-view header
                Item {
                    width: parent.width
                    height: root.picker === "" ? 0 : 20 * root.s
                    visible: root.picker !== ""

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: "‹  " + (root.picker === "city" ? "Location"
                                     : root.picker === "custom" ? "Custom masjid"
                                     : "Calculation method")
                        color: Theme.accent
                        font.family: Theme.font
                        font.pixelSize: 10.5 * root.s
                        TapHandler {
                            onTapped: root.picker = "";
                        }
                        Hit {}
                    }
                }

                OptionList {
                    // the custom form is a sibling view, not a list
                    visible: root.picker === "city" || root.picker === "method"
                    options: root.picker === "city"
                        ? (root.service ? root.service.cityOptions : [])
                        : (root.service ? root.service.methodOptions : [])
                    current: root.picker === "city" ? root.sVal("city", "auto") : root.sVal("method", "auto")
                    onPicked: function (value) {
                        var isCity = root.picker === "city";
                        root.save(isCity ? "city" : "method", value);
                        if (isCity && value !== "custom") {
                            // the overrides and the name belong to the masjid
                            root.save("latitude", "");
                            root.save("longitude", "");
                            root.save("placeName", "");
                        }
                        // a masjid the user adds needs a second screen, not a list
                        root.picker = (value === "custom") ? "custom" : "";
                    }
                }

                // the custom masjid form: name and coordinates, nothing else —
                // the method and the offsets below already apply to it
                Column {
                    width: parent.width
                    spacing: 0
                    visible: root.picker === "custom"

                    Field {
                        label: "Name"
                        placeholder: "Masjid an-Nur"
                        grabFocus: true
                        value: root.sVal("placeName", "")
                        onCommitted: function (text) { root.save("placeName", text) }
                    }
                    Field {
                        label: "Latitude"
                        placeholder: "39.2909"
                        value: root.sVal("latitude", "")
                        onCommitted: function (text) {
                            if (text === "" || root.validLat(text))
                                root.save("latitude", text);
                        }
                    }
                    Field {
                        label: "Longitude"
                        placeholder: "-76.6108"
                        value: root.sVal("longitude", "")
                        onCommitted: function (text) {
                            if (text === "" || root.validLon(text))
                                root.save("longitude", text);
                        }
                    }

                    Text {
                        width: parent.width
                        topPadding: 8 * root.s
                        text: "Google Maps: right-click your masjid and click the coordinates to copy them, then paste them above (latitude -90 to 90, longitude -180 to 180). Each field saves when you press Enter or leave it; fine-tune with the offsets under Settings."
                        color: Theme.faint
                        font.family: Theme.font
                        font.pixelSize: 9 * root.s
                        wrapMode: Text.WordWrap
                    }
                }

                // main settings list
                Column {
                    width: parent.width
                    spacing: 0
                    visible: root.picker === ""

                    SettingRow {
                        label: "Location"
                        value: root.cityValue()
                        // a custom masjid reopens its form; a preset opens the list
                        onTapped: root.picker = root.sVal("city", "auto") === "custom" ? "custom" : "city"
                    }
                    SettingRow {
                        label: "Calculation"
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
                            current: root.sVal("asr", "standard")
                            onPicked: function (value) { root.save("asr", value) }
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
                            current: root.sVal("clock24", false) ? "24" : "12"
                            onPicked: function (value) { root.save("clock24", value === "24") }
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
                            current: String(root.sVal("hijriAdjust", 0))
                            onPicked: function (value) { root.save("hijriAdjust", Number(value)) }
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
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 6 * root.s
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 4 * root.s
                            text: "Offsets, minutes"
                            color: Theme.faint
                            font.family: Theme.font
                            font.pixelSize: 9.5 * root.s
                        }
                    }

                    Stepper {
                        label: "Fajr"
                        value: Number(root.sVal("offsetFajr", 0))
                        onStepped: function (delta) { root.bumpOffset("offsetFajr", delta) }
                    }
                    Stepper {
                        label: "Sunrise"
                        value: Number(root.sVal("offsetSunrise", 0))
                        onStepped: function (delta) { root.bumpOffset("offsetSunrise", delta) }
                    }
                    Stepper {
                        label: "Dhuhr"
                        value: Number(root.sVal("offsetDhuhr", 0))
                        onStepped: function (delta) { root.bumpOffset("offsetDhuhr", delta) }
                    }
                    Stepper {
                        label: "Asr"
                        value: Number(root.sVal("offsetAsr", 0))
                        onStepped: function (delta) { root.bumpOffset("offsetAsr", delta) }
                    }
                    Stepper {
                        label: "Maghrib"
                        value: Number(root.sVal("offsetMaghrib", 0))
                        onStepped: function (delta) { root.bumpOffset("offsetMaghrib", delta) }
                    }
                    Stepper {
                        label: "Isha"
                        value: Number(root.sVal("offsetIsha", 0))
                        onStepped: function (delta) { root.bumpOffset("offsetIsha", delta) }
                    }
                }

                Text {
                    width: parent.width
                    visible: root.picker === "" && root.service && root.service.twilightMissing
                    text: "The sun does not reach this angle today. Pick a high-latitude rule in Ryoku Hub → Add-ons."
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

            Text {
                id: qiblaText
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                text: root.service ? root.service.qiblaText : ""
                color: Theme.faint
                font.family: Theme.mono
                font.pixelSize: 9 * root.s
            }

            Row {
                id: holidayLink
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                spacing: 4 * root.s
                visible: textItem.text.length > 0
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
        visible: root.service === null
        text: "Prayer times unavailable"
        color: Theme.faint
        font.family: Theme.font
        font.pixelSize: 11 * root.s
    }
}
