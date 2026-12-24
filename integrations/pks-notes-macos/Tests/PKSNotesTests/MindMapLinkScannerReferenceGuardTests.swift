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

    func testAppendBlockToNodeBodyNormalizesCarriageReturns() {
        let source = "# Root\n- Topic\n"
        let updated = MindMapLinkScanner.appendBlockToNodeBody("Line 1\rLine 2\r\nLine 3", in: source, nodeID: 1)
        XCTAssertEqual(updated, "# Root\n- Topic\n\n  Line 1\n  Line 2\n  Line 3\n\n\n")
        XCTAssertFalse(updated?.contains("\r") ?? true)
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
}
