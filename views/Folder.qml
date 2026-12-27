import QtQuick
import qs.services

// One place a pane shows: its entries in order, the way back and forward, and what is chosen. A reload after a change
// on disk updates the rows in place (added, removed, changed), so nothing on screen jumps.
Item {
    id: root
    visible: false
    property var browser: null

    property string path: Core.home
    property string mode: "folder"          // folder, trash, recent, search, start
    // Elevated Polkit helper session for this pane (Dolphin-style "Act as Administrator").
    property bool admin: false
    // Updated atomically at the end of enter()/search()/stopSearch() so switching mode + path never emits an intermediate place.
    property string place: Core.home
    property string loadedPlace: ""
    readonly property string paneId: "p-" + Math.random().toString(36).slice(2, 9)
    // The rows on screen, in order; the views read them from here.
    property var all: []
    readonly property int count: root.all.length
    // Mostly music: its list shows the songs' own columns.
    readonly property bool songs: { let n = 0, a = 0; for (const e of root.rawAll) if (!e.dir) { n++; if (e.kind === "audio") a++ } return a > 1 && a / n >= 0.6 }
    property var rawAll: []
    property string filterText: ""
    // Only one kind of thing in the place: image, video, audio, document; "" for all.
    property string kindOnly: ""
    onKindOnlyChanged: root.refreshFilter()
    readonly property bool narrowed: root.filterText.trim().length > 0 || root.kindOnly.length > 0
    function isKind(e: var, kind: string): bool { return kind === "document" ? ["document", "pdf", "text"].includes(e.kind) : e.kind === kind }
    property var foldedNames: null
    onRawAllChanged: root.foldedNames = null
    // Portal FileChooser filter rules: [{ type: 0 (glob) | 1 (mime), pattern: "*.png" }]. Folders always stay visible.
    property var portalFilter: null
    readonly property var index: ({ list: null, at: ({}) })
    property bool loading: false
    property string error: ""
    property int hiddenCount: 0
    property bool writable: true
    property var space: ({ total: 0, free: 0 })
    property bool remote: false
    property int loadSerial: 0
    // The parent a folder that went away gave way to: should it be gone too, the climb goes on from there.
    property string climbTo: ""
    property string focusPath: ""
    // The entries to choose once the folder is read.
    property var choose: []
    property bool selectFirst: false

    property string sortKey: Prefs.get("sort")
    property bool desc: Prefs.get("desc")
    property bool dirsFirst: Prefs.get("dirsFirst")
    property bool showHidden: Prefs.get("hidden")
    onSortKeyChanged: if (root.mode !== "search") reloadDelay.restart()
    onDescChanged: if (root.mode !== "search") reloadDelay.restart()
    onDirsFirstChanged: if (root.mode !== "search") reloadDelay.restart()
    onShowHiddenChanged: { if (root.mode === "search") root.runSearch(); else reloadDelay.restart() }
    // A reading that takes its time (a sleeping disk, a server) says so; a quick one never flashes a wait.
    property bool slow: false
    onLoadingChanged: { root.slow = false; if (root.loading) slowly.restart(); else slowly.stop() }
    Timer { id: slowly; interval: 300; onTriggered: root.slow = true }
    // A single sort action may change both the key and direction; do not read the same directory twice.
    Timer { id: reloadDelay; interval: 40; onTriggered: if (root.mode !== "search") root.reload() }

    property var back: []
    property var forward: []

    property var selected: ({})
    property int selCount: 0
    property int selRev: 0
    property int current: -1
    property int anchor: -1
    readonly property var currentEntry: { void root.selRev; return root.current >= 0 && root.current < root.count ? root.all[root.current] : null }

    property string query: ""
    property string searchRoot: ""
    property string searchOrigin: ""
    property string scope: "recursive"
    readonly property bool recursive: root.scope !== "folder"
    property bool includeHeavy: false
    property bool content: false
    property int sizeFilter: 0
    readonly property var sizeLimits: [[0,0],[0,1000000],[1000000,100000000],[100000000,1000000000],[1000000000,0]]
    // The rows on screen still answer the question before this one: they stay until the first answer to the new one.
    property bool searchStale: false
    property string searchSortKey: "relevance"
    property bool searchDesc: false
    property bool searchLimited: false
    property int searchSkipped: 0
    property bool searchStopped: false
    property string searchError: ""
    property bool autoSearchSelection: false
    property bool searching: false
    property int scanned: 0
    property string token: ""
    property string kindFilter: ""
    // 0: any date, -1: since local midnight, >0: rolling days.
    property int dateFilter: 0
    readonly property bool asked: root.query.length > 0 || root.hasSearchFilters
    signal searchShown()
    readonly property bool hasSearchFilters: root.kindFilter.length > 0 || root.dateFilter !== 0 || root.sizeFilter !== 0

    // The core reports changes in the place on screen.
    readonly property string watched: root.mode === "folder" ? root.path : root.mode === "trash" ? (Core.places.trashDir ?? "") : ""
    property string held: ""
    onWatchedChanged: { Core.dropWatch(root.held); root.held = root.watched; Core.holdWatch(root.held) }
    Component.onCompleted: { root.held = root.watched; Core.holdWatch(root.held) }
    Component.onDestruction: {
        Core.dropWatch(root.held)
        root.closeAll()
        Core.call("cancel", { token: "counts:" + root.paneId })
        if (root.token.length > 0) Core.call("cancel", { token: root.token })
    }

    signal reset()
    signal filtered()
    // A reading is in place, with what is chosen in it: after reset, and after a quiet update.
    signal applied()
    signal revealed(int index)

    readonly property var blank: ({ name: "", path: "", dir: false, link: false, size: 0, mtime: 0, mime: "", kind: "file", icon: "",
        generic: "", hidden: false, exec: false, mode: 0, uid: 0, items: -1, thumb: false, target: "", broken: false, role: "",
        origin: "", deleted: 0, snippet: "", line: 0, score: 0, comment: "", appIcon: "", remote: false, depth: 0 })
    // What a row does not say for itself it takes from the blank: a large folder is not copied to fill it in.
    function rows(list: var): var {
        for (const e of list ?? []) Object.setPrototypeOf(e, root.blank)
        return list ?? []
    }
    function put(list: var): void {
        root.all = list
    }
    // Where each path is, worked out the first time it is asked: typing in the filter goes through many lists that
    // nobody asks.
    function places(): var {
        const list = root.all, index = root.index
        if (index.list !== list) {
            const m = {}
            for (let i = 0; i < list.length; i++) m[list[i].path] = i
            index.list = list
            index.at = m
        }
        return index.at
    }
    function indexOf(path: string): int { return path.length > 0 ? root.places()[path] ?? -1 : -1 }

    function normalize(target: string): string {
        if (!target || target.length === 0) return Core.home
        if (target.endsWith(":")) return target
        if (target.length > 1 && target.endsWith("/")) return target.replace(/\/+$/, "") || "/"
        return target
    }
    function syncPlace(): void {
        const next = root.mode === "folder" ? root.path : root.mode === "search" ? root.searchRoot : root.mode + ":"
        if (root.place !== next) root.place = next
    }

    // ---- going places
    // `remember` false leaves the history as it is (a tab's first place). It is not typed bool: a typed parameter left
    // out arrives as false, and every plain go() then forgot where it came from.
    function go(target: string, remember: var): void {
        const norm = root.normalize(target)
        const from = root.mode === "search" ? root.searchOrigin || root.place : root.place
        if (remember !== false && norm !== from) {
            root.back = root.back.concat([from]).slice(-80)
            root.forward = []
        }
        root.enter(norm)
    }
    function enter(target: string): void {
        reloadDelay.stop()
        const norm = root.normalize(target)
        const serial = ++root.loadSerial
        Core.call("cancel", { token: "counts:" + root.paneId })
        root.loadedPlace = ""
        root.closeAll()
        if (norm !== root.path) root.deep = false
        if (root.mode === "search") {
            root.stopSearch(false)
        }
        if (norm === "trash:" || norm === "recent:" || norm === "start:") {
            root.mode = norm.slice(0, -1)
        } else {
            root.mode = "folder"
            root.path = norm
        }
        root.query = ""
        root.filterText = ""
        root.kindOnly = ""
        root.clearSel()
        root.current = -1
        root.anchor = -1
        root.syncPlace()
        // Instant Back/Forward from LRU listing cache, followed by a quiet background revalidation against disk.
        if (root.mode === "folder" && !root.admin && !root.deep) {
            const cached = Core.cachedList(root.path, root.showHidden, root.sortKey, root.desc, root.dirsFirst)
            if (cached) {
                root.apply(serial, cached, false)
                root.load(true)
                return
            }
        }
        // The previous place's rows must not open on a click while the new place is being read.
        root.clearListing()
        root.load(false)
    }
    function clearListing(): void {
        root.rawAll = []
        root.put([])
    }
    // Steps through the history: a negative count goes that many places back, a positive one forward. Arriving at a
    // folder above the one left, the folder on the way down is the current one, as going up does.
    function travel(n: int): void {
        const steps = Math.abs(n)
        if (steps === 0 || steps > (n < 0 ? root.back : root.forward).length) return
        const from = root.place
        let to = ""
        if (n < 0) {
            const k = root.back.length - steps
            to = root.back[k]
            root.forward = root.back.slice(k + 1).concat([from], root.forward)
            root.back = root.back.slice(0, k)
        } else {
            to = root.forward[steps - 1]
            root.back = root.back.concat([from], root.forward.slice(0, steps - 1)).slice(-80)
            root.forward = root.forward.slice(steps)
        }
        root.focusPath = root.mode === "folder" ? root.childToward(root.path, to) : ""
        root.enter(to)
    }
    function goBack(): void { if (root.mode === "search") root.stopSearch(true); else root.travel(-1) }
    function goForward(): void { root.travel(1) }
    // The entry of folder `top` on the way down to `path`, or "" when `path` is not under it.
    function childToward(path: string, top: string): string {
        const t = top.endsWith("/") ? top : top + "/"
        return path.startsWith(t) && path.length > t.length ? t + path.slice(t.length).split("/")[0] : ""
    }
    function goUp(): void {
        if (root.mode === "search") { root.stopSearch(true); return }
        if (root.mode !== "folder" || root.path === "/") return
        root.focusPath = root.path
        root.go(Fmt.parent(root.path))
    }

    // ---- reading
    function load(keep: bool): void {
        reloadDelay.stop()
        const serial = ++root.loadSerial
        const reqPath = root.path
        const reqHidden = root.showHidden
        const reqSort = root.sortKey
        const reqDesc = root.desc
        const reqDirsFirst = root.dirsFirst
        const reqMode = root.mode
        const reqAdmin = root.admin && reqMode === "folder"
        const reqDeep = root.deep && reqMode === "folder"
        if (!keep || root.loadedPlace !== root.place) root.loading = true
        const done = r => {
            if (!root || serial !== root.loadSerial) return
            if (reqMode === "folder" && !reqAdmin && !reqDeep) {
                if (r.ok) Core.rememberList(reqPath, reqHidden, reqSort, reqDesc, reqDirsFirst, r)
                else if (r.error === "missing" || r.error === "notdir") Core.dropListCache([reqPath])
            }
            root.apply(serial, r, keep)
        }
        if (root.mode === "trash") Core.call("trash_list", {}, done)
        else if (root.mode === "recent") Core.call("recent", {}, done)
        else if (root.mode === "start") { if (keep) Core.refreshPlaces(); Core.call("recent", {}, done) }
        else if (root.mode === "search") root.runSearch()
        else Core.call("list", { path: reqPath, hidden: reqHidden, sort: reqSort, desc: reqDesc, dirsFirst: reqDirsFirst, counts: !reqAdmin && Prefs.get("counts"), pane: root.paneId, admin: reqAdmin, deep: reqDeep }, done)
        if (reqMode === "folder") for (const p in root.opened) root.readInto(p)
    }
    function reload(): void {
        if (root.mode === "search") root.runSearch()
        else root.load(root.loadedPlace === root.place)
    }

    function apply(serial: int, r: var, keep: bool): void {
        if (serial !== root.loadSerial) return
        root.loading = false
        if (!r.ok) {
            // A folder that went away (deleted, unmounted) under a refresh gives way to the nearest one still there.
            const climbing = root.climbTo.length > 0 && root.climbTo === root.path
            if ((keep || climbing) && r.error === "missing" && root.mode === "folder" && root.path !== "/") {
                root.climbTo = Fmt.parent(root.path)
                root.enter(root.climbTo)
                return
            }
            root.climbTo = ""
            // An explicitly opened file is selected in its parent. A refresh never changes the destination.
            if (!keep && r.error === "notdir" && root.mode === "folder") {
                root.choose = [root.path]
                root.enter(Fmt.parent(root.path))
                return
            }
            root.choose = []
            root.error = r.error
            root.clearListing()
            root.loadedPlace = root.place
            root.reset()
            root.applied()
            return
        }
        root.error = ""
        root.climbTo = ""
        if (r.path && root.mode === "folder") {
            const norm = root.normalize(r.path)
            if (root.path !== norm) root.path = norm
            root.syncPlace()
        }
        root.hiddenCount = r.hidden ?? 0
        root.writable = r.writable ?? (root.mode === "trash")
        root.space = r.space ?? ({ total: 0, free: 0 })
        root.remote = r.remote ?? false
        root.limited = r.limited ?? false
        let list = root.rows(r.entries)
        if (root.mode !== "folder" && !root.showHidden) list = list.filter(e => !e.hidden || root.mode === "trash")
        root.rawAll = list
        if (root.mode !== "search" && root.mode !== "start" && (root.narrowed || (root.portalFilter && root.portalFilter.length > 0)))
            list = root.filterList(list, root.filterText)
        list = root.unfolded(list)
        const same = keep && root.loadedPlace === root.place
        const currentPath = root.all[root.current]?.path ?? ""
        const anchorPath = root.all[root.anchor]?.path ?? ""
        if (same) root.renew(list)
        else {
            root.put(list)
            root.loadedPlace = root.place
            root.reset()
        }
        // Keep keyboard focus and the Shift-selection anchor on the same file, not its former row index.
        root.current = root.indexOf(currentPath)
        root.anchor = root.indexOf(anchorPath)
        // What was selected and still exists stays selected.
        let n = 0
        for (const p in root.selected) {
            if (root.indexOf(p) < 0) delete root.selected[p]
            else n++
        }
        root.selCount = n
        if (root.choose.length > 0) {
            const want = root.choose
            root.choose = []
            root.selectByPaths(want)
        } else if (root.focusPath.length > 0) {
            const i = root.indexOf(root.focusPath)
            root.focusPath = ""
            if (i >= 0) root.only(i)
        } else if (root.selectFirst) {
            root.selectFirst = false
            if (root.count > 0) root.only(0)
        } else if (root.current >= root.count) root.current = root.count - 1
        root.selRev++
        root.applied()
    }

    // The same place read again. A folder keeps its count until the new one arrives, so a change on disk does not blank it.
    function renew(list: var): void {
        for (const e of list) {
            if (!e.dir || e.items >= 0) continue
            const have = root.all[root.indexOf(e.path)]
            if (have && have.items >= 0) e.items = have.items
        }
        root.put(list)
    }

    // ---- folders opened in place, in the list: their entries under them, a step in
    property bool tree: false
    property var opened: ({})
    onTreeChanged: root.reshape()
    function isOpen(path: string): bool { return root.tree && root.opened[path] !== undefined }
    function unfolded(list: var): var {
        if (!root.tree || root.narrowed || Object.keys(root.opened).length === 0) return list
        const out = []
        const add = (rows, depth) => {
            for (const e of rows) {
                e.depth = depth
                out.push(e)
                if (e.dir && root.opened[e.path]) add(root.opened[e.path], depth + 1)
            }
        }
        add(list, 0)
        return out
    }
    // The rows laid out again from what was read, with the choice and the focus on the same files.
    function reshape(): void {
        if (root.loadedPlace !== root.place || root.mode !== "folder") return
        const currentPath = root.all[root.current]?.path ?? "", anchorPath = root.all[root.anchor]?.path ?? ""
        root.put(root.unfolded(root.filterList(root.rawAll, root.filterText)))
        for (const p in root.selected) if (root.indexOf(p) < 0) delete root.selected[p]
        root.selCount = Object.keys(root.selected).length
        root.current = root.indexOf(currentPath)
        root.anchor = root.indexOf(anchorPath)
        root.selRev++
    }
    function readInto(path: string): void {
        Core.call("list", { path: path, hidden: root.showHidden, sort: root.sortKey, desc: root.desc, dirsFirst: root.dirsFirst, counts: false, admin: root.admin, pane: root.paneId + path }, r => {
            if (!root || root.opened[path] === undefined) return
            if (!r.ok) { root.close(path); return }
            root.opened[path] = root.rows(r.entries)
            root.reshape()
        })
    }
    function open(path: string): void {
        if (!root.tree || root.opened[path] !== undefined) return
        root.opened[path] = []
        Core.holdWatch(path)
        root.readInto(path)
    }
    function close(path: string): void {
        for (const p of Object.keys(root.opened)) if (p === path || p.startsWith(path + "/")) { delete root.opened[p]; Core.dropWatch(p) }
        root.reshape()
    }
    function closeAll(): void {
        for (const p in root.opened) Core.dropWatch(p)
        root.opened = ({})
    }

    // Every file below the place, however deep, as one list.
    property bool deep: false
    property bool limited: false
    function setDeep(value: bool): void {
        if (root.deep === value || root.mode !== "folder") return
        root.deep = value
        root.closeAll()
        root.clearSel()
        root.loadedPlace = ""
        root.clearListing()
        root.load(false)
    }

    // Folder sizes arrive after the listing.
    Connections {
        target: Core
        function onCounts(path, counts) {
            if (root.mode !== "folder" || path !== root.path || root.loadedPlace !== root.place) return
            for (const name in counts) {
                const i = root.indexOf(Fmt.join(root.path, name))
                if (i >= 0) root.all[i] = Object.setPrototypeOf(Object.assign({}, root.all[i], { items: counts[name] }), root.blank)
            }
            root.all = root.all.slice()
        }
        function onChanged(paths) {
            // Skip inotify reloads while a fresh navigation load for this place is still in flight.
            if (root.loading && root.loadedPlace !== root.place) return
            if (root.mode === "folder" && root.tree) for (const p of paths) if (root.opened[p] !== undefined) root.readInto(p)
            if (root.mode === "folder" && paths.indexOf(root.path) >= 0) root.load(true)
            else if (root.mode === "trash" && paths.some(p => p.indexOf("/Trash/") >= 0)) root.load(true)
        }
        function onSearchBatch(b) {
            if (root.mode !== "search" || !root.token || b.token !== root.token) return
            root.scanned = b.scanned ?? 0
            if (b.entries) root.showSearch(b.entries)
            if (!b.done) return
            root.searching = false
            root.searchLimited = b.limited === true
            root.searchSkipped = b.skipped ?? 0
            root.searchError = b.error ?? ""
            root.token = ""
        }
        // What was found and then moved, renamed or deleted leaves the results.
        function onJobEvent(j) { if (root.mode === "search" && root.asked && j.state === "done") root.runSearch(false, true) }
        function onReadyChanged() {
            if (!Core.ready && root.mode === "search" && root.searching) {
                root.cancelSearch()
                root.searchError = "core"
            } else if (Core.ready && root.error === "core") root.load(false)
        }
        function onAdminActiveChanged() {
            if (!Core.adminActive && root.admin) {
                root.admin = false
                root.loadedPlace = ""
                root.load(false)
            }
        }
    }

    // ---- instant in-folder fuzzy filter (zero disk I/O)
    function foldStr(s: string): string { return (s ?? "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase() }
    function matchesFilter(a: string, q: string): bool {
        if (a.indexOf(q) >= 0) return true
        let qi = 0
        for (let i = 0; i < a.length && qi < q.length; i++) if (a[i] === q[qi]) qi++
        return qi === q.length
    }
    function globToRe(pat: string): var {
        const body = pat.replace(/[.+^${}()|\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".")
        try { return new RegExp("^" + body + "$", "i") } catch (e) { return new RegExp("^" + pat.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "$", "i") }
    }
    function matchesPortal(e: var, rules: var): bool {
        if (!rules || rules.length === 0 || e.dir) return true
        for (let i = 0; i < rules.length; i++) {
            const r = rules[i]
            if (r.pattern === "*" || r.pattern === "*/*" || r.pattern === "application/octet-stream") return true
            if (r.type === 1) {
                if (r.pattern.endsWith("/*")) { if ((e.mime ?? "").startsWith(r.pattern.slice(0, -1))) return true }
                else if (e.mime === r.pattern) return true
            } else {
                if (root.globToRe(r.pattern).test(e.name)) return true
            }
        }
        return false
    }
    function filterList(list: var, text: string): var {
        const q = root.foldStr(text.trim())
        const pf = root.portalFilter, kind = root.kindOnly
        const fits = e => (!kind || root.isKind(e, kind)) && (!pf?.length || root.matchesPortal(e, pf))
        if (!q) {
            root.foldedNames = null
            return pf?.length || kind ? list.filter(fits) : list
        }
        // The cache belongs to this pane and only lives for the current listing and query.
        if (!root.foldedNames) root.foldedNames = list.map(e => root.foldStr(e.name))
        const names = root.foldedNames, narrow = kind.length > 0 || pf?.length > 0
        return list.filter((e, i) => root.matchesFilter(names[i], q) && (!narrow || fits(e)))
    }
    function refreshFilter(): void {
        if (root.loadedPlace !== root.place || root.mode === "search" || root.mode === "start") return
        const next = root.unfolded(root.filterList(root.rawAll, root.filterText))
        const currentPath = root.all[root.current]?.path ?? ""
        const anchorPath = root.all[root.anchor]?.path ?? ""
        root.put(next)
        // Keep visible choices by path. Hidden files must never remain targets of an action.
        const selected = {}
        for (const path in root.selected) if (root.indexOf(path) >= 0) selected[path] = true
        root.selected = selected
        root.selCount = Object.keys(selected).length
        root.current = root.indexOf(currentPath)
        if (root.current < 0 && next.length && root.filterText.trim()) root.current = 0
        root.anchor = root.indexOf(anchorPath)
        if (root.anchor < 0) root.anchor = root.current
        root.selRev++
        root.filtered()
        root.applied()
    }
    onFilterTextChanged: root.refreshFilter()
    onPortalFilterChanged: { if (root.mode === "search") root.runSearch(false, true); else root.refreshFilter() }

    // ---- search below the folder on screen
    Timer { id: searchDelay; interval: 40; onTriggered: root.launchSearch() }
    // Each answer is the whole of it so far, best first: the rows that stay keep their place on screen.
    function showSearch(found: var): void {
        const list = root.rows(found).filter(e => root.matchesPortal(e, root.portalFilter))
        const fresh = root.searchStale
        root.searchStale = false
        const currentPath = root.all[root.current]?.path ?? ""
        const anchorPath = root.all[root.anchor]?.path ?? ""
        root.put(list)
        const kept = {}
        for (const p in root.selected) if (root.indexOf(p) >= 0) kept[p] = true
        root.selected = kept
        root.selCount = Object.keys(kept).length
        root.current = root.indexOf(currentPath)
        root.anchor = root.indexOf(anchorPath)
        if (root.autoSearchSelection && list.length > 0) root.only(0, true)
        root.selRev++
        if (fresh) { root.filtered(); root.applied() }
        root.searchShown()
    }
    function beginSearch(): void {
        if (root.mode === "search") return
        reloadDelay.stop()
        ++root.loadSerial
        Core.call("cancel", { token: "counts:" + root.paneId })
        root.searchOrigin = root.place
        root.scope = root.browser?.searchScope ?? "recursive"
        root.includeHeavy = root.browser?.searchHeavy ?? false
        root.searchSortKey = root.browser?.searchOrder ?? "relevance"
        root.searchDesc = root.browser?.searchReverse ?? false
        root.query = ""
        root.clearSel()
        root.current = -1
        root.anchor = -1
        root.clearListing()
        root.mode = "search"
        root.filterText = ""
        root.kindOnly = ""
        root.updateSearchRoot()
        root.loading = false
        root.error = ""
        root.loadedPlace = root.place
    }
    function updateSearchRoot(): void {
        root.searchRoot = root.scope === "indexed" ? "/" : root.scope === "home" ? Core.home : root.searchOrigin.endsWith(":") ? Core.home : root.searchOrigin
        root.syncPlace()
    }
    function setScope(value: string): void {
        if (root.browser) root.browser.searchScope = value
        if (root.scope === value) return
        root.scope = value
        if (root.mode !== "search") return
        root.updateSearchRoot()
        root.runSearch()
    }
    function setHeavy(value: bool): void {
        root.includeHeavy = value
        if (root.browser) root.browser.searchHeavy = value
        if (root.mode === "search") root.runSearch()
    }
    function search(text: string, immediate: var): void {
        root.beginSearch()
        const q = text.trim()
        if (root.query === q) {
            if (immediate === true && searchDelay.running) root.launchSearch()
            return
        }
        root.query = q
        root.runSearch(immediate === false)
    }
    function cancelSearch(): void {
        searchDelay.stop()
        if (root.token.length > 0) Core.call("cancel", { token: root.token })
        root.token = ""
        root.searching = false
    }
    function pauseSearch(): void {
        root.cancelSearch()
        root.searchStopped = true
    }
    // `keep` asks again for the same thing: what the person chose stays chosen.
    function runSearch(defer: var, keep: var): void {
        ++root.loadSerial
        root.cancelSearch()
        root.scanned = 0
        root.searchLimited = false
        root.searchSkipped = 0
        root.searchStopped = false
        root.searchError = ""
        root.loading = false
        root.error = ""
        root.loadedPlace = root.place
        if (!root.asked) {
            root.searchStale = false
            root.clearSel()
            root.current = -1
            root.anchor = -1
            root.clearListing()
            root.applied()
            return
        }
        root.searching = true
        root.searchStale = true
        if (keep !== true) root.autoSearchSelection = true
        root.token = "search-" + Math.random().toString(36).slice(2)
        if (defer === true) searchDelay.restart()
        else root.launchSearch()
    }
    function launchSearch(): void {
        searchDelay.stop()
        if (root.mode !== "search" || !root.searching || !root.token) return
        const token = root.token
        const now = new Date()
        const after = root.dateFilter === 0 ? 0 : root.dateFilter < 0 ? new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime() : now.getTime() - root.dateFilter * 86400000
        Core.call("search", { token: token, root: root.searchRoot, query: root.query, hidden: root.showHidden,
            content: root.content, recursive: root.recursive, indexed: root.scope === "indexed", includeHeavy: root.includeHeavy, kind: root.kindFilter, modifiedAfter: after,
            minSize: root.sizeLimits[root.sizeFilter][0], maxSize: root.sizeLimits[root.sizeFilter][1],
            sort: root.searchSortKey, desc: root.searchDesc, visited: Prefs.recall("visited", []) }, r => {
            if (!root || root.token !== token || r.ok) return
            root.cancelSearch()
            root.searchError = r.error
        })
    }
    function stopSearch(back: bool): void {
        if (back) {
            root.enter(root.searchOrigin || root.searchRoot)
            return
        }
        root.cancelSearch()
        root.searchStale = false
        root.autoSearchSelection = false
        root.kindFilter = ""
        root.dateFilter = 0
        root.sizeFilter = 0
        root.query = ""
        Qt.callLater(gc)
    }
    onContentChanged: if (root.mode === "search") root.runSearch()

    // The core sorts, so the order holds for everything found and not only for what fits on screen. It is this search's
    // own and leaves the folders' order alone.
    function setSearchSort(key: string, desc: bool): void {
        root.searchSortKey = key
        root.searchDesc = key !== "relevance" && desc
        if (root.browser) { root.browser.searchOrder = key; root.browser.searchReverse = root.searchDesc }
        root.runSearch()
    }
    function refine(kind: string, days: int, size: int): void {
        if (root.kindFilter === kind && root.dateFilter === days && root.sizeFilter === size) return
        root.beginSearch()
        root.kindFilter = kind
        root.dateFilter = days
        root.sizeFilter = size
        root.runSearch()
    }
    function filterKind(kind: string): void { root.refine(kind, root.dateFilter, root.sizeFilter) }
    function filterDate(days: int): void { root.refine(root.kindFilter, days, root.sizeFilter) }
    function filterSize(value: int): void { root.refine(root.kindFilter, root.dateFilter, value) }
    function clearSearchFilters(): void { root.refine("", 0, 0) }

    // ---- choosing
    function isSel(path: string): bool { return root.selected[path] === true }
    function clearSel(): void {
        root.autoSearchSelection = false
        root.selected = ({})
        root.selCount = 0
        root.selRev++
    }
    function only(i: int, automatic: var): void {
        if (i < 0 || i >= root.all.length) return
        if (automatic !== true) root.autoSearchSelection = false
        root.selected = ({})
        root.selCount = 0
        root.add(i)
        root.current = i
        root.anchor = i
        root.selRev++
        root.revealed(i)
    }
    function add(i: int): void {
        if (i < 0 || i >= root.all.length) return
        const p = root.all[i].path
        if (!root.selected[p]) { root.selected[p] = true; root.selCount++ }
    }
    function toggle(i: int): void {
        root.autoSearchSelection = false
        if (i < 0 || i >= root.all.length) return
        const p = root.all[i].path
        if (root.selected[p]) { delete root.selected[p]; root.selCount-- }
        else { root.selected[p] = true; root.selCount++ }
        root.current = i
        root.anchor = i
        root.selRev++
    }
    function range(i: int, additive: bool): void {
        root.autoSearchSelection = false
        if (!additive) { root.selected = ({}); root.selCount = 0 }
        const a = root.anchor >= 0 && root.anchor < root.all.length ? root.anchor : i
        for (let k = Math.min(a, i); k <= Math.max(a, i); k++) root.add(k)
        root.current = i
        root.selRev++
        root.revealed(i)
    }
    function setSel(indices: var, additive: bool, base: var): void {
        root.autoSearchSelection = false
        root.selected = additive && base ? Object.assign({}, base) : ({})
        for (const i of indices) if (i >= 0 && i < root.all.length) root.selected[root.all[i].path] = true
        root.selCount = Object.keys(root.selected).length
        root.selRev++
    }
    function selectAll(): void {
        root.autoSearchSelection = false
        root.selected = ({})
        for (const e of root.all) root.selected[e.path] = true
        root.selCount = root.all.length
        root.selRev++
    }
    function invertSel(): void {
        root.autoSearchSelection = false
        const next = {}
        for (const e of root.all) if (!root.selected[e.path]) next[e.path] = true
        root.selected = next
        root.selCount = Object.keys(next).length
        root.selRev++
    }
    function selectByPaths(paths: var): void {
        root.autoSearchSelection = false
        root.selected = ({})
        let first = -1
        for (const p of paths) {
            const i = root.indexOf(p)
            if (i >= 0) { root.selected[p] = true; if (first < 0 || i < first) first = i }
        }
        root.selCount = Object.keys(root.selected).length
        if (first >= 0) { root.current = first; root.anchor = first; root.revealed(first) }
        root.selRev++
    }
    // What an action works on: the chosen ones, or the one under the pointer when it is not among them.
    function chosen(): var {
        void root.selRev
        // Sparse selections need not scan a directory containing tens of thousands of rows.
        if (root.selCount < root.all.length / 4) {
            // A binding can run between replacing all and reindexing it. Never expose a stale row.
            const rows = root.all
            return Object.keys(root.selected).map(p => {
                const i = root.indexOf(p)
                return rows[i]?.path === p ? i : -1
            }).filter(i => i >= 0).sort((a, b) => a - b).map(i => rows[i])
        }
        return root.all.filter(e => root.selected[e.path])
    }
    function chosenPaths(): var { return root.chosen().map(e => e.path) }
    // Moving with the keys: to a row, extending the choice with Shift, carrying only the focus with Ctrl.
    function moveTo(i: int, shift: bool, ctrl: bool): void {
        root.autoSearchSelection = false
        if (root.count === 0) return
        i = Math.max(0, Math.min(root.count - 1, i))
        if (shift) root.range(i, false)
        else if (ctrl) { root.current = i; root.selRev++; root.revealed(i) }
        else root.only(i)
    }
}
