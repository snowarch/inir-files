import QtQuick
import qs.services
import qs.kit

Sheet {
    id: root
    required property var ops
    required property string path
    required property var formats
    required property string mediaKind
    property bool canReplace: true
    property string format: formats[0] ?? ""
    property bool replaceOriginal: false
    title: I18n.tr("Convert to…")
    subtitle: Fmt.name(path)
    readonly property bool qualityVisible: mediaKind === "image" && ["jpg", "webp", "avif"].includes(format)
    readonly property bool resizeVisible: mediaKind === "image" || mediaKind === "video"
    readonly property bool valid: format.length > 0 && (!qualityVisible || /^[0-9]+$/.test(quality.text) && Number(quality.text) >= 1 && Number(quality.text) <= 100)
        && (!resizeVisible || widthField.text.length === 0 || /^[0-9]+$/.test(widthField.text) && Number(widthField.text) >= 2 && Number(widthField.text) <= 16384)

    function make(): void {
        if (!valid || closing) return
        Core.job("convert", { paths: [path], format: format, replace: replaceOriginal, quality: qualityVisible ? Number(quality.text) : 90, width: resizeVisible ? Number(widthField.text) : 0 }, { owner: ops.browser, undoable: !replaceOriginal })
        close()
    }

    Flow {
        width: parent.width
        spacing: Theme.dp(6)
        Repeater {
            model: root.formats
            Pill {
                required property string modelData
                text: modelData.toUpperCase()
                kind: root.format === modelData ? "solid" : "quiet"
                onClicked: root.format = modelData
            }
        }
    }
    Row {
        width: parent.width
        visible: root.qualityVisible
        spacing: Theme.dp(10)
        Txt { anchors.verticalCenter: parent.verticalCenter; width: parent.width - quality.width - parent.spacing; text: I18n.tr("Quality (1–100)") }
        Field { id: quality; width: Theme.dp(90); text: "90"; onAccepted: root.make() }
    }
    Row {
        width: parent.width
        visible: root.resizeVisible
        spacing: Theme.dp(10)
        Txt { anchors.verticalCenter: parent.verticalCenter; width: parent.width - widthField.width - parent.spacing; text: I18n.tr("Width in pixels (optional)") }
        Field { id: widthField; width: Theme.dp(90); placeholder: I18n.tr("Original"); onAccepted: root.make() }
    }
    Check {
        width: Math.min(implicitWidth, root.room)
        visible: root.canReplace
        text: I18n.tr("Move original to trash after conversion")
        checked: root.replaceOriginal
        onToggled: value => root.replaceOriginal = value
    }
    Txt {
        width: parent.width
        color: Theme.ink3
        size: Theme.small
        wrapMode: Text.Wrap
        elide: Text.ElideNone
        text: root.replaceOriginal ? I18n.tr("The original can be restored from the trash. Existing files are never overwritten.") : I18n.tr("Save beside the original. Existing files are never overwritten.")
    }
    actions: [
        Pill { text: I18n.tr("Cancel"); kind: "plain"; onClicked: root.close() },
        Pill { text: I18n.tr("Convert"); kind: "solid"; enabled: root.valid; onClicked: root.make() }
    ]
}
