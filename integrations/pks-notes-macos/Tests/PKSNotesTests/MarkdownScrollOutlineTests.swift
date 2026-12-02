import XCTest
import MarkdownUI
@testable import PKSNotes

final class MarkdownScrollOutlineTests: XCTestCase {
    func testHeadingDisplayTitlePreservesNumberingInsteadOfParsingItAsAList() {
        let headings = MarkdownOutline.scrollHeadings(in: "# Title\n## 1. **Chapter**\n### `Code` detail")
        XCTAssertEqual(headings.map(MarkdownScrollOutlineTracking.title), ["1. Chapter", "Code detail"])
    }

    func testTwoBodyLevelsExcludeDocumentTitleAndDeeperHeadings() {
        let source = "# Title\n## Overview\n### Detail\n#### Deep\n## Next"
        XCTAssertEqual(MarkdownOutline.scrollHeadings(in: source).map(\.title), ["Overview", "Detail", "Next"])
        XCTAssertEqual(MarkdownOutline.headings(in: source).count, 5)
    }

    func testBodyDepthIsRelativeAndDoesNotPromoteLaterShallowChapters() {
        XCTAssertEqual(MarkdownOutline.scrollHeadings(in: "### A\n#### B\n##### C").map(\.title), ["A", "B"])
        XCTAssertEqual(MarkdownOutline.scrollHeadings(in: "Intro\n# A\n## B\n### C").map(\.title), ["A", "B"])
        XCTAssertTrue(MarkdownOutline.scrollHeadings(in: "# Title\nBody").isEmpty)
        XCTAssertTrue(MarkdownOutline.scrollHeadings(in: "No headings").isEmpty)
    }

    func testFencedAndIndentedCodeDoNotAddDots() {
        let source = "# Title\n```\n## Hidden\n```\n    ## Hidden too\n## Visible\n### Child\n#### Deep"
        XCTAssertEqual(MarkdownOutline.scrollHeadings(in: source).map(\.title), ["Visible", "Child"])
    }

    func testDuplicateWholeDocumentHeadingsHaveDistinctRenderedTargets() {
        let headings = MarkdownOutline.scrollHeadings(in: "# Title\n## **Same**\n## **Same**")
        let firstID = UUID(), secondID = UUID()
        let locations = [
            MarkdownHeadingLocation(id: secondID, title: "Same", level: 2, sectionID: nil, y: 200),
            MarkdownHeadingLocation(id: firstID, title: "Same", level: 2, sectionID: nil, y: -100)
        ]
        let targets = MarkdownScrollOutlineTracking.targets(
            headings: headings, titles: [1: "Same", 2: "Same"], locations: locations
        )
        XCTAssertEqual(targets[1]?.id, firstID)
        XCTAssertEqual(targets[2]?.id, secondID)
    }

    func testLazySectionScopesDoNotMistakeSecondDuplicateForFirst() {
        let headings = MarkdownOutline.scrollHeadings(in: "# Title\n## Same\n## Same")
        let second = headings[1]
        let id = UUID()
        let targets = MarkdownScrollOutlineTracking.targets(
            headings: headings, titles: [1: "Same", 2: "Same"], locations: [
                MarkdownHeadingLocation(id: id, title: "Same", level: 2, sectionID: second.sectionID, y: 20)
            ]
        )
        XCTAssertNil(targets[headings[0].id])
        XCTAssertEqual(targets[second.id]?.id, id)
    }

    func testReferenceLinksKeepWholeDocumentParsingAndRemainResolved() {
        let source = "# Title\n## First\n[Link][ref]\n## Second\n[ref]: https://example.com"
        let sections = MarkdownPreviewParsing.prepare(source, match: nil)
        XCTAssertEqual(sections.count, 1)
        XCTAssertTrue(sections[0].content.renderHTML().contains("href=\"https://example.com\""))
        XCTAssertEqual(MarkdownOutline.scrollHeadings(in: source).map(\.title), ["First", "Second"])
    }
}
