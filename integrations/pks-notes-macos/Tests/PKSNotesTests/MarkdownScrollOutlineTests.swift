import XCTest
import SwiftUI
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

    func testPreviewHeadingLocationsAndContentOriginUseIndependentPreferences() {
        let first = MarkdownHeadingLocation(
            id: UUID(), title: "First", level: 2, sectionID: 1, y: -24
        )
        let second = MarkdownHeadingLocation(
            id: UUID(), title: "Second", level: 2, sectionID: 2, y: 128
        )
        var locations: [MarkdownHeadingLocation] = []

        MarkdownHeadingLocationsKey.reduce(value: &locations) {
            [first]
        }
        MarkdownHeadingLocationsKey.reduce(value: &locations) {
            [second]
        }

        var contentOriginY: CGFloat?
        MarkdownContentOriginKey.reduce(value: &contentOriginY) { -48 }
        MarkdownContentOriginKey.reduce(value: &contentOriginY) { nil }

        XCTAssertEqual(locations, [first, second])
        XCTAssertEqual(contentOriginY, -48)
    }

    @MainActor
    func testHeadingLocationStoreKeepsLatestLayoutSnapshot() {
        let store = MarkdownHeadingLocationStore()
        let first = MarkdownHeadingLocation(
            id: UUID(), title: "First", level: 2, sectionID: 1, y: 24
        )

        store.replace(with: [first])
        XCTAssertEqual(store.locations, [first])
        store.replace(with: [first])
        XCTAssertEqual(store.locations, [first])
        store.replace(with: [])
        XCTAssertTrue(store.locations.isEmpty)
    }

    @MainActor
    func testPreviewScrollTrackerPublishesOnlyHeadingTransitionsAndScrollBursts() {
        let headings = MarkdownOutline.scrollHeadings(in: """
        # Title
        ## First
        ## Second
        """)
        let firstTitle = MarkdownScrollOutlineTracking.title(for: headings[0])
        let secondTitle = MarkdownScrollOutlineTracking.title(for: headings[1])
        let titles = [headings[0].id: firstTitle, headings[1].id: secondTitle]
        let firstTargetID = UUID()
        let secondTargetID = UUID()
        let store = MarkdownHeadingLocationStore()

        store.configure(headings: headings, titles: titles, viewportHeight: 800)
        store.replace(with: [
            MarkdownHeadingLocation(
                id: firstTargetID, title: firstTitle, level: headings[0].level,
                sectionID: headings[0].sectionID, y: 100
            ),
            MarkdownHeadingLocation(
                id: secondTargetID, title: secondTitle, level: headings[1].level,
                sectionID: headings[1].sectionID, y: 400
            )
        ])

        XCTAssertEqual(store.activeHeadingID, headings[0].id)
        XCTAssertEqual(store.scrollActivity, 0)
        store.updateContentOrigin(-30, viewportHeight: 800)
        store.updateContentOrigin(-80, viewportHeight: 800)
        XCTAssertEqual(store.activeHeadingID, headings[0].id)
        XCTAssertEqual(store.scrollActivity, 0)

        store.updateContentOrigin(-140, viewportHeight: 800)
        XCTAssertEqual(store.scrollActivity, 1)
        store.updateContentOrigin(-220, viewportHeight: 800)
        XCTAssertEqual(store.activeHeadingID, headings[1].id)
        XCTAssertEqual(store.scrollActivity, 1)
        XCTAssertEqual(store.targetID(for: headings[1].id), secondTargetID)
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



    func testLazyPreviewDoesNotTreatArbitraryBracketColonTextAsSharedDefinition() {
        let repeated = String(repeating: "ordinary text ]: still prose\n", count: 600)
        let source = "# Title\n## First\n\(repeated)## Second\nBody"
        XCTAssertFalse(MarkdownPreviewParsing.hasSharedDefinitions(source))
        XCTAssertGreaterThan(MarkdownPreviewParsing.prepare(source, match: nil).count, 1)
    }

    func testSharedDefinitionDetectionIgnoresCodeButFindsRealDefinitions() {
        let codeOnly = "# Title\n## First\n~~~\n[ref]: https://example.com\n~~~\n" +
            String(repeating: "Body line\n", count: 1_200)
        XCTAssertFalse(MarkdownPreviewParsing.hasSharedDefinitions(codeOnly))

        let reference = "# Title\n## First\n[Link][ref]\n## Second\n[ref]: https://example.com"
        XCTAssertTrue(MarkdownPreviewParsing.hasSharedDefinitions(reference))

        let footnote = "# Title\n## First\nText[^1]\n[^1]: Note"
        XCTAssertTrue(MarkdownPreviewParsing.hasSharedDefinitions(footnote))
    }

    func testEditorActiveHeadingLookupUsesCanonicalUTF16Boundaries() {
        let headings = MarkdownOutline.scrollHeadings(
            in: """
            # Title
            ## First
            Body
            ### Detail
            Text
            ## Second
            """
        )
        XCTAssertEqual(
            MarkdownScrollOutlineTracking.activeHeadingID(
                headings: headings,
                visibleUTF16Offset: headings[0].utf16Offset
            ),
            headings[0].id
        )
        XCTAssertEqual(
            MarkdownScrollOutlineTracking.activeHeadingID(
                headings: headings,
                visibleUTF16Offset: headings[1].utf16Offset + 2
            ),
            headings[1].id
        )
        XCTAssertEqual(
            MarkdownScrollOutlineTracking.activeHeadingID(
                headings: headings,
                visibleUTF16Offset: Int.max
            ),
            headings.last?.id
        )
    }

    func testPreviewActiveHeadingLookupPreservesLazyLeadingFallback() {
        let headings = MarkdownOutline.scrollHeadings(
            in: """
            # Title
            ## First
            ### Detail
            ## Second
            ### Last
            """
        )
        let firstMounted = headings[1]
        let secondMounted = headings[2]
        let positions = [
            MarkdownScrollTargetPosition(headingID: firstMounted.id, y: 420),
            MarkdownScrollTargetPosition(headingID: secondMounted.id, y: 760)
        ]

        XCTAssertEqual(
            MarkdownScrollOutlineTracking.activeHeadingID(
                headings: headings,
                orderedTargets: positions,
                contentOriginY: 0,
                threshold: 120
            ),
            headings[0].id,
            "Before the first lazy locator mounts/crosses the viewport, keep the preceding canonical heading active."
        )
        XCTAssertEqual(
            MarkdownScrollOutlineTracking.activeHeadingID(
                headings: headings,
                orderedTargets: positions,
                contentOriginY: -350,
                threshold: 120
            ),
            firstMounted.id
        )
        XCTAssertEqual(
            MarkdownScrollOutlineTracking.activeHeadingID(
                headings: headings,
                orderedTargets: positions,
                contentOriginY: -700,
                threshold: 120
            ),
            secondMounted.id
        )
    }

    func testScrollGateThrottlesActivityRefreshWithinContinuousBurst() {
        let gate = MarkdownOutlineScrollGate()
        XCTAssertFalse(gate.record(delta: 70, now: 1.0))
        XCTAssertTrue(gate.record(delta: 60, now: 1.1))
        XCTAssertFalse(gate.record(delta: 80, now: 1.2))
        XCTAssertFalse(gate.record(delta: 80, now: 1.3))
        XCTAssertTrue(gate.record(delta: 130, now: 2.0))
    }

    func testScrollGateRefreshesOutlineActivityDuringLongContinuousScroll() {
        let gate = MarkdownOutlineScrollGate()
        XCTAssertFalse(gate.record(delta: 70, now: 1.0))
        XCTAssertTrue(gate.record(delta: 60, now: 1.1))

        XCTAssertFalse(gate.record(delta: 80, now: 1.3))
        XCTAssertFalse(gate.record(delta: 80, now: 1.5))
        XCTAssertFalse(gate.record(delta: 80, now: 1.7))
        XCTAssertTrue(gate.record(delta: 80, now: 2.0))
        XCTAssertFalse(gate.record(delta: 80, now: 2.2))
        XCTAssertFalse(gate.record(delta: 80, now: 2.4))
        XCTAssertFalse(gate.record(delta: 80, now: 2.6))
        XCTAssertTrue(gate.record(delta: 80, now: 2.9))

        XCTAssertFalse(gate.record(delta: 70, now: 3.5))
        XCTAssertTrue(gate.record(delta: 60, now: 3.6))
    }

    func testPreviewPreparationStopsDuringSectionScanWhenCancelled() {
        let source = "# Title\n" + (0..<1_024).map {
            "## Section \($0)\nBody\n"
        }.joined()
        let lineCount = source.split(separator: "\n", omittingEmptySubsequences: false).count
        let codeLines = Array(repeating: false, count: lineCount)
        var cancellationChecks = 0

        let preparation = MarkdownPreviewParsing.preparation(
            source,
            match: nil,
            codeLines: codeLines,
            isCancelled: {
                cancellationChecks += 1
                return cancellationChecks >= 8
            }
        )

        XCTAssertTrue(preparation.sections.isEmpty)
        XCTAssertGreaterThanOrEqual(cancellationChecks, 8)
        XCTAssertLessThan(cancellationChecks, 16)
    }

    func testReferenceLinksKeepWholeDocumentParsingAndRemainResolved() {
        let source = "# Title\n## First\n[Link][ref]\n## Second\n[ref]: https://example.com"
        let sections = MarkdownPreviewParsing.prepare(source, match: nil)
        XCTAssertEqual(sections.count, 1)
        XCTAssertTrue(sections[0].content.renderHTML().contains("href=\"https://example.com\""))
        XCTAssertEqual(MarkdownOutline.scrollHeadings(in: source).map(\.title), ["First", "Second"])
    }
}
