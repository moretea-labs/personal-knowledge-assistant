#!/usr/bin/env python3
"""Verify iPad Localizable.strings and InfoPlist.strings integrity and key parity across locales.

Checks:
1. `plutil -lint` succeeds for both `en.lproj` and `zh-Hans.lproj` across:
   - `Resources/Localizable.strings`
   - `Resources/InfoPlist.strings`
   - `WidgetExtension/Resources/Localizable.strings`
   - `WidgetExtension/Resources/InfoPlist.strings`
2. Every `String(localized: "...")` literal in `integrations/pks-notes-ipad/Sources`
   is present in both English and Simplified Chinese `Localizable.strings` files.
3. No interpolated runtime keys (`\(...)`) are passed to `String(localized:)`.
4. Required user-facing `Info.plist` keys (`CFBundleDisplayName`,
   `NSMicrophoneUsageDescription`, `NSSpeechRecognitionUsageDescription` for app;
   `CFBundleDisplayName` for widget) exist in both locales with full key parity.
5. `WidgetExtension/Resources` `Localizable.strings` has full key parity between locales.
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

LOCALIZED_CALL_RE = re.compile(r'String\(\s*localized:\s*"((?:[^"\\]|\\.)*)"')

APP_REQUIRED_INFOPLIST_KEYS = {
    "CFBundleDisplayName",
    "NSMicrophoneUsageDescription",
    "NSSpeechRecognitionUsageDescription",
}
WIDGET_REQUIRED_INFOPLIST_KEYS = {
    "CFBundleDisplayName",
}


def parse_strings_plutil(path: Path) -> dict[str, str]:
    if not path.is_file():
        raise FileNotFoundError(f"Missing localization file: {path}")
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


def check_pair(
    label: str,
    en_path: Path,
    zh_path: Path,
    required_keys: set[str] | None = None,
    require_exact_parity: bool = False,
) -> tuple[dict[str, str], dict[str, str], list[str]]:
    errors: list[str] = []
    en_map = parse_strings_plutil(en_path)
    zh_map = parse_strings_plutil(zh_path)
    if required_keys:
        missing_en = sorted(required_keys - set(en_map.keys()))
        missing_zh = sorted(required_keys - set(zh_map.keys()))
        if missing_en:
            errors.append(f"{label} en missing required keys: {', '.join(missing_en)}")
        if missing_zh:
            errors.append(f"{label} zh-Hans missing required keys: {', '.join(missing_zh)}")
    if require_exact_parity:
        only_en = sorted(set(en_map.keys()) - set(zh_map.keys()))
        only_zh = sorted(set(zh_map.keys()) - set(en_map.keys()))
        if only_en:
            errors.append(f"{label} missing in zh-Hans: {', '.join(only_en)}")
        if only_zh:
            errors.append(f"{label} missing in en: {', '.join(only_zh)}")
    return en_map, zh_map, errors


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

    pair_errors: list[str] = []
    app_ip_en, app_ip_zh, errs = check_pair(
        "App InfoPlist.strings",
        args.ipad_dir / "Resources/en.lproj/InfoPlist.strings",
        args.ipad_dir / "Resources/zh-Hans.lproj/InfoPlist.strings",
        required_keys=APP_REQUIRED_INFOPLIST_KEYS,
        require_exact_parity=True,
    )
    pair_errors.extend(errs)

    widget_res = args.ipad_dir / "WidgetExtension/Resources"
    widget_ip_en, widget_ip_zh, errs = check_pair(
        "Widget InfoPlist.strings",
        widget_res / "en.lproj/InfoPlist.strings",
        widget_res / "zh-Hans.lproj/InfoPlist.strings",
        required_keys=WIDGET_REQUIRED_INFOPLIST_KEYS,
        require_exact_parity=True,
    )
    pair_errors.extend(errs)

    widget_loc_en, widget_loc_zh, errs = check_pair(
        "Widget Localizable.strings",
        widget_res / "en.lproj/Localizable.strings",
        widget_res / "zh-Hans.lproj/Localizable.strings",
        require_exact_parity=True,
    )
    pair_errors.extend(errs)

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
    for err in pair_errors:
        print(err, file=sys.stderr)

    if interpolated or missing_en or missing_zh or pair_errors:
        return 1

    print(
        f"iPad localization OK: {len(code_keys)} code keys checked; "
        f"app Localizable en={len(en_map)}/zh-Hans={len(zh_map)}, "
        f"app InfoPlist en={len(app_ip_en)}/zh-Hans={len(app_ip_zh)}, "
        f"widget Localizable en={len(widget_loc_en)}/zh-Hans={len(widget_loc_zh)}, "
        f"widget InfoPlist en={len(widget_ip_en)}/zh-Hans={len(widget_ip_zh)}."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
