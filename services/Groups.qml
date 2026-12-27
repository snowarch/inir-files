pragma Singleton
import QtQuick
import Quickshell

// A place's entries under headings, by what they are sorted by: days and months for dates, letters for names, bands of
// size, kinds. The entries keep their order; a heading only says where its run starts.
Singleton {
    id: root

    readonly property var kinds: ({ folder: I18n.tr("Folders"), image: I18n.tr("Images"), video: I18n.tr("Videos"), audio: I18n.tr("Audio"),
        document: I18n.tr("Documents"), pdf: I18n.tr("Documents"), text: I18n.tr("Documents"), archive: I18n.tr("Archives"), code: I18n.tr("Code") })

    function day(ms: real, marks: var): string {
        if (!(ms > 0)) return I18n.tr("No date")
        if (ms >= marks.today) return I18n.tr("Today")
        if (ms >= marks.yesterday) return I18n.tr("Yesterday")
        if (ms >= marks.week) return I18n.tr("Last 7 days")
        const d = new Date(ms)
        if (marks.coarse) return String(d.getFullYear())
        const key = d.getFullYear() * 12 + d.getMonth()
        if (marks.months[key] === undefined) {
            const text = d.toLocaleDateString(Fmt.loc, d.getFullYear() === marks.year ? "MMMM" : "MMMM yyyy")
            marks.months[key] = Theme.say(text.charAt(0).toUpperCase() + text.slice(1))
        }
        return marks.months[key]
    }
    function letter(name: string): string {
        const c = name.replace(/^[.\s]+/, "").normalize("NFD").charAt(0).toUpperCase()
        return c >= "0" && c <= "9" ? "0–9" : c.toLowerCase() !== c || c > "\u02ff" ? c : "#"
    }
    function band(bytes: real): string {
        return bytes < 1e6 ? I18n.tr("Under 1 MB") : bytes < 1e8 ? I18n.tr("1–100 MB") : bytes < 1e9 ? I18n.tr("100 MB–1 GB") : I18n.tr("1 GB or more")
    }
    // [{ from, title }], or none when one heading would cover it all. Months that hold a few entries each give way to years.
    function of(list: var, key: string, dirsFirst: bool): var {
        const fine = root.runs(list, key, dirsFirst, false)
        return (key === "mtime" || key === "deleted") && fine.length > 6 && list.length / fine.length < 8 ? root.runs(list, key, dirsFirst, true) : fine
    }
    function runs(list: var, key: string, dirsFirst: bool, coarse: bool): var {
        const now = new Date()
        const at = back => new Date(now.getFullYear(), now.getMonth(), now.getDate() - back).getTime()
        const marks = { today: at(0), yesterday: at(1), week: at(7), year: now.getFullYear(), months: {}, coarse: coarse }
        const title = e => {
            if (e.dir && (dirsFirst || key === "size" || key === "kind")) return root.kinds.folder
            switch (key) {
            case "mtime": return root.day(e.mtime, marks)
            case "deleted": return root.day(e.deleted, marks)
            case "size": return root.band(e.size)
            case "kind": return root.kinds[e.kind] ?? I18n.tr("Other")
            case "ext": { const n = Fmt.stem(e.name); return n < e.name.length ? e.name.slice(n + 1).toUpperCase() : I18n.tr("Other") }
            case "name": return root.letter(e.name)
            }
            return ""
        }
        const out = []
        for (let i = 0; i < list.length; i++) {
            // What a folder opened in place holds goes with it.
            if (list[i].depth > 0) continue
            const t = title(list[i])
            if (out.length === 0 || out[out.length - 1].title !== t) out.push({ from: i, title: t })
        }
        return out.length > 1 || (out.length === 1 && key === "mtime") ? out : []
    }
}
