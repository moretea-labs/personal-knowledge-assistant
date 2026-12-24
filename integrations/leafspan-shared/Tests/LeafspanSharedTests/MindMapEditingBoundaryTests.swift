@testable import LeafspanShared
import XCTest

final class MindMapEditingBoundaryTests: XCTestCase {
    func testCreateMapPreservesCRLFAndHandlesBlankSource() {
        XCTAssertEqual(LeafspanMindMapEditing.createMap(in: "   \n\t  ", title: "Topic"), "# Topic\n")
        XCTAssertEqual(
            LeafspanMindMapEditing.createMap(in: "Existing line\r\n", title: "Map"),
            "Existing line\r\n\r\n# Map\r\n"
        )
        XCTAssertEqual(
            LeafspanMindMapEditing.createMap(in: "Existing line\r\n\r\n", title: "Map"),
            "Existing line\r\n\r\n# Map\r\n"
        )
        XCTAssertEqual(
            LeafspanMindMapEditing.createMap(in: "Existing line", title: "Map"),
            "Existing line\n\n# Map\n"
        )
    }

    func testInvalidAndNegativeNodeIDsFailClosed() {
        let source = "# Root\n- Alpha\n  - Beta\n## Section\n"
        for invalidID in [-1, 99, Int.max] {
            let availability = LeafspanMindMapEditing.actionAvailability(in: source, nodeID: invalidID)
            XCTAssertFalse(availability.canMoveUp)
            XCTAssertFalse(availability.canMoveDown)
            XCTAssertFalse(availability.canPromote)
            XCTAssertFalse(availability.canDemote)
            XCTAssertFalse(availability.canDeleteLeaf)

            XCTAssertNil(LeafspanMindMapEditing.listContinuationIndent(in: source, nodeID: invalidID))
            XCTAssertFalse(LeafspanMindMapEditing.isListNode(in: source, nodeID: invalidID))
            XCTAssertNil(LeafspanMindMapEditing.addSiblingWithOutcome(in: source, nodeID: invalidID))
            XCTAssertNil(LeafspanMindMapEditing.addChildWithOutcome(in: source, parentID: invalidID))
            XCTAssertNil(LeafspanMindMapEditing.rename(in: source, nodeID: invalidID, to: "Updated"))
            XCTAssertNil(LeafspanMindMapEditing.deleteLeaf(in: source, nodeID: invalidID))
            XCTAssertNil(LeafspanMindMapEditing.deleteNodeSubtree(in: source, nodeID: invalidID))
            XCTAssertNil(LeafspanMindMapEditing.shiftNodeSubtree(in: source, nodeID: invalidID, deeper: true))
            XCTAssertNil(LeafspanMindMapEditing.shiftNodeSubtree(in: source, nodeID: invalidID, deeper: false))
            XCTAssertNil(LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(in: source, nodeID: invalidID, asChildOf: 0))
            XCTAssertNil(LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(in: source, nodeID: 0, asChildOf: invalidID))
        }
    }

    func testRenameRejectsEmptyAndMultilineTitlesAndPreservesBOMAndCRLF() {
        let source = "\u{FEFF}# Root\r\n- Item\r\n"
        XCTAssertNil(LeafspanMindMapEditing.rename(in: source, nodeID: 0, to: "   \t  "))
        XCTAssertNil(LeafspanMindMapEditing.rename(in: source, nodeID: 0, to: "Line 1\nLine 2"))
        XCTAssertNil(LeafspanMindMapEditing.rename(in: source, nodeID: 0, to: "Line 1\rLine 2"))

        let renamed = LeafspanMindMapEditing.rename(in: source, nodeID: 0, to: "  Renamed  ")
        XCTAssertEqual(renamed, "\u{FEFF}# Renamed\r\n- Item\r\n")
    }

    func testDeleteNodeSubtreeProtectsRootAndRemovesAttachedContent() {
        let singleHeading = "# Only"
        XCTAssertNil(LeafspanMindMapEditing.deleteNodeSubtree(in: singleHeading, nodeID: 0))

        let withAttachedBody = "# Root\n## Section\nBody paragraph\n## Keep\n"
        let deleted = LeafspanMindMapEditing.deleteNodeSubtree(in: withAttachedBody, nodeID: 1)
        XCTAssertEqual(deleted, "# Root\n## Keep\n")

        let leafOnly = "# Root\n## Leaf\n## Keep\n"
        XCTAssertNil(LeafspanMindMapEditing.deleteNodeSubtree(in: leafOnly, nodeID: 1))
        XCTAssertEqual(LeafspanMindMapEditing.deleteLeaf(in: leafOnly, nodeID: 1), "# Root\n## Keep\n")
    }

    func testShiftNodeSubtreeHandlesHeadingAndListBoundaries() {
        let headings = "# Root\n## First\n## Second\n###### Deepest\n## Third\n"
        XCTAssertNil(LeafspanMindMapEditing.shiftNodeSubtree(in: headings, nodeID: 0, deeper: true))
        XCTAssertNil(LeafspanMindMapEditing.shiftNodeSubtree(in: headings, nodeID: 0, deeper: false))
        XCTAssertNil(LeafspanMindMapEditing.shiftNodeSubtree(in: headings, nodeID: 2, deeper: true))
        XCTAssertEqual(
            LeafspanMindMapEditing.shiftNodeSubtree(in: headings, nodeID: 4, deeper: true),
            "# Root\n## First\n## Second\n###### Deepest\n### Third\n"
        )

        let lists = "# Root\n- First\n- Second\n  - Child\n"
        XCTAssertNil(LeafspanMindMapEditing.shiftNodeSubtree(in: lists, nodeID: 1, deeper: true))
        XCTAssertNil(LeafspanMindMapEditing.shiftNodeSubtree(in: lists, nodeID: 1, deeper: false))
        XCTAssertEqual(
            LeafspanMindMapEditing.shiftNodeSubtree(in: lists, nodeID: 2, deeper: true),
            "# Root\n- First\n  - Second\n    - Child\n"
        )
        XCTAssertEqual(
            LeafspanMindMapEditing.shiftNodeSubtree(in: lists, nodeID: 3, deeper: false),
            "# Root\n- First\n- Second\n- Child\n"
        )
    }

    func testMoveNodeSubtreeRejectsSelfMove() {
        let source = "# Root\n- A\n- B\n"
        XCTAssertNil(LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(in: source, nodeID: 1, asChildOf: 1))
    }
}
