import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_leafspan_loop_contract as loop_contract


class CheckLeafspanLoopContractTests(unittest.TestCase):
    def _create_minimal_repo(self, root: Path) -> Path:
        for rel in (
            "integrations/leafspan-shared/Sources/LeafspanShared",
            "integrations/pks-notes-macos/Sources/PKSNotes",
            "integrations/pks-notes-ipad/Sources",
            "tests",
            "docs",
        ):
            (root / rel).mkdir(parents=True, exist_ok=True)

        (root / "integrations/leafspan-shared/Sources/LeafspanShared/Shared.swift").write_text(
            'let sharedA11y = "leafspan.shared.anchor"\n', encoding="utf-8"
        )
        (root / "integrations/pks-notes-macos/Sources/PKSNotes/Mac.swift").write_text(
            'let macAnchor = "ok"\n', encoding="utf-8"
        )
        (root / "integrations/pks-notes-ipad/Sources/IPad.swift").write_text(
            'let ipadA11y = "leafspan.ipad.anchor"\n', encoding="utf-8"
        )
        (root / "tests/SharedTests.swift").write_text("func testSharedLoop() {}\n", encoding="utf-8")
        (root / "tests/MacTests.swift").write_text("func testMacLoop() {}\n", encoding="utf-8")
        (root / "tests/IPadTests.swift").write_text("func testIPadLoop() {}\n", encoding="utf-8")

        contract_path = root / "docs/LEAFSPAN-LOOP-CONTRACT.json"
        contract = {
            "schema_version": 1,
            "loops": [
                {
                    "id": "shared.loop",
                    "platform": "shared",
                    "loop_steps": ["create", "verify"],
                    "source_files": ["integrations/leafspan-shared/Sources/LeafspanShared/Shared.swift"],
                    "required_tests": [{"file": "tests/SharedTests.swift", "symbols": ["testSharedLoop"]}],
                    "required_accessibility_ids": ["leafspan.shared.anchor"],
                },
                {
                    "id": "macos.loop",
                    "platform": "macos",
                    "loop_steps": ["open"],
                    "source_files": ["integrations/pks-notes-macos/Sources/PKSNotes/Mac.swift"],
                    "required_tests": [{"file": "tests/MacTests.swift", "symbols": ["testMacLoop"]}],
                    "source_invariants": [
                        {
                            "file": "integrations/pks-notes-macos/Sources/PKSNotes/Mac.swift",
                            "must_contain": ["macAnchor"],
                            "must_not_contain": ["forbiddenSymbol"],
                        }
                    ],
                    "perf_budget_ms": {"mac_op": 10.0},
                },
                {
                    "id": "ipad.loop",
                    "platform": "ipad",
                    "loop_steps": ["tap"],
                    "source_files": ["integrations/pks-notes-ipad/Sources/IPad.swift"],
                    "required_tests": [{"file": "tests/IPadTests.swift", "symbols": ["testIPadLoop"]}],
                    "required_accessibility_ids": ["leafspan.ipad.anchor"],
                },
            ],
        }
        contract_path.write_text(json.dumps(contract), encoding="utf-8")
        return contract_path

    def test_valid_contract_passes_including_shared_a11y_lookup(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            contract_path = self._create_minimal_repo(root)
            ok, errors, summary = loop_contract.validate_contract(root, contract_path)
            self.assertTrue(ok, f"Expected pass, got errors: {errors}")
            self.assertEqual(summary["checked_accessibility_ids"], 2)
            self.assertEqual(summary["checked_source_invariants"], 2)

    def test_invalid_perf_budget_and_empty_loop_steps_are_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            contract_path = self._create_minimal_repo(root)
            data = json.loads(contract_path.read_text(encoding="utf-8"))
            data["loops"][0]["loop_steps"] = []
            data["loops"][1]["perf_budget_ms"] = {"mac_op": -5}
            contract_path.write_text(json.dumps(data), encoding="utf-8")

            ok, errors, _ = loop_contract.validate_contract(root, contract_path)
            self.assertFalse(ok)
            joined = "\n".join(errors)
            self.assertIn("loop_steps", joined)
            self.assertIn("perf_budget_ms", joined)


if __name__ == "__main__":
    unittest.main()
