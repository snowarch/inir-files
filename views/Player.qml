import QtQuick
import QtMultimedia
import qs.services
import qs.kit

// Sound and moving pictures, played where they are shown: a bar to play, pause, seek and mute. A click on the picture
// plays or pauses it. A song plays on the app's own deck (Tunes), so it goes on when the look moves elsewhere.
Item {
    id: root
    property string source: ""
    property bool video: true
    property bool autoplay: false
    // A song's own entry and the ones it is among, to go on with; its length before it plays, in seconds.
    property var entry: null
    property var queue: []
    property real length: 0
    readonly property bool mine: !root.video && root.source.length > 0 && Tunes.path === root.source
    readonly property bool playing: root.video ? player.playbackState === MediaPlayer.PlayingState : root.mine && Tunes.playing
    readonly property real position: root.video ? player.position : root.mine ? Tunes.position : 0
    readonly property real duration: root.video ? player.duration : root.mine && Tunes.duration > 0 ? Tunes.duration : root.length * 1000
    readonly property bool muted: root.video ? audio.muted : Tunes.muted
    // Started by being looked at, it stops with the look; started by hand, it goes on.
    property bool passing: false
    readonly property real barHeight: Theme.dp(40)
    // A film shows its bar while the pointer moves over it, and lets the picture be once the pointer rests.
    property bool awake: false
    HoverHandler {
        onPointChanged: { root.awake = true; rest.restart() }
        onHoveredChanged: if (!hovered) { rest.stop(); root.awake = false }
    }
    Timer { id: rest; interval: 1800; onTriggered: root.awake = false }

    function start(): void {
        if (root.video) { player.play(); return }
        const list = root.queue.length > 0 ? root.queue : root.entry ? [root.entry] : []
        const at = list.findIndex(e => e.path === root.source)
        if (at >= 0) Tunes.start(list, at)
    }
    function toggle(): void {
        root.passing = false
        if (!root.video) { if (root.mine) Tunes.toggle(); else root.start() }
        else if (root.playing) player.pause()
        else player.play()
    }
    function seek(ms: real): void { const to = Math.max(0, Math.min(root.duration, ms)); if (root.video) player.position = to; else if (root.mine) Tunes.seek(to) }
    function mute(): void { if (root.video) audio.muted = !audio.muted; else Tunes.mute() }
    function volume(step: real): void { if (root.video) { audio.muted = false; audio.volume = Math.max(0, Math.min(1, audio.volume + step)) } else Tunes.volume(step) }
    function begin(): void { if (root.autoplay && root.source.length > 0) { root.passing = true; root.start() } }
    signal ended()
    function clock(ms: real): string {
        const s = Math.max(0, Math.floor(ms / 1000))
        const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60
        return (h > 0 ? h + ":" + String(m).padStart(2, "0") : String(m)) + ":" + String(sec).padStart(2, "0")
    }

    MediaPlayer {
        id: player
        source: root.video && root.source.length > 0 ? Fmt.url(root.source) : ""
        audioOutput: AudioOutput {
            id: audio
            volume: 0.85
        }
        videoOutput: root.video ? screen : null
        onMediaStatusChanged: if (player.mediaStatus === MediaPlayer.EndOfMedia) root.ended()
    }
    onSourceChanged: Qt.callLater(root.begin)
    Component.onDestruction: { player.stop(); if (root.passing && root.mine) Tunes.stop() }

    VideoOutput {
        id: screen
        visible: root.video
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectFit
        MouseArea { anchors.fill: parent; onClicked: root.toggle() }
    }

    Rectangle {
        id: bar
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.video ? Theme.dp(12) : 0
        width: root.video ? Math.min(parent.width - Theme.dp(24), Theme.dp(620)) : parent.width
        height: root.barHeight
        radius: Theme.pill(height)
        color: root.video ? Qt.rgba(0.05, 0.05, 0.07, 0.72) : Theme.fill
        opacity: !root.video || !root.playing || root.awake || barHover.hovered ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        HoverHandler { id: barHover }
        // In a narrow bar the length goes under the time.
        readonly property bool stacked: bar.width < Theme.dp(230)
        readonly property color ink: root.video ? "#f4f5f7" : Theme.ink
        readonly property color ink2: root.video ? Qt.rgba(1, 1, 1, 0.7) : Theme.ink2

        Act {
            id: playAct
            x: Theme.dp(4)
            anchors.verticalCenter: parent.verticalCenter
            round: true
            glyph: root.playing ? "pause" : "play_arrow"
            tint: bar.ink
            onClicked: root.toggle()
        }
        Txt {
            id: now
            anchors.left: playAct.right
            anchors.leftMargin: Theme.dp(4)
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: bar.stacked ? -Theme.dp(8) : 0
            text: root.clock(root.position)
            size: bar.stacked ? Theme.caption : Theme.small
            color: bar.ink2
            font.features: { "tnum": 1 }
        }
        Item {
            id: track
            anchors.left: now.right
            anchors.leftMargin: Theme.dp(10) + (bar.stacked ? Math.max(0, total.width - now.width) : 0)
            anchors.right: bar.stacked ? muteAct.left : total.left
            anchors.rightMargin: Theme.dp(10)
            anchors.verticalCenter: parent.verticalCenter
            height: Theme.dp(20)
            readonly property real frac: root.duration > 0 ? Math.min(1, root.position / root.duration) : 0
            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: Theme.dp(4); radius: Theme.pill(height); color: root.video ? Qt.rgba(1, 1, 1, 0.22) : Theme.fillPress }
            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width * track.frac; height: Theme.dp(4); radius: Theme.pill(height); color: root.video ? "#ffffff" : Theme.accent }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                x: parent.width * track.frac - width / 2
                width: seek.containsMouse || seek.pressed ? Theme.dp(12) : 0
                height: width
                radius: Theme.ansi ? 0 : width / 2
                color: root.video ? "#ffffff" : Theme.accent
                Behavior on width { NumberAnimation { duration: Theme.fast } }
            }
            MouseArea {
                id: seek
                anchors.fill: parent
                hoverEnabled: true
                enabled: root.video ? player.seekable : root.mine
                function at(x: real): void { root.seek(Math.max(0, Math.min(1, x / width)) * root.duration) }
                onPressed: mouse => at(mouse.x)
                onPositionChanged: mouse => { if (pressed) at(mouse.x) }
            }
        }
        Txt {
            id: total
            x: bar.stacked ? now.x : muteAct.x - Theme.dp(2) - width
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: bar.stacked ? Theme.dp(8) : 0
            text: root.clock(root.duration)
            size: bar.stacked ? Theme.caption : Theme.small
            color: bar.ink2
            font.features: { "tnum": 1 }
        }
        Act {
            id: muteAct
            anchors.right: parent.right
            anchors.rightMargin: Theme.dp(4)
            anchors.verticalCenter: parent.verticalCenter
            round: true
            glyph: root.muted ? "volume_off" : "volume_up"
            tint: bar.ink
            onClicked: root.mute()
            MouseArea { anchors.fill: parent; acceptedButtons: Qt.NoButton; onWheel: wheel => root.volume(wheel.angleDelta.y > 0 ? 0.05 : -0.05) }
        }
    }
}
