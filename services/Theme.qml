pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The look. The desktop's own colours (the Material palette iNiR generates from the wallpaper) laid out as three
// columns a step apart (rail, canvas, aside), smoked toward a neutral graphite so the tint stays quiet; fields pressed
// into the surface (a darker top edge, a lit bottom one), an edge of light on what is raised, and the chosen thing as
// a solid pill in the accent. The palette is the one the shell hands to apps (app-palette.json: its scheme with the
// global style laid over it), else the scheme as generated (colors.json); both are watched, so the app follows the
// shell as it changes. With no palette on disk it falls back to the same graphite with a blue accent. Its faces, size
// scale and corners come from the shell too (app-look.json), so the window wears the family the desktop wears.
Singleton {
    id: root

    readonly property string home: Quickshell.env("HOME") ?? ""
    readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (root.home + "/.local/state")
    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (root.home + "/.config")

    property var appPal: ({})
    property var schemePal: ({})
    readonly property var pal: root.appPal.surface !== undefined ? root.appPal : root.schemePal
    property string systemMode: "dark"
    property string themeWallpaper: ""
    property string configWallpaper: ""
    readonly property string wallpaper: root.themeWallpaper || root.configWallpaper
    property var look: ({})
    // Until the shell hands its look (a shell from before app-look.json), its own config's typography stands in.
    property var typography: ({})

    function parse(text: string): var {
        try { return JSON.parse(text) } catch (e) { return ({}) }
    }

    // A palette half written reads as nothing: the last whole one stays until the next change.
    function take(text: string, keep: var): var {
        const p = root.parse(text)
        return p.surface !== undefined && p.primary !== undefined ? p : keep
    }
    FileView {
        path: root.stateHome + "/quickshell/user/generated/app-palette.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.appPal = root.take(text(), root.appPal)
    }
    FileView {
        path: root.stateHome + "/quickshell/user/generated/colors.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.schemePal = root.take(text(), root.schemePal)
    }
    FileView {
        path: root.stateHome + "/quickshell/user/generated/theme-meta.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            const m = root.parse(text())
            root.systemMode = m.mode === "light" ? "light" : "dark"
            root.themeWallpaper = typeof m.source_path === "string" ? m.source_path : ""
        }
    }
    FileView {
        path: root.stateHome + "/quickshell/user/generated/app-look.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            const l = root.parse(text())
            if (l.font !== undefined) root.look = l
        }
    }
    // The sixteen colours the shell makes for the terminals: ANSi is drawn in them.
    property var terminal: ({})
    FileView {
        path: root.family === "ansi" ? root.stateHome + "/quickshell/user/generated/terminal.json" : ""
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: { const t = root.parse(text()); if (t.term0 && t.term15) root.terminal = t }
    }
    FileView {
        path: root.configHome + "/inir/config.json"
        watchChanges: true
        printErrors: false
        blockLoading: true
        onFileChanged: reload()
        onLoaded: {
            const c = root.parse(text())
            // Half written, it reads as nothing: the last whole one stays.
            if (c.panelFamily === undefined && c.appearance === undefined) return
            root.desktop = String(c.panelFamily ?? "ii")
            root.looks = { nihil: c.nihil?.look ?? ({}), ansi: c.ansi?.look ?? ({}), waffle: c.waffles?.theming ?? ({}) }
            root.typography = c?.appearance?.typography ?? ({})
            root.configWallpaper = typeof c?.background?.wallpaperPath === "string" ? c.background.wallpaperPath : ""
        }
    }

    // ---- the family: the desktop's own, live, or the one the person keeps
    property string desktop: "ii"
    property var looks: ({})
    readonly property var families: ["material", "iris", "waffle", "nihil", "ansi"]
    readonly property string worn: root.desktop === "ii" ? "material" : root.families.includes(root.desktop) ? root.desktop : "material"
    readonly property string family: root.families.includes(Prefs.style) ? Prefs.style : root.worn
    readonly property bool material: root.family === "material"
    readonly property bool iris: root.family === "iris"
    readonly property bool waffle: root.family === "waffle"
    readonly property bool nihil: root.family === "nihil"
    readonly property bool ansi: root.family === "ansi"
    readonly property var wish: root.looks[root.family] ?? ({})

    // ---- colour arithmetic
    function mix(a: color, b: color, t: real): color {
        return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t)
    }
    function alpha(c: color, a: real): color { return Qt.rgba(c.r, c.g, c.b, a) }
    function luminance(c: color): real {
        const lin = x => x <= 0.04045 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4)
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }
    function contrast(a: color, b: color): real {
        const la = root.luminance(a), lb = root.luminance(b)
        return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
    }
    // From a share of the way toward the ink, moved on until it reads at 4.5:1 on both card and rail.
    function legible(share: real): color {
        for (let at = share; at < 1; at += 0.04) {
            const c = root.mix(root.card, root.ink, at)
            if (root.contrast(c, root.card) >= 4.5 && root.contrast(c, root.rail) >= 4.5) return c
        }
        return root.ink
    }

    // ---- scheme
    readonly property bool light: Prefs.scheme === "light" || Prefs.scheme === "system" && root.familyMode === "light"
    // NiHiL keeps a scheme of its own unless told to follow the system's.
    readonly property string familyMode: !root.nihil || root.wish.scheme === "auto" ? root.systemMode : root.wish.scheme === "light" ? "light" : "dark"
    // The palette is drawn for the system's mode: a forced other mode keeps only its accent.
    readonly property bool ownPalette: root.pal.surface !== undefined && root.light === (root.systemMode === "light")
    function key(name: string, darkFallback: string, lightFallback: string): color {
        return root.ownPalette && root.pal[name] ? root.pal[name] : (root.light ? lightFallback : darkFallback)
    }
    readonly property color graphite: root.light ? "#f1f2f5" : "#0f1013"
    // How far the desktop's tint reaches the ground: 0 neutral graphite, 1 the palette as it is.
    readonly property real tint: Prefs.tint
    function ground(c: color): color { return root.mix(root.graphite, c, root.tint) }

    // What a family draws its own way, by the name of the colour it takes the place of; the rest is the palette's.
    readonly property var own: root.nihil ? root.nihilColours() : root.ansi ? root.ansiColours() : root.waffle ? root.waffleColours() : root.iris ? root.irisColours() : ({})
    function ownInk(a: real): color { return root.light ? Qt.rgba(0, 0, 0, a) : Qt.rgba(1, 1, 1, a) }
    // On a ground, moved toward the ink until it reads.
    function readable(c: color, ground: color, ink: color): color {
        let out = Qt.color(c)
        for (let i = 0; i < 10 && root.contrast(out, ground) < 4.5; i++) out = root.mix(out, ink, 0.18)
        return out
    }
    function inkOver(c: color): color { return root.contrast("#0d0e11", c) >= root.contrast("#f7f8fa", c) ? "#0d0e11" : "#f7f8fa" }
    // Neutral smoked glass, one accent, which is the ink itself until one is chosen.
    function nihilColours(): var {
        const dark = !root.light
        const text = Qt.color(dark ? "#f5f6f8" : "#121317")
        const named = { blue: "#9ccbf2", green: "#a8d5a2", orange: "#ff8d72", yellow: "#f1c76b" }
        const name = String(root.wish.accent ?? "white")
        const hand = String(root.wish.customAccent ?? "")
        const seed = name === "wallpaper" ? root.pal.primary : name === "custom" ? (/^#[0-9a-f]{6}$/i.test(hand) ? hand : "#9ccbf2") : named[name]
        let accent = text
        if (seed) { const s = Qt.color(seed); accent = Qt.hsla(Math.max(0, s.hslHue), Math.min(s.hslSaturation, dark ? 0.85 : 0.6), dark ? Math.max(0.7, s.hslLightness) : 0.36, 1) }
        const base = Qt.color(dark ? "#0f1013" : "#f1f2f5")
        return {
            surface: base, high: dark ? "#1a1b20" : "#e4e6eb", highest: dark ? "#26272d" : "#d8dae0",
            rail: dark ? "#131418" : "#e9ebef", canvas: dark ? "#0c0d0f" : "#f7f8fa", card: dark ? "#1a1b20" : "#ffffff", raised: dark ? "#1c1d22" : "#ffffff",
            ink: text, accent: accent, inkAccent: root.inkOver(accent), secondary: root.mix(text, base, 0.25), tertiary: root.mix(text, base, 0.12),
            folderFront: root.mix(base, text, dark ? 0.3 : 0.24), folderBack: root.mix(base, text, dark ? 0.18 : 0.38),
            plate: accent, plateInk: root.inkOver(accent), selection: root.alpha(text, dark ? 0.13 : 0.1), selectionHover: root.alpha(text, dark ? 0.18 : 0.14)
        }
    }
    // The terminal's ground, ink and hues; lines instead of steps of tone.
    function ansiColours(): var {
        const t = root.terminal
        const fits = t.term0 !== undefined && (root.luminance(t.term0) < 0.18) !== root.light
        const ground = Qt.color(fits ? t.term0 : root.key("surface", "#131316", "#f8f9fb"))
        const ink = Qt.color(fits ? t.term15 : root.key("on_surface", "#e6e7eb", "#1a1b1f"))
        const names = ["red", "green", "yellow", "blue", "magenta", "cyan"]
        const hues = names.map((_, i) => root.readable(fits ? t["term" + (i + 1)] : root.pal.primary ?? ink, ground, ink))
        const asked = String(root.wish.accent || "wallpaper")
        const hand = String(root.wish.accentOwn ?? "")
        const at = names.indexOf(asked)
        const seed = asked === "ink" ? ink : at >= 0 ? hues[at] : asked === "own" && /^#?[0-9a-f]{6}$/i.test(hand) ? "#" + hand.replace("#", "") : root.pal.primary ?? hues[3]
        const accent = root.readable(seed, ground, ink)
        const line = root.mix(ink, ground, root.light ? 0.66 : 0.7)
        return {
            surface: ground, high: root.mix(ground, ink, 0.08), highest: root.mix(ground, ink, 0.14),
            rail: ground, canvas: ground, card: root.mix(ground, ink, 0.05), raised: ground, line: line, rim: line, edge: "transparent", shadow: "transparent",
            ink: ink, accent: accent, inkAccent: root.contrast(ground, accent) >= root.contrast(ink, accent) ? ground : ink,
            secondary: hues[2], tertiary: hues[4], danger: hues[0], success: hues[1], warning: hues[2],
            folderFront: accent, folderBack: root.mix(accent, ground, 0.35), plate: accent, plateInk: root.contrast(ground, accent) >= root.contrast(ink, accent) ? ground : ink,
            inset: "transparent", insetShadow: "transparent", insetLight: "transparent"
        }
    }
    // Calm neutral layers with a hairline round what is raised; the accent only marks.
    function waffleColours(): var {
        const seed = Qt.color(root.wish.accent === "custom" && /^#[0-9a-f]{6}$/i.test(String(root.wish.customAccent ?? "")) ? root.wish.customAccent : root.wish.accent === "syrup" ? "#d08a2e" : root.pal.primary ?? "#4f8fd9")
        const tint = root.wish.material === "solid" ? 0 : Math.min(seed.hslSaturation, root.light ? 0.22 : 0.14)
        const step = l => Qt.hsla(Math.max(0, seed.hslHue), tint, l, 1)
        return {
            surface: step(root.light ? 0.952 : 0.125), high: step(root.light ? 0.93 : 0.17), highest: step(root.light ? 0.9 : 0.21),
            rail: step(root.light ? 0.945 : 0.115), canvas: step(root.light ? 0.98 : 0.15), card: step(root.light ? 1 : 0.18), raised: step(root.light ? 0.985 : 0.175),
            line: root.ownInk(0.08), rim: root.ownInk(0.1), edge: "transparent",
            accent: root.readable(seed, step(root.light ? 0.98 : 0.15), root.light ? "#000000" : "#ffffff"), plate: root.ownInk(root.light ? 0.06 : 0.1),
            selection: root.ownInk(root.light ? 0.07 : 0.1), selectionHover: root.ownInk(root.light ? 0.1 : 0.14),
            inset: root.light ? Qt.rgba(1, 1, 1, 0.86) : Qt.rgba(0, 0, 0, 0.22), insetShadow: "transparent", insetLight: "transparent"
        }
    }
    // One sheet parted by hairlines, controls in ink.
    function irisColours(): var {
        const ground = root.ground(root.key("surface", "#131316", "#f8f9fb"))
        const ink = Qt.color(root.key("on_surface", "#e6e7eb", "#1a1b1f"))
        return {
            rail: ground, canvas: ground, edge: "transparent", rim: root.ownInk(root.light ? 0.08 : 0.1), solid: ink, solidInk: root.inkOver(ink),
            plate: root.alpha(ink, root.light ? 0.08 : 0.11), inset: root.alpha(ink, root.light ? 0.05 : 0.07), insetShadow: "transparent", insetLight: "transparent"
        }
    }

    readonly property color surface: root.own.surface ?? root.ground(root.key("surface", "#131316", "#f8f9fb"))
    readonly property color high: root.own.high ?? (root.ground(root.key("surface_container_high", "#22242a", "#e8e9ee")))
    readonly property color highest: root.own.highest ?? (root.ground(root.key("surface_container_highest", "#2c2e34", "#e1e3e8")))

    readonly property color canvas: root.own.canvas ?? (root.light ? root.mix(root.surface, root.highest, 0.35) : root.surface)
    readonly property color rail: root.own.rail ?? (root.light ? root.mix(root.surface, root.highest, 0.75) : root.mix(root.surface, root.high, 0.55))
    readonly property color card: root.own.card ?? (root.light ? root.mix(root.surface, "#ffffff", 0.75) : root.mix(root.surface, root.high, 0.8))
    // Solid hover/press steps over cards so hovering never drops a card to translucent fill.
    readonly property color cardHover: root.mix(root.card, root.ink, root.light ? 0.035 : 0.055)
    readonly property color cardPress: root.mix(root.card, root.ink, root.light ? 0.07 : 0.095)
    // Menus, sheets, tooltips: opaque, a step over everything.
    readonly property color raised: root.own.raised ?? (root.light ? "#ffffff" : root.mix(root.high, root.highest, 0.6))
    readonly property color line: root.own.line ?? (root.light ? Qt.rgba(0, 0, 0, 0.08) : Qt.rgba(1, 1, 1, 0.065))
    readonly property color fill: root.light ? Qt.rgba(0, 0, 0, 0.045) : Qt.rgba(1, 1, 1, 0.055)
    readonly property color fillHover: root.light ? Qt.rgba(0, 0, 0, 0.075) : Qt.rgba(1, 1, 1, 0.09)
    readonly property color fillPress: root.light ? Qt.rgba(0, 0, 0, 0.11) : Qt.rgba(1, 1, 1, 0.13)
    // A field pressed into the surface: darker along its top edge, lit along its bottom one.
    readonly property color inset: root.own.inset ?? (root.light ? Qt.rgba(0, 0, 0, 0.05) : Qt.rgba(0, 0, 0, 0.22))
    readonly property color insetShadow: root.own.insetShadow ?? (root.light ? Qt.rgba(0, 0, 0, 0.1) : Qt.rgba(0, 0, 0, 0.42))
    readonly property color insetLight: root.own.insetLight ?? (root.light ? Qt.rgba(1, 1, 1, 0.9) : Qt.rgba(1, 1, 1, 0.07))
    // The edge of light along the top of what is raised.
    readonly property color edge: root.own.edge ?? (root.light ? Qt.rgba(1, 1, 1, 0.9) : Qt.rgba(1, 1, 1, 0.075))
    readonly property color shadow: root.own.shadow ?? (root.light ? Qt.rgba(0, 0, 0, 0.16) : Qt.rgba(0, 0, 0, 0.5))
    readonly property color scrim: root.light ? Qt.rgba(0.95, 0.95, 0.97, 0.6) : Qt.rgba(0.02, 0.02, 0.03, 0.62)

    readonly property color ink: root.own.ink ?? (root.key("on_surface", "#e6e7eb", "#1a1b1f"))
    readonly property color ink2: root.legible(0.68)
    readonly property color ink3: root.legible(0.52)
    readonly property color inkNav: root.mix(root.rail, root.ink, 0.86)

    readonly property color accent: root.own.accent ?? (root.pal.primary ? (root.ownPalette ? root.pal.primary : root.toned(root.pal.primary)) : (root.light ? "#2f62c9" : "#a8c7fa"))
    readonly property color inkAccent: root.own.inkAccent ?? (root.ownPalette && root.pal.on_primary ? root.pal.on_primary : (root.luminance(root.accent) > 0.4 ? "#0d0e11" : "#ffffff"))
    // A system accent shown in the other mode: deep on light, pale on dark.
    function toned(c: color): color {
        const k = Qt.color(c)
        return Qt.hsla(Math.max(0, k.hslHue), Math.min(k.hslSaturation, root.light ? 0.6 : 0.8), root.light ? 0.42 : 0.78, 1)
    }
    readonly property color accentInk: {
        for (let step = 0; step <= 10; step++) {
            const c = root.mix(root.ink, root.accent, 1 - step / 10)
            if (root.contrast(c, root.rail) >= 4.5 && root.contrast(c, root.canvas) >= 4.5) return c
        }
        return root.ink
    }
    // The ring round what floats, for the families that draw one.
    readonly property color rim: root.own.rim ?? "transparent"
    // What is on, or where one is: its plate and what is written on it; and the one key a view asks for.
    readonly property color plate: root.own.plate ?? root.accentPlate
    readonly property color plateInk: root.own.plateInk ?? (root.material ? root.accentInk : root.ink)
    readonly property color solid: root.own.solid ?? root.accent
    readonly property color solidInk: root.own.solidInk ?? root.inkAccent
    readonly property color accentPlate: root.alpha(root.accent, root.light ? 0.13 : 0.16)
    // What is chosen: the accent laid thin over the ground, never solid, so a folder drawn in the accent and the text
    // on it keep their own colours. A pane not in use shows its choice in grey.
    readonly property color selection: root.own.selection ?? (root.alpha(root.accent, root.light ? 0.2 : 0.24))
    readonly property color selectionHover: root.own.selectionHover ?? (root.alpha(root.accent, root.light ? 0.27 : 0.31))
    readonly property color secondary: root.own.secondary ?? (root.key("secondary", "#bfc6dc", "#565e71"))
    readonly property color tertiary: root.own.tertiary ?? (root.key("tertiary", "#debcdf", "#715573"))
    readonly property color danger: root.own.danger ?? (root.light ? "#d70015" : "#ff453a")
    readonly property color warning: root.own.warning ?? (root.light ? "#b25000" : "#ffb340")
    readonly property color success: root.own.success ?? (root.light ? "#248a3d" : "#30d158")
    // The colours a person can give a bookmark, by the name its look keeps.
    readonly property var tints: ({ accent: root.accentInk, secondary: root.secondary, tertiary: root.tertiary, red: root.danger, amber: root.warning, green: root.success })

    // Folders: the accent as two sheets, the back a step deeper, a paper between them.
    readonly property color folderFront: root.own.folderFront ?? (root.light ? root.mix(root.accent, "#ffffff", 0.42) : root.accent)
    readonly property color folderBack: root.own.folderBack ?? (root.light ? root.mix(root.accent, "#ffffff", 0.18) : root.mix(root.accent, "#000000", 0.28))
    readonly property color folderMark: root.alpha(root.mix(root.folderFront, "#000000", 0.55), 0.55)
    readonly property color paper: root.light ? "#ffffff" : root.mix(root.surface, root.ink, 0.16)
    readonly property color paperFold: root.light ? root.mix("#ffffff", "#000000", 0.1) : root.mix(root.surface, root.ink, 0.28)
    // A file's kind in the desktop's own hues, nothing invented.
    function kindColor(kind: string): color {
        switch (kind) {
        case "image": case "video": return root.tertiary
        case "audio": case "archive": case "disk": return root.secondary
        case "pdf": case "document": case "app": case "executable": return root.accent
        default: return root.ink3
        }
    }

    // ---- measure: the sizes as drawn, the density on top
    readonly property real density: Prefs.density
    function dp(value: real): real { return Math.round(value * root.density) }
    // How round the shell draws its corners: 1 its standard ladder, 0 square, up to 2.
    readonly property real shape: {
        if (root.ansi) return 0
        if (root.waffle) return 0.42
        if (root.nihil) return Math.max(0, Math.min(2, Number(root.wish.corners ?? 1)))
        if (root.family !== root.worn) return 1
        const r = Number(root.look.rounding)
        return isFinite(r) && root.look.rounding !== undefined ? Math.max(0, Math.min(2, r)) : 1
    }
    // A corner's radius: the density and the shell's shape on top. Pills and circles keep half their height.
    function round(value: real): real { return Math.round(value * root.density * root.shape) }
    readonly property real radius: root.round(12)
    readonly property real cardRadius: root.round(18)
    readonly property real corner: root.round(22)
    // A control as tall as `height`: a pill, or the family's own corner.
    function pill(height: real): real { return root.ansi ? 0 : root.waffle ? Math.min(height / 2, root.dp(5)) : height / 2 }
    // The panes: a card set into the window, one sheet parted by hairlines, or boxes drawn with a line.
    readonly property bool sheeted: root.iris
    readonly property bool boxed: root.ansi
    readonly property int boxRadius: root.ansi && String(root.wish.frame || "round") === "round" ? root.dp(7) : 0

    // ---- type
    readonly property real sizeScale: Number(root.look.sizeScale ?? root.typography.sizeScale ?? 1) || 1
    readonly property var installed: Qt.fontFamilies()
    // The face asked for, or the same one under the name a font pack gives it.
    function face(asked: string, otherwise: string): string {
        if (root.installed.includes(asked)) return asked
        const bare = n => n.toLowerCase().replace(/[^a-z0-9]/g, "")
        const near = asked.length > 0 ? root.installed.filter(n => bare(n).startsWith(bare(asked)) && !/propo/i.test(n)) : []
        return near.find(n => /mono$/i.test(n) && !/NL/.test(n)) ?? near[0] ?? otherwise
    }
    readonly property string mono: root.look.mono || root.typography.monospaceFont || "monospace"
    readonly property string systemSans: root.typography.mainFont || root.look.font || "sans-serif"
    // The shell hands the faces of the family it wears; any other family brings its own.
    readonly property string sans: root.ansi ? root.face(String(root.wish.font || "JetBrains Mono"), root.mono)
        : root.waffle ? root.face(String(root.wish.font?.family || "Noto Sans"), root.systemSans)
        : root.family === root.worn && root.look.font ? root.look.font
        : root.iris || root.nihil ? root.face("Geist", root.systemSans) : root.systemSans
    readonly property string title: root.ansi || root.waffle || root.family !== root.worn ? root.sans : root.look.title || root.typography.titleFont || root.sans
    // The interface's words in the case ANSi writes them; names of files and people never pass through here.
    function say(text: string): string {
        if (!root.ansi) return text
        const c = String(root.wish.letterCase || "lower")
        return c === "asis" ? text : c === "upper" ? text.toUpperCase() : text.toLowerCase()
    }
    readonly property string glyphs: "Material Symbols Rounded"
    readonly property int bold: root.ansi ? Font.Bold : Font.DemiBold
    // Whole pixels: a size between two is cut down to the lower one and drawn soft. The steps sit one under the shell's
    // own (15 px for its labels at 1x), so a list holds more and still reads beside it; nothing goes under 11. The
    // shell's size scale and the density sit on top.
    function type(value: real): real { return root.ansi ? Math.round(Math.max(9, Math.min(24, Number(root.wish.fontSize || 13))) * root.density) : Math.max(11, Math.round(value * root.density * root.sizeScale)) }
    readonly property real caption: root.type(12)
    readonly property real small: root.type(13)
    readonly property real body: root.type(14)
    readonly property real row: root.type(root.waffle || root.nihil ? 14 : 15)
    readonly property real head: root.type(17)
    readonly property real titleSize: root.type(22)
    readonly property real display: root.type(30)

    // ---- motion
    readonly property bool motion: Prefs.motion
    function ms(value: real): int { return root.motion ? value : 0 }
    readonly property int hoverMs: root.ms(65)
    readonly property int fast: root.ms(160)
    readonly property int normal: root.ms(220)
    readonly property int slow: root.ms(260)
}
