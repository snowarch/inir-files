#!/usr/bin/env python3
"""Run real I18n.qml with an arbitrary installed locale and a regional fallback."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
QS = os.environ.get("INIR_QS_BIN") or str(Path.home() / ".local/share/inir/runtime/current/bin/qs")
with tempfile.TemporaryDirectory(prefix="files-locale-") as tmp:
    d = Path(tmp)
    (d / "services").mkdir()
    shutil.copyfile(ROOT / "services/I18n.qml", d / "services/I18n.qml")
    (d / "services/qmldir").write_text("module qs.services\nsingleton I18n 1.0 I18n.qml\n")
    (d / "i18n").mkdir()
    for locale, val in {"de_DE": "Öffnen", "es_419": "Abrir", "zh_CN": "打开"}.items():
        (d / "i18n" / (locale + ".json")).write_text(json.dumps({"Open": val}))
    (d / "shell.qml").write_text("""
import QtQuick
import Quickshell
import qs.services
ShellRoot {
    Timer {
        interval: 50; repeat: true; running: true
        onTriggered: {
            if (I18n.catalogLocale === "" || I18n.tr("Open") === "Open") return
            if (I18n.catalogLocale !== "de_DE" || I18n.tr("Open") !== "Öffnen"
                    || I18n.tr("Unknown %1", "file") !== "Unknown file") {
                console.error("FAIL", I18n.catalogLocale, I18n.tr("Open")); Qt.exit(1); return
            }
            console.log("PASS arbitrary locale discovery and fallback"); Qt.exit(0)
        }
    }
    Timer { interval: 3000; running: true; onTriggered: { console.error("FAIL timeout", I18n.supportedLocales); Qt.exit(1) } }
}
""")
    for name in ("home", "config", "cache", "data", "state", "run"):
        (d / name).mkdir(mode=0o700)
    (d / "config/inir").mkdir()
    (d / "config/inir/config.json").write_text(json.dumps({"language": {"ui": "de_AT"}}))
    env = dict(os.environ, QT_QPA_PLATFORM="offscreen", HOME=str(d / "home"),
               XDG_CONFIG_HOME=str(d / "config"), XDG_CACHE_HOME=str(d / "cache"),
               XDG_DATA_HOME=str(d / "data"), XDG_STATE_HOME=str(d / "state"),
               XDG_RUNTIME_DIR=str(d / "run"), DBUS_SESSION_BUS_ADDRESS=f"unix:path={d}/no-bus")
    result = subprocess.run([QS, "--no-color", "-p", str(d)], env=env, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=10)
    print(result.stdout)
    raise SystemExit(0 if result.returncode == 0 and "PASS arbitrary locale" in result.stdout else 1)
