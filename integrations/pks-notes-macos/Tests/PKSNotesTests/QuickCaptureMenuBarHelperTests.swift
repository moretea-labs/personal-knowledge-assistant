import XCTest
@testable import PKSNotes

final class QuickCaptureMenuBarHelperTests: XCTestCase {
    func testFormatClipboardMarkdownReturnsNilForEmptyOrWhitespace() {
        XCTAssertNil(QuickCaptureClipboardHelper.formatClipboardMarkdown(nil))
        XCTAssertNil(QuickCaptureClipboardHelper.formatClipboardMarkdown(""))
        XCTAssertNil(QuickCaptureClipboardHelper.formatClipboardMarkdown("   \n\t  "))
    }

    func testFormatClipboardMarkdownWrapsSingleURLAsLink() {
        let clip = QuickCaptureClipboardHelper.formatClipboardMarkdown("  https://example.com/article?id=1  ")
        XCTAssertEqual(clip?.isURL, true)
        XCTAssertEqual(clip?.tags, ["clip", "link"])
        XCTAssertEqual(clip?.body, "[example.com](https://example.com/article?id=1)")
    }

    func testFormatClipboardMarkdownNormalizesCRLFForPlainText() {
        let clip = QuickCaptureClipboardHelper.formatClipboardMarkdown("Line 1\r\nLine 2\rLine 3\r\n")
        XCTAssertEqual(clip?.isURL, false)
        XCTAssertEqual(clip?.tags, ["clip"])
        XCTAssertEqual(clip?.body, "Line 1\nLine 2\nLine 3")
    }

    func testClipboardPreviewCollapsesWhitespaceAndTruncates() {
        XCTAssertNil(QuickCaptureClipboardHelper.clipboardPreview(from: "   \n  "))
        XCTAssertEqual(
            QuickCaptureClipboardHelper.clipboardPreview(from: "Hello\n   world\tfrom   Leafspan", maxLength: 40),
            "Hello world from Leafspan"
        )
        let truncated = QuickCaptureClipboardHelper.clipboardPreview(from: "0123456789abcdef0123456789abcdef", maxLength: 12)
        XCTAssertEqual(truncated, "0123456789a…")
    }
}
