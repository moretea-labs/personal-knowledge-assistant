@testable import LeafspanShared
import XCTest

final class MindMapEditingTypesTests: XCTestCase {
    func testDropPlacementMismatchedKindsAlwaysReturnsChild() {
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: true,
                targetIsList: false,
                locationY: 0,
                targetHeight: 100
            ),
            .child
        )
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: false,
                targetIsList: true,
                locationY: 99,
                targetHeight: 100
            ),
            .child
        )
    }

    func testDropPlacementNonPositiveHeightReturnsChild() {
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: true,
                targetIsList: true,
                locationY: 0,
                targetHeight: 0
            ),
            .child
        )
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: false,
                targetIsList: false,
                locationY: -5,
                targetHeight: -20
            ),
            .child
        )
    }

    func testDropPlacementTallNodeUsesCapped16ptEdgeZone() {
        // targetHeight = 100 -> edgeZone = min(16, 25) = 16
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: true,
                targetIsList: true,
                locationY: 15.9,
                targetHeight: 100
            ),
            .before
        )
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: true,
                targetIsList: true,
                locationY: 16.0,
                targetHeight: 100
            ),
            .child
        )
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: true,
                targetIsList: true,
                locationY: 50.0,
                targetHeight: 100
            ),
            .child
        )
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: true,
                targetIsList: true,
                locationY: 84.0,
                targetHeight: 100
            ),
            .child
        )
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: true,
                targetIsList: true,
                locationY: 84.1,
                targetHeight: 100
            ),
            .after
        )
    }

    func testDropPlacementShortNodeUsesQuarterHeightEdgeZone() {
        // targetHeight = 40 -> edgeZone = min(16, 10) = 10
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: false,
                targetIsList: false,
                locationY: 9.9,
                targetHeight: 40
            ),
            .before
        )
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: false,
                targetIsList: false,
                locationY: 10.0,
                targetHeight: 40
            ),
            .child
        )
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: false,
                targetIsList: false,
                locationY: 30.0,
                targetHeight: 40
            ),
            .child
        )
        XCTAssertEqual(
            LeafspanMindMapDropPlacementResolver.placement(
                sourceIsList: false,
                targetIsList: false,
                locationY: 30.1,
                targetHeight: 40
            ),
            .after
        )
    }

    func testEditTransactionRejectsNoOpAndReversesSymmetrically() {
        XCTAssertNil(
            LeafspanMindMapEditTransaction(
                beforeSource: "# Root\n- A",
                afterSource: "# Root\n- A",
                beforeSelectionID: 0,
                afterSelectionID: 1,
                action: .rename
            )
        )

        let tx = LeafspanMindMapEditTransaction(
            beforeSource: "# Root\n- A",
            afterSource: "# Root\n- B",
            beforeSelectionID: 1,
            afterSelectionID: 2,
            action: .rename
        )
        XCTAssertNotNil(tx)
        guard let tx else { return }

        let reversed = tx.reversed
        XCTAssertEqual(reversed.beforeSource, "# Root\n- B")
        XCTAssertEqual(reversed.afterSource, "# Root\n- A")
        XCTAssertEqual(reversed.beforeSelectionID, 2)
        XCTAssertEqual(reversed.afterSelectionID, 1)
        XCTAssertEqual(reversed.action, .rename)
        XCTAssertEqual(reversed.reversed, tx)
    }

    func testEditActionRawValuesAndValueTypes() {
        let actions: [LeafspanMindMapEditAction] = [
            .createMap, .addChild, .addSibling, .rename, .move,
            .promote, .demote, .deleteNode, .deleteBranch, .edit
        ]
        XCTAssertEqual(Set(actions.map(\.rawValue)).count, actions.count)

        let outcome = LeafspanMindMapMoveOutcome(source: "# Root\n- X", movedNodeID: 3)
        XCTAssertEqual(outcome, LeafspanMindMapMoveOutcome(source: "# Root\n- X", movedNodeID: 3))

        let availability = LeafspanMindMapActionAvailability(
            canMoveUp: true,
            canMoveDown: false,
            canPromote: true,
            canDemote: false,
            canDeleteLeaf: true
        )
        XCTAssertTrue(availability.canMoveUp)
        XCTAssertFalse(availability.canMoveDown)
        XCTAssertTrue(availability.canPromote)
        XCTAssertFalse(availability.canDemote)
        XCTAssertTrue(availability.canDeleteLeaf)
    }

    func testDropPlacementNonFiniteInputsReturnChild() {
        let nonFiniteValues: [Double] = [.nan, .infinity, -.infinity]
        for locationY in nonFiniteValues {
            XCTAssertEqual(
                LeafspanMindMapDropPlacementResolver.placement(
                    sourceIsList: true,
                    targetIsList: true,
                    locationY: locationY,
                    targetHeight: 100
                ),
                .child
            )
        }
        for targetHeight in nonFiniteValues {
            XCTAssertEqual(
                LeafspanMindMapDropPlacementResolver.placement(
                    sourceIsList: false,
                    targetIsList: false,
                    locationY: 1,
                    targetHeight: targetHeight
                ),
                .child
            )
        }
    }
}
