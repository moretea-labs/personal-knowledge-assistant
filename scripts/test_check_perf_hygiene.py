import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from check_perf_hygiene import (
    extract_balanced_animation_call,
    sanitize_swift_lines,
    sanitize_ts_lines,
    scan_swift,
    scan_ts,
    should_scan_swift_rel,
)


class PerfHygieneAnimationTests(unittest.TestCase):
    def _scan_text(self, swift_src: str) -> list[tuple[str, int, str]]:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "Sample.swift"
            p.write_text(swift_src, encoding="utf-8")
            return scan_swift(p)

    def test_bounded_animation_with_nested_parens_not_flagged(self) -> None:
        src = """
struct DemoView: View {
    var body: some View {
        Text("Hi")
            .animation(.easeOut(duration: 0.14), value: isHovering)
            .animation(.spring(response: 0.2, dampingFraction: 0.88), value: isExpanded)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: expanded)
            .animation(.easeOut(duration: 0.16), value: a || b)
            .animation(.easeOut(duration: 0.2), body: { $0.opacity(1) })
            .animation(.easeOut(duration: 0.2)) { content in
                content.opacity(1)
            }
    }
}
"""
        findings = [f for f in self._scan_text(src) if f[0] == "UNBOUNDED_ANIMATION_MODIFIER"]
        self.assertEqual(findings, [])

    def test_bounded_multiline_animation_not_flagged(self) -> None:
        src = """
struct DemoView: View {
    var body: some View {
        Text("Hi")
            .animation(
                .spring(response: 0.28, dampingFraction: 0.88),
                value: workspace.selectedDocument != nil
            )
    }
}
"""
        findings = [f for f in self._scan_text(src) if f[0] == "UNBOUNDED_ANIMATION_MODIFIER"]
        self.assertEqual(findings, [])

    def test_unbounded_animation_still_flagged(self) -> None:
        src = """
struct DemoView: View {
    var body: some View {
        Text("Hi")
            .animation(.default)
            .animation(.easeOut(duration: 0.14))
            .animation(nil)
            .animation(
                .spring(response: 0.2, dampingFraction: 0.88)
            )
    }
}
"""
        findings = [f for f in self._scan_text(src) if f[0] == "UNBOUNDED_ANIMATION_MODIFIER"]
        self.assertEqual([f[1] for f in findings], [5, 6, 7, 8])

    def test_nested_value_label_or_string_decoy_still_flagged(self) -> None:
        src = """
struct DemoView: View {
    var body: some View {
        Text("Hi")
            .animation(makeCurve(value: 0.5))
            .animation(curve("a) value: fake"))
            .animation(.default) // perf-hygiene:ignore
    }
}
"""
        findings = [f for f in self._scan_text(src) if f[0] == "UNBOUNDED_ANIMATION_MODIFIER"]
        self.assertEqual([f[1] for f in findings], [5, 6])

    def test_extract_balanced_animation_call_handles_block_comments(self) -> None:
        lines = [
            "    .animation(.easeOut(duration: 0.2) /* ) */, value: flag)",
        ]
        col = lines[0].index("(")
        extracted = extract_balanced_animation_call(lines, 0, col)
        self.assertIsNotNone(extracted)
        top_level, _, has_trailing = extracted
        self.assertIn("value:", top_level)
        self.assertFalse(has_trailing)

    def test_nested_block_comments_and_commented_trailing_closure(self) -> None:
        src = """
struct DemoView: View {
    var body: some View {
        Text("Hi")
            .animation(.easeOut(duration: 0.2) /* outer /* inner ) */ still comment */, value: flag)
            .animation(.easeOut(duration: 0.2)) /* iOS 17 */ { content in
                content.opacity(1)
            }
            .animation(.easeOut(duration: 0.2))
            { content in
                content.opacity(1)
            }
    }
}
"""
        findings = [f for f in self._scan_text(src) if f[0] == "UNBOUNDED_ANIMATION_MODIFIER"]
        self.assertEqual(findings, [])

    def test_comments_and_string_literals_do_not_cause_false_positives_or_misses(self) -> None:
        src = """
struct DemoView: View {
    var body: some View {
        /* .animation(.default)
           Task { doWork() }
           DispatchSemaphore(value: 0)
        */
        let decoy = ".animation(.default)"
        Text("https://example.com").animation(.default)
    }
}
"""
        findings = self._scan_text(src)
        self.assertEqual([(f[0], f[1]) for f in findings], [("UNBOUNDED_ANIMATION_MODIFIER", 9)])

    def test_sanitize_swift_lines_preserves_column_offsets(self) -> None:
        raw = [
            'Text("https://example.com").animation(.default)',
            "/* outer /* inner */ still */ .animation(.default)",
        ]
        sanitized = sanitize_swift_lines(raw)
        self.assertEqual([len(x) for x in sanitized], [len(x) for x in raw])
        self.assertEqual(sanitized[0].index(".animation("), raw[0].index(".animation("))
        self.assertEqual(sanitized[1].index(".animation("), raw[1].index(".animation("))

    def test_should_scan_swift_rel_excludes_offline_scripts_and_tests(self) -> None:
        self.assertFalse(should_scan_swift_rel("integrations/pks-notes-macos/scripts/generate-app-icon.swift"))
        self.assertFalse(should_scan_swift_rel("integrations/leafspan-shared/Tests/FooTests.swift"))
        self.assertFalse(should_scan_swift_rel("integrations/pks-notes-macos/.build/checkouts/Foo.swift"))
        self.assertTrue(should_scan_swift_rel("integrations/pks-notes-macos/Sources/PKSNotes/PKSNotesApp.swift"))

    def test_swift_extended_raw_strings_handled_without_false_positives_or_misses(self) -> None:
        src = '''
struct DemoView: View {
    var body: some View {
        let decoy1 = #"fake \\" .animation(.default) // still string"#
        let decoy2 = #"""
            .animation(.default)
            Task { work() }
        """#
        Text(#"https://example.com \\"quoted\\""#).animation(.default)
    }
}
'''
        findings = self._scan_text(src)
        self.assertEqual([(f[0], f[1]) for f in findings], [("UNBOUNDED_ANIMATION_MODIFIER", 9)])

    def test_scan_ts_sanitizes_comments_strings_and_templates(self) -> None:
        ts_src = """
/* execSync("commented-out")
   spawnSync("also-commented")
*/
const decoy1 = "execSync('in-double-quotes')";
const decoy2 = 'execFileSync("in-single-quotes")';
const decoy3 = `multiline
execSync("in-template")
`;
const url = "https://example.com"; execSync("ls");
const ignored = spawnSync("ls"); // perf-hygiene:ignore
"""
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "sample.ts"
            p.write_text(ts_src, encoding="utf-8")
            findings = scan_ts(p)
        self.assertEqual([(f[0], f[1]) for f in findings], [("SYNC_CHILD_PROCESS_IN_RUNTIME", 10)])
        sanitized = sanitize_ts_lines(['const u = "https://a.b"; execSync("ls")'])
        self.assertEqual(sanitized[0].index("execSync("), 'const u = "https://a.b"; execSync("ls")'.index("execSync("))


    def test_swift_string_interpolation_with_nested_strings_and_urls(self) -> None:
        src = '''
struct DemoView: View {
    var body: some View {
        let decoy = "prefix \\(label(".animation(.default)")) suffix"
        let rawDecoy = #"raw \\(label(".animation(.default)")) \\#(label("https://a.b"))"#
        Text("\\(url("https://example.com"))").animation(.default)
        Text(#"\\#(url("https://example.com"))"#).animation(.default)
    }
}
'''
        findings = self._scan_text(src)
        self.assertEqual(
            [(f[0], f[1]) for f in findings],
            [("UNBOUNDED_ANIMATION_MODIFIER", 6), ("UNBOUNDED_ANIMATION_MODIFIER", 7)],
        )

    def test_ts_template_interpolation_detects_live_sync_calls_and_ignores_nested_decoys(self) -> None:
        ts_src = """
const safe = `decoy ${"execSync('in-str')"} and ${`nested execSync('in-tpl')`} and ${"}"}`;
const live = `output: ${execSync("ls")}`;
const after = `${"https://example.com"}`; spawnSync("pwd");
"""
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "interp.ts"
            p.write_text(ts_src, encoding="utf-8")
            findings = scan_ts(p)
        self.assertEqual(
            [(f[0], f[1]) for f in findings],
            [
                ("SYNC_CHILD_PROCESS_IN_RUNTIME", 3),
                ("SYNC_CHILD_PROCESS_IN_RUNTIME", 4),
            ],
        )

    def test_swift_single_line_raw_string_with_quotes_not_treated_as_multiline(self) -> None:
        src = '''
struct DemoView: View {
    func fallback() -> String {
        return #""""#
    }
    var body: some View {
        Text("Hi").animation(.default)
    }
}
'''
        findings = self._scan_text(src)
        self.assertEqual([(f[0], f[1]) for f in findings], [("UNBOUNDED_ANIMATION_MODIFIER", 7)])

    def test_ts_regex_literal_with_quotes_does_not_swallow_following_code(self) -> None:
        ts_src = """
const cleaned = s.replace(/[\\\\/:*?"<>|]/g, "-"); execSync("ls");
const ratio = total / count; const after = "ok"; spawnSync("pwd");
"""
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "regex.ts"
            p.write_text(ts_src, encoding="utf-8")
            findings = scan_ts(p)
        self.assertEqual(
            [(f[0], f[1]) for f in findings],
            [
                ("SYNC_CHILD_PROCESS_IN_RUNTIME", 2),
                ("SYNC_CHILD_PROCESS_IN_RUNTIME", 3),
            ],
        )

    def test_custom_scroller_requires_overlay_compatibility(self) -> None:
        bad = """
private final class BadScroller: NSScroller {
    override func drawKnob() {}
}
"""
        good = """
private final class GoodScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override func drawKnob() {}
}
"""
        self.assertEqual(
            [(f[0], f[1]) for f in self._scan_text(bad)],
            [("CUSTOM_SCROLLER_MISSING_OVERLAY_COMPAT", 2)],
        )
        self.assertEqual(self._scan_text(good), [])

    def test_scroll_visible_offset_forbids_character_index_for_insertion_hittest(self) -> None:
        bad = """
func updateVisiblePosition(in textView: NSTextView) -> Int {
    let visible = textView.visibleRect
    return textView.characterIndexForInsertion(at: NSPoint(x: 1, y: visible.minY + 24))
}
"""
        good = """
func dropLocation(in textView: NSTextView, viewPoint: NSPoint) -> Int {
    return textView.characterIndexForInsertion(at: viewPoint)
}
"""
        self.assertEqual(
            [(f[0], f[1]) for f in self._scan_text(bad)],
            [("SCROLL_HITTEST_IN_VISIBLE_OFFSET", 4)],
        )
        self.assertEqual(self._scan_text(good), [])

    def test_shadow_on_clipped_content_host_is_flagged_unless_in_static_background(self) -> None:
        bad = """
struct Shell: View {
    var body: some View {
        DocumentContentInvalidationHost(state: state) { EmptyView() }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.black) }
            .shadow(color: .black.opacity(0.1), radius: 6, y: 1)
    }
}
"""
        good = """
struct Shell: View {
    var body: some View {
        DocumentContentInvalidationHost(state: state) { EmptyView() }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.white)
                    .shadow(color: .black.opacity(0.1), radius: 6, y: 1)
            }
    }
}
"""
        self.assertEqual(
            [(f[0], f[1]) for f in self._scan_text(bad)],
            [("SHADOW_ON_CLIPPED_CONTENT_HOST", 7)],
        )
        self.assertEqual(self._scan_text(good), [])


if __name__ == "__main__":
    unittest.main()
