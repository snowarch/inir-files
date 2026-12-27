"""Validate the canonical English keys and every shipped or contributed locale."""
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
keys = set()
paths = [root / "shell.qml"]
for directory in ("views", "services", "kit"):
    paths.extend((root / directory).rglob("*.qml"))
for path in paths:
    source = path.read_text()
    keys.update(json.loads('"' + value + '"') for value in
                re.findall(r'I18n\.(?:tr|plain)\("([^"\\]*(?:\\.[^"\\]*)*)"', source))
    for one, many in re.findall(r'I18n\.n\("([^"]+)",\s*"([^"]+)"', source):
        keys.update((one, many))

def load(path):
    def unique(pairs):
        data = dict(pairs)
        assert len(data) == len(pairs), f"{path}: duplicate keys"
        return data
    return json.loads(path.read_text(), object_pairs_hook=unique)

canonical = load(root / "i18n/en_US.json")
assert set(canonical) == keys, ("English source drift", sorted(keys - canonical.keys()),
                                sorted(canonical.keys() - keys))
assert all(k == v for k, v in canonical.items()), "English catalogue is the source"
catalogs = sorted((root / "i18n").glob("*.json"))
bundled = set("ar_SA de_DE en_US es_419 fr_FR he_HE hi_IN id_ID it_IT ja_JP kl_GL ko_KR pt_BR ru_RU tr_TR uk_UA vi_VN zh_CN".split())
assert {path.stem for path in catalogs} >= bundled, "Missing supported locale"
tokens = re.compile(r"%[1-9]\d*")
protected = re.compile(r"sudo pacman -S ripgrep|(?:sftp|smb)://[^\s,.)]+|192\.168\.1\.42|"
                       r"\b(?:iNiR Files|iNiR|inir-files|LocalSend|AppImage|Discord|Firefox|WebDAV|"
                       r"gvfsd-fuse|ripgrep|pkexec|Polkit|plocate|updatedb|gio|gvfs|sftp|smb|ftp|dav|davs|nfs)\b|\*\.jpg")
for path in catalogs:
    catalog = load(path)
    assert set(catalog) == keys, (path, sorted(keys - catalog.keys()), sorted(catalog.keys() - keys))
    for key, value in catalog.items():
        assert isinstance(value, str) and value.strip(), (path, key)
        assert sorted(tokens.findall(key)) == sorted(tokens.findall(value)), (path, key, value)
        # Product names and command/path tokens must remain identifiable even when
        # the surrounding language attaches an inflection without whitespace.
        for literal in protected.findall(key):
            assert literal in value, (path, key, literal, value)
        if key.endswith(" "):
            assert value.endswith(" "), (path, key, value)
    print(f"{path.name}: {len(keys)} UI keys, placeholders and protected terms valid")
