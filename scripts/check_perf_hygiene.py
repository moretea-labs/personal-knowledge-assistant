#!/usr/bin/env python3
"""Leafspan (personal-knowledge-system) Swift/SwiftUI & TS performance/concurrency ratchet gate.

Fast (<1s, 0-Simulator) static ratchet scanning:
  - integrations/**/*.swift (excluding *Tests* and offline /scripts/ CLI tools): SwiftUI/Concurrency/MainThread redlines
  - src/**/*.ts: event-loop blocking sync child-process calls

Ratchet policy:
  - Per-file, per-rule counts are baselined in scripts/perf_hygiene_baseline.json.
  - Any increase above baseline OR any violation in a new file FAILS the gate.
  - Run `--update-baseline` after cleanup to lock in gains.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SWIFT_ROOT = ROOT / "integrations"
TS_ROOT = ROOT / "src"
BASELINE_PATH = ROOT / "scripts" / "perf_hygiene_baseline.json"

RULES = (
    "UNBOUNDED_ANIMATION_MODIFIER",
    "FOREACH_INDICES_DYNAMIC",
    "UNSTRUCTURED_TASK_IN_BODY",
    "MAIN_THREAD_BLOCKING_CALL",
    "NON_PRIVATE_VIEW_STATE",
    "SYNC_CHILD_PROCESS_IN_RUNTIME",
)

RE_ANIMATION_START = re.compile(r"\.animation\s*\(")
RE_ANIMATION_BOUND_LABEL = re.compile(r"\b(?:value|body)\s*:")
RE_FOREACH_INDICES = re.compile(r"\bForEach\s*\([^)\n]*\.indices\b")
RE_TASK_SPAWN = re.compile(r"\bTask\s*(?:\.detached)?\s*\{")
RE_ACTION_CONTEXT = re.compile(
    r"\b(?:Button|action:|onTapGesture|onAppear|onDisappear|onChange|onReceive|onSubmit|refreshable|task\b|func\s+)"
)
RE_BLOCKING = re.compile(
    r"\b(?:DispatchSemaphore\s*\(|Thread\.sleep\s*\(|usleep\s*\(|\.waitUntilExit\s*\()"
)
RE_NON_PRIVATE_STATE = re.compile(r"^\s*@(?:State|FocusState)\s+var\b")
RE_VIEW_BODY = re.compile(r"\bvar\s+body\s*:\s*some\s+View\b")
RE_TS_SYNC_SPAWN = re.compile(r"\b(?:execFileSync|execSync|spawnSync)\s*\(")


def strip_comment(line: str) -> str:
    idx = line.find("//")
    return line[:idx] if idx >= 0 else line


def sanitize_swift_lines(lines: list[str]) -> list[str]:
    """Blank out Swift comments (// and nested /* ... */) and string contents with spaces.

    Preserves exact line count and 1-to-1 column offsets so regex match indices align with raw lines.
    """
    out_lines: list[str] = []
    block_comment_depth = 0
    in_multiline_string = False

    for raw in lines:
        n = len(raw)
        buf = [" "] * n
        col = 0
        in_string = False
        escape = False

        while col < n:
            ch = raw[col]
            nxt = raw[col + 1] if col + 1 < n else ""
            nxt3 = raw[col : col + 3]

            if block_comment_depth > 0:
                if ch == "/" and nxt == "*":
                    block_comment_depth += 1
                    col += 2
                    continue
                if ch == "*" and nxt == "/":
                    block_comment_depth -= 1
                    col += 2
                    continue
                col += 1
                continue

            if in_multiline_string:
                if escape:
                    escape = False
                    col += 1
                    continue
                if ch == "\\":
                    escape = True
                    col += 1
                    continue
                if nxt3 == '"""':
                    in_multiline_string = False
                    buf[col] = '"'
                    buf[col + 1] = '"'
                    buf[col + 2] = '"'
                    col += 3
                    continue
                col += 1
                continue

            if in_string:
                if escape:
                    escape = False
                    col += 1
                    continue
                if ch == "\\":
                    escape = True
                    col += 1
                    continue
                if ch == '"':
                    in_string = False
                    buf[col] = '"'
                    col += 1
                    continue
                col += 1
                continue

            if ch == "/" and nxt == "/":
                break
            if ch == "/" and nxt == "*":
                block_comment_depth += 1
                col += 2
                continue
            if nxt3 == '"""':
                in_multiline_string = True
                buf[col] = '"'
                buf[col + 1] = '"'
                buf[col + 2] = '"'
                col += 3
                continue
            if ch == '"':
                in_string = True
                buf[col] = '"'
                col += 1
                continue

            buf[col] = ch
            col += 1

        out_lines.append("".join(buf))
    return out_lines


def _has_trailing_closure_after(
    lines: list[str], line_idx: int, after_col: int, end_idx: int
) -> bool:
    """Check whether the next non-whitespace, non-comment token after `after_col` is `{`."""
    block_comment_depth = 0
    for idx in range(line_idx, end_idx):
        raw = lines[idx]
        col = after_col if idx == line_idx else 0
        n = len(raw)
        while col < n:
            ch = raw[col]
            nxt = raw[col + 1] if col + 1 < n else ""
            if block_comment_depth > 0:
                if ch == "/" and nxt == "*":
                    block_comment_depth += 1
                    col += 2
                    continue
                if ch == "*" and nxt == "/":
                    block_comment_depth -= 1
                    col += 2
                    continue
                col += 1
                continue
            if ch.isspace():
                col += 1
                continue
            if ch == "/" and nxt == "/":
                break
            if ch == "/" and nxt == "*":
                block_comment_depth += 1
                col += 2
                continue
            return ch == "{"
    return False


def extract_balanced_animation_call(
    lines: list[str], start_idx: int, open_paren_col: int, max_lines: int = 20
) -> tuple[str, str, bool] | None:
    """Extract balanced-paren arguments for `.animation(...)` starting at `open_paren_col`.

    Returns `(top_level_args, full_inner_args, has_trailing_closure)` or `None` if unbalanced.
    """
    depth = 0
    in_string = False
    in_multiline_string = False
    escape = False
    block_comment_depth = 0
    top_level: list[str] = []
    full_inner: list[str] = []
    end_idx = min(len(lines), start_idx + max_lines)

    for line_idx in range(start_idx, end_idx):
        raw = lines[line_idx]
        col = open_paren_col if line_idx == start_idx else 0
        n = len(raw)
        in_string = False
        escape = False
        while col < n:
            ch = raw[col]
            nxt = raw[col + 1] if col + 1 < n else ""
            nxt3 = raw[col : col + 3]
            if block_comment_depth > 0:
                if ch == "/" and nxt == "*":
                    block_comment_depth += 1
                    col += 2
                    continue
                if ch == "*" and nxt == "/":
                    block_comment_depth -= 1
                    col += 2
                    continue
                col += 1
                continue
            if in_multiline_string:
                if escape:
                    escape = False
                elif ch == "\\":
                    escape = True
                elif nxt3 == '"""':
                    in_multiline_string = False
                    if depth >= 1:
                        full_inner.append('"""')
                    col += 3
                    continue
                if depth >= 1:
                    full_inner.append(ch)
                col += 1
                continue
            if in_string:
                if escape:
                    escape = False
                elif ch == "\\":
                    escape = True
                elif ch == '"':
                    in_string = False
                if depth >= 1:
                    full_inner.append(ch)
                col += 1
                continue
            if ch == "/" and nxt == "/":
                break
            if ch == "/" and nxt == "*":
                block_comment_depth += 1
                col += 2
                continue
            if nxt3 == '"""':
                in_multiline_string = True
                if depth >= 1:
                    full_inner.append('"""')
                col += 3
                continue
            if ch == '"':
                in_string = True
                if depth >= 1:
                    full_inner.append(ch)
                col += 1
                continue
            if ch == "(":
                if depth >= 1:
                    full_inner.append(ch)
                depth += 1
                col += 1
                continue
            if ch == ")":
                depth -= 1
                if depth == 0:
                    has_trailing_closure = _has_trailing_closure_after(
                        lines, line_idx, col + 1, end_idx
                    )
                    return "".join(top_level), "".join(full_inner), has_trailing_closure
                full_inner.append(ch)
                col += 1
                continue
            if depth >= 1:
                full_inner.append(ch)
                if depth == 1:
                    top_level.append(ch)
            col += 1
        if depth >= 1:
            full_inner.append("\n")
            if depth == 1:
                top_level.append("\n")
    return None


def scan_swift(path: Path) -> list[tuple[str, int, str]]:
    lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
    sanitized = sanitize_swift_lines(lines)
    findings: list[tuple[str, int, str]] = []
    in_body_depth = 0
    in_body = False
    for idx, raw in enumerate(lines):
        lineno = idx + 1
        if "perf-hygiene:ignore" in raw:
            continue
        line = sanitized[idx]
        if not line.strip():
            continue
        if RE_VIEW_BODY.search(line):
            in_body = True
            in_body_depth = line.count("{") - line.count("}")
        elif in_body:
            in_body_depth += line.count("{") - line.count("}")
            if in_body_depth <= 0:
                in_body = False
                in_body_depth = 0
        for m in RE_ANIMATION_START.finditer(line):
            extracted = extract_balanced_animation_call(lines, idx, m.end() - 1)
            if extracted is None:
                continue
            top_level, full_inner, has_trailing_closure = extracted
            if (
                full_inner.strip()
                and not has_trailing_closure
                and not RE_ANIMATION_BOUND_LABEL.search(top_level)
            ):
                findings.append(("UNBOUNDED_ANIMATION_MODIFIER", lineno, raw.strip()[:100]))
        if RE_FOREACH_INDICES.search(line):
            findings.append(("FOREACH_INDICES_DYNAMIC", lineno, raw.strip()[:100]))
        if in_body and RE_TASK_SPAWN.search(line):
            recent = "\n".join(sanitized[max(0, idx - 5) : idx + 1])
            if not RE_ACTION_CONTEXT.search(recent):
                findings.append(("UNSTRUCTURED_TASK_IN_BODY", lineno, raw.strip()[:100]))
        if RE_BLOCKING.search(line):
            findings.append(("MAIN_THREAD_BLOCKING_CALL", lineno, raw.strip()[:100]))
        if RE_NON_PRIVATE_STATE.search(line):
            findings.append(("NON_PRIVATE_VIEW_STATE", lineno, raw.strip()[:100]))
    return findings


def scan_ts(path: Path) -> list[tuple[str, int, str]]:
    lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
    findings: list[tuple[str, int, str]] = []
    for idx, raw in enumerate(lines):
        if "perf-hygiene:ignore" in raw:
            continue
        line = strip_comment(raw)
        if RE_TS_SYNC_SPAWN.search(line):
            findings.append(("SYNC_CHILD_PROCESS_IN_RUNTIME", idx + 1, line.strip()[:100]))
    return findings


def should_scan_swift_rel(rel: str) -> bool:
    return (
        "/.build/" not in rel
        and "Tests/" not in rel
        and not rel.endswith("Tests.swift")
        and "/scripts/" not in rel
    )


def collect_all():
    counts: dict[str, dict[str, int]] = {}
    details: dict[str, list[tuple[str, int, str]]] = {}
    if SWIFT_ROOT.exists():
        for path in sorted(SWIFT_ROOT.rglob("*.swift")):
            rel = path.relative_to(ROOT).as_posix()
            if not should_scan_swift_rel(rel):
                continue
            ff = scan_swift(path)
            if ff:
                by_rule: dict[str, int] = defaultdict(int)
                for r, _, _ in ff:
                    by_rule[r] += 1
                counts[rel] = dict(sorted(by_rule.items()))
                details[rel] = ff
    if TS_ROOT.exists():
        for path in sorted(TS_ROOT.rglob("*.ts")):
            rel = path.relative_to(ROOT).as_posix()
            ff = scan_ts(path)
            if ff:
                by_rule = defaultdict(int)
                for r, _, _ in ff:
                    by_rule[r] += 1
                counts[rel] = dict(sorted(by_rule.items()))
                details[rel] = ff
    return counts, details


def main() -> int:
    parser = argparse.ArgumentParser(description="Leafspan perf & concurrency hygiene ratchet gate")
    parser.add_argument("--update-baseline", action="store_true")
    parser.add_argument("--report", action="store_true")
    args = parser.parse_args()

    counts, details = collect_all()
    totals = {r: 0 for r in RULES}
    for per_file in counts.values():
        for r, n in per_file.items():
            totals[r] = totals.get(r, 0) + n

    if args.update_baseline:
        BASELINE_PATH.write_text(
            json.dumps({"schemaVersion": 1, "policy": "ratchet_only_down", "totals": totals, "files": counts}, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        print(f"Updated {BASELINE_PATH.relative_to(ROOT)} (total findings: {sum(totals.values())})")
        for r in RULES:
            print(f"  {r}: {totals[r]}")
        return 0

    if args.report:
        print(f"Total perf/concurrency findings: {sum(totals.values())} across {len(counts)} files")
        for r in RULES:
            print(f"  {r}: {totals[r]}")
        return 0

    if not BASELINE_PATH.exists():
        print(f"ERROR: Missing baseline {BASELINE_PATH}. Run with --update-baseline first.", file=sys.stderr)
        return 1

    baseline = json.loads(BASELINE_PATH.read_text(encoding="utf-8")).get("files", {})
    regressions = []
    for rel, per_rule in counts.items():
        base_rules = baseline.get(rel, {})
        for rule, cur_n in per_rule.items():
            base_n = int(base_rules.get(rule, 0))
            if cur_n > base_n:
                sample_lines = [str(ln) for r, ln, _ in details[rel] if r == rule][:5]
                regressions.append(f"  REGRESSION {rel} [{rule}]: {cur_n} > baseline {base_n} (lines: {', '.join(sample_lines)})")
    if regressions:
        print("FAIL: Leafspan perf & concurrency regressions detected:", file=sys.stderr)
        for line in regressions:
            print(line, file=sys.stderr)
        return 1

    base_total = sum(sum(v.values()) for v in baseline.values())
    cur_total = sum(totals.values())
    print(f"PASS: Leafspan perf & concurrency ratchet gate ({cur_total}/{base_total} tracked debt)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
