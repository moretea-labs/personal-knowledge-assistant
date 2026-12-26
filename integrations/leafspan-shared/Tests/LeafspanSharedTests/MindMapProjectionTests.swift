@testable import LeafspanShared
import XCTest

final class MindMapProjectionTests: XCTestCase {
    func testParentIDsAndChildrenByID() {
        XCTAssertTrue(LeafspanMindMapProjection.parentIDs(in: []).isEmpty)
        XCTAssertTrue(LeafspanMindMapProjection.parentByID(in: []).isEmpty)
        XCTAssertTrue(LeafspanMindMapProjection.childrenByID(in: []).isEmpty)

        let single = [LeafspanMindMapNode(id: 0, depth: 0, title: "Only")]
        XCTAssertTrue(LeafspanMindMapProjection.parentIDs(in: single).isEmpty)
        XCTAssertTrue(LeafspanMindMapProjection.parentByID(in: single).isEmpty)
        XCTAssertTrue(LeafspanMindMapProjection.childrenByID(in: single).isEmpty)

        let tree = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "Root A"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "Child A1"),
            LeafspanMindMapNode(id: 2, depth: 2, title: "Grandchild A1a"),
            LeafspanMindMapNode(id: 3, depth: 1, title: "Child A2"),
            LeafspanMindMapNode(id: 4, depth: 0, title: "Root B"),
            LeafspanMindMapNode(id: 5, depth: 1, title: "Child B1")
        ]

        XCTAssertEqual(LeafspanMindMapProjection.parentIDs(in: tree), [0, 1, 4])
        XCTAssertEqual(
            LeafspanMindMapProjection.parentByID(in: tree),
            [1: 0, 2: 1, 3: 0, 5: 4]
        )
        XCTAssertEqual(
            LeafspanMindMapProjection.childrenByID(in: tree),
            [0: [1, 3], 1: [2], 4: [5]]
        )
    }

    func testVisibleNodesWithCollapsedSubtrees() {
        let tree = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "Root"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "A"),
            LeafspanMindMapNode(id: 2, depth: 2, title: "A1"),
            LeafspanMindMapNode(id: 3, depth: 3, title: "A1a"),
            LeafspanMindMapNode(id: 4, depth: 1, title: "B"),
            LeafspanMindMapNode(id: 5, depth: 2, title: "B1")
        ]

        XCTAssertEqual(LeafspanMindMapProjection.visibleNodes(in: tree, collapsed: []), tree)
        XCTAssertEqual(
            LeafspanMindMapProjection.visibleNodes(in: tree, collapsed: [0]).map(\.id),
            [0]
        )
        XCTAssertEqual(
            LeafspanMindMapProjection.visibleNodes(in: tree, collapsed: [1]).map(\.id),
            [0, 1, 4, 5]
        )
        // Collapsing a node AND one of its descendants hides the whole outer subtree.
        XCTAssertEqual(
            LeafspanMindMapProjection.visibleNodes(in: tree, collapsed: [1, 2]).map(\.id),
            [0, 1, 4, 5]
        )
        // Collapsing a leaf changes nothing.
        XCTAssertEqual(
            LeafspanMindMapProjection.visibleNodes(in: tree, collapsed: [5]).map(\.id),
            [0, 1, 2, 3, 4, 5]
        )
    }

    func testBranchIndicesAcrossMultipleRoots() {
        let nodes = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "Root 1"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "Branch 1"),
            LeafspanMindMapNode(id: 2, depth: 2, title: "Sub 1"),
            LeafspanMindMapNode(id: 3, depth: 1, title: "Branch 2"),
            LeafspanMindMapNode(id: 4, depth: 2, title: "Sub 2"),
            LeafspanMindMapNode(id: 5, depth: 0, title: "Root 2"),
            LeafspanMindMapNode(id: 6, depth: 1, title: "R2 Branch 1")
        ]

        XCTAssertEqual(
            LeafspanMindMapProjection.branchIndices(nodes),
            [0: 0, 1: 1, 2: 1, 3: 2, 4: 2, 5: 0, 6: 1]
        )
    }

    func testLineStartOffsetsAndCaretRange() {
        let markdown = "# 标题 🚀\nbody line\n## Next\n"
        let offsets = LeafspanMindMapProjection.lineStartOffsets(in: markdown)
        let line0Length = ("# 标题 🚀\n" as NSString).length
        let line1Length = ("body line\n" as NSString).length
        let line2Length = ("## Next\n" as NSString).length

        XCTAssertEqual(offsets, [0, line0Length, line0Length + line1Length, line0Length + line1Length + line2Length])
        XCTAssertEqual(
            LeafspanMindMapProjection.caretRange(atNodeID: 2, lineStartOffsets: offsets),
            NSRange(location: line0Length + line1Length, length: 0)
        )
        XCTAssertNil(LeafspanMindMapProjection.caretRange(atNodeID: -1, lineStartOffsets: offsets))
        XCTAssertNil(LeafspanMindMapProjection.caretRange(atNodeID: 99, lineStartOffsets: offsets))
    }

    func testNodeIDAtUTF16Offset() {
        XCTAssertNil(LeafspanMindMapProjection.nodeID(atUTF16Offset: 0, lineStartOffsets: [], nodes: []))
        XCTAssertNil(LeafspanMindMapProjection.nodeID(atUTF16Offset: 0, lineStartOffsets: [0], nodes: []))

        let markdown = "intro text\n# Root 🧠\nattached paragraph\n## Child\nchild note"
        let offsets = LeafspanMindMapProjection.lineStartOffsets(in: markdown)
        let nodes = LeafspanMindMapProjection.nodes(in: markdown)

        XCTAssertEqual(nodes.map(\.id), [1, 3])
        // Offset before first structural node returns nil.
        XCTAssertNil(LeafspanMindMapProjection.nodeID(atUTF16Offset: 3, lineStartOffsets: offsets, nodes: nodes))
        // Negative offset clamps to 0 (still before first node).
        XCTAssertNil(LeafspanMindMapProjection.nodeID(atUTF16Offset: -5, lineStartOffsets: offsets, nodes: nodes))

        // Inside Root title and its attached paragraph both resolve to node 1.
        XCTAssertEqual(LeafspanMindMapProjection.nodeID(atUTF16Offset: offsets[1] + 2, in: markdown), 1)
        XCTAssertEqual(LeafspanMindMapProjection.nodeID(atUTF16Offset: offsets[2] + 5, lineStartOffsets: offsets, nodes: nodes), 1)

        // Inside Child title and trailing note both resolve to node 3.
        XCTAssertEqual(LeafspanMindMapProjection.nodeID(atUTF16Offset: offsets[3], lineStartOffsets: offsets, nodes: nodes), 3)
        XCTAssertEqual(LeafspanMindMapProjection.nodeID(atUTF16Offset: offsets[4] + 4, lineStartOffsets: offsets, nodes: nodes), 3)
    }

    func testRebasedNodeIDsAndAmbiguousTitleDisambiguation() {
        XCTAssertTrue(LeafspanMindMapProjection.rebasedNodeIDs([1], from: [], to: []).isEmpty)

        // Identical structure with shifted line IDs uses the fast in-place path.
        let oldSame = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "Root"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "Item", attachedBodyFingerprint: 11),
            LeafspanMindMapNode(id: 2, depth: 1, title: "Item", attachedBodyFingerprint: 22)
        ]
        let newSame = [
            LeafspanMindMapNode(id: 3, depth: 0, title: "Root"),
            LeafspanMindMapNode(id: 4, depth: 1, title: "Item", attachedBodyFingerprint: 11),
            LeafspanMindMapNode(id: 5, depth: 1, title: "Item", attachedBodyFingerprint: 22)
        ]
        XCTAssertEqual(
            LeafspanMindMapProjection.rebasedNodeIDs([1, 2], from: oldSame, to: newSame),
            [4, 5]
        )
        XCTAssertTrue(LeafspanMindMapProjection.rebasedNodeIDs([], from: oldSame, to: newSame).isEmpty)

        // Duplicate "Notes" headings under different parents disambiguate cleanly even after reordering.
        let oldTree = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "Doc"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "Alpha"),
            LeafspanMindMapNode(id: 2, depth: 2, title: "Notes", attachedBodyFingerprint: 101),
            LeafspanMindMapNode(id: 3, depth: 1, title: "Beta"),
            LeafspanMindMapNode(id: 4, depth: 2, title: "Notes", attachedBodyFingerprint: 202)
        ]
        let reorderedTree = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "Doc"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "Beta"),
            LeafspanMindMapNode(id: 2, depth: 2, title: "Notes", attachedBodyFingerprint: 202),
            LeafspanMindMapNode(id: 3, depth: 1, title: "Alpha"),
            LeafspanMindMapNode(id: 4, depth: 2, title: "Notes", attachedBodyFingerprint: 101)
        ]
        let map = LeafspanMindMapProjection.lineIndexMap(from: oldTree, to: reorderedTree)
        XCTAssertEqual(map[2], 4)
        XCTAssertEqual(map[4], 2)
    }

    func testNodesIgnoresFencedCodeBlocksAndFrontmatter() {
        let markdown = [
            "---",
            "title: Spec",
            "---",
            "# Root",
            "```markdown",
            "## Not a Heading",
            "- Not a List Item",
            "```",
            "~~~md",
            "### Also Not a Heading",
            "~~~",
            "## Real Section"
        ].joined(separator: "\n")

        let nodes = LeafspanMindMapProjection.nodes(in: markdown)
        XCTAssertEqual(nodes.map(\.title), ["Root", "Real Section"])
        XCTAssertEqual(nodes.map(\.id), [3, 11])
    }
}
