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
}
