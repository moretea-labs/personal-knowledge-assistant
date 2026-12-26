import Foundation
import XCTest
@testable import LeafspanShared

final class MarkdownRichBlocksTests: XCTestCase {
    func testPreviewCodeFenceParseSupportsIndentsAndCommonMarkInfoRules() {
        let backtick = LeafspanPreviewCodeFence.parse("   ```mermaid title")
        XCTAssertEqual(backtick?.marker, "`")
        XCTAssertEqual(backtick?.length, 3)
        XCTAssertEqual(backtick?.language, "mermaid")
        XCTAssertEqual(backtick?.infoIsEmpty, false)

        let tilde = LeafspanPreviewCodeFence.parse("~~~~  latex")
        XCTAssertEqual(tilde?.marker, "~")
        XCTAssertEqual(tilde?.length, 4)
        XCTAssertEqual(tilde?.language, "latex")
        XCTAssertEqual(tilde?.infoIsEmpty, false)

        let bare = LeafspanPreviewCodeFence.parse("```")
        XCTAssertEqual(bare?.infoIsEmpty, true)
        XCTAssertEqual(bare?.language, "")

        // Four leading spaces is an indented code block, not a fence.
        XCTAssertNil(LeafspanPreviewCodeFence.parse("    ```mermaid"))
        // Fewer than three markers is not a fence.
        XCTAssertNil(LeafspanPreviewCodeFence.parse("``mermaid"))
        // CommonMark §4.5: backtick fence info string cannot contain backticks.
        XCTAssertNil(LeafspanPreviewCodeFence.parse("```mermaid`extra"))
    }

    func testPreviewCodeFenceClosingRules() {
        guard let opening = LeafspanPreviewCodeFence.parse("````mermaid") else {
            return XCTFail("Expected valid opening fence")
        }
        XCTAssertFalse(opening.isClosed(by: "```"))
        XCTAssertFalse(opening.isClosed(by: "~~~~"))
        XCTAssertFalse(opening.isClosed(by: "````extra"))
        XCTAssertFalse(opening.isClosed(by: "    ````"))
        XCTAssertTrue(opening.isClosed(by: "````"))
        XCTAssertTrue(opening.isClosed(by: "   `````   "))
    }

    func testSplitLinesNormalizedHandlesLFAndCRLFAndLoneCR() {
        XCTAssertEqual(
            LeafspanPreviewCodeFence.splitLinesNormalized("a\nb\nc"),
            ["a", "b", "c"]
        )
        XCTAssertEqual(
            LeafspanPreviewCodeFence.splitLinesNormalized("a\r\nb\r\n"),
            ["a", "b", ""]
        )
        XCTAssertEqual(
            LeafspanPreviewCodeFence.splitLinesNormalized("a\rb\r\nc\nd"),
            ["a", "b", "c", "d"]
        )
        XCTAssertEqual(LeafspanPreviewCodeFence.splitLinesNormalized(""), [""])
    }

    func testFrontmatterBodyStartIndexHandlesBOMDelimitersAndLimits() {
        XCTAssertEqual(
            LeafspanPreviewCodeFence.frontmatterBodyStartIndex(in: [
                "\u{FEFF}---",
                "title: Test",
                "---",
                "# Heading"
            ]),
            3
        )
        XCTAssertEqual(
            LeafspanPreviewCodeFence.frontmatterBodyStartIndex(in: [
                "---",
                "tags: [a]",
                "...",
                "Body"
            ]),
            3
        )
        XCTAssertEqual(
            LeafspanPreviewCodeFence.frontmatterBodyStartIndex(in: [
                "---",
                "title: Unclosed"
            ]),
            0
        )
        XCTAssertEqual(
            LeafspanPreviewCodeFence.frontmatterBodyStartIndex(
                in: ["---", "a: 1", "b: 2", "---", "Body"],
                maxLines: 3
            ),
            0
        )
    }

    func testParserExtractsRichBlocksPreservingFrontmatterAndNonRichFences() {
        let markdown = [
            "\u{FEFF}---",
            "title: Demo",
            "---",
            "Intro",
            "```mermaid",
            "flowchart TD",
            "  A --> B",
            "```",
            "````markdown",
            "```mermaid",
            "  inside markdown fence",
            "```",
            "````",
            "~~~~katex",
            "E = mc^2",
            "~~~~",
            "```math",
            "unclosed"
        ].joined(separator: "\r\n")

        let segments = LeafspanMarkdownRichBlockParser.segments(in: markdown)
        XCTAssertEqual(segments.map(\.id), Array(0..<segments.count))
        XCTAssertEqual(segments.count, 5)

        guard case .markdown(_, let leading) = segments[0] else {
            return XCTFail("Expected leading markdown segment")
        }
        XCTAssertTrue(leading.contains("title: Demo"))
        XCTAssertTrue(leading.contains("Intro"))

        guard case .rich(let mermaid) = segments[1] else {
            return XCTFail("Expected mermaid rich block")
        }
        XCTAssertEqual(mermaid.kind, .mermaid)
        XCTAssertEqual(mermaid.source, "flowchart TD\n  A --> B")

        guard case .markdown(_, let middle) = segments[2] else {
            return XCTFail("Expected nested markdown code fence to stay markdown")
        }
        XCTAssertTrue(middle.contains("````markdown"))
        XCTAssertTrue(middle.contains("inside markdown fence"))

        guard case .rich(let math) = segments[3] else {
            return XCTFail("Expected katex rich block")
        }
        XCTAssertEqual(math.kind, .math)
        XCTAssertEqual(math.source, "E = mc^2")

        guard case .markdown(_, let trailing) = segments[4] else {
            return XCTFail("Expected unclosed math fence to remain markdown")
        }
        XCTAssertTrue(trailing.contains("```math\nunclosed"))
    }

    func testCursorContextInlineCodeSpanAndEscapes() {
        XCTAssertFalse(LeafspanMarkdownCursorContext.isInsideInlineCodeSpan(in: "plain text"))
        XCTAssertTrue(LeafspanMarkdownCursorContext.isInsideInlineCodeSpan(in: "let x = `foo"))
        XCTAssertFalse(LeafspanMarkdownCursorContext.isInsideInlineCodeSpan(in: "let x = `foo` "))
        XCTAssertTrue(LeafspanMarkdownCursorContext.isInsideInlineCodeSpan(in: "``foo ` bar"))
        XCTAssertFalse(LeafspanMarkdownCursorContext.isInsideInlineCodeSpan(in: "``foo ` bar`` "))
        XCTAssertFalse(LeafspanMarkdownCursorContext.isInsideInlineCodeSpan(in: #"\`not code"#))
        XCTAssertTrue(LeafspanMarkdownCursorContext.isInsideInlineCodeSpan(in: #"\\`is code"#))
    }

    func testCursorContextFrontmatterAndCodeFenceProtection() {
        let text = "\u{FEFF}---\ntitle: Note\n---\nOutside\n```mermaid\nA --> B\n```\nAfter\n"
        let ns = text as NSString

        let protected = LeafspanMarkdownCursorContext.protectedLineStartsUTF16(
            in: ns,
            upToUTF16: ns.length
        )
        let titleLine = ns.range(of: "title: Note").location
        let outsideLine = ns.range(of: "Outside").location
        let openFenceLine = ns.range(of: "```mermaid").location
        let bodyLine = ns.range(of: "A --> B").location
        let closeFenceLine = ns.range(of: "```\nAfter").location
        let afterLine = ns.range(of: "After").location

        XCTAssertTrue(protected.contains(0))
        XCTAssertTrue(protected.contains(titleLine))
        XCTAssertFalse(protected.contains(outsideLine))
        XCTAssertTrue(protected.contains(openFenceLine))
        XCTAssertTrue(protected.contains(bodyLine))
        XCTAssertTrue(protected.contains(closeFenceLine))
        XCTAssertFalse(protected.contains(afterLine))

        XCTAssertTrue(
            LeafspanMarkdownCursorContext.isCaretInFrontmatterOrCodeFence(
                in: ns,
                caretUTF16Offset: titleLine,
                currentLineStartUTF16: titleLine,
                currentLinePrefix: ""
            )
        )
        XCTAssertFalse(
            LeafspanMarkdownCursorContext.isCaretInFrontmatterOrCodeFence(
                in: ns,
                caretUTF16Offset: outsideLine,
                currentLineStartUTF16: outsideLine,
                currentLinePrefix: "Out"
            )
        )
        XCTAssertTrue(
            LeafspanMarkdownCursorContext.isCaretInFrontmatterOrCodeFence(
                in: ns,
                caretUTF16Offset: bodyLine,
                currentLineStartUTF16: bodyLine,
                currentLinePrefix: "A "
            )
        )
        XCTAssertFalse(
            LeafspanMarkdownCursorContext.isCaretInFrontmatterOrCodeFence(
                in: ns,
                caretUTF16Offset: afterLine,
                currentLineStartUTF16: afterLine,
                currentLinePrefix: "Aft"
            )
        )
        XCTAssertTrue(
            LeafspanMarkdownCursorContext.protectedLineStartsUTF16(in: ns, upToUTF16: 0).isEmpty
        )
    }
}
