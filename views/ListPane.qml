import QtQuick
import QtQuick.Controls.Basic as QQC
import qs.services
import qs.kit

// The entries as rows with columns. The name column takes the room the others leave; each other column keeps the width
// it was dragged to. A click on a heading sorts by it, a second click turns the order.
Item {
    id: root
    required property var pane
    readonly property alias view: list
    readonly property bool sideways: list.contentWidth > list.width + 1
    readonly property var folder: root.pane.folder
    readonly property int zoom: Math.max(0, Math.min(2, root.pane.listZoom))
    readonly property bool compact: root.zoom === 0
    readonly property real rowHeight: Theme.dp(root.folder.mode === "search" ? (root.folder.content ? [52, 76, 84] : [36, 56, 64])[root.zoom] : [24, 34, 46][root.zoom])
    readonly property real iconSize: Theme.dp((root.folder.mode === "search" ? [16, 28, 36] : [16, 22, 32])[root.zoom])
    readonly property real nameInset: Theme.dp(root.compact ? 8 : 12)

    readonly property var keys: {
        const f = root.folder
        if (f.mode === "trash") return ["name", "origin", "deleted", "size"]
        if (f.mode === "recent") return ["name", "where", "mtime", "size"]
        if (f.mode === "search") return ["name", "mtime", "size"]
        if (f.deep) return ["name", "where", "mtime", "size"]
        return ["name"].concat(Columns.shown(f.songs))
    }
    readonly property var titles: Object.assign({}, Columns.titles, { name: I18n.tr("Name"), size: I18n.tr("Size"), mtime: I18n.tr("Modified"), kind: I18n.tr("Kind"),
        origin: I18n.tr("Original location"), deleted: I18n.tr("Deleted"), where: I18n.tr("Location"), snippet: I18n.tr("Match") })
    readonly property var sortable: ({ name: "name", size: "size", mtime: "mtime", kind: "kind" })
    readonly property var defaults: ({ ext: 110, length: 90, dimensions: 130, title: 240, artist: 190, album: 190, mode: 130, size: 132, mtime: 176, kind: 190, origin: 240, deleted: 150, where: 260, snippet: 320 })
    property var widths: Prefs.recall("columns", ({}))
    property var searchWidths: Prefs.recall("searchColumns", ({}))
    readonly property bool searching: root.folder.mode === "search"
    property real resizeGuide: -1
    function setColumnWidth(key: string, width: var): void {
        const next = Object.assign({}, root.searching ? root.searchWidths : root.widths)
        if (width === null) delete next[key]
        else next[key] = root.searching ? Math.round(width * 100 / Theme.dp(100)) : Math.round(width)
        if (root.searching) root.searchWidths = next
        else root.widths = next
    }
    function saveColumnWidths(): void {
        Prefs.remember(root.searching ? "searchColumns" : "columns", root.searching ? root.searchWidths : root.widths)
    }
    function widthOf(key: string): real { return root.widths[key] ?? Theme.dp(root.defaults[key] ?? 140) }
    // A narrow pane lets go of the last columns first, as responsive tables do, before the name falls under its least
    // width: the keys come in order of worth, and one column always stays beside the name.
    readonly property var columns: {
        if (root.folder.mode === "search") {
            const total = Math.max(Theme.dp(360), list.width - Theme.dp(16))
            const modified = root.searchWidths.mtime !== undefined ? Theme.dp(root.searchWidths.mtime) : Math.min(Theme.dp(168), Math.max(Theme.dp(104), total * 0.28))
            const size = root.searchWidths.size !== undefined ? Theme.dp(root.searchWidths.size) : Math.min(Theme.dp(112), Math.max(Theme.dp(64), total * 0.17))
            return [{ key: "name", width: Math.max(Theme.dp(180), total - modified - size) }, { key: "mtime", width: modified }, { key: "size", width: size }]
        }
        const rest = root.keys.slice(1).map(k => ({ key: k, width: root.widthOf(k) }))
        const least = Theme.dp(root.compact ? 180 : 220)
        const room = () => list.width - rest.reduce((a, c) => a + c.width, 0) - Theme.dp(12)
        while (rest.length > 1 && room() < least) rest.pop()
        // Two columns with less room than that share it: nothing runs past the edge.
        if (rest.length === 1 && room() < least) {
            const total = list.width - Theme.dp(12)
            rest[0].width = Math.min(rest[0].width, Math.max(Theme.dp(124), total * 0.42))
            return [{ key: "name", width: Math.max(Theme.dp(110), total - rest[0].width) }].concat(rest)
        }
        return [{ key: "name", width: Math.max(least, room()) }].concat(rest)
    }
    readonly property real contentWidth: root.columns.reduce((a, c) => a + c.width, 0) + Theme.dp(root.folder.mode === "search" ? 16 : 12)

    function reveal(i: int): void { list.reveal(i) }
    function step(from: int, key: int): int { return list.step(from, key) }
    // Right opens the folder in place, then steps into it; Left folds it, then climbs to the folder it is in.
    function lateral(key: int): bool {
        const f = root.folder, i = f.current, e = f.all[i]
        if (!f.tree || !e) return false
        if (key === Qt.Key_Right) {
            if (!e.dir) return true
            if (!f.isOpen(e.path)) f.open(e.path)
            else if ((f.all[i + 1]?.depth ?? 0) > e.depth) f.only(i + 1)
            return true
        }
        if (e.dir && f.isOpen(e.path)) { f.close(e.path); return true }
        for (let k = i - 1; e.depth > 0 && k >= 0; k--) if (f.all[k].depth < e.depth) { f.only(k); break }
        return true
    }

    // ---- headings
    Item {
        id: head
        width: parent.width
        height: Theme.dp(32)
        clip: true
        Row {
            x: Theme.dp(6) - list.contentX
            height: parent.height
            Repeater {
                model: root.columns
                delegate: Item {
                    id: col
                    required property var modelData
                    required property int index
                    readonly property string sortKey: root.sortable[modelData.key] ?? ""
                    readonly property bool sorted: col.sortKey.length > 0 && (root.folder.mode === "search" ? root.folder.searchSortKey : root.folder.sortKey) === col.sortKey
                    width: modelData.width
                    height: head.height
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: Theme.dp(3)
                        radius: Theme.round(7)
                        color: colMouse.pressed ? Theme.fillPress : colMouse.containsMouse && col.sortKey.length > 0 ? Theme.fill : "transparent"
                    }
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        x: col.modelData.key === "size" ? parent.width - width - Theme.dp(12) : (col.index === 0 ? Theme.dp(root.folder.tree ? 28 : 10) + root.iconSize + root.nameInset : Theme.dp(10))
                        spacing: Theme.dp(4)
                        layoutDirection: col.modelData.key === "size" ? Qt.RightToLeft : Qt.LeftToRight
                        Caption {
                            width: Math.min(implicitWidth, Math.max(0, col.width - Theme.dp(col.sorted ? 39 : 22) - (col.index === 0 ? Theme.dp(root.folder.tree ? 18 : 0) + root.iconSize + root.nameInset : 0)))
                            text: root.titles[col.modelData.key] ?? col.modelData.key
                            color: col.sorted ? Theme.ink : Theme.ink3
                        }
                        Glyph {
                            visible: col.sorted
                            anchors.verticalCenter: parent.verticalCenter
                            name: (root.folder.mode === "search" ? root.folder.searchDesc : root.folder.desc) ? "arrow_downward" : "arrow_upward"
                            size: Theme.dp(13)
                            weight: 600
                            color: Theme.ink2
                        }
                    }
                    MouseArea {
                        id: colMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.LeftButton) { if (col.sortKey.length > 0) root.pane.browser.actions.sortBy(col.sortKey); return }
                            const p = colMouse.mapToItem(root.pane.browser.stage, mouse.x, mouse.y)
                            const entries = root.pane.browser.actions.columnEntries()
                            if (entries.length > 0) root.pane.browser.menus.open(entries, p.x, p.y)
                        }
                    }
                    MouseArea {
                        visible: col.index > 0
                        x: 0
                        width: Theme.dp(8)
                        height: parent.height
                        z: 2
                        cursorShape: Qt.SplitHCursor
                        property real startX: 0
                        property real startW: 0
                        property real pendingWidth: 0
                        onPressed: mouse => {
                            startX = mapToItem(head, mouse.x, 0).x
                            startW = col.modelData.width
                            pendingWidth = startW
                            root.resizeGuide = col.mapToItem(head, 0, 0).x
                        }
                        onPositionChanged: mouse => {
                            if (!pressed) return
                            pendingWidth = Math.max(Theme.dp(64), startW - (mapToItem(head, mouse.x, 0).x - startX))
                            root.resizeGuide = col.mapToItem(head, 0, 0).x + startW - pendingWidth
                        }
                        onReleased: {
                            const key = col.modelData.key
                            const width = pendingWidth
                            root.resizeGuide = -1
                            if (Math.abs(width - startW) >= 1) {
                                root.setColumnWidth(key, width)
                                root.saveColumnWidths()
                            }
                        }
                        onCanceled: root.resizeGuide = -1
                        onDoubleClicked: {
                            const key = col.modelData.key
                            root.resizeGuide = -1
                            root.setColumnWidth(key, null)
                            root.saveColumnWidths()
                        }
                    }
                    Rectangle {
                        visible: col.index > 0
                        x: 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1
                        height: parent.height * 0.42
                        color: Theme.line
                    }
                }
            }
        }
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line }
        Rectangle {
            visible: root.resizeGuide >= 0
            x: Math.max(0, Math.min(head.width - width, root.resizeGuide))
            width: Math.max(1, Theme.dp(1))
            height: head.height
            color: Theme.ink2
            z: 3
        }
    }

    Item {
        id: body
        anchors.top: head.bottom
        anchors.bottom: parent.bottom
        width: parent.width

        Band {
            anchors.fill: parent
            pane: root.pane
            view: list
            indicesIn: list.indicesIn
            rowAt: list.indexAt
        }

        Board {
            id: list
            anchors.fill: parent
            pane: root.pane
            padTop: list.groups.length > 0 ? 0 : Theme.dp(4)
            contentWidth: Math.max(list.width, root.contentWidth)
            cellWidth: list.contentWidth
            cellHeight: root.rowHeight
            headHeight: Theme.dp(root.compact ? 32 : 38)
            headInset: Theme.dp(16)
            groups: root.pane.groups
            flickableDirection: Flickable.AutoFlickDirection
            onMovementStarted: root.folder.autoSearchSelection = false
            delegate: Line {
                board: list
                pane: root.pane
                columns: root.columns
                iconSize: root.iconSize
                compact: root.compact
                width: list.cellWidth
                height: root.rowHeight
            }
            QQC.ScrollBar.horizontal: Scroller { orientation: Qt.Horizontal }
        }
    }
}
