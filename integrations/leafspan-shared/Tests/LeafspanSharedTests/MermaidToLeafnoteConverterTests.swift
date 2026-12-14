import XCTest
@testable import LeafspanShared

final class MermaidToLeafnoteConverterTests: XCTestCase {
    func testParsesMermaidFlowchartShapesLabelsAndDirections() {
        let mermaid = """
        flowchart LR
            A([开始]) --> B{是否通过?}
            B -->|是| C[(归档库)]
            B -->|否| D[修改]
        """
        let parsed = LeafspanMermaidToLeafnoteConverter.parseFlowchart(source: mermaid)
        XCTAssertEqual(parsed.direction, .leftRight)
        XCTAssertEqual(parsed.nodes.count, 4)
        XCTAssertEqual(parsed.connectors.count, 3)

        let byID = Dictionary(uniqueKeysWithValues: parsed.nodes.map { ($0.id, $0) })
        XCTAssertEqual(byID["mermaid-A"]?.shape, .rounded)
        XCTAssertEqual(byID["mermaid-A"]?.title, "开始")
        XCTAssertEqual(byID["mermaid-B"]?.shape, .diamond)
        XCTAssertEqual(byID["mermaid-C"]?.shape, .database)
        XCTAssertEqual(byID["mermaid-D"]?.shape, .rectangle)
        XCTAssertTrue(parsed.connectors.contains(where: { $0.label == "是" }))
        // In LR layout, layer 1 (B) should sit to the right of layer 0 (A)
        XCTAssertGreaterThan(byID["mermaid-B"]?.x ?? 0, byID["mermaid-A"]?.x ?? 0)
    }

    func testCreatesValidLeafnotePackageFromMermaidSource() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-mermaid-conv-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let mermaid = """
        flowchart TD
            S[Start] --> E((End))
        """
        let created = try await LeafspanMermaidToLeafnoteConverter.createLeafnotePackage(
            fromMermaid: mermaid,
            baseTitle: "Release Flow",
            in: dir,
            chinese: false
        )
        XCTAssertEqual(created.lastPathComponent, "Release Flow.leafnote")
        let loadedOptional = try await LeafspanInkPackageStore(rootURL: created).loadDocument()
        let loaded = try XCTUnwrap(loadedOptional)
        XCTAssertEqual(loaded.nodes.count, 2)
        XCTAssertEqual(loaded.connectors.count, 1)
    }
}
