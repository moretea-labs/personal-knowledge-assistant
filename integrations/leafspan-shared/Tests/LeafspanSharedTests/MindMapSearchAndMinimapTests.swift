import CoreGraphics
import XCTest
@testable import LeafspanShared

final class MindMapSearchAndMinimapTests: XCTestCase {
    func testSearchMatchesCaseAndDiacriticInsensitivelyAndIgnoresEmptyQuery() {
        let markdown = """
        # Architecture Overview
        - Café Planning
          - SwiftUI Canvas
        - Performance Tuning
          - Low Latency Ink
        """
        let nodes = LeafspanMindMapProjection.nodes(in: markdown)
        XCTAssertTrue(LeafspanMindMapSearch.matchingNodeIDs(in: nodes, query: "").isEmpty)
        XCTAssertTrue(LeafspanMindMapSearch.matchingNodeIDs(in: nodes, query: "   \n").isEmpty)

        let cafeMatches = LeafspanMindMapSearch.matchingNodeIDs(in: nodes, query: "cafe")
        XCTAssertEqual(cafeMatches.count, 1)
        XCTAssertEqual(nodes.first(where: { $0.id == cafeMatches[0] })?.title, "Café Planning")

        let swiftMatches = LeafspanMindMapSearch.matchingNodeIDs(in: nodes, query: "SWIFTUI")
        XCTAssertEqual(swiftMatches.count, 1)
        XCTAssertEqual(nodes.first(where: { $0.id == swiftMatches[0] })?.title, "SwiftUI Canvas")
    }

    func testNextMatchIndexWrapsForwardAndBackward() {
        XCTAssertNil(LeafspanMindMapSearch.nextMatchIndex(current: nil, count: 0, forward: true))
        XCTAssertEqual(LeafspanMindMapSearch.nextMatchIndex(current: nil, count: 3, forward: true), 0)
        XCTAssertEqual(LeafspanMindMapSearch.nextMatchIndex(current: nil, count: 3, forward: false), 2)
        XCTAssertEqual(LeafspanMindMapSearch.nextMatchIndex(current: 0, count: 3, forward: true), 1)
        XCTAssertEqual(LeafspanMindMapSearch.nextMatchIndex(current: 2, count: 3, forward: true), 0)
        XCTAssertEqual(LeafspanMindMapSearch.nextMatchIndex(current: 0, count: 3, forward: false), 2)
        XCTAssertEqual(LeafspanMindMapSearch.nextMatchIndex(current: 2, count: 3, forward: false), 1)
    }

    func testAncestorIDsReturnsFullParentChainForCollapsedBranchExpansion() {
        let markdown = """
        # Root
        - Section A
          - Topic 1
            - Deep Leaf
        """
        let nodes = LeafspanMindMapProjection.nodes(in: markdown)
        let leaf = try! XCTUnwrap(nodes.first(where: { $0.title == "Deep Leaf" }))
        let ancestors = LeafspanMindMapSearch.ancestorIDs(of: leaf.id, in: nodes)
        let titles = Set(nodes.filter { ancestors.contains($0.id) }.map(\.title))
        XCTAssertEqual(titles, Set(["Root", "Section A", "Topic 1"]))
    }

    func testMinimapGeometryRoundTripsAndComputesCenteredOffset() {
        let mapSize = CGSize(width: 1000, height: 500)
        let minimapSize = CGSize(width: 176, height: 116)
        let transform = try! XCTUnwrap(
            LeafspanMindMapMinimapGeometry.transform(mapSize: mapSize, minimapSize: minimapSize, padding: 8)
        )

        let center = CGPoint(x: 500, y: 250)
        let miniCenter = LeafspanMindMapMinimapGeometry.minimapPoint(for: center, using: transform)
        let roundTrip = try! XCTUnwrap(
            LeafspanMindMapMinimapGeometry.mapPoint(fromMinimapPoint: miniCenter, using: transform)
        )
        XCTAssertEqual(roundTrip.x, center.x, accuracy: 0.01)
        XCTAssertEqual(roundTrip.y, center.y, accuracy: 0.01)

        let centeredOffset = try! XCTUnwrap(
            LeafspanMindMapMinimapGeometry.offsetCentering(minimapPoint: miniCenter, using: transform, zoom: 1.0)
        )
        XCTAssertEqual(centeredOffset.width, 0, accuracy: 0.01)
        XCTAssertEqual(centeredOffset.height, 0, accuracy: 0.01)
    }

    func testMinimapRejectsInvalidDimensions() {
        XCTAssertNil(
            LeafspanMindMapMinimapGeometry.transform(
                mapSize: CGSize(width: 0, height: 300),
                minimapSize: CGSize(width: 176, height: 116)
            )
        )
        XCTAssertNil(
            LeafspanMindMapMinimapGeometry.transform(
                mapSize: CGSize(width: 800, height: 600),
                minimapSize: CGSize(width: 12, height: 12),
                padding: 8
            )
        )
    }
}
