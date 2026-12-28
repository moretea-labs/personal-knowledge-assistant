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
        let store = LeafspanInkPackageStore(rootURL: created)
        let loadedOptional = try await store.loadDocument()
        let loaded = try XCTUnwrap(loadedOptional)
        XCTAssertEqual(loaded.canvasMode, .infinite)
        XCTAssertEqual(loaded.paperPreset, .infinite)
        XCTAssertEqual(loaded.orientation, .landscape)
        XCTAssertEqual(loaded.nodes.count, 2)
        XCTAssertEqual(loaded.connectors.count, 1)
        let integrity = try await store.verifyPackageIntegrity()
        XCTAssertTrue(integrity.isComplete)
        XCTAssertTrue(integrity.missingLayerIDs.isEmpty)
    }

    func testParsesStarterGuideBidirectionalEdgesWithoutCorruptingNodeTokens() {
        let mermaid = """
        flowchart LR
            A[PDF Highlights] --> B[Markdown Study Notes]
            B <--> C[Mind Map Projection]
            B <--> D[Whiteboard Canvas]
        """
        let parsed = LeafspanMermaidToLeafnoteConverter.parseFlowchart(source: mermaid)
        XCTAssertEqual(parsed.direction, .leftRight)
        XCTAssertEqual(parsed.nodes.map(\.id), ["mermaid-A", "mermaid-B", "mermaid-C", "mermaid-D"])

        let byID = Dictionary(uniqueKeysWithValues: parsed.nodes.map { ($0.id, $0) })
        XCTAssertEqual(byID["mermaid-B"]?.title, "Markdown Study Notes")
        XCTAssertEqual(byID["mermaid-C"]?.title, "Mind Map Projection")
        XCTAssertEqual(byID["mermaid-D"]?.title, "Whiteboard Canvas")
        XCTAssertEqual(parsed.connectors.count, 5)
        XCTAssertTrue(parsed.connectors.contains { $0.fromNodeID == "mermaid-B" && $0.toNodeID == "mermaid-C" })
        XCTAssertTrue(parsed.connectors.contains { $0.fromNodeID == "mermaid-C" && $0.toNodeID == "mermaid-B" })
        XCTAssertTrue(parsed.connectors.contains { $0.fromNodeID == "mermaid-B" && $0.toNodeID == "mermaid-D" })
        XCTAssertTrue(parsed.connectors.contains { $0.fromNodeID == "mermaid-D" && $0.toNodeID == "mermaid-B" })
    }

    func testParsesChainedEdgesMultiTargetsSemicolonsAndCRLF() {
        let mermaid = [
            "flowchart\tLR; A[\"Start;1\"] --> B[Step] -->|ok| C([Done])",
            "B -.->|retry| D & E",
            "C <-- sync --> D"
        ].joined(separator: "\r\n")

        let parsed = LeafspanMermaidToLeafnoteConverter.parseFlowchart(source: mermaid)
        XCTAssertEqual(parsed.direction, .leftRight)
        XCTAssertEqual(Set(parsed.nodes.map(\.id)), ["mermaid-A", "mermaid-B", "mermaid-C", "mermaid-D", "mermaid-E"])

        let byID = Dictionary(uniqueKeysWithValues: parsed.nodes.map { ($0.id, $0) })
        XCTAssertEqual(byID["mermaid-A"]?.title, "Start;1")
        XCTAssertEqual(byID["mermaid-B"]?.title, "Step")
        XCTAssertEqual(byID["mermaid-B"]?.shape, .rectangle)
        XCTAssertEqual(byID["mermaid-C"]?.shape, .rounded)
        XCTAssertGreaterThan(byID["mermaid-C"]?.x ?? 0, byID["mermaid-B"]?.x ?? 0)

        XCTAssertTrue(parsed.connectors.contains {
            $0.fromNodeID == "mermaid-A" && $0.toNodeID == "mermaid-B" && $0.style == .curved
        })
        XCTAssertTrue(parsed.connectors.contains {
            $0.fromNodeID == "mermaid-B" && $0.toNodeID == "mermaid-C" && $0.label == "ok"
        })
        XCTAssertTrue(parsed.connectors.contains {
            $0.fromNodeID == "mermaid-B" && $0.toNodeID == "mermaid-D" && $0.label == "retry" && $0.style == .dashed
        })
        XCTAssertTrue(parsed.connectors.contains {
            $0.fromNodeID == "mermaid-B" && $0.toNodeID == "mermaid-E" && $0.label == "retry" && $0.style == .dashed
        })
    }

    func testParsesParallelogramClassShorthandBreaksInlineLabelsAndCycles() {
        let mermaid = """
        flowchart TD
            direction LR
            A[/"Input<br/>Stream"/]:::primary -. async .-> B[\\Output\\]
            B == done ==> C[[Subprocess]]
            linkStyle 0 stroke:#ff3
            click A "https://example.com"
            X --> Y
            Y --> X
        """
        let parsed = LeafspanMermaidToLeafnoteConverter.parseFlowchart(source: mermaid)
        let byID = Dictionary(uniqueKeysWithValues: parsed.nodes.map { ($0.id, $0) })

        XCTAssertEqual(byID["mermaid-A"]?.shape, .parallelogram)
        XCTAssertEqual(byID["mermaid-A"]?.title, "Input\nStream")
        XCTAssertEqual(byID["mermaid-B"]?.shape, .parallelogram)
        XCTAssertEqual(byID["mermaid-B"]?.title, "Output")
        XCTAssertEqual(byID["mermaid-C"]?.shape, .subprocess)
        XCTAssertNil(byID["mermaid-linkStyle"])
        XCTAssertNil(byID["mermaid-click"])

        XCTAssertTrue(parsed.connectors.contains {
            $0.fromNodeID == "mermaid-A" && $0.toNodeID == "mermaid-B" && $0.label == "async" && $0.style == .dashed
        })
        XCTAssertTrue(parsed.connectors.contains {
            $0.fromNodeID == "mermaid-B" && $0.toNodeID == "mermaid-C" && $0.label == "done"
        })
        // Disconnected cycle nodes X -> Y -> X must be assigned distinct layers rather than overlapping.
        XCTAssertNotEqual(byID["mermaid-X"]?.y, byID["mermaid-Y"]?.y)
    }

    func testCreateLeafnotePackageSanitizesUnsafeBaseTitle() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-mermaid-sanitize-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let created = try await LeafspanMermaidToLeafnoteConverter.createLeafnotePackage(
            fromMermaid: "flowchart TD\nA --> B",
            baseTitle: "..",
            in: dir,
            chinese: false
        )
        XCTAssertEqual(created.lastPathComponent, "Flowchart Canvas.leafnote")
        XCTAssertEqual(created.deletingLastPathComponent().standardizedFileURL, dir.standardizedFileURL)
    }

    func testParsesUTF8BOMHeaderAndRoundTripsMultilineEdgeAndNodeLabels() {
        let bomMermaid = "\u{FEFF}flowchart LR\r\n    A[\"Step 1<br/>Init\"] -->|Phase 1<br/>Ready| B([\"Done\"])"
        let parsed = LeafspanMermaidToLeafnoteConverter.parseFlowchart(source: bomMermaid)
        XCTAssertEqual(parsed.direction, .leftRight)
        XCTAssertEqual(parsed.nodes.count, 2)
        XCTAssertEqual(parsed.nodes.first(where: { $0.id == "mermaid-A" })?.title, "Step 1\nInit")
        XCTAssertEqual(parsed.connectors.first?.label, "Phase 1\nReady")
    }

    func testCreateLeafnotePackageSkipsEvictedPlaceholderAndSymlinksAndCreatesMissingValidDirectory() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("leafspan-mermaid-safety-\(UUID().uuidString)", isDirectory: true)
        let nestedDir = base.appendingPathComponent("Diagrams/Nested", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        // Missing valid parent directory is created safely.
        let first = try await LeafspanMermaidToLeafnoteConverter.createLeafnotePackage(
            fromMermaid: "flowchart LR\nA[Start] --> B[End]",
            baseTitle: "Flow",
            in: nestedDir,
            chinese: false
        )
        XCTAssertEqual(first.lastPathComponent, "Flow.leafnote")

        // Evicted placeholder + live symlink to outside must be skipped without overwriting or traversing.
        try Data("bplist00".utf8).write(to: nestedDir.appendingPathComponent(".Flow 2.leafnote.icloud"))
        try fm.createSymbolicLink(
            at: nestedDir.appendingPathComponent("Flow 3.leafnote"),
            withDestinationURL: outside
        )

        let fourth = try await LeafspanMermaidToLeafnoteConverter.createLeafnotePackage(
            fromMermaid: "flowchart LR\nA[Start] --> B[End]",
            baseTitle: "Flow",
            in: nestedDir,
            chinese: false
        )
        XCTAssertEqual(fourth.lastPathComponent, "Flow 4.leafnote")
        let integrity = try await LeafspanInkPackageStore(rootURL: fourth).verifyPackageIntegrity()
        XCTAssertTrue(integrity.isComplete)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)

        // Regular-file destination passed as `directory` must fail closed.
        let regularFile = base.appendingPathComponent("NotADir.md")
        try Data("# Note".utf8).write(to: regularFile)
        do {
            _ = try await LeafspanMermaidToLeafnoteConverter.createLeafnotePackage(
                fromMermaid: "flowchart LR\nA[Start] --> B[End]",
                baseTitle: "Bad",
                in: regularFile,
                chinese: false
            )
            XCTFail("Expected non-directory destination to fail")
        } catch {
            XCTAssertEqual(try String(contentsOf: regularFile, encoding: .utf8), "# Note")
        }
    }
}
