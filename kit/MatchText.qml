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
    readonly property color mark: Theme.mix(Theme.canvas, Theme.accent, root.selected ? (Theme.light ? 0.38 : 0.48) : (Theme.light ? 0.27 : 0.33))
    TextMetrics {
        id: measure
        font: root.font
        text: root.value
        elide: root.elideMode
        elideWidth: Math.max(0, root.width - Theme.dp(2))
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
        const terms = root.literal ? [needle] : needle.split(/[\s*?]+/).filter(t => t)
        let matches = 0
        for (const t of terms) {
            for (let from = 0, at = -1; (at = folded.indexOf(t, from)) >= 0; from = at + t.length) {
                for (let i = at; i < at + t.length; i++) marked[positions[i]] = true
                matches++
            }
        }
        if (!root.literal && !matches && terms.length === 1 && needle.length >= 3 && !/[\s*?.]/.test(needle)) {
            let at = 0
            const hits = []
            for (let i = 0; i < folded.length && at < needle.length; i++) {
                if (folded[i] === needle[at]) { hits.push(positions[i]); at++ }
            }
            if (at === needle.length) for (const i of hits) marked[i] = true
        }
        for (let i = 1; i < chars.length; i++)
            if (/[̀-ͯ]/.test(chars[i]) && marked[i - 1]) marked[i] = true
        let out = "", active = false
        for (let i = 0; i < chars.length; i++) {
            if (marked[i] !== active) {
                out += marked[i] ? '<span style="background-color:' + root.mark + '">' : '</span>'
                active = marked[i]
            }
            out += root.escaped(chars[i])
        }
        return out + (active ? '</span>' : '')
    }
    text: root.query ? root.highlighted(measure.elidedText) : root.value
}
