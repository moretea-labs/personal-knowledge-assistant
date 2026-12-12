import LeafspanShared
import XCTest

final class LocalRelationshipGraphTests: XCTestCase {
    func testBuildsBidirectionalOutgoingIncomingAndSharedTagNeighbors() {
        let tagIndex = LeafspanTagIndex.build(fromContentsByPath: [
            "ws/Center.md": "Center note #swift #architecture",
            "ws/Mutual.md": "Mutual note #swift",
            "ws/TagPeer.md": "---\ntitle: Architecture Guide\n---\n#swift #architecture",
            "ws/Unrelated.md": "Other #cooking"
        ])

        let graph = LeafspanLocalGraphBuilder.build(
            centerID: "ws/Center.md",
            centerTitle: "Center",
            outgoing: [
                .init(id: "ws/Mutual.md", title: "Mutual", targetPath: "ws/Mutual.md"),
                .init(id: "ws/Out.md", title: "Out", targetPath: "ws/Out.md"),
                .init(id: "ws/Center.md", title: "Self", targetPath: "ws/Center.md")
            ],
            incoming: [
                .init(id: "ws/Mutual.md", title: "Mutual", targetPath: "ws/Mutual.md"),
                .init(id: "ws/In.md", title: "In", targetPath: "ws/In.md")
            ],
            tagIndex: tagIndex
        )

        XCTAssertEqual(graph.center.id, "ws/Center.md")
        XCTAssertEqual(graph.center.normalizedPosition, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(graph.neighbors.count, 4)
        XCTAssertEqual(graph.edges.count, 4)

        let byID = Dictionary(uniqueKeysWithValues: graph.neighbors.map { ($0.id, $0) })
        XCTAssertEqual(byID["ws/Mutual.md"]?.relation, .bidirectional)
        XCTAssertEqual(byID["ws/Mutual.md"]?.sharedTags, ["swift"])
        XCTAssertEqual(byID["ws/Out.md"]?.relation, .outgoing)
        XCTAssertEqual(byID["ws/In.md"]?.relation, .incoming)
        XCTAssertEqual(byID["ws/TagPeer.md"]?.relation, .sharedTag)
        XCTAssertEqual(byID["ws/TagPeer.md"]?.title, "Architecture Guide")
        XCTAssertEqual(Set(byID["ws/TagPeer.md"]?.sharedTags ?? []), Set(["swift", "architecture"]))
        XCTAssertNil(byID["ws/Unrelated.md"])

        for node in graph.neighbors {
            XCTAssertGreaterThan(node.normalizedPosition.x, 0)
            XCTAssertLessThan(node.normalizedPosition.x, 1)
            XCTAssertGreaterThan(node.normalizedPosition.y, 0)
            XCTAssertLessThan(node.normalizedPosition.y, 1)
        }
    }

    func testRespectsMaxNeighborsCapPrioritizingDirectLinks() {
        let outgoing = (1...5).map {
            LeafspanLocalGraphBuilder.NeighborInput(id: "ws/out\($0).md", title: "Out \($0)")
        }
        let incoming = (1...5).map {
            LeafspanLocalGraphBuilder.NeighborInput(id: "ws/in\($0).md", title: "In \($0)")
        }
        let graph = LeafspanLocalGraphBuilder.build(
            centerID: "ws/center.md",
            centerTitle: "Center",
            outgoing: outgoing,
            incoming: incoming,
            maxNeighbors: 6
        )

        XCTAssertEqual(graph.neighbors.count, 6)
        XCTAssertEqual(graph.neighbors.filter { $0.relation == .outgoing }.count, 5)
        XCTAssertEqual(graph.neighbors.filter { $0.relation == .incoming }.count, 1)
    }
}
