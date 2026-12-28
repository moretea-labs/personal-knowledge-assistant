#!/usr/bin/env python3
"""Unattended nightly full-regression orchestrator for Leafspan (macOS + iPad + Shared).

Modeled after Avela's nightly regression runner:
- Supports running on a clean detached HEAD worktree (`--source-mode clean-head`, default
  for overnight unattended runs) or on the current working tree (`--source-mode current`).
- Routes Xcode / SwiftPM builds and tests through Forge's `resource_coordinator.py` when
  present so heavy macOS/Simulator builds never contend with daytime/agent tasks.
- Runs static governance (loop-contract, localization, app-icon, xcodegen), shared kernel,
  macOS full tests, macOS interaction-loop smoke (`macos-ui-smoke`), iPad unit + perf
  (`LeafspanIPadTests`), iPad closed-loop UI (`LeafspanIPadUITests`), and performance
  budget verification (`perf-benchmarks`) inside an ephemeral cloned iPad Simulator.
- Enforces PID lock, free disk guard, retains the latest N runs, and emits `summary.json`,
  `report.md`, and an optional macOS morning notification.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ROOT_DIR = Path(__file__).resolve().parents[1]
DEFAULT_RESOURCE_COORDINATOR = Path.home() / "DevProjects/forge-supervisor/resource_coordinator.py"
DEFAULT_OUTPUT_ROOT = ROOT_DIR / ".forge/leafspan/nightly-regression"
DEFAULT_IPAD_SIM_NAME = "Leafspan iPad Preview"

ALL_STAGES = (
    "static-governance",
    "shared-kernel",
    "macos-tests",
    "macos-ui-smoke",
    "ipad-unit-tests",
    "ipad-ui-tests",
    "perf-benchmarks",
)

# Standalone targeted stages callable explicitly via --stages without duplicating work in `all`.
OPTIONAL_STAGES = (
    "ipad-ui-overlap",
)

VALID_STAGES = ALL_STAGES + OPTIONAL_STAGES

IPAD_STAGES = (
    "ipad-unit-tests",
    "ipad-ui-tests",
    "ipad-ui-overlap",
)

MACOS_UI_SMOKE_FILTER = (
    "WorkspaceChromeTests|DocumentJourneyTests|PDFCitationDropFlowTests|"
    "PDFSourceAnchorControllerTests|PDFOutlineAccessibilityTests|"
    "MindMapDragTargetSafetyTests|MindMapFunctionalShortcutsTests|"
    "SecondaryPaneLinkNavigationTests|VaultSwitchDirtyNoteSafetyTests|"
    "RelationshipGraphJourneyTests|LeafnoteExportTests"
)

XCTEST_SUMMARY_RE = re.compile(
    r"Executed\s+(\d+)\s+tests?,\s+with\s+(?:(\d+)\s+tests?\s+skipped\s+and\s+)?(\d+)\s+failures?"
)
XCODEBUILD_SUMMARY_RE = re.compile(
    r"Executed\s+(\d+)\s+tests?,\s+with\s+(\d+)\s+failures?"
)
LEAFSPAN_PERF_RE = re.compile(
    r"\[LeafspanPerf\]\s+metric=([A-Za-z0-9_.-]+)\s+ms=([0-9]+(?:\.[0-9]+)?)\s+budget_ms=([0-9]+(?:\.[0-9]+)?)"
)
MINDMAP_PERF_P95_RE = re.compile(
    r"\[MindMapPerf\][^\n]*?culling\s+(?:P50\s+[0-9.]+\s+ms\s+/\s+)?P95\s+([0-9]+(?:\.[0-9]+)?)\s+ms"
)


@dataclass
class StepRecord:
    name: str
    status: str  # passed | failed | skipped
    duration_sec: float
    exit_code: int = 0
    executed_count: int | None = None
    skipped_count: int | None = None
    failed_count: int | None = None
    log_path: str | None = None
    result_bundle: str | None = None
    error: str | None = None
    details: dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        out: dict[str, Any] = {
            "name": self.name,
            "status": self.status,
            "duration_sec": round(self.duration_sec, 2),
            "exit_code": self.exit_code,
        }
        if self.executed_count is not None:
            out["executed_count"] = self.executed_count
        if self.skipped_count:
            out["skipped_count"] = self.skipped_count
        if self.failed_count:
            out["failed_count"] = self.failed_count
        if self.log_path:
            out["log_path"] = self.log_path
        if self.result_bundle:
            out["result_bundle"] = self.result_bundle
        if self.error:
            out["error"] = self.error
        if self.details:
            out["details"] = self.details
        return out


def parse_stages(raw: str) -> list[str]:
    if not raw or raw.strip().lower() == "all":
        return list(ALL_STAGES)
    chosen = [item.strip() for item in raw.split(",") if item.strip()]
    if not chosen:
        raise ValueError("stages must not be empty")
    unknown = [s for s in chosen if s not in VALID_STAGES]
    if unknown:
        raise ValueError(f"unknown stage(s): {', '.join(unknown)}; valid: {', '.join(VALID_STAGES)}")
    seen: set[str] = set()
    ordered: list[str] = []
    for s in chosen:
        if s not in seen:
            seen.add(s)
            ordered.append(s)
    return ordered


def is_xcresult_complete(bundle_path: Path) -> bool:
    return bundle_path.is_dir() and (bundle_path / "Info.plist").is_file()


def parse_xctest_counts(log_text: str) -> tuple[int | None, int | None, int | None]:
    """Extract (executed, skipped, failed) from the final `All tests` or `Test Suite` summary."""
    matches = XCTEST_SUMMARY_RE.findall(log_text)
    if matches:
        executed_s, skipped_s, failed_s = matches[-1]
        return int(executed_s), int(skipped_s or 0), int(failed_s)
    matches_xc = XCODEBUILD_SUMMARY_RE.findall(log_text)
    if matches_xc:
        executed_s, failed_s = matches_xc[-1]
        return int(executed_s), 0, int(failed_s)
    return None, None, None


def parse_perf_metrics_from_logs(
    log_texts: list[str],
    contract_budgets: dict[str, float],
) -> list[dict[str, Any]]:
    measured: dict[str, tuple[float, float]] = {}
    mindmap_p95_samples: list[float] = []
    for text in log_texts:
        for metric_name, ms_s, budget_s in LEAFSPAN_PERF_RE.findall(text):
            ms_val = float(ms_s)
            budget_val = contract_budgets.get(metric_name, float(budget_s))
            prev = measured.get(metric_name)
            if prev is None or ms_val > prev[0]:
                measured[metric_name] = (ms_val, budget_val)
        for p95_s in MINDMAP_PERF_P95_RE.findall(text):
            mindmap_p95_samples.append(float(p95_s))

    if mindmap_p95_samples:
        worst_p95 = max(mindmap_p95_samples)
        budget_val = contract_budgets.get("mindmap_culling_p95", 5.0)
        measured["mindmap_culling_p95"] = (worst_p95, budget_val)

    results: list[dict[str, Any]] = []
    for metric_name in sorted(measured):
        ms_val, budget_val = measured[metric_name]
        results.append({
            "metric": metric_name,
            "measured_ms": round(ms_val, 3),
            "budget_ms": round(budget_val, 3),
            "status": "passed" if ms_val <= budget_val else "failed",
        })
    return results


def load_contract_perf_budgets(work_dir: Path) -> dict[str, float]:
    contract_path = work_dir / "docs/LEAFSPAN-LOOP-CONTRACT.json"
    if not contract_path.is_file():
        return {}
    data = json.loads(contract_path.read_text(encoding="utf-8"))
    budgets: dict[str, float] = {}
    for loop in data.get("loops", []):
        for key, value in (loop.get("perf_budget_ms") or {}).items():
            budgets[str(key)] = float(value)
    return budgets


def load_contract_perf_budgets_by_platform(work_dir: Path) -> dict[str, dict[str, float]]:
    contract_path = work_dir / "docs/LEAFSPAN-LOOP-CONTRACT.json"
    if not contract_path.is_file():
        return {}
    data = json.loads(contract_path.read_text(encoding="utf-8"))
    by_platform: dict[str, dict[str, float]] = {}
    for loop in data.get("loops", []):
        platform = str(loop.get("platform") or "")
        for key, value in (loop.get("perf_budget_ms") or {}).items():
            by_platform.setdefault(platform, {})[str(key)] = float(value)
    return by_platform


def prune_old_runs(output_root: Path, retain: int) -> list[str]:
    if retain <= 0 or not output_root.exists():
        return []
    run_dirs = sorted(
        [
            p for p in output_root.iterdir()
            if p.is_dir() and len(p.name) == 15 and p.name[8] == "-" and p.name[:8].isdigit()
        ],
        key=lambda p: p.name,
        reverse=True,
    )
    removed: list[str] = []
    for stale in run_dirs[retain:]:
        shutil.rmtree(stale, ignore_errors=True)
        removed.append(stale.name)
    return removed


def render_markdown_report(summary: dict[str, Any]) -> str:
    verdict = summary.get("verdict", "UNKNOWN")
    icon = "PASS" if verdict == "PASSED" else "FAIL"
    sim = summary.get("primary_simulator") or {}
    lines = [
        f"# Leafspan Nightly Full Regression Report ({icon})",
        "",
        f"- **Run ID**: `{summary.get('run_id', '')}`",
        f"- **Started (UTC)**: `{summary.get('started_at', '')}`",
        f"- **Duration**: `{summary.get('duration_sec', 0)}s`",
        f"- **Branch / Tested SHA**: `{summary.get('branch', '')}` @ `{summary.get('tested_sha', '')[:12]}` (`{summary.get('source_mode', '')}`)",
        f"- **Main Checkout Dirty Files**: `{summary.get('main_checkout_dirty_count', 0)}`",
        f"- **iPad Simulator**: `{sim.get('name', 'n/a')}` (`{sim.get('udid', 'n/a')}`)",
        f"- **Overall Verdict**: **{verdict}**",
        "",
        "## Stage Summary",
        "",
        "| Stage | Status | Duration (s) | Executed | Notes |",
        "|---|---|---:|---:|---|",
    ]
    for stage in summary.get("stages", []):
        exec_str = str(stage["executed_count"]) if stage.get("executed_count") is not None else "-"
        note = stage.get("error") or ""
        if not note and stage.get("name") == "macos-ui-smoke":
            note = "headless XCTest smoke (no real macOS GUI)"
        if not note and stage.get("skipped_count"):
            note = f"{stage['skipped_count']} skipped"
        if not note and stage.get("details", {}).get("failed_items"):
            note = f"failed: {', '.join(stage['details']['failed_items'][:3])}"
        lines.append(
            f"| `{stage['name']}` | **{stage['status'].upper()}** | {stage['duration_sec']} | {exec_str} | {note} |"
        )

    lines.extend([
        "",
        "## Uncovered (Requires Real GUI / Visual Smoke)",
        "",
        "- macOS `Leafspan.app` window rendering & `WKWebView` Mermaid framing / drag / zoom.",
        "- Cross-mode visual parity (Read Preview vs Live Editor link styling & hover tooltips).",
        "- Scroll smoothness during progressive rich-block hydration.",
        "- Checklist: `docs/LEAFSPAN-VISUAL-SMOKE-CHECKLIST.md` (`06-富媒体排版展示厅.md`, `09-源码索引与自检题.md`).",
    ])

    perf_metrics: list[dict[str, Any]] = []
    for stage in summary.get("stages", []):
        if stage.get("name") == "perf-benchmarks":
            perf_metrics.extend(stage.get("details", {}).get("metrics", []))
    if perf_metrics:
        lines.extend([
            "",
            "## Performance Benchmarks",
            "",
            "| Metric | Measured (ms) | Budget (ms) | Status |",
            "|---|---:|---:|---|",
        ])
        for item in perf_metrics:
            measured_str = f"{item['measured_ms']:.3f}" if item.get("measured_ms") is not None else "n/a"
            lines.append(
                f"| `{item['metric']}` | {measured_str} | {item['budget_ms']:.3f} | **{item['status'].upper()}** |"
            )

    failed_steps = []
    for stage in summary.get("stages", []):
        if stage["status"] != "passed":
            failed_steps.append((stage["name"], stage.get("error") or f"exit={stage.get('exit_code')}", stage.get("log_path")))
        for sub in stage.get("details", {}).get("substeps", []):
            if sub.get("status") != "passed":
                failed_steps.append((f"{stage['name']}/{sub['name']}", sub.get("error") or f"exit={sub.get('exit_code')}", sub.get("log_path")))

    if failed_steps:
        lines.extend(["", "## Failures", ""])
        for name, err, log_path in failed_steps:
            log_part = f" (log: `{log_path}`)" if log_path else ""
            lines.append(f"- `{name}`: {err}{log_part}")

    lines.append("")
    return "\n".join(lines)


def run_capture(cmd: list[str], cwd: Path, env: dict[str, str] | None = None, timeout: int | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, cwd=str(cwd), env=env, text=True, capture_output=True, timeout=timeout)


def run_logged(
    cmd: list[str],
    cwd: Path,
    log_path: Path,
    env: dict[str, str] | None = None,
    timeout: int | None = None,
) -> tuple[int, float, bool]:
    log_path.parent.mkdir(parents=True, exist_ok=True)
    start = time.monotonic()
    timed_out = False
    with log_path.open("w", encoding="utf-8") as handle:
        handle.write(f"$ {' '.join(cmd)}\n(cwd: {cwd})\n\n")
        handle.flush()
        proc = subprocess.Popen(
            cmd,
            cwd=str(cwd),
            env=env,
            stdout=handle,
            stderr=subprocess.STDOUT,
            text=True,
        )
        try:
            exit_code = proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            timed_out = True
            proc.terminate()
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            handle.write(f"\n[nightly] Command timed out after {timeout}s\n")
            exit_code = 124
    return exit_code, time.monotonic() - start, timed_out


def discover_simulators() -> list[dict[str, str]]:
    proc = subprocess.run(["xcrun", "simctl", "list", "devices", "available", "-j"], capture_output=True, text=True, check=True)
    payload = json.loads(proc.stdout)
    devices: list[dict[str, str]] = []
    for runtime, entries in payload.get("devices", {}).items():
        if "iOS" not in runtime:
            continue
        for entry in entries:
            if not entry.get("isAvailable", False):
                continue
            devices.append({
                "name": entry.get("name", ""),
                "udid": entry.get("udid", ""),
                "state": entry.get("state", ""),
                "runtime": runtime,
            })
    return devices


def resolve_ipad_simulator(
    simulators: list[dict[str, str]],
    explicit_udid: str | None,
    preferred_name: str = DEFAULT_IPAD_SIM_NAME,
) -> dict[str, str]:
    if explicit_udid:
        for sim in simulators:
            if sim["udid"] == explicit_udid:
                return sim
        raise RuntimeError(f"Requested iPad simulator UDID {explicit_udid} is not available.")
    for sim in simulators:
        if sim["name"] == preferred_name:
            return sim
    for sim in simulators:
        if "ipad" in sim["name"].lower():
            return sim
    raise RuntimeError(f"No available iPad simulator found (preferred '{preferred_name}').")


def wrap_coordinator(
    cmd: list[str],
    coordinator: Path | None,
    kind: str,
    simulator_id: str | None = None,
) -> list[str]:
    if coordinator is None or not coordinator.is_file():
        return cmd
    wrapped = ["python3", str(coordinator), "run", "--project", "leafspan", "--kind", kind]
    if simulator_id and kind in ("simulator", "simulator-test"):
        wrapped.extend(["--simulator-id", simulator_id])
    wrapped.append("--")
    wrapped.extend(cmd)
    return wrapped


def acquire_pid_lock(lock_path: Path) -> None:
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    if lock_path.exists():
        raw = lock_path.read_text(encoding="utf-8").strip()
        if raw.isdigit():
            pid = int(raw)
            try:
                os.kill(pid, 0)
                raise RuntimeError(f"Another Leafspan nightly regression run is already active (pid={pid}).")
            except OSError:
                pass
    lock_path.write_text(str(os.getpid()), encoding="utf-8")


def release_pid_lock(lock_path: Path) -> None:
    try:
        if lock_path.exists() and lock_path.read_text(encoding="utf-8").strip() == str(os.getpid()):
            lock_path.unlink()
    except OSError:
        pass


def check_disk_space_gb(path: Path, min_free_gb: float) -> float:
    target = path if path.exists() else path.parent
    usage = shutil.disk_usage(str(target))
    free_gb = usage.free / (1024 ** 3)
    if free_gb < min_free_gb:
        raise RuntimeError(f"Insufficient free disk space: {free_gb:.1f} GB available < {min_free_gb:.1f} GB required.")
    return free_gb


def git_info(repo_dir: Path) -> dict[str, Any]:
    head = run_capture(["git", "rev-parse", "HEAD"], repo_dir).stdout.strip()
    branch = run_capture(["git", "rev-parse", "--abbrev-ref", "HEAD"], repo_dir).stdout.strip()
    dirty = run_capture(["git", "status", "--porcelain"], repo_dir).stdout.splitlines()
    return {"head": head, "branch": branch, "dirty_count": len(dirty)}


def notify_macos(title: str, message: str) -> None:
    safe_title = title.replace('"', '\\"')
    safe_msg = message.replace('"', '\\"')
    subprocess.run(
        ["osascript", "-e", f'display notification "{safe_msg}" with title "{safe_title}"'],
        capture_output=True,
    )


def run_static_governance(work_dir: Path, run_dir: Path, env: dict[str, str]) -> StepRecord:
    stage_start = time.monotonic()
    stage_dir = run_dir / "static-governance"
    stage_dir.mkdir(parents=True, exist_ok=True)
    checks: list[tuple[str, list[str], Path, int]] = [
        ("nightly-script-unittests", ["python3", "-m", "unittest", "discover", "-s", "scripts", "-p", "test_*.py"], work_dir, 120),
        ("loop-contract", ["python3", "scripts/check_leafspan_loop_contract.py", "--repo-root", str(work_dir)], work_dir, 120),
        ("architecture-ratchet", ["python3", "scripts/check_leafspan_architecture_ratchet.py", "--repo-root", str(work_dir)], work_dir, 120),
        ("macos-app-icon", ["python3", "integrations/pks-notes-macos/scripts/verify-app-icon.py"], work_dir, 120),
        ("ipad-localization", ["python3", "scripts/check_ipad_localization.py", "--ipad-dir", str(work_dir / "integrations/pks-notes-ipad")], work_dir, 120),
        ("macos-localization", ["python3", "integrations/pks-notes-macos/scripts/verify-localization.py"], work_dir, 120),
        ("ipad-xcodegen", ["xcodegen", "generate"], work_dir / "integrations/pks-notes-ipad", 120),
    ]
    substeps: list[dict[str, Any]] = []
    failed_items: list[str] = []
    for name, cmd, cwd, timeout in checks:
        log_path = stage_dir / f"{name}.log"
        code, dur, timed_out = run_logged(cmd, cwd, log_path, env=env, timeout=timeout)
        status = "passed" if code == 0 else "failed"
        err = f"timeout ({timeout}s)" if timed_out else (f"exit={code}" if code != 0 else None)
        if status != "passed":
            failed_items.append(name)
        substeps.append(
            StepRecord(name=name, status=status, duration_sec=dur, exit_code=code, log_path=str(log_path), error=err).to_dict()
        )
    overall = "passed" if not failed_items else "failed"
    return StepRecord(
        name="static-governance",
        status=overall,
        duration_sec=time.monotonic() - stage_start,
        exit_code=0 if overall == "passed" else 1,
        error=f"{len(failed_items)} static check(s) failed" if failed_items else None,
        details={"substeps": substeps, "failed_items": failed_items},
    )


def run_swiftpm_stage(
    name: str,
    package_dir: Path,
    prebuild_target: str | None,
    run_dir: Path,
    coordinator: Path | None,
    env: dict[str, str],
    timeout: int,
    test_filter: str | None = None,
) -> StepRecord:
    stage_start = time.monotonic()
    log_path = run_dir / f"{name}.log"
    if prebuild_target:
        build_log = run_dir / f"{name}-build.log"
        build_cmd = wrap_coordinator(["swift", "build", "--target", prebuild_target], coordinator, kind="build")
        b_code, _, b_timeout = run_logged(build_cmd, package_dir, build_log, env=env, timeout=timeout)
        if b_code != 0:
            return StepRecord(
                name=name,
                status="failed",
                duration_sec=time.monotonic() - stage_start,
                exit_code=b_code,
                log_path=str(build_log),
                error=f"{prebuild_target} build timed out" if b_timeout else f"{prebuild_target} build failed (exit={b_code})",
            )

    raw_cmd = ["swift", "test"]
    if test_filter:
        raw_cmd.extend(["--filter", test_filter])
    test_cmd = wrap_coordinator(raw_cmd, coordinator, kind="portable-test")
    code, _, timed_out = run_logged(test_cmd, package_dir, log_path, env=env, timeout=timeout)
    text = log_path.read_text(encoding="utf-8", errors="replace") if log_path.exists() else ""
    executed, skipped, failed = parse_xctest_counts(text)
    passed = (code == 0) and (failed in (None, 0)) and ((executed or 0) > 0)
    err = (
        f"timeout ({timeout}s)"
        if timed_out
        else (
            f"exit={code}"
            if code != 0
            else (
                f"{failed} test failure(s)"
                if failed
                else ("0 tests executed" if (executed or 0) <= 0 else None)
            )
        )
    )
    return StepRecord(
        name=name,
        status="passed" if passed else "failed",
        duration_sec=time.monotonic() - stage_start,
        exit_code=code,
        executed_count=executed,
        skipped_count=skipped,
        failed_count=failed,
        log_path=str(log_path),
        error=err,
    )


def run_perf_benchmarks_stage(
    work_dir: Path,
    run_dir: Path,
    prior_records: list[StepRecord],
    coordinator: Path | None,
    env: dict[str, str],
    timeout: int,
) -> StepRecord:
    stage_start = time.monotonic()
    budgets = load_contract_perf_budgets(work_dir)
    log_texts: list[str] = []
    for rec in prior_records:
        if rec.name in ("macos-tests", "ipad-unit-tests", "shared-kernel") and rec.log_path:
            p = Path(rec.log_path)
            if p.is_file():
                log_texts.append(p.read_text(encoding="utf-8", errors="replace"))

    if not any(rec.name == "macos-tests" for rec in prior_records):
        standalone_log = run_dir / "perf-benchmarks-macos.log"
        cmd = wrap_coordinator(
            [
                "swift",
                "test",
                "--filter",
                "MindMapViewportPerformanceTests|DocumentSwitchAndScrollPerformanceTests",
            ],
            coordinator,
            kind="portable-test",
        )
        code, _, _ = run_logged(cmd, work_dir / "integrations/pks-notes-macos", standalone_log, env=env, timeout=timeout)
        if standalone_log.is_file():
            log_texts.append(standalone_log.read_text(encoding="utf-8", errors="replace"))
        if code != 0:
            return StepRecord(
                name="perf-benchmarks",
                status="failed",
                duration_sec=time.monotonic() - stage_start,
                exit_code=code,
                log_path=str(standalone_log),
                error=f"macOS perf benchmark tests failed (exit={code})",
            )

    metrics = parse_perf_metrics_from_logs(log_texts, budgets)
    measured_names = {m["metric"] for m in metrics}
    budgets_by_platform = load_contract_perf_budgets_by_platform(work_dir)
    expected_budgets: dict[str, float] = dict(budgets_by_platform.get("macos", {}))
    if any(rec.name == "ipad-unit-tests" for rec in prior_records):
        expected_budgets.update(budgets_by_platform.get("ipad", {}))
    if any(rec.name == "shared-kernel" for rec in prior_records):
        expected_budgets.update(budgets_by_platform.get("shared", {}))
    for metric_name in sorted(expected_budgets):
        if metric_name not in measured_names:
            metrics.append({
                "metric": metric_name,
                "measured_ms": None,
                "budget_ms": round(expected_budgets[metric_name], 3),
                "status": "missing",
            })

    violations = [m for m in metrics if m["status"] != "passed"]
    missing_count = sum(1 for m in violations if m["status"] == "missing")
    budget_fail_count = len(violations) - missing_count
    report_path = run_dir / "perf-benchmarks.json"
    report_path.write_text(
        json.dumps({"metrics": metrics, "budgets": budgets}, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    if not metrics:
        return StepRecord(
            name="perf-benchmarks",
            status="failed",
            duration_sec=time.monotonic() - stage_start,
            exit_code=1,
            log_path=str(report_path),
            error="no performance metrics captured from test logs",
            details={"metrics": [], "failed_items": ["no-metrics"]},
        )

    passed = len(violations) == 0
    error_parts: list[str] = []
    if budget_fail_count:
        error_parts.append(f"{budget_fail_count} perf budget violation(s)")
    if missing_count:
        error_parts.append(f"{missing_count} missing perf metric(s)")
    return StepRecord(
        name="perf-benchmarks",
        status="passed" if passed else "failed",
        duration_sec=time.monotonic() - stage_start,
        exit_code=0 if passed else 1,
        executed_count=len(metrics),
        failed_count=len(violations),
        log_path=str(report_path),
        error="; ".join(error_parts) if error_parts else None,
        details={
            "metrics": metrics,
            "failed_items": [v["metric"] for v in violations],
        },
    )


def ensure_ipad_test_build(
    work_dir: Path,
    stage_dir: Path,
    derived_data: Path,
    sim_udid: str,
    coordinator: Path | None,
    env: dict[str, str],
    timeout: int = 1200,
) -> tuple[bool, Path, str | None]:
    ipad_dir = work_dir / "integrations/pks-notes-ipad"
    xcodegen_log = stage_dir / "xcodegen.log"
    xg_code, _, _ = run_logged(["xcodegen", "generate"], ipad_dir, xcodegen_log, env=env, timeout=120)
    if xg_code != 0:
        return False, xcodegen_log, f"xcodegen failed (exit={xg_code})"

    build_log = stage_dir / "build-for-testing.log"
    cmd = wrap_coordinator(
        [
            "xcodebuild",
            "build-for-testing",
            "-project", "LeafspanIPad.xcodeproj",
            "-scheme", "LeafspanIPad",
            "-destination", f"platform=iOS Simulator,id={sim_udid}",
            "-derivedDataPath", str(derived_data),
            "CODE_SIGNING_ALLOWED=NO",
        ],
        coordinator,
        kind="build",
    )
    code, _, timed_out = run_logged(cmd, ipad_dir, build_log, env=env, timeout=timeout)
    if code != 0:
        return False, build_log, f"build-for-testing timed out ({timeout}s)" if timed_out else f"build-for-testing failed (exit={code})"
    return True, build_log, None


def run_ipad_test_stage(
    name: str,
    only_testing: str,
    work_dir: Path,
    run_dir: Path,
    derived_data: Path,
    ephemeral_sim_udid: str,
    coordinator: Path | None,
    env: dict[str, str],
    timeout: int,
    already_built: bool = False,
) -> StepRecord:
    stage_start = time.monotonic()
    stage_dir = run_dir / name
    stage_dir.mkdir(parents=True, exist_ok=True)
    ipad_dir = work_dir / "integrations/pks-notes-ipad"

    if not already_built:
        ok, b_log, b_err = ensure_ipad_test_build(
            work_dir=work_dir,
            stage_dir=stage_dir,
            derived_data=derived_data,
            sim_udid=ephemeral_sim_udid,
            coordinator=coordinator,
            env=env,
        )
        if not ok:
            return StepRecord(
                name=name,
                status="failed",
                duration_sec=time.monotonic() - stage_start,
                exit_code=1,
                log_path=str(b_log),
                error=b_err,
            )

    xcresult = stage_dir / f"{only_testing}.xcresult"
    if xcresult.exists():
        shutil.rmtree(xcresult, ignore_errors=True)
    test_log = stage_dir / f"{only_testing}.log"
    cmd = wrap_coordinator(
        [
            "xcodebuild",
            "test-without-building",
            "-project", "LeafspanIPad.xcodeproj",
            "-scheme", "LeafspanIPad",
            "-destination", f"platform=iOS Simulator,id={ephemeral_sim_udid}",
            "-derivedDataPath", str(derived_data),
            "-only-testing", only_testing,
            "-resultBundlePath", str(xcresult),
            "-parallel-testing-enabled", "NO",
            "CODE_SIGNING_ALLOWED=NO",
        ],
        coordinator,
        kind="simulator-test",
        simulator_id=ephemeral_sim_udid,
    )
    code, _, timed_out = run_logged(cmd, ipad_dir, test_log, env=env, timeout=timeout)
    text = test_log.read_text(encoding="utf-8", errors="replace") if test_log.exists() else ""
    executed, skipped, failed = parse_xctest_counts(text)
    bundle_ok = is_xcresult_complete(xcresult)
    passed = (code == 0) and (failed in (None, 0)) and bundle_ok and (executed or 0) > 0
    err = None
    if timed_out:
        err = f"timeout ({timeout}s)"
    elif code != 0:
        err = f"exit={code}"
    elif failed:
        err = f"{failed} test failure(s)"
    elif not bundle_ok:
        err = "xcresult missing Info.plist"
    elif (executed or 0) <= 0:
        err = "0 tests executed"

    return StepRecord(
        name=name,
        status="passed" if passed else "failed",
        duration_sec=time.monotonic() - stage_start,
        exit_code=code,
        executed_count=executed,
        skipped_count=skipped,
        failed_count=failed,
        log_path=str(test_log),
        result_bundle=str(xcresult) if xcresult.exists() else None,
        error=err,
    )


def clone_ephemeral_simulator(base_udid: str, clone_name: str) -> str:
    proc = subprocess.run(
        ["xcrun", "simctl", "clone", base_udid, clone_name],
        text=True,
        capture_output=True,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"simctl clone failed: {proc.stderr.strip()}")
    ephemeral_udid = proc.stdout.strip()
    # Leave the cloned simulator Shutdown during build-for-testing so iOS first-boot
    # PosterExtension daemons do not spike host load and starve resource_coordinator.py;
    # xcodebuild test-without-building boots the target destination inside its coordinator slot.
    return ephemeral_udid


def cleanup_ephemeral_simulator(udid: str | None) -> None:
    if not udid:
        return
    subprocess.run(["xcrun", "simctl", "shutdown", udid], capture_output=True)
    subprocess.run(["xcrun", "simctl", "delete", udid], capture_output=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run Leafspan unattended nightly full regression (Shared + macOS + iPad + Perf).")
    parser.add_argument("--stages", default="all", help=f"Comma-separated stages or 'all' ({', '.join(ALL_STAGES)})")
    parser.add_argument("--source-mode", choices=("clean-head", "current"), default="clean-head")
    parser.add_argument("--output-root", type=Path, default=DEFAULT_OUTPUT_ROOT)
    parser.add_argument("--ipad-sim-udid", default=os.environ.get("LEAFSPAN_IPAD_SIM_UDID"))
    parser.add_argument("--resource-coordinator", type=Path, default=Path(os.environ.get("FORGE_RESOURCE_COORDINATOR", str(DEFAULT_RESOURCE_COORDINATOR))))
    parser.add_argument("--no-coordinator", action="store_true", help="Disable Forge resource coordinator wrapping.")
    parser.add_argument("--timeout-swift", type=int, default=1200)
    parser.add_argument("--timeout-ipad", type=int, default=1200)
    parser.add_argument("--min-free-gb", type=float, default=15.0)
    parser.add_argument("--retain", type=int, default=7)
    parser.add_argument("--dry-run", action="store_true", help="Print plan without executing builds or tests.")
    parser.add_argument("--no-notify", action="store_true", help="Disable macOS notification banner.")
    args = parser.parse_args(argv)

    stages = parse_stages(args.stages)
    coordinator = None if args.no_coordinator else (args.resource_coordinator if args.resource_coordinator.is_file() else None)

    free_gb = check_disk_space_gb(ROOT_DIR, 0.0 if args.dry_run else args.min_free_gb)
    ginfo = git_info(ROOT_DIR)
    needs_ipad = any(s in IPAD_STAGES for s in stages)
    primary_sim: dict[str, str] | None = None
    if needs_ipad:
        primary_sim = resolve_ipad_simulator(discover_simulators(), args.ipad_sim_udid, DEFAULT_IPAD_SIM_NAME)

    if args.dry_run:
        plan = {
            "dry_run": True,
            "repo_root": str(ROOT_DIR),
            "source_mode": args.source_mode,
            "branch": ginfo["branch"],
            "head": ginfo["head"],
            "main_checkout_dirty_count": ginfo["dirty_count"],
            "free_disk_gb": round(free_gb, 1),
            "min_free_gb": args.min_free_gb,
            "disk_space_ok": free_gb >= args.min_free_gb,
            "resource_coordinator": str(coordinator) if coordinator else None,
            "primary_simulator": primary_sim,
            "stages": stages,
            "output_root": str(args.output_root),
            "retain_runs": args.retain,
        }
        print(json.dumps(plan, ensure_ascii=False, indent=2))
        return 0

    lock_path = args.output_root / "nightly.lock"
    acquire_pid_lock(lock_path)
    run_id = datetime.now().strftime("%Y%m%d-%H%M%S")
    started_at = datetime.now(timezone.utc).isoformat()
    run_start = time.monotonic()
    run_dir = args.output_root / run_id
    run_dir.mkdir(parents=True, exist_ok=True)
    ipad_derived = args.output_root / "DerivedData/LeafspanIPad"

    work_dir = ROOT_DIR
    temp_worktree: Path | None = None
    ephemeral_sim_udid: str | None = None
    stage_records: list[StepRecord] = []

    try:
        if args.source_mode == "clean-head":
            temp_worktree = args.output_root / f"worktree-{run_id}"
            wt_proc = run_capture(["git", "worktree", "add", "--detach", str(temp_worktree), ginfo["head"]], ROOT_DIR, timeout=180)
            if wt_proc.returncode != 0:
                raise RuntimeError(f"git worktree add failed: {wt_proc.stderr.strip()}")
            work_dir = temp_worktree

        def ensure_ephemeral_sim() -> str:
            nonlocal ephemeral_sim_udid
            if ephemeral_sim_udid is None:
                assert primary_sim is not None
                ephemeral_sim_udid = clone_ephemeral_simulator(
                    primary_sim["udid"], f"Leafspan-Nightly-{run_id}"
                )
            return ephemeral_sim_udid

        base_env = os.environ.copy()
        if coordinator:
            base_env["FORGE_RESOURCE_COORDINATOR"] = str(coordinator)

        ipad_tests_built = False
        for stage in stages:
            if stage == "static-governance":
                stage_records.append(run_static_governance(work_dir, run_dir, base_env))
            elif stage == "shared-kernel":
                stage_records.append(
                    run_swiftpm_stage(
                        name="shared-kernel",
                        package_dir=work_dir / "integrations/leafspan-shared",
                        prebuild_target=None,
                        run_dir=run_dir,
                        coordinator=coordinator,
                        env=base_env,
                        timeout=args.timeout_swift,
                    )
                )
            elif stage == "macos-tests":
                stage_records.append(
                    run_swiftpm_stage(
                        name="macos-tests",
                        package_dir=work_dir / "integrations/pks-notes-macos",
                        prebuild_target="PKSNotes",
                        run_dir=run_dir,
                        coordinator=coordinator,
                        env=base_env,
                        timeout=args.timeout_swift,
                    )
                )
            elif stage == "macos-ui-smoke":
                stage_records.append(
                    run_swiftpm_stage(
                        name="macos-ui-smoke",
                        package_dir=work_dir / "integrations/pks-notes-macos",
                        prebuild_target=None,
                        run_dir=run_dir,
                        coordinator=coordinator,
                        env=base_env,
                        timeout=args.timeout_swift,
                        test_filter=MACOS_UI_SMOKE_FILTER,
                    )
                )
            elif stage == "ipad-unit-tests":
                sim_udid = ensure_ephemeral_sim()
                rec = run_ipad_test_stage(
                    name="ipad-unit-tests",
                    only_testing="LeafspanIPadTests",
                    work_dir=work_dir,
                    run_dir=run_dir,
                    derived_data=ipad_derived,
                    ephemeral_sim_udid=sim_udid,
                    coordinator=coordinator,
                    env=base_env,
                    timeout=args.timeout_ipad,
                    already_built=ipad_tests_built,
                )
                if rec.status == "passed":
                    ipad_tests_built = True
                stage_records.append(rec)
            elif stage == "ipad-ui-tests":
                sim_udid = ensure_ephemeral_sim()
                rec = run_ipad_test_stage(
                    name="ipad-ui-tests",
                    only_testing="LeafspanIPadUITests",
                    work_dir=work_dir,
                    run_dir=run_dir,
                    derived_data=ipad_derived,
                    ephemeral_sim_udid=sim_udid,
                    coordinator=coordinator,
                    env=base_env,
                    timeout=args.timeout_ipad,
                    already_built=ipad_tests_built,
                )
                if rec.status == "passed":
                    ipad_tests_built = True
                stage_records.append(rec)
            elif stage == "ipad-ui-overlap":
                sim_udid = ensure_ephemeral_sim()
                rec = run_ipad_test_stage(
                    name="ipad-ui-overlap",
                    only_testing="LeafspanIPadUITests/LeafspanIPadUIOverlapAuditUITests",
                    work_dir=work_dir,
                    run_dir=run_dir,
                    derived_data=ipad_derived,
                    ephemeral_sim_udid=sim_udid,
                    coordinator=coordinator,
                    env=base_env,
                    timeout=args.timeout_ipad,
                    already_built=ipad_tests_built,
                )
                if rec.status == "passed":
                    ipad_tests_built = True
                stage_records.append(rec)
            elif stage == "perf-benchmarks":
                stage_records.append(
                    run_perf_benchmarks_stage(
                        work_dir=work_dir,
                        run_dir=run_dir,
                        prior_records=stage_records,
                        coordinator=coordinator,
                        env=base_env,
                        timeout=args.timeout_swift,
                    )
                )

        all_passed = all(rec.status == "passed" for rec in stage_records)
        verdict = "PASSED" if all_passed else "FAILED"
        summary: dict[str, Any] = {
            "schema_version": 1,
            "run_id": run_id,
            "started_at": started_at,
            "completed_at": datetime.now(timezone.utc).isoformat(),
            "duration_sec": round(time.monotonic() - run_start, 2),
            "source_mode": args.source_mode,
            "branch": ginfo["branch"],
            "tested_sha": ginfo["head"],
            "main_checkout_dirty_count": ginfo["dirty_count"],
            "primary_simulator": primary_sim,
            "verdict": verdict,
            "stages": [rec.to_dict() for rec in stage_records],
        }

        summary_json = json.dumps(summary, ensure_ascii=False, indent=2) + "\n"
        report_md = render_markdown_report(summary)

        (run_dir / "summary.json").write_text(summary_json, encoding="utf-8")
        (run_dir / "report.md").write_text(report_md, encoding="utf-8")
        (args.output_root / "latest-summary.json").write_text(summary_json, encoding="utf-8")
        (args.output_root / "latest-report.md").write_text(report_md, encoding="utf-8")

        pruned = prune_old_runs(args.output_root, args.retain)
        if pruned:
            summary["pruned_runs"] = pruned
            (run_dir / "summary.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

        if not args.no_notify:
            failed_count = sum(1 for r in stage_records if r.status != "passed")
            msg = f"{verdict} ({len(stage_records) - failed_count}/{len(stage_records)} stages) @ {ginfo['head'][:8]}"
            notify_macos("Leafspan Nightly Regression", msg)

        print(report_md)
        return 0 if all_passed else 1
    finally:
        cleanup_ephemeral_simulator(ephemeral_sim_udid)
        if temp_worktree is not None and temp_worktree.exists():
            subprocess.run(["git", "worktree", "remove", "--force", str(temp_worktree)], cwd=str(ROOT_DIR), capture_output=True)
        release_pid_lock(lock_path)


if __name__ == "__main__":
    raise SystemExit(main())
