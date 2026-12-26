import CoreGraphics
import XCTest
@testable import LeafspanShared

final class MindMapGeometryTests: XCTestCase {
    func testLayoutEmptyNodesReturnsMinimumSize() {
        let minSize = CGSize(width: 640, height: 400)
        let result = LeafspanMindMapTreeLayout.layout(
            nodes: [],
            nodeSizes: [:],
            margin: 24,
            columnStride: 180,
            siblingGap: 16,
            rootGap: 32,
            minimumSize: minSize
        )
        XCTAssertTrue(result.placements.isEmpty)
        XCTAssertEqual(result.size, minSize)
    }

    func testLayoutPlacesRootAndChildrenWithoutOverlap() {
        let nodes = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "Root"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "Child A"),
            LeafspanMindMapNode(id: 2, depth: 1, title: "Child B"),
        ]
        let sizes: [Int: CGSize] = [
            0: CGSize(width: 120, height: 40),
            1: CGSize(width: 100, height: 36),
            2: CGSize(width: 100, height: 44),
        ]
        let result = LeafspanMindMapTreeLayout.layout(
            nodes: nodes,
            nodeSizes: sizes,
            margin: 20,
            columnStride: 160,
            siblingGap: 12,
            rootGap: 28,
            minimumSize: CGSize(width: 200, height: 100)
        )
        XCTAssertEqual(result.placements.count, 3)
        let byID = Dictionary(result.placements.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        XCTAssertNil(byID[0]?.parentID)
        XCTAssertEqual(byID[1]?.parentID, 0)
        XCTAssertEqual(byID[2]?.parentID, 0)
        XCTAssertEqual(byID[0]?.center.x ?? 0, 20 + 120 / 2, accuracy: 0.001)
        XCTAssertEqual(byID[1]?.center.x ?? 0, 20 + 160 + 100 / 2, accuracy: 0.001)
        XCTAssertEqual(byID[2]?.center.x ?? 0, byID[1]?.center.x ?? -1, accuracy: 0.001)
        XCTAssertLessThan(byID[1]?.center.y ?? .greatestFiniteMagnitude, byID[2]?.center.y ?? -.greatestFiniteMagnitude)
    }

    func testLayoutGuardsAgainstDuplicateNodeIDs() {
        let nodes = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "Root"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "First"),
            LeafspanMindMapNode(id: 1, depth: 1, title: "Duplicate"),
        ]
        let result = LeafspanMindMapTreeLayout.layout(
            nodes: nodes,
            nodeSizes: [0: CGSize(width: 100, height: 30)],
            margin: 16,
            columnStride: 140,
            siblingGap: 8,
            rootGap: 20
        )
        XCTAssertFalse(result.placements.isEmpty)
        XCTAssertTrue(result.size.width.isFinite && result.size.height.isFinite)
    }

    func testLineIndexMapGuardsAgainstDuplicateNodeIDsInPlace() {
        let oldNodes = [
            LeafspanMindMapNode(id: 10, depth: 0, title: "A"),
            LeafspanMindMapNode(id: 10, depth: 1, title: "B"),
        ]
        let newNodes = [
            LeafspanMindMapNode(id: 20, depth: 0, title: "A"),
            LeafspanMindMapNode(id: 21, depth: 1, title: "B"),
        ]
        let mapping = LeafspanMindMapProjection.lineIndexMap(from: oldNodes, to: newNodes)
        XCTAssertEqual(mapping[10], 21)
    }
}
