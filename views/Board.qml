import QtQuick
import QtQuick.Controls.Basic as QQC
import qs.services
import qs.kit

// Where every view lays its entries out: rows of one or many, under headings when the place is grouped. Each row's
// height is known before it is drawn, so the bar, a band and a jump land exactly, and only what is in sight is built:
// a few delegates are handed from entry to entry as the board scrolls.
Flickable {
    id: root
    required property var pane
    readonly property var folder: root.pane.folder
    property var entries: root.folder.all
    // Built with a `slot` role; it shows entry at(slot) and places itself with xOf, yOf and widthOf.
    property Component delegate
    property int columns: 1
    property real cellWidth: root.width / Math.max(1, root.columns)
    property real cellHeight: Theme.dp(34)
    // What an entry draws starts this far inside its cell: a band that only grazes the gap leaves it out.
    property real insetX: 0
    property real insetY: 0
    property real padX: 0
    property real padTop: 0
    property real padBottom: Theme.dp(24)
    // Rows as wide as the board, each entry as wide as its picture: (entry) => width over height, or null.
    property var ratioOf: null
    property real gap: 0
    // [{ from, title }] in order, or none.
    property var groups: []
    property real headHeight: Theme.dp(40)
    property real headInset: Theme.dp(12)

    signal rested()

    clip: true
    boundsBehavior: Flickable.StopAtBounds
    acceptedButtons: Qt.NoButton

    property var rowY: []
    property var rowH: []
    property var rowFrom: []
    property var heads: []
    // With ratioOf: where each entry starts and how wide it is.
    property var cellX: []
    property var cellW: []
    property real laidWidth: 0

    onEntriesChanged: root.layout()
    onColumnsChanged: root.layout()
    onCellHeightChanged: root.layout()
    onCellWidthChanged: root.layout()
    onGroupsChanged: root.layout()
    onRatioOfChanged: root.layout()
    onWidthChanged: if (root.ratioOf) root.layout()
    Component.onCompleted: { root.live = true; root.layout() }
    property bool live: false

    function layout(): void {
        if (!root.live || root.width <= 0) return
        // What is at the top stays at the top through a zoom, a new width or pictures that turn out taller.
        const keepAt = root.contentY > root.padTop && root.rowFrom.length > 0 ? root.rowFrom[root.rowAt(root.contentY)] : -1
        const keepBy = keepAt >= 0 ? root.contentY - root.rowY[root.rowAt(root.contentY)] : 0
        const list = root.entries, n = list.length
        const ys = [], hs = [], froms = [], heads = [], xs = [], ws = []
        const groups = root.groups.length > 0 && n > 0 ? root.groups : [{ from: 0, title: "" }]
        const inner = root.width - 2 * root.padX
        const per = Math.max(1, root.columns)
        let y = root.padTop
        for (let g = 0; g < groups.length; g++) {
            const from = groups[g].from
            const end = g + 1 < groups.length ? groups[g + 1].from : n
            if (end <= from) continue
            if (groups[g].title.length > 0) {
                heads.push({ title: groups[g].title, y: y, from: from, count: end - from })
                y += root.headHeight
            }
            if (root.ratioOf) {
                let i = from
                while (i < end) {
                    let sum = 0, k = i
                    while (k < end && (sum * root.cellHeight + (k - i - 1) * root.gap < inner || k === i)) { sum += root.ratioOf(list[k]); k++ }
                    // The entry that overflows stays out when leaving it leaves the row nearer its height.
                    const full = sum * root.cellHeight + (k - i - 1) * root.gap >= inner
                    if (full && k - i > 1) {
                        const last = root.ratioOf(list[k - 1])
                        const over = (inner - (k - i - 1) * root.gap) / sum
                        const under = (inner - (k - i - 2) * root.gap) / (sum - last)
                        if (under - root.cellHeight < root.cellHeight - over) { sum -= last; k-- }
                    }
                    const h = Math.round(full ? Math.min(root.cellHeight * 1.7, (inner - (k - i - 1) * root.gap) / sum) : root.cellHeight)
                    ys.push(y); hs.push(h + root.gap); froms.push(i)
                    let x = root.padX
                    for (let c = i; c < k; c++) {
                        // The last of a full row takes what rounding left, so the wall ends in a straight edge.
                        const w = full && c === k - 1 && h < root.cellHeight * 1.7 ? root.width - root.padX - x : Math.min(inner, Math.round(root.ratioOf(list[c]) * h))
                        xs.push(x); ws.push(w)
                        x += w + root.gap
                    }
                    y += h + root.gap
                    i = k
                }
            } else for (let i = from; i < end; i += per) {
                ys.push(y); hs.push(root.cellHeight); froms.push(i)
                y += root.cellHeight
            }
        }
        root.rowY = ys
        root.rowH = hs
        root.rowFrom = froms
        root.cellX = xs
        root.cellW = ws
        root.heads = heads
        root.contentHeight = y + root.padBottom
        if (keepAt >= 0 && root.rowFrom.length > 0) {
            const r = root.rowOf(Math.min(keepAt, n - 1))
            root.contentY = Math.max(0, Math.min(root.rowY[r] + Math.min(keepBy, root.rowH[r]), root.contentHeight - root.height))
        } else if (root.contentY > Math.max(0, root.contentHeight - root.height)) root.contentY = Math.max(0, root.contentHeight - root.height)
        root.look()
    }

    // The last value of a rising list that is not past v.
    function seek(list: var, v: real): int {
        let lo = 0, hi = list.length - 1
        while (lo < hi) {
            const mid = (lo + hi + 1) >> 1
            if (list[mid] <= v) lo = mid
            else hi = mid - 1
        }
        return lo
    }
    function rowAt(y: real): int { return root.seek(root.rowY, y) }
    function rowOf(i: int): int { return root.seek(root.rowFrom, i) }
    function rowEnd(r: int): int { return (r + 1 < root.rowFrom.length ? root.rowFrom[r + 1] : root.entries.length) - 1 }
    function xOf(i: int): real {
        if (i < 0) return 0
        if (root.ratioOf) return root.cellX[i] ?? 0
        return root.padX + (i - (root.rowFrom[root.rowOf(i)] ?? 0)) * root.cellWidth
    }
    function yOf(i: int): real { return i < 0 ? 0 : root.rowY[root.rowOf(i)] ?? 0 }
    function widthOf(i: int): real { return root.ratioOf ? root.cellW[i] ?? 0 : root.cellWidth }
    function heightOf(i: int): real { return root.ratioOf && i >= 0 ? (root.rowH[root.rowOf(i)] ?? root.gap) - root.gap : root.cellHeight }

    // ---- what is in sight, and a bit past it
    property int first: 0
    property int last: -1
    function look(): void {
        if (root.rowY.length === 0 || root.height <= 0) { root.last = -1; return }
        const spare = Math.max(root.cellHeight, root.height * 0.35)
        const a = root.rowFrom[root.rowAt(root.contentY - spare)]
        const b = root.rowEnd(root.rowAt(root.contentY + root.height + spare))
        const need = b - a + 1
        if (need > slots.count) for (let k = slots.count, to = need + Math.min(24, root.columns * 2); k < to; k++) slots.append({ slot: k })
        root.first = a
        root.last = b
    }
    onContentYChanged: root.look()
    onHeightChanged: root.look()
    function at(slot: int): int {
        const n = slots.count
        const i = root.first + ((slot - root.first) % n + n) % n
        return i <= root.last ? i : -1
    }
    ListModel { id: slots }
    Repeater {
        id: cells
        model: slots
        delegate: root.delegate
    }
    function itemAtIndex(i: int): Item {
        if (i < root.first || i > root.last || slots.count === 0) return null
        return cells.itemAt(i % slots.count)
    }

    // ---- headings: each over its group, and the group on screen's own kept in sight over its rows
    readonly property int nowHead: { void root.contentY; return root.heads.length === 0 ? -1 : root.seek(root.heads.map(h => h.y), root.contentY) }
    Repeater {
        model: {
            if (root.nowHead < 0) return 0
            let n = 1
            const end = root.contentY + root.height
            for (let k = root.nowHead + 1; k < root.heads.length && root.heads[k].y < end; k++) n++
            return Math.max(n, 6)
        }
        delegate: Rectangle {
            id: head
            required property int index
            readonly property int at: root.nowHead + head.index
            readonly property var group: root.heads[head.at] ?? null
            readonly property bool stuck: head.index === 0 && !!head.group && root.contentY > head.group.y
            visible: !!head.group
            z: 6
            x: root.contentX
            y: !head.group ? 0 : head.index > 0 ? head.group.y : Math.min(Math.max(head.group.y, root.contentY), (root.heads[head.at + 1]?.y ?? root.contentHeight) - height)
            width: root.width
            height: root.headHeight
            color: head.stuck ? Theme.canvas : "transparent"
            MouseArea { anchors.fill: parent; enabled: head.stuck; onClicked: root.contentY = head.group.y }
            Txt {
                id: title
                x: root.headInset
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Theme.dp(9)
                width: Math.min(implicitWidth, parent.width - x - Theme.dp(64))
                text: head.group ? head.group.title : ""
                size: Theme.row
                strong: true
            }
            Txt {
                anchors.left: title.right
                anchors.leftMargin: Theme.dp(8)
                anchors.baseline: title.baseline
                text: head.group ? Fmt.num(head.group.count, 0) : ""
                size: Theme.small
                color: Theme.ink3
                font.features: { "tnum": 1 }
            }
            Rectangle { visible: head.stuck; anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line }
        }
    }

    // ---- going to an entry
    function positionViewAtBeginning(): void { root.contentY = 0 }
    function reveal(i: int): void {
        if (i < 0 || root.rowY.length === 0) return
        const r = root.rowOf(i)
        const lead = root.heads.length > 0 ? root.headHeight : root.padTop
        const top = root.rowY[r] - lead, bottom = root.rowY[r] + root.rowH[r]
        const max = Math.max(0, root.contentHeight - root.height)
        if (top < root.contentY) root.contentY = Math.max(0, top)
        else if (bottom > root.contentY + root.height) root.contentY = Math.min(max, bottom - root.height + Theme.dp(4))
    }
    // The next entry for a key: along a row, or the nearest one a row up or down.
    function step(from: int, key: int): int {
        const n = root.entries.length
        if (n === 0) return -1
        switch (key) {
        case Qt.Key_Left: return root.columns > 1 || root.ratioOf ? Math.max(0, from - 1) : -1
        case Qt.Key_Right: return root.columns > 1 || root.ratioOf ? Math.min(n - 1, from + 1) : -1
        case Qt.Key_Up: return from < 0 ? 0 : root.across(from, -1)
        case Qt.Key_Down: return from < 0 ? 0 : root.across(from, 1)
        case Qt.Key_PageUp: return root.page(from, -1)
        case Qt.Key_PageDown: return root.page(from, 1)
        }
        return -1
    }
    function inRow(r: int, x: real): int {
        let best = root.rowFrom[r], gap = Infinity
        for (let i = root.rowFrom[r]; i <= root.rowEnd(r); i++) {
            const d = Math.abs(root.xOf(i) + root.widthOf(i) / 2 - x)
            if (d < gap) { gap = d; best = i }
        }
        return best
    }
    function across(from: int, way: int): int {
        const r = root.rowOf(from) + way
        if (r < 0 || r >= root.rowFrom.length) return from
        return root.inRow(r, root.xOf(from) + root.widthOf(from) / 2)
    }
    function page(from: int, way: int): int {
        if (from < 0) return 0
        const r = root.rowOf(from)
        let to = root.rowAt(root.rowY[r] + way * Math.max(root.cellHeight, root.height - root.cellHeight))
        if (to === r) to = Math.max(0, Math.min(root.rowFrom.length - 1, r + way))
        if (way > 0 && r === root.rowFrom.length - 1) return root.entries.length - 1
        if (way < 0 && r === 0) return 0
        return root.inRow(to, root.xOf(from) + root.widthOf(from) / 2)
    }
    function indexAt(x: real, y: real): int {
        if (root.rowY.length === 0) return -1
        const r = root.rowAt(y)
        if (y < root.rowY[r] || y >= root.rowY[r] + root.rowH[r]) return -1
        for (let i = root.rowFrom[r]; i <= root.rowEnd(r); i++) if (x >= root.xOf(i) && x < root.xOf(i) + root.widthOf(i)) return i
        return -1
    }
    function indicesIn(x1: real, y1: real, x2: real, y2: real): var {
        const out = []
        for (let r = root.rowY.length > 0 ? root.rowAt(y1) : 1; r < root.rowY.length && root.rowY[r] + root.insetY <= y2; r++) {
            if (root.rowY[r] + root.rowH[r] - root.insetY < y1) continue
            for (let i = root.rowFrom[r]; i <= root.rowEnd(r); i++) {
                const x = root.xOf(i)
                if (x2 >= x + root.insetX && x1 <= x + root.widthOf(i) - root.insetX) out.push(i)
            }
        }
        return out
    }

    Timer { id: rest; interval: 160; onTriggered: root.rested() }
    onMovementEnded: rest.restart()
    onFirstChanged: rest.restart()

    QQC.ScrollBar.vertical: Scroller {
        id: bar
        // Dragged through a grouped place, the bar says which group it passes.
        Rectangle {
            visible: bar.pressed && root.nowHead >= 0
            anchors.right: parent.left
            anchors.rightMargin: Theme.dp(8)
            y: Math.max(0, Math.min(bar.height - height, bar.position * bar.height + bar.size * bar.height / 2 - height / 2))
            width: passing.width + Theme.dp(24)
            height: Theme.dp(34)
            radius: Theme.pill(height)
            color: Theme.solid
            Txt { id: passing; anchors.centerIn: parent; text: root.heads[root.nowHead]?.title ?? ""; size: Theme.body; strong: true; color: Theme.solidInk }
        }
    }
}
