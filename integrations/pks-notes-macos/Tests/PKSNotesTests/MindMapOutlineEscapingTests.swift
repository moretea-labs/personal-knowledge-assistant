import XCTest
@testable import PKSNotes

final class MindMapOutlineEscapingTests: XCTestCase {
    func testEscapeInlineTextEscapesOnlyLeadingOrderedListDelimiter() {
        XCTAssertEqual(
            MindMapOutline.escapeInlineText("1. Hello (world). Done."),
            "1\\. Hello (world). Done."
        )
        XCTAssertEqual(
            MindMapOutline.escapeInlineText("12) First item. Second sentence (note)."),
            "12\\) First item. Second sentence (note)."
        )
    }

    func testEscapeInlineTextPreservesRegularPeriodsAndParens() {
        XCTAssertEqual(
            MindMapOutline.escapeInlineText("Hello (world)."),
            "Hello (world)."
        )
        XCTAssertEqual(
            MindMapOutline.escapeInlineText("1234567890. Not a CommonMark list."),
            "1234567890. Not a CommonMark list."
        )
    }

    func testEscapeInlineTextEscapesEntitiesAngleBracketsAndNewlines() {
        XCTAssertEqual(
            MindMapOutline.escapeInlineText("<b>&amp;</b>\nNext"),
            "&lt;b&gt;&amp;amp;&lt;/b&gt; Next"
        )
    }
}
