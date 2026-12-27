import QtQuick
import Quickshell
import qs.services

// One choice of a few, side by side. The chosen one is raised in a pressed track, and in the families that say it another
// way: iRiS draws a line under a word, NiHiL fills it with the accent, ANSi turns it inside out.
Inset {
    id: root
    property var options: []      // [{ value, glyph, text, tip }]
    property var value
    property bool small: false
    signal chosen(var value)
    activeFocusOnTab: root.enabled && root.visible
    focused: root.activeFocus
    function step(direction: int): void {
        if (root.options.length === 0) return
        const next = (Math.max(0, root.index) + direction + root.options.length) % root.options.length
        root.chosen(root.options[next].value)
    }
    Keys.onLeftPressed: root.step(-1)
    Keys.onRightPressed: root.step(1)
    radius: Theme.pill(height)
    readonly property bool ruled: Theme.iris && root.options.some(o => o.text)
    readonly property bool filled: Theme.nihil || Theme.ansi
    readonly property color chosenInk: root.filled ? Theme.plateInk : Theme.ink
    color: root.ruled || Theme.iris ? "transparent" : Theme.inset
    border.width: Theme.waffle ? 1 : 0
    implicitHeight: Theme.dp(34)
    implicitWidth: row.implicitWidth + Theme.dp(6)

    readonly property int index: root.options.findIndex(o => o.value === root.value)
    // The chosen segment says so itself: a Row's children still hold the Repeater in the last one's place while they are made.
    property Item at: null

    Rectangle {
        id: knob
        visible: root.index >= 0
        readonly property real room: root.ruled ? Theme.dp(root.small ? 10 : 13) : 0
        y: root.ruled ? parent.height - height : Theme.dp(3)
        height: root.ruled ? Math.max(2, Theme.dp(2)) : parent.height - Theme.dp(6)
        radius: Theme.pill(height)
        color: root.ruled ? Theme.ink : root.filled || Theme.iris ? Theme.plate : Theme.light ? "#ffffff" : Theme.mix(Theme.high, Theme.ink, 0.12)
        x: (root.at?.x ?? 0) + Theme.dp(3) + knob.room
        width: Math.max(0, (root.at?.width ?? 0) - knob.room * 2)
        Behavior on x { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
        Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
        Rectangle { visible: !root.filled && !Theme.iris; x: parent.radius * 0.6; width: parent.width - parent.radius * 1.2; height: 1; color: Theme.edge }
        Rectangle { visible: Theme.waffle; anchors.bottom: parent.bottom; anchors.horizontalCenter: parent.horizontalCenter; width: Theme.dp(14); height: Theme.dp(3); radius: height / 2; color: Theme.accent }
    }
    Row {
        id: row
        x: Theme.dp(3)
        anchors.verticalCenter: parent.verticalCenter
        Repeater {
            model: root.options
            delegate: Item {
                id: seg
                required property var modelData
                required property int index
                readonly property bool on: root.index === seg.index
                onOnChanged: if (seg.on) root.at = seg
                Component.onCompleted: if (seg.on) root.at = seg
                width: content.implicitWidth + Theme.dp(seg.modelData.text ? (root.small ? 20 : 26) : 18)
                height: root.height - Theme.dp(6)
                Row {
                    id: content
                    anchors.centerIn: parent
                    spacing: Theme.dp(6)
                    Glyph {
                        visible: !!seg.modelData.glyph
                        anchors.verticalCenter: parent.verticalCenter
                        name: seg.modelData.glyph ?? ""
                        size: Theme.dp(18)
                        color: seg.on ? root.chosenInk : Theme.ink2
                        fill: seg.on ? 1 : 0
                    }
                    Txt {
                        visible: !!seg.modelData.text
                        anchors.verticalCenter: parent.verticalCenter
                        text: seg.modelData.text ?? ""
                        size: root.small ? Theme.small : Theme.body
                        strong: seg.on
                        color: seg.on ? root.chosenInk : Theme.ink2
                    }
                }
                MouseArea {
                    id: segMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onPressed: { seg.spent = true; seg.QsWindow.window?.tips?.hide(seg) }
                    onClicked: root.chosen(seg.modelData.value)
                }
                property bool spent: false
                Timer {
                    interval: seg.QsWindow.window?.tips?.delay ?? 650
                    running: segMouse.containsMouse && !!seg.modelData.tip && !seg.spent
                    onTriggered: seg.QsWindow.window?.tips?.show(seg, seg.modelData.tip, seg.modelData.keys ?? "")
                }
                Connections {
                    target: segMouse
                    function onContainsMouseChanged() { if (!segMouse.containsMouse) { seg.spent = false; seg.QsWindow.window?.tips?.hide(seg) } }
                }
            }
        }
    }
}
