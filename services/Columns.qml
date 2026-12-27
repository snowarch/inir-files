pragma Singleton
import QtQuick
import Quickshell

// The columns a list can show beside the name, in the order they stand.
Singleton {
    id: root
    readonly property var order: ["title", "artist", "album", "length", "dimensions", "mtime", "size", "kind", "ext", "mode"]
    readonly property var titles: ({ title: I18n.tr("Title"), artist: I18n.tr("Artist"), album: I18n.tr("Album"), length: I18n.tr("Length"),
        dimensions: I18n.tr("Dimensions"), mtime: I18n.tr("Modified"), size: I18n.tr("Size"), kind: I18n.tr("Kind"), ext: I18n.tr("Extension"), mode: I18n.tr("Access") })
    function shown(songs: bool): var {
        const on = Prefs.get(songs ? "songColumns" : "listColumns")
        return root.order.filter(k => on.includes(k))
    }
    function toggle(songs: bool, key: string): void {
        const on = root.shown(songs)
        Prefs.set(songs ? "songColumns" : "listColumns", on.includes(key) ? on.filter(k => k !== key) : on.concat([key]))
    }
}
