import XCTest
@testable import PKSNotes

final class MarkdownPreviewSnapshotTests: XCTestCase {
    func testPreviousSnapshotRemainsDisplayableDuringSameDocumentRevisionUpdate() {
        let snapshot = MarkdownPreviewSnapshot(
            identity: "/vault/large-note.md",
            revision: 10,
            matchID: nil,
            sections: []
        )

        XCTAssertTrue(snapshot.canDisplay(identity: "/vault/large-note.md", matchID: nil))
        XCTAssertTrue(snapshot.matches(identity: "/vault/large-note.md", revision: 10, matchID: nil))
        XCTAssertFalse(snapshot.matches(identity: "/vault/large-note.md", revision: 11, matchID: nil))
    }

    func testPreviousSnapshotIsNotReusedAcrossDocumentsOrSearchMatches() {
        let snapshot = MarkdownPreviewSnapshot(
            identity: "/vault/first.md",
            revision: 10,
            matchID: "first-match",
            sections: []
        )

        XCTAssertFalse(snapshot.canDisplay(identity: "/vault/second.md", matchID: "first-match"))
        XCTAssertFalse(snapshot.canDisplay(identity: "/vault/first.md", matchID: "second-match"))
        XCTAssertFalse(snapshot.canDisplay(identity: "/vault/first.md", matchID: nil))
    }

    func testOnlyFirstLineH1BecomesCenteredDocumentTitle() {
        let parsed = MarkdownPreviewParsing.prepare(
            "# **Project title**\n\nIntroduction\n\n# Chapter",
            match: nil
        )

        XCTAssertEqual(parsed.count, 2)
        XCTAssertTrue(parsed[0].isDocumentTitle)
        XCTAssertEqual(parsed[0].id, Int.min)
        XCTAssertEqual(parsed[0].source.heading, "**Project title**")
        XCTAssertFalse(parsed[1].isDocumentTitle)
        XCTAssertEqual(parsed[1].id, 0)
        XCTAssertTrue(parsed[1].source.markdown.contains("# Chapter"))
    }

    func testDocumentTitleSplitPreservesLaterHeadingAnchorSectionIDs() {
        let source = "# Title\nIntroduction\n\n## Section\n\nBody"
        let parsed = MarkdownPreviewParsing.prepare(source, match: nil, anchorFragment: "Section")
        let section = parsed.first(where: { $0.source.heading == "Section" })

        XCTAssertEqual(
            section?.id,
            MarkdownOutline.heading(matchingFragment: "Section", in: source)?.sectionID
        )
        XCTAssertEqual(section?.id, 1)
    }

    func testH1AfterBodyOrInsideFenceIsNotTreatedAsDocumentTitle() {
        let afterBody = MarkdownPreviewParsing.prepare("Introduction\n\n# Chapter", match: nil)
        let fence = String(repeating: Character(UnicodeScalar(96)!), count: 3)
        let insideFence = MarkdownPreviewParsing.prepare(
            fence + "markdown\n# Not a title\n" + fence + "\n",
            match: nil
        )

        XCTAssertFalse(afterBody.first?.isDocumentTitle ?? true)
        XCTAssertFalse(insideFence.first?.isDocumentTitle ?? true)
    }
}


extension MarkdownPreviewSnapshotTests {
    func testLargeHeadinglessProseUsesLazyChunksAndKeepsEditorNavigationAligned() {
        let paragraph = "A paragraph with **bold** and [an inline link](https://example.com): "
            + String(repeating: "x", count: 96)
        let source = (0..<240)
            .map { "Paragraph \($0): \(paragraph)" }
            .joined(separator: "\n\n")
        XCTAssertGreaterThan(source.utf8.count, 8_000)

        let codeLines = MindMapOutline.blockCodeLineFlags(in: source)
        let sections = MarkdownPreviewParsing.previewSections(
            in: source,
            codeLines: codeLines,
            allowParagraphChunking: true
        )

        XCTAssertGreaterThan(sections.count, 1)
        XCTAssertFalse(sections[0].isContinuation)
        XCTAssertTrue(sections.dropFirst().allSatisfy(\.isContinuation))
        XCTAssertEqual(sections.map(\.markdown).joined(separator: "\n"), source)

        let targetLine = try! XCTUnwrap(
            source.components(separatedBy: "\n").firstIndex { $0.contains("Paragraph 239:") }
        )
        let expectedSection = MarkdownSection.targetIndex(
            in: sections,
            headingPath: nil,
            snippet: nil,
            query: "Paragraph 239"
        )
        XCTAssertNotNil(expectedSection)
        XCTAssertEqual(
            MarkdownOutline.previewSectionID(containingLineIndex: targetLine, in: source),
            expectedSection
        )
    }

    func testLargeTitleDocumentChunksBodyWithoutLosingTitleOrSectionIdentity() {
        let paragraph = "A title-owned paragraph with inline emphasis "
            + String(repeating: "body ", count: 28)
        let body = (0..<240)
            .map { "Paragraph \($0): \(paragraph)" }
            .joined(separator: "\n\n")
        let source = "# Study Notes\n\n" + body

        let prepared = MarkdownPreviewParsing.prepare(source, match: nil)
        XCTAssertGreaterThan(prepared.count, 2)
        XCTAssertTrue(prepared[0].isDocumentTitle)
        XCTAssertEqual(prepared[0].source.heading, "Study Notes")
        XCTAssertTrue(prepared.dropFirst().contains { $0.source.markdown.contains("Paragraph 239:") })

        let codeLines = MindMapOutline.blockCodeLineFlags(in: source)
        let sections = MarkdownPreviewParsing.previewSections(
            in: source,
            codeLines: codeLines,
            allowParagraphChunking: true
        )
        let targetLine = try! XCTUnwrap(
            source.components(separatedBy: "\n").firstIndex { $0.contains("Paragraph 239:") }
        )
        let expectedSection = MarkdownSection.targetIndex(
            in: sections,
            headingPath: nil,
            snippet: nil,
            query: "Paragraph 239"
        )
        XCTAssertEqual(
            MarkdownOutline.previewSectionID(containingLineIndex: targetLine, in: source),
            expectedSection
        )
        XCTAssertEqual(
            MarkdownSection.targetIndex(
                in: sections,
                headingPath: "Study Notes",
                snippet: nil,
                query: "Paragraph 239"
            ),
            expectedSection
        )
    }

    func testStructuredMarkdownStaysWholeWhenParagraphSplittingCouldChangeBlockSemantics() {
        let list = "# Title\n\n" + String(repeating: "- list item\n\n", count: 900)
        let fence = String(repeating: Character(UnicodeScalar(96)!), count: 3)
        let code = "# Title\n\n" + fence + "swift\n"
            + String(repeating: "let value = 1\n", count: 900) + fence + "\n"
        let codeLines = MindMapOutline.blockCodeLineFlags(in: list)
        let codeOnlyLines = MindMapOutline.blockCodeLineFlags(in: code)

        XCTAssertEqual(
            MarkdownPreviewParsing.previewSections(in: list, codeLines: codeLines, allowParagraphChunking: true).count,
            1
        )
        XCTAssertEqual(
            MarkdownPreviewParsing.previewSections(in: code, codeLines: codeOnlyLines, allowParagraphChunking: true).count,
            1
        )
    }
}
