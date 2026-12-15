"""Check translation coverage and numbered placeholders."""
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
keys = set()
for directory in ("views", "services", "kit"):
    for path in (root / directory).rglob("*.qml"):
        source = path.read_text()
        keys.update(re.findall(r'I18n\.tr\("([^"\\]*(?:\\.[^"\\]*)*)"', source))
        for one, many in re.findall(r'I18n\.n\("([^"]+)",\s*"([^"]+)"', source):
            keys.update((one, many))
catalogs = sorted((root / "i18n").glob("*.json"))
assert catalogs, "No translation catalogues installed"
assert {path.stem for path in catalogs} >= {"es_419", "zh_CN"}
for path in catalogs:
    def unique(pairs):
        data = dict(pairs)
        assert len(data) == len(pairs), f"{path}: duplicate keys"
        return data
    catalog = json.loads(path.read_text(), object_pairs_hook=unique)
    assert not keys.difference(catalog), (path, sorted(keys.difference(catalog)))
    for key, value in catalog.items():
        assert isinstance(value, str) and value.strip(), (path, key)
        assert sorted(re.findall(r"%\d+", key)) == sorted(re.findall(r"%\d+", value)), (path, key)
    print(f"{path.name}: {len(keys)} UI keys, placeholders valid")
