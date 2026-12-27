import QtQuick
import QtQuick.Controls.Basic as QQC
import qs.services
import qs.kit

// The few choices the app leaves open. Each one takes effect at once.
Sheet {
    id: root
    cardWidth: Theme.dp(560)
    title: I18n.tr("Settings")
    property var browser: null
    property bool isDefaultFm: false
    property bool portalEnabled: false
    Component.onCompleted: {
        Core.call("default_fm_get", {}, r => { if (root && r.ok) root.isDefaultFm = r.default === true })
        Core.call("portal_get", {}, r => { if (root && r.ok) root.portalEnabled = r.enabled === true })
    }

    component Setting: Item {
        id: s
        property string label: ""
        property string hint: ""
        default property alias control: slot.data
        width: parent ? parent.width : 0
        // Without room for both side by side, the control goes under its words.
        readonly property bool stacked: slot.width + Math.min(name.implicitWidth, Theme.dp(200)) + Theme.dp(14) > s.width
        height: s.stacked ? words.height + slot.height + Theme.dp(20) : Math.max(Theme.dp(44), words.height + Theme.dp(12), slot.height)
        Column {
            id: words
            y: s.stacked ? Theme.dp(7) : Math.round((s.height - height) / 2)
            width: s.stacked ? s.width : s.width - slot.width - Theme.dp(14)
            spacing: Theme.dp(1)
            Txt { id: name; width: parent.width; text: s.label; size: Theme.body; wrapMode: Text.Wrap; elide: Text.ElideNone }
            Txt { width: parent.width; visible: s.hint.length > 0; text: s.hint; size: Theme.small; color: Theme.ink3; wrapMode: Text.Wrap; elide: Text.ElideNone }
        }
        Item {
            id: slot
            readonly property real room: s.width
            x: s.stacked ? 0 : s.width - width
            y: s.stacked ? words.y + words.height + Theme.dp(6) : Math.round((s.height - height) / 2)
            width: childrenRect.width
            height: childrenRect.height
        }
    }
    component Switch: Toggle {
        required property string key
        checked: Prefs.get(key) === true
        onToggled: value => Prefs.set(key, value)
    }
    component Choice: Segments {
        required property string key
        room: parent?.room ?? Infinity
        value: Prefs.get(key)
        onChosen: value => Prefs.set(key, value)
    }
    component Head: Caption { topPadding: Theme.dp(10) }
    // Where more settings wait above or below, the edge fades into the card: no row looks cut.
    component Fade: Rectangle {
        property bool shown: false
        property bool down: true
        width: parent.width
        height: Theme.dp(28)
        opacity: shown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        gradient: Gradient {
            GradientStop { position: 0; color: down ? Theme.alpha(root.face, 0) : root.face }
            GradientStop { position: 1; color: down ? root.face : Theme.alpha(root.face, 0) }
        }
    }

    Item {
        width: parent.width
        height: Math.min(list.implicitHeight, root.height - Theme.dp(200))
        Flickable {
            id: flick
            anchors.fill: parent
            contentHeight: list.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            QQC.ScrollBar.vertical: Scroller {}
            Column {
                id: list
                width: parent.width
                Head { text: I18n.tr("Look") }
                Setting {
                    label: I18n.tr("Style")
                    Pill {
                        id: styles
                        readonly property var names: ({ material: "Material", iris: "iRiS", waffle: "Waffle", nihil: "NiHiL", ansi: "ANSi" })
                        dropdown: true
                        room: parent?.room ?? Infinity
                        text: Prefs.style === "desktop" ? I18n.tr("Like the desktop (%1)", styles.names[Theme.worn]) : styles.names[Prefs.style] ?? ""
                        onClicked: root.browser.menus.openAt([
                            { text: I18n.tr("Like the desktop (%1)", styles.names[Theme.worn]), checked: Prefs.style === "desktop", run: () => Prefs.set("style", "desktop") },
                            { separator: true }
                        ].concat(Theme.families.map(f => ({ text: styles.names[f], checked: Prefs.style === f, run: () => Prefs.set("style", f) }))), styles, true)
                    }
                }
                Setting {
                    label: I18n.tr("Light or dark")
                    Choice {
                        key: "scheme"
                        options: [
                            { value: "system", glyph: "brightness_auto", tip: I18n.tr("Like the system") },
                            { value: "light", glyph: "light_mode", tip: I18n.tr("Light") },
                            { value: "dark", glyph: "dark_mode", tip: I18n.tr("Dark") }
                        ]
                    }
                }
                Setting {
                    label: I18n.tr("Colour of the wallpaper")
                    hint: I18n.tr("How much of the desktop's colour reaches the window.")
                    Choice {
                        key: "tint"
                        options: [{ value: 0, text: I18n.tr("None") }, { value: 0.3, text: I18n.tr("Soft") }, { value: 0.55, text: I18n.tr("Medium") }, { value: 0.85, text: I18n.tr("Full") }]
                    }
                }
                Setting {
                    label: I18n.tr("Size")
                    Choice {
                        key: "density"
                        options: [{ value: 0.9, text: I18n.tr("Compact") }, { value: 1, text: I18n.tr("Regular") }, { value: 1.1, text: I18n.tr("Roomy") }]
                    }
                }
                Setting {
                    label: I18n.tr("Icons")
                    hint: I18n.tr("Drawn icons follow the accent; the system's follow the icon theme.")
                    Choice { key: "icons"; options: [{ value: "drawn", text: I18n.tr("Drawn") }, { value: "system", text: I18n.tr("System") }] }
                }
                Setting { label: I18n.tr("Motion"); Switch { key: "motion" } }

                Head { text: I18n.tr("Browsing") }
                Setting { label: I18n.tr("Open with one click"); Switch { key: "singleClick" } }
                Setting { label: I18n.tr("Typing jumps to a name"); hint: I18n.tr("Off: typing starts a search."); Switch { key: "typeAhead" } }
                Setting { label: I18n.tr("Show hidden files"); Switch { key: "hidden" } }
                Setting { label: I18n.tr("Folders first"); Switch { key: "dirsFirst" } }
                Setting { label: I18n.tr("Count what folders hold"); Switch { key: "counts" } }
                Setting { label: I18n.tr("Start page"); hint: I18n.tr("Open new windows on Start instead of Home."); Switch { key: "start" } }
                Setting { label: I18n.tr("Reopen the last tabs"); Switch { key: "restoreTabs" } }
                Setting {
                    label: I18n.tr("Previews")
                    hint: I18n.tr("Pictures, films, documents and covers drawn in place of their icons.")
                    Choice { key: "thumbnails"; options: [{ value: "all", text: I18n.tr("Everywhere") }, { value: "local", text: I18n.tr("This computer") }, { value: "never", text: I18n.tr("Never") }] }
                }
                Setting { label: I18n.tr("Pictures on folders"); hint: I18n.tr("A folder shows a picture it holds."); Switch { key: "covers" } }

                Head { text: I18n.tr("Safety") }
                Setting { label: I18n.tr("Ask before moving to the trash"); Switch { key: "confirmTrash" } }

                Head { text: I18n.tr("System") }
                Setting {
                    label: I18n.tr("Default file manager")
                    hint: I18n.tr("Open folders and “Show in folder” links in iNiR Files.")
                    Toggle {
                        checked: root.isDefaultFm
                        onToggled: value => Core.call("default_fm_set", { enable: value }, r => {
                            if (!root) return
                            if (r.ok) root.isDefaultFm = r.default === true
                            else Toast.fail(Errors.text(r.error))
                        })
                    }
                }
                Setting {
                    label: I18n.tr("System file picker")
                    hint: I18n.tr("Use iNiR Files for Open and Save dialogs in apps like Discord and Firefox. Off restores your previous picker.")
                    Toggle {
                        checked: root.portalEnabled
                        onToggled: value => Core.call("portal_set", { enable: value }, r => {
                            if (!root) return
                            if (r.ok) root.portalEnabled = r.enabled === true
                            else Toast.fail(Errors.text(r.error))
                        })
                    }
                }

                Head { text: I18n.tr("Nearby sharing") }
                Setting {
                    label: I18n.tr("LocalSend")
                    hint: I18n.tr("Discover LocalSend devices on your local network and send or receive files.")
                    Switch { key: "localsend" }
                }
                Setting {
                    visible: Prefs.localsend
                    label: I18n.tr("Auto-accept incoming files")
                    hint: I18n.tr("Save files from nearby LocalSend devices straight to Downloads without asking.")
                    Switch { key: "localsendAutoAccept" }
                }
                Setting {
                    visible: Prefs.localsend
                    label: I18n.tr("Device name")
                    hint: I18n.tr("Empty: uses this computer's hostname.")
                    Field {
                        width: Theme.dp(200)
                        text: Prefs.localsendAlias
                        placeholder: Core.localSendAlias || I18n.tr("This computer")
                        onEdited: Prefs.set("localsendAlias", text.trim())
                    }
                }

                Head { text: I18n.tr("Terminal") }
                Setting {
                    label: I18n.tr("Terminal command")
                    hint: I18n.tr("Empty: the first terminal found.")
                    Field {
                        width: Theme.dp(200)
                        text: Prefs.get("terminal") ?? ""
                        placeholder: "kitty, foot, ghostty…"
                        onEdited: Prefs.set("terminal", text.trim())
                    }
                }
            }
        }
        Fade { anchors.top: parent.top; down: false; shown: flick.contentY > 1 }
        Fade { anchors.bottom: parent.bottom; shown: flick.contentY < flick.contentHeight - flick.height - 1 }
    }
    actions: [
        Pill { text: I18n.tr("Keyboard shortcuts"); onClicked: { root.close(); root.browser.actions.shortcuts() } },
        Pill { text: I18n.tr("Done"); kind: "solid"; onClicked: root.close() }
    ]
}
