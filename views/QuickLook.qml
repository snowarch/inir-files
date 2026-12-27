import QtQuick
import qs.services
import qs.kit

// The chosen file over the whole window, as large as it goes, with the folder's other files in a strip under it.
// Arrows walk the folder, the wheel looks closer, S lets the pictures pass on their own; Space or Esc closes.
FocusScope {
    id: root
    required property var browser
    property var pane: null
    readonly property var folder: root.pane ? root.pane.folder : null
    readonly property bool shown: root.pane !== null
    readonly property var entry: root.folder ? root.folder.currentEntry ?? root.folder.chosen()[0] ?? null : null
    readonly property bool film: root.entry?.kind === "video" || root.entry?.kind === "audio"
    // The pictures pass on their own, and what is written over them gives way until the pointer moves.
    property bool passing: false
    property bool still: false
    readonly property bool bare: root.passing && root.still
    readonly property color ink: "#f4f5f7"
    anchors.fill: parent
    z: 750
    visible: opacity > 0
    opacity: root.shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

    function toggle(p: var): void {
        if (root.shown) { root.close(); return }
        if (!p || p.folder.selCount === 0) return
        root.pane = p
        root.forceActiveFocus()
    }
    function close(): void {
        const p = root.pane
        root.passing = false
        root.browser.setFullscreen(false)
        root.pane = null
        if (p) p.forceActiveFocus()
    }
    function step(way: int): void {
        const f = root.folder
        if (f && f.current + way >= 0 && f.current + way < f.count) f.moveTo(Math.max(0, f.current + way), false, false)
    }
    // The next picture or film from here, round to the first.
    function pass(): void {
        const f = root.folder
        if (!f) return
        for (let k = 1; k <= f.count; k++) {
            const i = (f.current + k) % f.count, e = f.all[i]
            if (e.kind === "image" || e.kind === "video") { f.moveTo(i, false, false); return }
        }
        root.passing = false
    }
    function openIt(): void { const e = root.entry; root.close(); if (e) root.browser.actions.open(root.browser.activePane, [e]) }
    function woke(): void { root.still = false; rest.restart() }
    Timer { id: rest; interval: 1600; onTriggered: root.still = true }
    Timer {
        interval: 4000
        repeat: true
        running: root.shown && root.passing && root.entry?.kind !== "video"
        onTriggered: root.pass()
    }
    HoverHandler {
        id: hand
        // Only a pointer that moved wakes the bar, not what moves under it.
        property point at
        cursorShape: root.bare ? Qt.BlankCursor : Qt.ArrowCursor
        onPointChanged: { const p = hand.point.scenePosition; if (Math.abs(p.x - at.x) + Math.abs(p.y - at.y) > 2) { at = Qt.point(p.x, p.y); root.woke() } }
    }
    onPassingChanged: root.woke()

    Keys.onPressed: event => {
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0, p = look.player
        if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier)) return
        switch (event.key) {
        case Qt.Key_Escape: if (root.passing) { root.passing = false; root.browser.setFullscreen(false) } else root.close(); break
        case Qt.Key_Space: root.close(); break
        case Qt.Key_Left: if (shift && p) p.seek(p.position - 5000); else root.step(-1); break
        case Qt.Key_Right: if (shift && p) p.seek(p.position + 5000); else root.step(1); break
        case Qt.Key_Up: if (p) p.volume(0.05); else root.step(-1); break
        case Qt.Key_Down: if (p) p.volume(-0.05); else root.step(1); break
        case Qt.Key_K: if (p) p.toggle(); break
        case Qt.Key_J: if (p) p.seek(p.position - 10000); break
        case Qt.Key_L: if (p) p.seek(p.position + 10000); break
        case Qt.Key_M: if (p) p.mute(); break
        case Qt.Key_Plus: case Qt.Key_Equal: look.zoomTo(look.zoom * 1.5, look.width / 2, look.height / 2); break
        case Qt.Key_Minus: look.zoomTo(look.zoom / 1.5, look.width / 2, look.height / 2); break
        case Qt.Key_0: look.zoomTo(1, look.width / 2, look.height / 2); break
        case Qt.Key_S: root.passing = !root.passing; break
        case Qt.Key_F: root.browser.setFullscreen(!root.browser.fullscreen); break
        case Qt.Key_Delete: root.browser.actions.trash(root.pane); break
        // Pages of a document.
        case Qt.Key_PageDown: if (look.page < look.pages - 1) look.page++; break
        case Qt.Key_PageUp: if (look.page > 0) look.page--; break
        case Qt.Key_Return: case Qt.Key_Enter: root.openIt(); break
        default: return
        }
        event.accepted = true
    }

    Rectangle {
        anchors.fill: parent
        color: "#0b0b0d"
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.close(); onWheel: wheel => wheel.accepted = true }
    }

    Media {
        id: look
        anchors.fill: parent
        anchors.topMargin: root.bare ? 0 : bar.height
        anchors.leftMargin: root.passing ? 0 : Theme.dp(64)
        anchors.rightMargin: root.passing ? 0 : Theme.dp(64)
        anchors.bottomMargin: root.bare ? 0 : strip.visible ? strip.height + Theme.dp(26) : Theme.dp(28)
        clip: look.zoom > 1
        large: true
        admin: !!root.folder && root.folder.admin
        entry: root.shown ? root.entry : null
        queue: root.folder ? root.folder.all.filter(e => e.kind === "audio") : []
        onEnded: if (root.passing) root.pass()
    }

    Item {
        id: bar
        width: parent.width
        height: Theme.dp(56)
        opacity: root.bare ? 0 : 1
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        Column {
            anchors.left: parent.left
            anchors.leftMargin: Theme.dp(22)
            anchors.right: tools.left
            anchors.rightMargin: Theme.dp(12)
            anchors.verticalCenter: parent.verticalCenter
            Txt { width: parent.width; text: root.entry ? root.entry.name : ""; color: root.ink; size: Theme.row; strong: true }
            Txt {
                width: parent.width
                color: Qt.rgba(1, 1, 1, 0.62)
                size: Theme.small
                text: {
                    if (!root.entry) return ""
                    const i = look.info
                    const parts = [root.entry.comment]
                    if (i.width > 0) parts.push(i.width + " × " + i.height)
                    if (i.media && i.media.duration > 0) parts.push(Fmt.duration(i.media.duration))
                    if (i.pdf && i.pdf.pages > 0) parts.push(I18n.n("%1 page", "%1 pages", i.pdf.pages))
                    if (!root.entry.dir) parts.push(Fmt.size(root.entry.size))
                    else if (i.files + i.dirs > 0) parts.push(Fmt.items(i.files + i.dirs))
                    if (root.folder) parts.push((root.folder.current + 1) + " / " + root.folder.count)
                    return parts.filter(s => s).join(" · ")
                }
            }
        }
        Row {
            id: tools
            anchors.right: parent.right
            anchors.rightMargin: Theme.dp(14)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.dp(4)
            Pill {
                visible: look.zoom > 1.01
                anchors.verticalCenter: parent.verticalCenter
                compact: true
                height: Theme.dp(28)
                text: Math.round(look.zoom * 100) + "%"
                onClicked: look.zoomTo(1, look.width / 2, look.height / 2)
            }
            Act { glyph: root.passing ? "pause" : "slideshow"; tint: root.ink; round: true; tip: I18n.tr("Slideshow"); keys: "S"; onClicked: root.passing = !root.passing }
            Act { glyph: root.browser.fullscreen ? "fullscreen_exit" : "fullscreen"; tint: root.ink; round: true; tip: I18n.tr("Full screen"); keys: "F"; onClicked: root.browser.setFullscreen(!root.browser.fullscreen) }
            Act { glyph: "open_in_new"; tint: root.ink; round: true; tip: I18n.tr("Open"); keys: "Enter"; onClicked: root.openIt() }
            Act { id: withAct; glyph: "apps"; tint: root.ink; round: true; tip: I18n.tr("Open with"); onClicked: if (root.entry) root.browser.actions.openWithMenu([root.entry], withAct) }
            Act { glyph: "close"; tint: root.ink; round: true; tip: I18n.tr("Close"); keys: "Space"; onClicked: root.close() }
        }
    }

    // The folder's files, the one shown kept in the middle.
    ListView {
        id: strip
        readonly property real side: Theme.dp(52)
        visible: root.shown && !root.bare && (root.folder?.count ?? 0) > 1 && root.height > Theme.dp(460)
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width - Theme.dp(28), strip.count * (strip.side + strip.spacing) + strip.spacing)
        anchors.bottomMargin: Theme.dp(14)
        height: strip.side
        orientation: ListView.Horizontal
        spacing: Theme.dp(5)
        clip: true
        reuseItems: true
        cacheBuffer: strip.side * 4
        model: strip.visible ? root.folder.count : 0
        // Set by hand: the list lets go of a binding when its model changes.
        readonly property int now: root.folder?.current ?? -1
        onNowChanged: strip.currentIndex = strip.now
        onCountChanged: { strip.currentIndex = strip.now; strip.positionViewAtIndex(strip.now, ListView.Center) }
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: (strip.width - strip.side) / 2
        preferredHighlightEnd: (strip.width + strip.side) / 2
        highlightMoveDuration: Theme.normal
        boundsBehavior: Flickable.StopAtBounds
        delegate: Item {
            id: frame
            required property int index
            readonly property var entry: root.folder?.all[frame.index] ?? null
            readonly property bool on: strip.now === frame.index
            readonly property bool picture: frame.entry?.kind === "image" || frame.entry?.kind === "video"
            width: strip.side
            height: strip.side
            FileIcon {
                anchors.centerIn: parent
                size: frame.picture ? strip.side : strip.side * 0.7
                crop: frame.picture
                entry: frame.entry
                opacity: frame.on || over.containsMouse ? 1 : 0.55
            }
            Rectangle { visible: frame.on; anchors.fill: parent; color: "transparent"; border.width: Theme.dp(2); border.color: root.ink }
            MouseArea { id: over; anchors.fill: parent; hoverEnabled: true; onClicked: root.folder.moveTo(frame.index, false, false) }
        }
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            property real sum: 0
            onWheel: wheel => {
                sum += wheel.angleDelta.y || wheel.angleDelta.x
                if (Math.abs(sum) >= 120) { root.step(sum > 0 ? -1 : 1); sum = 0 }
            }
        }
    }

    Act {
        anchors.left: parent.left
        anchors.leftMargin: Theme.dp(14)
        anchors.verticalCenter: look.verticalCenter
        visible: !root.passing && !!root.folder && root.folder.current > 0
        size: Theme.dp(40)
        glyph: "chevron_left"
        tint: root.ink
        round: true
        onClicked: root.step(-1)
    }
    Act {
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(14)
        anchors.verticalCenter: look.verticalCenter
        visible: !root.passing && !!root.folder && root.folder.current < root.folder.count - 1
        size: Theme.dp(40)
        glyph: "chevron_right"
        tint: root.ink
        round: true
        onClicked: root.step(1)
    }
}
