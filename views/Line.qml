import QtQuick
import qs.services
import qs.kit

// One entry of the list: its picture and name, then the columns the place shows. Chosen, the row takes the selection's
// tint; chosen rows next to each other join into one plate, rounded only at its ends.
Item {
    id: root
    required property int index
    required property var model
    required property string path
    required property string name
    required property bool dir
    required property real size
    required property real mtime
    required property int items
    required property string comment
    required property string origin
    required property real deleted
    required property string snippet
    required property string target
    required property bool link
    property var pane
    property var columns: []
    property real iconSize: Theme.dp(20)
    property bool compact: false

    readonly property var folder: root.pane.folder
    readonly property bool chosen: { void root.folder.selRev; return root.folder.isSel(root.path) }
    readonly property bool focused: root.pane.activeFocus && root.folder.current === root.index && !root.chosen
    readonly property bool lit: root.pane.active
    readonly property bool renaming: root.pane.browser.renaming === root.path
    readonly property bool cut: { void root.pane.browser.actions.clipRev; return root.pane.browser.actions.isCut(root.path) }
    readonly property real nameWidth: root.columns.length > 0 ? root.columns[0].width : root.width
    property bool pointerMoved: false
    readonly property bool hovered: hit.containsMouse && root.pointerMoved
    onPathChanged: root.pointerMoved = false
    readonly property bool searchResult: root.folder.mode === "search"
    readonly property bool joinUp: { void root.folder.selRev; const e = root.folder.all[root.index - 1]; return root.chosen && !!e && root.folder.isSel(e.path) }
    readonly property bool joinDown: { void root.folder.selRev; const e = root.folder.all[root.index + 1]; return root.chosen && !!e && root.folder.isSel(e.path) }
    property bool dropping: false
    // Rows are kept and handed to other entries as the list scrolls: one leaves with nothing of the last entry's.
    ListView.onPooled: { root.dropping = false; root.pointerMoved = false; spring.stop() }
    ListView.onReused: root.pointerMoved = false

    function value(key: string): string {
        switch (key) {
        case "size": return root.dir ? (root.items >= 0 ? Fmt.items(root.items) : "") : Fmt.size(root.size)
        case "mtime": return Fmt.when(root.mtime)
        case "kind": return Theme.say(root.comment.length > 0 ? root.comment : root.model.kind)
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
                x: Theme.dp(10)
                y: Math.round((parent.height - height) / 2)
                width: root.iconSize
                height: width
                sourceComponent: root.compact ? symbolic : fullIcon
            }
            Component {
                id: symbolic
                Glyph {
                    size: root.iconSize
                    name: root.model.broken ? "link_off" : root.link ? "link" : root.dir ? "folder" : ({
                        image: "image", video: "movie", audio: "music_note",
                        document: "description", pdf: "picture_as_pdf", text: "description",
                        code: "code", archive: "folder_zip", disk: "hard_drive",
                        font: "font_download", app: "apps", executable: "terminal"
                    })[root.model.kind] ?? "draft"
                    color: root.chosen ? Theme.ink : Theme.ink2
                    opacity: root.cut ? 0.5 : root.model.hidden ? 0.62 : 1
                }
            }
            Component {
                id: fullIcon
                FileIcon {
                    size: root.iconSize
                    entry: root.model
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
                    text: root.name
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
                            value: (root.model.line > 0 ? I18n.tr("Line %1", Fmt.num(root.model.line, 0)) + " · " : "") + root.snippet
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
        drag.target: root.renaming ? null : proxy
        drag.threshold: Theme.dp(8)
        drag.onActiveChanged: { if (drag.active) root.pane.carry(); else { proxy.x = 0; proxy.y = 0 } }
        onPressed: mouse => {
            // Search results are actionable across the whole row; ordinary folders retain band selection from other columns.
            if ((!root.searchResult && mouse.x > root.nameWidth) || root.renaming) { mouse.accepted = false; return }
            root.pane.pressItem(root.index, mouse, hit)
            if (mouse.button === Qt.LeftButton) root.pane.ready(icon, root.iconSize)
        }
        onReleased: mouse => { if (!drag.active) root.pane.releaseItem(root.index, mouse) }
        onDoubleClicked: mouse => { if (mouse.button === Qt.LeftButton && !Prefs.get("singleClick")) root.pane.openItem(root.index, false) }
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
