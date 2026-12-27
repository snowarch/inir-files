import QtQuick
import qs.services
import qs.kit

// The entries as a grid of pictures. The cells share the width evenly, so a row never ends in a ragged gap.
Item {
    id: root
    required property var pane
    readonly property alias view: grid
    readonly property var sizes: [40, 56, 72, 96, 128, 176, 240]
    readonly property int zoom: Math.max(1, Math.min(root.sizes.length, root.pane.zoom))
    readonly property real iconSize: Theme.dp(root.sizes[root.zoom - 1])
    readonly property real grow: Theme.dp(12)
    readonly property real minCell: root.iconSize + Theme.dp(52)
    readonly property real labelHeight: Math.ceil(metrics.height * 2) + Theme.dp(10)

    function reveal(i: int): void { grid.reveal(i) }
    function step(from: int, key: int): int { return grid.step(from, key) }

    FontMetrics { id: metrics; font.family: Theme.sans; font.pixelSize: Theme.body }

    // The rest of the folder's pictures are made while the first screen is looked at, so a scroll finds them ready.
    function ahead(): void {
        const f = root.pane.folder
        if (!root.visible || f.mode !== "folder" || f.remote) return
        Core.thumbAhead(f.all.slice(grid.first, grid.first + 160), Core.thumbSize((root.iconSize + root.grow) * (root.Window.window?.devicePixelRatio ?? 1)))
    }

    Band {
        anchors.fill: parent
        pane: root.pane
        view: grid
        indicesIn: grid.indicesIn
    }

    Board {
        id: grid
        anchors.fill: parent
        pane: root.pane
        padX: Theme.dp(10)
        padTop: grid.groups.length > 0 ? 0 : Theme.dp(10)
        columns: Math.max(1, Math.floor((grid.width - 2 * grid.padX - 1) / root.minCell))
        cellWidth: Math.floor((grid.width - 2 * grid.padX) / grid.columns)
        cellHeight: root.iconSize + Theme.dp(26) + root.labelHeight
        insetX: (grid.cellWidth - root.iconSize - Theme.dp(18)) / 2
        insetY: Theme.dp(4)
        headInset: grid.padX + Theme.dp(8)
        groups: root.pane.groups
        onRested: root.ahead()
        delegate: Cell {
            board: grid
            pane: root.pane
            iconSize: root.iconSize
            grow: root.grow
            width: grid.cellWidth
            height: grid.cellHeight
        }
    }
}
