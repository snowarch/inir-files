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
    readonly property var sizes: [
        { key: 0, text: I18n.tr("Any size") },
        { key: 1, text: I18n.tr("Under 1 MB") },
        { key: 2, text: I18n.tr("1–100 MB") },
        { key: 3, text: I18n.tr("100 MB–1 GB") },
        { key: 4, text: I18n.tr("1 GB or more") }
    ]
    readonly property var scopes: [
        { key: "folder", text: I18n.tr("This folder only"), glyph: "folder" },
        { key: "recursive", text: I18n.tr("With subfolders"), glyph: "folder_open" },
        { key: "home", text: I18n.tr("Home"), glyph: "home" },
        { key: "indexed", text: I18n.tr("Everywhere indexed"), glyph: "travel_explore" }
    ]
    readonly property var orders: [
        { key: "relevance", text: I18n.tr("Relevance"), glyph: "sort" },
        { key: "name", text: I18n.tr("Name"), glyph: "sort_by_alpha" },
        { key: "mtime", text: I18n.tr("Modified"), glyph: "schedule" },
        { key: "size", text: I18n.tr("Size"), glyph: "straighten" },
        { key: "kind", text: I18n.tr("Kind"), glyph: "category" },
        { key: "ext", text: I18n.tr("Extension"), glyph: "label" }
    ]
    readonly property var date: root.dates.find(d => d.key === root.folder?.dateFilter) ?? root.dates[0]
    readonly property var fileSize: root.sizes.find(d => d.key === root.folder?.sizeFilter) ?? root.sizes[0]
    readonly property var kind: root.kinds.find(k => k.key === root.folder?.kindFilter) ?? root.kinds[0]
    readonly property var currentScope: root.scopes.find(s => s.key === root.folder?.scope) ?? root.scopes[1]
    readonly property var order: root.orders.find(s => s.key === root.folder?.searchSortKey) ?? root.orders[0]
    readonly property string scopePath: root.folder?.searchRoot || Core.home

    function choose(options: var, value: var, action: var, at: Item): void {
        root.browser.menus.openAt(options.map(o => ({
            text: o.text, glyph: o.glyph ?? "", checked: o.key === value, run: () => action(o.key)
        })), at, true)
    }

    Flow {
        id: controls
        x: Theme.dp(16)
        y: Theme.dp(4)
        width: Math.max(0, root.width - Theme.dp(32))
        spacing: Theme.dp(8)
        Segments {
            height: Theme.dp(32)
            value: root.folder?.content ? "content" : "name"
            options: [
                { value: "name", text: I18n.tr("Names"), tip: I18n.tr("Search names") },
                { value: "content", text: I18n.tr("Contents"), tip: I18n.tr("Search inside files") }
            ]
            onChosen: value => { if (root.folder) root.folder.content = value === "content" }
        }
        Pill {
            id: scope
            compact: true
            height: Theme.dp(32)
            glyph: root.currentScope.glyph
            text: root.currentScope.text
            dropdown: true
            onClicked: {
                const f = root.folder
                if (f) root.choose(root.scopes, f.scope, v => f.setScope(v), scope)
            }
        }
        Pill {
            id: types
            compact: true
            height: Theme.dp(32)
            glyph: root.kind.glyph
            text: root.kind.key ? root.kind.text : I18n.tr("File type")
            kind: root.kind.key ? "selected" : "quiet"
            dropdown: true
            onClicked: {
                const f = root.folder
                if (f) root.choose(root.kinds, f.kindFilter, v => f.filterKind(v), types)
            }
        }
        Pill {
            id: dates
            compact: true
            height: Theme.dp(32)
            glyph: "event"
            text: root.date.key ? root.date.text : I18n.tr("Modified")
            kind: root.date.key ? "selected" : "quiet"
            dropdown: true
            onClicked: {
                const f = root.folder
                if (f) root.choose(root.dates, f.dateFilter, v => f.filterDate(v), dates)
            }
        }
        Pill {
            id: sizes
            compact: true
            height: Theme.dp(32)
            glyph: "straighten"
            text: root.fileSize.key ? root.fileSize.text : I18n.tr("Size")
            kind: root.fileSize.key ? "selected" : "quiet"
            dropdown: true
            onClicked: {
                const f = root.folder
                if (f) root.choose(root.sizes, f.sizeFilter, v => f.filterSize(v), sizes)
            }
        }
        Pill {
            id: order
            compact: true
            height: Theme.dp(32)
            glyph: root.folder?.searchDesc ? "arrow_downward" : "arrow_upward"
            text: root.order.text
            dropdown: true
            onClicked: root.browser.menus.openAt(root.browser.actions.sortEntries(), order, true)
        }
        Pill {
            visible: root.folder?.recursive ?? false
            compact: true
            height: Theme.dp(32)
            glyph: root.folder?.includeHeavy ? "check" : "filter_alt"
            text: I18n.tr("Heavy folders")
            kind: root.folder?.includeHeavy ? "selected" : "quiet"
            onClicked: root.folder?.setHeavy(!root.folder.includeHeavy)
        }
        Act {
            visible: root.folder?.hasSearchFilters ?? false
            keyboard: true
            size: Theme.dp(32)
            glyph: "filter_alt_off"
            tip: I18n.tr("Clear filters")
            onClicked: root.folder?.clearSearchFilters()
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
            text: root.folder?.scope === "indexed" ? I18n.tr("Indexed locations") : I18n.tr("In %1", Fmt.pretty(root.scopePath))
            elide: Text.ElideMiddle
            size: Theme.small
            color: Theme.ink2
        }
        Txt {
            id: state
            visible: root.searching && !!root.folder?.query
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, summary.width * 0.58)
            elide: Text.ElideRight
            size: Theme.small
            color: root.folder?.searchError || root.folder?.searchSkipped || root.folder?.searchLimited ? Theme.warning : Theme.ink2
            text: {
                const f = root.folder
                if (!root.searching || !f) return ""
                const count = I18n.n("%1 result", "%1 results", f.model.count)
                if (f.searching) return I18n.tr("%1 · still searching", count)
                if (f.searchError) return Errors.text(f.searchError) + " · " + count
                if (f.searchLimited) return I18n.tr("Result limit reached · %1", count)
                if (f.searchSkipped) return I18n.tr("Some locations skipped · %1", count)
                if (f.searchStopped) return I18n.tr("Search stopped") + " · " + count
                return count
            }
        }
        Act {
            id: searchAction
            visible: root.searching && !!root.folder?.query
            keyboard: true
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
