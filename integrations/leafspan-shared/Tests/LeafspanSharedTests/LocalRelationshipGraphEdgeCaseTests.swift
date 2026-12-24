import CoreGraphics
import LeafspanShared
import XCTest

final class LocalRelationshipGraphEdgeCaseTests: XCTestCase {
    func testEmptyGraphAndSelfOrBlankIDsAreExcluded() {
        let graph = LeafspanLocalGraphBuilder.build(
            centerID: "ws/Center.md",
            centerTitle: "Center",
            outgoing: [
                .init(id: "ws/Center.md", title: "Self"),
                .init(id: "", title: "Blank")
            ],
            incoming: [
                .init(id: "ws/Center.md", title: "Self"),
                .init(id: "", title: "Blank")
            ]
        )

        XCTAssertTrue(graph.isEmpty)
        XCTAssertTrue(graph.neighbors.isEmpty)
        XCTAssertTrue(graph.edges.isEmpty)
        XCTAssertEqual(graph.center.relation, .center)
        XCTAssertEqual(graph.center.targetPath, "ws/Center.md")
        XCTAssertEqual(graph.center.normalizedPosition, CGPoint(x: 0.5, y: 0.5))
    }

    func testMaxNeighborsNonPositiveClampsToOne() {
        let zeroCap = LeafspanLocalGraphBuilder.build(
            centerID: "ws/center.md",
            centerTitle: "Center",
            outgoing: [
                .init(id: "ws/a.md", title: "A"),
                .init(id: "ws/b.md", title: "B")
            ],
            incoming: [],
            maxNeighbors: 0
        )
        XCTAssertEqual(zeroCap.neighbors.count, 1)
        XCTAssertEqual(zeroCap.edges.count, 1)

        let negativeCap = LeafspanLocalGraphBuilder.build(
            centerID: "ws/center.md",
            centerTitle: "Center",
            outgoing: [
                .init(id: "ws/a.md", title: "A"),
                .init(id: "ws/b.md", title: "B")
            ],
            incoming: [],
            maxNeighbors: -5
        )
        XCTAssertEqual(negativeCap.neighbors.count, 1)
    }

    func testBackfillsTargetPathAndComputesDirectionalEdges() {
        let tagIndex = LeafspanTagIndex.build(fromContentsByPath: [
            "ws/center.md": "#Swift",
            "ws/tagOnly.md": "#swift"
        ])
        let graph = LeafspanLocalGraphBuilder.build(
            centerID: "ws/center.md",
            centerTitle: "Center",
            outgoing: [
                .init(id: "ws/mutual.md", title: "Mutual", targetPath: nil),
                .init(id: "ws/out.md", title: "Out", targetPath: "ws/out.md")
            ],
            incoming: [
                .init(id: "ws/mutual.md", title: "Mutual", targetPath: "ws/mutual.md"),
                .init(id: "ws/in.md", title: "In", targetPath: "ws/in.md")
            ],
            tagIndex: tagIndex
        )

        let nodeByID = Dictionary(uniqueKeysWithValues: graph.neighbors.map { ($0.id, $0) })
        XCTAssertEqual(nodeByID["ws/mutual.md"]?.targetPath, "ws/mutual.md")
        XCTAssertEqual(nodeByID["ws/mutual.md"]?.relation, .bidirectional)

        let edgeByRelation = Dictionary(grouping: graph.edges, by: \.relation)
        XCTAssertEqual(edgeByRelation[.incoming]?.first?.fromID, "ws/in.md")
        XCTAssertEqual(edgeByRelation[.incoming]?.first?.toID, "ws/center.md")
        XCTAssertEqual(edgeByRelation[.incoming]?.first?.id, "ws/in.md->ws/center.md")

        XCTAssertEqual(edgeByRelation[.outgoing]?.first?.fromID, "ws/center.md")
        XCTAssertEqual(edgeByRelation[.outgoing]?.first?.toID, "ws/out.md")
        XCTAssertEqual(edgeByRelation[.bidirectional]?.first?.fromID, "ws/center.md")
        XCTAssertEqual(edgeByRelation[.bidirectional]?.first?.toID, "ws/mutual.md")
        XCTAssertEqual(edgeByRelation[.sharedTag]?.first?.fromID, "ws/center.md")
        XCTAssertEqual(edgeByRelation[.sharedTag]?.first?.toID, "ws/tagOnly.md")
    }

    func testDeterministicRankingByPrioritySharedTagCountTitleAndID() {
        let tagIndex = LeafspanTagIndex.build(fromContentsByPath: [
            "ws/center.md": "#Swift #Design #iOS",
            "ws/twoTags.md": "#swift #design",
            "ws/oneTagB.md": "#ios",
            "ws/oneTagA.md": "#ios",
            "ws/tie1.md": "#ios",
            "ws/tie2.md": "#ios"
        ])

        let graph = LeafspanLocalGraphBuilder.build(
            centerID: "ws/center.md",
            centerTitle: "Center",
            outgoing: [
                .init(id: "ws/out.md", title: "Out"),
                .init(id: "ws/mutual.md", title: "Mutual")
            ],
            incoming: [
                .init(id: "ws/mutual.md", title: "Mutual"),
                .init(id: "ws/in.md", title: "In")
            ],
            tagIndex: tagIndex,
            maxNeighbors: 12
        )

        let ids = graph.neighbors.map(\.id)
        XCTAssertEqual(ids.prefix(3), ["ws/mutual.md", "ws/out.md", "ws/in.md"])
        // Shared-tag neighbors sort by overlap count descending, then title/id ascending.
        let sharedIDs = Array(ids.dropFirst(3))
        XCTAssertEqual(sharedIDs.first, "ws/twoTags.md")
        XCTAssertEqual(sharedIDs, ["ws/twoTags.md", "ws/oneTagA.md", "ws/oneTagB.md", "ws/tie1.md", "ws/tie2.md"])
    }

    func testSharedTagCaseInsensitiveDeduplicationAndFallbackTitle() {
        let tagIndex = LeafspanTagIndex.build(fromContentsByPath: [
            "ws/Center.md": "#Swift #Architecture",
            "ws/Peer Note.md": "#swift #SWIFT #architecture",
            "ws/NoTags.md": "Plain body"
        ])

        let graph = LeafspanLocalGraphBuilder.build(
            centerID: "ws/Center.md",
            centerTitle: "Center",
            outgoing: [],
            incoming: [],
            tagIndex: tagIndex
        )

        XCTAssertEqual(graph.neighbors.count, 1)
        let peer = graph.neighbors[0]
        XCTAssertEqual(peer.id, "ws/Peer Note.md")
        XCTAssertEqual(peer.title, "Peer Note")
        XCTAssertEqual(peer.relation, .sharedTag)
        XCTAssertEqual(peer.sharedTags, ["Architecture", "Swift"])
    }

    func testDualRingRadialLayoutForMoreThanSixNeighbors() {
        let outgoing = (0..<8).map {
            LeafspanLocalGraphBuilder.NeighborInput(id: "ws/n\($0).md", title: "Node \($0)")
        }
        let graph = LeafspanLocalGraphBuilder.build(
            centerID: "ws/center.md",
            centerTitle: "Center",
            outgoing: outgoing,
            incoming: [],
            maxNeighbors: 8
        )

        XCTAssertEqual(graph.neighbors.count, 8)
        // First node (index 0, top): outer ring y = 0.5 - 0.37 = 0.13
        XCTAssertEqual(graph.neighbors[0].normalizedPosition.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(graph.neighbors[0].normalizedPosition.y, 0.13, accuracy: 0.0001)
        // Index 2 (right): outer ring x = 0.5 + 0.39 = 0.89
        XCTAssertEqual(graph.neighbors[2].normalizedPosition.x, 0.89, accuracy: 0.0001)
        XCTAssertEqual(graph.neighbors[2].normalizedPosition.y, 0.5, accuracy: 0.0001)
        // All coordinates remain strictly inside the clamped safe box [0.08, 0.92] x [0.12, 0.88]
        for node in graph.neighbors {
            XCTAssertGreaterThanOrEqual(node.normalizedPosition.x, 0.08)
            XCTAssertLessThanOrEqual(node.normalizedPosition.x, 0.92)
            XCTAssertGreaterThanOrEqual(node.normalizedPosition.y, 0.12)
            XCTAssertLessThanOrEqual(node.normalizedPosition.y, 0.88)
        }
        // Inner ring nodes (odd index) sit strictly closer to center than outer ring nodes (even index).
        let dist: (CGPoint) -> Double = { pt in
            let dx = Double(pt.x - 0.5)
            let dy = Double(pt.y - 0.5)
            return (dx * dx + dy * dy).squareRoot()
        }
        XCTAssertGreaterThan(dist(graph.neighbors[0].normalizedPosition), dist(graph.neighbors[1].normalizedPosition))
    }

    func testMissingOrTaglessCenterSkipsSharedTagsGracefully() {
        let tagIndex = LeafspanTagIndex.build(fromContentsByPath: [
            "ws/Center.md": "No tags here",
            "ws/Other.md": "#swift"
        ])

        let tagless = LeafspanLocalGraphBuilder.build(
            centerID: "ws/Center.md",
            centerTitle: "Center",
            outgoing: [],
            incoming: [],
            tagIndex: tagIndex
        )
        XCTAssertTrue(tagless.isEmpty)

        let missing = LeafspanLocalGraphBuilder.build(
            centerID: "ws/Missing.md",
            centerTitle: "Missing",
            outgoing: [],
            incoming: [],
            tagIndex: tagIndex
        )
        XCTAssertTrue(missing.isEmpty)
    }
}
