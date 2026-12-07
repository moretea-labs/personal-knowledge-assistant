import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_leafspan_nightly_regression as nightly


class LeafspanNightlyRegressionTests(unittest.TestCase):
    def test_parse_stages_defaults_dedups_and_rejects_unknown(self) -> None:
        self.assertEqual(nightly.parse_stages("all"), list(nightly.ALL_STAGES))
        self.assertEqual(
            nightly.parse_stages("static-governance, macos-tests, static-governance"),
            ["static-governance", "macos-tests"],
        )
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
                {"name": "shared-kernel", "status": "passed", "duration_sec": 5.2, "executed_count": 29}
            ],
        }
        md = nightly.render_markdown_report(summary)
        self.assertIn("Leafspan Nightly Full Regression Report (PASS)", md)
        self.assertIn("`shared-kernel`", md)

        proc = subprocess.run(
            ["python3", str(Path(__file__).resolve().parent / "run_leafspan_nightly_regression.py"), "--stages", "static-governance,shared-kernel", "--dry-run"],
            capture_output=True,
            text=True,
            check=True,
        )
        payload = json.loads(proc.stdout)
        self.assertTrue(payload["dry_run"])
        self.assertEqual(payload["stages"], ["static-governance", "shared-kernel"])


if __name__ == "__main__":
    unittest.main()
