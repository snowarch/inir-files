import QtQuick
import qs.services
import qs.kit

// The line under the panes: how much the place holds and what is chosen, the room left on its disk, the jobs at work
// and the size of what is shown.
Item {
    id: root
    required property var browser
    readonly property var pane: root.browser.activePane
    readonly property var folder: root.pane ? root.pane.folder : null
    implicitHeight: Theme.dp(root.folded ? 62 : 36)

    readonly property string summary: {
        const f = root.folder
        if (!f) return ""
        void f.selRev
        const count = f.count
        if (f.selCount > 0) {
            const chosen = f.chosen()
            const files = chosen.filter(e => !e.dir)
            const bytes = files.reduce((a, e) => a + e.size, 0)
            let text = I18n.tr("%1 of %2 chosen", Fmt.num(f.selCount, 0), Fmt.num(count, 0))
            if (files.length > 0) text += " · " + Fmt.size(bytes)
            if (f.selCount === 1 && chosen[0]) text = chosen[0].name + " · " + (chosen[0].dir ? (chosen[0].items >= 0 ? Fmt.items(chosen[0].items) : I18n.tr("Folder")) : Fmt.size(chosen[0].size))
            return text
        }
        if (f.mode === "start") {
            const rootDisk = (Core.places.devices ?? []).find(d => d.root)
            return rootDisk && rootDisk.size > 0 ? I18n.tr("%1 free of %2", Fmt.size(rootDisk.free), Fmt.size(rootDisk.size)) : ""
        }
        if (f.mode === "search") {
            const found = I18n.n("%1 result", "%1 results", count)
            return (f.searching ? I18n.tr("Searching · ") : "") + found
        }
        if (f.deep) return I18n.tr("Everything inside") + " · " + (f.limited ? I18n.tr("First %1", Fmt.num(count, 0)) : Fmt.items(count))
        if (count === 0 && f.loading) return ""
        let text = Fmt.items(count)
        if (f.hiddenCount > 0 && !f.showHidden) text += " · " + I18n.n("%1 hidden", "%1 hidden", f.hiddenCount)
        return text
    }

    Rectangle { width: parent.width; height: 1; color: Theme.line }

    readonly property real toolsWidth: (disk.visible ? disk.width : 0) + (disk.visible && zoom.visible ? Theme.dp(12) : 0) + (zoom.visible ? zoom.width : 0)
    readonly property bool folded: root.toolsWidth > 0 && root.width - Theme.dp(52) - Theme.dp(150) - (song.shown ? song.width + Theme.dp(12) : 0) - (jobs.visible ? jobs.width + Theme.dp(12) : 0) < root.toolsWidth

    Txt {
        id: words
        anchors.left: parent.left
        anchors.leftMargin: Theme.dp(16)
        anchors.right: right.left
        anchors.rightMargin: Theme.dp(12)
        y: (Theme.dp(36) - height) / 2
        text: root.summary
        size: Theme.small
        color: Theme.ink2
        elide: Text.ElideMiddle
    }

    Row {
        id: right
        anchors.right: root.folded || root.toolsWidth === 0 ? parent.right : tools.left
        anchors.rightMargin: Theme.dp(12)
        y: (Theme.dp(36) - height) / 2
        spacing: Theme.dp(12)

        Act {
            visible: root.folder?.mode === "search" && root.folder.selCount === 1
            anchors.verticalCenter: parent.verticalCenter
            glyph: "folder_open"
            tip: I18n.tr("Show in folder")
            onClicked: {
                const f = root.folder
                const entry = f.chosen()[0]
                if (!entry) return
                f.focusPath = entry.path
                f.go(Fmt.parent(entry.path))
            }
        }
        NowPlaying {
            id: song
            browser: root.browser
            room: Math.max(Theme.dp(60), Math.min(Theme.dp(200), root.width * 0.24))
            anchors.verticalCenter: parent.verticalCenter
        }
        Jobs {
            id: jobs
            browser: root.browser
            room: Math.max(Theme.dp(60), root.width - Theme.dp(180) - (song.shown ? song.width + Theme.dp(12) : 0))
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    // The disk and the zoom: on the line, or on one of their own under it.
    Item {
        id: tools
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(12)
        y: root.folded ? Theme.dp(32) : (root.height - height) / 2
        width: root.folded ? root.width - Theme.dp(28) : root.toolsWidth
        height: Theme.dp(24)
        Row {
            id: disk
            visible: !!root.folder && root.folder.space.total > 0 && root.folder.mode === "folder"
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.dp(7)
            Meter {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(44)
                value: root.folder && root.folder.space.total > 0 ? 1 - root.folder.space.free / root.folder.space.total : 0
            }
            Txt {
                id: freeWords
                anchors.verticalCenter: parent.verticalCenter
                text: root.folder ? I18n.tr("%1 free", Fmt.size(root.folder.space.free)) : ""
                size: Theme.small
                color: Theme.ink2
            }
        }
        // The size of what is shown: pictures in the grid, rows in the list.
        Item {
            id: zoom
            visible: !!root.pane && (!root.folder || root.folder.mode !== "start")
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(110)
            height: Theme.dp(24)
            readonly property bool grid: root.pane && (root.pane.displayMode === "grid" || root.pane.displayMode === "gallery")
            readonly property int lo: zoom.grid ? 1 : 0
            readonly property int hi: zoom.grid ? 7 : 2
            readonly property int value: root.pane ? (zoom.grid ? root.pane.zoom : root.pane.listZoom) : zoom.lo
            function set(v: int): void { if (root.pane) root.pane.setZoom(v) }
            Glyph { id: zlo; anchors.verticalCenter: parent.verticalCenter; name: zoom.grid ? "photo_size_select_small" : "density_small"; size: Theme.dp(15); color: Theme.ink3 }
            Item {
                id: track
                anchors.left: zlo.right
                anchors.leftMargin: Theme.dp(6)
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: parent.height
                readonly property real frac: (zoom.value - zoom.lo) / Math.max(1, zoom.hi - zoom.lo)
                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: Theme.dp(4); radius: Theme.pill(height); color: Theme.fillPress }
                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: Math.max(height, parent.width * track.frac); height: Theme.dp(4); radius: Theme.pill(height); color: Theme.accent }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    x: (parent.width - width) * track.frac
                    width: Theme.dp(14)
                    height: width
                    radius: Theme.ansi ? 0 : width / 2
                    color: Theme.light ? "#ffffff" : Theme.mix(Theme.high, Theme.ink, 0.25)
                    border.width: 1
                    border.color: Theme.line
                    Behavior on x { NumberAnimation { duration: Theme.fast; easing.type: Easing.OutCubic } }
                }
                MouseArea {
                    anchors.fill: parent
                    function at(x: real): void { zoom.set(zoom.lo + Math.round(Math.max(0, Math.min(1, x / width)) * (zoom.hi - zoom.lo))) }
                    onPressed: mouse => at(mouse.x)
                    onPositionChanged: mouse => { if (pressed) at(mouse.x) }
                    onWheel: wheel => zoom.set(zoom.value + (wheel.angleDelta.y > 0 ? 1 : -1))
                }
            }
        }
    }
}
