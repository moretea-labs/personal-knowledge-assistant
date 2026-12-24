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
}
