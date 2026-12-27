import QtQuick
import qs.services
import "Signs.js" as Signs

// An icon by its Material name, in the hand of the family worn: a Material Symbol, a Fluent icon in Waffle, one line in
// NiHiL, and in ANSi what a terminal would write.
Text {
    id: root
    property string name: ""
    property real size: Theme.dp(18)
    property real fill: 0
    property int weight: 400
    readonly property bool drawn: Theme.waffle || Theme.nihil
    text: root.drawn ? "" : Theme.ansi ? Signs.all[root.name] ?? "" : root.name
    color: Theme.ink
    width: root.size
    height: root.size
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    renderType: Text.NativeRendering
    font.family: Theme.ansi ? Theme.sans : Theme.glyphs
    font.pixelSize: Theme.ansi ? Math.max(9, Math.min(root.size, Math.max(Theme.body, Math.round(root.size * 0.8)))) : root.size
    font.weight: Theme.ansi ? Font.Bold : Font.Normal
    font.hintingPreference: Font.PreferNoHinting
    font.variableAxes: Theme.ansi ? ({}) : ({ "FILL": root.fill, "wght": root.weight, "opsz": Math.max(20, Math.min(48, root.size)), "GRAD": 0 })
    Loader {
        anchors.fill: parent
        active: root.drawn && root.name.length > 0
        source: Theme.waffle ? "GlyphFluent.qml" : "GlyphStroke.qml"
    }
}
