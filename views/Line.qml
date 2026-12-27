import QtQuick
import qs.services
import qs.kit

// One entry of the list: its picture and name, then the columns the place shows. Chosen, the row takes the selection's
// tint; chosen rows next to each other join into one plate, rounded only at its ends.
Item {
    id: root
    required property int slot
    required property var board
    readonly property int index: root.board.at(root.slot)
    readonly property var entry: root.folder.all[root.index] ?? root.folder.blank
    readonly property string path: root.entry.path
    readonly property string name: root.entry.name
    readonly property bool dir: root.entry.dir
    visible: root.index >= 0
    x: root.board.xOf(root.index)
    y: root.board.yOf(root.index)
    readonly property real size: root.entry.size
    readonly property real mtime: root.entry.mtime
    readonly property int items: root.entry.items
    readonly property string comment: root.entry.comment
    readonly property string origin: root.entry.origin
    readonly property real deleted: root.entry.deleted
    readonly property string snippet: root.entry.snippet
    readonly property bool link: root.entry.link
    // How deep under a folder opened in place, and the room its mark takes before the picture.
    readonly property int depth: root.entry.depth
    readonly property real step: root.folder.tree ? Theme.dp(18) : 0
    readonly property bool unfolded: { void root.folder.all; return root.dir && root.folder.isOpen(root.path) }
    property var pane
    property var columns: []
    property real iconSize: Theme.dp(20)
    property bool compact: false

    readonly property var folder: root.pane.folder
    readonly property bool chosen: { void root.folder.selRev; return root.index >= 0 && root.folder.isSel(root.path) }
    readonly property bool focused: root.pane.activeFocus && root.folder.current === root.index && !root.chosen
    readonly property bool lit: root.pane.active
    readonly property bool renaming: root.index >= 0 && root.pane.browser.renaming === root.path
    readonly property bool cut: { void root.pane.browser.actions.clipRev; return root.pane.browser.actions.isCut(root.path) }
    readonly property real nameWidth: root.columns.length > 0 ? root.columns[0].width : root.width
    property bool pointerMoved: false
    readonly property bool hovered: hit.containsMouse && root.pointerMoved
    readonly property bool searchResult: root.folder.mode === "search"
    readonly property bool joinUp: { void root.folder.selRev; const e = root.folder.all[root.index - 1]; return root.chosen && !!e && root.folder.isSel(e.path) }
    readonly property bool joinDown: { void root.folder.selRev; const e = root.folder.all[root.index + 1]; return root.chosen && !!e && root.folder.isSel(e.path) }
    property bool dropping: false
    // Handed to another entry as the view scrolls, it leaves with nothing of the last one's.
    onPathChanged: { root.dropping = false; root.pointerMoved = false; spring.stop() }

    function value(key: string): string {
        switch (key) {
        case "size":
            if (root.dir && Prefs.get("folderSizes")) { void Core.factRev; const s = Core.folderSize(root.path); return s >= 0 ? Fmt.size(s) : s === -1 ? "…" : "" }
            return root.dir ? (root.items >= 0 ? Fmt.items(root.items) : "") : Fmt.size(root.size)
        case "mtime": return Fmt.when(root.mtime)
        case "kind": return Theme.say(root.comment.length > 0 ? root.comment : root.entry.kind)
        case "origin": return Fmt.pretty(Fmt.parent(root.origin))
        case "deleted": return Fmt.when(root.deleted)
        case "where": {
            // Below the place searched, the way down from it reads shorter than the whole path.
            const dir = Fmt.parent(root.path)
            const top = root.folder.searchRoot
            if (root.folder.mode !== "search" || top.length === 0 || (dir !== top && !dir.startsWith(top.endsWith("/") ? top : top + "/"))) return Fmt.pretty(dir)
            const head = top === "/" ? "/" : Fmt.name(top)
            const rest = dir.slice(top.length).replace(/^\//, "")
            return rest.length === 0 ? head : root.folder.scope === "indexed" ? "/" + rest : rest
        }
        case "snippet": return root.snippet
        case "ext": { const n = Fmt.stem(root.name); return root.dir || n >= root.name.length ? "" : root.name.slice(n + 1).toLowerCase() }
        case "mode": return "rwxrwxrwx".split("").map((c, i) => root.entry.mode & (256 >> i) ? c : "-").join("")
        }
        if (root.index < 0) return ""
        void Core.factRev
        const f = Core.fact(root.entry)
        if (!f) return ""
        switch (key) {
        case "title": case "artist": case "album": return f[key] ?? ""
        case "length": return f.length > 0 ? Fmt.duration(f.length) : ""
        case "dimensions": return f.width > 0 ? f.width + " × " + f.height : ""
        }
        return ""
    }

    Rectangle {
        readonly property real r: Theme.round(root.compact ? 4 : 8)
        // The chosen row's mark in the families that draw one at its start.
        Rectangle { visible: root.chosen && (Theme.waffle || Theme.boxed); anchors.verticalCenter: parent.verticalCenter; width: Theme.dp(Theme.waffle ? 3 : 2); height: Theme.waffle ? Math.min(Theme.dp(16), parent.height * 0.5) : parent.height; radius: Theme.waffle ? width / 2 : 0; color: Theme.accent }
        anchors.fill: parent
        anchors.leftMargin: Theme.dp(6)
        anchors.rightMargin: Theme.dp(6)
        topLeftRadius: root.joinUp ? 0 : r
        topRightRadius: root.joinUp ? 0 : r
        bottomLeftRadius: root.joinDown ? 0 : r
        bottomRightRadius: root.joinDown ? 0 : r
        color: root.dropping ? Theme.selectionHover : root.chosen ? (root.lit ? (root.hovered ? Theme.selectionHover : Theme.selection) : Theme.fillPress) : root.focused ? Theme.selection : root.hovered ? Theme.fill : "transparent"
        Behavior on color { ColorAnimation { duration: Theme.hoverMs } }
    }

    Row {
        x: Theme.dp(6)
        height: parent.height
        Item {
            width: root.nameWidth - Theme.dp(6)
            height: parent.height
            Loader {
                id: icon
                // However deep, the name keeps some room.
                x: Theme.dp(10) + Math.min(root.step * (root.depth + 1), Math.max(root.step, root.nameWidth - root.iconSize - Theme.dp(120)))
                y: Math.round((parent.height - height) / 2)
                width: root.iconSize
                height: width
                sourceComponent: root.compact ? symbolic : fullIcon
            }
            Glyph {
                id: turn
                visible: root.step > 0 && root.dir
                x: icon.x - width - Theme.dp(2)
                anchors.verticalCenter: parent.verticalCenter
                name: "chevron_right"
                size: Theme.dp(16)
                color: Theme.ink3
                rotation: root.unfolded ? 90 : 0
            }
            Component {
                id: symbolic
                Glyph {
                    size: root.iconSize
                    name: root.entry.broken ? "link_off" : root.link ? "link" : root.dir ? "folder" : ({
                        image: "image", video: "movie", audio: "music_note",
                        document: "description", pdf: "picture_as_pdf", text: "description",
                        code: "code", archive: "folder_zip", disk: "hard_drive",
                        font: "font_download", app: "apps", executable: "terminal"
                    })[root.entry.kind] ?? "draft"
                    color: root.chosen ? Theme.ink : Theme.ink2
                    opacity: root.cut ? 0.5 : root.entry.hidden ? 0.62 : 1
                }
            }
            Component {
                id: fullIcon
                FileIcon {
                    size: root.iconSize
                    entry: root.entry
                    dim: root.cut
                }
            }
            Loader {
                id: words
                active: !root.renaming
                anchors.left: icon.right
                anchors.leftMargin: Theme.dp(root.compact ? 8 : 12)
                anchors.right: parent.right
                anchors.rightMargin: Theme.dp(8)
                y: Math.round((parent.height - height) / 2)
                sourceComponent: root.searchResult ? searchWords : plainName
            }
            Component {
                id: plainName
                Txt {
                    text: root.name.replace(/\n/g, " ")
                    size: root.compact ? Theme.body : Theme.row
                    opacity: root.cut ? 0.6 : 1
                    elide: Text.ElideMiddle
                }
            }
            Component {
                id: searchWords
                Column {
                    spacing: root.compact ? 0 : Theme.dp(2)
                    MatchText {
                        width: parent.width
                        value: root.name
                        selected: root.chosen
                        query: root.folder.content ? "" : root.folder.query
                        size: root.compact ? Theme.body : Theme.row
                        opacity: root.cut ? 0.6 : 1
                    }
                    Txt {
                        width: parent.width
                        text: root.value("where")
                        size: root.compact ? Theme.caption : Theme.small
                        color: Theme.ink2
                        elide: Text.ElideMiddle
                    }
                    Loader {
                        width: parent.width
                        active: root.folder.content && root.snippet.length > 0
                        visible: active
                        sourceComponent: MatchText {
                            value: (root.entry.line > 0 ? I18n.tr("Line %1", Fmt.num(root.entry.line, 0)) + " · " : "") + root.snippet
                            query: root.folder.query
                            literal: true
                            selected: root.chosen
                            elideMode: Text.ElideRight
                            size: root.compact ? Theme.caption : Theme.small
                            color: Theme.ink2
                        }
                    }
                }
            }
            Loader {
                active: root.renaming
                anchors.left: icon.right
                anchors.leftMargin: Theme.dp(6)
                anchors.right: parent.right
                anchors.rightMargin: Theme.dp(8)
                anchors.verticalCenter: parent.verticalCenter
                sourceComponent: NameEdit {
                    name: root.name
                    onDone: name => root.pane.browser.actions.renameTo(root.path, name)
                    onCancelled: root.pane.browser.actions.renameCancelled(root.pane)
                }
            }
        }
        Repeater {
            model: root.columns.slice(1)
            delegate: Item {
                required property var modelData
                width: modelData.width
                height: root.height
                Txt {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.dp(10)
                    anchors.rightMargin: Theme.dp(12)
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: modelData.key === "size" ? Text.AlignRight : Text.AlignLeft
                    text: {
                        const key = modelData.key
                        if ((key === "mtime" || key === "deleted") && (root.compact || width < Theme.dp(144))) return Fmt.whenShort(key === "mtime" ? root.mtime : root.deleted)
                        if (key === "size" && !root.dir && root.size >= 0 && root.size < 1000 && (root.compact || width < Theme.dp(72))) return Fmt.num(root.size, 0) + " B"
                        return root.value(key)
                    }
                    size: root.compact ? Theme.small : Theme.body
                    color: Theme.ink2
                    font.family: modelData.key === "snippet" ? Theme.mono : Theme.sans
                    font.features: modelData.key === "size" || modelData.key === "mtime" || modelData.key === "deleted" ? { "tnum": 1 } : {}
                    elide: modelData.key === "where" || modelData.key === "origin" ? Text.ElideMiddle : Text.ElideRight
                }
            }
        }
    }

    MouseArea {
        id: hit
        anchors.fill: parent
        hoverEnabled: true
        onPositionChanged: root.pointerMoved = true
        onExited: root.pointerMoved = false
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        drag.target: root.renaming || hit.turned ? null : proxy
        drag.threshold: Theme.dp(8)
        drag.onActiveChanged: { if (drag.active) root.pane.carry(); else { proxy.x = 0; proxy.y = 0 } }
        onPressed: mouse => {
            // Search results are actionable across the whole row; ordinary folders retain band selection from other columns.
            if ((!root.searchResult && mouse.x > root.nameWidth) || root.renaming) { mouse.accepted = false; return }
            hit.turned = mouse.button === Qt.LeftButton && turn.visible && mouse.x < Theme.dp(6) + icon.x && mouse.x >= turn.x
            if (hit.turned) {
                root.pane.activate()
                if (root.unfolded) root.folder.close(root.path)
                else root.folder.open(root.path)
                return
            }
            root.pane.pressItem(root.index, mouse, hit)
            if (mouse.button === Qt.LeftButton) root.pane.ready(icon, root.iconSize)
        }
        // The press fell on the mark that opens a folder in place.
        property bool turned: false
        onReleased: mouse => { if (hit.turned) return; if (!drag.active) root.pane.releaseItem(root.index, mouse) }
        onDoubleClicked: mouse => { if (mouse.button === Qt.LeftButton && !hit.turned && !Prefs.get("singleClick")) root.pane.openItem(root.index, false) }
        onClicked: mouse => { if (mouse.button === Qt.MiddleButton) root.pane.openItem(root.index, true) }
        Hold { onHeld: at => { if ((root.searchResult || at.x <= root.nameWidth) && !root.renaming) root.pane.holdItem(root.index, at, hit) } }
    }

    // What the press moves past the threshold; the drag itself rides on the pane.
    Item { id: proxy }

    DropArea {
        width: root.nameWidth
        height: root.height
        enabled: root.dir && root.folder.mode !== "trash"
        onEntered: drag => {
            if (!drag.hasUrls || root.pane.browser.actions.dropRefused(drag.urls, root.path)) { drag.accepted = false; return }
            root.dropping = true
            spring.restart()
        }
        onExited: { root.dropping = false; spring.stop() }
        onDropped: drop => {
            root.dropping = false
            spring.stop()
            root.pane.browser.actions.drop(drop, root.path)
        }
    }
    Timer {
        id: spring
        interval: 900
        onTriggered: { root.dropping = false; root.folder.go(root.path) }
    }
}
