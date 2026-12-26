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

    func testEscapeInlineTextNormalizesCRLFAndUnicodeNewlines() {
        XCTAssertEqual(
            MindMapOutline.escapeInlineText("Line 1\r\nLine 2"),
            "Line 1 Line 2"
        )
        XCTAssertEqual(
            MindMapOutline.escapeInlineText("1.\r\nFirst item"),
            "1\\. First item"
        )
        XCTAssertEqual(
            MindMapOutline.escapeInlineText("A\u{2028}B\u{2029}C\u{0085}D\u{000B}E\u{000C}F\rG"),
            "A B C D E F G"
        )
    }

    func testMarkdownLinkLabelEscapesAndDecodesSingleLayerOnly() {
        let raw = "Spec & Notes [v1] <draft>"
        let escaped = MindMapOutline.escapeMarkdownLinkLabel(raw)
        XCTAssertEqual(escaped, "Spec &amp; Notes &#91;v1&#93; &lt;draft&gt;")
        XCTAssertEqual(MindMapOutline.displayMarkdownLinkLabel(escaped), raw)

        let literalEntity = "literal &amp; file"
        let escapedLiteral = MindMapOutline.escapeMarkdownLinkLabel(literalEntity)
        XCTAssertEqual(escapedLiteral, "literal &amp;amp; file")
        XCTAssertEqual(MindMapOutline.displayMarkdownLinkLabel(escapedLiteral), literalEntity)

        XCTAssertEqual(MindMapOutline.displayMarkdownLinkLabel("&unknown; text"), "&unknown; text")
        XCTAssertEqual(MindMapOutline.displayMarkdownLinkLabel("&&amp;"), "&&")
    }

    func testMarkdownLinkLabelNormalizesCRLFAndUnicodeNewlines() {
        let raw = "Spec\r\n& Notes\u{2028}[v1]\n<draft>\u{2029}End\rNow\u{0085}VT\u{000B}FF\u{000C}Ok"
        let escaped = MindMapOutline.escapeMarkdownLinkLabel(raw)
        XCTAssertEqual(escaped, "Spec &amp; Notes &#91;v1&#93; &lt;draft&gt; End Now VT FF Ok")
        XCTAssertFalse(escaped.contains(where: \.isNewline))
        XCTAssertFalse(escaped.contains("  "))
    }
}
