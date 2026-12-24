import XCTest
@testable import PKSNotes

final class MindMapLinkScannerReferenceGuardTests: XCTestCase {
    func testReferenceLinksIgnoreInlineCodeAndEscapedBrackets() {
        let markdown = """
        # Notes
        - `[Code Ref][doc]` and \\[Escaped Ref][doc] and [Real Ref][doc]

        [doc]: /papers/doc.pdf
        """

        let occurrences = MindMapOutline.linkOccurrences(in: markdown)
        XCTAssertEqual(occurrences.map(\.link.label), ["Real Ref"])
        XCTAssertEqual(occurrences.map(\.link.target), ["/papers/doc.pdf"])
    }

    func testReferenceStyleImagesRespectIncludeImagesFlag() {
        let markdown = """
        # Gallery
        - ![Diagram][img] and [Spec][doc]

        [img]: /assets/diagram.png
        [doc]: /docs/spec.pdf
        """

        let withoutImages = MindMapOutline.linkOccurrences(in: markdown, includeImages: false)
        XCTAssertEqual(withoutImages.map(\.link.label), ["Spec"])
        XCTAssertEqual(withoutImages.map(\.link.target), ["/docs/spec.pdf"])

        let withImages = MindMapOutline.linkOccurrences(in: markdown, includeImages: true)
        XCTAssertEqual(withImages.map(\.link.label), ["Diagram", "Spec"])
        XCTAssertEqual(withImages.map(\.link.target), ["/assets/diagram.png", "/docs/spec.pdf"])
    }

    func testAppendMarkdownLinkToNodeBodyRejectsNewlinesAndInvalidNodeIDs() {
        let source = "# Root\n- Topic\n"
        XCTAssertNil(MindMapLinkScanner.appendMarkdownLinkToNodeBody("[A](a.md)\r# Injected", in: source, nodeID: 1))
        XCTAssertNil(MindMapLinkScanner.appendMarkdownLinkToNodeBody("[A](a.md)\u{2028}Extra", in: source, nodeID: 1))
        XCTAssertNil(MindMapLinkScanner.appendMarkdownLinkToNodeBody("[A](a.md)\nExtra", in: source, nodeID: 1))
        XCTAssertNil(MindMapLinkScanner.appendMarkdownLinkToNodeBody("[A](a.md)", in: source, nodeID: -1))
        XCTAssertNil(MindMapLinkScanner.appendMarkdownLinkToNodeBody("[A](a.md)", in: source, nodeID: 99))

        let appended = MindMapLinkScanner.appendMarkdownLinkToNodeBody("[A](a.md)", in: source, nodeID: 1)
        XCTAssertEqual(appended, "# Root\n- Topic\n\n  [A](a.md)\n\n\n")
        XCTAssertEqual(MindMapLinkScanner.appendMarkdownLinkToNodeBody("[A](a.md)", in: appended!, nodeID: 1), appended)
    }

    func testAppendBlockToNodeBodyNormalizesCarriageReturnsAndUnicodeNewlines() {
        let source = "# Root\n- Topic\n"
        let updated = MindMapLinkScanner.appendBlockToNodeBody("Line 1\rLine 2\r\nLine 3\u{2028}Line 4\u{2029}Line 5", in: source, nodeID: 1)
        XCTAssertEqual(updated, "# Root\n- Topic\n\n  Line 1\n  Line 2\n  Line 3\n  Line 4\n  Line 5\n\n\n")
        XCTAssertFalse(updated?.contains("\r") ?? true)
        XCTAssertFalse(updated?.contains("\u{2028}") ?? true)
        XCTAssertFalse(updated?.contains("\u{2029}") ?? true)
    }

    func testRetargetLinksRejectsCRLFAndUnicodeNewlinesInNewTarget() {
        let source = "# Root\n- [Spec](old.pdf) and [[old.pdf]]\n"
        XCTAssertNil(MindMapLinkScanner.retargetLinks(in: source, from: "old.pdf", to: "new\n.pdf"))
        XCTAssertNil(MindMapLinkScanner.retargetLinks(in: source, from: "old.pdf", to: "new\r.pdf"))
        XCTAssertNil(MindMapLinkScanner.retargetLinks(in: source, from: "old.pdf", to: "new\u{2028}.pdf"))
        XCTAssertNil(MindMapLinkScanner.retargetLinks(in: source, from: "old.pdf", to: "new\u{2029}.pdf"))
        XCTAssertEqual(
            MindMapLinkScanner.retargetLinks(in: source, from: "old.pdf", to: "new.pdf"),
            "# Root\n- [Spec](new.pdf) and [[new.pdf|old.pdf]]\n"
        )
    }

    func testAppendWikiLinkGuardsUnicodeNewlines() {
        let source = "# Root\n- Topic"
        XCTAssertNil(MindMapLinkScanner.appendWikiLink(in: source, nodeID: 1, target: "Note\u{2028}Bad", label: "Label"))
        XCTAssertNil(MindMapLinkScanner.appendWikiLink(in: source, nodeID: 1, target: "Note\rBad", label: "Label"))
        XCTAssertEqual(
            MindMapLinkScanner.appendWikiLink(in: source, nodeID: 1, target: "SafeNote", label: "Bad\u{2028}Label"),
            "# Root\n- Topic [[SafeNote]]"
        )
        XCTAssertEqual(
            MindMapLinkScanner.appendWikiLink(in: source, nodeID: 1, target: "SafeNote", label: "Bad\rLabel"),
            "# Root\n- Topic [[SafeNote]]"
        )
    }

    func testRenameInlineTitleRejectsCRLFAndUnicodeNewlines() {
        let source = "# Root\n- [Spec](old.pdf)\n"
        XCTAssertNil(MindMapLinkScanner.renameInlineTitle(in: source, nodeID: 1, to: "Bad\nLabel"))
        XCTAssertNil(MindMapLinkScanner.renameInlineTitle(in: source, nodeID: 1, to: "Bad\rLabel"))
        XCTAssertNil(MindMapLinkScanner.renameInlineTitle(in: source, nodeID: 1, to: "Bad\u{2028}Label"))
        XCTAssertNil(MindMapLinkScanner.renameInlineTitle(in: source, nodeID: 1, to: "Bad\u{2029}Label"))
        XCTAssertEqual(
            MindMapLinkScanner.renameInlineTitle(in: source, nodeID: 1, to: "Good Label"),
            "# Root\n- [Good Label](old.pdf)\n"
        )

        let wikiSource = "# Root\r\n- [[old.pdf]]\r\n"
        XCTAssertNil(MindMapLinkScanner.renameInlineTitle(in: wikiSource, nodeID: 1, to: "Bad\u{2028}Label"))
        XCTAssertEqual(
            MindMapLinkScanner.renameInlineTitle(in: wikiSource, nodeID: 1, to: "Good Label"),
            "# Root\r\n- [[old.pdf|Good Label]]\r\n"
        )
    }

    func testCRLFCodeFenceClosesSoLinksAfterFenceAreScannedAndNotMarkedAsCode() {
        let markdown = [
            "# Notes",
            "```markdown",
            "[Hidden](hidden.md)",
            "```",
            "- [Visible](visible.md) and [[Target]]"
        ].joined(separator: "\r\n") + "\r\n"

        let occurrences = MindMapLinkScanner.linkOccurrences(in: markdown)
        XCTAssertEqual(occurrences.map(\.link.target), ["Target", "visible.md"])

        let visibleRange = (markdown as NSString).range(of: "[Visible](visible.md)")
        XCTAssertNotEqual(visibleRange.location, NSNotFound)
        XCTAssertFalse(MindMapLinkScanner.isInsideCode(in: markdown, at: visibleRange.location))

        let hiddenRange = (markdown as NSString).range(of: "[Hidden](hidden.md)")
        XCTAssertNotEqual(hiddenRange.location, NSNotFound)
        XCTAssertTrue(MindMapLinkScanner.isInsideCode(in: markdown, at: hiddenRange.location))
    }
}
