#!/usr/bin/env python3
"""Exercise all catalogues, arbitrary installed locale, fallbacks and substitution in real qs-rs."""
import concurrent.futures
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
QS = os.environ.get("INIR_QS_BIN") or str(Path.home() / ".local/share/inir/runtime/current/bin/qs")
CATALOGS = {p.stem: json.loads(p.read_text()) for p in (ROOT / "i18n").glob("*.json")}
SHELL = """
import QtQuick
import Quickshell
import qs.services
ShellRoot {
    readonly property var expected: JSON.parse(Quickshell.env("FILES_TEST_EXPECTED"))
    Timer {
        interval: 50; repeat: true; running: true
        onTriggered: {
            if (I18n.supportedLocales.length < expected.catalogCount) return
            if (I18n.catalogLocale !== expected.locale) return
            if (I18n.tr("Files") !== expected.files) return
            const fail = (message) => { console.error("FAIL", expected.locale, message); Qt.exit(1) }
            if (I18n.tr("%1 free of %2", "17GB", "90GB") !== expected.space)
                return fail("argument order")
            if (I18n.tr("Unknown %1 / %2", "a%2", "b") !== "Unknown a%2 / b")
                return fail("substitution must not interpret inserted text")
            if (I18n.tr("%10 %1", "a", "b", "c", "d", "e", "f", "g", "h", "i", "j") !== "j a")
                return fail("multi-digit arguments")
            for (const n of [0, 1, 2, 5, 21]) {
                const form = n === 1 ? expected.one : expected.many
                if (I18n.n("%1 item", "%1 items", n) !== form.replace("%1", n.toLocaleString(Qt.locale(), "f", 0)))
                    return fail("count " + n)
            }
            console.log("PASS locale " + expected.locale); Qt.exit(0)
        }
    }
    Timer { interval: 3500; running: true; onTriggered: {
        console.error("FAIL timeout", expected.locale, I18n.catalogLocale, I18n.tr("Files")); Qt.exit(1)
    } }
}
"""
def test(case):
    configured, wanted, lang, preferences = case
    with tempfile.TemporaryDirectory(prefix="files-locale-") as tmp:
        d = Path(tmp)
        (d / "services").mkdir()
        shutil.copyfile(ROOT / "services/I18n.qml", d / "services/I18n.qml")
        # The family worn has the last word on case; here it changes nothing.
        (d / "services/Theme.qml").write_text("pragma Singleton\nimport Quickshell\nSingleton { function say(text: string): string { return text } }\n")
        (d / "services/qmldir").write_text("module qs.services\nsingleton I18n 1.0 I18n.qml\nsingleton Theme 1.0 Theme.qml\n")
        shutil.copytree(ROOT / "i18n", d / "i18n")
        # This locale is not in any source whitelist.
        (d / "i18n/nl_NL.json").write_text(json.dumps({"Files": "Bestanden"}))
        (d / "shell.qml").write_text(SHELL)
        for name in ("home", "config", "cache", "data", "state", "run"):
            (d / name).mkdir(mode=0o700)
        (d / "config/inir").mkdir()
        (d / "config/inir/config.json").write_text(json.dumps({"language": {"ui": configured}}))
        catalog = CATALOGS.get(wanted, {"Files": "Bestanden"} if wanted == "nl_NL" else {})
        def tr(key):
            return catalog.get(key, key)
        expected = {"locale": wanted, "files": tr("Files"), "catalogCount": len(CATALOGS) + 1,
                    "space": tr("%1 free of %2").replace("%1", "17GB").replace("%2", "90GB"),
                    "one": tr("%1 item"), "many": tr("%1 items")}
        env = dict(os.environ, QT_QPA_PLATFORM="offscreen", HOME=str(d / "home"),
                   XDG_CONFIG_HOME=str(d / "config"), XDG_CACHE_HOME=str(d / "cache"),
                   XDG_DATA_HOME=str(d / "data"), XDG_STATE_HOME=str(d / "state"),
                   XDG_RUNTIME_DIR=str(d / "run"), DBUS_SESSION_BUS_ADDRESS=f"unix:path={d}/no-bus",
                   LANG=lang, LC_ALL=lang, LANGUAGE=preferences,
                   FILES_TEST_EXPECTED=json.dumps(expected, ensure_ascii=False))
        result = subprocess.run([QS, "--no-color", "-p", str(d)], env=env, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=10)
        if result.returncode or "PASS locale" not in result.stdout:
            raise AssertionError((case, result.stdout))
        return f"{configured} ({lang}, {preferences}) -> {wanted or 'English'}: PASS"

cases = [(locale, "" if locale == "en_US" else locale, "C.UTF-8", "") for locale in sorted(CATALOGS)]
cases += [("de_AT", "de_DE", "C.UTF-8", ""), ("nl_BE", "nl_NL", "C.UTF-8", ""),
          ("xx_XX", "", "C.UTF-8", ""), ("auto", "fr_FR", "en_US.UTF-8", "fr:de"),
          ("auto", "", "C", "fr")]
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as executor:
    for result in executor.map(test, cases):
        print(result)
