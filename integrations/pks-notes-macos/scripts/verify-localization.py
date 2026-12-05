#!/usr/bin/env python3
"""Fail when a literal AppLanguage lookup has no Simplified Chinese translation.

This guard deliberately checks the explicit runtime language layer rather than user
content or identifiers. Dynamic/interpolated strings must be composed from localized
pieces instead of becoming translation-table keys.
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Sources" / "PKSNotes"
PREFERENCES = SOURCE / "AppPreferences.swift"

preferences = PREFERENCES.read_text(encoding="utf-8")
translations = set(re.findall(r'^\s*"((?:[^"\\]|\\.)+)"\s*:', preferences, re.MULTILINE))
lookup_pattern = re.compile(r'(?:language|AppLanguage\.current)\.text\(\s*"((?:[^"\\]|\\.)+)"')
missing = []
dynamic = []
for path in SOURCE.rglob("*.swift"):
    text = path.read_text(encoding="utf-8")
    for match in lookup_pattern.finditer(text):
        key = match.group(1)
        line = text.count("\n", 0, match.start()) + 1
        if "\\(" in key:
            dynamic.append((path, line, key))
        elif key not in translations:
            missing.append((path, line, key))

if missing or dynamic:
    if missing:
        print("Missing Simplified Chinese AppLanguage translations:", file=sys.stderr)
        for path, line, key in missing:
            print(f"  {path.relative_to(ROOT)}:{line}: {key}", file=sys.stderr)
    if dynamic:
        print("Dynamic strings used as AppLanguage keys; localize their static pieces instead:", file=sys.stderr)
        for path, line, key in dynamic:
            print(f"  {path.relative_to(ROOT)}:{line}: {key}", file=sys.stderr)
    raise SystemExit(1)

print(f"Localization coverage OK: {len(translations)} Simplified Chinese keys; all literal AppLanguage lookups covered.")
