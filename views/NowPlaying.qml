import QtQuick
import qs.services
import qs.kit

// The song that goes on while the folders change: what it is, the way to the next, and how far it is, as a line.
Item {
    id: root
    required property var browser
    property real room: Theme.dp(200)
    readonly property bool shown: Tunes.path.length > 0
    readonly property var fact: { void Core.factRev; return Tunes.entry ? Core.fact(Tunes.entry) : null }
    visible: root.shown
    width: keys.width + words.width + Theme.dp(8)
    height: Theme.dp(28)

    Item {
        id: words
        height: parent.height
        width: Math.min(song.implicitWidth, root.room)
        Txt {
            id: song
            width: parent.width
            anchors.verticalCenter: parent.verticalCenter
            size: Theme.small
            text: {
                const f = root.fact
                return !Tunes.entry ? "" : f?.title ? (f.artist ? f.artist + " – " : "") + f.title : Tunes.entry.name.slice(0, Fmt.stem(Tunes.entry.name))
            }
        }
        Rectangle { y: parent.height - Theme.dp(2); width: parent.width; height: Math.max(1, Theme.dp(2)); color: Theme.fillPress }
        Rectangle { y: parent.height - Theme.dp(2); width: Tunes.duration > 0 ? parent.width * Math.min(1, Tunes.position / Tunes.duration) : 0; height: Math.max(1, Theme.dp(2)); color: Theme.accent }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: mouse => {
                if (mouse.y > height - Theme.dp(8)) { Tunes.seek(mouse.x / width * Tunes.duration); return }
                const f = root.browser.activePane?.folder
                if (!f) return
                f.choose = [Tunes.path]
                if (f.mode === "folder" && f.path === Fmt.parent(Tunes.path)) { f.choose = []; f.selectByPaths([Tunes.path]) }
                else f.go(Fmt.parent(Tunes.path))
            }
        }
    }
    Row {
        id: keys
        anchors.left: words.right
        anchors.leftMargin: Theme.dp(6)
        anchors.verticalCenter: parent.verticalCenter
        Act { size: Theme.dp(28); glyphSize: Theme.dp(18); glyph: "skip_previous"; tip: I18n.tr("Previous"); onClicked: Tunes.skip(-1) }
        Act { size: Theme.dp(28); glyphSize: Theme.dp(18); glyph: Tunes.playing ? "pause" : "play_arrow"; tip: Tunes.playing ? I18n.tr("Pause") : I18n.tr("Play"); onClicked: Tunes.toggle() }
        Act { size: Theme.dp(28); glyphSize: Theme.dp(18); glyph: "skip_next"; tip: I18n.tr("Next"); enabled: Tunes.index < Tunes.list.length - 1; onClicked: Tunes.skip(1) }
        Act { size: Theme.dp(28); glyphSize: Theme.dp(16); glyph: "close"; tip: I18n.tr("Stop"); onClicked: Tunes.stop() }
    }
}
