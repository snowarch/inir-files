import QtQuick
import QtQuick.Controls.Basic as QQC
import qs.services
import qs.kit

// Every key of the app, by what it is for. Typing looks for one by its name or by its keys.
Sheet {
    id: root
    cardWidth: Theme.dp(800)
    title: I18n.tr("Keyboard shortcuts")

    readonly property var groups: [
        { name: I18n.tr("Browsing"), rows: [
            [I18n.tr("Open"), "Enter"], [I18n.tr("Open in new tab"), "Ctrl+Enter"], [I18n.tr("Back"), "Backspace", "Alt+←"], [I18n.tr("Forward"), "Alt+→"],
            [I18n.tr("Enclosing folder"), "Alt+↑"], [I18n.tr("Home"), "Alt+Home"], [I18n.tr("Type a path"), "Ctrl+L"], [I18n.tr("Reload"), "F5", "Ctrl+R"],
            [I18n.tr("Command palette"), "Ctrl+K", "Ctrl+P"], [I18n.tr("Open in terminal"), "F4"], [I18n.tr("Add to bookmarks"), "Ctrl+B"]] },
        { name: I18n.tr("Search"), rows: [
            Prefs.typeAhead ? [I18n.tr("Search"), "Ctrl+F"] : [I18n.tr("Search"), "A…Z", "Ctrl+F"], [I18n.tr("Filter this folder"), "Ctrl+/"],
            [I18n.tr("Show in folder"), "Alt+Enter"], [I18n.tr("Close search"), "Esc"]] },
        { name: I18n.tr("Files"), rows: [
            [I18n.tr("New folder"), "Ctrl+Shift+N"], [I18n.tr("Copy"), "Ctrl+C"], [I18n.tr("Cut"), "Ctrl+X"], [I18n.tr("Paste"), "Ctrl+V"],
            [I18n.tr("Duplicate"), "Ctrl+D"], [I18n.tr("Copy path"), "Ctrl+Shift+C"], [I18n.tr("Rename"), "F2"], [I18n.tr("Move to trash"), "Delete"],
            [I18n.tr("Delete forever"), "Shift+Delete"], [I18n.tr("Properties"), "Alt+Enter"], [I18n.tr("Undo"), "Ctrl+Z"], [I18n.tr("Redo"), "Ctrl+Shift+Z", "Ctrl+Y"],
            [I18n.tr("Open the menu"), "Menu", "Shift+F10"], [I18n.tr("Analyze disk space"), "Ctrl+Shift+U"]] },
        { name: I18n.tr("Select"), rows: [
            [I18n.tr("Select all"), "Ctrl+A"], [I18n.tr("Extend the selection"), "Shift+↑ ↓"], [I18n.tr("Add or remove one"), "Ctrl+Space"],
            [I18n.tr("Invert selection"), "Ctrl+Shift+I"], [I18n.tr("Select by name"), "Ctrl+S"]] },
        { name: I18n.tr("View"), rows: [
            [I18n.tr("Grid"), "Ctrl+1"], [I18n.tr("List"), "Ctrl+2"], [I18n.tr("Columns"), "Ctrl+3"], [I18n.tr("Gallery"), "Ctrl+4"],
            [I18n.tr("Show in groups"), "Ctrl+Shift+G"], [I18n.tr("Everything inside"), "Ctrl+Shift+E"], [I18n.tr("Show hidden files"), "Ctrl+H"],
            [I18n.tr("Larger"), "Ctrl++"], [I18n.tr("Smaller"), "Ctrl+-"], [I18n.tr("Usual size"), "Ctrl+0"],
            [I18n.tr("Places"), "F9"], [I18n.tr("Preview"), "Ctrl+I"], [I18n.tr("Split view"), "F3"]] },
        { name: I18n.tr("Tabs and windows"), rows: [
            [I18n.tr("New tab"), "Ctrl+T"], [I18n.tr("Close tab"), "Ctrl+W"], [I18n.tr("Reopen closed tab"), "Ctrl+Shift+T"], [I18n.tr("Duplicate tab"), "Ctrl+Shift+D"],
            [I18n.tr("Next tab"), "Ctrl+Tab"], [I18n.tr("Previous tab"), "Ctrl+Shift+Tab"], [I18n.tr("Go to a tab"), "Alt+1…9"],
            [I18n.tr("Move left"), "Ctrl+Shift+PgUp"], [I18n.tr("Move right"), "Ctrl+Shift+PgDn"], [I18n.tr("Move tab to new window"), "Ctrl+Alt+W"],
            [I18n.tr("New window"), "Ctrl+N"], [I18n.tr("Close window"), "Ctrl+Q"], [I18n.tr("Settings"), "Ctrl+,"], [I18n.tr("Keyboard shortcuts"), "F1", "Ctrl+?"]] },
        { name: I18n.tr("Quick look"), rows: [
            [I18n.tr("Quick look"), "Space"], [I18n.tr("Previous"), "←"], [I18n.tr("Next"), "→"], [I18n.tr("Larger"), "+"], [I18n.tr("Smaller"), "-"], [I18n.tr("Usual size"), "0"],
            [I18n.tr("Slideshow"), "S"], [I18n.tr("Full screen"), "F"], [I18n.tr("Pages"), "PgUp", "PgDn"], [I18n.tr("Play") + " / " + I18n.tr("Pause"), "K"],
            [I18n.tr("Back 10 seconds"), "J"], [I18n.tr("Forward 10 seconds"), "L"], [I18n.tr("Mute"), "M"]] }
    ]
    function fold(s: string): string { return s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase() }
    readonly property var found: {
        const q = root.fold(field.text.trim())
        if (q.length === 0) return root.groups
        return root.groups.map(g => ({ name: g.name, rows: root.fold(g.name).includes(q) ? g.rows : g.rows.filter(r => r.some(w => root.fold(w).includes(q))) })).filter(g => g.rows.length > 0)
    }
    // Side by side with room for two: each group joins the shorter column.
    readonly property var columns: {
        if (root.room < Theme.dp(600)) return [root.found]
        const out = [[], []], tall = [0, 0]
        for (const g of root.found) {
            const i = tall[0] <= tall[1] ? 0 : 1
            out[i].push(g)
            tall[i] += g.rows.length + 1.5
        }
        return out
    }
    Component.onCompleted: Qt.callLater(field.focusAll)

    Field {
        id: field
        width: parent.width
        glyph: "search"
        placeholder: I18n.tr("Search")
        onEscaped: root.close()
        onEdited: flick.contentY = 0
        keyHandler: key => {
            const by = ({ [Qt.Key_Down]: Theme.dp(60), [Qt.Key_Up]: -Theme.dp(60), [Qt.Key_PageDown]: flick.height * 0.9, [Qt.Key_PageUp]: -flick.height * 0.9 })[key]
            if (by === undefined) return false
            flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, flick.contentY + by))
            return true
        }
    }
    Flickable {
        id: flick
        width: parent.width
        height: Math.max(Theme.dp(120), Math.min(sides.height, root.height - Theme.dp(250)))
        contentHeight: sides.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        QQC.ScrollBar.vertical: Scroller {}
        Row {
            id: sides
            spacing: Theme.dp(32)
            Repeater {
                model: root.columns
                Column {
                    id: side
                    required property var modelData
                    width: (flick.width - Theme.dp(12) - (root.columns.length - 1) * sides.spacing) / root.columns.length
                    spacing: Theme.dp(12)
                    Repeater {
                        model: side.modelData
                        Column {
                            id: group
                            required property var modelData
                            width: side.width
                            Caption { width: parent.width; bottomPadding: Theme.dp(4); text: group.modelData.name }
                            Repeater {
                                model: group.modelData.rows
                                Item {
                                    id: line
                                    required property var modelData
                                    width: group.width
                                    height: Math.max(Theme.dp(30), what.implicitHeight + Theme.dp(8))
                                    Txt {
                                        id: what
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - caps.width - Theme.dp(12)
                                        text: line.modelData[0]
                                        wrapMode: Text.Wrap
                                        elide: Text.ElideNone
                                    }
                                    Row {
                                        id: caps
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: Theme.dp(4)
                                        Repeater {
                                            model: line.modelData.slice(1)
                                            Rectangle {
                                                required property string modelData
                                                width: Math.max(height, cap.implicitWidth + Theme.dp(12))
                                                height: Theme.dp(22)
                                                radius: Theme.round(6)
                                                color: Theme.fill
                                                border.width: 1
                                                border.color: Theme.line
                                                Txt { id: cap; anchors.centerIn: parent; text: parent.modelData; size: Theme.caption; color: Theme.ink2 }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        Txt { visible: root.found.length === 0; width: flick.width; height: flick.height; horizontalAlignment: Text.AlignHCenter; text: I18n.tr("Nothing matches"); color: Theme.ink3 }
    }
    actions: [
        Pill { text: I18n.tr("Close"); kind: "solid"; onClicked: root.close() }
    ]
}
