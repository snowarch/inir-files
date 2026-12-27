import QtQuick
import qs.services
import qs.kit

// The bar over the panes: the way back and up, where the pane is, search, how the place is shown, and the window's own
// controls. Its empty space moves the window.
Item {
    id: root
    required property var browser
    readonly property var pane: root.browser.activePane
    readonly property var folder: root.pane ? root.pane.folder : null
    property bool searchOpen: false
    // Narrow tiling windows (Niri/Umbriel half-tiles) collapse the 4-button pill into a single 1-click view button
    // instead of hiding view switching inside More.
    readonly property bool compact: root.width < Theme.dp(620) || (root.searchOpen && root.width < Theme.dp(760))
    readonly property bool searchTight: root.searchOpen && root.width < Theme.dp(620)
    // Under this the path would have no room left: sorting and a new tab wait in More.
    readonly property bool cramped: root.width < Theme.dp(520)
    // Tighter still, beside the preview: the view waits there too, and the path keeps the place's name whole.
    readonly property bool tightest: root.width < Theme.dp(460) && !root.searchOpen
    readonly property var viewOrder: ["grid", "list", "columns", "gallery"]
    function viewGlyph(mode: string): string {
        return ({ grid: "grid_view", list: "view_list", columns: "view_column", gallery: "photo_library" })[mode] ?? "grid_view"
    }
    function cycleView(step: int): void {
        const cur = root.pane ? root.pane.displayMode : "grid"
        const order = root.folder && root.folder.mode === "search" ? ["grid", "list", "gallery"] : root.viewOrder
        const index = order.indexOf(cur)
        const next = order[((index < 0 ? 0 : index) + step + order.length) % order.length]
        root.browser.actions.setView(next)
    }
    implicitHeight: Theme.dp(56)

    function startSearch(text: string): void {
        root.searchOpen = true
        search.text = text
        if (root.folder) root.folder.search(text, false)
        Qt.callLater(() => {
            if (!root || !root.searchOpen) return
            search.input.forceActiveFocus()
            search.input.cursorPosition = search.text.length
        })
    }
    // The folder stays on screen until there is something to look for.
    function focusSearch(): void {
        root.searchOpen = true
        search.focusAll()
        Qt.callLater(() => { if (root && root.searchOpen && !search.input.activeFocus) search.focusAll() })
    }
    // Emptied, the search gives the folder back and the field stays for the next words.
    property bool holding: false
    function typed(): void {
        const f = root.folder
        if (!f) return
        if (search.text.trim().length > 0 || f.hasSearchFilters) f.search(search.text, false)
        else if (f.mode === "search") {
            root.holding = true
            f.stopSearch(true)
            root.holding = false
        }
    }
    function escapeSearch(): void {
        if (search.text.length > 0) {
            search.text = ""
            root.typed()
            search.focusAll()
        } else root.clearSearch()
    }
    function appendQuery(value: string): void {
        search.text += value
        root.typed()
        search.input.forceActiveFocus()
        search.input.cursorPosition = search.text.length
    }
    function resultAction(action: string): void {
        const f = root.folder
        if (!f || f.mode !== "search" || !f.asked) return
        f.search(search.text, true)
        // Enter before the answer waits for it: what is on screen still answers the words before.
        root.waitingAction = f.searchStale ? action : ""
        if (f.searchStale || f.count === 0) return
        const i = Math.max(0, f.current)
        f.only(i)
        const entry = f.all[i]
        if (!entry) return
        root.keepWords()
        if (action === "location") {
            f.focusPath = entry.path
            f.go(Fmt.parent(entry.path))
            root.pane.forceActiveFocus()
        } else if (action === "tab") {
            root.browser.newTab(entry.dir ? entry.path : Fmt.parent(entry.path), entry.dir ? [] : [entry.path])
        } else root.pane.openItem(i, false)
    }
    // The words that led somewhere, newest first: Down in the empty field lists them.
    function keepWords(): void {
        const q = search.text.trim()
        if (q.length > 0) Prefs.remember("searches", [q].concat(Prefs.recall("searches", []).filter(w => w !== q)).slice(0, 12))
    }
    readonly property bool searchEmpty: search.text.trim().length === 0
    function searchFor(words: string): void { search.text = words; root.typed(); search.input.forceActiveFocus() }
    function pastWords(): var {
        const list = Prefs.recall("searches", [])
        return list.map(w => ({ text: w, glyph: "schedule", run: () => root.searchFor(w) }))
            .concat(list.length > 0 ? [{ separator: true }, { text: I18n.tr("Forget these searches"), glyph: "delete", run: () => Prefs.remember("searches", []) }] : [])
    }
    function refocus(): void { if (root.searchOpen) search.input.forceActiveFocus() }
    property string waitingAction: ""
    function clearSearch(): void {
        root.waitingAction = ""
        search.text = ""
        root.searchOpen = false
        if (root.folder && root.folder.mode === "search") root.folder.stopSearch(true)
        if (root.pane) root.pane.forceActiveFocus()
    }
    // The places one way, nearest first, under the button: a pick goes straight there.
    function history(way: int, from: Item): void {
        const f = root.folder
        const page = root.browser.currentPage
        if (!f || !page) return
        const places = way < 0 ? f.back.slice().reverse() : f.forward
        root.browser.menus.openAt(places.slice(0, 16).map((p, i) => {
            const like = p.endsWith(":") ? { mode: p.slice(0, -1), path: "", query: "" } : { mode: "folder", path: p, query: "" }
            return { text: page.titleOf(like), glyph: page.glyphOf(like), run: () => f.travel(way * (i + 1)) }
        }), from, true)
    }
    function backspaceSearch(): void {
        search.text = search.text.slice(0, -1)
        root.typed()
        search.input.forceActiveFocus()
    }
    function editPath(): void { if (root.searchOpen) root.clearSearch(); path.edit() }

    Connections {
        target: root.folder
        function onSearchShown() {
            const action = root.waitingAction
            root.waitingAction = ""
            if (action.length > 0) Qt.callLater(root.resultAction, action)
        }
        function onModeChanged() {
            if (root.folder.mode !== "search" && root.searchOpen && !root.holding) { search.text = ""; root.searchOpen = false }
        }
    }
    onPaneChanged: {
        search.text = root.folder && root.folder.mode === "search" ? root.folder.query : ""
        root.searchOpen = root.folder?.mode === "search"
    }

    DragHandler {
        target: null
        grabPermissions: PointerHandler.CanTakeOverFromItems
        onActiveChanged: if (active) root.browser.startSystemMove()
    }
    TapHandler {
        acceptedButtons: Qt.LeftButton
        onDoubleTapped: root.browser.toggleMaximized()
    }

    Row {
        id: nav
        x: Theme.dp(12)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.dp(2)
        Act {
            visible: !root.browser.railDocked
            glyph: "side_navigation"
            tip: I18n.tr("Places")
            keys: "F9"
            on: root.browser.railOpen
            onClicked: root.browser.toggleRail()
        }
        // A middle click opens the place in a new tab; a right click or a long press lists the places that way.
        Act {
            id: backAct
            visible: !root.searchTight
            glyph: "arrow_back"
            tip: I18n.tr("Back")
            keys: "Alt+←"
            menu: true
            enabled: root.folder && (root.folder.mode === "search" || root.folder.back.length > 0)
            onClicked: m => { if (m.button === Qt.MiddleButton && root.folder.back.length > 0 && root.folder.mode !== "search") root.browser.newTab(root.folder.back[root.folder.back.length - 1]); else root.folder.goBack() }
            onMenuRequested: root.history(-1, backAct)
        }
        Act {
            id: forwardAct
            visible: !root.searchTight && (!root.cramped || enabled)
            glyph: "arrow_forward"
            tip: I18n.tr("Forward")
            keys: "Alt+→"
            menu: true
            enabled: root.folder && root.folder.forward.length > 0
            onClicked: m => { if (m.button === Qt.MiddleButton) root.browser.newTab(root.folder.forward[0]); else root.folder.goForward() }
            onMenuRequested: root.history(1, forwardAct)
        }
        Act {
            visible: !root.searchTight
            glyph: "arrow_upward"
            tip: I18n.tr("Enclosing folder")
            keys: "Alt+↑"
            enabled: root.folder && (root.folder.mode === "search" || root.folder.mode === "folder" && root.folder.path !== "/")
            onClicked: root.folder.goUp()
        }
    }

    PathBar {
        id: path
        browser: root.browser
        visible: !root.searchOpen
        anchors.left: nav.right
        anchors.leftMargin: Theme.dp(8)
        anchors.right: tools.left
        anchors.rightMargin: Theme.dp(12)
        anchors.verticalCenter: parent.verticalCenter
        height: Theme.dp(36)
    }

    Field {
        id: search
        visible: root.searchOpen
        anchors.left: path.left
        anchors.right: path.right
        anchors.verticalCenter: parent.verticalCenter
        height: Theme.dp(36)
        radius: Theme.round(12)
        glyph: "search"
        placeholder: root.folder && root.folder.content ? I18n.tr("Text inside files") : I18n.tr("Search")
        onEdited: { root.waitingAction = ""; root.typed() }
        keyHandler: (key, modifiers) => {
            const f = root.folder
            if (!f) return false
            if (key === Qt.Key_Escape) { root.escapeSearch(); return true }
            if (key === Qt.Key_Down && search.text.length === 0 && f.mode !== "search") {
                const past = root.pastWords()
                if (past.length > 0) root.browser.menus.openAt(past, search, true)
                return true
            }
            if (key === Qt.Key_Down || key === Qt.Key_Up) {
                f.moveTo(f.current < 0 ? 0 : f.current + (key === Qt.Key_Down ? 1 : -1), false, false)
                return true
            }
            if (key === Qt.Key_Return || key === Qt.Key_Enter) {
                root.resultAction(modifiers & Qt.AltModifier ? "location" : modifiers & Qt.ControlModifier ? "tab" : "open")
                return true
            }
            return false
        }
        onAccepted: root.resultAction("open")
        onEscaped: root.escapeSearch()
    }

    Row {
        id: tools
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(12)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.dp(4)

        Act {
            anchors.verticalCenter: parent.verticalCenter
            glyph: root.searchOpen ? "close" : "search"
            tip: root.searchOpen ? I18n.tr("Close search") : I18n.tr("Search")
            keys: root.searchOpen ? "Esc" : "Ctrl+F"
            on: root.searchOpen
            onClicked: { if (root.searchOpen) root.clearSearch(); else root.focusSearch() }
        }
        Segments {
            visible: !root.compact && (!root.folder || root.folder.mode !== "start" && root.folder.mode !== "search")
            anchors.verticalCenter: parent.verticalCenter
            value: root.pane ? root.pane.displayMode : "grid"
            options: [
                { value: "grid", glyph: "grid_view", tip: I18n.tr("Grid"), keys: "Ctrl+1" },
                { value: "list", glyph: "view_list", tip: I18n.tr("List"), keys: "Ctrl+2" },
                { value: "columns", glyph: "view_column", tip: I18n.tr("Columns"), keys: "Ctrl+3" },
                { value: "gallery", glyph: "photo_library", tip: I18n.tr("Gallery"), keys: "Ctrl+4" }
            ]
            onChosen: value => root.browser.actions.setView(value)
        }
        Act {
            id: viewAct
            visible: !root.searchTight && !root.tightest && (root.compact || root.folder?.mode === "search") && (!root.folder || root.folder.mode !== "start")
            anchors.verticalCenter: parent.verticalCenter
            glyph: root.viewGlyph(root.pane ? root.pane.displayMode : "grid")
            tip: I18n.tr("View")
            onClicked: m => {
                if (m && m.button === Qt.MiddleButton) root.cycleView(1)
                else root.browser.menus.openAt(root.browser.actions.viewEntries(), viewAct, true)
            }
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.NoButton
                onWheel: wheel => {
                    const d = wheel.angleDelta.y || wheel.angleDelta.x
                    if (d !== 0) root.cycleView(d > 0 ? -1 : 1)
                }
            }
        }
        Act {
            id: sortAct
            visible: !root.searchOpen && !root.cramped && (!root.folder || root.folder.mode !== "start")
            anchors.verticalCenter: parent.verticalCenter
            glyph: "sort"
            tip: I18n.tr("Sort")
            onClicked: root.browser.menus.openAt(root.browser.actions.sortEntries().concat([{ separator: true }], root.browser.actions.lookEntries()), sortAct, true)
        }
        Act {
            id: newTabAct
            visible: root.browser.tabs.length <= 1 && !root.cramped && !root.browser.chooser && (!root.searchOpen || root.width >= Theme.dp(620))
            anchors.verticalCenter: parent.verticalCenter
            glyph: "add"
            tip: I18n.tr("New tab")
            keys: "Ctrl+T"
            onClicked: m => root.browser.newTab(m && m.button === Qt.MiddleButton ? root.browser.defaultPlace() : (root.folder ? root.folder.place : ""))
        }
        Act {
            id: moreAct
            anchors.verticalCenter: parent.verticalCenter
            glyph: "more_horiz"
            tip: I18n.tr("More")
            onClicked: root.browser.menus.openAt(root.browser.actions.moreEntries(root.pane, root.compact), moreAct, true)
        }
        Act {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.browser.asideRoom && (!root.searchOpen || root.width >= Theme.dp(620))
            glyph: "view_sidebar"
            tip: I18n.tr("Preview")
            keys: "Ctrl+I"
            on: Prefs.get("aside")
            onClicked: Prefs.set("aside", !Prefs.get("aside"))
        }
        Item { width: Theme.dp(4); height: 1 }
        Act {
            anchors.verticalCenter: parent.verticalCenter
            glyph: "close"
            round: true
            tip: I18n.tr("Close window")
            onClicked: root.browser.closeWindow()
        }
    }
}
