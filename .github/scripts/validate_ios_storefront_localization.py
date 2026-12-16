"""Check screenshot-surface strings before any simulator build."""
import json
from pathlib import Path
import re
root = Path(__file__).resolve().parents[2] / "SarahIA"
keys = None
ids = set()
for locale in ("fr", "en", "he", "es", "ur"):
    file = root / "SarahIA" / (locale + ".lproj") / "Localizable.strings"
    raw = file.read_text(encoding="utf-8")
    rows = [re.fullmatch(r'("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*");', line) for line in raw.splitlines() if line.strip()]
    assert all(rows)
    table = {json.loads(m[1]):json.loads(m[2]) for m in rows}
    assert len(table) == len(rows) >= 200
    assert "Décris le problème…" in table
    keys = set(table) if keys is None else keys
    assert keys == set(table)
    assert all(x.strip() for x in table.values())
    assert all(k.count("%@") == v.count("%@") for k,v in table.items())
    if locale == "he":
        assert re.search(r"[א-ת]",table["Réglages"])
    assert table["Langue"] == {"fr":"Langue","en":"Language","he":"שפה","es":"Idioma","ur":"زبان"}[locale]
    assert table["Réglages"] == {"fr":"Réglages","en":"Settings","he":"הגדרות","es":"Ajustes","ur":"ترتیبات"}[locale]
    project = (root / "SarahIA.xcodeproj" / "project.pbxproj").read_text()
    match = re.search(r'([A-F0-9]{24}) /\* '+locale+r' \*/ = \{isa = PBXFileReference;[^\n]*path = '+locale+r'\.lproj/Localizable.strings;',project)
    assert match, locale
    ids.add(match[1])
    assert project.count(match[1]) == 2, locale
assert len(ids) == 5 and project.count("Localizable.strings in Resources") == 2
print(f"Five iPhone locales, {len(keys)} keys each, matched placeholders and Xcode resources.")
