pragma Singleton
import QtQuick
import Quickshell

// The music that goes on while the folders change: a song and the ones after it, wherever it was started.
Singleton {
    id: root
    property var list: []
    property int index: -1
    readonly property var entry: root.list[root.index] ?? null
    readonly property string path: root.entry?.path ?? ""
    property var deck: null
    readonly property bool playing: root.deck?.playing ?? false
    readonly property real position: root.deck?.position ?? 0
    readonly property real duration: root.deck?.duration ?? 0
    readonly property bool muted: root.deck?.muted ?? false

    function start(list: var, index: int): void {
        root.list = list
        root.index = index
        root.load()
    }
    function load(): void {
        if (!root.entry) { root.stop(); return }
        if (!root.deck) {
            const made = Qt.createComponent("Deck.qml")
            if (made.status !== Component.Ready) { console.warn("[inir-files] no player: " + made.errorString()); return }
            root.deck = made.createObject(root)
            root.deck.ended.connect(() => root.skip(1))
            root.deck.failed.connect(() => skipBad.restart())
        }
        root.deck.source = Fmt.url(root.path)
        root.deck.play()
    }
    // One that cannot be played gives way to the next, not all of them at once.
    Timer { id: skipBad; interval: 600; onTriggered: root.skip(1) }
    function skip(way: int): void {
        if (way < 0 && root.position > 4000) { root.seek(0); return }
        const to = root.index + way
        if (to < 0 || to >= root.list.length) { if (way > 0) root.stop(); return }
        root.index = to
        root.load()
    }
    function toggle(): void { if (root.deck) { if (root.playing) root.deck.pause(); else root.deck.play() } }
    function seek(ms: real): void { if (root.deck) root.deck.position = Math.max(0, Math.min(root.duration, ms)) }
    function mute(): void { if (root.deck) root.deck.muted = !root.deck.muted }
    function volume(step: real): void { if (root.deck) root.deck.volume = Math.max(0, Math.min(1, root.deck.volume + step)) }
    function stop(): void {
        if (root.deck) { root.deck.stop(); root.deck.source = "" }
        root.list = []
        root.index = -1
    }
}
