"""Exercise the built core over its JSONL protocol in an isolated D-Bus session.

Run from the repository: dbus-run-session -- python3 tests/search_protocol.py
"""
import json
import os
from pathlib import Path
import queue
import subprocess
import tempfile
import threading
import time
import zipfile

CORE = Path(__file__).resolve().parents[1] / "core/target/release/inir-files-core"


def main():
    with tempfile.TemporaryDirectory(prefix="inir-files-search-") as tmp:
        base = Path(tmp)
        root = base / "files"
        sub = root / "nested"
        sub.mkdir(parents=True)
        (root / "Report.txt").write_text("unique needle\n")
        (sub / "Report final.txt").write_text("unique needle\n")
        (root / "hidden-report.txt").write_text("unique needle\n")
        (root / ".hidden").write_text("hidden-report.txt\n")
        (root / ".dot-report.txt").write_text("unique needle\n")
        (root / ".ignore").write_text("ignored.txt\n")
        (root / "ignored.txt").write_text("unique needle\n")
        (root / "Report.png").touch()
        old = root / "Report-old.txt"
        old.write_text("old\n")
        os.utime(old, (1000000000, 1000000000))
        (root / "Canción.txt").write_text("accent\n")
        (root / "Cancion\u0301.txt").write_text("accent\n")
        (root / "IMG_2026.jpg").touch()
        (root / "IMG_20260.jpg").touch()
        heavy = root / "node_modules"
        heavy.mkdir()
        (heavy / "heavy-needle.txt").write_text("heavy-only content\n")
        (root / "large.bin").write_bytes(b"x" * 1100000)
        for i in range(5000):
            (sub / f"item-{i:04d}.txt").touch()

        env = dict(os.environ, HOME=str(base))
        for key in ("CONFIG", "DATA", "CACHE", "STATE"):
            env[f"XDG_{key}_HOME"] = str(base / key.lower())
        process = subprocess.Popen([str(CORE)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env)
        messages = queue.Queue()
        serial = 0

        def read():
            for line in process.stdout:
                messages.put(json.loads(line))

        threading.Thread(target=read, daemon=True).start()

        def send(op, **args):
            nonlocal serial
            serial += 1
            process.stdin.write(json.dumps(dict(id=serial, op=op, **args)) + "\n")
            process.stdin.flush()
            return serial

        def receive(predicate):
            end = time.monotonic() + 10
            while time.monotonic() < end:
                msg = messages.get(timeout=max(0.01, end - time.monotonic()))
                if predicate(msg):
                    return msg
            raise AssertionError("Timed out waiting for core response")

        def search(token, query, **kwargs):
            start = time.monotonic()
            send("search", token=token, root=str(root), query=query, **kwargs)
            results = {}
            first = None
            while True:
                msg = receive(lambda m: m.get("event") == "search" and m.get("token") == token)
                # Each batch is the whole answer so far, best first.
                if msg.get("entries") and first is None:
                    first = (time.monotonic() - start) * 1000
                if "entries" in msg:
                    results = {e["path"]: e for e in msg["entries"]}
                if msg.get("done"):
                    print(f"{token}: {len(results)} results in {(time.monotonic()-start)*1000:.1f} ms; first={first}")
                    return list(results.values()), msg

        def names(result):
            return {e["name"] for e in result[0]}

        try:
            assert names(search("local", "report", recursive=False)) == {"Report.txt", "Report.png", "Report-old.txt"}
            assert names(search("recursive", "report")) == {"Report.txt", "Report.png", "Report-old.txt", "Report final.txt"}
            assert len(search("hidden", "report", hidden=True)[0]) == 6
            assert names(search("content", "unique needle", content=True, recursive=False)) == {"Report.txt", "ignored.txt"}
            assert names(search("recursive-content", "unique needle", content=True)) == {"Report.txt", "Report final.txt", "ignored.txt"}
            exact, exact_done = search("kind-before-limit", "report", kind="image", limit=1)
            assert {e["name"] for e in exact} == {"Report.png"}
            assert not exact_done["limited"]
            best, best_done = search("best-at-limit", "Report.txt", limit=1)
            assert {e["name"] for e in best} == {"Report.txt"}
            assert not best_done["limited"]
            assert names(search("modified", "report", kind="document", modifiedAfter=1700000000000)) == {"Report.txt", "Report final.txt"}
            assert names(search("content-kind", "unique needle", kind="image", content=True)) == set()
            assert names(search("accent", "cancion")) == {"Canción.txt", "Cancion\u0301.txt"}
            assert names(search("glob-stem", "IMG_20??")) == {"IMG_2026.jpg"}
            assert not names(search("heavy-skip", "heavy-needle"))
            assert names(search("heavy-include", "heavy-needle", includeHeavy=True)) == {"heavy-needle.txt"}
            assert not names(search("heavy-content-skip", "heavy-only content", content=True))
            assert names(search("heavy-content-include", "heavy-only content", content=True, includeHeavy=True)) == {"heavy-needle.txt"}
            assert names(search("size", "large", minSize=1000000, maxSize=100000000)) == {"large.bin"}
            assert not names(search("size-excluded", "large", maxSize=1000000))
            # Words may be in the folders above, a slip still finds it, and filters alone are a question.
            assert names(search("trail", "nested final")) == {"Report final.txt"}
            assert names(search("without", "report -final -old")) == {"Report.txt", "Report.png"}
            assert names(search("slip", "reprot")) >= {"Report.txt"}
            assert "large.bin" in names(search("no-words", "", minSize=1000000))
            assert [e["name"] for e in search("newest", "report", sort="mtime")[0]][0] == "Report-old.txt"
            assert names(search("two-words-inside", "needle unique", content=True, recursive=False)) == {"Report.txt", "ignored.txt"}
            document = root / "Carta.odt"
            with zipfile.ZipFile(document, "w", zipfile.ZIP_DEFLATED) as z:
                z.writestr("content.xml", "<text:p>Señor director</text:p><text:p>le escribo</text:p>")
            paper = search("paper", "senor director", content=True)[0]
            assert [e["name"] for e in paper] == ["Carta.odt"] and paper[0]["snippet"] == "Señor director", paper
            document.unlink()
            result, done = search("limit", "*.txt", limit=100)
            assert len(result) == 100 and done["limited"]
            result, done = search("empty", "zzzzz_no_match")
            assert not result and done["scanned"] >= 5000
            send("search", token="missing", root=str(root / "absent"), query="a")
            assert receive(lambda m: m.get("token") == "missing" and m.get("done"))["error"] == "missing"
            request = send("list", path=str(root), hidden=False, counts=False, pane="test")
            listing = receive(lambda m: m.get("id") == request)
            assert listing["ok"] and listing["hidden"] == 4
            assert not any(e["hidden"] for e in listing["entries"])
            def space(path):
                token = f"space-{serial}"
                send("space_map", token=token, path=str(path))
                return receive(lambda m: m.get("token") == token and m.get("done"))

            disk = base / "disk"
            for folder in ("a", "b", "empty"):
                (disk / folder).mkdir(parents=True)
            shared = disk / "a" / "data"
            shared.write_bytes(b"x" * 65536)
            os.link(shared, disk / "b" / "link")
            os.link(shared, disk / "b" / "second")
            os.link(shared, disk / "link")
            (disk / "b" / "loop").symlink_to(disk)
            allocated = shared.stat().st_blocks * 512
            link_size = (disk / "b" / "loop").lstat().st_blocks * 512
            for _ in range(4):
                result = space(disk)
                assert result["total"] == allocated + link_size
                assert result["hasLinks"] and result["skipped"] == 0
                assert {e["name"]: e["size"] for e in result["items"]} == {
                    "a": allocated, "b": link_size, "empty": 0, "link": 0
                }
            assert space(disk / "b")["total"] == allocated + link_size
            assert space(disk / "empty")["count"] == 0
            assert space(disk / "missing")["error"] == "missing"
            assert space(shared)["error"] == "notdir"
            for i in range(100):
                (disk / f"small-{i:03}").write_bytes(b"x")
            result = space(disk)
            assert result["count"] == 104 and len(result["items"]) == 80
            assert result["total"] == allocated + link_size + sum(
                path.stat().st_blocks * 512 for path in disk.glob("small-*")
            )
            assert result["items"] == sorted(result["items"], key=lambda e: (-e["size"], e["name"]))
            if os.geteuid() != 0:
                (disk / "empty").chmod(0)
                try:
                    assert space(disk)["skipped"] == 1
                    assert space(disk / "empty")["error"] == "denied"
                finally:
                    (disk / "empty").chmod(0o700)
            print("Disk space protocol checks passed")
            for i in range(30):
                token = f"cancel-{i}"
                send("search", token=token, root=str(root), query="*.txt")
                send("cancel", token=token)
            assert names(search("after-cancel", "Report.txt", recursive=False)) == {"Report.txt"}
            print("Search protocol checks passed")
        finally:
            process.stdin.close()
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
                raise


if __name__ == "__main__":
    main()
