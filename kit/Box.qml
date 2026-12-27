import QtQuick
import qs.services

// ANSi's pane: a drawn line with its name in the upper edge. The line of the pane in use takes the accent.
Rectangle {
    id: root
    property string title: ""
    property color ground: Theme.canvas
    property bool lit: false
    color: "transparent"
    radius: Theme.boxRadius
    border.width: 1
    border.color: root.lit ? Theme.accent : Theme.line
    Rectangle {
        visible: root.title.length > 0
        x: Theme.dp(14)
        y: -Math.round(height / 2)
        width: Math.min(words.implicitWidth + Theme.dp(12), root.width - Theme.dp(28))
        height: words.implicitHeight
        color: root.ground
        Txt { id: words; x: Theme.dp(6); width: parent.width - Theme.dp(12); text: root.title; strong: root.lit; color: root.lit ? Theme.accent : Theme.ink2; elide: Text.ElideMiddle }
    }
}
