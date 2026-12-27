"""Every icon the views ask for by name has its drawing in the three tables the families read."""
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
asked = set()
for path in [*(root / "views").glob("*.qml"), *(root / "kit").glob("*.qml"), *(root / "services").glob("*.qml")]:
    source = path.read_text()
    for value in re.findall(r"\bglyph: ([^\n;]*)", source):
        value = re.sub(r"\(.*\)", "", re.split(r", \w+:", value)[0])
        asked.update(re.findall(r'(?:^|(?<!\?)\? |: )"([a-z][a-z0-9_]+)"', value))
    # The entries made by a helper: by("size", I18n.tr("Size"), "straighten")
    asked.update(re.findall(r'I18n\.tr\("[^"]*"\), "([a-z][a-z0-9_]+)"', source))
for table in ("Signs", "Fluent", "Strokes"):
    drawn = set(re.findall(r'^ *"?(\w+)"?:', (root / f"kit/{table}.js").read_text(), re.M))
    assert not asked - drawn, (table, sorted(asked - drawn))
print(f"{len(asked)} icons drawn in every family")
