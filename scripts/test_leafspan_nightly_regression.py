import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_leafspan_loop_contract as loop_contract
import run_leafspan_nightly_regression as nightly


class LeafspanNightlyRegressionTests(unittest.TestCase):
    def test_parse_stages_defaults_dedups_and_rejects_unknown(self) -> None:
        self.assertEqual(nightly.parse_stages("all"), list(nightly.ALL_STAGES))
        self.assertIn("macos-ui-smoke", nightly.ALL_STAGES)
        self.assertIn("perf-benchmarks", nightly.ALL_STAGES)
        self.assertEqual(
            nightly.parse_stages("static-governance, macos-tests, macos-ui-smoke, static-governance"),
            ["static-governance", "macos-tests", "macos-ui-smoke"],
        )
        self.assertEqual(nightly.parse_stages("ipad-ui-overlap"), ["ipad-ui-overlap"])
        self.assertNotIn("ipad-ui-overlap", nightly.ALL_STAGES)
        self.assertIn("ipad-ui-overlap", nightly.IPAD_STAGES)
        with self.assertRaises(ValueError):
            nightly.parse_stages("shared-kernel,nonexistent-stage")

    def test_parse_xctest_counts_handles_skipped_and_xcodebuild(self) -> None:
        macos_log = """
        Test Suite 'All tests' passed at 2026-12-07 08:12:31.390.
             Executed 818 tests, with 7 tests skipped and 0 failures (0 unexpected) in 56.073 seconds
        """
        self.assertEqual(nightly.parse_xctest_counts(macos_log), (818, 7, 0))

        xcode_log = """
        Test Suite 'LeafspanIPadTests.xctest' passed.
             Executed 4 tests, with 0 failures (0 unexpected) in 1.25 seconds
        """
        self.assertEqual(nightly.parse_xctest_counts(xcode_log), (4, 0, 0))

    def test_parse_perf_metrics_from_logs_enforces_budgets(self) -> None:
        logs = [
            "[MindMapPerf] 607 nodes / 8 levels; layout 1.20 ms; viewport culling P50 0.100 ms / P95 0.420 ms; max visible nodes 12",
            "[MindMapPerf] 3,073 nodes / 3072 connectors / classic; layout 4.10 ms; culling P95 1.850 ms; path preparation P95 0.900 ms",
            "[LeafspanPerf] metric=ipad_workspace_scan_300_docs ms=412.500 budget_ms=1500.000",
            "[LeafspanPerf] metric=ipad_sketch_render_40_nodes ms=610.000 budget_ms=500.000",
        ]
        budgets = {
            "mindmap_culling_p95": 5.0,
            "ipad_workspace_scan_300_docs": 1500.0,
            "ipad_sketch_render_40_nodes": 500.0,
        }
        metrics = nightly.parse_perf_metrics_from_logs(logs, budgets)
        by_name = {m["metric"]: m for m in metrics}
        self.assertEqual(by_name["mindmap_culling_p95"]["measured_ms"], 1.85)
        self.assertEqual(by_name["mindmap_culling_p95"]["status"], "passed")
        self.assertEqual(by_name["ipad_workspace_scan_300_docs"]["status"], "passed")
        self.assertEqual(by_name["ipad_sketch_render_40_nodes"]["status"], "failed")

    def test_prune_old_runs_keeps_latest_n(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            names = ["20261201-030000", "20261202-030000", "20261203-030000", "20261204-030000"]
            for name in names:
                (root / name).mkdir()
            (root / "DerivedData").mkdir()
            removed = nightly.prune_old_runs(root, retain=2)
            self.assertEqual(removed, ["20261202-030000", "20261201-030000"])
            self.assertTrue((root / "20261204-030000").is_dir())
            self.assertTrue((root / "20261203-030000").is_dir())
            self.assertTrue((root / "DerivedData").is_dir())

    def test_loop_contract_passes_against_repo(self) -> None:
        repo_root = Path(__file__).resolve().parents[1]
        ok, errors, summary = loop_contract.validate_contract(
            repo_root, repo_root / "docs/LEAFSPAN-LOOP-CONTRACT.json"
        )
        self.assertTrue(ok, f"Loop contract failed: {errors}")
        self.assertEqual(summary["platforms"], ["ipad", "macos", "shared"])

    def test_render_markdown_report_and_dry_run_cli(self) -> None:
        summary = {
            "run_id": "20261207-033000",
            "started_at": "2026-12-06T19:30:00Z",
            "duration_sec": 120.5,
            "branch": "main",
            "tested_sha": "abcdef1234567890",
            "source_mode": "clean-head",
            "main_checkout_dirty_count": 2,
            "primary_simulator": {"name": "Leafspan iPad Preview", "udid": "C8392CCA"},
            "verdict": "PASSED",
            "stages": [
                {"name": "shared-kernel", "status": "passed", "duration_sec": 5.2, "executed_count": 29},
                {
                    "name": "perf-benchmarks",
                    "status": "passed",
                    "duration_sec": 0.4,
                    "executed_count": 1,
                    "details": {
                        "metrics": [
                            {"metric": "mindmap_culling_p95", "measured_ms": 1.42, "budget_ms": 5.0, "status": "passed"}
                        ]
                    },
                },
            ],
        }
        md = nightly.render_markdown_report(summary)
        self.assertIn("Leafspan Nightly Full Regression Report (PASS)", md)
        self.assertIn("`shared-kernel`", md)
        self.assertIn("## Performance Benchmarks", md)
        self.assertIn("`mindmap_culling_p95`", md)

        proc = subprocess.run(
            [
                "python3",
                str(Path(__file__).resolve().parent / "run_leafspan_nightly_regression.py"),
                "--stages",
                "static-governance,shared-kernel,macos-ui-smoke,perf-benchmarks",
                "--dry-run",
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        payload = json.loads(proc.stdout)
        self.assertTrue(payload["dry_run"])
        self.assertEqual(
            payload["stages"],
            ["static-governance", "shared-kernel", "macos-ui-smoke", "perf-benchmarks"],
        )
        self.assertIn("disk_space_ok", payload)

        low_disk_proc = subprocess.run(
            [
                "python3",
                str(Path(__file__).resolve().parent / "run_leafspan_nightly_regression.py"),
                "--stages",
                "static-governance",
                "--min-free-gb",
                "999999",
                "--dry-run",
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        low_disk_payload = json.loads(low_disk_proc.stdout)
        self.assertTrue(low_disk_payload["dry_run"])
        self.assertFalse(low_disk_payload["disk_space_ok"])


    def test_ephemeral_simulator_is_created_lazily_only_for_ipad_stages(self) -> None:
        script = (Path(__file__).resolve().parent / "run_leafspan_nightly_regression.py").read_text(encoding="utf-8")
        self.assertIn("def ensure_ephemeral_sim() -> str:", script)
        self.assertNotIn(
            'if needs_ipad and primary_sim is not None:\n            ephemeral_sim_udid = clone_ephemeral_simulator',
            script,
        )
        self.assertNotIn('["xcrun", "simctl", "bootstatus", ephemeral_udid, "-b"]', script)

    def test_perf_benchmarks_stage_fails_when_expected_metric_is_missing(self) -> None:
        repo_root = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as tmp:
            run_dir = Path(tmp)
            macos_log = run_dir / "macos-tests.log"
            macos_log.write_text("error: SwiftCompile failed\n", encoding="utf-8")
            ipad_log = run_dir / "ipad-unit-tests.log"
            ipad_log.write_text(
                "\n".join([
                    "[LeafspanPerf] metric=ipad_workspace_scan_300_docs ms=24.740 budget_ms=1500.000",
                    "[LeafspanPerf] metric=ipad_sketch_render_40_nodes ms=111.006 budget_ms=500.000",
                    "[LeafspanPerf] metric=ipad_pdf_roundtrip_10_pages ms=7.413 budget_ms=1500.000",
                ]) + "\n",
                encoding="utf-8",
            )
            prior = [
                nightly.StepRecord(name="macos-tests", status="failed", duration_sec=10.0, exit_code=1, log_path=str(macos_log)),
                nightly.StepRecord(name="ipad-unit-tests", status="passed", duration_sec=10.0, exit_code=0, log_path=str(ipad_log)),
            ]
            rec = nightly.run_perf_benchmarks_stage(repo_root, run_dir, prior, coordinator=None, env={}, timeout=30)
            self.assertEqual(rec.status, "failed")
            self.assertGreaterEqual(rec.failed_count or 0, 1)
            self.assertIn("mindmap_culling_p95", rec.details["failed_items"])
            self.assertIn("macos_md_model_switch_cached_p95", rec.details["failed_items"])
            self.assertIn("missing perf metric", rec.error or "")

            md = nightly.render_markdown_report({
                "run_id": "20261211-000000",
                "started_at": "2026-12-11T00:00:00Z",
                "duration_sec": 1.0,
                "branch": "main",
                "tested_sha": "1234567890ab",
                "source_mode": "current",
                "main_checkout_dirty_count": 0,
                "verdict": "FAILED",
                "stages": [rec.to_dict()],
            })
            self.assertIn("| `mindmap_culling_p95` | n/a | 5.000 | **MISSING** |", md)

    def test_perf_benchmarks_stage_collects_and_enforces_shared_kernel_metrics(self) -> None:
        repo_root = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as tmp:
            run_dir = Path(tmp)
            macos_log = run_dir / "macos-tests.log"
            macos_log.write_text(
                "\n".join([
                    "[MindMapPerf] 607 nodes / 8 levels; layout 1.20 ms; viewport culling P50 0.100 ms / P95 0.420 ms; max visible nodes 12",
                    "[LeafspanPerf] metric=macos_md_model_switch_cached_p95 ms=6.200 budget_ms=25.000",
                    "[LeafspanPerf] metric=macos_md_code_highlight_10kb ms=1.800 budget_ms=80.000",
                    "[LeafspanPerf] metric=macos_md_switch_plain_100kb_cold ms=95.000 budget_ms=600.000",
                    "[LeafspanPerf] metric=macos_md_switch_plain_100kb_warm ms=65.000 budget_ms=350.000",
                    "[LeafspanPerf] metric=macos_md_switch_rich_doc_cold ms=12.000 budget_ms=300.000",
                    "[LeafspanPerf] metric=macos_md_switch_rich_doc_warm ms=0.700 budget_ms=120.000",
                ]) + "\n",
                encoding="utf-8",
            )
            shared_log = run_dir / "shared-kernel.log"
            shared_log.write_text(
                "\n".join([
                    "[LeafspanPerf] metric=shared_markdown_500kb_classify ms=165.940 budget_ms=500.000",
                    "[LeafspanPerf] metric=shared_mindmap_2000_project ms=29.020 budget_ms=150.000",
                    "[LeafspanPerf] metric=shared_mindmap_2000_add_child ms=131.900 budget_ms=400.000",
                    "[LeafspanPerf] metric=shared_pdf_200p_extract ms=2.820 budget_ms=50.000",
                    "[LeafspanPerf] metric=shared_backlinks_1k_cold ms=132.630 budget_ms=500.000",
                    "[LeafspanPerf] metric=shared_backlinks_1k_warm ms=39.230 budget_ms=150.000",
                ]) + "\n",
                encoding="utf-8",
            )
            prior = [
                nightly.StepRecord(name="macos-tests", status="passed", duration_sec=10.0, exit_code=0, log_path=str(macos_log)),
                nightly.StepRecord(name="shared-kernel", status="passed", duration_sec=5.0, exit_code=0, log_path=str(shared_log)),
            ]
            rec = nightly.run_perf_benchmarks_stage(repo_root, run_dir, prior, coordinator=None, env={}, timeout=30)
            self.assertEqual(rec.status, "passed", rec.error)
            self.assertEqual(rec.executed_count, 13)
            self.assertEqual(rec.failed_count, 0)

            # Exceeding a shared metric budget fails perf-benchmarks.
            shared_log.write_text(
                "\n".join([
                    "[LeafspanPerf] metric=shared_markdown_500kb_classify ms=620.000 budget_ms=500.000",
                    "[LeafspanPerf] metric=shared_mindmap_2000_project ms=29.020 budget_ms=150.000",
                    "[LeafspanPerf] metric=shared_mindmap_2000_add_child ms=131.900 budget_ms=400.000",
                    "[LeafspanPerf] metric=shared_pdf_200p_extract ms=2.820 budget_ms=50.000",
                    "[LeafspanPerf] metric=shared_backlinks_1k_cold ms=132.630 budget_ms=500.000",
                    "[LeafspanPerf] metric=shared_backlinks_1k_warm ms=39.230 budget_ms=150.000",
                ]) + "\n",
                encoding="utf-8",
            )
            failed_rec = nightly.run_perf_benchmarks_stage(repo_root, run_dir, prior, coordinator=None, env={}, timeout=30)
            self.assertEqual(failed_rec.status, "failed")
            self.assertEqual(failed_rec.failed_count, 1)
            self.assertIn("shared_markdown_500kb_classify", failed_rec.details["failed_items"])


if __name__ == "__main__":
    unittest.main()
