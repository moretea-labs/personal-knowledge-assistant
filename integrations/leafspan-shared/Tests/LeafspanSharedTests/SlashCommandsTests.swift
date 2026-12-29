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
        XCTAssertEqual(filteredQuery?.suggestions, [.callout, .interactiveCanvas])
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
        XCTAssertEqual(mathMatch?.command.expansionSnippet(chinese: false), "$$\n\n$$")
        XCTAssertEqual(mathMatch?.command.expansionPayload(language: .japanese)?.caretOffsetUTF16, 3)
    }

    func testTrilingualTitlesAndLocalizedKeywordQueries() {
        for command in LeafspanSlashCommand.allCases {
            XCTAssertFalse(command.localizedTitle(language: .english).isEmpty)
            XCTAssertFalse(command.localizedTitle(language: .simplifiedChinese).isEmpty)
            XCTAssertFalse(command.localizedTitle(language: .japanese).isEmpty)
        }

        let jaHeadingQuery = LeafspanSlashCommandParser.activePrefixQuery(
            in: "メモ /見出し",
            caretUTF16Offset: ("メモ /見出し" as NSString).length,
            language: .japanese
        )
        XCTAssertEqual(jaHeadingQuery?.suggestions, [.heading1, .heading2, .heading3])

        let jaMathQuery = LeafspanSlashCommandParser.activePrefixQuery(
            in: "/数式",
            caretUTF16Offset: ("/数式" as NSString).length,
            language: .japanese
        )
        XCTAssertEqual(jaMathQuery?.suggestions, [.mathBlock])

        let zhTableQuery = LeafspanSlashCommandParser.activePrefixQuery(
            in: "/表",
            caretUTF16Offset: ("/表" as NSString).length,
            language: .simplifiedChinese
        )
        XCTAssertEqual(zhTableQuery?.suggestions.first, .table)

        XCTAssertEqual(
            LeafspanSlashCommand.table.expansionSnippet(language: .japanese),
            "| 列 1 | 列 2 | 列 3 |\n| :--- | :--- | :--- |\n|  |  |  |"
        )
    }

    func testSuppressesSlashCommandsInsideYAMLFrontmatterWithBOMAndCRLF() {
        let doc = "\u{FEFF}---\r\nroute: /table\r\nnext: /\r\n---\r\n/flow"
        let ns = doc as NSString

        let routeCaret = ns.range(of: "/table").location + 6
        XCTAssertNil(LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: routeCaret))
        XCTAssertNil(LeafspanSlashCommandParser.activePrefixQuery(in: doc, caretUTF16Offset: routeCaret))

        let bareCaret = ns.range(of: "next: /").location + 7
        XCTAssertNil(LeafspanSlashCommandParser.activePrefixQuery(in: doc, caretUTF16Offset: bareCaret))

        let bodyMatch = LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: ns.length)
        XCTAssertEqual(bodyMatch?.command, .flowchart)
        XCTAssertEqual(ns.substring(with: bodyMatch!.tokenRangeUTF16), "/flow")
    }

    func testSuppressesSlashCommandsInsideCommonMarkFencedCodeBlocks() {
        let doc = """
        ```bash
        cd /state
        ls /
        ```
        ~~~sh
        /table
        ~~~
        ````markdown
        ```
        /math
        ```
        ````
        /seq
        """
        let ns = doc as NSString

        for token in ["/state", "/table", "/math"] {
            let range = ns.range(of: token)
            let caret = NSMaxRange(range)
            XCTAssertNil(LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: caret))
            XCTAssertNil(LeafspanSlashCommandParser.activePrefixQuery(in: doc, caretUTF16Offset: caret))
        }

        let bareInBash = ns.range(of: "ls /")
        XCTAssertNil(LeafspanSlashCommandParser.activePrefixQuery(in: doc, caretUTF16Offset: NSMaxRange(bareInBash)))

        let afterFences = LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: ns.length)
        XCTAssertEqual(afterFences?.command, .sequence)
        XCTAssertEqual(ns.substring(with: afterFences!.tokenRangeUTF16), "/seq")
    }

    func testSuppressesSlashCommandsInsideInlineCodeSpansAndRespectsEscapes() {
        let inCode = "Run `cd /table` in shell"
        let inCodeCaret = (inCode as NSString).range(of: "/table").location + 6
        XCTAssertNil(LeafspanSlashCommandParser.match(in: inCode, caretUTF16Offset: inCodeCaret))
        XCTAssertNil(LeafspanSlashCommandParser.activePrefixQuery(in: inCode, caretUTF16Offset: inCodeCaret))

        let multiTick = "Use `` ` /flow `` carefully"
        let multiCaret = (multiTick as NSString).range(of: "/flow").location + 5
        XCTAssertNil(LeafspanSlashCommandParser.match(in: multiTick, caretUTF16Offset: multiCaret))
        XCTAssertNil(LeafspanSlashCommandParser.activePrefixQuery(in: multiTick, caretUTF16Offset: multiCaret))

        let escapedBackslashCode = "Escaped \\\\` /math"
        let escapedBackslashCaret = (escapedBackslashCode as NSString).length
        XCTAssertNil(LeafspanSlashCommandParser.match(in: escapedBackslashCode, caretUTF16Offset: escapedBackslashCaret))

        let escapedBacktick = "Literal \\` /flow"
        let escapedBacktickMatch = LeafspanSlashCommandParser.match(
            in: escapedBacktick,
            caretUTF16Offset: (escapedBacktick as NSString).length
        )
        XCTAssertEqual(escapedBacktickMatch?.command, .flowchart)

        let afterClosedCode = "Run `ls` /table"
        let afterClosedMatch = LeafspanSlashCommandParser.match(
            in: afterClosedCode,
            caretUTF16Offset: (afterClosedCode as NSString).length
        )
        XCTAssertEqual(afterClosedMatch?.command, .table)
    }

    func testPreservesUTF16EmojiOffsetsAndListOrQuoteContext() {
        let doc = "> 🚀 /flow"
        let match = LeafspanSlashCommandParser.match(in: doc, caretUTF16Offset: (doc as NSString).length)
        XCTAssertEqual(match?.command, .flowchart)
        XCTAssertEqual((doc as NSString).substring(with: match!.tokenRangeUTF16), "/flow")

        let query = LeafspanSlashCommandParser.activePrefixQuery(in: doc, caretUTF16Offset: (doc as NSString).length)
        XCTAssertEqual(query?.suggestions, [.flowchart, .interactiveCanvas])
        XCTAssertEqual((doc as NSString).substring(with: query!.tokenRangeUTF16), "/flow")
    }

    func testProtectedMarkdownContextHelperDetectsFrontmatterCodeFenceAndInlineCode() {
        let doc = """
        ---
        title: /flow
        ---
        ```swift
        // /table
        ```
        Inline `/math` and normal /todo
        """
        let ns = doc as NSString
        let fmRange = ns.range(of: "/flow")
        let fenceRange = ns.range(of: "/table")
        let inlineRange = ns.range(of: "/math")
        let normalRange = ns.range(of: "/todo")

        XCTAssertTrue(LeafspanSlashCommandParser.isCursorInProtectedMarkdownContext(in: doc, caretUTF16Offset: NSMaxRange(fmRange)))
        XCTAssertTrue(LeafspanSlashCommandParser.isCursorInProtectedMarkdownContext(in: doc, caretUTF16Offset: NSMaxRange(fenceRange)))
        XCTAssertTrue(LeafspanSlashCommandParser.isCursorInProtectedMarkdownContext(in: doc, caretUTF16Offset: NSMaxRange(inlineRange)))
        XCTAssertFalse(LeafspanSlashCommandParser.isCursorInProtectedMarkdownContext(in: doc, caretUTF16Offset: NSMaxRange(normalRange)))
    }
}
