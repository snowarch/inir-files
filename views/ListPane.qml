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
        return ["name", "mtime", "size", "kind"]
    }
    readonly property var titles: ({ name: I18n.tr("Name"), size: I18n.tr("Size"), mtime: I18n.tr("Modified"), kind: I18n.tr("Kind"),
        origin: I18n.tr("Original location"), deleted: I18n.tr("Deleted"), where: I18n.tr("Location"), snippet: I18n.tr("Match") })
    readonly property var sortable: ({ name: "name", size: "size", mtime: "mtime", kind: "kind" })
    readonly property var defaults: ({ size: 132, mtime: 176, kind: 190, origin: 240, deleted: 150, where: 260, snippet: 320 })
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
        return [{ key: "name", width: Math.max(least, room()) }].concat(rest)
    }
    readonly property real contentWidth: root.columns.reduce((a, c) => a + c.width, 0) + Theme.dp(root.folder.mode === "search" ? 16 : 12)

    function reveal(i: int): void { if (i >= 0) list.positionViewAtIndex(i, ListView.Contain) }
    function step(from: int, key: int): int {
        const per = Math.max(1, Math.floor(list.height / root.rowHeight) - 1)
        switch (key) {
        case Qt.Key_Up: return from < 0 ? 0 : from - 1
        case Qt.Key_Down: return from + 1
        case Qt.Key_PageUp: return Math.max(0, from - per)
        case Qt.Key_PageDown: return Math.min(list.count - 1, from + per)
        }
        return -1
    }
    function indicesIn(x1: real, y1: real, x2: real, y2: real): var {
        const out = []
        for (let i = Math.max(0, Math.floor(y1 / root.rowHeight)); i <= Math.floor(y2 / root.rowHeight) && i < list.count; i++) out.push(i)
        return out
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
                        x: col.modelData.key === "size" ? parent.width - width - Theme.dp(12) : (col.index === 0 ? Theme.dp(10) + root.iconSize + root.nameInset : Theme.dp(10))
                        spacing: Theme.dp(4)
                        layoutDirection: col.modelData.key === "size" ? Qt.RightToLeft : Qt.LeftToRight
                        Caption {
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
                        enabled: col.sortKey.length > 0
                        onClicked: root.pane.browser.actions.sortBy(col.sortKey)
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
            indicesIn: root.indicesIn
            rowAt: (x, y) => list.indexAt(x, y)
        }

        ListView {
            id: list
            anchors.fill: parent
            topMargin: Theme.dp(4)
            bottomMargin: Theme.dp(24)
            clip: true
            acceptedButtons: Qt.NoButton
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.AutoFlickDirection
            contentWidth: root.contentWidth
            cacheBuffer: Math.max(0, root.rowHeight * (root.folder.mode === "search" ? 4 : 12))
            reuseItems: true
            model: root.folder.model
            currentIndex: -1
            onMovementStarted: root.folder.autoSearchSelection = false
            delegate: Line {
                pane: root.pane
                columns: root.columns
                iconSize: root.iconSize
                compact: root.compact
                width: Math.max(list.width, root.contentWidth)
                height: root.rowHeight
            }
            QQC.ScrollBar.vertical: Scroller {}
            QQC.ScrollBar.horizontal: Scroller { orientation: Qt.Horizontal }
        }
    }
}
