#!/usr/bin/env python3
"""Verify iPad Localizable.strings integrity and key parity across locales.

Checks:
1. `plutil -lint` succeeds for both `en.lproj` and `zh-Hans.lproj`.
2. Every `String(localized: "...")` literal in `integrations/pks-notes-ipad/Sources`
   is present in both English and Simplified Chinese `Localizable.strings` files.
3. No interpolated runtime keys (`\\(...)`) are passed to `String(localized:)`.
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IPAD_DIR = ROOT / "integrations/pks-notes-ipad"
SOURCES_DIR = IPAD_DIR / "Sources"
RESOURCES_DIR = IPAD_DIR / "Resources"

LOCALIZED_CALL_RE = re.compile(r'String\(\s*localized:\s*"((?:[^"\\]|\\.)*)"')


def parse_strings_plutil(path: Path) -> dict[str, str]:
    lint = subprocess.run(["plutil", "-lint", str(path)], text=True, capture_output=True)
    if lint.returncode != 0:
        raise RuntimeError(f"plutil -lint failed for {path}: {lint.stderr.strip() or lint.stdout.strip()}")
    conv = subprocess.run(
        ["plutil", "-convert", "json", "-o", "-", str(path)],
        text=True,
        capture_output=True,
    )
    if conv.returncode != 0:
        raise RuntimeError(f"plutil json conversion failed for {path}: {conv.stderr.strip()}")
    data = json.loads(conv.stdout)
    if not isinstance(data, dict):
        raise RuntimeError(f"Expected dictionary in {path}")
    return {str(k): str(v) for k, v in data.items()}


def unescape_swift_string(raw: str) -> str:
    return (
        raw.replace(r'\"', '"')
        .replace(r"\\'", "'")
        .replace(r"\n", "\n")
        .replace(r"\t", "\t")
        .replace(r"\\", "\\")
    )


def collect_code_keys(sources_dir: Path) -> tuple[set[str], list[tuple[Path, int, str]]]:
    keys: set[str] = set()
    interpolated: list[tuple[Path, int, str]] = []
    for swift_file in sorted(sources_dir.rglob("*.swift")):
        text = swift_file.read_text(encoding="utf-8")
        for match in LOCALIZED_CALL_RE.finditer(text):
            raw = match.group(1)
            if r"\(" in raw:
                line = text.count("\n", 0, match.start()) + 1
                interpolated.append((swift_file, line, raw))
                continue
            keys.add(unescape_swift_string(raw))
    return keys, interpolated


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Validate Leafspan iPad localization strings.")
    parser.add_argument("--ipad-dir", type=Path, default=IPAD_DIR)
    args = parser.parse_args(argv)

    sources_dir = args.ipad_dir / "Sources"
    en_path = args.ipad_dir / "Resources/en.lproj/Localizable.strings"
    zh_path = args.ipad_dir / "Resources/zh-Hans.lproj/Localizable.strings"

    en_map = parse_strings_plutil(en_path)
    zh_map = parse_strings_plutil(zh_path)
    code_keys, interpolated = collect_code_keys(sources_dir)

    missing_en = sorted(code_keys - set(en_map.keys()))
    missing_zh = sorted(code_keys - set(zh_map.keys()))

    if interpolated:
        print("Interpolated String(localized:) keys found (use String(format: String(localized: ...))):", file=sys.stderr)
        for path, line, key in interpolated:
            print(f"  {path}:{line}: {key}", file=sys.stderr)
    if missing_en:
        print(f"Missing keys in en.lproj/Localizable.strings ({len(missing_en)}):", file=sys.stderr)
        for key in missing_en:
            print(f"  - {key}", file=sys.stderr)
    if missing_zh:
        print(f"Missing keys in zh-Hans.lproj/Localizable.strings ({len(missing_zh)}):", file=sys.stderr)
        for key in missing_zh:
            print(f"  - {key}", file=sys.stderr)

    if interpolated or missing_en or missing_zh:
        return 1

    print(
        f"iPad localization OK: {len(code_keys)} code keys checked; "
        f"en={len(en_map)} keys, zh-Hans={len(zh_map)} keys."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
