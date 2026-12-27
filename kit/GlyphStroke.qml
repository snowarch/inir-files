import QtQuick
import QtQuick.Shapes
import "Strokes.js" as Strokes

Shape {
    id: root
    readonly property Item sign: root.parent?.parent ?? null
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
        strokeColor: root.sign?.color ?? "transparent"
        strokeWidth: Math.max(1.2, root.width * ((root.sign?.fill ?? 0) > 0.5 ? 2.2 : 1.8) / 24)
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        joinStyle: ShapePath.RoundJoin
        scale: Qt.size(root.width / 24, root.height / 24)
        PathSvg { path: Strokes.all[root.sign?.name ?? ""] ?? "" }
    }
}
