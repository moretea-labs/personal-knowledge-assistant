import CoreGraphics
import XCTest
@testable import LeafspanShared

final class CanvasDiagramCoreTests: XCTestCase {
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

    func testAutoArrangeVerticallyHandlesDuplicateNodeIDsWithoutCrashing() {
        var (desc, pageID, canvasSize) = makeDescriptor()
        let first = LeafspanCanvasNode(id: "dup-node", pageID: pageID, shape: .rectangle, title: "First", x: 100, y: 120)
        let duplicate = LeafspanCanvasNode(id: "dup-node", pageID: pageID, shape: .rounded, title: "Duplicate", x: 320, y: 200)
        let target = LeafspanCanvasNode(id: "target-node", pageID: pageID, shape: .diamond, title: "Target", x: 160, y: 420)
        desc.nodes = [first, duplicate, target]
        desc.connectors = [
            LeafspanCanvasConnector(pageID: pageID, fromNodeID: "dup-node", toNodeID: "target-node", style: .straight)
        ]

        let arranged = LeafspanDiagramLayoutEngine.autoArrangeVertically(
            in: &desc,
            pageID: pageID,
            canvasSize: canvasSize,
            isInfinite: false
        )
        XCTAssertEqual(arranged, 3)
        XCTAssertTrue(desc.nodes.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }

    func testAutoArrangeVerticallyReturnsZeroForFewerThanTwoNodes() {
        var (desc, pageID, canvasSize) = makeDescriptor()
        XCTAssertEqual(
            LeafspanDiagramLayoutEngine.autoArrangeVertically(
                in: &desc,
                pageID: pageID,
                canvasSize: canvasSize,
                isInfinite: false
            ),
            0
        )

        desc.nodes = [LeafspanCanvasNode(id: "solo", pageID: pageID, shape: .rectangle, title: "Solo", x: 200, y: 200)]
        XCTAssertEqual(
            LeafspanDiagramLayoutEngine.autoArrangeVertically(
                in: &desc,
                pageID: pageID,
                canvasSize: canvasSize,
                isInfinite: false
            ),
            0
        )
    }

    func testAutoArrangeVerticallyHandlesCyclesAndDanglingConnectorsSafely() {
        var (desc, pageID, canvasSize) = makeDescriptor()
        let a = LeafspanCanvasNode(id: "node-a", pageID: pageID, shape: .rectangle, title: "A", x: 120, y: 100)
        let b = LeafspanCanvasNode(id: "node-b", pageID: pageID, shape: .rectangle, title: "B", x: 260, y: 180)
        let c = LeafspanCanvasNode(id: "node-c", pageID: pageID, shape: .rectangle, title: "C", x: 400, y: 260)
        desc.nodes = [a, b, c]
        desc.connectors = [
            LeafspanCanvasConnector(pageID: pageID, fromNodeID: "node-a", toNodeID: "node-b", style: .straight),
            LeafspanCanvasConnector(pageID: pageID, fromNodeID: "node-b", toNodeID: "node-a", style: .straight),
            LeafspanCanvasConnector(pageID: pageID, fromNodeID: "node-a", toNodeID: "missing-node", style: .dashed),
            LeafspanCanvasConnector(pageID: pageID, fromNodeID: "node-c", toNodeID: "node-c", style: .curved)
        ]

        let arranged = LeafspanDiagramLayoutEngine.autoArrangeVertically(
            in: &desc,
            pageID: pageID,
            canvasSize: canvasSize,
            isInfinite: false
        )
        XCTAssertEqual(arranged, 3)
        XCTAssertTrue(desc.nodes.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }

    func testAutoArrangeVerticallyInfiniteModeCentersAroundMeanX() {
        var (desc, pageID, canvasSize) = makeDescriptor()
        let n1 = LeafspanCanvasNode(id: "n1", pageID: pageID, shape: .rectangle, title: "One", x: 1000, y: 500, width: 120, height: 60)
        let n2 = LeafspanCanvasNode(id: "n2", pageID: pageID, shape: .rectangle, title: "Two", x: 1200, y: 500, width: 120, height: 60)
        desc.nodes = [n1, n2]
        desc.connectors = [
            LeafspanCanvasConnector(pageID: pageID, fromNodeID: "n1", toNodeID: "n2", style: .straight)
        ]

        let arranged = LeafspanDiagramLayoutEngine.autoArrangeVertically(
            in: &desc,
            pageID: pageID,
            canvasSize: canvasSize,
            isInfinite: true
        )
        XCTAssertEqual(arranged, 2)
        // Mean X of [1000, 1200] is 1100; stacked vertically both nodes center on 1100
        XCTAssertEqual(desc.nodes[0].x, 1100.0, accuracy: 0.5)
        XCTAssertEqual(desc.nodes[1].x, 1100.0, accuracy: 0.5)
        XCTAssertGreaterThan(desc.nodes[1].y, desc.nodes[0].y)
    }
}
