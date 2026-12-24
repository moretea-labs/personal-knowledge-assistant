import XCTest
@testable import LeafspanShared

final class MindMapEditingCacheTests: XCTestCase {
    func testCachedChildInsertionMatchesUncachedForLFCRLFAndUnicode() {
        let fixtures: [(source: String, parentTitle: String, expected: String)] = [
            (
                "# Root\n- Parent\n- Sibling\n",
                "Parent",
                "# Root\n- Parent\n  - New idea\n- Sibling\n"
            ),
            (
                "# 根\r\n- 父节点\r\n- 兄弟节点\r\n",
                "父节点",
                "# 根\r\n- 父节点\r\n  - New idea\r\n- 兄弟节点\r\n"
            ),
            (
                "# Root\n## 🧭 Parent\n## Sibling",
                "🧭 Parent",
                "# Root\n## 🧭 Parent\n- New idea\n## Sibling"
            )
        ]

        for fixture in fixtures {
            let nodes = LeafspanMindMapProjection.nodes(in: fixture.source)
            let offsets = LeafspanMindMapProjection.lineStartOffsets(in: fixture.source)
            let parent = nodes.first(where: { $0.title == fixture.parentTitle })
            XCTAssertNotNil(parent)

            guard let parent else { continue }
            let uncached = LeafspanMindMapEditing.addChildWithOutcome(
                in: fixture.source,
                parentID: parent.id
            )
            let cached = LeafspanMindMapEditing.addChildWithOutcome(
                in: fixture.source,
                parentID: parent.id,
                cachedNodes: nodes,
                cachedLineStartOffsets: offsets
            )

            XCTAssertEqual(cached?.source, fixture.expected)
            XCTAssertEqual(cached?.source, uncached?.source)
            XCTAssertEqual(cached?.nodeID, uncached?.nodeID)
        }
    }

    func testCachedSiblingInsertionPreservesSubtreeAndUnicodeOffsets() {
        let source = "# 根\n- 🧭 Parent\n  - Child\n- Sibling\n"
        let nodes = LeafspanMindMapProjection.nodes(in: source)
        let offsets = LeafspanMindMapProjection.lineStartOffsets(in: source)
        let parent = nodes.first(where: { $0.title == "🧭 Parent" })

        XCTAssertNotNil(parent)
        guard let parent else { return }

        let result = LeafspanMindMapEditing.addSiblingWithOutcome(
            in: source,
            nodeID: parent.id,
            cachedNodes: nodes,
            cachedLineStartOffsets: offsets
        )

        XCTAssertEqual(
            result?.source,
            "# 根\n- 🧭 Parent\n  - Child\n- New idea\n- Sibling\n"
        )
        XCTAssertEqual(result?.nodeID, 3)
    }

    func testCachedRenamePreservesCRLFAndUTF16Offsets() {
        let source = "# 根\r\n- 🧭 原始标题\r\n- Next\r\n"
        let nodes = LeafspanMindMapProjection.nodes(in: source)
        let offsets = LeafspanMindMapProjection.lineStartOffsets(in: source)
        let node = nodes.first(where: { $0.title == "🧭 原始标题" })

        XCTAssertNotNil(node)
        guard let node else { return }

        let updated = LeafspanMindMapEditing.rename(
            in: source,
            nodeID: node.id,
            to: "新标题",
            cachedNodes: nodes,
            cachedLineStartOffsets: offsets
        )

        XCTAssertEqual(updated, "# 根\r\n- 新标题\r\n- Next\r\n")
    }


    func testCachedChildInsertionAtEndPreservesMissingTrailingNewline() {
        let source = "# Root\n- 🧭 Parent"
        let nodes = LeafspanMindMapProjection.nodes(in: source)
        let offsets = LeafspanMindMapProjection.lineStartOffsets(in: source)
        let parent = nodes.first(where: { $0.title == "🧭 Parent" })

        XCTAssertNotNil(parent)
        guard let parent else { return }

        let result = LeafspanMindMapEditing.addChildWithOutcome(
            in: source,
            parentID: parent.id,
            cachedNodes: nodes,
            cachedLineStartOffsets: offsets
        )

        XCTAssertEqual(result?.source, "# Root\n- 🧭 Parent\n  - New idea")
        XCTAssertEqual(result?.nodeID, 2)
    }

    func testMindMapEditTransactionReversesSourceAndSelectionForUndoRedo() throws {
        let transaction = try XCTUnwrap(LeafspanMindMapEditTransaction(
            beforeSource: "# Plan\n- A\n- B\n",
            afterSource: "# Plan\n- B\n- A\n",
            beforeSelectionID: 2,
            afterSelectionID: 1,
            action: .move
        ))

        let undo = transaction.reversed
        XCTAssertEqual(undo.beforeSource, transaction.afterSource)
        XCTAssertEqual(undo.afterSource, transaction.beforeSource)
        XCTAssertEqual(undo.beforeSelectionID, transaction.afterSelectionID)
        XCTAssertEqual(undo.afterSelectionID, transaction.beforeSelectionID)
        XCTAssertEqual(undo.action, .move)
        XCTAssertEqual(undo.reversed, transaction, "Redo must restore the original transaction.")
    }

    func testMindMapEditTransactionDoesNotRegisterNoOpChanges() {
        XCTAssertNil(LeafspanMindMapEditTransaction(
            beforeSource: "# Plan\n- A\n",
            afterSource: "# Plan\n- A\n",
            beforeSelectionID: 2,
            afterSelectionID: 2,
            action: .edit
        ))
    }

    func testChildInsertionRejectsUnindentedListContinuation() {
        let source = "# Root\n- Parent\nDescription belongs to parent\n- Sibling\n"
        let nodes = LeafspanMindMapProjection.nodes(in: source)
        let offsets = LeafspanMindMapProjection.lineStartOffsets(in: source)
        let parent = nodes.first(where: { $0.title == "Parent" })

        XCTAssertNotNil(parent)
        guard let parent else { return }

        let result = LeafspanMindMapEditing.addChildWithOutcome(
            in: source,
            parentID: parent.id,
            cachedNodes: nodes,
            cachedLineStartOffsets: offsets
        )

        XCTAssertNil(result)
    }

    func testEditingGuardsRejectOutOfBoundsAndIntMaxNodeIDsWithoutTrapping() {
        let source = "# Root\n- Parent\n  - Child\n"
        let badIDs = [-1, Int.min, 99, Int.max]
        for id in badIDs {
            XCTAssertNil(LeafspanMindMapEditing.addSiblingWithOutcome(in: source, nodeID: id))
            XCTAssertNil(LeafspanMindMapEditing.addChildWithOutcome(in: source, parentID: id))
            XCTAssertNil(LeafspanMindMapEditing.rename(in: source, nodeID: id, to: "Renamed"))
            XCTAssertNil(LeafspanMindMapEditing.deleteLeaf(in: source, nodeID: id))
            XCTAssertNil(LeafspanMindMapEditing.deleteNodeSubtree(in: source, nodeID: id))
            XCTAssertNil(LeafspanMindMapEditing.shiftNodeSubtree(in: source, nodeID: id, deeper: true))
            XCTAssertNil(LeafspanMindMapEditing.shiftNodeSubtree(in: source, nodeID: id, deeper: false))
            XCTAssertNil(LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(in: source, nodeID: id, asChildOf: 0))
            XCTAssertNil(LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(in: source, nodeID: 0, asChildOf: id))
            XCTAssertFalse(LeafspanMindMapEditing.isListNode(in: source, nodeID: id))
            XCTAssertNil(LeafspanMindMapEditing.listContinuationIndent(in: source, nodeID: id))
            let availability = LeafspanMindMapEditing.actionAvailability(in: source, nodeID: id)
            XCTAssertFalse(availability.canMoveUp)
            XCTAssertFalse(availability.canMoveDown)
            XCTAssertFalse(availability.canPromote)
            XCTAssertFalse(availability.canDemote)
            XCTAssertFalse(availability.canDeleteLeaf)
        }
    }
}
