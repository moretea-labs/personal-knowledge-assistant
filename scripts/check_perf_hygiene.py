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
    "CUSTOM_SCROLLER_MISSING_OVERLAY_COMPAT",
    "SCROLL_HITTEST_IN_VISIBLE_OFFSET",
    "SHADOW_ON_CLIPPED_CONTENT_HOST",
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
RE_CUSTOM_SCROLLER_CLASS = re.compile(r"\bclass\s+\w+\s*:\s*NSScroller\b")
RE_OVERLAY_COMPAT_TRUE = re.compile(
    r"\boverride\s+class\s+var\s+isCompatibleWithOverlayScrollers\s*:\s*Bool\s*\{\s*(?:return\s+)?true\s*\}"
)
RE_CHAR_INDEX_FOR_INSERTION = re.compile(r"\bcharacterIndexForInsertion\s*\(")
RE_VISIBLE_RECT_OR_SCROLL_CONTEXT = re.compile(r"\b(?:visibleRect|boundsDidChangeNotification|updateVisiblePosition)\b")
RE_CLIPPED_CONTENT_HOST = re.compile(r"\b(?:DocumentContentInvalidationHost|auxiliaryListPanel)\s*\(")
RE_SHADOW_MODIFIER = re.compile(r"\.shadow\s*\(")
RE_BACKGROUND_BLOCK = re.compile(r"\.background\s*[\(\{]")


def sanitize_swift_lines(lines: list[str]) -> list[str]:
    """Blank out Swift comments (// and nested /* ... */) and string contents with spaces.

    Supports standard ("..."), multiline (\"\"\"...\"\"\"), and extended raw (#"..."#, #\"\"\"...\"\"\"#)
    string literals while preserving exact line count and 1-to-1 column offsets.
    """
    out_lines: list[str] = []
    block_comment_depth = 0
    # Stack frames: ["string", multiline: bool, hashes: int] | ["interp", paren_depth: int]
    stack: list[list] = []

    for raw in lines:
        n = len(raw)
        buf = [" "] * n
        col = 0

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

            if stack and stack[-1][0] == "string":
                _, is_multiline, hashes = stack[-1]
                if ch == "\\" and (
                    hashes == 0 or raw[col + 1 : col + 1 + hashes] == "#" * hashes
                ):
                    after_esc = col + 1 + hashes
                    if after_esc < n and raw[after_esc] == "(":
                        buf[after_esc] = "("
                        stack.append(["interp", 1])
                        col = after_esc + 1
                        continue
                    col = min(n, after_esc + 1)
                    continue
                if is_multiline:
                    if nxt3 == '"""' and (
                        hashes == 0 or raw[col + 3 : col + 3 + hashes] == "#" * hashes
                    ):
                        end_len = 3 + hashes
                        for k in range(end_len):
                            buf[col + k] = raw[col + k]
                        stack.pop()
                        col += end_len
                        continue
                else:
                    if ch == '"' and (
                        hashes == 0 or raw[col + 1 : col + 1 + hashes] == "#" * hashes
                    ):
                        end_len = 1 + hashes
                        for k in range(end_len):
                            buf[col + k] = raw[col + k]
                        stack.pop()
                        col += end_len
                        continue
                col += 1
                continue

            if ch == "/" and nxt == "/":
                break
            if ch == "/" and nxt == "*":
                block_comment_depth += 1
                col += 2
                continue
            if ch == "#":
                h = 0
                while col + h < n and raw[col + h] == "#":
                    h += 1
                if col + h < n and raw[col + h] == '"':
                    if (
                        raw[col + h : col + h + 3] == '"""'
                        and raw[col + h + 3 :].strip() == ""
                    ):
                        stack.append(["string", True, h])
                        for k in range(h + 3):
                            buf[col + k] = raw[col + k]
                        col += h + 3
                        continue
                    stack.append(["string", False, h])
                    for k in range(h + 1):
                        buf[col + k] = raw[col + k]
                    col += h + 1
                    continue
            if nxt3 == '"""' and raw[col + 3 :].strip() == "":
                stack.append(["string", True, 0])
                buf[col] = '"'
                buf[col + 1] = '"'
                buf[col + 2] = '"'
                col += 3
                continue
            if ch == '"':
                stack.append(["string", False, 0])
                buf[col] = '"'
                col += 1
                continue

            if stack and stack[-1][0] == "interp":
                if ch == "(":
                    stack[-1][1] += 1
                elif ch == ")":
                    stack[-1][1] -= 1
                    if stack[-1][1] == 0:
                        stack.pop()

            buf[col] = ch
            col += 1

        while stack and stack[-1][0] == "string" and not stack[-1][1]:
            stack.pop()

        out_lines.append("".join(buf))
    return out_lines


_TS_REGEX_PRECEDING_KEYWORDS = frozenset(
    {
        "return",
        "case",
        "throw",
        "in",
        "of",
        "typeof",
        "void",
        "delete",
        "yield",
        "await",
        "new",
        "else",
        "do",
    }
)


def _find_ts_regex_end(raw: str, start_col: int) -> int | None:
    """Return index of closing `/` for a single-line JS/TS regex literal starting at `start_col`."""
    n = len(raw)
    col = start_col + 1
    in_char_class = False
    while col < n:
        ch = raw[col]
        if ch == "\\":
            col += 2
            continue
        if in_char_class:
            if ch == "]":
                in_char_class = False
            col += 1
            continue
        if ch == "[":
            in_char_class = True
            col += 1
            continue
        if ch == "/":
            return col
        col += 1
    return None


def sanitize_ts_lines(lines: list[str]) -> list[str]:
    """Blank out TypeScript comments (// and /* ... */), regex bodies, and string/template contents.

    Preserves live code inside template interpolations (${...}) as well as exact line count and
    1-to-1 column offsets.
    """
    out_lines: list[str] = []
    in_block_comment = False
    # Stack frames: ["template"] | ["interp", brace_depth: int]
    stack: list[list] = []
    can_start_regex = True

    for raw in lines:
        n = len(raw)
        buf = [" "] * n
        col = 0
        quote = ""
        escape = False

        while col < n:
            ch = raw[col]
            nxt = raw[col + 1] if col + 1 < n else ""

            if in_block_comment:
                if ch == "*" and nxt == "/":
                    in_block_comment = False
                    col += 2
                    continue
                col += 1
                continue

            if quote:
                if escape:
                    escape = False
                    col += 1
                    continue
                if ch == "\\":
                    escape = True
                    col += 1
                    continue
                if ch == quote:
                    quote = ""
                    buf[col] = ch
                    can_start_regex = False
                    col += 1
                    continue
                col += 1
                continue

            if stack and stack[-1][0] == "template":
                if ch == "\\":
                    col = min(n, col + 2)
                    continue
                if ch == "$" and nxt == "{":
                    buf[col + 1] = "{"
                    stack.append(["interp", 1])
                    can_start_regex = True
                    col += 2
                    continue
                if ch == "`":
                    stack.pop()
                    buf[col] = "`"
                    can_start_regex = False
                    col += 1
                    continue
                col += 1
                continue

            if ch == "/" and nxt == "/":
                break
            if ch == "/" and nxt == "*":
                in_block_comment = True
                col += 2
                continue
            if ch == "/" and can_start_regex:
                regex_end = _find_ts_regex_end(raw, col)
                if regex_end is not None:
                    buf[col] = "/"
                    buf[regex_end] = "/"
                    can_start_regex = False
                    col = regex_end + 1
                    continue
            if ch in ('"', "'"):
                quote = ch
                buf[col] = ch
                col += 1
                continue
            if ch == "`":
                stack.append(["template"])
                buf[col] = ch
                col += 1
                continue

            if stack and stack[-1][0] == "interp":
                if ch == "{":
                    stack[-1][1] += 1
                elif ch == "}":
                    stack[-1][1] -= 1
                    if stack[-1][1] == 0:
                        stack.pop()

            if ch.isalpha() or ch in ("_", "$"):
                end = col + 1
                while end < n and (raw[end].isalnum() or raw[end] in ("_", "$")):
                    end += 1
                word = raw[col:end]
                for k in range(col, end):
                    buf[k] = raw[k]
                can_start_regex = word in _TS_REGEX_PRECEDING_KEYWORDS
                col = end
                continue

            if not ch.isspace():
                if ch in ")]" or ch.isdigit():
                    can_start_regex = False
                elif ch in "([{,;: =?!&|^~+-*%<>":
                    can_start_regex = True

            buf[col] = ch
            col += 1

        out_lines.append("".join(buf))
    return out_lines


def _has_trailing_closure_after(
    sanitized_lines: list[str], line_idx: int, after_col: int, end_idx: int
) -> bool:
    """Check whether the next non-whitespace token in sanitized lines after `after_col` is `{`."""
    for idx in range(line_idx, end_idx):
        raw = sanitized_lines[idx]
        col = after_col if idx == line_idx else 0
        n = len(raw)
        while col < n:
            ch = raw[col]
            if not ch.isspace():
                return ch == "{"
            col += 1
    return False


def extract_balanced_animation_call(
    lines: list[str],
    start_idx: int,
    open_paren_col: int,
    max_lines: int = 20,
    *,
    pre_sanitized: bool = False,
) -> tuple[str, str, bool] | None:
    """Extract balanced-paren arguments for `.animation(...)` starting at `open_paren_col`.

    Returns `(top_level_args, full_inner_args, has_trailing_closure)` or `None` if unbalanced.
    """
    end_idx = min(len(lines), start_idx + max_lines)
    window = lines[start_idx:end_idx] if pre_sanitized else sanitize_swift_lines(lines[start_idx:end_idx])
    depth = 0
    top_level: list[str] = []
    full_inner: list[str] = []

    for rel_idx, line in enumerate(window):
        col = open_paren_col if rel_idx == 0 else 0
        n = len(line)
        while col < n:
            ch = line[col]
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
                        window, rel_idx, col + 1, len(window)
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
            extracted = extract_balanced_animation_call(
                sanitized, idx, m.end() - 1, pre_sanitized=True
            )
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
        if RE_CUSTOM_SCROLLER_CLASS.search(line):
            class_body = _extract_brace_block(sanitized, idx)
            if not RE_OVERLAY_COMPAT_TRUE.search(class_body):
                findings.append(("CUSTOM_SCROLLER_MISSING_OVERLAY_COMPAT", lineno, raw.strip()[:100]))
        if RE_CHAR_INDEX_FOR_INSERTION.search(line):
            window = "\n".join(sanitized[max(0, idx - 18) : min(len(sanitized), idx + 4)])
            if RE_VISIBLE_RECT_OR_SCROLL_CONTEXT.search(window):
                findings.append(("SCROLL_HITTEST_IN_VISIBLE_OFFSET", lineno, raw.strip()[:100]))
        if RE_SHADOW_MODIFIER.search(line):
            prev_lines = sanitized[max(0, idx - 28) : idx]
            prev_window = "\n".join(prev_lines)
            if RE_CLIPPED_CONTENT_HOST.search(prev_window) and ".clipShape(" in prev_window:
                # Allow .shadow(...) inside a static .background { RoundedRectangle(...).fill(...).shadow(...) }
                recent_bg = "\n".join(sanitized[max(0, idx - 12) : idx])
                if not RE_BACKGROUND_BLOCK.search(recent_bg):
                    findings.append(("SHADOW_ON_CLIPPED_CONTENT_HOST", lineno, raw.strip()[:100]))
    return findings


def _extract_brace_block(sanitized_lines: list[str], start_idx: int, max_lines: int = 120) -> str:
    depth = 0
    seen_open = False
    collected: list[str] = []
    end_idx = min(len(sanitized_lines), start_idx + max_lines)
    for idx in range(start_idx, end_idx):
        line = sanitized_lines[idx]
        collected.append(line)
        for ch in line:
            if ch == "{":
                depth += 1
                seen_open = True
            elif ch == "}":
                depth -= 1
                if seen_open and depth <= 0:
                    return "\n".join(collected)
    return "\n".join(collected)


def scan_ts(path: Path) -> list[tuple[str, int, str]]:
    lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
    sanitized = sanitize_ts_lines(lines)
    findings: list[tuple[str, int, str]] = []
    for idx, raw in enumerate(lines):
        if "perf-hygiene:ignore" in raw:
            continue
        line = sanitized[idx]
        if RE_TS_SYNC_SPAWN.search(line):
            findings.append(("SYNC_CHILD_PROCESS_IN_RUNTIME", idx + 1, raw.strip()[:100]))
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
