import QtQuick
import qs.services
import qs.kit

// The entries as a wall of pictures with no names. Whole, each keeps its own shape and the rows stretch to both edges;
// as squares, each is cut to fill one. The zoom sets the height of a row.
Item {
    id: root
    required property var pane
    readonly property var folder: root.pane.folder
    readonly property alias view: wall
    readonly property var sizes: [64, 88, 112, 144, 184, 240, 320]
    readonly property int zoom: Math.max(1, Math.min(root.sizes.length, root.pane.zoom))
    readonly property real least: Theme.dp(root.sizes[root.zoom - 1])
    readonly property bool whole: Prefs.get("wholePictures") === true

    function reveal(i: int): void { wall.reveal(i) }
    function step(from: int, key: int): int { return wall.step(from, key) }

    // ---- the shape of each picture, asked of the core once per file, from the top down
    property int shaped: 0
    function shape(e: var): real {
        void root.shaped
        if (e.dir || (e.kind !== "image" && e.kind !== "video") || !e.thumb) return 1
        return Math.max(0.5, Math.min(2.8, Core.shapes[e.path + "|" + e.mtime] ?? (e.kind === "video" ? 1.78 : 1.33)))
    }
    property int serial: 0
    function askShapes(): void {
        const mine = ++root.serial
        if (!root.whole) return
        const want = root.folder.all.filter(e => !e.dir && e.thumb && (e.kind === "image" || e.kind === "video") && Core.shapes[e.path + "|" + e.mtime] === undefined)
        const next = from => {
            if (!root || mine !== root.serial || from >= want.length) return
            const part = want.slice(from, from + (from === 0 ? 240 : 2000))
            Core.call("shapes", { paths: part.map(e => e.path) }, r => {
                if (!root || !r.ok) return
                const s = Core.shapes
                for (let i = 0; i < part.length; i++) if (r.shapes[i] > 0) s[part[i].path + "|" + part[i].mtime] = r.shapes[i]
                if (mine !== root.serial) return
                root.shaped++
                wall.layout()
                next(from + part.length)
            })
        }
        next(0)
    }
    Connections { target: root.folder; function onAllChanged() { shapesSoon.restart() } }
    Timer { id: shapesSoon; interval: 0; onTriggered: root.askShapes() }
    onWholeChanged: root.askShapes()
    Component.onCompleted: root.askShapes()

    // The folder's photos and films are made while the first screen is looked at, so a scroll finds them ready.
    function ahead(): void {
        const f = root.folder
        if (!root.visible || f.mode !== "folder" || f.remote) return
        const px = root.least * (root.Window.window?.devicePixelRatio ?? 1)
        Core.thumbAhead(f.all.slice(wall.first, wall.first + 160).filter(e => !e.dir && (e.kind === "image" || e.kind === "video")), Core.thumbSize(px, true))
    }

    Band {
        anchors.fill: parent
        pane: root.pane
        view: wall
        indicesIn: wall.indicesIn
    }

    Board {
        id: wall
        anchors.fill: parent
        pane: root.pane
        gap: Theme.dp(4)
        padX: root.whole ? Theme.dp(8) : Theme.dp(8) - wall.gap / 2
        padTop: wall.groups.length > 0 ? 0 : Theme.dp(8)
        columns: Math.max(1, Math.floor((wall.width - 2 * wall.padX) / root.least))
        cellWidth: Math.floor((wall.width - 2 * wall.padX) / wall.columns)
        cellHeight: root.whole ? root.least : wall.cellWidth
        ratioOf: root.whole ? root.shape : null
        insetX: root.whole ? 0 : wall.gap / 2
        headInset: Theme.dp(10)
        groups: root.pane.groups
        onRested: root.ahead()
        delegate: Tile {
            board: wall
            pane: root.pane
            gap: wall.gap
            width: wall.widthOf(index)
            height: wall.heightOf(index)
        }
    }
}
