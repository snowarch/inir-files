import QtQuick
import qs.services

// A text button. "solid" is the accent's pill, the one thing a view asks for; "quiet" a fill; "danger" red for what
// cannot come back; "plain" text alone.
Item {
    id: root
    property string text: ""
    property string glyph: ""
    property string kind: "quiet"
    property bool compact: false
    property bool dropdown: false
    // The most it may take: a longer text loses its end.
    property real room: Infinity
    readonly property real around: Theme.dp(root.compact ? 22 : 30) + (root.glyph.length > 0 ? Theme.dp(17) + (root.text.length > 0 ? row.spacing : 0) : 0) + (root.dropdown ? Theme.dp(16) + row.spacing : 0)
    property bool pointerMoved: false
    readonly property bool hovered: mouse.containsMouse && root.pointerMoved
    signal clicked()

    implicitHeight: root.compact ? Theme.dp(28) : Theme.dp(34)
    implicitWidth: Math.min(root.room, label.implicitWidth + root.around)
    opacity: root.enabled ? 1 : 0.4
    activeFocusOnTab: root.enabled && root.visible
    Keys.onReturnPressed: root.clicked()
    Keys.onEnterPressed: root.clicked()
    Keys.onSpacePressed: root.clicked()

    Rectangle {
        visible: root.activeFocus
        anchors.fill: parent
        anchors.margins: -Theme.dp(3)
        radius: Theme.pill(height)
        color: "transparent"
        border.width: Math.max(1, Theme.dp(2))
        border.color: Theme.accent
    }

    readonly property color base: root.kind === "solid" ? Theme.solid : root.kind === "danger" ? Theme.danger : root.kind === "selected" ? (Theme.material ? Theme.cardPress : Theme.plate) : root.kind === "quiet" && !Theme.boxed ? Theme.fill : "transparent"
    readonly property color ink: root.kind === "solid" ? Theme.solidInk : root.kind === "selected" && !Theme.material ? Theme.plateInk : root.kind === "danger" ? "#ffffff" : Theme.ink

    Rectangle {
        anchors.fill: parent
        radius: Theme.pill(height)
        color: root.base
        border.width: (Theme.waffle || Theme.boxed) && root.kind === "quiet" ? 1 : 0
        border.color: Theme.rim
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: root.kind === "solid" || root.kind === "danger" ? (Theme.light ? "#000000" : "#ffffff") : Theme.ink
            opacity: mouse.pressed ? 0.14 : root.hovered ? 0.07 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.hoverMs } }
        }
        // The edge of light along the top of a solid pill.
        Rectangle {
            visible: (root.kind === "solid" || root.kind === "danger") && (Theme.material || Theme.nihil)
            x: parent.radius * 0.6
            width: parent.width - parent.radius * 1.2
            height: 1
            color: Qt.rgba(1, 1, 1, Theme.light ? 0.3 : 0.22)
        }
    }
    Row {
        id: row
        anchors.centerIn: parent
        spacing: Theme.dp(6)
        Glyph {
            visible: root.glyph.length > 0
            anchors.verticalCenter: parent.verticalCenter
            name: root.glyph
            size: Theme.dp(17)
            color: root.ink
        }
        Txt {
            id: label
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, Math.max(0, root.width - root.around + 0.5))
            text: root.text
            color: root.ink
            strong: root.kind === "solid" || root.kind === "danger"
            size: root.compact ? Theme.small : Theme.body
        }
        Glyph {
            visible: root.dropdown
            anchors.verticalCenter: parent.verticalCenter
            name: "arrow_drop_down"
            size: Theme.dp(16)
            color: Theme.ink3
        }
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPositionChanged: root.pointerMoved = true
        onExited: root.pointerMoved = false
        onClicked: root.clicked()
    }
}
