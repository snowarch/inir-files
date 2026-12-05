import QtQuick
import qs.services
import qs.kit

// Search tools stay reachable in narrow tiles. The scope and progress remain visible even with a selection.
Item {
    id: root
    required property var browser
    readonly property var folder: root.browser.activePane ? root.browser.activePane.folder : null
    readonly property bool searching: !!root.folder && root.folder.mode === "search"
    readonly property bool shown: !!root.folder && (root.searching || root.browser.head.searchOpen)
    implicitHeight: controls.height + summary.height + Theme.dp(18)

    readonly property var kinds: [
        { key: "", text: I18n.tr("All kinds"), glyph: "filter_list" },
        { key: "folder", text: I18n.tr("Folders"), glyph: "folder" },
        { key: "document", text: I18n.tr("Documents"), glyph: "description" },
        { key: "image", text: I18n.tr("Images"), glyph: "image" },
        { key: "video", text: I18n.tr("Videos"), glyph: "movie" },
        { key: "audio", text: I18n.tr("Audio"), glyph: "music_note" },
        { key: "archive", text: I18n.tr("Archives"), glyph: "folder_zip" },
        { key: "code", text: I18n.tr("Code"), glyph: "code" },
        { key: "other", text: I18n.tr("Other"), glyph: "draft" }
    ]
    readonly property var dates: [
        { key: 0, text: I18n.tr("Any date") },
        { key: -1, text: I18n.tr("Today") },
        { key: 7, text: I18n.tr("Last 7 days") },
        { key: 30, text: I18n.tr("Last 30 days") },
        { key: 365, text: I18n.tr("Last 365 days") }
    ]
    readonly property var date: root.dates.find(d => d.key === root.folder?.dateFilter) ?? root.dates[0]
    readonly property var kind: root.kinds.find(k => k.key === root.folder?.kindFilter) ?? root.kinds[0]
    readonly property string scopePath: root.searching ? root.folder.searchRoot : root.folder?.mode === "folder" ? root.folder.path : Core.home

    Flow {
        id: controls
        x: Theme.dp(12)
        y: Theme.dp(4)
        width: Math.max(0, root.width - Theme.dp(24))
        spacing: Theme.dp(8)
        Segments {
            value: root.folder?.content ? "content" : "name"
            options: [
                { value: "name", text: I18n.tr("Names"), tip: I18n.tr("Search names") },
                { value: "content", text: I18n.tr("Contents"), tip: I18n.tr("Search inside files") }
            ]
            onChosen: value => { if (root.folder) root.folder.content = value === "content" }
        }
        Pill {
            id: scope
            height: Theme.dp(34)
            glyph: root.folder?.recursive ? "folder_open" : "folder"
            text: root.folder?.recursive ? I18n.tr("With subfolders") : I18n.tr("This folder only")
            onClicked: {
                const f = root.folder
                if (!f) return
                root.browser.menus.openAt([
                    { text: I18n.tr("This folder only"), glyph: "folder", checked: !f.recursive, run: () => f.recursive = false },
                    { text: I18n.tr("With subfolders"), glyph: "folder_open", checked: f.recursive, run: () => f.recursive = true }
                ], scope, true)
            }
        }
        Pill {
            id: types
            height: Theme.dp(34)
            glyph: root.kind.key ? root.kind.glyph : root.date.key ? "event" : "filter_list"
            text: root.folder?.hasSearchFilters ? [root.kind.key ? root.kind.text : "", root.date.key ? root.date.text : ""].filter(s => s).join(" · ") : I18n.tr("Filters")
            kind: root.folder?.hasSearchFilters ? "solid" : "quiet"
            onClicked: {
                const f = root.folder
                if (!f) return
                const options = [{ header: I18n.tr("File type") }].concat(root.kinds.map(k => {
                    const n = k.key === "" ? f.found.length : (f.kindCounts[k.key] ?? 0)
                    const showCount = root.searching && (!f.kindFilter || f.kindFilter === k.key)
                    return { text: showCount ? k.text + " · " + Fmt.num(n, 0) : k.text, glyph: k.glyph,
                        checked: f.kindFilter === k.key, run: () => f.filterKind(k.key) }
                }))
                options.push({ separator: true })
                options.push({ text: I18n.tr("Modified") + " · " + root.date.text, glyph: "event", sub: root.dates.map(d => ({
                    text: d.text, checked: f.dateFilter === d.key, run: () => f.filterDate(d.key)
                })) })
                if (f.hasSearchFilters) options.push({ text: I18n.tr("Clear filters"), glyph: "filter_alt_off", run: () => f.clearSearchFilters() })
                root.browser.menus.openAt(options, types, true)
            }
        }
    }

    Row {
        id: summary
        anchors.top: controls.bottom
        anchors.topMargin: Theme.dp(8)
        x: Theme.dp(16)
        width: Math.max(0, root.width - Theme.dp(32))
        height: Theme.dp(28)
        spacing: Theme.dp(8)
        Glyph {
            anchors.verticalCenter: parent.verticalCenter
            name: "folder_open"
            size: Theme.dp(16)
            color: Theme.ink2
        }
        Txt {
            id: location
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, summary.width - Theme.dp(24) - (state.visible ? state.width + Theme.dp(8) : 0) - (searchAction.visible ? searchAction.width + Theme.dp(8) : 0))
            text: I18n.tr("In %1", Fmt.pretty(root.scopePath))
            elide: Text.ElideMiddle
            size: Theme.small
            color: Theme.ink2
        }
        Txt {
            id: state
            visible: root.searching
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, summary.width * 0.58)
            elide: Text.ElideRight
            size: Theme.small
            color: root.folder?.searchError || root.folder?.searchSkipped || root.folder?.searchLimited ? Theme.warning : Theme.ink2
            text: {
                const f = root.folder
                if (!root.searching || !f) return ""
                const count = I18n.n("%1 result", "%1 results", f.model.count)
                if (f.searching) return I18n.tr("Searching · ") + count
                if (f.searchError) return Errors.text(f.searchError) + " · " + count
                if (f.searchLimited) return I18n.tr("Result limit reached · %1", count)
                if (f.searchSkipped) return I18n.tr("Some locations skipped · %1", count)
                if (f.searchStopped) return I18n.tr("Search stopped") + " · " + count
                return count
            }
        }
        Act {
            id: searchAction
            visible: root.searching
            anchors.verticalCenter: parent.verticalCenter
            size: Theme.dp(28)
            glyphSize: Theme.dp(17)
            glyph: root.folder?.searching ? "stop_circle" : "refresh"
            tip: root.folder?.searching ? I18n.tr("Stop search") : I18n.tr("Search again")
            onClicked: {
                if (root.folder.searching) root.folder.pauseSearch()
                else root.folder.runSearch()
            }
        }
    }
    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line }
}
