import QtQuick
import QtMultimedia

// The player behind Tunes, made with the first song so the app opens without loading any of it.
QtObject {
    id: root
    property alias source: player.source
    property alias position: player.position
    property alias volume: audio.volume
    property alias muted: audio.muted
    readonly property real duration: player.duration
    readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
    signal ended()
    signal failed()
    function play(): void { player.play() }
    function pause(): void { player.pause() }
    function stop(): void { player.stop() }
    readonly property MediaPlayer engine: MediaPlayer {
        id: player
        audioOutput: AudioOutput { id: audio; volume: 0.85 }
        onMediaStatusChanged: if (player.mediaStatus === MediaPlayer.EndOfMedia) root.ended()
        onErrorOccurred: root.failed()
    }
}
