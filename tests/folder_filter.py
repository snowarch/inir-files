"""Check filter transitions on the actual Folder QML model and time five edits, offscreen."""
import os
from pathlib import Path
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]
qs = os.environ.get("QS_BIN", str(Path.home() / ".local/share/inir/runtime/current/bin/qs"))
with tempfile.TemporaryDirectory(prefix="files-filter-") as tmp:
    tree = Path(tmp)
    for name in ("services", "views", "kit", "i18n"):
        (tree / name).symlink_to(repo / name)
    (tree / "shell.qml").write_text('''import QtQuick
import Quickshell
import qs.views
ShellRoot {
    Folder {
        id: f
        readonly property string selectedNames: f.chosen().map(e => e.name).join(",")
        Component.onCompleted: Qt.callLater(() => {
            const rows = []
            for (let i = 0; i < 5000; i++) rows.push({name: "Árbol" + i + ".txt", path: "/test/" + i})
            rows.push({name: "Rock.jpg", path: "/test/image"})
            f.apply(f.loadSerial, {ok: true, entries: rows}, false)
            for (let i = 0; i < 4; i++) {
                const start = Date.now()
                for (const q of ["a", "ar", "arb", "arbo", "arbol"]) f.filterText = q
                console.log("Five edits (ms)", Date.now() - start)
                if (f.model.count !== 5000 || f.model.get(4999).name !== "Árbol4999.txt") return Qt.exit(1)
                f.only(1234)
                f.filterText = ""
                if (f.model.count !== 5001 || f.current !== 1234 || f.selectedNames !== "Árbol1234.txt") return Qt.exit(2)
                f.filterText = "rck"
                if (f.model.count !== 1 || f.model.get(0).name !== "Rock.jpg" || f.selCount) return Qt.exit(3)
                f.filterText = ""
            }
            f.only(5000)
            f.filterText = "arb"
            if (f.selCount || f.selectedNames || f.model.count !== 5000) return Qt.exit(4)
            f.portalFilter = [{type: 0, pattern: "*.jpg"}]
            if (f.model.count) return Qt.exit(5)
            f.filterText = ""
            if (f.model.count !== 1 || f.model.get(0).path !== "/test/image") return Qt.exit(6)
            f.portalFilter = null
            f.filterText = "rock"
            f.apply(f.loadSerial, {ok: true, entries: [{name: "Other", path: "/other"}]}, true)
            if (f.model.count) return Qt.exit(7)
            console.log("FOLDER_FILTER_PASS")
            Qt.exit(0)
        })
    }
}
''')
    env = dict(PATH=os.environ["PATH"], HOME=tmp, XDG_RUNTIME_DIR=tmp, QT_QPA_PLATFORM="offscreen",
               INIR_FILES_CORE=str(repo / "core/target/release/inir-files-core"))
    result = subprocess.run(["dbus-run-session", "--", qs, "-n", "-p", str(tree)],
                            env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=15)
    assert result.returncode == 0 and "FOLDER_FILTER_PASS" in result.stdout and "TypeError:" not in result.stdout, result.stdout
    print("\n".join(line for line in result.stdout.splitlines() if "Five edits" in line or "FOLDER_FILTER_PASS" in line))
