"""Exercise the real QML Core client across startup failure and restart."""
import os
from pathlib import Path
import subprocess
import tempfile


def main():
    repo = Path(__file__).resolve().parents[1]
    qs = os.environ.get("QS_BIN", str(Path.home() / ".local/share/inir/runtime/current/bin/qs"))
    with tempfile.TemporaryDirectory(prefix="files-core-restart-") as tmp:
        base = Path(tmp)
        for name in ("config", "cache", "data", "state", "run", "home", "tree"):
            (base / name).mkdir(mode=0o700)
        (base / "config" / "inir-files").mkdir()
        tree = base / "tree"
        (tree / "services").symlink_to(repo / "services", target_is_directory=True)
        (tree / "i18n").symlink_to(repo / "i18n", target_is_directory=True)
        fixture = base / "core"
        fixture.write_text('''#!/usr/bin/env python3
import json, os, pathlib, sys, time
root = pathlib.Path(os.environ["CORE_FIXTURE"])
first = root / "started"
if not first.exists():
    first.touch()
    for _ in range(200):
        if (root / "queued").exists():
            sys.exit(1)
        time.sleep(.01)
    sys.exit(2)
print(json.dumps({"event": "ready"}), flush=True)
seen = []
watched = []
for line in sys.stdin:
    request = json.loads(line)
    op = request["op"]
    seen.append(op)
    if op == "crash_live":
        sys.exit(1)
    if op == "watch":
        watched = request["paths"]
    print(json.dumps({"id": request["id"], "ok": True, "seen": seen, "watched": watched}), flush=True)
''')
        fixture.chmod(0o700)
        (tree / "shell.qml").write_text('''import QtQuick
import Quickshell
import qs.services
ShellRoot {
    id: root
    property int failed: 0
    property int replied: 0
    property int stage: 0
    readonly property string oldPath: Quickshell.env("CORE_FIXTURE") + "/old"
    readonly property string newPath: Quickshell.env("CORE_FIXTURE") + "/new"
    function check(ok, message) {
        if (!ok) { console.error("CORE_RESTART_FAIL", message); Qt.exit(1) }
        return ok
    }
    Component.onCompleted: {
        if (!check(!Core.ready, "first generation must not be ready")) return
        Core.call("discarded_operation", {}, r => {
            if (!root.check(!r.ok && r.error === "core", "old request must fail")) return
            root.failed++
            Core.call("new_operation", {}, reply => {
                if (root.check(reply.ok, "new request must succeed")) root.replied++
            })
        })
        Quickshell.execDetached(["touch", Quickshell.env("CORE_FIXTURE") + "/queued"])
    }
    Connections {
        target: Core
        function onReadyChanged() {
            if (!Core.ready || root.stage !== 0) return
            Core.call("ready_operation", {})
            // Inspect after the ready handler has finished flushing its queue.
            Qt.callLater(() => Core.call("inspect", {}, r => {
                if (!root.check(r.ok && root.failed === 1 && root.replied === 1, "restart replies")) return
                const noReplay = !r.seen.includes("discarded_operation")
                const ordered = r.seen.includes("new_operation") && r.seen.indexOf("new_operation") < r.seen.indexOf("ready_operation")
                if (!noReplay || !ordered) {
                    root.check(false, "failed request replay or reordered dispatch: " + JSON.stringify(r.seen))
                    return
                }
                console.log("CORE_RESTART_QUEUE_PASS")
                Core.holdWatch(root.oldPath)
                root.stage = 1
            }))
        }
        function onChanged(paths) {
            if (root.stage !== 3) return
            if (!root.check(paths.includes(root.newPath) && !paths.includes(root.oldPath), "refresh only currently watched folders")) return
            if (!root.check(Core.cachedList(root.oldPath, false, "name", false, true) === null && Core.cachedList(root.newPath, false, "name", false, true) === null, "invalidate caches after core failure")) return
            Core.call("inspect", {}, r => {
                if (!root.check(r.watched.length === 1 && r.watched[0] === root.newPath, "register current watches before refresh")) return
                if (!root.check(!r.seen.includes("crash_live"), "live failed request must not replay")) return
                console.log("CORE_RESTART_PASS")
                Qt.exit(0)
            })
        }
    }
    Timer {
        interval: 60; repeat: true; running: root.stage === 1
        onTriggered: Core.call("inspect", {}, r => {
            if (root.stage !== 1 || !r.ok || !r.watched.includes(root.oldPath)) return
            root.stage = 2
            const cached = { ok: true, entries: [{path: "stale"}] }
            Core.rememberList(root.oldPath, false, "name", false, true, cached)
            Core.rememberList(root.newPath, false, "name", false, true, cached)
            Core.call("crash_live", {}, reply => {
                if (!root.check(!reply.ok && reply.error === "core", "live request must fail")) return
                root.stage = 3
                Core.dropWatch(root.oldPath)
                Core.holdWatch(root.newPath)
            })
        })
    }
    Timer { interval: 1000; running: root.stage === 3 && Core.ready; onTriggered: root.check(false, "watched folders were not refreshed") }
    Timer { interval: 6000; running: true; onTriggered: { console.error("CORE_RESTART_TIMEOUT"); Qt.exit(1) } }
}
''')
        env = dict(os.environ, HOME=str(base / "home"), QT_QPA_PLATFORM="offscreen",
                   INIR_FILES_CORE=str(fixture), CORE_FIXTURE=str(base))
        for key in ("CONFIG", "CACHE", "DATA", "STATE"):
            env[f"XDG_{key}_HOME"] = str(base / key.lower())
        env["XDG_RUNTIME_DIR"] = str(base / "run")
        for key in ("WAYLAND_DISPLAY", "DISPLAY", "DBUS_SESSION_BUS_ADDRESS", "NIRI_SOCKET", "UMBRIEL_SOCKET", "HYPRLAND_INSTANCE_SIGNATURE"):
            env.pop(key, None)
        result = subprocess.run(["dbus-run-session", "--", qs, "-n", "-p", str(tree)], env=env,
                                text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=15)
        print(result.stdout)
        assert result.returncode == 0 and "CORE_RESTART_PASS" in result.stdout, result.returncode


if __name__ == "__main__":
    main()
