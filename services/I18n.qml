pragma Singleton
import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io

// Words in the person's language: i18n/<lang>.json maps each English phrase to its translation; a phrase with no entry
// stays in English. %1, %2 … take the arguments in order.
Singleton {
    id: root

    readonly property string shellLanguage: root.configuredLanguage(configFile.text())
    readonly property string messageLocale: Quickshell.env("LC_ALL") || Quickshell.env("LC_MESSAGES") || Quickshell.env("LANG") || Qt.locale().name
    readonly property string languagePreferences: Quickshell.env("LANGUAGE") || ""
    readonly property var supportedLocales: {
        if (catalogFiles.status !== FolderListModel.Ready) return []
        const result = []
        for (let i = 0; i < catalogFiles.count; ++i) {
            const name = String(catalogFiles.get(i, "fileName")).slice(0, -5)
            if (name === root.normalizeLocale(name)) result.push(name)
        }
        return result.sort()
    }
    readonly property string catalogLocale: root.localeCandidates(root.shellLanguage, root.messageLocale, root.languagePreferences)
        .find(code => root.supportedLocales.includes(code)) ?? ""
    readonly property var catalog: root.catalogLocale.length > 0 ? root.parseCatalog(catalogFile.text()) : ({})

    function normalizeLocale(value: string): string {
        const parts = value.trim().split(/[.@]/)[0].replace(/-/g, "_").split("_")
        if (!/^[a-zA-Z]{2,3}$/.test(parts[0])) return ""
        const language = parts[0].toLowerCase()
        const region = parts.length > 1 && /^[a-zA-Z]{2}$|^[0-9]{3}$/.test(parts[1]) ? "_" + parts[1].toUpperCase() : ""
        return language + region
    }

    function localeCandidates(configured: string, system: string, preferences: string): var {
        const automatic = configured === "auto" || configured === ""
        const plain = system.split(/[.@]/)[0]
        const requested = automatic
            ? (plain === "C" || plain === "POSIX" ? ["en"] : preferences.split(":").concat([system]))
            : [configured]
        const result = []
        for (const item of requested) {
            const code = root.normalizeLocale(item)
            if (!code) continue
            const language = code.split("_")[0]
            if (language === "en") break
            const sameLanguage = root.supportedLocales.find(locale => locale.split("_")[0] === language)
            for (const candidate of [code, language, sameLanguage])
                if (candidate && !result.includes(candidate)) result.push(candidate)
        }
        return result
    }

    function parseCatalog(value: string): var {
        try { return JSON.parse(value) } catch (e) { return ({}) }
    }

    function configuredLanguage(value: string): string {
        const language = root.parseCatalog(value)?.language?.ui
        return typeof language === "string" ? language : "auto"
    }

    FolderListModel {
        id: catalogFiles
        folder: Qt.resolvedUrl(Quickshell.shellPath("i18n"))
        nameFilters: ["*.json"]
        showDirs: false
        showFiles: true
    }

    FileView {
        id: configFile
        blockLoading: true
        path: (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")) + "/inir/config.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()

    }

    FileView {
        id: catalogFile
        path: root.catalogLocale.length > 0 ? Quickshell.shellPath("i18n/" + root.catalogLocale + ".json") : ""
        blockLoading: true
        printErrors: false
    }

    // Untyped on purpose: a typed function drops the arguments its signature does not name.
    function tr(text, ...args) { return root.fill(Theme.say(root.plain(text)), args) }
    // The translation as written, for what leaves the window: its title, which the compositor's rules read, and the
    // names of new files. The family worn never changes those.
    function plain(text: string): string { return typeof root.catalog?.[text] === "string" && root.catalog[text].length ? root.catalog[text] : text }
    function fill(out: string, args: var): string {
        // Substitute once: %1 must not match %10, and inserted filenames can contain %2.
        return out.replace(/%([1-9]\d*)/g, (token, index) =>
            Number(index) <= args.length ? String(args[Number(index) - 1]) : token)
    }
    // Languages with more than two plural categories use count-neutral catalogue
    // wording (e.g. "Files: %1"), valid for every count, rather than English grammar.
    function n(one: string, many: string, count: int): string {
        return root.tr(count === 1 ? one : many, count.toLocaleString(Qt.locale(), "f", 0))
    }
}
