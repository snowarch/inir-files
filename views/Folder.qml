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
    property alias model: entries
    property var all: []
    property var rawAll: []
    property string filterText: ""
    property var foldedNames: null
    onRawAllChanged: root.foldedNames = null
    // Portal FileChooser filter rules: [{ type: 0 (glob) | 1 (mime), pattern: "*.png" }]. Folders always stay visible.
    property var portalFilter: null
    property var at: ({})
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
    // A single sort action may change both the key and direction; do not read the same directory twice.
    Timer { id: reloadDelay; interval: 40; onTriggered: if (root.mode !== "search") root.reload() }

    property var back: []
    property var forward: []

    property var selected: ({})
    property int selCount: 0
    property int selRev: 0
    property int current: -1
    property int anchor: -1
    readonly property var currentEntry: { void root.selRev; return root.current >= 0 && root.current < entries.count ? entries.get(root.current) : null }

    property string query: ""
    property string searchRoot: ""
    property string searchOrigin: ""
    property string scope: "recursive"
    readonly property bool recursive: root.scope !== "folder"
    property bool includeHeavy: false
    property bool content: false
    property int sizeFilter: 0
    readonly property var sizeLimits: [[0,0],[0,1000000],[1000000,100000000],[100000000,1000000000],[1000000000,0]]
    property var pendingHits: []
    property var pendingRemoved: []
    property var pendingDone: null
    property bool searchTransition: false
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
    // Every result of the search; all holds those of the kind asked for.
    property var found: []
    property var kindCounts: ({})
    property string kindFilter: ""
    // 0: any date, -1: since local midnight, >0: rolling days.
    property int dateFilter: 0
    readonly property bool hasSearchFilters: root.kindFilter.length > 0 || root.dateFilter !== 0 || root.sizeFilter !== 0

    // The core reports changes in the place on screen.
    readonly property string watched: root.mode === "folder" ? root.path : root.mode === "trash" ? (Core.places.trashDir ?? "") : ""
    property string held: ""
    onWatchedChanged: { Core.dropWatch(root.held); root.held = root.watched; Core.holdWatch(root.held) }
    Component.onCompleted: { root.held = root.watched; Core.holdWatch(root.held) }
    Component.onDestruction: {
        Core.dropWatch(root.held)
        Core.call("cancel", { token: "counts:" + root.paneId })
        if (root.token.length > 0) Core.call("cancel", { token: root.token })
    }

    signal reset()
    signal filtered()
    // A reading is in place, with what is chosen in it: after reset, and after a quiet update.
    signal applied()
    signal revealed(int index)

    ListModel { id: entries }

    readonly property var blank: ({ name: "", path: "", dir: false, link: false, size: 0, mtime: 0, mime: "", kind: "file", icon: "",
        generic: "", hidden: false, exec: false, mode: 0, uid: 0, items: -1, thumb: false, target: "", broken: false, role: "",
        origin: "", deleted: 0, snippet: "", line: 0, score: 0, comment: "", appIcon: "", remote: false })
    // Every row carries every role the views read. The core sends no nulls, so a plain copy over the blank does.
    function rows(list: var): var {
        const b = root.blank
        return (list ?? []).map(e => Object.assign({}, b, e))
    }
    function reindex(): void {
        const m = {}
        for (let i = 0; i < root.all.length; i++) m[root.all[i].path] = i
        root.at = m
    }
    function indexOf(path: string): int { return root.at[path] ?? -1 }

    function appendRows(list: var, from: int): void {
        for (let k = from; k < list.length; k++) entries.append(list[k])
    }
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
        if (root.mode === "search") {
            root.searchTransition = true
            root.stopSearch(false)
            Qt.callLater(() => { if (root) root.searchTransition = false })
        }
        if (norm === "trash:" || norm === "recent:" || norm === "start:") {
            root.mode = norm.slice(0, -1)
        } else {
            root.mode = "folder"
            root.path = norm
        }
        root.query = ""
        root.filterText = ""
        root.clearSel()
        root.current = -1
        root.anchor = -1
        root.syncPlace()
        // Instant Back/Forward from LRU listing cache, followed by a quiet background revalidation against disk.
        if (root.mode === "folder" && !root.admin) {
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
        root.all = []
        root.rawAll = []
        entries.clear()
        root.at = ({})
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
        if (!keep || root.loadedPlace !== root.place) root.loading = true
        const done = r => {
            if (!root || serial !== root.loadSerial) return
            if (reqMode === "folder" && !reqAdmin) {
                if (r.ok) Core.rememberList(reqPath, reqHidden, reqSort, reqDesc, reqDirsFirst, r)
                else if (r.error === "missing" || r.error === "notdir") Core.dropListCache([reqPath])
            }
            root.apply(serial, r, keep)
        }
        if (root.mode === "trash") Core.call("trash_list", {}, done)
        else if (root.mode === "recent") Core.call("recent", {}, done)
        else if (root.mode === "start") { if (keep) Core.refreshPlaces(); Core.call("recent", {}, done) }
        else if (root.mode === "search") root.runSearch()
        else Core.call("list", { path: reqPath, hidden: reqHidden, sort: reqSort, desc: reqDesc, dirsFirst: reqDirsFirst, counts: !reqAdmin && Prefs.get("counts"), pane: root.paneId, admin: reqAdmin }, done)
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
        let list = root.rows(r.entries)
        if (root.mode !== "folder" && !root.showHidden) list = list.filter(e => !e.hidden || root.mode === "trash")
        root.rawAll = list
        if (root.mode !== "search" && root.mode !== "start" && (root.filterText.trim().length > 0 || (root.portalFilter && root.portalFilter.length > 0)))
            list = root.filterList(list, root.filterText)
        // Only merge in-place when updating the SAME already-loaded folder and the model count is in sync.
        const canMerge = keep && root.loadedPlace === root.place && entries.count === root.all.length
        const currentPath = root.all[root.current]?.path ?? ""
        const anchorPath = root.all[root.anchor]?.path ?? ""
        if (canMerge) root.merge(list)
        else {
            root.all = list
            entries.clear()
            root.appendRows(list, 0)
            root.reindex()
            root.loadedPlace = root.place
            root.reset()
        }
        // Keep keyboard focus and the Shift-selection anchor on the same file, not its former row index.
        root.current = root.indexOf(currentPath)
        root.anchor = root.indexOf(anchorPath)
        // What was selected and still exists stays selected.
        let n = 0
        for (const p in root.selected) {
            if (root.at[p] === undefined) delete root.selected[p]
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
            if (entries.count > 0) root.only(0)
        } else if (root.current >= entries.count) root.current = entries.count - 1
        root.selRev++
        root.applied()
    }

    // The new list against the old one, which the rows on screen mirror: both are in the same order, so one pass finds
    // what came, went and changed, and no row is read back from the model.
    function merge(list: var): void {
        const old = root.all
        const fresh = {}
        for (const e of list) fresh[e.path] = true
        let i = 0, o = 0, j = 0
        while (j < list.length) {
            if (o >= old.length) {
                root.appendRows(list, j)
                break
            }
            const have = old[o]
            const want = list[j]
            if (have.path === want.path) {
                // A folder keeps its count until the new one arrives, so a change on disk does not blank it.
                if (want.dir && want.items < 0 && have.items >= 0) want.items = have.items
                for (const k in want) if (have[k] !== want[k]) entries.setProperty(i, k, want[k])
                i++; o++; j++
            } else if (!fresh[have.path]) {
                entries.remove(i)
                o++
            } else if (root.at[want.path] === undefined) {
                entries.insert(i, want)
                i++; j++
            } else {
                // Two rows swapped places (a sort key changed): the rest is laid out again.
                entries.remove(i, entries.count - i)
                root.appendRows(list, j)
                break
            }
        }
        if (entries.count > list.length) entries.remove(list.length, entries.count - list.length)
        root.all = list
        root.reindex()
    }

    // Folder sizes arrive after the listing.
    Connections {
        target: Core
        function onCounts(path, counts) {
            if (root.mode !== "folder" || path !== root.path || root.loadedPlace !== root.place) return
            for (const name in counts) {
                const i = root.indexOf(Fmt.join(root.path, name))
                if (i >= 0 && i < entries.count) {
                    entries.setProperty(i, "items", counts[name])
                    root.all[i].items = counts[name]
                }
            }
        }
        function onChanged(paths) {
            // Skip inotify reloads while a fresh navigation load for this place is still in flight.
            if (root.loading && root.loadedPlace !== root.place) return
            if (root.mode === "folder" && paths.indexOf(root.path) >= 0) root.load(true)
            else if (root.mode === "trash" && paths.some(p => p.indexOf("/Trash/") >= 0)) root.load(true)
        }
        function onSearchBatch(b) {
            if (root.mode !== "search" || !root.token || b.token !== root.token) return
            if (b.removed?.length) {
                const dead = Object.create(null)
                for (const path of b.removed) dead[path] = true
                root.pendingHits = root.pendingHits.filter(e => !dead[e.path])
                root.pendingRemoved = root.pendingRemoved.concat(b.removed)
            }
            if (b.entries?.length) root.pendingHits = root.pendingHits.concat(b.entries)
            root.scanned = Math.max(root.scanned, b.scanned ?? 0)
            if (b.done) root.pendingDone = b
            if (!searchDrain.running) searchDrain.start()
        }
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
        const pf = root.portalFilter
        if (!q) {
            root.foldedNames = null
            return pf?.length ? list.filter(e => root.matchesPortal(e, pf)) : list
        }
        // The cache belongs to this pane and only lives for the current listing and query.
        if (!root.foldedNames) root.foldedNames = list.map(e => root.foldStr(e.name))
        const names = root.foldedNames
        return list.filter((e, i) => root.matchesFilter(names[i], q) && (!pf?.length || root.matchesPortal(e, pf)))
    }
    function refreshFilter(): void {
        if (root.loadedPlace !== root.place || root.mode === "search" || root.mode === "start") return
        const next = root.filterList(root.rawAll, root.filterText)
        // Both filters are subsequences of rawAll. Keep identical rows and their live delegates.
        const old = root.all
        const currentPath = old[root.current]?.path ?? ""
        const anchorPath = old[root.anchor]?.path ?? ""
        const limit = Math.min(old.length, next.length)
        let first = 0, tail = 0
        while (first < limit && old[first].path === next[first].path) first++
        while (tail < limit - first && old[old.length - tail - 1].path === next[next.length - tail - 1].path) tail++
        if (first !== old.length || first !== next.length) {
            const remove = old.length - first - tail
            if (remove) entries.remove(first, remove)
            for (let k = first; k < next.length - tail; k++) entries.insert(k, next[k])
            root.all = next
            root.reindex()
        }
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
    onPortalFilterChanged: { if (root.mode === "search") root.applySearchFilter(); else root.refreshFilter() }

    // ---- search below the folder on screen
    Timer { id: searchDelay; interval: 75; onTriggered: root.launchSearch() }
    Timer { id: searchDrain; interval: 16; repeat: true; onTriggered: root.drainSearch() }
    function drainSearch(): void {
        if (root.mode !== "search") { searchDrain.stop(); return }
        if (root.pendingRemoved.length > 0) {
            const removed = root.pendingRemoved.slice(0, 64)
            root.pendingRemoved = root.pendingRemoved.slice(removed.length)
            root.removeSearchHits(removed)
            if (root.pendingRemoved.length > 0) return
        }
        const list = root.rows(root.pendingHits.slice(0, 64))
        root.pendingHits = root.pendingHits.slice(list.length)
        if (list.length > 0) {
            root.found = root.found.concat(list)
            const counts = Object.assign({}, root.kindCounts)
            for (const e of list) { const g = root.groupOf(e); counts[g] = (counts[g] ?? 0) + 1 }
            root.kindCounts = counts
            const shown = list.filter(root.fits)
            if (shown.length > 0) {
                const start = root.all.length
                root.all = root.all.concat(shown)
                root.appendRows(shown, 0)
                for (let k = 0; k < shown.length; k++) root.at[shown[k].path] = start + k
            }
            if (root.autoSearchSelection && shown.length > 0) root.chooseBestSearch(root.all.length - shown.length)
        }
        if (root.pendingHits.length > 0) return
        searchDrain.stop()
        if (root.pendingDone) {
            const b = root.pendingDone
            root.pendingDone = null
            root.searching = false
            root.searchLimited = b.limited === true
            root.searchSkipped = b.skipped ?? 0
            root.searchError = b.error ?? ""
            root.token = ""
            root.sortSearch()
        }
    }
    function removeSearchHits(paths: var): void {
        const dead = Object.create(null)
        for (const p of paths) dead[p] = true
        const currentPath = root.all[root.current]?.path ?? ""
        const anchorPath = root.all[root.anchor]?.path ?? ""
        const indices = paths.map(p => root.indexOf(p)).filter(i => i >= 0).sort((a,b) => b-a)
        const next = root.all.slice()
        for (const i of indices) {
            entries.remove(i)
            next.splice(i, 1)
        }
        const counts = Object.assign({}, root.kindCounts)
        root.found = root.found.filter(e => {
            if (!dead[e.path]) return true
            const g = root.groupOf(e)
            counts[g] = Math.max(0, (counts[g] ?? 0) - 1)
            if (root.selected[e.path]) { delete root.selected[e.path]; root.selCount-- }
            return false
        })
        root.kindCounts = counts
        root.all = next
        root.reindex()
        root.current = root.indexOf(currentPath)
        root.anchor = root.indexOf(anchorPath)
        root.selRev++
        if (root.autoSearchSelection && root.current < 0) root.chooseBestSearch(0)
    }
    function chooseBestSearch(start: int): void {
        if (!root.autoSearchSelection || root.all.length === 0) return
        const compare = root.searchComparator()
        let best = root.current
        for (let i = start; i < root.all.length; i++) {
            if (best < 0 || compare(root.all[i], root.all[best]) < 0) best = i
        }
        if (best > 0) {
            const next = root.all.slice()
            entries.move(best, 0, 1)
            next.unshift(next.splice(best, 1)[0])
            root.all = next
            root.reindex()
        }
        if (best >= 0 && (best !== 0 || root.current !== 0 || root.selCount !== 1 || !root.isSel(root.all[0].path))) root.only(0, true)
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
        root.searchTransition = true
        root.clearListing()
        root.mode = "search"
        root.filterText = ""
        root.updateSearchRoot()
        root.loading = false
        root.error = ""
        root.loadedPlace = root.place
        Qt.callLater(() => { if (root) root.searchTransition = false })
    }
    function updateSearchRoot(): void {
        root.searchRoot = root.scope === "indexed" ? "/" : root.scope === "home" ? Core.home : root.searchOrigin.endsWith(":") ? Core.home : root.searchOrigin
        root.syncPlace()
    }
    function setScope(value: string): void {
        if (root.scope === value) return
        root.scope = value
        if (root.browser) root.browser.searchScope = value
        root.updateSearchRoot()
        root.runSearch()
    }
    function setHeavy(value: bool): void {
        root.includeHeavy = value
        if (root.browser) root.browser.searchHeavy = value
        root.runSearch()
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
        searchDrain.stop()
        sortDrain.stop()
        root.sortTarget = []
        root.pendingHits = []
        root.pendingRemoved = []
        root.pendingDone = null
        if (root.token.length > 0) Core.call("cancel", { token: root.token })
        root.token = ""
        root.searching = false
        root.autoSearchSelection = false
    }
    function pauseSearch(): void {
        const automatic = root.autoSearchSelection
        root.cancelSearch()
        root.autoSearchSelection = automatic
        root.searchStopped = true
        root.sortSearch()
    }
    function runSearch(defer: var): void {
        ++root.loadSerial
        root.cancelSearch()
        if (entries.count > 0) {
            root.searchTransition = true
            Qt.callLater(() => { if (root) root.searchTransition = false })
        }
        root.clearSel()
        root.current = -1
        root.anchor = -1
        root.found = []
        root.kindCounts = ({})
        root.clearListing()
        root.loadedPlace = root.place
        root.scanned = 0
        root.searchLimited = false
        root.searchSkipped = 0
        root.searchStopped = false
        root.searchError = ""
        root.searching = root.query.length > 0
        root.autoSearchSelection = root.searching
        root.loading = false
        root.error = ""
        root.reset()
        root.applied()
        if (!root.searching) return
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
            minSize: root.sizeLimits[root.sizeFilter][0], maxSize: root.sizeLimits[root.sizeFilter][1] }, r => {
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
        root.found = []
        root.kindCounts = ({})
        root.kindFilter = ""
        root.dateFilter = 0
        root.sizeFilter = 0
        root.query = ""
        Qt.callLater(gc)
    }
    onContentChanged: if (root.mode === "search") root.runSearch()

    // Search sorting is per pane and does not modify folder preferences.
    // Keep streaming rows stable while crawling; finalize a globally ordered list once.
    function searchComparator(): var {
        const key = root.searchSortKey
        const sign = root.searchDesc ? -1 : 1
        const keys = Object.create(null)
        const depths = Object.create(null)
        const depth = p => depths[p] ?? (depths[p] = p.split("/").length)
        const parts = s => keys[s] ?? (keys[s] = root.foldStr(s).match(/\d+|[^\d]+/g) ?? [])
        const collate = (a, b) => {
            const aa = parts(a), bb = parts(b)
            for (let i = 0; i < Math.min(aa.length, bb.length); i++) {
                let x = aa[i], y = bb[i]
                if (/^\d/.test(x) && /^\d/.test(y)) {
                    const nx = x.replace(/^0+/, ""), ny = y.replace(/^0+/, "")
                    const n = nx.length - ny.length || nx.localeCompare(ny) || y.length - x.length
                    if (n) return n
                } else {
                    const n = x.localeCompare(y)
                    if (n) return n
                }
            }
            return aa.length - bb.length || a.localeCompare(b)
        }
        return (a, b) => {
            let cmp = 0
            switch (key) {
            case "relevance":
                cmp = a.score - b.score || depth(a.path) - depth(b.path)
                break
            case "mtime": cmp = a.mtime - b.mtime; break
            case "size": cmp = a.size - b.size; break
            case "kind": cmp = collate(a.kind, b.kind); break
            case "ext": cmp = collate(a.name.split(".").pop(), b.name.split(".").pop()); break
            }
            return sign * (cmp || collate(a.name, b.name) || collate(a.path, b.path))
        }
    }
    function sortSearch(): void {
        if (root.mode !== "search" || root.searching) return
        sortDrain.stop()
        root.sortTarget = []
        const sorted = root.found.slice().sort(root.searchComparator())
        root.found = sorted
        const next = sorted.filter(root.fits)
        if (next.length === root.all.length && next.every((e, i) => e.path === root.all[i].path)) {
            if (root.autoSearchSelection && next.length > 0 && root.current !== 0) root.only(0, true)
            return
        }
        root.sortTarget = next
        root.sortCursor = 0
        sortDrain.start()
    }
    property var sortTarget: []
    property int sortCursor: 0
    Timer { id: sortDrain; interval: 16; repeat: true; onTriggered: root.sortStep() }
    function sortStep(): void {
        if (root.mode !== "search" || root.sortTarget.length !== root.all.length) { sortDrain.stop(); root.sortTarget = []; return }
        const currentPath = root.all[root.current]?.path ?? ""
        const anchorPath = root.all[root.anchor]?.path ?? ""
        const next = root.all.slice()
        const deadline = Date.now() + 3
        let until = root.sortCursor
        let moves = 0
        while (until < next.length) {
            const i = until
            if (next[i].path === root.sortTarget[i].path) { until++; continue }
            if (moves >= 64 || (moves > 0 && Date.now() >= deadline)) break
            const at = next.findIndex((e, j) => j >= i && e.path === root.sortTarget[i].path)
            if (at < 0) { until++; continue }
            let count = 1
            while (at + count < next.length && next[at + count].path === root.sortTarget[i + count].path) count++
            entries.move(at, i, count)
            next.splice(i, 0, ...next.splice(at, count))
            until += count
            moves++
        }
        if (moves > 0) {
            root.all = next
            root.reindex()
            root.current = root.indexOf(currentPath)
            root.anchor = root.indexOf(anchorPath)
            root.selRev++
        }
        if (root.autoSearchSelection && next.length > 0 && root.current !== 0) root.only(0, true)
        root.sortCursor = until
        if (until >= next.length) {
            sortDrain.stop()
            root.sortTarget = []
            if (root.current >= 0) root.revealed(root.current)
            Qt.callLater(gc)
        }
    }
    function setSearchSort(key: string, desc: bool): void {
        root.searchSortKey = key
        root.searchDesc = desc
        if (root.browser) { root.browser.searchOrder = key; root.browser.searchReverse = desc }
        if (root.searching && root.autoSearchSelection) root.chooseBestSearch(0)
        else root.sortSearch()
    }

    // The kind a result counts under in the search's filter.
    function groupOf(e: var): string {
        if (e.dir) return "folder"
        return ({ document: "document", pdf: "document", text: "document", image: "image", video: "video", audio: "audio",
            archive: "archive", disk: "archive", code: "code", executable: "code" })[e.kind] ?? "other"
    }
    function fits(e: var): bool { return root.matchesPortal(e, root.portalFilter) }
    function setSearchFilters(kind: string, days: int): void {
        if (root.kindFilter === kind && root.dateFilter === days) return
        root.kindFilter = kind
        root.dateFilter = days
        if (root.mode === "search") root.runSearch()
    }
    function filterKind(kind: string): void { root.setSearchFilters(kind, root.dateFilter) }
    function filterDate(days: int): void { root.setSearchFilters(root.kindFilter, days) }
    function filterSize(value: int): void { if (root.sizeFilter !== value) { root.sizeFilter = value; root.runSearch() } }
    function clearSearchFilters(): void {
        if (!root.hasSearchFilters) return
        root.kindFilter = ""
        root.dateFilter = 0
        root.sizeFilter = 0
        root.runSearch()
    }
    function applySearchFilter(): void {
        root.clearSel()
        root.current = -1
        root.anchor = -1
        sortDrain.stop()
        root.sortTarget = []
        const next = root.found.filter(root.fits)
        root.all = next
        entries.clear()
        root.appendRows(next, 0)
        root.reindex()
        root.reset()
        root.applied()
    }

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
        if (entries.count === 0) return
        i = Math.max(0, Math.min(entries.count - 1, i))
        if (shift) root.range(i, false)
        else if (ctrl) { root.current = i; root.selRev++; root.revealed(i) }
        else root.only(i)
    }
}
