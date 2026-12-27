import QtQuick
import Quickshell
import qs.services
import qs.kit

// What the window does to files, in one place: what the menus offer, what keys and drops start, and the questions a
// change asks first. The views call these; the core does the work.
Item {
    id: root
    required property var browser
    readonly property var menus: root.browser.menus
    readonly property int clipRev: Core.clipRev
    property var templates: []

    Component.onCompleted: Core.call("templates", {}, r => { if (r.ok) root.templates = r.templates })

    // ---- small things
    function fail(error: string): void { Toast.fail(Errors.text(error)) }
    function here(pane: var): string { return pane && pane.folder.mode === "folder" ? pane.folder.path : "" }
    function chosenOrHere(pane: var): var {
        const p = pane.folder.chosenPaths()
        return p.length > 0 ? p : root.here(pane).length > 0 ? [root.here(pane)] : []
    }
    function pathsOf(urls: var): var {
        const out = []
        for (let i = 0; i < urls.length; i++) {
            const s = String(urls[i])
            if (s.startsWith("file://")) out.push(decodeURIComponent(s.slice(s.indexOf("/", 7))))
        }
        return out
    }
    function terminalCommand(): string { return Prefs.get("terminal") ?? "" }
    function sheet(component: Component, props: var): var { return root.browser.sheet(component, props ?? {}) }
    function job(op: string, args: var, say: string): void {
        const a = Object.assign({}, args ?? {})
        if (a.admin === undefined && root.browser.activePane?.folder?.admin === true) a.admin = true
        Core.job(op, a, { owner: root.browser, say: say, undoable: a.admin !== true })
    }
    function openAsAdmin(pane: var, targetPath: var): void {
        const p = pane ?? root.browser.activePane
        if (!p) return
        const dest = (typeof targetPath === "string" && targetPath.length > 0) ? targetPath : (root.here(p) || "/")
        Core.startAdmin(r => {
            if (!root) return
            if (!r.ok) {
                if (r.error !== "admin_cancelled") root.fail(r.error)
                return
            }
            p.folder.admin = true
            p.folder.loadedPlace = ""
            if (p.folder.mode === "folder" && p.folder.path === dest) p.folder.load(false)
            else p.folder.go(dest)
            Toast.show(I18n.tr("Acting as Administrator"), "", null)
        })
    }
    function exitAdmin(pane: var): void {
        const p = pane ?? root.browser.activePane
        if (p) {
            p.folder.admin = false
            p.folder.loadedPlace = ""
            p.folder.load(false)
        }
        Core.stopAdmin()
        Toast.show(I18n.tr("Exited administrator mode"), "", null)
    }
    // A new file or folder: chosen when it shows, named at once if asked, and gone again by an undo.
    function created(pane: var, path: string, rename: bool): void {
        pane.folder.focusPath = path
        if (rename) root.browser.renaming = path
        pane.folder.reload()
        Undo.push({ job: true, what: "new", op: "trash", args: { paths: [path] } })
    }

    // ---- the clipboard
    function isCut(path: string): bool { return Core.cutPaths[path] === true }
    function copy(pane: var): void {
        const paths = pane.folder.chosenPaths()
        if (paths.length === 0) return
        Core.call("clip_set", { paths: paths }, r => {
            if (!r.ok) return root.fail(r.error)
            Core.setCut([])
            Toast.show(I18n.n("%1 item copied", "%1 items copied", paths.length), "", null)
        })
    }
    function cut(pane: var): void {
        const paths = pane.folder.chosenPaths()
        if (paths.length === 0 || pane.folder.mode === "trash") return
        Core.call("clip_set", { paths: paths, cut: true }, r => {
            if (!r.ok) return root.fail(r.error)
            Core.setCut(paths)
            Toast.show(I18n.n("%1 item cut: paste it where it goes", "%1 items cut: paste them where they go", paths.length), "", null)
        })
    }
    function paste(pane: var, into: string): void {
        const dest = into && into.length > 0 ? into : root.here(pane)
        if (dest.length === 0) return
        Core.call("clip_get", {}, r => {
            if (!r.ok) return root.fail(r.error)
            if (r.paths.length > 0) {
                if (r.cut || r.paths.every(p => Core.cutPaths[p])) {
                    root.job("move", { paths: r.paths, dest: dest }, I18n.n("%1 item moved", "%1 items moved", r.paths.length))
                    Core.setCut([])
                    // Moved once: a second paste would look for them where they no longer are.
                    Core.call("clip_set", { paths: [] }, () => {})
                } else root.job("copy", { paths: r.paths, dest: dest }, I18n.n("%1 item copied", "%1 items copied", r.paths.length))
                return
            }
            const mime = r.image ?? (r.text ? (r.types.find(t => t.startsWith("text/plain")) ?? "UTF8_STRING") : "")
            if (!mime) return root.fail("empty")
            Core.call("clip_save", { dir: dest, mime: mime, name: r.image ? I18n.plain("Pasted image") : I18n.plain("Pasted text") }, s => {
                if (!s.ok) return root.fail(s.error)
                root.created(pane, s.path, false)
            })
        })
    }
    function copyText(text: string): void {
        Core.call("clip_set", { text: text }, r => r.ok ? Toast.show(I18n.tr("Copied"), "", null) : root.fail(r.error))
    }
    function copyPath(pane: var): void { root.copyText(root.chosenOrHere(pane).join("\n")) }

    // ---- sending: the chosen moved or copied to a folder at hand, with no second window to open
    // Where they can go: the other side of a split, the folders sent to last, the bookmarks, a mounted drive one can
    // unplug, home. Each once, never the folder they are in, nor one inside what goes.
    function destinations(pane: var, paths: var): var {
        const out = [], seen = {}
        const from = root.here(pane)
        const home = Core.places.home || Core.home
        const looks = Prefs.get("marks") ?? {}
        const marks = {}, drives = {}
        for (const b of Core.places.bookmarks) if (!b.remote && b.exists) marks[b.path] = b
        for (const d of Core.places.devices) if (d.removable && d.mounted && !d.readonly) drives[d.path] = d.label || d.model || Fmt.name(d.path)
        // Under each name, the folder it is in, short: a recent folder may share its name with another.
        const where = path => {
            const up = Fmt.parent(path), shown = Fmt.pretty(up)
            return shown.length <= 22 ? shown : "…/" + Fmt.name(up)
        }
        const add = (path, glyph, tint, bare) => {
            if (!path || seen[path] || path === from || paths.some(p => p === path || path.startsWith(p + "/"))) return
            seen[path] = true
            const name = path === home ? I18n.tr("Home") : marks[path]?.name ?? drives[path] ?? Fmt.name(path)
            out.push({ path: path, name: name, glyph: glyph, note: bare || path === home ? "" : where(path), tint: tint ? Theme.tints[tint] : undefined })
        }
        const other = root.browser.currentPage?.otherPane(pane)
        if (other && other.folder.mode === "folder") add(other.folder.path, "vertical_split")
        for (const p of Prefs.recall("sentTo", [])) add(p, "history")
        for (const p in marks) add(p, looks[p]?.glyph ?? "bookmark", looks[p]?.tint)
        for (const p in drives) add(p, "usb", undefined, true)
        add(home, "home")
        return out
    }
    function sendEntries(pane: var, paths: var, op: string): var {
        return root.destinations(pane, paths).map(d => ({ text: d.name, glyph: d.glyph, note: d.note, tint: d.tint, run: () => root.send(paths, d.path, op) }))
    }
    function send(paths: var, dest: string, op: string): void {
        const n = paths.length
        root.job(op, { paths: paths, dest: dest }, op === "move" ? I18n.n("%1 item moved", "%1 items moved", n) : I18n.n("%1 item copied", "%1 items copied", n))
        Prefs.remember("sentTo", [dest].concat(Prefs.recall("sentTo", []).filter(p => p !== dest)).slice(0, 4))
    }

    // ---- drag and drop
    // True when the drop makes no sense: nothing local, a folder into itself, files into the folder they are in.
    function dropRefused(urls: var, dest: string): bool {
        const paths = root.pathsOf(urls)
        if (paths.length === 0) return true
        if (dest === "trash:") return paths.every(p => p.indexOf("/.local/share/Trash/") >= 0)
        for (const p of paths) if (p === dest || dest.startsWith(p + "/")) return true
        return paths.every(p => Fmt.parent(p) === dest)
    }
    // Ctrl copies, Ctrl+Shift links, a plain drop moves on the same disk and copies across disks.
    function drop(drop: var, dest: string): void {
        const paths = root.pathsOf(drop.urls)
        if (paths.length === 0 || root.dropRefused(drop.urls, dest)) return
        const n = paths.length
        if (dest === "trash:") {
            root.job("trash", { paths: paths }, I18n.n("%1 item moved to the trash", "%1 items moved to the trash", n))
            drop.accept(Qt.MoveAction)
            return
        }
        const action = drop.proposedAction
        if (action === Qt.LinkAction) root.job("link", { paths: paths, dest: dest }, I18n.n("%1 link made", "%1 links made", n))
        else if (action === Qt.CopyAction) root.job("copy", { paths: paths, dest: dest }, I18n.n("%1 item copied", "%1 items copied", n))
        else Core.call("samefs", { paths: paths, dest: dest }, r => {
            if (r.ok && r.same) root.job("move", { paths: paths, dest: dest }, I18n.n("%1 item moved", "%1 items moved", n))
            else root.job("copy", { paths: paths, dest: dest }, I18n.n("%1 item copied", "%1 items copied", n))
        })
        drop.accept(action === Qt.LinkAction ? Qt.LinkAction : Qt.CopyAction)
    }

    // ---- opening
    function open(pane: var, list: var): void {
        const f = pane.folder
        if (!list || list.length === 0) return
        if (f.mode === "trash") { root.browser.quickLook.toggle(pane); return }
        if (root.browser.chooser) {
            if (list.length === 1 && list[0].dir) { f.go(list[0].path); return }
            if (!root.browser.chooser.directory) root.browser.acceptChooser()
            return
        }
        const dirs = list.filter(e => e.dir)
        const files = list.filter(e => !e.dir)
        if (dirs.length === 1 && files.length === 0) { f.go(dirs[0].path); return }
        for (const d of dirs) root.browser.newTab(d.path)
        if (files.length === 1 && (files[0].kind === "executable" || root.isAppImage(files[0]))) { root.askRun(files[0]); return }
        if (files.length > 0) root.openFiles(files.map(e => e.path))
    }
    function openFiles(paths: var): void {
        Core.call("open", { paths: paths, terminal: root.terminalCommand() }, r => {
            if (!root || r.ok) return
            if (r.error === "noapp") root.chooseApp(paths)
            else root.fail(r.error)
        })
    }
    function openWith(paths: var, app: string): void {
        Core.call("open", { paths: paths, app: app, terminal: root.terminalCommand() }, r => { if (!r.ok) root.fail(r.error) })
    }
    function chooseApp(paths: var): void { root.sheet(appsSheet, { paths: paths }) }
    function isAppImage(e: var): bool {
        return e.mime === "application/vnd.appimage" || e.mime === "application/x-iso9660-appimage"
    }
    function runFile(e: var, terminal: bool): void {
        Core.call("run", { path: e.path, terminal: terminal, terminalCommand: root.terminalCommand(), makeExecutable: root.isAppImage(e) && !e.exec }, r => {
            if (!root) return
            if (!r.ok) root.fail(r.error)
        })
    }
    function askRun(e: var): void {
        root.sheet(confirmSheet, {
            title: I18n.tr("Run “%1”?", e.name),
            subtitle: root.isAppImage(e) && !e.exec ? I18n.tr("Allow this AppImage to execute and run it with your rights.") : I18n.tr("It is a program. It runs with your rights."),
            choices: [
                { text: I18n.tr("Open with"), run: () => root.chooseApp([e.path]) },
                { text: I18n.tr("Run in terminal"), run: () => root.runFile(e, true) },
                { text: I18n.tr("Run"), kind: "solid", run: () => root.runFile(e, false) }
            ]
        })
    }
    // The apps for a kind of file, the usual one first; Core answers before the menu shows.
    function pathsForConversion(list: var): string {
        return list.length === 1 && !list[0].dir ? list[0].path : ""
    }
    function withApps(list: var, done: var): void {
        const files = list.filter(e => !e.dir || list.length === 1)
        const mime = files.length > 0 && files.every(e => e.mime === files[0].mime) ? files[0].mime : ""
        if (mime.length === 0) { done([]); return }
        Core.call("apps", { mime: mime, path: pathsForConversion(list) }, r => {
            if (!root) return
            if (!r.ok) { done([]); return }
            const paths = list.map(e => e.path)
            const apps = r.apps.slice(0, 12).map(a => ({ text: a.name, icon: a.icon ? Quickshell.iconPath(a.icon, true) : "", glyph: "apps", checked: a.id === r.default, run: () => root.openWith(paths, a.id) }))
            done(apps, r.conversion)
        })
    }
    function openWithEntries(list: var, apps: var): var {
        const paths = list.map(e => e.path)
        return apps.concat(apps.length > 0 ? [{ separator: true }] : []).concat([{ text: I18n.tr("Other app…"), glyph: "apps", run: () => root.chooseApp(paths) }])
    }
    function openWithMenu(list: var, item: Item): void {
        root.withApps(list, apps => root.menus.openAt(root.openWithEntries(list, apps), item, true))
    }
    function setWallpaper(path: string): void {
        Core.call("wallpaper", { path: path }, r => { if (!r.ok) root.fail(r.error) })
    }
    function terminal(dir: string): void {
        Core.call("terminal", { dir: dir, terminal: root.terminalCommand() }, r => { if (!r.ok) root.fail(r.error) })
    }

    // ---- making and naming
    function newFolder(pane: var): void {
        const dir = root.here(pane)
        if (dir.length === 0) return
        Core.call("mkdir", { dir: dir, name: I18n.plain("New folder"), admin: pane.folder.admin }, r => r.ok ? root.created(pane, r.path, true) : root.fail(r.error))
    }
    // What is chosen goes into a folder made for it, which waits for its name.
    function gather(pane: var): void {
        const paths = pane.folder.chosenPaths()
        const dir = root.here(pane)
        if (dir.length === 0 || paths.length === 0) return
        Core.call("mkdir", { dir: dir, name: I18n.plain("New folder"), admin: pane.folder.admin }, r => {
            if (!r.ok) return root.fail(r.error)
            root.created(pane, r.path, true)
            root.job("move", { paths: paths, dest: r.path }, "")
        })
    }
    function newFile(pane: var, template: string): void {
        const dir = root.here(pane)
        if (dir.length === 0) return
        const args = template.length > 0 ? { dir: dir, template: template, admin: pane.folder.admin } : { dir: dir, name: I18n.plain("New document"), admin: pane.folder.admin }
        Core.call("newfile", args, r => r.ok ? root.created(pane, r.path, true) : root.fail(r.error))
    }
    function rename(pane: var): void {
        const list = pane.folder.chosen()
        if (list.length === 0 || pane.folder.mode === "trash") return
        if (list.length === 1) {
            pane.folder.revealed(pane.folder.indexOf(list[0].path))
            root.browser.renaming = list[0].path
        } else root.sheet(renameSheet, { entries: list, pane: pane })
    }
    function renameTo(path: string, name: string): void {
        const pane = root.browser.activePane
        root.browser.renaming = ""
        if (name.length === 0 || name === Fmt.name(path)) { if (pane) pane.forceActiveFocus(); return }
        const adm = pane ? pane.folder.admin : false
        Core.call("rename", { path: path, name: name, admin: adm }, r => {
            if (!r.ok) return root.fail(r.error)
            if (pane) { pane.folder.focusPath = r.to; pane.folder.reload(); pane.forceActiveFocus() }
            if (!adm) Undo.push(Undo.renamed(r))
        })
    }
    function renameCancelled(pane: var): void {
        root.browser.renaming = ""
        if (pane) pane.forceActiveFocus()
    }
    function duplicate(pane: var): void {
        const paths = pane.folder.chosenPaths()
        if (paths.length > 0) root.job("duplicate", { paths: paths }, I18n.n("%1 item duplicated", "%1 items duplicated", paths.length))
    }
    function link(pane: var): void {
        const paths = pane.folder.chosenPaths()
        if (paths.length > 0) root.job("link", { paths: paths, dest: root.here(pane) }, I18n.n("%1 link made", "%1 links made", paths.length))
    }
    function compress(pane: var): void {
        const list = pane.folder.chosen()
        if (list.length > 0) root.sheet(compressSheet, { paths: list.map(e => e.path), dir: root.here(pane), suggested: list.length === 1 ? list[0].name.slice(0, list[0].dir ? list[0].name.length : Fmt.stem(list[0].name)) : Fmt.name(root.here(pane)) })
    }
    function extract(pane: var, password: string): void {
        const list = pane.folder.chosen().filter(e => e.kind === "archive" || e.kind === "disk")
        if (list.length > 0) root.extractTo(list.map(e => e.path), root.here(pane), password)
    }
    function extractTo(paths: var, dest: string, password: string): void {
        const args = { paths: paths, dest: dest }
        if (password.length > 0) args.password = password
        root.job("extract", args, I18n.n("%1 archive extracted", "%1 archives extracted", paths.length))
    }

    // ---- taking away
    function trash(pane: var): void {
        const f = pane.folder
        const paths = f.chosenPaths()
        if (paths.length === 0) return
        if (f.mode === "trash") { root.purge(pane); return }
        if (f.admin) { root.askDelete(paths, "delete", true); return }
        const go = () => root.job("trash", { paths: paths }, I18n.n("%1 item moved to the trash", "%1 items moved to the trash", paths.length))
        if (!Prefs.get("confirmTrash")) { go(); return }
        root.sheet(confirmSheet, {
            title: paths.length === 1 ? I18n.tr("Move “%1” to the trash?", Fmt.name(paths[0])) : I18n.n("Move %1 item to the trash?", "Move %1 items to the trash?", paths.length),
            choices: [{ text: I18n.tr("Move to trash"), kind: "solid", run: go }]
        })
    }
    function deleteForever(pane: var): void {
        const paths = pane.folder.chosenPaths()
        if (paths.length === 0) return
        if (pane.folder.mode === "trash") { root.purge(pane); return }
        root.askDelete(paths, "delete", pane.folder.admin)
    }
    function askDelete(paths: var, op: string, admin: var): void {
        const args = admin === true ? { paths: paths, admin: true } : { paths: paths }
        root.sheet(confirmSheet, {
            title: paths.length === 1 ? I18n.tr("Delete “%1” forever?", Fmt.name(paths[0])) : I18n.n("Delete %1 item forever?", "Delete %1 items forever?", paths.length),
            subtitle: I18n.tr("It cannot come back."),
            choices: [{ text: I18n.tr("Delete"), kind: "danger", run: () => Core.job(op, args, { owner: root.browser, undoable: false, say: I18n.n("%1 item deleted", "%1 items deleted", paths.length) }) }]
        })
    }
    function purge(pane: var): void { const p = pane.folder.chosenPaths(); if (p.length > 0) root.askDelete(p, "purge") }
    function restore(pane: var): void {
        const paths = pane.folder.chosenPaths()
        if (paths.length > 0) Core.job("restore", { paths: paths }, { owner: root.browser, say: I18n.n("%1 item put back", "%1 items put back", paths.length) })
    }
    function emptyTrash(): void {
        root.sheet(confirmSheet, {
            title: I18n.tr("Empty the trash?"),
            subtitle: I18n.tr("All items in the trash will be deleted forever."),
            choices: [{ text: I18n.tr("Empty trash"), kind: "danger", run: () => Core.job("emptytrash", {}, { owner: root.browser, undoable: false, say: I18n.tr("The trash is empty") }) }]
        })
    }

    // ---- places
    function bookmark(path: string): void {
        Core.call("bookmark_add", { path: path }, r => { if (!r.ok) return root.fail(r.error); Core.takeBookmarks(r); Toast.show(I18n.tr("“%1” added to bookmarks", Fmt.name(path)), "", null) })
    }
    // Dropped folders join the bookmarks at `at` (an index of the whole bookmarks file), or at the end.
    function bookmarkDropped(drop: var, at: int): void {
        const paths = root.pathsOf(drop.urls)
        if (paths.length === 0) return
        drop.accept(Qt.LinkAction)
        Core.call("stat", { paths: paths }, r => {
            if (!r.ok) return
            const dirs = r.entries.filter(e => e.dir)
            dirs.forEach((e, i) => Core.call("bookmark_add", at >= 0 ? { path: e.path, at: at + i } : { path: e.path }, b => Core.takeBookmarks(b)))
        })
    }
    function renameBookmark(it: var): void {
        root.sheet(confirmSheet, {
            title: I18n.tr("Rename bookmark"),
            field: true,
            fieldText: it.name ?? it.label ?? Fmt.name(it.path),
            choices: [{ text: I18n.tr("Rename"), kind: "solid", run: text => Core.call("bookmark_rename", { path: it.path, name: text }, r => Core.takeBookmarks(r)) }]
        })
    }
    function propertiesOf(paths: var): void { if (paths.length > 0) root.sheet(propertiesSheet, { paths: paths }) }
    function properties(pane: var): void { root.propertiesOf(root.chosenOrHere(pane)) }
    function settings(): void { root.sheet(settingsSheet, { browser: root.browser }) }
    function shortcuts(): void { root.sheet(shortcutsSheet, {}) }
    function undo(): void { if (Undo.can) Undo.undo(root.browser) }
    function redo(): void { if (Undo.canRedo) Undo.redo(root.browser) }
    // One connection at a time: a second click on a server while the first waits does nothing.
    property var connecting: null
    property var pendingLocalSend: ({})
    function connect(address: var, newTab: var): void {
        if (root.connecting) return
        root.connecting = root.sheet(connectSheet, { address: address ?? "", newTab: newTab === true, delay: address ? 300 : 0 })
        if (root.connecting) root.connecting.dismissed.connect(() => root.connecting = null)
    }
    function openLocalSend(paths: var): void {
        root.sheet(localSendSheet, { paths: paths ?? [] })
    }
    function sendLocalSend(peer: var, paths: var, pin: var): void {
        if (!peer || !paths || paths.length === 0) return
        const req = {
            fingerprint: peer.fingerprint ?? "",
            ip: peer.ip ?? "",
            port: peer.port ?? 53317,
            protocol: peer.protocol ?? "https",
            alias: peer.alias ?? peer.ip ?? "",
            paths: paths
        }
        if (typeof pin === "string" && pin.length > 0) req.pin = pin
        Core.call("localsend_send", req, r => {
            if (!root) return
            if (!r.ok) { root.fail(r.error); return }
            if (r.transfer) {
                const m = Object.assign({}, root.pendingLocalSend)
                m[r.transfer] = { peer: peer, paths: paths }
                root.pendingLocalSend = m
            }
            Toast.show(I18n.tr("Sending to %1…", peer.alias || peer.ip), "", null)
        })
    }
    function localSendEntries(paths: var): var {
        const peers = Core.localSendPeers ?? []
        if (peers.length === 0) return [{ text: I18n.tr("Send via LocalSend…"), glyph: "wifi_tethering", run: () => root.openLocalSend(paths) }]
        const sub = peers.map(p => ({
            text: p.alias || p.ip,
            glyph: p.deviceType === "mobile" ? "smartphone" : p.deviceType === "web" ? "language" : "computer",
            note: p.deviceModel || p.ip,
            run: () => root.sendLocalSend(p, paths, "")
        }))
        sub.push({ separator: true })
        sub.push({ text: I18n.tr("Nearby devices…"), glyph: "radar", run: () => root.openLocalSend(paths) })
        return [{ text: I18n.tr("Send via LocalSend"), glyph: "wifi_tethering", sub: sub }]
    }
    function selectByName(pane: var): void { if (pane) root.sheet(selectSheet, { pane: pane }) }
    function analyzeSpace(pane: var): void { if (pane) root.sheet(spaceSheet, { pane: pane, startPath: root.here(pane) || Core.home }) }

    // ---- how the files show
    function setView(value: string): void {
        if (root.browser.activePane) root.browser.activePane.setViewMode(value)
        else Prefs.set("view", value)
    }
    function sortBy(key: string): void {
        const f = root.browser.activePane?.folder
        if (f && f.mode === "search") {
            f.setSearchSort(key, f.searchSortKey === key ? !f.searchDesc : key === "mtime" || key === "size")
            return
        }
        if (Prefs.get("sort") === key) Prefs.set("desc", !Prefs.get("desc"))
        else { Prefs.set("sort", key); Prefs.set("desc", key === "mtime" || key === "size") }
    }
    // Each pane holds its own zoom so zooming one window never stalls others.
    function zoom(step: int): void { root.browser.activePane?.stepZoom(step) }
    function resetZoom(): void { root.browser.activePane?.resetZoom() }

    // ---- menus
    function sortEntries(): var {
        const f = root.browser.activePane?.folder
        if (f && f.mode === "search") {
            const bySearch = (k, text, glyph) => ({ text: text, glyph: glyph, checked: f.searchSortKey === k, run: () => f.setSearchSort(k, k === "mtime" || k === "size") })
            return [
                { header: I18n.tr("Sort by") },
                bySearch("relevance", I18n.tr("Relevance"), "search"),
                bySearch("name", I18n.tr("Name"), "sort_by_alpha"),
                bySearch("mtime", I18n.tr("Modified"), "schedule"),
                bySearch("size", I18n.tr("Size"), "straighten"),
                bySearch("kind", I18n.tr("Kind"), "category"),
                bySearch("ext", I18n.tr("Extension"), "label"),
                { separator: true },
                { text: I18n.tr("Reverse order"), glyph: "swap_vert", checked: f.searchDesc, run: () => f.setSearchSort(f.searchSortKey, !f.searchDesc) }
            ]
        }
        const key = Prefs.get("sort")
        const by = (k, text, glyph) => ({ text: text, glyph: glyph, checked: key === k, run: () => Prefs.set("sort", k) })
        return [
            { header: I18n.tr("Sort by") },
            by("name", I18n.tr("Name"), "sort_by_alpha"),
            by("mtime", I18n.tr("Modified"), "schedule"),
            by("size", I18n.tr("Size"), "straighten"),
            by("kind", I18n.tr("Kind"), "category"),
            by("ext", I18n.tr("Extension"), "label"),
            { separator: true },
            { text: I18n.tr("Reverse order"), glyph: "swap_vert", checked: Prefs.get("desc") === true, run: () => Prefs.set("desc", !Prefs.get("desc")) },
            { text: I18n.tr("Folders first"), glyph: "folder", checked: Prefs.get("dirsFirst") === true, run: () => Prefs.set("dirsFirst", !Prefs.get("dirsFirst")) }
        ]
    }
    function viewEntries(): var {
        const pane = root.browser.activePane
        const v = pane ? pane.displayMode : Prefs.get("view")
        const options = [
            { text: I18n.tr("Grid"), glyph: "grid_view", keys: "Ctrl+1", checked: v === "grid", run: () => root.setView("grid") },
            { text: I18n.tr("List"), glyph: "view_list", keys: "Ctrl+2", checked: v === "list", run: () => root.setView("list") },
            { text: I18n.tr("Columns"), glyph: "view_column", keys: "Ctrl+3", checked: v === "columns", run: () => root.setView("columns") },
            { text: I18n.tr("Gallery"), glyph: "photo_library", keys: "Ctrl+4", checked: v === "gallery", run: () => root.setView("gallery") }
        ]
        const f = pane?.folder
        const shown = f?.mode === "search" ? options.filter((_, i) => i !== 2) : options
        return shown.concat([{ separator: true }], root.lookEntries())
    }
    // How the entries are laid out, whichever view draws them.
    function lookEntries(): var {
        const pane = root.browser.activePane, f = pane?.folder, v = pane?.displayMode
        if (!f || v === "columns") return []
        const cols = v === "list" ? root.columnEntries() : []
        const out = cols.length > 0 ? [{ text: I18n.tr("Shown columns"), glyph: "view_column", sub: cols }] : []
        out.push({ text: I18n.tr("Show in groups"), glyph: "view_agenda", keys: "Ctrl+Shift+G", checked: pane.grouped, run: () => root.toggleGroups() })
        if (v === "gallery") out.push({ text: I18n.tr("Whole pictures"), glyph: "aspect_ratio", checked: Prefs.get("wholePictures") === true, run: () => Prefs.set("wholePictures", !Prefs.get("wholePictures")) })
        if (f.mode === "folder") out.push({ text: I18n.tr("Everything inside"), glyph: "account_tree", keys: "Ctrl+Shift+E", checked: f.deep, run: () => root.toggleDeep() })
        return out
    }
    function columnEntries(): var {
        const f = root.browser.activePane?.folder
        if (!f || f.mode !== "folder" || f.deep) return []
        const on = Columns.shown(f.songs)
        return Columns.order.map(k => ({ text: Columns.titles[k], checked: on.includes(k), run: () => Columns.toggle(f.songs, k) }))
            .concat([{ separator: true }, { text: I18n.tr("Folder sizes"), glyph: "straighten", checked: Prefs.get("folderSizes") === true, run: () => Prefs.set("folderSizes", !Prefs.get("folderSizes")) }])
    }
    function toggleGroups(): void {
        const pane = root.browser.activePane
        if (!pane || pane.displayMode === "columns" || pane.folder.mode === "start") return
        Prefs.set("groups", Object.assign({}, Prefs.get("groups"), { [pane.displayMode]: !pane.grouped }))
    }
    function toggleDeep(): void {
        const pane = root.browser.activePane
        if (pane && pane.folder.mode === "folder" && pane.displayMode !== "columns") pane.folder.setDeep(!pane.folder.deep)
    }
    function newEntries(pane: var): var {
        const out = [{ text: I18n.tr("Empty file"), glyph: "draft", run: () => root.newFile(pane, "") }]
        if (root.templates.length > 0) out.push({ separator: true })
        for (const t of root.templates) out.push({ text: t.name, glyph: "description", run: () => root.newFile(pane, t.path) })
        return out
    }
    function moreEntries(pane: var, compact: bool): var {
        const page = root.browser.currentPage
        const start = pane && pane.folder.mode === "start"
        const view = compact && !start ? [{ text: I18n.tr("View"), glyph: "grid_view", sub: root.viewEntries() }, { text: I18n.tr("Sort"), glyph: "sort", sub: root.sortEntries() }] : []
        return view.concat([
            { text: I18n.tr("New folder"), glyph: "create_new_folder", keys: "Ctrl+Shift+N", enabled: root.here(pane).length > 0, run: () => root.newFolder(pane) },
            { text: I18n.tr("New tab"), glyph: "tab", keys: "Ctrl+T", run: () => root.browser.newTab(pane.folder.place) },
            { text: I18n.tr("Duplicate tab"), glyph: "tab_duplicate", keys: "Ctrl+Shift+D", run: () => root.browser.duplicateTab(root.browser.tabIndex) },
            root.browser.tabs.length > 1 ? { text: I18n.tr("Move tab to new window"), glyph: "open_in_new", keys: "Ctrl+Alt+W", run: () => root.browser.detachTab(root.browser.tabIndex) } : null,
            { text: I18n.tr("New window"), glyph: "open_in_new", keys: "Ctrl+N", run: () => root.browser.newWindow(pane.folder.place) },
            { text: I18n.tr("Reopen closed tab"), glyph: "restore_page", keys: "Ctrl+Shift+T", enabled: root.browser.closedTabs.length > 0, run: () => root.browser.reopenTab() },
            { text: I18n.tr("Split view"), glyph: "vertical_split", keys: "F3", checked: page ? page.split : false, run: () => page && page.toggleSplit() },
            { text: I18n.tr("Analyze disk space"), glyph: "donut_large", keys: "Ctrl+Shift+U", enabled: root.here(pane).length > 0, run: () => root.analyzeSpace(pane) },
            { text: I18n.tr("Command palette"), glyph: "bolt", keys: "Ctrl+K", run: () => root.browser.palette.open("") },
            { text: I18n.tr("LocalSend"), glyph: "wifi_tethering", run: () => root.openLocalSend([]) },
            { text: I18n.tr("Connect to server…"), glyph: "add_link", run: () => root.connect("", false) },
            pane && pane.folder.admin
                ? { text: I18n.tr("Exit administrator mode"), glyph: "logout", run: () => root.exitAdmin(pane) }
                : { text: I18n.tr("Open as Administrator"), glyph: "admin_panel_settings", enabled: root.here(pane).length > 0, run: () => root.openAsAdmin(pane, root.here(pane)) },
            { separator: true },
            { text: I18n.tr("Show hidden files"), glyph: "visibility", keys: "Ctrl+H", checked: Prefs.get("hidden") === true, run: () => Prefs.set("hidden", !Prefs.get("hidden")) },
            { text: I18n.tr("Select all"), glyph: "select_all", keys: "Ctrl+A", enabled: !start, run: () => pane.folder.selectAll() },
            { text: I18n.tr("Invert selection"), glyph: "flip", keys: "Ctrl+Shift+I", enabled: !start, run: () => pane.folder.invertSel() },
            { text: I18n.tr("Select by name…"), glyph: "checklist", keys: "Ctrl+S", enabled: !start, run: () => root.selectByName(pane) },
            { separator: true },
            { text: Undo.can ? Undo.label : I18n.tr("Undo"), glyph: "undo", keys: "Ctrl+Z", enabled: Undo.can, run: () => root.undo() },
            { text: Undo.canRedo ? Undo.redoLabel : I18n.tr("Redo"), glyph: "redo", keys: "Ctrl+Shift+Z", enabled: Undo.canRedo, run: () => root.redo() },
            { text: I18n.tr("Keyboard shortcuts"), glyph: "keyboard", keys: "F1", run: () => root.shortcuts() },
            { text: I18n.tr("Settings"), glyph: "settings", keys: "Ctrl+,", run: () => root.settings() }
        ])
    }
    function backgroundMenu(pane: var, x: real, y: real): void {
        const f = pane.folder
        pane.activate()
        if (f.mode === "trash") {
            root.menus.open([
                { text: I18n.tr("Empty trash"), glyph: "delete_forever", danger: true, enabled: f.count > 0, run: () => root.emptyTrash() },
                { text: I18n.tr("Select all"), glyph: "select_all", keys: "Ctrl+A", run: () => f.selectAll() },
                { separator: true },
                { text: I18n.tr("Sort by"), glyph: "sort", sub: root.sortEntries() },
                { text: I18n.tr("View"), glyph: "grid_view", sub: root.viewEntries() }
            ], x, y)
            return
        }
        const dir = root.here(pane)
        const writable = dir.length > 0 && f.writable
        root.menus.open([
            { text: I18n.tr("New folder"), glyph: "create_new_folder", keys: "Ctrl+Shift+N", enabled: writable, run: () => root.newFolder(pane) },
            { text: I18n.tr("New file"), glyph: "note_add", enabled: writable, sub: root.newEntries(pane) },
            { text: I18n.tr("Paste"), glyph: "content_paste", keys: "Ctrl+V", enabled: writable, run: () => root.paste(pane, "") },
            { separator: true },
            { text: I18n.tr("Select all"), glyph: "select_all", keys: "Ctrl+A", run: () => f.selectAll() },
            { text: I18n.tr("Sort by"), glyph: "sort", sub: root.sortEntries() },
            { text: I18n.tr("View"), glyph: "grid_view", sub: root.viewEntries() },
            { text: I18n.tr("Show hidden files"), glyph: "visibility", keys: "Ctrl+H", checked: Prefs.get("hidden") === true, run: () => Prefs.set("hidden", !Prefs.get("hidden")) },
            { separator: true },
            { text: I18n.tr("Open in terminal"), glyph: "terminal", keys: "F4", enabled: dir.length > 0, run: () => root.terminal(dir) },
            f.admin
                ? { text: I18n.tr("Exit administrator mode"), glyph: "logout", run: () => root.exitAdmin(pane) }
                : { text: I18n.tr("Open as Administrator"), glyph: "admin_panel_settings", enabled: dir.length > 0, run: () => root.openAsAdmin(pane, dir) },
            { text: I18n.tr("Add to bookmarks"), glyph: "bookmark_add", keys: "Ctrl+B", enabled: dir.length > 0, run: () => root.bookmark(dir) },
            { text: I18n.tr("Copy path"), glyph: "content_copy", enabled: dir.length > 0, run: () => root.copyText(dir) },
            { text: I18n.tr("Properties"), glyph: "info", keys: "Alt+Enter", enabled: dir.length > 0, run: () => root.propertiesOf([dir]) }
        ], x, y)
    }
    function itemMenu(pane: var, x: real, y: real): void {
        const f = pane.folder
        const list = f.chosen()
        root.menuSerial++
        if (list.length === 0) { root.backgroundMenu(pane, x, y); return }
        pane.activate()
        const one = list.length === 1 ? list[0] : null
        const paths = list.map(e => e.path)
        if (f.mode === "trash") {
            root.menus.open([
                { text: I18n.tr("Put back"), glyph: "restore_from_trash", run: () => root.restore(pane) },
                { text: I18n.tr("Delete forever"), glyph: "delete_forever", keys: "Delete", danger: true, run: () => root.purge(pane) },
                { separator: true },
                { text: I18n.tr("Quick look"), glyph: "visibility", keys: "Space", run: () => root.browser.quickLook.toggle(pane) }
            ], x, y)
            return
        }
        const entries = (apps, conversion) => {
            const dirs = list.filter(e => e.dir)
            const archives = list.filter(e => e.kind === "archive")
            const writable = f.mode !== "folder" || f.writable
            const out = []
            out.push({ text: I18n.tr("Open"), glyph: "open_in_new", keys: "Enter", run: () => root.open(pane, list) })
            if (dirs.length > 0) {
                out.push({ text: I18n.tr("Open in new tab"), glyph: "tab", keys: "Ctrl+Enter", run: () => { for (const d of dirs) root.browser.newTab(d.path) } })
                if (one) out.push({ text: I18n.tr("Open in new window"), glyph: "open_in_browser", run: () => root.browser.newWindow(one.path) })
            }
            if (dirs.length === 0 || one) out.push({ text: I18n.tr("Open with"), glyph: "apps", sub: root.openWithEntries(list, apps) })
            const songs = list.filter(e => e.kind === "audio")
            if (songs.length > 0 && !root.browser.chooser) out.push({ text: I18n.tr("Play here"), glyph: "play_arrow", run: () => {
                const all = songs.length > 1 ? songs : f.all.filter(e => e.kind === "audio")
                Tunes.start(all, Math.max(0, all.findIndex(e => e.path === songs[0].path)))
            } })
            // While its formats are asked for, a file that can have some holds the row's place.
            const formats = conversion?.formats ?? []
            if (one && !one.dir && !root.browser.chooser && !f.admin && (formats.length > 0 || ["image", "video", "audio"].indexOf(one.kind) >= 0)) out.push({ text: I18n.tr("Convert to…"), glyph: "transform", enabled: writable && formats.length > 0, run: () => root.sheet(convertSheet, { path: one.path, formats: conversion.formats, mediaKind: conversion.kind, canReplace: !one.link }) })
            if (one && (one.kind === "image" || one.kind === "video")) out.push({ text: I18n.tr("Set as wallpaper"), glyph: "wallpaper", run: () => root.setWallpaper(one.path) })
            if (f.mode === "search" || f.mode === "recent" || f.mode === "start") out.push({ text: I18n.tr("Show in folder"), glyph: "folder_open", enabled: !!one, run: () => { f.focusPath = one.path; f.go(Fmt.parent(one.path)) } })
            out.push({ separator: true })
            out.push({ text: I18n.tr("Cut"), glyph: "content_cut", keys: "Ctrl+X", enabled: writable, run: () => root.cut(pane) })
            out.push({ text: I18n.tr("Copy"), glyph: "content_copy", keys: "Ctrl+C", run: () => root.copy(pane) })
            if (one && one.dir) out.push({ text: I18n.tr("Paste into folder"), glyph: "content_paste", run: () => root.paste(pane, one.path) })
            const moveTo = root.sendEntries(pane, paths, "move"), copyTo = root.sendEntries(pane, paths, "copy")
            out.push({ text: I18n.tr("Move to"), glyph: "drive_file_move", enabled: writable && moveTo.length > 0, sub: moveTo })
            out.push({ text: I18n.tr("Copy to"), glyph: "folder_copy", enabled: copyTo.length > 0, sub: copyTo })
            if (list.length > 1) out.push({ text: I18n.tr("New folder with these"), glyph: "create_new_folder", enabled: writable && f.mode === "folder", run: () => root.gather(pane) })
            out.push({ text: I18n.tr("Duplicate"), glyph: "file_copy", keys: "Ctrl+D", enabled: writable, run: () => root.duplicate(pane) })
            out.push({ text: I18n.tr("Make link"), glyph: "link", enabled: writable && f.mode === "folder", run: () => root.link(pane) })
            out.push({ separator: true })
            out.push({ text: list.length > 1 ? I18n.tr("Rename all…") : I18n.tr("Rename"), glyph: "edit", keys: "F2", enabled: writable, run: () => root.rename(pane) })
            out.push({ text: I18n.tr("Compress…"), glyph: "folder_zip", enabled: root.here(pane).length > 0, run: () => root.compress(pane) })
            if (archives.length > 0) out.push({ text: I18n.tr("Extract here"), glyph: "unarchive", enabled: root.here(pane).length > 0 && f.writable, run: () => root.extract(pane, "") })
            for (const ls of root.localSendEntries(paths)) out.push(ls)
            out.push({ separator: true })
            out.push({ text: I18n.tr("Copy path"), glyph: "link", keys: "Ctrl+Shift+C", run: () => root.copyText(paths.join("\n")) })
            if (one && one.dir) {
                out.push({ text: I18n.tr("Open as Administrator"), glyph: "admin_panel_settings", run: () => root.openAsAdmin(pane, one.path) })
                out.push({ text: I18n.tr("Open in terminal"), glyph: "terminal", run: () => root.terminal(one.path) })
                out.push({ text: I18n.tr("Add to bookmarks"), glyph: "bookmark_add", run: () => root.bookmark(one.path) })
            }
            out.push({ separator: true })
            out.push({ text: I18n.tr("Move to trash"), glyph: "delete", keys: "Delete", enabled: writable, run: () => root.trash(pane) })
            out.push({ text: I18n.tr("Delete forever"), glyph: "delete_forever", keys: "Shift+Delete", danger: true, enabled: writable, run: () => root.deleteForever(pane) })
            out.push({ separator: true })
            out.push({ text: I18n.tr("Properties"), glyph: "info", keys: "Alt+Enter", run: () => root.propertiesOf(paths) })
            return out
        }
        // The menu never waits for the apps: late ones join "Open with" where it stands, and no row moves.
        const asked = ++root.menuSerial
        let opened = false
        const show = (apps, conversion) => {
            if (!root || asked !== root.menuSerial || opened && !root.menus.visible) return
            if (opened) { root.menus.refresh(entries(apps, conversion)); return }
            opened = true
            root.menus.open(entries(apps, conversion), x, y)
        }
        menuWait.show = () => { if (!opened) show([], null) }
        menuWait.restart()
        root.withApps(list, show)
    }
    property int menuSerial: 0
    Timer { id: menuWait; property var show: null; interval: 90; onTriggered: show() }
    function placeMenu(path: string, x: real, y: real): void {
        const real = !path.endsWith(":")
        root.menus.open([
            { text: I18n.tr("Open in new tab"), glyph: "tab", run: () => root.browser.newTab(path) },
            { text: I18n.tr("Open in new window"), glyph: "open_in_browser", run: () => root.browser.newWindow(path) },
            real ? { text: I18n.tr("Open as Administrator"), glyph: "admin_panel_settings", run: () => root.openAsAdmin(root.browser.activePane, path) } : null,
            real ? { text: I18n.tr("Open in terminal"), glyph: "terminal", run: () => root.terminal(path) } : null,
            real ? { separator: true } : null,
            real ? { text: I18n.tr("Copy path"), glyph: "content_copy", run: () => root.copyText(path) } : null,
            real ? { text: I18n.tr("Add to bookmarks"), glyph: "bookmark_add", run: () => root.bookmark(path) } : null,
            real ? { text: I18n.tr("Properties"), glyph: "info", run: () => root.propertiesOf([path]) } : null
        ], x, y)
    }

    // ---- what the core reports back to this window
    function mine(id: int): bool {
        const n = Core.jobNotes[id]
        return n && n.owner ? n.owner === root.browser : root.browser.windowActive
    }
    Connections {
        target: Core
        function onConflict(q) { if (root.mine(q.job)) root.sheet(conflictSheet, { question: q }) }
        function onFailed(op, error) { if (root.browser.windowActive) root.fail(error) }
        function onLocalSendOffer(offer) {
            if (Core.frontBrowser === root.browser) root.sheet(localSendOfferSheet, { offer: offer })
        }
        function onLocalSendTransferEvent(t) {
            if (t.state === "pin") {
                const ctx = root.pendingLocalSend[t.id]
                if (!ctx) return
                root.sheet(confirmSheet, {
                    title: I18n.tr("PIN required by %1", t.peer ?? ""),
                    subtitle: I18n.tr("Enter the LocalSend PIN shown on the other device."),
                    field: true,
                    fieldText: "",
                    choices: [{ text: I18n.tr("Send"), kind: "solid", run: pin => root.sendLocalSend(ctx.peer, ctx.paths, pin) }]
                })
                return
            }
            const mine = root.pendingLocalSend[t.id] !== undefined
            if (!mine && Core.frontBrowser !== root.browser) return
            if (t.state === "done" || t.state === "rejected" || t.state === "failed" || t.state === "cancelled") {
                if (mine) {
                    const m = Object.assign({}, root.pendingLocalSend)
                    delete m[t.id]
                    root.pendingLocalSend = m
                }
            }
            if (t.state === "done") {
                if (t.direction === "receive") {
                    const dest = t.dest ?? ""
                    Toast.show(I18n.tr("Received from %1", t.peer ?? ""), dest.length > 0 ? I18n.tr("Open") : "", dest.length > 0 ? () => { if (root.browser.activePane) root.browser.activePane.folder.go(dest) } : null)
                } else {
                    Toast.show(I18n.tr("Sent to %1", t.peer ?? ""), "", null)
                }
            } else if (t.state === "rejected") {
                Toast.fail(I18n.tr("%1 declined the transfer", t.peer ?? ""))
            } else if (t.state === "failed") {
                Toast.fail(I18n.tr("Transfer with %1 failed", t.peer ?? ""))
            }
        }
        function onJobEvent(j) {
            if (j.state !== "done" && j.state !== "failed") return
            const note = Core.jobNotes[j.job]
            if (!root.mine(j.job)) return
            const errors = j.errors ?? []
            if (j.kind === "extract" && errors.some(e => e.error === "password")) {
                const args = note ? note.args : null
                if (args) root.sheet(passwordSheet, { paths: args.paths, dest: args.dest, retry: !!args.password })
                return
            }
            if ((j.untrashable ?? []).length > 0) {
                const left = j.untrashable
                root.sheet(confirmSheet, {
                    title: I18n.n("%1 item cannot go to the trash", "%1 items cannot go to the trash", left.length),
                    subtitle: I18n.tr("The disk has no trash. Delete forever instead?"),
                    choices: [{ text: I18n.tr("Delete"), kind: "danger", run: () => Core.job("delete", { paths: left }, { owner: root.browser, undoable: false }) }]
                })
            }
            if (errors.length > 0) {
                const first = errors[0]
                Toast.fail(errors.length === 1 ? Fmt.name(first.path) + ": " + Errors.text(first.error) : I18n.n("%1 item failed", "%1 items failed", errors.length) + " · " + Errors.text(first.error))
                return
            }
            if (j.kind === "convert" && j.state === "done" && j.created?.length > 0) {
                const path = j.created[0]
                Toast.show(I18n.tr("“%1” converted", Fmt.name(path)), I18n.tr("Show in folder"), () => {
                    if (!root || !root.browser.activePane) return
                    const f = root.browser.activePane.folder
                    f.focusPath = path
                    if (f.path === Fmt.parent(path) && f.mode === "folder") f.reload()
                    else f.go(Fmt.parent(path))
                })
                return
            }
            if (j.state === "done" && note && note.say) {
                // Undo files its step on the same event; the toast offers it once that has run.
                Qt.callLater(() => Toast.show(note.say, note.undoable !== false && Undo.can ? I18n.tr("Undo") : "", note.undoable !== false ? () => root.undo() : null))
            }
        }
    }

    Component { id: confirmSheet; ConfirmSheet {} }
    Component { id: conflictSheet; ConflictSheet {} }
    Component { id: propertiesSheet; PropertiesSheet { browser: root.browser } }
    Component { id: renameSheet; RenameSheet {} }
    Component { id: appsSheet; AppsSheet {} }
    Component { id: convertSheet; ConvertSheet { ops: root } }
    Component { id: compressSheet; CompressSheet { ops: root } }
    Component { id: passwordSheet; PasswordSheet { ops: root } }
    Component { id: selectSheet; SelectSheet {} }
    Component { id: spaceSheet; SpaceSheet {} }
    Component { id: connectSheet; ConnectSheet { ops: root } }
    Component { id: localSendSheet; LocalSendSheet { browser: root.browser } }
    Component { id: localSendOfferSheet; LocalSendOfferSheet { browser: root.browser } }
    Component { id: settingsSheet; SettingsSheet {} }
    Component { id: shortcutsSheet; ShortcutsSheet {} }
}
