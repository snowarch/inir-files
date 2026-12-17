"""Check the FileChooser backend's real D-Bus replies with a disposable HOME."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

CORE = Path(os.environ.get("INIR_FILES_CORE", Path(__file__).resolve().parents[1] / "core/target/release/inir-files-core"))
BUS = "org.freedesktop.impl.portal.desktop.inir-files"


def check(core, home, method, options, paths, expected):
    call = subprocess.Popen([
        "gdbus", "call", "--session", "--dest", BUS, "--object-path", "/org/freedesktop/portal/desktop",
        "--method", f"org.freedesktop.impl.portal.FileChooser.{method}",
        f"/org/freedesktop/portal/desktop/request/test/{method}", "org.example.Test", "", "Choose", options,
    ], stdout=subprocess.PIPE, text=True)
    for line in core.stdout:
        event = json.loads(line)
        if event.get("event") == "chooser":
            break
    else:
        raise RuntimeError("core stopped before chooser request")
    reply = dict(op="chooser_reply", id=1, token=event["token"], ok=bool(paths), paths=paths)
    core.stdin.write(json.dumps(reply) + "\n")
    core.stdin.flush()
    result = call.communicate(timeout=5)[0]
    print(method, event["folder"], result.strip(), flush=True)
    assert call.returncode == 0 and Path(event["folder"]) == home
    if not paths:
        assert "uint32 1" in result and "uris" not in result
    else:
        assert "uint32 0" in result and "file://." not in result
        for name in expected:
            assert (home / name).as_uri() in result


def run():
    with tempfile.TemporaryDirectory() as tmp:
        home = Path(tmp)
        (home / "Documents/My Files").mkdir(parents=True)
        env = dict(os.environ, HOME=tmp, XDG_CONFIG_HOME=tmp, XDG_CACHE_HOME=tmp, XDG_DATA_HOME=tmp, XDG_STATE_HOME=tmp)
        with subprocess.Popen([CORE], cwd=tmp, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as core:
            try:
                subprocess.run(["gdbus", "wait", "--session", "--timeout", "5", BUS], check=True)
                name = "Documents/My Files/未命名.md"
                check(core, home, "SaveFile", "{'current_folder': <[byte 46, 0]>}", ["./" + name], [name])
                check(core, home, "OpenFile", "{}", [str(home / "a#b"), "./two"], ["a#b", "two"])
                check(core, home, "SaveFiles", "{'files': <[[byte 97, 32, 98, 0], [byte 115, 97, 109, 112, 108, 101, 0]]>}", ["./Documents"], ["Documents/a b", "Documents/sample"])
                check(core, home, "OpenFile", "{}", [], [])
            finally:
                core.terminate()


if __name__ == "__main__":
    if len(sys.argv) == 1:
        subprocess.run(["dbus-run-session", "--", sys.executable, __file__, "isolated"], check=True, timeout=25)
    else:
        run()
