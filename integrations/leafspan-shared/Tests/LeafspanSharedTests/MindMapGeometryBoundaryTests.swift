import CoreGraphics
import XCTest
@testable import LeafspanShared

final class MindMapGeometryBoundaryTests: XCTestCase {
    func testInitialInsetNormalizesNonFiniteAndClampsBounds() {
        XCTAssertEqual(LeafspanMindMapViewportGeometry.initialInset(for: .nan), 12)
        XCTAssertEqual(LeafspanMindMapViewportGeometry.initialInset(for: .infinity), 12)
        XCTAssertEqual(LeafspanMindMapViewportGeometry.initialInset(for: -.infinity), 12)
        XCTAssertEqual(LeafspanMindMapViewportGeometry.initialInset(for: 100), 12)
        XCTAssertEqual(LeafspanMindMapViewportGeometry.initialInset(for: 500), 20)
        XCTAssertEqual(LeafspanMindMapViewportGeometry.initialInset(for: 1200), 24)
    }

    func testVisibleRectAndMapPointRejectSubnormalZoomOverflow() {
        let mapSize = CGSize(width: 1000, height: 800)
        let viewport = CGSize(width: 800, height: 600)
        let offset = CGSize(width: 0, height: 0)

        XCTAssertNil(
            LeafspanMindMapViewportGeometry.visibleRect(
                mapSize: mapSize,
                viewport: viewport,
                offset: offset,
                zoom: 1e-308
            )
        )
        XCTAssertNil(
            LeafspanMindMapViewportGeometry.mapPoint(
                fromScreenPoint: CGPoint(x: 100, y: 100),
                mapSize: mapSize,
                viewport: viewport,
                offset: offset,
                zoom: 1e-308
            )
        )

        let rect = LeafspanMindMapViewportGeometry.visibleRect(
            mapSize: mapSize,
            viewport: viewport,
            offset: offset,
            zoom: 1.0,
            overscan: .nan
        )
        XCTAssertEqual(rect, CGRect(x: 100, y: 100, width: 800, height: 600))
    }

    func testCenteredOffsetGuardsNonFiniteAndNonPositiveZoom() {
        let mapSize = CGSize(width: 800, height: 600)
        XCTAssertEqual(
            LeafspanMindMapViewportGeometry.centeredOffset(for: CGPoint(x: CGFloat.nan, y: 0), mapSize: mapSize, zoom: 1),
            .zero
        )
        XCTAssertEqual(
            LeafspanMindMapViewportGeometry.centeredOffset(for: CGPoint(x: 100, y: 100), mapSize: mapSize, zoom: 0),
            .zero
        )
        XCTAssertEqual(
            LeafspanMindMapViewportGeometry.centeredOffset(for: CGPoint(x: 100, y: 100), mapSize: mapSize, zoom: -1),
            .zero
        )
        XCTAssertEqual(
            LeafspanMindMapViewportGeometry.centeredOffset(for: CGPoint(x: -1e308, y: 0), mapSize: mapSize, zoom: 10),
            .zero
        )
        XCTAssertEqual(
            LeafspanMindMapViewportGeometry.centeredOffset(for: CGPoint(x: 200, y: 150), mapSize: mapSize, zoom: 2),
            CGSize(width: 400, height: 300)
        )
    }

    func testOffsetPreservingAnchorGuardsNonFiniteInputsAndOverflowFactor() {
        let offset = CGSize(width: 12, height: -8)
        let viewport = CGSize(width: 800, height: 600)
        let anchor = CGPoint(x: 400, y: 300)

        XCTAssertEqual(
            LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
                offset, from: 1, to: 2, anchor: CGPoint(x: CGFloat.nan, y: 300), viewport: viewport
            ),
            offset
        )
        XCTAssertEqual(
            LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
                offset, from: 1, to: 2, anchor: anchor, viewport: CGSize(width: CGFloat.infinity, height: 600)
            ),
            offset
        )
        XCTAssertEqual(
            LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
                offset, from: 1, to: 0, anchor: anchor, viewport: viewport
            ),
            offset
        )
        XCTAssertEqual(
            LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
                offset, from: 1e-308, to: 1e308, anchor: anchor, viewport: viewport
            ),
            offset
        )
        let valid = LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
            offset, from: 1, to: 2, anchor: anchor, viewport: viewport
        )
        XCTAssertEqual(valid, CGSize(width: 24, height: -16))
    }

    func testTreeLayoutGuardsNonFiniteParametersAndMinimumSize() {
        let nodes = [LeafspanMindMapNode(id: 0, depth: 0, title: "Root")]
        let sizes = [0: CGSize(width: 120, height: 40)]

        let badMargin = LeafspanMindMapTreeLayout.layout(
            nodes: nodes,
            nodeSizes: sizes,
            margin: .nan,
            columnStride: 160,
            siblingGap: 12,
            rootGap: 24,
            minimumSize: CGSize(width: 400, height: 300)
        )
        XCTAssertTrue(badMargin.placements.isEmpty)
        XCTAssertEqual(badMargin.size, CGSize(width: 400, height: 300))

        let badMin = LeafspanMindMapTreeLayout.layout(
            nodes: [],
            nodeSizes: [:],
            margin: 16,
            columnStride: 160,
            siblingGap: 12,
            rootGap: 24,
            minimumSize: CGSize(width: CGFloat.infinity, height: CGFloat.nan)
        )
        XCTAssertEqual(badMin.size, CGSize(width: 560, height: 320))
    }

    func testTreeLayoutClampsNegativeSpacingDepthAndSanitizesNodeSizes() {
        let nodes = [
            LeafspanMindMapNode(id: 0, depth: -2, title: "Root"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "Child")
        ]
        let sizes: [Int: CGSize] = [
            0: CGSize(width: CGFloat.nan, height: -40),
            1: CGSize(width: 120, height: CGFloat.infinity)
        ]

        let layout = LeafspanMindMapTreeLayout.layout(
            nodes: nodes,
            nodeSizes: sizes,
            margin: -10,
            columnStride: -50,
            siblingGap: -8,
            rootGap: -16,
            minimumSize: CGSize(width: 300, height: 200)
        )

        XCTAssertEqual(layout.placements.count, 2)
        for placement in layout.placements {
            XCTAssertTrue(placement.center.x.isFinite)
            XCTAssertTrue(placement.center.y.isFinite)
            XCTAssertGreaterThanOrEqual(placement.center.x, 0)
            XCTAssertGreaterThanOrEqual(placement.center.y, 0)
            XCTAssertGreaterThanOrEqual(placement.size.width, 0)
            XCTAssertGreaterThanOrEqual(placement.size.height, 0)
        }
        XCTAssertEqual(layout.placements[0].size, .zero)
        XCTAssertEqual(layout.placements[1].size, CGSize(width: 120, height: 0))
        XCTAssertEqual(layout.placements[0].center.x, 0)
        XCTAssertEqual(layout.size, CGSize(width: 300, height: 200))
    }

    func testConnectorIntersectsViewportFailsSafeOnSpanOverflow() {
        let viewport = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertTrue(
            LeafspanMindMapViewportGeometry.connectorIntersectsViewport(
                start: CGPoint(x: -1e308, y: 0),
                end: CGPoint(x: 1e308, y: 0),
                control1: .zero,
                control2: .zero,
                viewport: viewport,
                lineWidth: 2
            )
        )
    }

    func testInitialRootViewportGuardsOverflowingOffset() {
        let root = LeafspanMindMapPlacementGeometry(
            id: 0,
            parentID: nil,
            center: CGPoint(x: -1.5e308, y: 100),
            size: CGSize(width: 100, height: 40)
        )
        let result = LeafspanMindMapViewportGeometry.initialRootViewport(
            root: root,
            visiblePlacements: [root],
            mapSize: CGSize(width: 1.5e308, height: 1000),
            viewport: CGSize(width: 800, height: 600)
        )
        XCTAssertEqual(result.zoom, 1)
        XCTAssertEqual(result.offset, .zero)
    }
}
