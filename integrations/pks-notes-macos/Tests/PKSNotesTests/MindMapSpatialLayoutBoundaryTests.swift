import CoreGraphics
import LeafspanShared
import XCTest
@testable import PKSNotes

final class MindMapSpatialLayoutBoundaryTests: XCTestCase {
    func testTextWidthGuardsNonFiniteCardWidthAndNegativeLinkCount() {
        for invalidWidth in [CGFloat.nan, -.infinity, .infinity] {
            XCTAssertEqual(
                MindMapNodeCardMetrics.textWidth(
                    cardWidth: invalidWidth,
                    depth: 1,
                    style: .classic,
                    hasTask: true,
                    linkCount: 2
                ),
                MindMapNodeCardMetrics.minimumTextWidth
            )
        }

        let negativeLinks = MindMapNodeCardMetrics.textWidth(
            cardWidth: 320,
            depth: 1,
            style: .classic,
            hasTask: false,
            linkCount: -5
        )
        let zeroLinks = MindMapNodeCardMetrics.textWidth(
            cardWidth: 320,
            depth: 1,
            style: .classic,
            hasTask: false,
            linkCount: 0
        )
        XCTAssertEqual(negativeLinks, zeroLinks)
    }

    func testVisiblePlacementIDsAndConnectorsFailOpenOnInvalidViewports() {
        let root = MindMapNode(id: 1, depth: 0, title: "Root")
        let child = MindMapNode(id: 2, depth: 1, title: "Child")
        let placements = [
            MindMapPlacement(
                node: root,
                parentID: nil,
                center: CGPoint(x: 100, y: 100),
                size: CGSize(width: 120, height: 60)
            ),
            MindMapPlacement(
                node: child,
                parentID: 1,
                center: CGPoint(x: 420, y: 100),
                size: CGSize(width: 120, height: 60)
            )
        ]
        let snapshot = MindMapLayoutSnapshot(
            placements: placements,
            size: CGSize(width: 800, height: 400)
        )
        let allIDs: Set<Int> = [1, 2]
        let invalidViewports: [CGRect?] = [
            nil,
            .null,
            .zero,
            CGRect(x: CGFloat.nan, y: 0, width: 100, height: 100),
            CGRect(x: 0, y: CGFloat.infinity, width: 100, height: 100),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 100)
        ]

        for viewport in invalidViewports {
            XCTAssertEqual(
                snapshot.visiblePlacementIDs(in: viewport, pinnedIDs: [99]),
                allIDs.union([99])
            )
            XCTAssertEqual(snapshot.visibleConnectors(in: viewport).count, 1)
        }
    }

    func testExtremeFiniteCoordinatesAndNonPositivePlacementSizesStaySafe() {
        let extremeNode = MindMapNode(id: 10, depth: 0, title: "Extreme")
        let nanChild = MindMapNode(id: 11, depth: 1, title: "NaN")
        let zeroSizeChild = MindMapNode(id: 12, depth: 1, title: "Zero")
        let placements = [
            MindMapPlacement(
                node: extremeNode,
                parentID: nil,
                center: CGPoint(x: CGFloat.greatestFiniteMagnitude, y: -CGFloat.greatestFiniteMagnitude),
                size: CGSize(width: 100, height: 50)
            ),
            MindMapPlacement(
                node: nanChild,
                parentID: 10,
                center: CGPoint(x: CGFloat.nan, y: CGFloat.nan),
                size: CGSize(width: 100, height: 50)
            ),
            MindMapPlacement(
                node: zeroSizeChild,
                parentID: 10,
                center: CGPoint(x: 200, y: 200),
                size: CGSize(width: 0, height: -10)
            )
        ]
        let snapshot = MindMapLayoutSnapshot(
            placements: placements,
            size: CGSize(width: 560, height: 320)
        )
        let smallViewport = CGRect(x: 0, y: 0, width: 500, height: 500)

        let visibleIDs = snapshot.visiblePlacementIDs(in: smallViewport)
        XCTAssertFalse(visibleIDs.contains(10))
        XCTAssertTrue(visibleIDs.contains(11))
        XCTAssertTrue(visibleIDs.contains(12))
        XCTAssertEqual(snapshot.visibleConnectors(in: smallViewport).count, 1)
    }

    func testExtremeFiniteViewportQueriesSafely() {
        let root = MindMapNode(id: 1, depth: 0, title: "Root")
        let placement = MindMapPlacement(
            node: root,
            parentID: nil,
            center: CGPoint(x: 200, y: 200),
            size: CGSize(width: 120, height: 60)
        )
        let snapshot = MindMapLayoutSnapshot(
            placements: [placement],
            size: CGSize(width: 560, height: 320)
        )
        let hugeViewport = CGRect(
            x: -1e12,
            y: -1e12,
            width: 2e12,
            height: 2e12
        )

        XCTAssertEqual(snapshot.visiblePlacementIDs(in: hugeViewport), [1])
        XCTAssertTrue(snapshot.visibleConnectors(in: hugeViewport).isEmpty)
    }
}
