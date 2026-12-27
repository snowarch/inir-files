import QtQuick
import QtQuick.Shapes
import "Fluent.js" as Fluent

Shape {
    id: root
    readonly property Item sign: root.parent?.parent ?? null
    readonly property var art: Fluent.all[root.sign?.name ?? ""] ?? null
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
        strokeColor: "transparent"
        fillColor: root.sign?.color ?? "transparent"
        fillRule: ShapePath.WindingFill
        scale: Qt.size(root.width / (root.art?.[0] ?? 20), root.height / (root.art?.[0] ?? 20))
        PathSvg { path: root.art ? root.art[(root.sign?.fill ?? 0) > 0.5 ? 2 : 1] : "" }
    }
}
