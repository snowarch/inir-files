import QtQuick
import qs.services

// Buttons side by side, as wide as they need; without room for all, the last ones go under the first.
Flow {
    id: root
    property real room: parent ? parent.width : 0
    spacing: Theme.dp(8)
    width: {
        let w = 0, n = 0
        for (let i = 0; i < root.children.length; i++) {
            const c = root.children[i]
            if (c.visible && c.width > 0) { w += c.width; n++ }
        }
        return Math.min(root.room, Math.ceil(w + Math.max(0, n - 1) * root.spacing))
    }
}
