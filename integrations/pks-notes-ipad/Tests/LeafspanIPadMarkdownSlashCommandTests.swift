import Foundation
import XCTest
@testable import Leafspan

final class LeafspanIPadMarkdownSlashCommandTests: XCTestCase {
    func testActiveQueryAtStartAndAfterWhitespace() {
        let q1 = IPadMarkdownSlashCommandEngine.activeQuery(in: "/", caretUTF16Offset: 1)
        XCTAssertEqual(q1?.query, "")
        XCTAssertEqual(q1?.replaceRangeUTF16, NSRange(location: 0, length: 1))

        let q2 = IPadMarkdownSlashCommandEngine.activeQuery(in: "Hello\n/todo", caretUTF16Offset: 11)
        XCTAssertEqual(q2?.query, "todo")
        XCTAssertEqual(q2?.replaceRangeUTF16, NSRange(location: 6, length: 5))

        let q3 = IPadMarkdownSlashCommandEngine.activeQuery(in: "Note /h2", caretUTF16Offset: 8)
        XCTAssertEqual(q3?.query, "h2")
        XCTAssertEqual(q3?.replaceRangeUTF16, NSRange(location: 5, length: 3))
    }

    func testActiveQueryIgnoresURLsPathsAndWhitespaceBreaks() {
        XCTAssertNil(IPadMarkdownSlashCommandEngine.activeQuery(in: "https://example.com/path", caretUTF16Offset: 24))
        XCTAssertNil(IPadMarkdownSlashCommandEngine.activeQuery(in: "docs/notes", caretUTF16Offset: 10))
        XCTAssertNil(IPadMarkdownSlashCommandEngine.activeQuery(in: "/ heading", caretUTF16Offset: 9))
        XCTAssertNil(IPadMarkdownSlashCommandEngine.activeQuery(in: "", caretUTF16Offset: 0))
    }

    func testActiveQueryHandlesCJKAndEmojiUTF16Offsets() {
        let text = "🍃 笔记 /表"
        let ns = text as NSString
        let q = IPadMarkdownSlashCommandEngine.activeQuery(in: text, caretUTF16Offset: ns.length)
        XCTAssertEqual(q?.query, "表")
        XCTAssertEqual(q.map { ns.substring(with: $0.replaceRangeUTF16) }, "/表")
    }

    func testFilteredCommandsRankingAndEmptyQuery() {
        XCTAssertEqual(IPadMarkdownSlashCommandEngine.filteredCommands(for: "").count, IPadMarkdownSlashCommandKind.allCases.count)
        XCTAssertEqual(IPadMarkdownSlashCommandEngine.filteredCommands(for: "h2").first, .heading2)
        XCTAssertEqual(IPadMarkdownSlashCommandEngine.filteredCommands(for: "todo").first, .todo)
        XCTAssertEqual(IPadMarkdownSlashCommandEngine.filteredCommands(for: "math").first, .math)
        XCTAssertEqual(IPadMarkdownSlashCommandEngine.filteredCommands(for: "公式").first, .math)
        XCTAssertTrue(IPadMarkdownSlashCommandEngine.filteredCommands(for: "zzzznotacommand").isEmpty)
    }

    func testApplyingCommandsReplacesRangeAndPlacesCaret() {
        let heading = IPadMarkdownSlashCommandEngine.applying(.heading1, to: "/h1", replacing: NSRange(location: 0, length: 3))
        XCTAssertEqual(heading?.updated, "# ")
        XCTAssertEqual(heading?.nextCaretUTF16, 2)

        let code = IPadMarkdownSlashCommandEngine.applying(.codeBlock, to: "Intro\n/code", replacing: NSRange(location: 6, length: 5))
        XCTAssertEqual(code?.updated, "Intro\n```\n\n```")
        XCTAssertEqual(code?.nextCaretUTF16, 10)

        let math = IPadMarkdownSlashCommandEngine.applying(.math, to: "/math", replacing: NSRange(location: 0, length: 5))
        XCTAssertEqual(math?.updated, "$$\n\n$$")
        XCTAssertEqual(math?.nextCaretUTF16, 3)

        let callout = IPadMarkdownSlashCommandEngine.applying(.callout, to: "/note", replacing: NSRange(location: 0, length: 5))
        XCTAssertEqual(callout?.updated, "> [!NOTE]\n> ")

        let table = IPadMarkdownSlashCommandEngine.applying(.table, to: "/table", replacing: NSRange(location: 0, length: 6))
        XCTAssertTrue(table?.updated.contains("| Column 1 | Column 2 |") == true)

        let fixedDate = Date(timeIntervalSince1970: 1_704_067_200) // 2024-01-01T00:00:00Z
        let expected = IPadMarkdownSlashCommandEngine.isoDateString(from: fixedDate)
        let dateResult = IPadMarkdownSlashCommandEngine.applying(.date, to: "/date", replacing: NSRange(location: 0, length: 5), now: fixedDate)
        XCTAssertEqual(dateResult?.updated, expected)
    }

    func testApplyingOutOfBoundsReturnsNil() {
        XCTAssertNil(IPadMarkdownSlashCommandEngine.applying(.todo, to: "short", replacing: NSRange(location: 10, length: 2)))
    }
}
