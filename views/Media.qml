import QtQuick
import Quickshell
import qs.services
import qs.kit

// What a file holds, drawn as itself: a picture at full sharpness, a film or a song to play, a page of a PDF, text in
// its language's colours, a typeface's specimen, an archive's first entries. Anything else shows its icon.
Item {
    id: root
    property var entry: null
    property bool large: false
    // The songs a song is among, to go on with once it ends.
    property var queue: []
    // The player at work, if this kind has one, and whether a film shown to its end is waited for.
    readonly property var player: face.item?.player ?? null
    signal ended()
    // How much closer a picture is looked at, and where; 1 fits it whole.
    property real zoom: 1
    property real panX: 0
    property real panY: 0
    readonly property bool zoomable: root.large && (root.kind === "image" || root.kind === "pdf")
    function zoomTo(value: real, x: real, y: real): void {
        if (!root.zoomable) return
        const to = Math.max(1, Math.min(16, value))
        const cx = x - root.width / 2, cy = y - root.height / 2, k = to / root.zoom
        root.panX = cx - (cx - root.panX) * k
        root.panY = cy - (cy - root.panY) * k
        root.zoom = to
        root.hold()
    }
    // The picture never leaves the look past its own edge.
    function hold(): void {
        const it = face.item
        const w = ((it?.shownW ?? root.width) * root.zoom - root.width) / 2, h = ((it?.shownH ?? root.height) * root.zoom - root.height) / 2
        root.panX = w > 0 ? Math.max(-w, Math.min(w, root.panX)) : 0
        root.panY = h > 0 ? Math.max(-h, Math.min(h, root.panY)) : 0
    }
    property bool admin: false
    // What the core knows of the file beyond its listing: size of a picture, streams of a film, pages, an archive's list.
    property var info: ({})
    readonly property string path: root.entry?.path ?? ""
    readonly property string kind: root.entry?.kind ?? ""
    readonly property string mime: root.entry?.mime ?? ""
    readonly property real dpr: root.Window.window?.devicePixelRatio ?? 1
    readonly property bool textual: root.kind === "text" || root.kind === "code"
    property var text: null
    property bool playing: false
    property int page: 0
    property bool source: false
    // A folder in the large look: what it holds, read once the arrows rest on it.
    property var held: null
    property string heldError: ""

    readonly property real ratio: {
        const w = root.info.width || root.info.media?.video?.width || 0
        const h = root.info.height || root.info.media?.video?.height || 0
        if (w > 0 && h > 0) return Math.max(0.42, Math.min(1.3, h / w))
        if (root.kind === "pdf") return 1.3
        if (root.kind === "video") return 0.5625
        return 0.75
    }
    implicitHeight: {
        if (root.kind === "folder" || root.kind === "" || root.kind === "file" || root.kind === "executable" || root.kind === "document" || root.kind === "disk") return Theme.dp(170)
        if (root.textual || root.kind === "archive") return Theme.dp(300)
        if (root.kind === "font") return Theme.dp(260)
        if (root.kind === "audio") return Theme.dp(250)
        // A small picture takes no more room than it needs.
        if (root.kind === "image" && root.info.height > 0 && root.mime !== "image/svg+xml") return Math.round(Math.min(root.width * root.ratio, Math.max(Theme.dp(140), root.info.height + Theme.dp(24))))
        return Math.round(root.width * root.ratio)
    }

    readonly property string key: root.path + "|" + (root.entry?.mtime ?? 0)
    function reset(): void { root.info = ({}); root.text = null; root.held = null; root.heldError = ""; root.playing = root.large && (root.kind === "video" || root.kind === "audio"); root.page = 0; root.source = false; root.zoom = 1; root.panX = 0; root.panY = 0 }
    onPathChanged: root.reset()
    Component.onCompleted: { root.reset(); fetch.restart() }
    onKeyChanged: fetch.restart()
    // Arrows run through a folder fast: only the entry that stays asks the core.
    Timer {
        id: fetch
        interval: 90
        onTriggered: {
            const p = root.path
            if (p.length === 0) return
            Core.call("info", { path: p, admin: root.admin }, r => { if (root && r.ok && p === root.path) root.info = r })
            if (root.textual) Core.call("text", { path: p, limit: root.large ? 1048576 : 98304, admin: root.admin }, r => { if (root && r.ok && p === root.path) root.text = r })
            if (root.large && root.kind === "folder")
                Core.call("list", { path: p, hidden: Prefs.get("hidden"), sort: Prefs.get("sort"), desc: Prefs.get("desc"), dirsFirst: Prefs.get("dirsFirst"), counts: false, admin: root.admin }, r => {
                    if (!root || p !== root.path) return
                    root.heldError = r.ok ? "" : r.error
                    root.held = r.ok ? (r.entries ?? []) : []
                })
        }
    }

    // What the interface reads itself; anything else (PDF pages, AVIF, HEIC, JPEG XL, RAW ...) the core draws for it.
    readonly property var qtTypes: ["image/jpeg", "image/png", "image/gif", "image/webp", "image/bmp", "image/svg+xml", "image/tiff",
        "image/x-icon", "image/vnd.microsoft.icon", "image/x-tga", "image/vnd.wap.wbmp"]
    readonly property bool qtReads: root.qtTypes.includes(root.mime)
    // The file's own address, worked out from the entry alone: a face about to give way to another kind never asks Qt
    // for a file that is not its kind.
    function direct(e: var): string { return e && e.kind === "image" && root.qtTypes.includes(e.mime) ? Fmt.url(e.path) + "?" + (e.mtime ?? 0) : "" }
    readonly property int pages: root.kind === "pdf" ? Math.max(1, Number(root.info.pdf?.pages ?? 1)) : 1

    component Icon: Item {
        FileIcon {
            anchors.centerIn: parent
            size: Math.min(parent.width, parent.height, Theme.dp(root.large ? 360 : 150))
            entry: root.entry
        }
    }

    Loader {
        id: face
        width: parent.width
        height: parent.height
        x: root.panX
        y: root.panY
        scale: root.zoom
        sourceComponent: {
            if (!root.entry) return null
            switch (root.kind) {
            case "image": return root.mime === "image/gif" || root.mime === "image/webp" ? animated : picture
            case "pdf": return picture
            case "video": return film
            case "audio": return song
            case "text": case "code": return lines
            case "font": return specimen
            case "archive": return archive
            case "app": return app
            case "folder": return root.large ? peek : icon
            }
            return icon
        }
    }

    Component { id: icon; Icon {} }
    MouseArea {
        anchors.fill: parent
        visible: root.zoomable
        acceptedButtons: root.zoom > 1 ? Qt.LeftButton : Qt.NoButton
        cursorShape: root.zoom > 1 ? (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor) : Qt.ArrowCursor
        property point from
        property point pan
        onPressed: mouse => { from = Qt.point(mouse.x, mouse.y); pan = Qt.point(root.panX, root.panY) }
        onPositionChanged: mouse => { if (!pressed) return; root.panX = pan.x + mouse.x - from.x; root.panY = pan.y + mouse.y - from.y; root.hold() }
        onWheel: wheel => { const d = wheel.angleDelta.y; if (d !== 0) root.zoomTo(root.zoom * Math.pow(1.0018, d), wheel.x, wheel.y) }
    }
    PinchHandler {
        enabled: root.zoomable
        target: null
        property real from: 1
        onActiveChanged: if (active) from = root.zoom
        onActiveScaleChanged: if (active) root.zoomTo(from * activeScale, centroid.position.x, centroid.position.y)
    }
    TapHandler {
        enabled: root.zoomable
        onDoubleTapped: point => root.zoomTo(root.zoom > 1 ? 1 : 3, point.position.x, point.position.y)
    }

    // A folder looked into without going in: its things as the grid lays them out, pictures as pictures.
    Component {
        id: peek
        Item {
            id: pk
            Txt {
                anchors.centerIn: parent
                visible: root.held !== null && root.held.length === 0
                text: root.heldError.length > 0 ? Errors.text(root.heldError) : I18n.tr("This folder is empty")
                size: Theme.row
                color: Qt.rgba(1, 1, 1, 0.62)
            }
            GridView {
                id: grid
                // A few things large, many smaller: the folder fills the look either way.
                readonly property int n: (root.held ?? []).length
                readonly property real side: Theme.dp(grid.n <= 6 ? 148 : grid.n <= 24 ? 108 : 84)
                readonly property int across: Math.max(1, Math.min(grid.n, Math.floor(pk.width / grid.cellWidth)))
                anchors.horizontalCenter: parent.horizontalCenter
                width: grid.across * grid.cellWidth
                height: Math.min(pk.height, grid.contentHeight)
                y: Math.max(0, Math.round((pk.height - grid.height) / 2))
                cellWidth: grid.side + Theme.dp(48)
                cellHeight: grid.side + Theme.dp(60)
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.held ?? []
                delegate: Item {
                    id: thing
                    required property var modelData
                    width: grid.cellWidth
                    height: grid.cellHeight
                    FileIcon {
                        x: Math.round((thing.width - width) / 2)
                        y: Theme.dp(8)
                        size: grid.side
                        entry: thing.modelData
                    }
                    Txt {
                        x: Theme.dp(8)
                        y: grid.side + Theme.dp(16)
                        width: thing.width - Theme.dp(16)
                        text: thing.modelData.name
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                        maximumLineCount: 2
                        size: Theme.small
                        color: "#f4f5f7"
                    }
                }
            }
        }
    }

    Component {
        id: picture
        Item {
            id: pic
            // The page the core drew, at the size this face takes on screen.
            property string drawn: ""
            readonly property int side: Math.round(Math.max(64, width, height) * root.dpr)
            // Looked at closer, it is decoded closer: a step at a time, so a turn of the wheel does not read it again.
            readonly property int detail: root.zoom <= 1.05 ? 1 : root.zoom <= 2.2 ? 2 : root.zoom <= 4.5 ? 4 : 8
            readonly property real shownW: img.width
            readonly property real shownH: img.height
            readonly property int count: root.qtReads ? img.frameCount : root.pages
            function draw(): void {
                if (root.qtReads || root.path.length === 0) return
                const p = root.path, page = root.page
                Core.call("render", { path: p, page: page, side: Math.min(6000, pic.side * pic.detail) }, r => { if (r.ok && p === root.path && page === root.page) pic.drawn = r.file })
            }
            onSideChanged: redraw.restart()
            onDetailChanged: redraw.restart()
            Connections {
                target: root
                function onPageChanged() { redraw.restart() }
                function onKeyChanged() { pic.drawn = ""; redraw.restart() }
            }
            Timer { id: redraw; interval: 120; onTriggered: pic.draw() }
            Component.onCompleted: pic.draw()

            Icon { anchors.fill: parent; visible: img.status !== Image.Ready }
            Image {
                id: img
                // Drawn at its own size, as a browser draws a picture; only a larger one shrinks to fit the face. It loads no
                // larger than the face and is never enlarged: Qt enlarges a picture up to sourceSize when it keeps the
                // aspect, so the aspect is kept here, by the size. A vector keeps it in Qt, as Qt draws it at any size.
                readonly property real fit: implicitWidth > 0 && implicitHeight > 0 ? Math.min(1, pic.width / implicitWidth, pic.height / implicitHeight) : 0
                anchors.centerIn: parent
                width: img.fit > 0 ? implicitWidth * img.fit : pic.width
                height: img.fit > 0 ? implicitHeight * img.fit : pic.height
                source: root.qtReads ? root.direct(root.entry) : pic.drawn.length > 0 ? Fmt.url(pic.drawn) : ""
                fillMode: root.mime === "image/svg+xml" ? Image.PreserveAspectFit : Image.Stretch
                asynchronous: true
                cache: false
                // The last picture stays until the next one is in: no blink between two photos.
                retainWhileLoading: root.large
                smooth: true
                mipmap: true
                autoTransform: true
                currentFrame: root.qtReads ? root.page : 0
                sourceSize.width: Math.round(Math.max(64, pic.width) * root.dpr * pic.detail)
                sourceSize.height: Math.round(Math.max(64, pic.height) * root.dpr * pic.detail)
                opacity: status === Image.Ready || root.large && status === Image.Loading ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Theme.fast } }
            }
            // Pages of a PDF.
            Rectangle {
                visible: pic.count > 1 && root.zoom === 1
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Theme.dp(8)
                height: Theme.dp(32)
                width: pager.width + Theme.dp(8)
                radius: Theme.pill(height)
                color: Qt.rgba(0.05, 0.05, 0.07, 0.72)
                Row {
                    id: pager
                    anchors.centerIn: parent
                    Act { size: Theme.dp(28); glyph: "chevron_left"; tint: "#ffffff"; round: true; enabled: root.page > 0; onClicked: root.page-- }
                    Txt { anchors.verticalCenter: parent.verticalCenter; text: (root.page + 1) + " / " + pic.count; color: "#ffffff"; size: Theme.small; font.features: { "tnum": 1 } }
                    Act { size: Theme.dp(28); glyph: "chevron_right"; tint: "#ffffff"; round: true; enabled: root.page < pic.count - 1; onClicked: root.page++ }
                }
            }
        }
    }

    Component {
        id: animated
        Item {
            Icon { anchors.fill: parent; visible: anim.status !== AnimatedImage.Ready }
            AnimatedImage {
                id: anim
                // At its own size, shrunk only to fit, as the still picture.
                readonly property real fit: implicitWidth > 0 && implicitHeight > 0 ? Math.min(1, parent.width / implicitWidth, parent.height / implicitHeight) : 0
                anchors.centerIn: parent
                width: anim.fit > 0 ? implicitWidth * anim.fit : parent.width
                height: anim.fit > 0 ? implicitHeight * anim.fit : parent.height
                source: root.direct(root.entry)
                asynchronous: true
                cache: false
                playing: root.visible
                smooth: true
            }
        }
    }

    Component {
        id: film
        Item {
            // The poster: the film's own frame across the whole face, its icon while there is none.
            FileIcon {
                id: poster
                anchors.fill: parent
                visible: !root.playing
                opacity: poster.showThumb ? 1 : 0
                size: height
                across: width
                crop: root.ratio > 0
                entry: root.entry
                badge: false
            }
            readonly property var player: reel.item
            FileIcon {
                anchors.centerIn: parent
                visible: !root.playing && poster.thumbSettled && !poster.showThumb
                size: Math.min(parent.width, parent.height, Theme.dp(root.large ? 360 : 150))
                allowThumb: false
                entry: root.entry
            }
            Rectangle {
                visible: !root.playing
                anchors.centerIn: parent
                width: Theme.dp(root.large ? 72 : 52)
                height: width
                radius: width / 2
                color: playMouse.containsMouse ? Qt.rgba(0, 0, 0, 0.72) : Qt.rgba(0, 0, 0, 0.55)
                Glyph { anchors.centerIn: parent; name: "play_arrow"; fill: 1; size: parent.width * 0.55; color: "#ffffff" }
                MouseArea { id: playMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.playing = true }
            }
            Loader {
                id: reel
                anchors.fill: parent
                active: root.playing
                source: "Player.qml"
                onLoaded: { item.video = true; item.autoplay = true; item.source = Qt.binding(() => root.path); item.ended.connect(root.ended) }
            }
        }
    }

    Component {
        id: song
        Item {
            FileIcon {
                id: cover
                anchors.horizontalCenter: parent.horizontalCenter
                y: Theme.dp(4)
                size: Math.min(parent.width, parent.height - Theme.dp(56))
                entry: root.entry
            }
            readonly property var player: bar.item
            Loader {
                id: bar
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(parent.width, Theme.dp(620))
                anchors.bottom: parent.bottom
                height: Theme.dp(40)
                source: "Player.qml"
                onLoaded: {
                    item.video = false
                    item.autoplay = root.large
                    item.entry = Qt.binding(() => root.entry)
                    item.queue = Qt.binding(() => root.queue)
                    item.length = Qt.binding(() => root.info.media?.duration ?? 0)
                    item.source = Qt.binding(() => root.path)
                }
            }
        }
    }

    Component {
        id: lines
        Item {
        // Large, the text sits on a page of its own, as wide as reads well.
        Inset {
            id: sheet
            anchors.horizontalCenter: parent.horizontalCenter
            width: root.large ? Math.min(parent.width, Theme.dp(940)) : parent.width
            height: parent.height
            radius: Theme.round(14)
            color: root.large ? Theme.card : Theme.inset
            clip: true
            readonly property bool markdown: root.mime === "text/markdown" || root.path.toLowerCase().endsWith(".md")
            Flickable {
                id: flick
                anchors.fill: parent
                anchors.margins: Theme.dp(root.large ? 28 : 12)
                contentWidth: Math.max(width, body.item ? body.item.implicitWidth : 0)
                contentHeight: body.item ? body.item.implicitHeight : 0
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                Loader {
                    id: body
                    width: flick.width
                    sourceComponent: sheet.markdown && !root.source ? rich : code
                }
            }
            Act {
                visible: sheet.markdown
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Theme.dp(6)
                size: Theme.dp(28)
                glyphSize: Theme.dp(16)
                glyph: root.source ? "article" : "code"
                tip: root.source ? I18n.tr("Show as page") : I18n.tr("Show the source")
                onClicked: root.source = !root.source
            }
            Txt {
                visible: root.text && root.text.truncated
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                anchors.margins: Theme.dp(8)
                text: I18n.tr("Only the start is shown")
                size: Theme.caption
                color: Theme.ink3
            }
        }
        }
    }
    Component {
        id: rich
        // The core lays the page out in the theme's colours; a new theme or width lays it out again.
        Text {
            id: page
            property string html: ""
            readonly property real base: root.large ? Math.round(Theme.row * 1.08) : Theme.body
            readonly property string look: [Theme.ink, Theme.ink2, Theme.ink3, Theme.line, Theme.fill, Theme.accent, Theme.mono, page.base, Math.round(page.width / 32), root.key].join("|")
            onLookChanged: ask.restart()
            Timer {
                id: ask
                interval: 60
                onTriggered: {
                    const p = root.path
                    if (p.length === 0 || page.width <= 0) return
                    // Colours as #AARRGGBB: Qt reads that form both in styles and in attributes.
                    const look = { ink: String(Theme.ink), ink2: String(Theme.ink2), ink3: String(Theme.ink3), line: String(Theme.alpha(Theme.ink, 0.14)), fill: String(Theme.fill),
                        accent: String(Theme.accent), mono: Theme.mono, base: page.base, width: Math.max(64, page.width - 4) }
                    Core.call("markdown", { path: p, limit: root.large ? 1048576 : 98304, look: look, admin: root.admin }, r => { if (root && r.ok && p === root.path) page.html = r.html })
                }
            }
            text: page.html
            textFormat: Text.RichText
            wrapMode: Text.Wrap
            color: Theme.ink
            linkColor: Theme.accent
            font.family: Theme.sans
            font.pixelSize: page.base
            renderType: Text.NativeRendering
            font.hintingPreference: Font.PreferDefaultHinting
            onLinkActivated: link => Qt.openUrlExternally(link)
            HoverHandler { cursorShape: page.hoveredLink.length > 0 ? Qt.PointingHandCursor : Qt.ArrowCursor }
        }
    }
    Component {
        id: code
        Loader {
            source: "Code.qml"
            onLoaded: { item.fileName = Fmt.name(root.path); item.text = Qt.binding(() => root.text ? root.text.text : "") }
            onStatusChanged: if (status === Loader.Error) sourceComponent = plain
        }
    }
    Component {
        id: plain
        TextEdit {
            readOnly: true
            selectByMouse: true
            textFormat: TextEdit.PlainText
            text: root.text ? root.text.text : ""
            color: Theme.ink
            font.family: Theme.mono
            font.pixelSize: Theme.small
            renderType: TextEdit.NativeRendering
            font.hintingPreference: Font.PreferDefaultHinting
        }
    }

    Component {
        id: specimen
        Item {
            FontLoader { id: face; source: root.entry?.kind === "font" ? Fmt.url(root.entry.path) : "" }
            Column {
                anchors.fill: parent
                spacing: Theme.dp(6)
                visible: face.status === FontLoader.Ready
                Text { text: "Aa"; font.family: face.name; font.pixelSize: Theme.dp(root.large ? 140 : 86); color: Theme.ink; width: parent.width; elide: Text.ElideRight }
                Text { width: parent.width; elide: Text.ElideRight; text: face.name; font.family: Theme.sans; font.pixelSize: Theme.body; font.weight: Font.DemiBold; color: Theme.ink2 }
                Text { text: "ABCDEFGHIJKLMNOPQRSTUVWXYZ"; font.family: face.name; font.pixelSize: Theme.head; color: Theme.ink; width: parent.width; wrapMode: Text.WrapAnywhere }
                Text { text: "abcdefghijklmnopqrstuvwxyz 0123456789"; font.family: face.name; font.pixelSize: Theme.head; color: Theme.ink; width: parent.width; wrapMode: Text.WrapAnywhere }
                Text { text: I18n.tr("The quick brown fox jumps over the lazy dog."); font.family: face.name; font.pixelSize: Theme.row; color: Theme.ink2; width: parent.width; wrapMode: Text.Wrap }
            }
            Icon { anchors.fill: parent; visible: face.status === FontLoader.Error }
        }
    }

    Component {
        id: archive
        Inset {
            radius: Theme.round(14)
            clip: true
            readonly property var a: root.info.archive ?? null
            Icon { anchors.fill: parent; visible: !parent.a }
            ListView {
                anchors.fill: parent
                anchors.margins: Theme.dp(8)
                clip: true
                visible: !!parent.a
                model: parent.a ? parent.a.top : []
                boundsBehavior: Flickable.StopAtBounds
                delegate: Item {
                    required property var modelData
                    width: ListView.view.width
                    height: Theme.dp(26)
                    readonly property bool folder: (root.info.archive.entries ?? []).some(n => n.replace(/^\.\//, "").startsWith(modelData + "/"))
                    Glyph { id: g; x: Theme.dp(4); anchors.verticalCenter: parent.verticalCenter; name: parent.folder ? "folder" : "draft"; fill: 1; size: Theme.dp(16); color: parent.folder ? Theme.folderFront : Theme.ink3 }
                    Txt { anchors.left: g.right; anchors.leftMargin: Theme.dp(8); anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; text: modelData; size: Theme.body; elide: Text.ElideMiddle }
                }
            }
        }
    }

    Component {
        id: app
        Item {
            readonly property string iconFile: root.info.desktop?.icon ? (root.info.desktop.icon.startsWith("/") ? root.info.desktop.icon : Quickshell.iconPath(root.info.desktop.icon, true)) : ""
            Icon { anchors.fill: parent; visible: parent.iconFile.length === 0 }
            Image {
                visible: parent.iconFile.length > 0
                anchors.centerIn: parent
                width: Math.min(parent.width, parent.height, Theme.dp(128))
                height: width
                source: parent.iconFile.length > 0 ? (parent.iconFile.startsWith("/") ? Fmt.url(parent.iconFile) : parent.iconFile) : ""
                sourceSize: Qt.size(width * root.dpr, height * root.dpr)
                fillMode: Image.PreserveAspectFit
            }
        }
    }
}
