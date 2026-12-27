#!/usr/bin/env python3
"""Verify iPad Localizable.strings and InfoPlist.strings integrity and key parity across locales.

Checks:
1. `plutil -lint` succeeds for `en.lproj`, `zh-Hans.lproj`, and `ja.lproj` across:
   - `Resources/InfoPlist.strings`
   - `WidgetExtension/Resources/Localizable.strings`
   - `WidgetExtension/Resources/InfoPlist.strings`
   - `ShareExtension/Resources/Localizable.strings`
   - `ShareExtension/Resources/InfoPlist.strings`
   plus `en.lproj` and `zh-Hans.lproj` (and `ja.lproj` when present) for `Resources/Localizable.strings`.
2. Every `String(localized: "...")` literal in `integrations/pks-notes-ipad/Sources`
   is present in both English and Simplified Chinese `Localizable.strings` files (and Japanese when present).
3. No interpolated runtime keys (`\(...)`) are passed to `String(localized:)`.
4. Required user-facing `Info.plist` keys (`CFBundleDisplayName`, `NSFaceIDUsageDescription`,
   `NSMicrophoneUsageDescription`, `NSSpeechRecognitionUsageDescription` for app;
   `CFBundleDisplayName` for widget and share extension) exist in all checked locales with full key parity.
5. `WidgetExtension/Resources` and `ShareExtension/Resources` `Localizable.strings` have full key parity across `en`, `zh-Hans`, and `ja`.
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
    "NSFaceIDUsageDescription",
    "NSMicrophoneUsageDescription",
    "NSSpeechRecognitionUsageDescription",
}
EXTENSION_REQUIRED_INFOPLIST_KEYS = {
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


def check_locales(
    label: str,
    locale_paths: dict[str, Path],
    required_keys: set[str] | None = None,
    require_exact_parity: bool = False,
) -> tuple[dict[str, dict[str, str]], list[str]]:
    errors: list[str] = []
    maps: dict[str, dict[str, str]] = {}
    for locale, path in locale_paths.items():
        maps[locale] = parse_strings_plutil(path)
        if required_keys:
            missing = sorted(required_keys - set(maps[locale].keys()))
            if missing:
                errors.append(f"{label} {locale} missing required keys: {', '.join(missing)}")
    if require_exact_parity and maps:
        all_keys: set[str] = set()
        for m in maps.values():
            all_keys.update(m.keys())
        for locale, m in maps.items():
            missing = sorted(all_keys - set(m.keys()))
            if missing:
                errors.append(f"{label} missing in {locale}: {', '.join(missing)}")
    return maps, errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Validate Leafspan iPad localization strings.")
    parser.add_argument("--ipad-dir", type=Path, default=IPAD_DIR)
    args = parser.parse_args(argv)

    sources_dir = args.ipad_dir / "Sources"
    en_path = args.ipad_dir / "Resources/en.lproj/Localizable.strings"
    zh_path = args.ipad_dir / "Resources/zh-Hans.lproj/Localizable.strings"
    ja_path = args.ipad_dir / "Resources/ja.lproj/Localizable.strings"

    en_map = parse_strings_plutil(en_path)
    zh_map = parse_strings_plutil(zh_path)
    ja_map = parse_strings_plutil(ja_path) if ja_path.is_file() else None
    code_keys, interpolated = collect_code_keys(sources_dir)

    missing_en = sorted(code_keys - set(en_map.keys()))
    missing_zh = sorted(code_keys - set(zh_map.keys()))
    missing_ja = sorted(code_keys - set(ja_map.keys())) if ja_map is not None else []

    pair_errors: list[str] = []
    app_ip, errs = check_locales(
        "App InfoPlist.strings",
        {
            "en": args.ipad_dir / "Resources/en.lproj/InfoPlist.strings",
            "zh-Hans": args.ipad_dir / "Resources/zh-Hans.lproj/InfoPlist.strings",
            "ja": args.ipad_dir / "Resources/ja.lproj/InfoPlist.strings",
        },
        required_keys=APP_REQUIRED_INFOPLIST_KEYS,
        require_exact_parity=True,
    )
    pair_errors.extend(errs)

    widget_res = args.ipad_dir / "WidgetExtension/Resources"
    widget_ip, errs = check_locales(
        "Widget InfoPlist.strings",
        {
            "en": widget_res / "en.lproj/InfoPlist.strings",
            "zh-Hans": widget_res / "zh-Hans.lproj/InfoPlist.strings",
            "ja": widget_res / "ja.lproj/InfoPlist.strings",
        },
        required_keys=EXTENSION_REQUIRED_INFOPLIST_KEYS,
        require_exact_parity=True,
    )
    pair_errors.extend(errs)

    widget_loc, errs = check_locales(
        "Widget Localizable.strings",
        {
            "en": widget_res / "en.lproj/Localizable.strings",
            "zh-Hans": widget_res / "zh-Hans.lproj/Localizable.strings",
            "ja": widget_res / "ja.lproj/Localizable.strings",
        },
        require_exact_parity=True,
    )
    pair_errors.extend(errs)

    share_res = args.ipad_dir / "ShareExtension/Resources"
    share_ip, errs = check_locales(
        "ShareExtension InfoPlist.strings",
        {
            "en": share_res / "en.lproj/InfoPlist.strings",
            "zh-Hans": share_res / "zh-Hans.lproj/InfoPlist.strings",
            "ja": share_res / "ja.lproj/InfoPlist.strings",
        },
        required_keys=EXTENSION_REQUIRED_INFOPLIST_KEYS,
        require_exact_parity=True,
    )
    pair_errors.extend(errs)

    share_loc, errs = check_locales(
        "ShareExtension Localizable.strings",
        {
            "en": share_res / "en.lproj/Localizable.strings",
            "zh-Hans": share_res / "zh-Hans.lproj/Localizable.strings",
            "ja": share_res / "ja.lproj/Localizable.strings",
        },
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
    if missing_ja:
        print(f"Missing keys in ja.lproj/Localizable.strings ({len(missing_ja)}):", file=sys.stderr)
        for key in missing_ja:
            print(f"  - {key}", file=sys.stderr)
    for err in pair_errors:
        print(err, file=sys.stderr)

    if interpolated or missing_en or missing_zh or missing_ja or pair_errors:
        return 1

    ja_summary = f"/ja={len(ja_map)}" if ja_map is not None else "/ja=pending"
    print(
        f"iPad localization OK: {len(code_keys)} code keys checked; "
        f"app Localizable en={len(en_map)}/zh-Hans={len(zh_map)}{ja_summary}, "
        f"app InfoPlist en={len(app_ip['en'])}/zh-Hans={len(app_ip['zh-Hans'])}/ja={len(app_ip['ja'])}, "
        f"widget Localizable en={len(widget_loc['en'])}/zh-Hans={len(widget_loc['zh-Hans'])}/ja={len(widget_loc['ja'])}, "
        f"widget InfoPlist en={len(widget_ip['en'])}/zh-Hans={len(widget_ip['zh-Hans'])}/ja={len(widget_ip['ja'])}, "
        f"share Localizable en={len(share_loc['en'])}/zh-Hans={len(share_loc['zh-Hans'])}/ja={len(share_loc['ja'])}, "
        f"share InfoPlist en={len(share_ip['en'])}/zh-Hans={len(share_ip['zh-Hans'])}/ja={len(share_ip['ja'])}."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
