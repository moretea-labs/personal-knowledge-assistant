import XCTest
@testable import PKSNotes

/// Pure selection/anchor rules used by MindMapCanvas editing state.
final class MindMapCanvasEditingStateTests: XCTestCase {
    // MARK: - Expected rebase (known node ID after a local edit)

    func testExpectedRebaseKeepsRenamedNodeWhenTitleBecomesDuplicated() throws {
        // Renaming the placeholder to an existing sibling title makes the
        // title diff ambiguous; the known line index must still win.
        let source = "# Root\n- Pros\n- New idea\n"
        let renamedID = 2
        let updated = try XCTUnwrap(
            MindMapOutline.rename(in: source, nodeID: renamedID, to: "Pros")
        )
        let projected = MindMapOutline.nodes(in: updated)
        XCTAssertEqual(projected.filter { $0.title == "Pros" }.count, 2)
        XCTAssertEqual(projected.first(where: { $0.id == renamedID })?.title, "Pros")

        let diffResult = MindMapOutline.lineIndexMap(
            from: MindMapOutline.nodes(in: source),
            to: projected
        )[renamedID]
        let expected = MindMapExpectedRebase(
            source: updated, pendingNodeID: renamedID, nodeID: renamedID
        )
        XCTAssertEqual(
            MindMapExpectedRebase.resolve(
                renamedID,
                expected: expected,
                projectedSource: updated,
                projectedNodeIDs: Set(projected.map(\.id)),
                fallback: diffResult
            ),
            renamedID
        )
    }

    func testExpectedRebaseUsesReportedMovedNodeLine() throws {
        let source = "# Root\n- A\n  - A1\n- B\n- C"
        let outcome = try XCTUnwrap(
            MindMapOutline.moveNodeSubtreeWithOutcome(in: source, nodeID: 4, asChildOf: 1)
        )
        let projected = MindMapOutline.nodes(in: outcome.source)
        let expected = MindMapExpectedRebase(
            source: outcome.source, pendingNodeID: 4, nodeID: outcome.movedNodeID
        )
        let resolved = MindMapExpectedRebase.resolve(
            4,
            expected: expected,
            projectedSource: outcome.source,
            projectedNodeIDs: Set(projected.map(\.id)),
            fallback: nil
        )
        XCTAssertEqual(resolved, outcome.movedNodeID)
        XCTAssertEqual(projected.first(where: { $0.id == resolved })?.title, "C")
    }

    func testExpectedRebaseKeepsCreatedPlaceholderAmongDuplicatePlaceholders() throws {
        let source = "# Root\n- New idea\n"
        let outcome = try XCTUnwrap(MindMapOutline.addChildWithOutcome(in: source, parentID: 1))
        let projected = MindMapOutline.nodes(in: outcome.source)
        XCTAssertEqual(projected.filter { $0.title == "New idea" }.count, 2)

        let expected = MindMapExpectedRebase(
            source: outcome.source, pendingNodeID: outcome.nodeID, nodeID: outcome.nodeID
        )
        XCTAssertEqual(
            MindMapExpectedRebase.resolve(
                outcome.nodeID,
                expected: expected,
                projectedSource: outcome.source,
                projectedNodeIDs: Set(projected.map(\.id)),
                fallback: nil
            ),
            outcome.nodeID
        )
    }

    func testExpectedRebaseFallsBackWhenItDoesNotDescribeThisProjection() {
        let expected = MindMapExpectedRebase(source: "# Root\n- B\n", pendingNodeID: 1, nodeID: 1)
        let ids: Set<Int> = [0, 1]

        // The note changed again (for example in the Markdown editor).
        XCTAssertEqual(
            MindMapExpectedRebase.resolve(
                1, expected: expected, projectedSource: "# Root\n- B\n- C\n",
                projectedNodeIDs: [0, 1, 2], fallback: 2
            ),
            2
        )
        // The selection is no longer the edited node.
        XCTAssertEqual(
            MindMapExpectedRebase.resolve(
                0, expected: expected, projectedSource: expected.source,
                projectedNodeIDs: ids, fallback: 0
            ),
            0
        )
        XCTAssertNil(
            MindMapExpectedRebase.resolve(
                nil, expected: expected, projectedSource: expected.source,
                projectedNodeIDs: ids, fallback: nil
            )
        )
        // The reported node is not a node of the projected source.
        XCTAssertEqual(
            MindMapExpectedRebase.resolve(
                1, expected: expected, projectedSource: expected.source,
                projectedNodeIDs: [0], fallback: nil
            ),
            nil
        )
        // No expectation: the title-diff result is used unchanged.
        XCTAssertEqual(
            MindMapExpectedRebase.resolve(
                1, expected: nil, projectedSource: expected.source,
                projectedNodeIDs: ids, fallback: 1
            ),
            1
        )
    }

    // MARK: - Anchor for Tab/Return node creation

    func testInteractiveCreationKeepsRootFallbackWithoutSelection() {
        XCTAssertEqual(
            MindMapNodeCreationAnchor.resolve(
                selectedID: nil, nodeIDs: [0, 1, 2], rootID: 0, allowsRootFallback: true
            ),
            0
        )
        XCTAssertEqual(
            MindMapNodeCreationAnchor.resolve(
                selectedID: 2, nodeIDs: [0, 1, 2], rootID: 0, allowsRootFallback: true
            ),
            2
        )
    }

    func testQueuedCreationIsDroppedInsteadOfFallingBackToRoot() {
        // Selection lost by a failed rebase.
        XCTAssertNil(
            MindMapNodeCreationAnchor.resolve(
                selectedID: nil, nodeIDs: [0, 1, 2], rootID: 0, allowsRootFallback: false
            )
        )
        // Selection that no longer exists in the projection.
        XCTAssertNil(
            MindMapNodeCreationAnchor.resolve(
                selectedID: 7, nodeIDs: [0, 1, 2], rootID: 0, allowsRootFallback: false
            )
        )
        XCTAssertEqual(
            MindMapNodeCreationAnchor.resolve(
                selectedID: 2, nodeIDs: [0, 1, 2], rootID: 0, allowsRootFallback: false
            ),
            2
        )
    }

    // MARK: - Revealing the inline editor's card

    func testEditingRevealExpandsEveryCollapsedAncestor() {
        let nodes = MindMapOutline.nodes(in: "# Root\n- A\n  - A1\n    - A11\n- B")
        XCTAssertEqual(nodes.map(\.id), [0, 1, 2, 3, 4])

        XCTAssertEqual(
            MindMapEditingReveal.collapsedIDsToExpand(
                revealing: 3, includingNode: false, in: nodes, collapsed: [1, 2, 4]
            ),
            [1, 2]
        )
        // A new child also needs its parent open; a sibling does not.
        XCTAssertEqual(
            MindMapEditingReveal.collapsedIDsToExpand(
                revealing: 2, includingNode: true, in: nodes, collapsed: [2]
            ),
            [2]
        )
        XCTAssertEqual(
            MindMapEditingReveal.collapsedIDsToExpand(
                revealing: 2, includingNode: false, in: nodes, collapsed: [2]
            ),
            []
        )
        XCTAssertEqual(
            MindMapEditingReveal.collapsedIDsToExpand(
                revealing: 4, includingNode: false, in: nodes, collapsed: [1, 2]
            ),
            []
        )
        XCTAssertEqual(
            MindMapEditingReveal.collapsedIDsToExpand(
                revealing: 3, includingNode: true, in: nodes, collapsed: []
            ),
            []
        )
    }
}
