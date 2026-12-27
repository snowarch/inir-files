import QtQuick
import qs.services
import qs.kit

// Under the search field, in one row: where to look, whether inside the files too, and what narrows it. What few
// searches need waits behind the last button. How it goes stands at the far end.
Item {
    id: root
    required property var browser
    readonly property var folder: root.browser.activePane ? root.browser.activePane.folder : null
    readonly property bool searching: !!root.folder && root.folder.mode === "search"
    readonly property bool shown: !!root.folder && (root.searching || root.browser.head.searchOpen)
    implicitHeight: controls.height + Theme.dp(14)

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
    readonly property var date: root.dates.find(d => d.key === root.folder?.dateFilter) ?? root.dates[0]
    readonly property var fileSize: root.sizes.find(d => d.key === root.folder?.sizeFilter) ?? root.sizes[0]
    readonly property var kind: root.kinds.find(k => k.key === root.folder?.kindFilter) ?? root.kinds[0]

    // The place the search starts from, by the name its tab has.
    readonly property string from: root.searching ? root.folder.searchOrigin : root.folder?.place ?? ""
    readonly property bool homely: root.from.endsWith(":") || root.from === Core.home
    readonly property string scope: root.searching ? root.folder.scope : root.browser.searchScope
    readonly property string here: {
        const name = root.from === "/" ? I18n.tr("Computer") : Fmt.name(root.from)
        return name.length > 22 ? name.slice(0, 21) + "…" : name
    }

    function choose(options: var, value: var, action: var, at: Item): void {
        root.browser.menus.openAt(options.map(o => ({
            text: o.text, glyph: o.glyph ?? "", checked: o.key === value, run: () => action(o.key)
        })), at, true)
    }

    Flow {
        id: controls
        x: Theme.dp(16)
        y: Theme.dp(2)
        width: Math.max(0, root.width - Theme.dp(32))
        spacing: Theme.dp(6)
        Segments {
            height: Theme.dp(30)
            small: true
            room: controls.width
            value: root.scope === "indexed" ? "indexed" : root.scope === "home" || root.homely ? "home" : "recursive"
            options: (root.homely ? [] : [{ value: "recursive", text: root.here }]).concat([
                { value: "home", text: I18n.tr("Home") },
                { value: "indexed", text: I18n.tr("Everywhere") }
            ])
            onChosen: value => root.folder?.setScope(value)
        }
        Pill {
            compact: true
            height: Theme.dp(30)
            glyph: root.folder?.content ? "check" : "manage_search"
            text: I18n.tr("Inside files")
            kind: root.folder?.content ? "selected" : "quiet"
            onClicked: if (root.folder) { root.folder.content = !root.folder.content; root.browser.head.refocus() }
        }
        Pill {
            id: types
            compact: true
            height: Theme.dp(30)
            text: root.kind.key ? root.kind.text : I18n.tr("Kind")
            kind: root.kind.key ? "selected" : "quiet"
            dropdown: true
            onClicked: root.choose(root.kinds, root.folder?.kindFilter, v => root.folder.filterKind(v), types)
        }
        Pill {
            id: dates
            compact: true
            height: Theme.dp(30)
            text: root.date.key ? root.date.text : I18n.tr("Modified")
            kind: root.date.key ? "selected" : "quiet"
            dropdown: true
            onClicked: root.choose(root.dates, root.folder?.dateFilter, v => root.folder.filterDate(v), dates)
        }
        Pill {
            id: sizes
            compact: true
            height: Theme.dp(30)
            text: root.fileSize.key ? root.fileSize.text : I18n.tr("Size")
            kind: root.fileSize.key ? "selected" : "quiet"
            dropdown: true
            onClicked: root.choose(root.sizes, root.folder?.sizeFilter, v => root.folder.filterSize(v), sizes)
        }
        Act {
            visible: root.folder?.hasSearchFilters ?? false
            keyboard: true
            size: Theme.dp(30)
            glyphSize: Theme.dp(17)
            glyph: "filter_alt_off"
            tip: I18n.tr("Clear filters")
            onClicked: { root.folder?.clearSearchFilters(); root.browser.head.typed() }
        }
        Act {
            id: tuning
            keyboard: true
            size: Theme.dp(30)
            glyphSize: Theme.dp(17)
            glyph: "tune"
            tip: I18n.tr("More search options")
            onClicked: {
                const f = root.folder
                if (!f) return
                root.browser.menus.openAt([
                    root.homely ? null : { text: I18n.tr("Only this folder"), glyph: "folder", checked: root.scope === "folder", run: () => f.setScope(root.scope === "folder" ? "recursive" : "folder") },
                    { text: I18n.tr("Hidden files"), glyph: "visibility", checked: Prefs.get("hidden") === true, run: () => Prefs.set("hidden", !Prefs.get("hidden")) },
                    { text: I18n.tr("Caches and dependencies"), glyph: "deployed_code", checked: f.includeHeavy, run: () => f.setHeavy(!f.includeHeavy) },
                    { separator: true },
                    { text: I18n.tr("Recent searches"), glyph: "schedule", enabled: Prefs.recall("searches", []).length > 0, sub: root.browser.head.pastWords() },
                    { text: I18n.tr("Sort by"), glyph: "sort", sub: root.browser.actions.sortEntries() }
                ], tuning, true)
            }
        }
    }

    // Nothing typed yet: the last searches, one press away.
    Row {
        id: past
        visible: root.shown && root.browser.head.searchEmpty && controls.childrenRect.height <= Theme.dp(32)
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(16)
        y: controls.y
        height: Theme.dp(30)
        spacing: Theme.dp(2)
        readonly property real room: root.width - controls.childrenRect.width - Theme.dp(72)
        readonly property var words: past.visible && past.room > Theme.dp(140) ? Prefs.recall("searches", []).slice(0, Math.min(4, Math.floor(past.room / Theme.dp(130)))) : []
        Glyph { visible: past.words.length > 0; anchors.verticalCenter: parent.verticalCenter; name: "schedule"; size: Theme.dp(16); color: Theme.ink3 }
        Repeater {
            model: past.words
            Pill {
                required property string modelData
                compact: true
                height: Theme.dp(30)
                kind: "ghost"
                text: modelData.length > 18 ? modelData.slice(0, 17) + "…" : modelData
                onClicked: root.browser.head.searchFor(modelData)
            }
        }
    }

    Row {
        id: state
        // Opacity and not visible: a hidden row has no width to measure the room with.
        readonly property bool fits: controls.childrenRect.height <= Theme.dp(32) && controls.childrenRect.width + state.implicitWidth + Theme.dp(48) < root.width
        opacity: root.searching && root.folder.asked && state.fits ? 1 : 0
        enabled: state.opacity > 0
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(16)
        y: controls.y
        height: Theme.dp(30)
        spacing: Theme.dp(4)
        Txt {
            anchors.verticalCenter: parent.verticalCenter
            size: Theme.small
            font.features: { "tnum": 1 }
            color: root.folder?.searchError || root.folder?.searchSkipped ? Theme.warning : Theme.ink2
            text: {
                const f = root.folder
                if (!root.searching || !f) return ""
                const count = I18n.n("%1 result", "%1 results", f.count)
                if (f.searchError) return Errors.text(f.searchError)
                if (f.searchLimited) return I18n.tr("First %1", Fmt.num(f.count, 0))
                if (f.searchSkipped) return I18n.tr("Some locations skipped · %1", count)
                return count
            }
        }
        Act {
            keyboard: true
            anchors.verticalCenter: parent.verticalCenter
            size: Theme.dp(28)
            glyphSize: Theme.dp(17)
            glyph: root.folder?.searching ? "stop_circle" : "refresh"
            tip: root.folder?.searching ? I18n.tr("Stop search") : I18n.tr("Search again")
            onClicked: { if (root.folder.searching) root.folder.pauseSearch(); else root.folder.runSearch() }
        }
    }
}
