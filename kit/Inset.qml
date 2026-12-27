import QtQuick
import qs.services

// A place pressed into the surface: darker along its top edge, lit along its bottom one.
Rectangle {
    id: root
    property bool focused: false
    radius: Theme.radius
    color: Theme.inset
    border.width: Theme.waffle || Theme.boxed ? 1 : 0
    border.color: Theme.rim
    // Waffle's focus: the lower edge in the accent.
    Rectangle {
        visible: Theme.waffle && root.focused
        anchors.bottom: parent.bottom
        x: root.radius * 0.5
        width: parent.width - root.radius
        height: Math.max(1, Theme.dp(2))
        color: Theme.accent
    }
    Rectangle {
        x: root.radius * 0.7
        width: parent.width - root.radius * 1.4
        height: 1
        color: Theme.insetShadow
    }
    Rectangle {
        x: root.radius * 0.7
        width: parent.width - root.radius * 1.4
        y: parent.height - 1
        height: 1
        color: Theme.insetLight
    }
    // Focus: a quiet ring in the accent, no outline otherwise.
    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: "transparent"
        border.width: Theme.boxed ? 1 : Math.max(1, Theme.dp(2))
        border.color: Theme.boxed ? Theme.accent : Theme.iris ? Theme.alpha(Theme.ink, 0.5) : Theme.alpha(Theme.accent, 0.7)
        opacity: root.focused && !Theme.waffle ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
    }
}
