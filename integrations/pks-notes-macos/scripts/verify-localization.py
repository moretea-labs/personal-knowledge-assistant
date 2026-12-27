#!/usr/bin/env python3
"""Fail when a literal AppLanguage lookup or locale table lacks parity.

Checks:
1. Every literal `language.text("...")` / `AppLanguage.current.text("...")` call
   has a translation in both Simplified Chinese (`AppPreferences.swift`) and
   Japanese (`AppLanguageJapanese.swift`).
2. `zhHans` and `ja` dictionaries have 100% key parity and non-empty values.
3. `Resources/Info.plist` declares `en`, `zh-Hans`, and `ja`, and each has a
   matching `Resources/<lang>.lproj/InfoPlist.strings`.
"""
from pathlib import Path
import plistlib
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Sources" / "PKSNotes"
PREFERENCES = SOURCE / "AppPreferences.swift"
JAPANESE = SOURCE / "AppLanguageJapanese.swift"
INFO_PLIST = ROOT / "Resources" / "Info.plist"
ENTRY_PATTERN = re.compile(r'^\s*"((?:[^"\\]|\\.)+)"\s*:\s*"((?:[^"\\]|\\.)*)"', re.MULTILINE)
LOOKUP_PATTERN = re.compile(r'(?:language|AppLanguage\.current)\.text\(\s*"((?:[^"\\]|\\.)+)"')


def parse_entries(path: Path) -> tuple[dict[str, str], list[str]]:
    text = path.read_text(encoding="utf-8")
    mapping: dict[str, str] = {}
    empty: list[str] = []
    for key, val in ENTRY_PATTERN.findall(text):
        mapping[key] = val
        if not val.strip():
            empty.append(key)
    return mapping, empty


zh_map, zh_empty = parse_entries(PREFERENCES)
ja_map, ja_empty = parse_entries(JAPANESE)

missing_zh = []
missing_ja = []
dynamic = []
for path in SOURCE.rglob("*.swift"):
    text = path.read_text(encoding="utf-8")
    for match in LOOKUP_PATTERN.finditer(text):
        key = match.group(1)
        line = text.count("\n", 0, match.start()) + 1
        if "\\(" in key:
            dynamic.append((path, line, key))
        else:
            if key not in zh_map:
                missing_zh.append((path, line, key))
            if key not in ja_map:
                missing_ja.append((path, line, key))

zh_keys = set(zh_map.keys())
ja_keys = set(ja_map.keys())
only_in_zh = sorted(zh_keys - ja_keys)
only_in_ja = sorted(ja_keys - zh_keys)

with INFO_PLIST.open("rb") as stream:
    info = plistlib.load(stream)
declared_locales = set(info.get("CFBundleLocalizations", []))
required_locales = ["en", "zh-Hans", "ja"]
missing_plist_locales = [loc for loc in required_locales if loc not in declared_locales]
missing_info_strings = [
    loc for loc in required_locales
    if not (ROOT / "Resources" / f"{loc}.lproj" / "InfoPlist.strings").is_file()
]

errors = False
if missing_zh:
    errors = True
    print("Missing Simplified Chinese AppLanguage translations:", file=sys.stderr)
    for path, line, key in missing_zh:
        print(f"  {path.relative_to(ROOT)}:{line}: {key}", file=sys.stderr)
if missing_ja:
    errors = True
    print("Missing Japanese AppLanguage translations:", file=sys.stderr)
    for path, line, key in missing_ja:
        print(f"  {path.relative_to(ROOT)}:{line}: {key}", file=sys.stderr)
if dynamic:
    errors = True
    print("Dynamic strings used as AppLanguage keys; localize their static pieces instead:", file=sys.stderr)
    for path, line, key in dynamic:
        print(f"  {path.relative_to(ROOT)}:{line}: {key}", file=sys.stderr)
if only_in_zh:
    errors = True
    print(f"Keys present in zhHans but missing in ja ({len(only_in_zh)}):", file=sys.stderr)
    for key in only_in_zh[:20]:
        print(f"  {key}", file=sys.stderr)
if only_in_ja:
    errors = True
    print(f"Keys present in ja but missing in zhHans ({len(only_in_ja)}):", file=sys.stderr)
    for key in only_in_ja[:20]:
        print(f"  {key}", file=sys.stderr)
if zh_empty or ja_empty:
    errors = True
    print(f"Empty values found (zh={len(zh_empty)}, ja={len(ja_empty)})", file=sys.stderr)
if missing_plist_locales:
    errors = True
    print(f"Info.plist CFBundleLocalizations missing: {missing_plist_locales}", file=sys.stderr)
if missing_info_strings:
    errors = True
    print(f"Missing InfoPlist.strings for locales: {missing_info_strings}", file=sys.stderr)

if errors:
    raise SystemExit(1)

print(
    f"Localization coverage OK: {len(zh_keys)} zh-Hans keys, {len(ja_keys)} ja keys; "
    f"InfoPlist.strings present for {', '.join(required_locales)}; all literal AppLanguage lookups covered."
)
