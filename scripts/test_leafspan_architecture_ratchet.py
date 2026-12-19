import tempfile
import unittest
from pathlib import Path

from check_leafspan_architecture_ratchet import (
    DEFAULT_LIMITS,
    evaluate_ratchet,
    scan_repository,
    strip_comments_and_strings,
)


class ArchitectureRatchetTests(unittest.TestCase):
    def test_strip_comments_and_strings_ignores_braces_in_strings_and_comments(self) -> None:
        src = (
            'let s = "{ not a brace }"\n'
            '/* nested /* comment } */ still comment */\n'
            'struct Real {\n'
            '    // comment {\n'
            '    let x = 1\n'
            '}\n'
        )
        lines = strip_comments_and_strings(src, "swift")
        self.assertEqual(len(lines), 7)
        self.assertNotIn("{", lines[0])
        self.assertNotIn("}", lines[1])
        self.assertIn("struct Real {", lines[2])
        self.assertNotIn("{", lines[3])

    def test_extension_evasion_is_caught_by_logical_type_aggregation(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            mod_dir = root / "integrations/pks-notes-macos/Sources/PKSNotes"
            mod_dir.mkdir(parents=True)

            # Split one logical type across two files using extension: 450 + 450 = 900 > 800 hard limit
            body_a = "\n".join(f"    let a{i} = {i}" for i in range(448))
            body_b = "\n".join(f"    func b{i}() -> Int {{ {i} }}" for i in range(448))
            (mod_dir / "Giant.swift").write_text(f"final class Giant {{\n{body_a}\n}}\n", encoding="utf-8")
            (mod_dir / "Giant+Extra.swift").write_text(f"extension Giant {{\n{body_b}\n}}\n", encoding="utf-8")

            scan = scan_repository(root, limits=DEFAULT_LIMITS)
            self.assertIn("PKSNotes::Giant", scan["type_violations"])
            self.assertGreater(scan["type_violations"]["PKSNotes::Giant"]["code_lines"], 800)
            self.assertEqual(scan["type_violations"]["PKSNotes::Giant"]["extensions"], 1)

    def test_shared_forbidden_ui_import_fails_ratchet(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            shared_dir = root / "integrations/leafspan-shared/Sources/LeafspanShared"
            shared_dir.mkdir(parents=True)
            (shared_dir / "Bad.swift").write_text("import AppKit\nstruct Bad {}\n", encoding="utf-8")

            scan = scan_repository(root, limits=DEFAULT_LIMITS)
            passed, errors, _ = evaluate_ratchet(
                scan,
                {"file_violations": {}, "type_violations": {}, "method_violations": {}, "exceptions": []},
            )
            self.assertFalse(passed)
            self.assertTrue(any("[IMPORT]" in e and "AppKit" in e for e in errors))

    def test_ratchet_allows_shrinking_legacy_debt_and_blocks_growth(self) -> None:
        baseline = {
            "file_violations": {"a.swift": {"code_lines": 1200, "kind": "source", "limit": 1000}},
            "type_violations": {"PKSNotes::Foo": {"code_lines": 900}},
            "method_violations": {"a.swift::Foo.bar": {"code_lines": 120, "complexity": 20}},
            "exceptions": [],
        }
        shrunk_scan = {
            "import_violations": [],
            "file_violations": {"a.swift": {"code_lines": 1150, "kind": "source", "limit": 1000}},
            "type_violations": {"PKSNotes::Foo": {"code_lines": 850, "files": ["a.swift"]}},
            "method_violations": {"a.swift::Foo.bar": {"code_lines": 110, "complexity": 18}},
        }
        passed, errors, stats = evaluate_ratchet(shrunk_scan, baseline)
        self.assertTrue(passed, errors)
        self.assertEqual(stats["debt_improvements"], 3)

        regressed_scan = {
            "import_violations": [],
            "file_violations": {"a.swift": {"code_lines": 1201, "kind": "source", "limit": 1000}},
            "type_violations": {"PKSNotes::Foo": {"code_lines": 900, "files": ["a.swift"]}},
            "method_violations": {"a.swift::Foo.bar": {"code_lines": 120, "complexity": 20}},
        }
        passed2, errors2, _ = evaluate_ratchet(regressed_scan, baseline)
        self.assertFalse(passed2)
        self.assertTrue(any("[FILE REGRESSED]" in e for e in errors2))

    def test_strip_swift_raw_single_line_quotes_and_interpolations(self) -> None:
        src = (
            'func fallback() -> String {\n'
            '    return #""""#\n'
            '}\n'
            'func interp(_ flag: Bool) -> String {\n'
            '    return "val=\\(flag ? "a{" : "b}")"\n'
            '}\n'
        )
        lines = strip_comments_and_strings(src, "swift")
        joined = "\n".join(lines)
        self.assertEqual(joined.count("{"), 2)
        self.assertEqual(joined.count("}"), 2)
        self.assertIn("func interp", lines[3])

    def test_strip_rust_raw_strings_and_char_literals(self) -> None:
        src = (
            'fn parse(c: char) -> bool {\n'
            '    let s = r#"trailing\\"#;\n'
            '    c == \'"\' || c == \'{\'\n'
            '}\n'
        )
        lines = strip_comments_and_strings(src, "rust")
        joined = "\n".join(lines)
        self.assertEqual(joined.count("{"), 1)
        self.assertEqual(joined.count("}"), 1)
        self.assertIn("fn parse", lines[0])


if __name__ == "__main__":
    unittest.main()
