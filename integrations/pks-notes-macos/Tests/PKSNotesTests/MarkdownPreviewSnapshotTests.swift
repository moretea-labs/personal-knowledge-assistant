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
