pragma ComponentBehavior: Bound

import QtQuick
import Ryoku.PluginKit
import Ryoku.PluginKit.Singletons

// One vector mark for every prayer and every page. The name is a role
// ("fajr", "qibla", "today"), not a drawing, so a new row picks up an icon
// without a new picture.
Item {
    id: root

    property string role: "sun"
    property color color: Theme.dim
    property real stroke: 1.7
    property real bearing: 0
    property bool live: false

    readonly property int spin: 520
    readonly property int pulse: 700

    readonly property var roles: ({
        fajr: "moon",
        sunrise: "sun",
        dhuhr: "sun",
        asr: "sun",
        maghrib: "sun",
        isha: "moon",
        today: "sun",
        week: "list",
        month: "archive",
        holidays: "sparkle",
        place: "region",
        calc: "sun",
        display: "moon",
        adjust: "list",
        back: "chevron-left",
        next: "chevron-right",
        ok: "check",
        holiday: "sparkle"
    })

    readonly property string glyphName: root.roles[root.role] !== undefined ? root.roles[root.role] : "sun"

    scale: root.live ? 1 : 1
    transformOrigin: Item.Center
    onLiveChanged: if (!root.live) root.scale = 1

    SequentialAnimation on scale {
        running: root.live
        loops: Animation.Infinite
        NumberAnimation { from: 1; to: 1.16; duration: root.pulse; easing.type: Easing.InOutSine }
        NumberAnimation { to: 1; duration: root.pulse; easing.type: Easing.InOutSine }
    }

    GlyphIcon {
        visible: root.role !== "qibla"
        anchors.fill: parent
        name: root.glyphName
        color: root.color
        stroke: root.stroke
    }

    Item {
        visible: root.role === "qibla"
        anchors.fill: parent
        rotation: root.bearing
        transformOrigin: Item.Center
        Behavior on rotation {
            RotationAnimation { duration: root.spin; direction: RotationAnimation.Shortest }
        }

        // chevron-down points south; flip it so bearing 0 is north
        GlyphIcon {
            anchors.fill: parent
            name: "chevron-down"
            color: root.color
            stroke: root.stroke
            rotation: 180
            transformOrigin: Item.Center
        }
    }
}
