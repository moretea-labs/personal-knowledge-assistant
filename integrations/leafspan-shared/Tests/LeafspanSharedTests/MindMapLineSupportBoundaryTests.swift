@testable import LeafspanShared
import XCTest

final class MindMapLineSupportBoundaryTests: XCTestCase {
    func testReplacingListMarkerStripsLeadingZeroOrderedMarkerWidth() {
        XCTAssertEqual(
            LeafspanMindMapLineSupport.replacingListMarker(in: "01. item", with: "- "),
            "- item"
        )
        XCTAssertEqual(
            LeafspanMindMapLineSupport.replacingListMarker(in: "0001) item", with: "2) "),
            "2) item"
        )
        XCTAssertEqual(
            LeafspanMindMapLineSupport.replacingListMarker(in: "\u{FEFF}  007. bond", with: "* "),
            "\u{FEFF}  * bond"
        )
        XCTAssertEqual(
            LeafspanMindMapLineSupport.replacingListMarker(in: "01.\t tabbed", with: "- "),
            "-  tabbed"
        )
    }

    func testIndentationColumnsGuardsNegativeInitialAndOverflow() {
        XCTAssertEqual(LeafspanMindMapLineSupport.indentationColumns(in: "\t", startingAt: -5), 4)
        XCTAssertEqual(LeafspanMindMapLineSupport.indentationColumns(in: " ", startingAt: Int.max), Int.max)
        XCTAssertEqual(LeafspanMindMapLineSupport.indentationColumns(in: "\t", startingAt: Int.max), Int.max)
    }

    func testShiftingIndentationGuardsOverflowAndNegativeDelta() {
        XCTAssertNil(LeafspanMindMapLineSupport.shiftingIndentation(in: "  - item", by: Int.max))
        XCTAssertNil(LeafspanMindMapLineSupport.shiftingIndentation(in: "  - item", by: Int.min))
        XCTAssertEqual(LeafspanMindMapLineSupport.shiftingIndentation(in: "  - item", by: -2), "- item")
        XCTAssertNil(LeafspanMindMapLineSupport.shiftingIndentation(in: " - item", by: -2))
    }

    func testOutOfBoundsNodePositionGuardsDoNotTrap() {
        let nodes = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "Root"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "Child"),
        ]
        let lines = ["- Root", "  - Child"]

        XCTAssertEqual(LeafspanMindMapLineSupport.subtreeEndLine(at: -1, nodes: nodes, lineCount: lines.count), 2)
        XCTAssertEqual(LeafspanMindMapLineSupport.subtreeEndLine(at: 5, nodes: nodes, lineCount: lines.count), 2)
        XCTAssertEqual(LeafspanMindMapLineSupport.subtreeEndLine(at: 5, nodes: nodes, lineCount: -3), 0)

        XCTAssertNil(LeafspanMindMapLineSupport.firstChildID(at: -1, nodes: nodes))
        XCTAssertNil(LeafspanMindMapLineSupport.firstChildID(at: 2, nodes: nodes))

        XCTAssertNil(
            LeafspanMindMapLineSupport.listItemBlockEnd(
                at: -1,
                nodes: nodes,
                lineCount: lines.count,
                lineProvider: { LeafspanMindMapLineSupport.lineAt($0, in: lines) }
            )
        )
        XCTAssertNil(
            LeafspanMindMapLineSupport.listItemBlockEnd(
                at: 99,
                nodes: nodes,
                lineCount: lines.count,
                lineProvider: { LeafspanMindMapLineSupport.lineAt($0, in: lines) }
            )
        )
    }

    func testRemoveLinesAndHierarchyChecksGuardNegativeOrOutOfBounds() {
        var lines = ["alpha", "beta"]
        LeafspanMindMapLineSupport.removeLines(0..<5, from: &lines)
        XCTAssertEqual(lines, ["alpha", "beta"])
        LeafspanMindMapLineSupport.removeLines(-1..<1, from: &lines)
        XCTAssertEqual(lines, ["alpha", "beta"])

        XCTAssertFalse(
            LeafspanMindMapLineSupport.insertionPreservesHierarchy(
                before: [],
                after: "- a",
                insertedAt: 0,
                originalLineCount: -1,
                intendedParentID: nil
            )
        )
        XCTAssertFalse(
            LeafspanMindMapLineSupport.moveResultPreservesHierarchy(
                before: [],
                after: "- a",
                lineCount: -1,
                movedRange: 0..<0,
                insertedAt: 0,
                targetID: 0
            )
        )
    }
}
