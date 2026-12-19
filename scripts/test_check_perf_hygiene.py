import tempfile
import unittest
from pathlib import Path

from check_perf_hygiene import extract_balanced_animation_call, scan_swift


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


if __name__ == "__main__":
    unittest.main()
