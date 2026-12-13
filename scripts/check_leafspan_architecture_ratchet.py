#!/usr/bin/env python3
"""Parser-aware architecture baseline & anti-corruption ratchet for Leafspan (ARCH-01).

Enforces structural debt ceilings across Swift (LeafspanShared, PKSNotes, LeafspanIPad)
and Rust (native/pks-core):
1. File code-line limits (View files vs. ordinary source files).
2. Logical type aggregation across `struct`/`class`/`enum`/`actor` AND all `extension`
   declarations across the entire module (prevents extension-splitting evasion).
3. Method/function body size and cyclomatic complexity.
4. Module boundary import rules (e.g., LeafspanShared must remain UI-framework-free).
5. Ratchet enforcement:
   - New violations not in `docs/LEAFSPAN-ARCH-BASELINE.json` FAIL.
   - Legacy violations exceeding their recorded baseline ceiling FAIL.
   - Shrinking debt PASSES (and can be locked down with `--update-baseline`).
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Any

ROOT_DIR = Path(__file__).resolve().parents[1]
DEFAULT_BASELINE = ROOT_DIR / "docs/LEAFSPAN-ARCH-BASELINE.json"

MODULES: tuple[tuple[str, str, str], ...] = (
    ("LeafspanShared", "integrations/leafspan-shared/Sources/LeafspanShared", "swift"),
    ("PKSNotes", "integrations/pks-notes-macos/Sources/PKSNotes", "swift"),
    ("LeafspanIPad", "integrations/pks-notes-ipad/Sources", "swift"),
    ("pks-core", "native/pks-core/src", "rust"),
)

DEFAULT_LIMITS: dict[str, dict[str, int]] = {
    "view_file_loc": {"warn": 400, "hard": 800},
    "source_file_loc": {"warn": 500, "hard": 1000},
    "logical_type_loc": {"warn": 400, "hard": 800},
    "method_loc": {"warn": 50, "hard": 100},
    "method_complexity": {"warn": 15, "hard": 30},
}

FORBIDDEN_IMPORTS: dict[str, tuple[str, ...]] = {
    "LeafspanShared": ("AppKit", "UIKit", "PKSNotes", "LeafspanIPad"),
}

SWIFT_VIEW_CONFORMANCE_RE = re.compile(
    r"\b(?:struct|class)\s+[A-Za-z_][A-Za-z0-9_]*[^\{\n]*:\s*[^\{\n]*\b"
    r"(?:View|NSViewRepresentable|UIViewRepresentable|UIViewControllerRepresentable)\b"
)

SWIFT_TYPE_RE = re.compile(
    r"^\s*(?:@[A-Za-z_][A-Za-z0-9_]*(?:\([^)]*\))?\s*)*"
    r"(?:(?:public|internal|private|fileprivate|open|final|indirect|nonisolated)\s+)*"
    r"(struct|class|enum|actor|extension)\s+([A-Za-z_][A-Za-z0-9_.]*)"
)

SWIFT_FUNC_RE = re.compile(
    r"^\s*(?:@[A-Za-z_][A-Za-z0-9_]*(?:\([^)]*\))?\s*)*"
    r"(?:(?:public|internal|private|fileprivate|open|static|class|mutating|nonmutating|"
    r"override|final|convenience|required|nonisolated|async)\s+)*"
    r"(?:func\s+([A-Za-z_`][A-Za-z0-9_`]*)|\b(init)\s*[?!]?)\s*(?:<[^>]*>)?\s*\("
)

RUST_TYPE_RE = re.compile(
    r"^\s*(?:pub(?:\([^)]*\))?\s+)?(?:(struct|enum|trait)\s+([A-Za-z_][A-Za-z0-9_]*)|"
    r"(impl)(?:<[^>]*>)?\s+(?:[A-Za-z0-9_:<>]+\s+for\s+)?([A-Za-z_][A-Za-z0-9_]*))"
)

RUST_FN_RE = re.compile(
    r"^\s*(?:pub(?:\([^)]*\))?\s+)?(?:async\s+)?(?:unsafe\s+)?(?:extern\s+\"[^\"]*\"\s+)?"
    r"fn\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?:<[^>]*>)?\s*\("
)

SWIFT_IMPORT_RE = re.compile(r"^\s*(?:@testable\s+)?import\s+(?:(?:struct|class|enum|func|var|let|typealias)\s+)?([A-Za-z_][A-Za-z0-9_]*)")

COMPLEXITY_TOKEN_RE = re.compile(
    r"\b(?:if|guard|for|while|case|catch|match)\b|&&|\|\||\?\?"
)


@dataclass
class SpanRecord:
    kind: str
    name: str
    start_line: int
    end_line: int
    code_lines: int
    complexity: int = 1


def strip_comments_and_strings(text: str, lang: str) -> list[str]:
    """Return per-line sanitized code (strings & comments replaced by spaces), preserving line count."""
    n = len(text)
    i = 0
    out: list[str] = []
    block_depth = 0
    in_line_comment = False
    in_string = False
    in_multiline_string = False
    raw_hashes = 0

    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""

        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
                out.append("\n")
            else:
                out.append(" ")
            i += 1
            continue

        if block_depth > 0:
            if ch == "/" and nxt == "*":
                block_depth += 1
                out.append("  ")
                i += 2
                continue
            if ch == "*" and nxt == "/":
                block_depth -= 1
                out.append("  ")
                i += 2
                continue
            out.append("\n" if ch == "\n" else " ")
            i += 1
            continue

        if in_multiline_string:
            if text[i : i + 3] == '"""':
                end_pos = i + 3
                if raw_hashes > 0 and text[end_pos : end_pos + raw_hashes] == "#" * raw_hashes:
                    out.append(" " * (3 + raw_hashes))
                    i = end_pos + raw_hashes
                    in_multiline_string = False
                    raw_hashes = 0
                    continue
                if raw_hashes == 0:
                    out.append("   ")
                    i += 3
                    in_multiline_string = False
                    continue
            out.append("\n" if ch == "\n" else " ")
            i += 1
            continue

        if in_string:
            if ch == "\\" and i + 1 < n:
                out.append(" " if text[i + 1] != "\n" else "\n")
                out.append(" ")
                i += 2
                continue
            if ch == '"':
                if raw_hashes == 0:
                    in_string = False
                    out.append(" ")
                    i += 1
                    continue
                if text[i + 1 : i + 1 + raw_hashes] == "#" * raw_hashes:
                    in_string = False
                    out.append(" " * (1 + raw_hashes))
                    i += 1 + raw_hashes
                    raw_hashes = 0
                    continue
            out.append("\n" if ch == "\n" else " ")
            i += 1
            continue

        # Normal code state
        if ch == "/" and nxt == "/":
            in_line_comment = True
            out.append("  ")
            i += 2
            continue
        if ch == "/" and nxt == "*":
            block_depth = 1
            out.append("  ")
            i += 2
            continue

        # Swift raw strings #"..."# or #"""..."""#
        if lang == "swift" and ch == "#":
            h = 0
            while i + h < n and text[i + h] == "#":
                h += 1
            if i + h < n and text[i + h] == '"':
                if text[i + h : i + h + 3] == '"""':
                    in_multiline_string = True
                    raw_hashes = h
                    out.append(" " * (h + 3))
                    i += h + 3
                    continue
                in_string = True
                raw_hashes = h
                out.append(" " * (h + 1))
                i += h + 1
                continue

        # Rust raw strings r#"..."#
        if lang == "rust" and ch == "r":
            j = i + 1
            while j < n and text[j] == "#":
                j += 1
            if j < n and text[j] == '"':
                raw_hashes = j - (i + 1)
                in_string = True
                out.append(" " * (j - i + 1))
                i = j + 1
                continue

        if lang == "swift" and text[i : i + 3] == '"""':
            in_multiline_string = True
            raw_hashes = 0
            out.append("   ")
            i += 3
            continue

        if ch == '"':
            in_string = True
            raw_hashes = 0
            out.append(" ")
            i += 1
            continue

        out.append(ch)
        i += 1

    return "".join(out).split("\n")


def analyze_file(path: Path, rel_path: str, module: str, lang: str) -> dict[str, Any]:
    raw_text = path.read_text(encoding="utf-8", errors="replace")
    clean_lines = strip_comments_and_strings(raw_text, lang)
    total_lines = len(clean_lines)
    code_lines = sum(1 for ln in clean_lines if ln.strip())

    is_view = False
    imports: list[str] = []
    if lang == "swift":
        joined_clean = "\n".join(clean_lines)
        is_view = bool(SWIFT_VIEW_CONFORMANCE_RE.search(joined_clean))
        for ln in clean_lines:
            m_imp = SWIFT_IMPORT_RE.match(ln)
            if m_imp:
                imports.append(m_imp.group(1))

    # Track brace-delimited declarations (types + extensions + functions)
    type_re = SWIFT_TYPE_RE if lang == "swift" else RUST_TYPE_RE
    func_re = SWIFT_FUNC_RE if lang == "swift" else RUST_FN_RE

    brace_depth = 0
    # Pending declaration waiting for its opening '{'
    pending_decl: tuple[str, str, int, int] | None = None  # (category, name, start_line, start_depth)
    # Active stack entries: (category, name, start_line, target_close_depth)
    active_stack: list[tuple[str, str, int, int]] = []
    type_spans: list[SpanRecord] = []
    method_spans: list[SpanRecord] = []
    type_name_stack: list[str] = []

    for idx, line in enumerate(clean_lines, start=1):
        stripped = line.strip()

        if pending_decl is None and stripped:
            m_type = type_re.match(line)
            if m_type:
                if lang == "swift":
                    kind, name = m_type.group(1), m_type.group(2)
                else:
                    kind = m_type.group(1) or m_type.group(3)
                    name = m_type.group(2) or m_type.group(4)
                pending_decl = (f"type:{kind}", name, idx, brace_depth)
            else:
                m_fn = func_re.match(line)
                if m_fn:
                    fn_name = m_fn.group(1) or (m_fn.group(2) if lang == "swift" else "fn")
                    owner = ".".join(type_name_stack) if type_name_stack else "<top>"
                    pending_decl = ("func", f"{owner}.{fn_name}", idx, brace_depth)

        opens = line.count("{")
        closes = line.count("}")

        # Cancel pending declaration if terminated by ';' before '{' (e.g., protocol/trait signature)
        if pending_decl is not None and opens == 0 and ";" in line:
            pending_decl = None

        if pending_decl is not None and opens > 0:
            cat, name, start_line, start_depth = pending_decl
            active_stack.append((cat, name, start_line, start_depth))
            if cat.startswith("type:"):
                type_name_stack.append(name)
            pending_decl = None

        brace_depth += opens - closes
        if brace_depth < 0:
            brace_depth = 0

        while active_stack and brace_depth <= active_stack[-1][3]:
            cat, name, start_line, _ = active_stack.pop()
            span_lines = clean_lines[start_line - 1 : idx]
            span_code = sum(1 for s in span_lines if s.strip())
            if cat.startswith("type:"):
                if type_name_stack:
                    type_name_stack.pop()
                type_spans.append(
                    SpanRecord(
                        kind=cat.split(":", 1)[1],
                        name=name,
                        start_line=start_line,
                        end_line=idx,
                        code_lines=span_code,
                    )
                )
            else:
                complexity = 1 + sum(len(COMPLEXITY_TOKEN_RE.findall(s)) for s in span_lines)
                method_spans.append(
                    SpanRecord(
                        kind="func",
                        name=name,
                        start_line=start_line,
                        end_line=idx,
                        code_lines=span_code,
                        complexity=complexity,
                    )
                )

    return {
        "module": module,
        "path": rel_path,
        "lang": lang,
        "is_view": is_view,
        "total_lines": total_lines,
        "code_lines": code_lines,
        "imports": sorted(set(imports)),
        "type_spans": type_spans,
        "method_spans": method_spans,
    }


def scan_repository(repo_root: Path, limits: dict[str, dict[str, int]] | None = None) -> dict[str, Any]:
    active_limits = limits or DEFAULT_LIMITS
    file_violations: dict[str, dict[str, Any]] = {}
    type_totals: dict[str, dict[str, Any]] = {}
    method_violations: dict[str, dict[str, Any]] = {}
    import_violations: list[dict[str, Any]] = []
    module_summary: dict[str, dict[str, int]] = {}

    # Aggregate logical types per (module, base_type_name) across ALL files & extensions
    logical_type_acc: dict[str, dict[str, Any]] = defaultdict(
        lambda: {"module": "", "type": "", "code_lines": 0, "files": set(), "declarations": 0, "extensions": 0}
    )

    for module, rel_dir, lang in MODULES:
        target_dir = repo_root / rel_dir
        ext = "*.swift" if lang == "swift" else "*.rs"
        mod_files = 0
        mod_code = 0
        if not target_dir.is_dir():
            continue

        for src_file in sorted(target_dir.rglob(ext)):
            rel_path = src_file.relative_to(repo_root).as_posix()
            info = analyze_file(src_file, rel_path, module, lang)
            mod_files += 1
            mod_code += info["code_lines"]

            # 1. File size hard limit
            limit_key = "view_file_loc" if info["is_view"] else "source_file_loc"
            hard_limit = active_limits[limit_key]["hard"]
            if info["code_lines"] > hard_limit:
                file_violations[rel_path] = {
                    "module": module,
                    "kind": "view" if info["is_view"] else "source",
                    "code_lines": info["code_lines"],
                    "limit": hard_limit,
                }

            # 2. Forbidden module imports
            forbidden = set(FORBIDDEN_IMPORTS.get(module, ()))
            for imp in info["imports"]:
                if imp in forbidden:
                    import_violations.append({"module": module, "path": rel_path, "import": imp})

            # 3. Logical type aggregation (struct/class/enum/actor + extension)
            for span in info["type_spans"]:
                base_name = span.name.split(".")[-1]
                key = f"{module}::{base_name}"
                acc = logical_type_acc[key]
                acc["module"] = module
                acc["type"] = base_name
                acc["code_lines"] += span.code_lines
                acc["files"].add(rel_path)
                if span.kind in ("extension", "impl"):
                    acc["extensions"] += 1
                else:
                    acc["declarations"] += 1

            # 4. Method size & complexity hard limits
            m_loc_hard = active_limits["method_loc"]["hard"]
            m_cc_hard = active_limits["method_complexity"]["hard"]
            seen_method_counts: dict[str, int] = defaultdict(int)
            for span in info["method_spans"]:
                if span.code_lines > m_loc_hard or span.complexity > m_cc_hard:
                    seen_method_counts[span.name] += 1
                    suffix = f"#{seen_method_counts[span.name]}" if seen_method_counts[span.name] > 1 else ""
                    m_key = f"{rel_path}::{span.name}{suffix}"
                    method_violations[m_key] = {
                        "module": module,
                        "path": rel_path,
                        "method": span.name,
                        "code_lines": span.code_lines,
                        "complexity": span.complexity,
                    }

        module_summary[module] = {"files": mod_files, "code_lines": mod_code}

    type_hard = active_limits["logical_type_loc"]["hard"]
    for key, acc in sorted(logical_type_acc.items()):
        if acc["code_lines"] > type_hard:
            type_totals[key] = {
                "module": acc["module"],
                "type": acc["type"],
                "code_lines": acc["code_lines"],
                "files": sorted(acc["files"]),
                "declarations": acc["declarations"],
                "extensions": acc["extensions"],
            }

    return {
        "limits": active_limits,
        "module_summary": module_summary,
        "file_violations": dict(sorted(file_violations.items())),
        "type_violations": dict(sorted(type_totals.items())),
        "method_violations": dict(sorted(method_violations.items())),
        "import_violations": sorted(import_violations, key=lambda x: (x["module"], x["path"], x["import"])),
    }


def evaluate_ratchet(scan: dict[str, Any], baseline: dict[str, Any]) -> tuple[bool, list[str], dict[str, int]]:
    errors: list[str] = []
    exceptions = {e.get("key") for e in baseline.get("exceptions", []) if isinstance(e, dict)}
    shrink_count = 0

    # Forbidden imports are always hard failures (unless explicitly exempted)
    for iv in scan["import_violations"]:
        key = f"import::{iv['path']}::{iv['import']}"
        if key not in exceptions:
            errors.append(f"[IMPORT] Forbidden import '{iv['import']}' in {iv['path']} (module {iv['module']})")

    # File violations ratchet
    base_files = baseline.get("file_violations", {})
    for path, cur in scan["file_violations"].items():
        if f"file::{path}" in exceptions:
            continue
        if path not in base_files:
            errors.append(
                f"[FILE NEW] {path} ({cur['kind']}) has {cur['code_lines']} code lines > hard limit {cur['limit']}"
            )
        else:
            prev = base_files[path]["code_lines"]
            if cur["code_lines"] > prev:
                errors.append(
                    f"[FILE REGRESSED] {path} grew from {prev} -> {cur['code_lines']} code lines"
                )
            elif cur["code_lines"] < prev:
                shrink_count += 1
    shrink_count += sum(1 for p in base_files if p not in scan["file_violations"])

    # Logical type violations ratchet (anti-extension-evasion)
    base_types = baseline.get("type_violations", {})
    for t_key, cur in scan["type_violations"].items():
        if f"type::{t_key}" in exceptions:
            continue
        if t_key not in base_types:
            errors.append(
                f"[TYPE NEW] {t_key} has {cur['code_lines']} aggregated code lines across {len(cur['files'])} file(s)"
            )
        else:
            prev = base_types[t_key]["code_lines"]
            if cur["code_lines"] > prev:
                errors.append(
                    f"[TYPE REGRESSED] {t_key} grew from {prev} -> {cur['code_lines']} aggregated code lines"
                )
            elif cur["code_lines"] < prev:
                shrink_count += 1
    shrink_count += sum(1 for t in base_types if t not in scan["type_violations"])

    # Method size & complexity ratchet
    base_methods = baseline.get("method_violations", {})
    for m_key, cur in scan["method_violations"].items():
        if f"method::{m_key}" in exceptions:
            continue
        if m_key not in base_methods:
            errors.append(
                f"[METHOD NEW] {m_key} ({cur['code_lines']} LOC, complexity {cur['complexity']})"
            )
        else:
            prev_loc = base_methods[m_key]["code_lines"]
            prev_cc = base_methods[m_key]["complexity"]
            if cur["code_lines"] > prev_loc:
                errors.append(
                    f"[METHOD LOC REGRESSED] {m_key} grew from {prev_loc} -> {cur['code_lines']} LOC"
                )
            if cur["complexity"] > prev_cc:
                errors.append(
                    f"[METHOD COMPLEXITY REGRESSED] {m_key} grew from {prev_cc} -> {cur['complexity']}"
                )
            if cur["code_lines"] < prev_loc or cur["complexity"] < prev_cc:
                shrink_count += 1
    shrink_count += sum(1 for m in base_methods if m not in scan["method_violations"])

    stats = {
        "file_violations": len(scan["file_violations"]),
        "type_violations": len(scan["type_violations"]),
        "method_violations": len(scan["method_violations"]),
        "import_violations": len(scan["import_violations"]),
        "debt_improvements": shrink_count,
    }
    return len(errors) == 0, errors, stats


def git_head_revision(repo_root: Path) -> str:
    try:
        out = subprocess.check_output(
            ["git", "rev-parse", "HEAD"], cwd=repo_root, stderr=subprocess.DEVNULL, text=True
        ).strip()
        return out
    except Exception:
        return "unknown"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Leafspan parser-aware architecture ratchet (ARCH-01)")
    parser.add_argument("--repo-root", type=Path, default=ROOT_DIR)
    parser.add_argument("--baseline", type=Path, default=None)
    parser.add_argument("--update-baseline", action="store_true", help="Write current scan as baseline JSON")
    parser.add_argument("--json", action="store_true", help="Print machine-readable JSON summary")
    args = parser.parse_args(argv)

    repo_root = args.repo_root.resolve()
    baseline_path = (args.baseline or (repo_root / "docs/LEAFSPAN-ARCH-BASELINE.json")).resolve()

    if args.update_baseline:
        existing_exceptions: list[dict[str, Any]] = []
        if baseline_path.is_file():
            try:
                existing_exceptions = json.loads(baseline_path.read_text(encoding="utf-8")).get("exceptions", [])
            except Exception:
                existing_exceptions = []
        scan = scan_repository(repo_root)
        payload = {
            "schema_version": 1,
            "git_revision": git_head_revision(repo_root),
            "exceptions": existing_exceptions,
            **scan,
        }
        baseline_path.parent.mkdir(parents=True, exist_ok=True)
        baseline_path.write_text(json.dumps(payload, indent=2, sort_keys=False) + "\n", encoding="utf-8")
        print(
            f"[arch-ratchet] UPDATED baseline {baseline_path.relative_to(repo_root)} @ {payload['git_revision'][:12]}: "
            f"{len(scan['file_violations'])} files, {len(scan['type_violations'])} logical types, "
            f"{len(scan['method_violations'])} methods, {len(scan['import_violations'])} import violations."
        )
        return 0

    if not baseline_path.is_file():
        print(f"[arch-ratchet] FAIL: Missing baseline file {baseline_path}", file=sys.stderr)
        return 1

    baseline = json.loads(baseline_path.read_text(encoding="utf-8"))
    scan = scan_repository(repo_root, limits=baseline.get("limits", DEFAULT_LIMITS))
    passed, errors, stats = evaluate_ratchet(scan, baseline)

    if args.json:
        print(json.dumps({"passed": passed, "stats": stats, "errors": errors}, indent=2))
    elif passed:
        print(
            f"[arch-ratchet] PASS: {stats['file_violations']} legacy files, "
            f"{stats['type_violations']} legacy logical types, "
            f"{stats['method_violations']} legacy methods, "
            f"0 new violations ({stats['debt_improvements']} improvements vs baseline)."
        )
    else:
        print(f"[arch-ratchet] FAIL: {len(errors)} architecture ratchet violation(s):", file=sys.stderr)
        for err in errors[:50]:
            print(f"  - {err}", file=sys.stderr)
        if len(errors) > 50:
            print(f"  ... and {len(errors) - 50} more.", file=sys.stderr)

    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
