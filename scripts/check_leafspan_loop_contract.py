#!/usr/bin/env python3
"""Validate Leafspan's machine-readable interaction loop contract.

Ensures every registered Shared / macOS / iPad feature loop in
`docs/LEAFSPAN-LOOP-CONTRACT.json` still has:
1. All referenced source files present.
2. All required unit/UI test files present.
3. All declared test function symbols present (prevents silent deletion/skip).
4. All required iPad accessibility identifiers present in `Sources/`.
"""
from __future__ import annotations

import argparse
import json
import math
import re
import sys
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parents[1]
DEFAULT_CONTRACT = ROOT_DIR / "docs/LEAFSPAN-LOOP-CONTRACT.json"


def collect_source_text(sources_dir: Path) -> str:
    if not sources_dir.is_dir():
        return ""
    chunks: list[str] = []
    for swift_file in sorted(sources_dir.rglob("*.swift")):
        chunks.append(swift_file.read_text(encoding="utf-8", errors="replace"))
    return "\n".join(chunks)


def validate_contract(repo_root: Path, contract_path: Path) -> tuple[bool, list[str], dict]:
    errors: list[str] = []
    if not contract_path.is_file():
        return False, [f"Contract file missing: {contract_path}"], {}

    data = json.loads(contract_path.read_text(encoding="utf-8"))
    loops = data.get("loops")
    if not isinstance(loops, list) or not loops:
        return False, ["Contract must contain a non-empty 'loops' list."], {}

    ipad_sources = collect_source_text(repo_root / "integrations/pks-notes-ipad/Sources")
    macos_sources = collect_source_text(repo_root / "integrations/pks-notes-macos/Sources")
    shared_sources = collect_source_text(repo_root / "integrations/leafspan-shared/Sources")
    platform_sources = {
        "ipad": ipad_sources,
        "macos": macos_sources,
        "shared": shared_sources,
    }

    seen_ids: set[str] = set()
    platforms_covered: set[str] = set()
    checked_tests = 0
    checked_symbols = 0
    checked_a11y = 0
    checked_invariants = 0

    for loop in loops:
        loop_id = loop.get("id", "<missing-id>")
        platform = loop.get("platform", "")
        if loop_id in seen_ids:
            errors.append(f"Duplicate loop id: {loop_id}")
        seen_ids.add(loop_id)
        if platform not in ("shared", "macos", "ipad"):
            errors.append(f"[{loop_id}] Invalid platform: {platform!r}")
        else:
            platforms_covered.add(platform)

        loop_steps = loop.get("loop_steps")
        if not isinstance(loop_steps, list) or not loop_steps or any(
            not isinstance(step, str) or not step.strip() for step in loop_steps
        ):
            errors.append(f"[{loop_id}] loop_steps must be a non-empty list of non-empty strings.")

        for rel_src in loop.get("source_files", []):
            if not (repo_root / rel_src).is_file():
                errors.append(f"[{loop_id}] Missing source file: {rel_src}")

        req_tests = loop.get("required_tests", [])
        if not req_tests:
            errors.append(f"[{loop_id}] Must declare at least one required test file.")
        for item in req_tests:
            rel_test = item.get("file", "")
            test_path = repo_root / rel_test
            if not test_path.is_file():
                errors.append(f"[{loop_id}] Missing required test file: {rel_test}")
                continue
            checked_tests += 1
            content = test_path.read_text(encoding="utf-8", errors="replace")
            for sym in item.get("symbols", []):
                checked_symbols += 1
                pattern = re.compile(rf"\bfunc\s+{re.escape(sym)}\s*\(")
                if not pattern.search(content):
                    errors.append(f"[{loop_id}] Missing test symbol '{sym}' in {rel_test}")

        source_blob = platform_sources.get(platform, macos_sources)
        for a11y_id in loop.get("required_accessibility_ids", []):
            checked_a11y += 1
            if f'"{a11y_id}"' not in source_blob:
                errors.append(
                    f"[{loop_id}] Missing accessibilityIdentifier '{a11y_id}' in {platform} Sources/"
                )

        perf_budgets = loop.get("perf_budget_ms")
        if perf_budgets is not None:
            if not isinstance(perf_budgets, dict) or not perf_budgets:
                errors.append(f"[{loop_id}] perf_budget_ms must be a non-empty object when present.")
            else:
                for metric_name, budget_val in perf_budgets.items():
                    if not isinstance(metric_name, str) or not metric_name.strip():
                        errors.append(f"[{loop_id}] Invalid perf_budget_ms metric name: {metric_name!r}")
                    elif (
                        isinstance(budget_val, bool)
                        or not isinstance(budget_val, (int, float))
                        or not math.isfinite(budget_val)
                        or budget_val <= 0
                    ):
                        errors.append(
                            f"[{loop_id}] Invalid perf_budget_ms for '{metric_name}': {budget_val!r} (must be > 0)"
                        )

        for inv in loop.get("source_invariants", []):
            rel_file = inv.get("file", "")
            inv_path = repo_root / rel_file
            if not inv_path.is_file():
                errors.append(f"[{loop_id}] Missing invariant target file: {rel_file}")
                continue
            must_contain = inv.get("must_contain", [])
            must_not_contain = inv.get("must_not_contain", [])
            if not isinstance(must_contain, list) or not isinstance(must_not_contain, list):
                errors.append(f"[{loop_id}] Invariant lists in {rel_file} must be arrays.")
                continue
            if not must_contain and not must_not_contain:
                errors.append(f"[{loop_id}] Invariant in {rel_file} must declare must_contain or must_not_contain.")
                continue
            inv_content = inv_path.read_text(encoding="utf-8", errors="replace")
            for needle in must_contain:
                checked_invariants += 1
                if needle not in inv_content:
                    errors.append(f"[{loop_id}] Invariant violated in {rel_file}: missing {needle!r}")
            for forbidden in must_not_contain:
                checked_invariants += 1
                if forbidden in inv_content:
                    errors.append(f"[{loop_id}] Invariant violated in {rel_file}: forbidden {forbidden!r} present")

    for required_platform in ("shared", "macos", "ipad"):
        if required_platform not in platforms_covered:
            errors.append(f"Contract does not cover platform: {required_platform}")

    summary = {
        "contract_path": str(contract_path),
        "loop_count": len(loops),
        "platforms": sorted(platforms_covered),
        "checked_test_files": checked_tests,
        "checked_test_symbols": checked_symbols,
        "checked_accessibility_ids": checked_a11y,
        "checked_source_invariants": checked_invariants,
        "error_count": len(errors),
    }
    return len(errors) == 0, errors, summary


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Validate Leafspan interaction loop contract.")
    parser.add_argument("--repo-root", type=Path, default=ROOT_DIR)
    parser.add_argument("--contract", type=Path, default=None)
    parser.add_argument("--json", action="store_true", help="Emit JSON output.")
    args = parser.parse_args(argv)

    contract_path = args.contract or (args.repo_root / "docs/LEAFSPAN-LOOP-CONTRACT.json")
    ok, errors, summary = validate_contract(args.repo_root, contract_path)

    if args.json:
        print(json.dumps({"ok": ok, "summary": summary, "errors": errors}, ensure_ascii=False, indent=2))
    else:
        if ok:
            print(
                f"[loop-contract] PASS: {summary['loop_count']} loops "
                f"({', '.join(summary['platforms'])}), "
                f"{summary['checked_test_files']} test files, "
                f"{summary['checked_test_symbols']} symbols, "
                f"{summary['checked_accessibility_ids']} accessibility IDs, "
                f"{summary['checked_source_invariants']} source invariants verified."
            )
        else:
            print(f"[loop-contract] FAIL: {len(errors)} violation(s):", file=sys.stderr)
            for err in errors:
                print(f"  - {err}", file=sys.stderr)
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
