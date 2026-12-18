"""Time the release core via JSONL. Run under dbus-run-session, optionally pass a media fixture directory."""
import json
import os
from pathlib import Path
import signal
from statistics import median
import subprocess
import sys
import tempfile
from time import perf_counter

CORE = Path(__file__).resolve().parents[1] / "core/target/release/inir-files-core"


def bench(base, proc):
    def read():
        signal.alarm(30)
        line = proc.stdout.readline()
        signal.alarm(0)
        assert line, "core exited"
        return json.loads(line)

    def request(op, **args):
        proc.stdin.write(json.dumps(dict(id=1, op=op, token="bench", **args)) + "\n")
        proc.stdin.flush()

    def measure(op, expected=None, **args):
        times = []
        for _ in range(10):
            start = perf_counter()
            request(op, **args)
            hits = []
            while True:
                msg = read()
                assert not msg.get("error"), msg.get("error")
                if op == "list" and msg.get("id") == 1:
                    assert len(msg["entries"]) == 10000
                    break
                if msg.get("event") == op:
                    if op == "search":
                        hits.extend(e["name"] for e in msg["entries"])
                    if msg["done"]:
                        if op == "search":
                            assert hits == ["HomePane.qml"]
                        else:
                            assert msg["count"] == 10000 and len(msg["items"]) == 80
                        break
            times.append((perf_counter() - start) * 1000)
            if expected is not None:
                assert [row["name"] for row in msg["entries"]] == expected
        label = f"{op} {args['sort']} {Path(args['path']).name}" if expected else op
        print(f"{label}: {median(times[1:]):.2f} ms (median of 9 after warm-up)", flush=True)

    ready = read()
    assert ready["event"] == "ready"
    print("core", ready["version"])
    folder = base / "entries"
    folder.mkdir()
    for i in range(9999):
        (folder / f"Foto-{i}.jpg").touch()
    (folder / "HomePane.qml").touch()
    measure("list", path=str(folder), counts=False)
    measure("search", root=str(folder), query="hpq")
    measure("space_map", path=str(folder))

    if "--sort" in sys.argv:
        for prefix in ("Foto", "Álbum-東京-Ñoño"):
            folder = base / prefix
            folder.mkdir()
            names = [f"{prefix}-{i}.jpg" for i in range(10000)]
            for name in names:
                (folder / name).touch()
            for key in ("name", "ext"):
                measure("list", expected=names, path=str(folder), counts=False, sort=key)
    elif len(sys.argv) > 1:
        media = Path(sys.argv[1]).resolve()
        for name, count in (("fotos", 1230), ("exif", 60)):
            paths = sorted(map(str, (media / name).iterdir()))
            assert len(paths) == count
            remaining = set(paths)
            start = perf_counter()
            for i in range(0, count, 100):
                request("thumb", paths=paths[i:i+100], size="large")
                while len(remaining) > max(0, count - i - 100):
                    msg = read()
                    if msg.get("event") == "thumb":
                        assert msg["file"], msg["path"]
                        remaining.remove(msg["path"])
                        if len(remaining) == count - 60:
                            print(f"{name}: first 60 in {(perf_counter()-start)*1000:.1f} ms")
            print(f"{name}: {count/(perf_counter()-start):.1f} thumbnails/s")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="files-bench-") as tmp:
        env = dict(os.environ, HOME=tmp)
        for key in ("CONFIG", "DATA", "CACHE", "STATE"):
            env[f"XDG_{key}_HOME"] = f"{tmp}/{key}"
        with subprocess.Popen([CORE], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as core:
            bench(Path(tmp), core)
