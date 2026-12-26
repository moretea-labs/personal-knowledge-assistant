@testable import LeafspanShared
import XCTest

final class MindMapSubtreeOperationsTests: XCTestCase {
    func testEditContextValidAndInvalid() {
        let source = "# Root\n- Alpha\n  - Beta\n## Section\n"
        let rootCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 0)
        XCTAssertNotNil(rootCtx)
        XCTAssertEqual(rootCtx?.node.id, 0)
        XCTAssertEqual(rootCtx?.position, 0)

        let alphaCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 1)
        XCTAssertNotNil(alphaCtx)
        XCTAssertEqual(alphaCtx?.node.id, 1)

        XCTAssertNil(LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 99))
    }

    func testCanShiftNodeSubtreeForHeadings() {
        let source = [
            "# Root",
            "## First",
            "## Second",
            "###### Deepest",
            "## Third"
        ].joined(separator: "\n")

        let rootCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 0)!
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(rootCtx, deeper: false))
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(rootCtx, deeper: true))

        let firstCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 1)!
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(firstCtx, deeper: true))
        XCTAssertTrue(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(firstCtx, deeper: false))

        // Shifting "## Second" deeper is blocked because its descendant "###### Deepest" would exceed H6.
        let secondCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 2)!
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(secondCtx, deeper: true))
        XCTAssertTrue(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(secondCtx, deeper: false))

        let deepestCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 3)!
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(deepestCtx, deeper: true))
        XCTAssertTrue(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(deepestCtx, deeper: false))

        let thirdCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 4)!
        XCTAssertTrue(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(thirdCtx, deeper: true))
        XCTAssertTrue(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(thirdCtx, deeper: false))
    }

    func testCanShiftNodeSubtreeForLists() {
        let source = [
            "# Root",
            "- First",
            "- Second",
            "  - Child"
        ].joined(separator: "\n")

        let firstCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 1)!
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(firstCtx, deeper: true))
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(firstCtx, deeper: false))

        let secondCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 2)!
        XCTAssertTrue(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(secondCtx, deeper: true))
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(secondCtx, deeper: false))

        let childCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 3)!
        XCTAssertTrue(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(childCtx, deeper: false))
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(childCtx, deeper: true))
    }

    func testCanDeleteLeafBoundaries() {
        let singleHeading = "# Only"
        let singleCtx = LeafspanMindMapSubtreeOperations.editContext(in: singleHeading, nodeID: 0)!
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canDeleteLeaf(singleCtx))

        let withChild = "# Parent\n## Child\n## Leaf"
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canDeleteLeaf(
            LeafspanMindMapSubtreeOperations.editContext(in: withChild, nodeID: 0)!
        ))
        XCTAssertTrue(LeafspanMindMapSubtreeOperations.canDeleteLeaf(
            LeafspanMindMapSubtreeOperations.editContext(in: withChild, nodeID: 1)!
        ))

        let listWithBlankAndParagraph = "# Root\n- Item\n\nEnclosing paragraph"
        XCTAssertTrue(LeafspanMindMapSubtreeOperations.canDeleteLeaf(
            LeafspanMindMapSubtreeOperations.editContext(in: listWithBlankAndParagraph, nodeID: 1)!
        ))

        let listWithContinuation = "# Root\n- Item\n  continuation text"
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canDeleteLeaf(
            LeafspanMindMapSubtreeOperations.editContext(in: listWithContinuation, nodeID: 1)!
        ))
    }

    func testAdjacentSiblingIDAndMoveNodeToAdjacentSibling() {
        let source = [
            "# Root",
            "- One",
            "- Two",
            "- Three"
        ].joined(separator: "\n")

        let oneCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 1)!
        let twoCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 2)!
        let threeCtx = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: 3)!

        XCTAssertNil(LeafspanMindMapSubtreeOperations.adjacentSiblingID(in: oneCtx, direction: .up))
        XCTAssertEqual(LeafspanMindMapSubtreeOperations.adjacentSiblingID(in: oneCtx, direction: .down), 2)
        XCTAssertEqual(LeafspanMindMapSubtreeOperations.adjacentSiblingID(in: twoCtx, direction: .up), 1)
        XCTAssertEqual(LeafspanMindMapSubtreeOperations.adjacentSiblingID(in: twoCtx, direction: .down), 3)
        XCTAssertEqual(LeafspanMindMapSubtreeOperations.adjacentSiblingID(in: threeCtx, direction: .up), 2)
        XCTAssertNil(LeafspanMindMapSubtreeOperations.adjacentSiblingID(in: threeCtx, direction: .down))

        let movedUp = LeafspanMindMapSubtreeOperations.moveNodeToAdjacentSibling(
            in: source,
            context: twoCtx,
            direction: .up
        )
        XCTAssertEqual(movedUp?.movedNodeID, 1)
        XCTAssertEqual(movedUp?.source, "# Root\n- Two\n- One\n- Three")

        XCTAssertNil(LeafspanMindMapSubtreeOperations.moveNodeToAdjacentSibling(
            in: source,
            context: oneCtx,
            direction: .up
        ))
    }

    func testDeleteListSubtreePreservesBOMAndRejectsInvalidCases() {
        let bomSource = "\u{FEFF}# Root\n- Keep\n- Drop\n  - Child"
        let deleted = LeafspanMindMapSubtreeOperations.deleteListSubtree(in: bomSource, nodeID: 2)
        XCTAssertEqual(deleted, "\u{FEFF}# Root\n- Keep")

        // Reject deleting non-list heading
        XCTAssertNil(LeafspanMindMapSubtreeOperations.deleteListSubtree(in: bomSource, nodeID: 0))

        // Reject deleting the only remaining node(s) in the document
        let listOnly = "- Only\n  - Child"
        XCTAssertNil(LeafspanMindMapSubtreeOperations.deleteListSubtree(in: listOnly, nodeID: 0))

        // Reject deleting subtree that encloses a non-list paragraph
        let withParagraph = "# Root\n- Item\n  paragraph line\n- Next"
        XCTAssertNil(LeafspanMindMapSubtreeOperations.deleteListSubtree(in: withParagraph, nodeID: 1))
    }

    func testMoveListSubtreeWithOutcomePlacementsAndGuards() {
        let source = [
            "# Root",
            "- Alpha",
            "  - A1",
            "- Beta"
        ].joined(separator: "\n")

        // Self-move rejected
        XCTAssertNil(LeafspanMindMapSubtreeOperations.moveListSubtreeWithOutcome(
            in: source, nodeID: 1, relativeTo: 1, placement: .after
        ))

        // Moving ancestor into its own descendant rejected
        XCTAssertNil(LeafspanMindMapSubtreeOperations.moveListSubtreeWithOutcome(
            in: source, nodeID: 1, relativeTo: 2, placement: .child
        ))

        // Move Beta before Alpha
        let movedBefore = LeafspanMindMapSubtreeOperations.moveListSubtreeWithOutcome(
            in: source, nodeID: 3, relativeTo: 1, placement: .before
        )
        XCTAssertEqual(movedBefore?.movedNodeID, 1)
        XCTAssertEqual(movedBefore?.source, "# Root\n- Beta\n- Alpha\n  - A1")

        // Move Beta as child of Alpha (lands beside A1)
        let movedChild = LeafspanMindMapSubtreeOperations.moveListSubtreeWithOutcome(
            in: source, nodeID: 3, relativeTo: 1, placement: .child
        )
        XCTAssertEqual(movedChild?.movedNodeID, 2)
        XCTAssertEqual(movedChild?.source, "# Root\n- Alpha\n  - Beta\n  - A1")

        // Preserves CRLF + BOM
        let crlfSource = "\u{FEFF}# Root\r\n- Alpha\r\n- Beta"
        let movedCRLF = LeafspanMindMapSubtreeOperations.moveListSubtreeWithOutcome(
            in: crlfSource, nodeID: 2, relativeTo: 1, placement: .before
        )
        XCTAssertEqual(movedCRLF?.source, "\u{FEFF}# Root\r\n- Beta\r\n- Alpha")
    }

    func testMoveHeadingSubtreeWithOutcomeRelevelsAndPreservesBOMAndCRLF() {
        let source = [
            "# Root",
            "## A",
            "### A1",
            "## B"
        ].joined(separator: "\n")

        // Moving heading into its own descendant is rejected
        XCTAssertNil(LeafspanMindMapSubtreeOperations.moveHeadingSubtreeWithOutcome(
            in: source, nodeID: 1, relativeTo: 2, placement: .child
        ))

        // Move B before A
        let movedBefore = LeafspanMindMapSubtreeOperations.moveHeadingSubtreeWithOutcome(
            in: source, nodeID: 3, relativeTo: 1, placement: .before
        )
        XCTAssertEqual(movedBefore?.movedNodeID, 1)
        XCTAssertEqual(movedBefore?.source, "# Root\n## B\n## A\n### A1")

        // Move A (and A1) as child of B -> relevels to ### A / #### A1
        let movedChild = LeafspanMindMapSubtreeOperations.moveHeadingSubtreeWithOutcome(
            in: source, nodeID: 1, relativeTo: 3, placement: .child
        )
        XCTAssertEqual(movedChild?.movedNodeID, 2)
        XCTAssertEqual(movedChild?.source, "# Root\n## B\n### A\n#### A1")

        // Preserves CRLF + BOM
        let crlfSource = "\u{FEFF}# Root\r\n## A\r\n## B"
        let movedCRLF = LeafspanMindMapSubtreeOperations.moveHeadingSubtreeWithOutcome(
            in: crlfSource, nodeID: 2, relativeTo: 1, placement: .before
        )
        XCTAssertEqual(movedCRLF?.source, "\u{FEFF}# Root\r\n## B\r\n## A")

        // Self-move rejected
        XCTAssertNil(LeafspanMindMapSubtreeOperations.moveHeadingSubtreeWithOutcome(
            in: source, nodeID: 1, relativeTo: 1, placement: .after
        ))
    }

    func testOutOfBoundsEditContextAndHelperGuardsDoNotTrap() {
        let validNode = LeafspanMindMapNode(id: 0, depth: 0, title: "Root")
        let oobNode = LeafspanMindMapNode(id: 5, depth: 1, title: "Ghost")

        // Position out of bounds
        let badPosCtx = LeafspanMindMapLineSupport.EditContext(
            parsed: [validNode],
            position: 3,
            node: validNode,
            lines: ["# Root"]
        )
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(badPosCtx, deeper: true))
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canDeleteLeaf(badPosCtx))

        // node.id out of bounds for lines
        let badLineCtx = LeafspanMindMapLineSupport.EditContext(
            parsed: [validNode, oobNode],
            position: 1,
            node: oobNode,
            lines: ["# Root"]
        )
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(badLineCtx, deeper: true))
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(badLineCtx, deeper: false))
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canDeleteLeaf(badLineCtx))
        XCTAssertNil(LeafspanMindMapSubtreeOperations.adjacentSiblingID(in: badLineCtx, direction: .up))

        // Valid node with an out-of-bounds sibling in parsed does not trap during sibling filtering
        let mixedCtx = LeafspanMindMapLineSupport.EditContext(
            parsed: [validNode, oobNode],
            position: 0,
            node: validNode,
            lines: ["# Root"]
        )
        XCTAssertNil(LeafspanMindMapSubtreeOperations.adjacentSiblingID(in: mixedCtx, direction: .down))

        // Heading subtree shift with out-of-bounds descendant id returns false cleanly
        let badHeadingCtx = LeafspanMindMapLineSupport.EditContext(
            parsed: [validNode, oobNode],
            position: 0,
            node: validNode,
            lines: ["# Root", "## Other"]
        )
        XCTAssertFalse(LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(badHeadingCtx, deeper: false))

        // resolveListMoveInsertion guards out-of-bounds targetID / targetPosition
        XCTAssertNil(LeafspanMindMapSubtreeOperations.resolveListMoveInsertion(
            lines: ["- A"],
            parsed: [LeafspanMindMapNode(id: 0, depth: 0, title: "A")],
            targetPosition: 0,
            targetID: 9,
            placement: .after,
            count: 1
        ))
        XCTAssertNil(LeafspanMindMapSubtreeOperations.resolveListMoveInsertion(
            lines: ["- A"],
            parsed: [LeafspanMindMapNode(id: 0, depth: 0, title: "A")],
            targetPosition: 4,
            targetID: 0,
            placement: .after,
            count: 1
        ))

        // prepareMovedListLines rejects empty and out-of-bounds ranges
        XCTAssertNil(LeafspanMindMapSubtreeOperations.prepareMovedListLines(
            ["- A"],
            range: 0..<0,
            delta: 0,
            sourceMarker: .bullet("-"),
            targetMarker: nil,
            placement: .after
        ))
        XCTAssertNil(LeafspanMindMapSubtreeOperations.prepareMovedListLines(
            ["- A"],
            range: 0..<5,
            delta: 0,
            sourceMarker: .bullet("-"),
            targetMarker: nil,
            placement: .after
        ))
    }

    func testResolveListMoveInsertionGuardsCountAndMalformedChildBounds() {
        let root = LeafspanMindMapNode(id: 1, depth: 0, title: "Target")
        let earlier = LeafspanMindMapNode(id: 0, depth: 1, title: "MalformedChild")
        let lines = ["- Earlier", "- Target"]

        // Negative or exceeding count is rejected cleanly.
        XCTAssertNil(LeafspanMindMapSubtreeOperations.resolveListMoveInsertion(
            lines: lines,
            parsed: [root],
            targetPosition: 0,
            targetID: 1,
            placement: .after,
            count: -1
        ))
        XCTAssertNil(LeafspanMindMapSubtreeOperations.resolveListMoveInsertion(
            lines: lines,
            parsed: [root],
            targetPosition: 0,
            targetID: 1,
            placement: .child,
            count: lines.count + 1
        ))

        // A child node whose id precedes targetID must not place .child insertion before targetID.
        XCTAssertNil(LeafspanMindMapSubtreeOperations.resolveListMoveInsertion(
            lines: lines,
            parsed: [root, earlier],
            targetPosition: 0,
            targetID: 1,
            placement: .child,
            count: lines.count
        ))

        // A sibling whose id precedes targetID must not yield targetEnd < targetID for .after.
        let earlierSibling = LeafspanMindMapNode(id: 0, depth: 0, title: "MalformedSibling")
        XCTAssertNil(LeafspanMindMapSubtreeOperations.resolveListMoveInsertion(
            lines: lines,
            parsed: [root, earlierSibling],
            targetPosition: 0,
            targetID: 1,
            placement: .after,
            count: lines.count
        ))

        // Valid .after still works when bounds are coherent.
        let valid = LeafspanMindMapSubtreeOperations.resolveListMoveInsertion(
            lines: lines,
            parsed: [root],
            targetPosition: 0,
            targetID: 1,
            placement: .after,
            count: lines.count
        )
        XCTAssertEqual(valid?.insertionLine, 2)
        XCTAssertEqual(valid?.desiredIndent, 0)
    }
}
