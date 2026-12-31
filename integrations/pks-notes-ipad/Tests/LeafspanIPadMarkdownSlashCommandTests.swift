import Foundation
import LeafspanShared
import UIKit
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
        XCTAssertEqual(IPadMarkdownSlashCommandEngine.filteredCommands(for: "数式", language: .japanese).first, .math)
        XCTAssertEqual(IPadMarkdownSlashCommandEngine.filteredCommands(for: "flow").first, .flowchart)
        XCTAssertEqual(IPadMarkdownSlashCommandEngine.filteredCommands(for: "link").first, .wikilink)
        XCTAssertFalse(
            IPadMarkdownSlashCommandEngine.filteredCommands(for: "canvas", includeInteractiveCanvas: false)
                .contains(.interactiveCanvas)
        )
        XCTAssertTrue(IPadMarkdownSlashCommandEngine.filteredCommands(for: "zzzznotacommand").isEmpty)
    }

    func testActiveQueryDismissesUnknownTokensAndProtectsLargeUTF16Lines() {
        let longUnknown = "/architecture-diagram-very-long"
        XCTAssertNil(IPadMarkdownSlashCommandEngine.activeQuery(in: longUnknown, caretUTF16Offset: (longUnknown as NSString).length))

        let paddedLine = String(repeating: "a", count: 40) + " /mindmap"
        let ns = paddedLine as NSString
        let q = IPadMarkdownSlashCommandEngine.activeQuery(in: paddedLine, caretUTF16Offset: ns.length)
        XCTAssertEqual(q?.query, "mindmap")
        XCTAssertEqual(ns.substring(with: q!.replaceRangeUTF16), "/mindmap")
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
        XCTAssertTrue(table?.updated.contains("| Column 1 | Column 2 | Column 3 |") == true)

        let flow = IPadMarkdownSlashCommandEngine.applying(.flowchart, to: "/flow", replacing: NSRange(location: 0, length: 5), language: .japanese)
        XCTAssertTrue(flow?.updated.hasPrefix("```mermaid\nflowchart TD") == true)
        XCTAssertTrue(flow?.updated.contains("開始") == true)

        let link = IPadMarkdownSlashCommandEngine.applying(.wikilink, to: "See /link", replacing: NSRange(location: 4, length: 5))
        XCTAssertEqual(link?.updated, "See [[]]")
        XCTAssertEqual(link?.nextCaretUTF16, 6)

        let fixedDate = Date(timeIntervalSince1970: 1_704_067_200) // 2024-01-01T00:00:00Z
        let expected = IPadMarkdownSlashCommandEngine.isoDateString(from: fixedDate)
        let dateResult = IPadMarkdownSlashCommandEngine.applying(.date, to: "/date", replacing: NSRange(location: 0, length: 5), now: fixedDate)
        XCTAssertEqual(dateResult?.updated, expected)
    }

    func testApplyingOutOfBoundsReturnsNil() {
        XCTAssertNil(IPadMarkdownSlashCommandEngine.applying(.todo, to: "short", replacing: NSRange(location: 10, length: 2)))
    }

    func testActiveQuerySuppressesFrontmatterCodeFencesAndInlineCode() {
        let doc = """
        ---
        route: /todo
        ---
        ```bash
        /code
        ```
        Run `/date` or insert /todo
        """
        let ns = doc as NSString
        XCTAssertNil(IPadMarkdownSlashCommandEngine.activeQuery(in: doc, caretUTF16Offset: NSMaxRange(ns.range(of: "/todo"))))
        XCTAssertNil(IPadMarkdownSlashCommandEngine.activeQuery(in: doc, caretUTF16Offset: NSMaxRange(ns.range(of: "/code"))))
        XCTAssertNil(IPadMarkdownSlashCommandEngine.activeQuery(in: doc, caretUTF16Offset: NSMaxRange(ns.range(of: "/date"))))

        let activeRange = ns.range(of: "/todo", options: .backwards)
        let active = IPadMarkdownSlashCommandEngine.activeQuery(in: doc, caretUTF16Offset: NSMaxRange(activeRange))
        XCTAssertEqual(active?.query, "todo")
        XCTAssertEqual(active?.replaceRangeUTF16, activeRange)
    }

    func testWikiLinkApplyingIntegratesWithPreferredDocumentUndoAndRedo() {
        let before = "See [[Pub"
        let query = LeafspanWikiLinkParser.activeQuery(in: before, caretUTF16Offset: (before as NSString).length)
        XCTAssertNotNil(query)
        let candidate = LeafspanWikiLinkCandidate(
            title: "Public",
            relativePath: "Folder/Public.md",
            linkTarget: "Folder/Public",
            symbolName: "doc.text"
        )
        let applied = IPadWikiLinkSuggestionBar.applying(candidate, to: before, replacing: query!.replaceRangeUTF16)
        XCTAssertEqual(applied?.updated, "See [[Folder/Public]]")

        var history = IPadMarkdownUndoHistory()
        history.push(before: before, after: applied!.updated, prefersDocumentUndo: true)

        let undoRoute = IPadMarkdownUndoRouter.performUndo(
            currentText: applied!.updated,
            history: &history,
            undoEditorBridge: { true },
            allowsSystemUndoManager: true,
            systemCanUndo: true
        )
        XCTAssertEqual(undoRoute, .applyDocumentDraft(before))

        let redoRoute = IPadMarkdownUndoRouter.performRedo(
            currentText: before,
            history: &history,
            redoEditorBridge: { true },
            allowsSystemUndoManager: true,
            systemCanRedo: true
        )
        XCTAssertEqual(redoRoute, .applyDocumentDraft(applied!.updated))
    }

    @MainActor
    func testUndoBridgeDetectsActiveMarkedTextForIMEGuard() {
        let tv = UITextView()
        let bridge = IPadMarkdownEditorUndoBridge()
        bridge.attach(to: tv)
        XCTAssertFalse(bridge.hasActiveMarkedText)
        tv.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0))
        XCTAssertTrue(bridge.hasActiveMarkedText)
        tv.unmarkText()
        XCTAssertFalse(bridge.hasActiveMarkedText)
    }

    func testWikiLinkHeadingResolutionPrefersActiveDraftAndDecodesUTF16CRLFNotes() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanIPadWikiLinkHeadingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let subDir = tempRoot.appendingPathComponent("Specs", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let activeURL = tempRoot.appendingPathComponent("Current.md")
        try Data("# Disk Heading\n".utf8).write(to: activeURL)

        let utf16URL = subDir.appendingPathComponent("Roadmap.md")
        let utf16Body = "# Phase One\r\n\r\n## Architecture Review\r\n"
        let utf16Data = try XCTUnwrap(utf16Body.data(using: .utf16LittleEndian))
        var bomPayload = Data([0xFF, 0xFE])
        bomPayload.append(utf16Data)
        try bomPayload.write(to: utf16URL)

        let symlinkURL = tempRoot.appendingPathComponent("Alias.md")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: utf16URL)

        let docs = [
            LeafspanDocument(url: activeURL, kind: .markdown),
            LeafspanDocument(url: utf16URL, kind: .markdown),
            LeafspanDocument(url: symlinkURL, kind: .markdown),
        ]

        let liveHeadings = IPadWikiLinkAutocompleteSupport.headings(
            forNoteQuery: "Current",
            documents: docs,
            workspaceRoot: tempRoot,
            protectedPaths: [],
            activeNoteURL: activeURL,
            activeDraft: "# Live Draft Heading\n\n## Unsaved Section\n"
        )
        XCTAssertEqual(liveHeadings, ["Live Draft Heading", "Unsaved Section"])

        let decodedHeadings = IPadWikiLinkAutocompleteSupport.headings(
            forNoteQuery: "Specs/Roadmap.md",
            documents: docs,
            workspaceRoot: tempRoot,
            protectedPaths: []
        )
        XCTAssertEqual(decodedHeadings, ["Phase One", "Architecture Review"])

        let symlinkHeadings = IPadWikiLinkAutocompleteSupport.headings(
            forNoteQuery: "Alias",
            documents: docs,
            workspaceRoot: tempRoot,
            protectedPaths: []
        )
        XCTAssertEqual(symlinkHeadings, [])
    }

    func testWikiLinkApplyingHeadingIgnoresNonMarkdownCandidatesAndStripsMarkdownExtension() {
        let candidates = [
            LeafspanWikiLinkCandidate(
                title: "Report",
                relativePath: "Report.pdf",
                linkTarget: "Report.pdf",
                symbolName: "doc.richtext"
            ),
            LeafspanWikiLinkCandidate(
                title: "Report",
                relativePath: "Notes/Report.md",
                linkTarget: "Notes/Report",
                symbolName: "doc.text"
            ),
        ]

        let titleInput = "See [[Report#Sum"
        let titleQuery = LeafspanWikiLinkParser.activeQuery(in: titleInput, caretUTF16Offset: (titleInput as NSString).length)!
        let titleApplied = IPadWikiLinkSuggestionBar.applyingHeading(
            "Summary",
            for: titleQuery,
            candidates: candidates,
            in: titleInput
        )
        XCTAssertEqual(titleApplied?.updated, "See [[Notes/Report#Summary]]")

        let pathInput = "See [[Notes/Report.md#Sum|Alias]]"
        let pathCaret = (pathInput as NSString).range(of: "|Alias]]").location
        let pathQuery = LeafspanWikiLinkParser.activeQuery(in: pathInput, caretUTF16Offset: pathCaret)!
        let pathApplied = IPadWikiLinkSuggestionBar.applyingHeading(
            "Summary",
            for: pathQuery,
            candidates: candidates,
            in: pathInput
        )
        XCTAssertEqual(pathApplied?.updated, "See [[Notes/Report#Summary|Alias]]")

        let sameDocInput = "Jump [[#Sum"
        let sameDocQuery = LeafspanWikiLinkParser.activeQuery(in: sameDocInput, caretUTF16Offset: (sameDocInput as NSString).length)!
        let sameDocApplied = IPadWikiLinkSuggestionBar.applyingHeading(
            "Summary",
            for: sameDocQuery,
            candidates: candidates,
            in: sameDocInput
        )
        XCTAssertEqual(sameDocApplied?.updated, "Jump [[#Summary]]")
    }
}
