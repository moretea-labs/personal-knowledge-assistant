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

    func testActivePrefixQueryListsAllForBareSlashAndFiltersByPrefix() {
        let bare = "/"
        let bareQuery = LeafspanSlashCommandParser.activePrefixQuery(in: bare, caretUTF16Offset: 1)
        XCTAssertEqual(bareQuery?.suggestions.count, LeafspanSlashCommand.allCases.count)

        let filtered = "Note /ca"
        let filteredQuery = LeafspanSlashCommandParser.activePrefixQuery(
            in: filtered,
            caretUTF16Offset: (filtered as NSString).length
        )
        XCTAssertEqual(filteredQuery?.suggestions, [.interactiveCanvas])
        XCTAssertEqual(filteredQuery?.tokenRangeUTF16, NSRange(location: 5, length: 3))

        let urlText = "https://example.com/c"
        XCTAssertNil(LeafspanSlashCommandParser.activePrefixQuery(in: urlText, caretUTF16Offset: (urlText as NSString).length))
    }

    func testMatchesTableAndMathSlashCommands() {
        let tableText = "/table"
        let tableMatch = LeafspanSlashCommandParser.match(in: tableText, caretUTF16Offset: (tableText as NSString).length)
        XCTAssertEqual(tableMatch?.command, .table)
        XCTAssertTrue(tableMatch?.command.expansionSnippet(chinese: false)?.contains("| Column 1 |") == true)
        XCTAssertTrue(tableMatch?.command.expansionSnippet(chinese: true)?.contains("| 列 1 |") == true)

        let mathText = "Formula /math"
        let mathMatch = LeafspanSlashCommandParser.match(in: mathText, caretUTF16Offset: (mathText as NSString).length)
        XCTAssertEqual(mathMatch?.command, .mathBlock)
        XCTAssertEqual(mathMatch?.command.expansionSnippet(chinese: false), "$$\nE = mc^2\n$$")
    }
}
