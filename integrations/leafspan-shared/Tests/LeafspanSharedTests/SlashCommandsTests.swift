import XCTest
@testable import LeafspanShared

final class SlashCommandsTests: XCTestCase {
    func testMatchesSlashFlowAtStartOfLine() {
        let text = "# Notes\n/flow"
        let match = LeafspanSlashCommandParser.match(in: text, caretUTF16Offset: (text as NSString).length)
        XCTAssertEqual(match?.command, .flowchart)
        XCTAssertEqual(match?.rawToken, "/flow")
        XCTAssertEqual(match?.tokenRangeUTF16, NSRange(location: 8, length: 5))
        XCTAssertTrue(match?.command.expansionSnippet(chinese: true)?.contains("```mermaid") == true)
    }

    func testMatchesInteractiveCanvasAndWikilinkAliases() {
        let canvasText = "  /canvas"
        let canvasMatch = LeafspanSlashCommandParser.match(in: canvasText, caretUTF16Offset: (canvasText as NSString).length)
        XCTAssertEqual(canvasMatch?.command, .interactiveCanvas)

        let linkText = "See /link"
        let linkMatch = LeafspanSlashCommandParser.match(in: linkText, caretUTF16Offset: (linkText as NSString).length)
        XCTAssertEqual(linkMatch?.command, .wikilink)
        XCTAssertEqual(linkMatch?.command.expansionSnippet(chinese: false), "[[]]")
    }

    func testDoesNotTriggerInsideURLsOrPaths() {
        let urlText = "https://example.com/flow"
        XCTAssertNil(LeafspanSlashCommandParser.match(in: urlText, caretUTF16Offset: (urlText as NSString).length))

        let pathText = "docs/mindmap"
        XCTAssertNil(LeafspanSlashCommandParser.match(in: pathText, caretUTF16Offset: (pathText as NSString).length))
    }
}
