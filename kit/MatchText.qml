import QtQuick
import qs.services

Txt {
    id: root
    property string value: ""
    property string query: ""
    property bool literal: false
    property bool selected: false
    property int elideMode: Text.ElideMiddle
    textFormat: root.query ? Text.RichText : Text.PlainText
    wrapMode: Text.NoWrap
    clip: true
    elide: root.query ? Text.ElideNone : root.elideMode
    readonly property string mark: "color:" + Theme.accentInk + ";font-weight:700"
    TextMetrics {
        id: measure
        font: root.font
        text: root.value
        elide: root.elideMode
        // The bold letters run a little wider than the measure.
        elideWidth: Math.max(0, root.width * 0.97 - Theme.dp(2))
    }
    function escaped(s: string): string {
        return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/ /g, "&nbsp;")
    }
    function fold(s: string): string {
        return root.literal ? s.toLowerCase() : s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase()
    }
    function highlighted(value: string): string {
        const needle = root.fold(root.query.trim())
        if (!needle) return root.escaped(value)
        const chars = Array.from(value)
        const positions = []
        let folded = ""
        for (let i = 0; i < chars.length; i++) {
            const f = root.fold(chars[i])
            folded += f
            for (let n = 0; n < f.length; n++) positions.push(i)
        }
        const marked = Array(chars.length).fill(false)
        // The words as the core reads them: "quoted" ones whole, -left out ones nowhere, * and ? any letters.
        const terms = (needle.match(/-?"[^"]*"?|\S+/g) ?? []).filter(t => t[0] !== "-" || t.length === 1)
            .reduce((all, t) => all.concat(t[0] === '"' ? [t.replace(/"/g, "")] : t.split(/[*?]+/)), []).filter(t => t)
        for (const t of terms) {
            for (let from = 0, at = -1; (at = folded.indexOf(t, from)) >= 0; from = at + t.length) {
                for (let i = at; i < at + t.length; i++) marked[positions[i]] = true
            }
        }
        for (let i = 1; i < chars.length; i++)
            if (/[̀-ͯ]/.test(chars[i]) && marked[i - 1]) marked[i] = true
        let out = "", active = false
        for (let i = 0; i < chars.length; i++) {
            if (marked[i] !== active) {
                out += marked[i] ? '<span style="' + root.mark + '">' : '</span>'
                active = marked[i]
            }
            out += root.escaped(chars[i])
        }
        return out + (active ? '</span>' : '')
    }
    text: root.query ? root.highlighted(measure.elidedText) : root.value
}
