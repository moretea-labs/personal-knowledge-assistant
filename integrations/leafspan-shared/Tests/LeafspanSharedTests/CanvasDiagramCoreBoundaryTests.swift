import CoreGraphics
import XCTest
@testable import LeafspanShared

final class CanvasDiagramCoreBoundaryTests: XCTestCase {
    private func makeDescriptor() -> (LeafspanInkDocumentDescriptor, LeafspanInkPageID, CGSize) {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layerID = LeafspanInkLayerID(rawValue: "layer-page-1")
        let pageSize = LeafspanInkCanvasSize(width: 840, height: 1188)
        let desc = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: .init(canvasSize: pageSize))],
            layers: [LeafspanInkLayerDescriptor(id: layerID, pageID: pageID)]
        )
        return (desc, pageID, CGSize(width: pageSize.width, height: pageSize.height))
    }

    func testEdgeAnchorReturnsFinitePointForNonFiniteAndOverflowInputs() {
        let shapes: [LeafspanCanvasNodeShape] = [.rectangle, .diamond, .ellipse, .rounded, .hexagon]
        for shape in shapes {
            let p1 = LeafspanDiagramLayoutEngine.edgeAnchor(
                center: CGPoint(x: CGFloat.nan, y: CGFloat.infinity),
                size: CGSize(width: CGFloat.nan, height: -40),
                shape: shape,
                toward: CGPoint(x: 120, y: 80)
            )
            XCTAssertTrue(p1.x.isFinite && p1.y.isFinite, "Non-finite anchor for \(shape)")

            let p2 = LeafspanDiagramLayoutEngine.edgeAnchor(
                center: CGPoint(x: 100, y: 100),
                size: CGSize(width: 120, height: 80),
                shape: shape,
                toward: CGPoint(x: CGFloat.infinity, y: -CGFloat.infinity)
            )
            XCTAssertTrue(p2.x.isFinite && p2.y.isFinite, "Non-finite target anchor for \(shape)")

            let p3 = LeafspanDiagramLayoutEngine.edgeAnchor(
                center: CGPoint(x: 0, y: 0),
                size: CGSize(width: 2, height: 2),
                shape: shape,
                toward: CGPoint(x: CGFloat.greatestFiniteMagnitude, y: CGFloat.greatestFiniteMagnitude)
            )
            XCTAssertTrue(p3.x.isFinite && p3.y.isFinite, "Overflow anchor for \(shape)")
        }
    }

    func testSegmentIntersectsRectRejectsNonFiniteAndInvalidRects() {
        let validRect = CGRect(x: 10, y: 10, width: 40, height: 40)
        XCTAssertFalse(
            LeafspanDiagramLayoutEngine.segmentIntersectsRect(
                CGPoint(x: CGFloat.nan, y: 20),
                CGPoint(x: 30, y: 20),
                rect: validRect
            )
        )
        XCTAssertFalse(
            LeafspanDiagramLayoutEngine.segmentIntersectsRect(
                CGPoint(x: 0, y: 20),
                CGPoint(x: CGFloat.infinity, y: 20),
                rect: validRect
            )
        )
        XCTAssertFalse(
            LeafspanDiagramLayoutEngine.segmentIntersectsRect(
                CGPoint(x: 0, y: 20),
                CGPoint(x: 60, y: 20),
                rect: .null
            )
        )
        XCTAssertFalse(
            LeafspanDiagramLayoutEngine.segmentIntersectsRect(
                CGPoint(x: 0, y: 20),
                CGPoint(x: 60, y: 20),
                rect: .infinite
            )
        )
        XCTAssertFalse(
            LeafspanDiagramLayoutEngine.segmentIntersectsRect(
                CGPoint(x: 0, y: 20),
                CGPoint(x: 60, y: 20),
                rect: CGRect(x: CGFloat.nan, y: 0, width: 20, height: 20)
            )
        )
        // Unstandardized negative-size rect still detects valid intersection cleanly.
        let unstandardized = CGRect(x: 50, y: 50, width: -40, height: -40)
        XCTAssertTrue(
            LeafspanDiagramLayoutEngine.segmentIntersectsRect(
                CGPoint(x: 0, y: 30),
                CGPoint(x: 60, y: 30),
                rect: unstandardized
            )
        )
    }

    func testRouteConnectorHandlesInvalidObstaclesAndExtremeClearance() {
        let routed = LeafspanDiagramLayoutEngine.routeConnector(
            fromCenter: CGPoint(x: 100, y: 100),
            fromSize: CGSize(width: 120, height: 60),
            fromShape: .rectangle,
            toCenter: CGPoint(x: 100, y: 400),
            toSize: CGSize(width: 120, height: 60),
            toShape: .rectangle,
            obstacleRects: [
                .null,
                .infinite,
                CGRect(x: CGFloat.nan, y: 200, width: 40, height: 40),
                CGRect(x: 60, y: 220, width: 80, height: 50),
            ],
            style: .elbow,
            clearance: .greatestFiniteMagnitude
        )
        XCTAssertTrue(routed.detoured)
        XCTAssertTrue(routed.labelPoint.x.isFinite && routed.labelPoint.y.isFinite)
        XCTAssertTrue(routed.waypoints.allSatisfy { $0.x.isFinite && $0.y.isFinite })

        let nanRouted = LeafspanDiagramLayoutEngine.routeConnector(
            fromCenter: CGPoint(x: CGFloat.nan, y: 100),
            fromSize: CGSize(width: -10, height: CGFloat.nan),
            fromShape: .diamond,
            toCenter: CGPoint(x: 200, y: CGFloat.infinity),
            toSize: CGSize(width: CGFloat.infinity, height: 60),
            toShape: .ellipse,
            obstacleRects: [],
            style: .straight,
            clearance: -25
        )
        XCTAssertTrue(nanRouted.labelPoint.x.isFinite && nanRouted.labelPoint.y.isFinite)
        XCTAssertTrue(nanRouted.waypoints.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }

    func testAutoArrangeVerticallyIsolatesNonFiniteNodeAndCanvasSize() {
        var (desc, pageID, _) = makeDescriptor()
        let n1 = LeafspanCanvasNode(id: "n1", pageID: pageID, shape: .rectangle, title: "One", x: 100, y: 100, width: 120, height: 60)
        let n2 = LeafspanCanvasNode(id: "n2", pageID: pageID, shape: .rectangle, title: "Bad", x: .nan, y: .infinity, width: .nan, height: -20)
        let n3 = LeafspanCanvasNode(id: "n3", pageID: pageID, shape: .rectangle, title: "Three", x: 300, y: 220, width: 120, height: 60)
        desc.nodes = [n1, n2, n3]
        desc.connectors = [
            LeafspanCanvasConnector(pageID: pageID, fromNodeID: "n1", toNodeID: "n3", style: .straight)
        ]

        let arranged = LeafspanDiagramLayoutEngine.autoArrangeVertically(
            in: &desc,
            pageID: pageID,
            canvasSize: CGSize(width: CGFloat.nan, height: CGFloat.infinity),
            isInfinite: false
        )
        XCTAssertEqual(arranged, 3)
        XCTAssertTrue(desc.nodes.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }

    func testAlignCenterXIgnoresNonFiniteXsAndFailsWhenAllNonFinite() {
        var (desc, pageID, _) = makeDescriptor()
        var badNode = LeafspanCanvasNode(id: "b", pageID: pageID, shape: .rectangle, title: "B", x: 250, y: 200, width: 80, height: 40)
        badNode.x = .nan
        desc.nodes = [
            LeafspanCanvasNode(id: "a", pageID: pageID, shape: .rectangle, title: "A", x: 200, y: 100, width: 80, height: 40),
            badNode,
            LeafspanCanvasNode(id: "c", pageID: pageID, shape: .rectangle, title: "C", x: 400, y: 300, width: 80, height: 40),
        ]
        XCTAssertTrue(LeafspanDiagramLayoutEngine.alignCenterX(in: &desc, pageID: pageID))
        XCTAssertEqual(desc.nodes[0].x, 300.0, accuracy: 0.01)
        XCTAssertEqual(desc.nodes[1].x, 300.0, accuracy: 0.01)
        XCTAssertEqual(desc.nodes[2].x, 300.0, accuracy: 0.01)

        desc.nodes[0].x = .nan
        desc.nodes[1].x = .infinity
        desc.nodes[2].x = -.infinity
        XCTAssertFalse(LeafspanDiagramLayoutEngine.alignCenterX(in: &desc, pageID: pageID))
    }

    func testRecenterNodesGuardsNonFiniteCoordinatesAndPreservesValidClamping() {
        var (desc, pageID, _) = makeDescriptor()
        var badNode = LeafspanCanvasNode(id: "bad", pageID: pageID, shape: .rectangle, title: "Bad", x: 200, y: 200, width: 100, height: 60)
        badNode.x = .nan
        desc.nodes = [
            LeafspanCanvasNode(id: "valid", pageID: pageID, shape: .rectangle, title: "Valid", x: 200, y: 200, width: 100, height: 60),
            badNode,
        ]

        LeafspanDiagramLayoutEngine.recenterNodes(
            in: &desc,
            from: LeafspanInkCanvasSize(width: 400, height: 400),
            to: LeafspanInkCanvasSize(width: 600, height: 400),
            clampInsidePaper: true
        )
        XCTAssertEqual(desc.nodes[0].x, 300.0, accuracy: 0.01)
        XCTAssertTrue(desc.nodes[1].x.isNaN)
        XCTAssertTrue(desc.nodes[0].x.isFinite && desc.nodes[0].y.isFinite)
    }
}
