import XCTest
@testable import LeafspanShared

final class MarkdownLeafnoteEmbedsTests: XCTestCase {
    func testRewritesWikiLeafnoteEmbedsWithCaptionAnchorAndCJKPaths() {
        let input = """
        Intro text.

        ![[04-产品思考流程.leafnote]]
        ![[diagrams/Flow Chart.leafnote#page-2|Architecture Overview]]
        ![[Notes.md]]
        """

        let output = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: input)

        XCTAssertTrue(output.contains("![04-产品思考流程](04-%E4%BA%A7%E5%93%81%E6%80%9D%E8%80%83%E6%B5%81%E7%A8%8B.leafnote)"))
        XCTAssertTrue(output.contains("![Architecture Overview](diagrams/Flow%20Chart.leafnote#page-2)"))
        // Non-leafnote wikilinks remain untouched.
        XCTAssertTrue(output.contains("![[Notes.md]]"))
    }

    func testPreservesCodeBlocksAndInlineCodeSpans() {
        let input = """
        Inline `![[Inline.leafnote]]` should stay literal.

        ```markdown
        ![[Fenced.leafnote]]
        ```

        ![[Real.leafnote#page=3]]
        """

        let output = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: input)
        XCTAssertTrue(output.contains("`![[Inline.leafnote]]`"))
        XCTAssertTrue(output.contains("![[Fenced.leafnote]]"))
        XCTAssertTrue(output.contains("![Real](Real.leafnote#page=3)"))
    }

    func testParsesPageIndexFromFragments() {
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: nil), 0)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "page-1"), 0)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "page-3"), 2)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "page=2"), 1)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "p4"), 3)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "invalid"), 0)
    }
}
