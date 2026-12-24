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

    func testShiftSubtreeEndLineGuardsOutOfBoundsPositionAndNodeID() {
        let lines = ["- Root", "  - Child"]
        let nodes = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "Root"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "Child"),
        ]

        let negativePos = LeafspanMindMapLineSupport.EditContext(
            parsed: nodes,
            position: -1,
            node: nodes[0],
            lines: lines
        )
        XCTAssertEqual(LeafspanMindMapLineSupport.shiftSubtreeEndLine(negativePos), lines.count)

        let outOfBoundsPos = LeafspanMindMapLineSupport.EditContext(
            parsed: nodes,
            position: 5,
            node: nodes[0],
            lines: lines
        )
        XCTAssertEqual(LeafspanMindMapLineSupport.shiftSubtreeEndLine(outOfBoundsPos), lines.count)

        let outOfBoundsNodeID = LeafspanMindMapLineSupport.EditContext(
            parsed: [LeafspanMindMapNode(id: 99, depth: 0, title: "Ghost")],
            position: 0,
            node: LeafspanMindMapNode(id: 99, depth: 0, title: "Ghost"),
            lines: lines
        )
        XCTAssertEqual(LeafspanMindMapLineSupport.shiftSubtreeEndLine(outOfBoundsNodeID), lines.count)

        let negativeNodeID = LeafspanMindMapLineSupport.EditContext(
            parsed: [LeafspanMindMapNode(id: -2, depth: 0, title: "Neg")],
            position: 0,
            node: LeafspanMindMapNode(id: -2, depth: 0, title: "Neg"),
            lines: lines
        )
        XCTAssertEqual(LeafspanMindMapLineSupport.shiftSubtreeEndLine(negativeNodeID), lines.count)
    }

    func testContentLineCountNeverReturnsNegative() {
        XCTAssertEqual(LeafspanMindMapLineSupport.contentLineCount(in: "\n", lines: []), 0)
        XCTAssertEqual(LeafspanMindMapLineSupport.contentLineCount(in: "", lines: []), 0)
    }

    func testListItemBlockEndGuardsNegativeAndOverflowNodeID() {
        let lines = ["- Root", "  - Child"]
        let negNodes = [LeafspanMindMapNode(id: -1, depth: 0, title: "Neg")]
        XCTAssertNil(
            LeafspanMindMapLineSupport.listItemBlockEnd(
                at: 0,
                nodes: negNodes,
                lineCount: lines.count,
                lineProvider: { LeafspanMindMapLineSupport.lineAt($0, in: lines) }
            )
        )

        let maxNodes = [LeafspanMindMapNode(id: Int.max, depth: 0, title: "Max")]
        XCTAssertNil(
            LeafspanMindMapLineSupport.listItemBlockEnd(
                at: 0,
                nodes: maxNodes,
                lineCount: Int.max,
                lineProvider: { _ in "- Max" }
            )
        )

        let negLineCount = [LeafspanMindMapNode(id: 0, depth: 0, title: "Root")]
        XCTAssertNil(
            LeafspanMindMapLineSupport.listItemBlockEnd(
                at: 0,
                nodes: negLineCount,
                lineCount: -3,
                lineProvider: { LeafspanMindMapLineSupport.lineAt($0, in: lines) }
            )
        )
    }

    func testHasSafelyIndentedListContentGuardsBaseIndentOverflow() {
        let lines = ["- Root", "  continuation"]
        XCTAssertFalse(
            LeafspanMindMapLineSupport.hasSafelyIndentedListContent(
                lines,
                from: 0,
                to: 1,
                baseIndent: Int.max
            )
        )
        XCTAssertFalse(
            LeafspanMindMapLineSupport.hasSafelyIndentedListContent(
                lines,
                from: 0,
                to: 1,
                baseIndent: Int.max - 1
            )
        )

        let source = "- Root\n  continuation"
        let offsets = LeafspanMindMapProjection.lineStartOffsets(in: source)
        XCTAssertFalse(
            LeafspanMindMapLineSupport.hasSafelyIndentedListContent(
                in: source,
                lineStartOffsets: offsets,
                from: 0,
                to: 1,
                baseIndent: Int.max
            )
        )
        XCTAssertFalse(
            LeafspanMindMapLineSupport.hasSafelyIndentedListContent(
                in: source,
                lineStartOffsets: offsets,
                from: 0,
                to: 1,
                baseIndent: -5
            )
        )
    }
}
