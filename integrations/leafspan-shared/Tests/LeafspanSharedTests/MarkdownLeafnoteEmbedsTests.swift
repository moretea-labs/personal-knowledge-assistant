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
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "p-2"), 1)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "p.5"), 4)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "3"), 2)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "page=2&zoom=1.5"), 1)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "page-0"), 0)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "-2"), 0)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "invalid"), 0)

        XCTAssertNil(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: nil))
        XCTAssertNil(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: ""))
        XCTAssertNil(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "page-0"))
        XCTAssertNil(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "-2"))
        XCTAssertNil(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "invalid"))
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "p4"), 3)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "p-2"), 1)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "p.5"), 4)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "3"), 2)
        XCTAssertEqual(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "page=2&zoom=1.5"), 1)
    }

    func testPreservesCRLFAndIsolatesFrontmatter() {
        let input = "\u{FEFF}---\r\ntitle: Study\r\ncover: ![[Cover.leafnote]]\r\n---\r\nLine 1\r\n![[Flow.leafnote]]\r\nLine 2"
        let output = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: input)

        XCTAssertEqual(
            output,
            "\u{FEFF}---\ntitle: Study\ncover: ![[Cover.leafnote]]\n---\nLine 1\n![Flow](Flow.leafnote)\nLine 2"
        )
        XCTAssertFalse(output.contains("\n\n"))
    }

    func testEnforcesCommonMarkCodeFencesAndEscapedDelimiters() {
        let input = """
        ```info`tag` ![[ShouldRewrite.leafnote]]
        ![[AlsoRewritten.leafnote]]

        ```markdown
        ```notclosing
        ![[InsideFence.leafnote]]
        ```

            ```
        ![[AfterIndentedPseudoFence.leafnote]]

        Escaped embed: \\![[Literal.leafnote]]
        Escaped tick: \\`![[RewrittenAfterTick.leafnote]]`
        Unclosed multi-tick `` ![[RewrittenAfterUnclosedTicks.leafnote]]
        """

        let output = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: input)
        XCTAssertTrue(output.contains("![ShouldRewrite](ShouldRewrite.leafnote)"))
        XCTAssertTrue(output.contains("![AlsoRewritten](AlsoRewritten.leafnote)"))
        XCTAssertTrue(output.contains("![[InsideFence.leafnote]]"))
        XCTAssertTrue(output.contains("![AfterIndentedPseudoFence](AfterIndentedPseudoFence.leafnote)"))
        XCTAssertTrue(output.contains("\\![[Literal.leafnote]]"))
        XCTAssertTrue(output.contains("\\`![RewrittenAfterTick](RewrittenAfterTick.leafnote)`"))
        XCTAssertTrue(output.contains("![RewrittenAfterUnclosedTicks](RewrittenAfterUnclosedTicks.leafnote)"))
    }

    func testEncodesParenthesesAndHashInPathsAndRecoversFromUnclosedPrefix() {
        let input = """
        ![[Flow (v2).leafnote]]
        ![[C# Notes.leafnote#page-2|C# [Flow]]]
        Prefix ![[unclosed ![[Recovered.leafnote]]
        """

        let output = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: input)
        XCTAssertTrue(output.contains("![Flow (v2)](Flow%20%28v2%29.leafnote)"))
        XCTAssertTrue(output.contains("![C# \\[Flow\\]](C%23%20Notes.leafnote#page-2)"))
        XCTAssertTrue(output.contains("Prefix ![[unclosed ![Recovered](Recovered.leafnote)"))
    }

    func testEncodesFragmentDelimitersAndHandlesCRAndOversizedFrontmatter() {
        let fragInput = "![[Flow.leafnote#section(1)[a]|Diagram]]"
        let fragOutput = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: fragInput)
        XCTAssertEqual(fragOutput, "![Diagram](Flow.leafnote#section%281%29%5Ba%5D)")

        let crInput = "\u{FEFF}---\rcover: ![[Cover.leafnote]]\r...\r![[Body.leafnote]]"
        let crOutput = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: crInput)
        XCTAssertEqual(crOutput, "\u{FEFF}---\ncover: ![[Cover.leafnote]]\n...\n![Body](Body.leafnote)")

        // Oversized (>202 lines) unclosed frontmatter block must not swallow subsequent embeds.
        let oversized = (["---", "cover: ![[Cover.leafnote]]"] + (0..<202).map { "k\($0): v" } + ["---", "![[Body.leafnote]]"]).joined(separator: "\n")
        let oversizedOutput = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: oversized)
        XCTAssertTrue(oversizedOutput.contains("cover: ![Cover](Cover.leafnote)"))
        XCTAssertTrue(oversizedOutput.contains("![Body](Body.leafnote)"))
    }

    func testPreservesAlreadyEscapedBracketsInCaption() {
        let input = #"![[Flow.leafnote|A\]B \[C\\]D]]"#
        let output = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: input)
        XCTAssertEqual(output, #"![A\]B \[C\\\]D](Flow.leafnote)"#)
    }
}
