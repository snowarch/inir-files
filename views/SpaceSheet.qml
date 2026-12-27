import QtQuick
import QtQuick.Controls.Basic as QQC
import qs.services
import qs.kit

// Interactive multi-core disk space analyzer: streams per-child sizes on the current filesystem, draws crisp
// proportional bars, lets the person drill into folders, jump to them, or move heavy items straight to the trash.
Sheet {
    id: root
    required property var pane
    property string startPath: ""
    property string path: ""
    property string token: ""
    property bool scanning: false
    property real total: 0
    property var items: []
    property string error: ""
    property int itemCount: 0
    property int skipped: 0
    property bool hasLinks: false
    readonly property bool limited: itemCount > items.length
    readonly property real otherBytes: Math.max(0, total - items.reduce((n, e) => n + e.size, 0))
    cardWidth: Theme.dp(600)
    title: I18n.tr("Disk space")

    readonly property real maxSize: root.items.length > 0 ? Math.max(1, root.items[0].size) : 1
    readonly property bool canUp: root.path.length > 1 && root.path !== root.startPath

    function analyze(dir: string): void {
        if (root.token.length > 0) Core.call("cancel", { token: root.token })
        root.path = dir
        root.token = "space-" + Math.random().toString(36).slice(2)
        root.items = []
        root.total = 0
        root.itemCount = 0
        root.skipped = 0
        root.hasLinks = false
        list.currentIndex = -1
        root.error = ""
        root.scanning = true
        const request = root.token
        Core.call("space_map", { token: request, path: dir }, r => {
            if (!root || root.token !== request || r.ok) return
            root.error = r.error
            root.stop()
        })
    }
    function goUp(): void {
        if (!root.canUp) return
        root.analyze(Fmt.parent(root.path))
    }
    function stop(): void {
        if (root.token.length > 0) { Core.call("cancel", { token: root.token }); root.token = "" }
        root.scanning = false
    }

    Component.onCompleted: {
        const p = root.startPath.length > 0 ? root.startPath : (root.pane.folder.mode === "folder" ? root.pane.folder.path : Core.home)
        root.startPath = p
        root.analyze(p)
    }
    onDismissed: root.stop()
    Component.onDestruction: root.stop()

    function revealEntry(entry: var): void {
        if (!entry.dir) root.pane.folder.focusPath = entry.path
        root.pane.folder.go(entry.dir ? entry.path : Fmt.parent(entry.path))
        root.close()
    }

    Keys.onPressed: event => {
        if ((event.key === Qt.Key_Backspace || (event.key === Qt.Key_Up && (event.modifiers & Qt.AltModifier))) && root.canUp) {
            root.goUp()
            event.accepted = true
        } else if (event.key === Qt.Key_F5) {
            root.analyze(root.path)
            event.accepted = true
        } else if (!root.scanning && list.count && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) {
            const step = event.key === Qt.Key_Down ? 1 : -1
            const next = list.activeFocus && list.currentIndex >= 0 ? list.currentIndex + step : step > 0 ? 0 : list.count - 1
            list.forceActiveFocus()
            list.currentIndex = Math.max(0, Math.min(list.count - 1, next))
            list.positionViewAtIndex(list.currentIndex, ListView.Contain)
            event.accepted = true
        }
    }

    Connections {
        target: Core
        function onReadyChanged() {
            if (!Core.ready && root.scanning) {
                root.error = "core"
                root.items = []
                root.stop()
            }
        }
        function onJobEvent(job) {
            if (job.kind !== "trash" || job.state !== "done" || root.closing) return
            const note = Core.jobNotes[job.job]
            if (note?.spaceToken === root.token) root.analyze(root.path)
        }
        function onSpaceMapEvent(ev) {
            if (ev.token !== root.token) return
            root.total = ev.total ?? 0
            root.items = ev.items ?? []
            root.itemCount = ev.count ?? root.items.length
            root.skipped = ev.skipped ?? 0
            root.hasLinks = ev.hasLinks === true
            if (ev.error) root.error = ev.error
            if (ev.done) {
                root.scanning = false
                list.currentIndex = -1
                list.positionViewAtBeginning()
            }
        }
    }

    Item {
        width: parent.width
        height: Theme.dp(28)
        Act {
            id: up
            visible: root.canUp
            size: Theme.dp(28)
            glyph: "arrow_upward"
            tip: I18n.tr("Enclosing folder")
            Accessible.name: tip
            keyboard: true
            onClicked: root.goUp()
        }
        Txt {
            anchors.left: up.visible ? up.right : parent.left
            anchors.leftMargin: up.visible ? Theme.dp(6) : 0
            anchors.right: refresh.left
            anchors.rightMargin: Theme.dp(8)
            anchors.verticalCenter: parent.verticalCenter
            text: Fmt.pretty(root.path)
            elide: Text.ElideMiddle
            color: Theme.ink2
        }
        Act {
            id: refresh
            anchors.right: parent.right
            size: Theme.dp(28)
            glyph: "refresh"
            tip: I18n.tr("Scan again")
            Accessible.name: tip
            keyboard: true
            keys: "F5"
            onClicked: root.analyze(root.path)
        }
    }

    Column {
        id: summary
        width: parent.width
        visible: !root.error
        spacing: Theme.dp(3)
        Row {
            spacing: Theme.dp(8)
            Ring {
                visible: root.scanning
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(16)
                height: width
                value: -1
            }
            Txt {
                width: Math.min(implicitWidth, root.room - (root.scanning ? Theme.dp(24) : 0))
                text: root.scanning
                    ? I18n.tr("Measuring…") + (root.total > 0 ? " · " + Fmt.size(root.total) : "")
                    : I18n.tr("%1 total · %2", Fmt.size(root.total), Fmt.items(root.itemCount))
                strong: !root.scanning
            }
        }
        Txt {
            visible: root.limited
            width: parent.width
            text: I18n.tr("Largest %1 shown · %2 in other items", Fmt.num(root.items.length, 0), Fmt.size(root.otherBytes))
            size: Theme.small
            color: Theme.ink2
        }
        Txt {
            visible: root.hasLinks
            width: parent.width
            text: I18n.tr("Hard links count once. Removing one may not free space.")
            size: Theme.small
            color: Theme.ink2
            wrapMode: Text.Wrap
        }
        Txt {
            visible: root.skipped > 0
            width: parent.width
            text: I18n.tr("Some locations skipped · %1", Fmt.num(root.skipped, 0))
            size: Theme.small
            color: Theme.warning
        }
    }

    // ---- ranked proportional breakdown
    Inset {
        width: parent.width
        height: Math.min(Theme.dp(400), Math.max(Theme.dp(120), root.height - Theme.dp(235) - (summary.visible ? summary.height : 0)))
        radius: Theme.radius

        ListView {
            id: list
            anchors.fill: parent
            anchors.margins: Theme.dp(6)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.items
            currentIndex: -1
            keyNavigationEnabled: false
            function activate(): void {
                const entry = root.items[currentIndex]
                if (!entry || root.scanning) return
                if (entry.dir) root.analyze(entry.path)
                else root.revealEntry(entry)
            }
            Keys.onReturnPressed: list.activate()
            Keys.onEnterPressed: list.activate()
            QQC.ScrollBar.vertical: Scroller {}

            delegate: Rectangle {
                id: row
                required property var modelData
                required property int index
                readonly property real share: root.total > 0 ? row.modelData.size / root.total : 0
                readonly property real barFrac: row.modelData.size / root.maxSize
                width: list.width
                height: Theme.dp(46)
                radius: Theme.round(9)
                color: rowHit.pressed ? Theme.fillPress : list.activeFocus && row.ListView.isCurrentItem ? Theme.alpha(Theme.accent, 0.18) : rowHover.hovered ? Theme.fill : "transparent"
                Behavior on color { ColorAnimation { duration: Theme.hoverMs } }
                HoverHandler { id: rowHover }

                Glyph {
                    id: rGlyph
                    x: Theme.dp(10)
                    y: Theme.dp(10)
                    name: row.modelData.dir ? "folder" : "draft"
                    size: Theme.dp(18)
                    fill: row.modelData.dir ? 1 : 0
                    color: row.modelData.dir ? Theme.folderFront : Theme.ink3
                }
                Txt {
                    anchors.left: rGlyph.right
                    anchors.leftMargin: Theme.dp(9)
                    anchors.right: stats.left
                    anchors.rightMargin: Theme.dp(10)
                    y: Theme.dp(9)
                    text: row.modelData.name
                    size: Theme.row
                    strong: row.index < 3
                    color: Theme.ink
                    elide: Text.ElideMiddle
                }
                Row {
                    id: stats
                    anchors.right: rowActs.left
                    anchors.rightMargin: Theme.dp(10)
                    y: Theme.dp(10)
                    spacing: Theme.dp(10)
                    Txt {
                        text: Fmt.size(row.modelData.size)
                        size: Theme.small
                        strong: true
                        color: Theme.ink
                        font.features: { "tnum": 1 }
                    }
                    Txt {
                        width: Theme.dp(36)
                        horizontalAlignment: Text.AlignRight
                        text: row.share > 0 && row.share < 0.01 ? "<1%" : Math.round(row.share * 100) + "%"
                        size: Theme.caption
                        color: Theme.ink3
                        font.features: { "tnum": 1 }
                    }
                }
                // Crisp proportional bar along the bottom of the row
                Rectangle {
                    x: Theme.dp(10)
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: Theme.dp(6)
                    width: parent.width - Theme.dp(20)
                    height: Theme.dp(3)
                    radius: Theme.pill(height)
                    color: Theme.fill
                    Rectangle {
                        height: parent.height
                        width: row.barFrac > 0 ? Math.max(height, parent.width * row.barFrac) : 0
                        radius: Theme.pill(height)
                        color: row.index === 0 ? Theme.accent : Theme.alpha(Theme.accent, row.index < 3 ? 0.72 : 0.45)
                        Behavior on width { NumberAnimation { duration: Theme.fast; easing.type: Easing.OutCubic } }
                    }
                }
                MouseArea {
                    id: rowHit
                    anchors.fill: parent
                    anchors.rightMargin: rowActs.width + Theme.dp(6)
                    hoverEnabled: true
                    cursorShape: row.modelData.dir ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: if (row.modelData.dir) root.analyze(row.modelData.path)
                }
                Row {
                    id: rowActs
                    opacity: rowHover.hovered ? 1 : 0
                    enabled: rowHover.hovered && !root.scanning
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.dp(6)
                    y: Theme.dp(6)
                    spacing: Theme.dp(2)
                    Act {
                        size: Theme.dp(26)
                        glyphSize: Theme.dp(15)
                        glyph: "open_in_new"
                        tip: row.modelData.dir ? I18n.tr("Open") : I18n.tr("Show in folder")
                        Accessible.name: tip
                        onClicked: root.revealEntry(row.modelData)
                    }
                    Act {
                        size: Theme.dp(26)
                        glyphSize: Theme.dp(15)
                        glyph: "delete"
                        tip: I18n.tr("Move to trash")
                        Accessible.name: tip
                        onClicked: {
                            const p = row.modelData.path
                            Core.job("trash", { paths: [p] }, { owner: root.pane.browser, spaceToken: root.token, say: I18n.n("%1 item moved to the trash", "%1 items moved to the trash", 1) })
                        }
                    }
                }
            }
        }

        Txt {
            visible: !root.scanning && root.items.length === 0
            anchors.centerIn: parent
            width: parent.width - Theme.dp(32)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            text: root.error.length > 0 ? Errors.text(root.error) : root.skipped > 0 ? I18n.tr("Could not measure this folder") : I18n.tr("This folder is empty")
            size: Theme.small
            color: Theme.ink3
        }
    }

    actions: [
        Pill {
            glyph: "folder_open"
            text: I18n.tr("Open here")
            enabled: !root.error
            onClicked: { root.pane.folder.go(root.path); root.close() }
        },
        Pill { text: I18n.tr("Done"); kind: "solid"; onClicked: root.close() }
    ]
}
