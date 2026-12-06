import Foundation
import LeafspanShared
import XCTest

final class InkAndHandwrittenTests: XCTestCase {
    func testHandwrittenDocumentKindSemantics() {
        let url = URL(fileURLWithPath: "/tmp/Sketchbook.leafnote")
        let kind = LeafspanDocumentKind(url: url)
        XCTAssertEqual(kind, .handwritten)
        XCTAssertTrue(kind.opensInsideLeafspan)
        XCTAssertEqual(kind.defaultPresentationMode, .write)
        XCTAssertTrue(kind.capabilities.contains(.ink))
        XCTAssertTrue(kind.capabilities.contains(.companion))
        XCTAssertTrue(kind.capabilities.contains(.export))

        let doc = LeafspanDocument(url: url, kind: kind)
        XCTAssertEqual(doc.name, "Sketchbook")
    }

    func testWorkspaceScannerTreatsLeafnotePackageAsSingleDocument() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-scan-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let notePackage = root.appendingPathComponent("Lecture 1.leafnote")
        try FileManager.default.createDirectory(at: notePackage, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: notePackage.appendingPathComponent("manifest.json"))
        try Data("# Hello".utf8).write(to: root.appendingPathComponent("Notes.md"))

        let scanned = try LeafspanWorkspaceScanner.scan(root: root)
        XCTAssertEqual(scanned.count, 2)

        let handwritten = scanned.first { $0.kind == .handwritten }
        XCTAssertNotNil(handwritten)
        XCTAssertEqual(handwritten?.name, "Lecture 1")
        XCTAssertEqual(handwritten?.children.count, 0)
    }

    func testInkCoordinateSpaceNormalizeDenormalizeRoundTrip() {
        let space = LeafspanInkCoordinateSpace(
            canvasSize: LeafspanInkCanvasSize(width: 1024, height: 1366)
        )
        let original = LeafspanInkDocumentPoint(x: 256, y: 683)
        let normalized = space.normalize(original)
        XCTAssertEqual(normalized.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(normalized.y, 0.50, accuracy: 0.0001)

        let restored = space.denormalize(normalized)
        XCTAssertEqual(restored.x, original.x, accuracy: 0.001)
        XCTAssertEqual(restored.y, original.y, accuracy: 0.001)
    }

    func testInkPackageStoreRoundTripAndDeletion() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-ink-store-\(UUID().uuidString).leafnote")
        defer { try? FileManager.default.removeItem(at: root) }

        let store = LeafspanInkPackageStore(rootURL: root)
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layer = LeafspanInkLayerDescriptor(
            id: LeafspanInkLayerID(rawValue: "layer-1"),
            pageID: pageID
        )
        let descriptor = LeafspanInkDocumentDescriptor(
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(
                        canvasSize: LeafspanInkCanvasSize(width: 1024, height: 1366)
                    )
                )
            ],
            layers: [layer]
        )

        try await store.saveDocument(descriptor)
        let loadedDescriptor = try await store.loadDocument()
        XCTAssertEqual(loadedDescriptor, descriptor)

        let payload = Data([0x01, 0x02, 0x03, 0x04])
        try await store.savePayload(payload, for: layer)
        let loadedPayload = try await store.loadPayload(for: layer)
        XCTAssertEqual(loadedPayload, payload)

        let pngPreview = Data([0x89, 0x50, 0x4E, 0x47])
        try await store.savePreview(pngPreview, pageID: pageID, format: .png)
        let loadedPreview = try await store.loadPreview(pageID: pageID, format: .png)
        XCTAssertEqual(loadedPreview, pngPreview)

        try await store.deletePayload(for: layer)
        let deletedPayload = try await store.loadPayload(for: layer)
        XCTAssertNil(deletedPayload)
    }

    func testCanvasModeAndPaperPresetRoundTripAndLegacyDecoding() throws {
        let a3Landscape = LeafspanInkPaperPreset.a3.canvasSize(orientation: .landscape)
        XCTAssertEqual(a3Landscape.width, 1680)
        XCTAssertEqual(a3Landscape.height, 1188)

        let infiniteSize = LeafspanInkPaperPreset.infinite.canvasSize()
        XCTAssertEqual(infiniteSize.width, 4800)
        XCTAssertEqual(infiniteSize.height, 3600)

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let descriptor = LeafspanInkDocumentDescriptor(
            canvasMode: .infinite,
            paperPreset: .infinite,
            orientation: .landscape,
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: infiniteSize)
                )
            ],
            layers: [
                LeafspanInkLayerDescriptor(
                    id: LeafspanInkLayerID(rawValue: "layer-1"),
                    pageID: pageID
                )
            ]
        )
        let encoded = try JSONEncoder().encode(descriptor)
        let decoded = try JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: encoded)
        XCTAssertEqual(decoded.canvasMode, .infinite)
        XCTAssertEqual(decoded.paperPreset, .infinite)
        XCTAssertEqual(decoded.orientation, .landscape)

        // Legacy payload without canvasMode/paperPreset/orientation still decodes cleanly
        let legacyJSON = """
        {"schemaVersion":1,"pages":[{"id":"page-1","coordinateSpace":{"canvasSize":{"width":1024,"height":1366}}}],"layers":[]}
        """.data(using: .utf8)!
        let legacy = try JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: legacyJSON)
        XCTAssertEqual(legacy.canvasMode, .paged)
        XCTAssertEqual(legacy.paperPreset, .a4)
        XCTAssertEqual(legacy.orientation, .portrait)
    }

    func testFlowchartNodesAndConnectorsRoundTrip() throws {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let n1 = LeafspanCanvasNode(id: "n1", pageID: pageID, shape: .rounded, title: "Start", x: 120, y: 100)
        let n2 = LeafspanCanvasNode(id: "n2", pageID: pageID, shape: .diamond, title: "Valid?", x: 120, y: 260)
        let c1 = LeafspanCanvasConnector(id: "c1", pageID: pageID, fromNodeID: "n1", toNodeID: "n2", label: "next")

        let descriptor = LeafspanInkDocumentDescriptor(
            canvasMode: .infinite,
            paperPreset: .infinite,
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkPaperPreset.infinite.canvasSize())
                )
            ],
            layers: [],
            nodes: [n1, n2],
            connectors: [c1]
        )

        let data = try JSONEncoder().encode(descriptor)
        let decoded = try JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: data)
        XCTAssertEqual(decoded.nodes, [n1, n2])
        XCTAssertEqual(decoded.connectors, [c1])
    }

    func testExcalidrawNodeStylingAndConnectorStylesRoundTrip() throws {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let n1 = LeafspanCanvasNode(
            id: "e1",
            pageID: pageID,
            shape: .ellipse,
            title: "Concept",
            x: 200,
            y: 180,
            width: 180,
            height: 80,
            fillColorHex: "#EBF3FE",
            strokeColorHex: "#2E5C94"
        )
        let n2 = LeafspanCanvasNode(
            id: "t1",
            pageID: pageID,
            shape: .text,
            title: "Annotation",
            x: 420,
            y: 180
        )
        let c1 = LeafspanCanvasConnector(
            id: "c-dash",
            pageID: pageID,
            fromNodeID: "e1",
            toNodeID: "t1",
            style: .dashed
        )
        let descriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: .init(canvasSize: .init(width: 840, height: 1188)))],
            layers: [],
            nodes: [n1, n2],
            connectors: [c1]
        )
        let data = try JSONEncoder().encode(descriptor)
        let decoded = try JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: data)
        XCTAssertEqual(decoded.nodes, [n1, n2])
        XCTAssertEqual(decoded.connectors, [c1])
    }

    func testSketchGeometryDeterministicStrokesAndConnectors() {
        let rect = CGRect(x: 0, y: 0, width: 160, height: 64)
        let s1 = LeafspanSketchGeometry.shapeStrokes(for: .diamond, in: rect, seed: "node-42")
        let s2 = LeafspanSketchGeometry.shapeStrokes(for: .diamond, in: rect, seed: "node-42")
        XCTAssertEqual(s1.count, 2)
        XCTAssertEqual(s1, s2)
        let conn1 = LeafspanSketchGeometry.connectorStroke(from: .zero, to: CGPoint(x: 180, y: 120), style: .curved, seed: "c-1")
        let conn2 = LeafspanSketchGeometry.connectorStroke(from: .zero, to: CGPoint(x: 180, y: 120), style: .curved, seed: "c-1")
        XCTAssertGreaterThanOrEqual(conn1.points.count, 7)
        XCTAssertEqual(conn1, conn2)
    }

    func testWorkspaceScannerPopulatesModifiedAtAndPrecomputedMetadata() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("leafspan-scan-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let mdURL = tempDir.appendingPathComponent("Guide.md")
        try Data("# Hello".utf8).write(to: mdURL)
        let pdfURL = tempDir.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4".utf8).write(to: pdfURL)
        let imgURL = tempDir.appendingPathComponent("Diagram.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imgURL)
        let noteURL = tempDir.appendingPathComponent("Flow.leafnote", isDirectory: true)
        try fm.createDirectory(at: noteURL, withIntermediateDirectories: true)

        let scanned = try LeafspanWorkspaceScanner.scan(root: tempDir, recursive: true)
        XCTAssertEqual(scanned.count, 4)

        let byName = Dictionary(uniqueKeysWithValues: scanned.map { ($0.name, $0) })
        XCTAssertEqual(byName["Guide"]?.kind, .markdown)
        XCTAssertEqual(byName["Paper.pdf"]?.kind, .pdf)
        XCTAssertEqual(byName["Diagram.png"]?.kind, .image)
        XCTAssertEqual(byName["Flow"]?.kind, .handwritten)

        for doc in scanned {
            XCTAssertNotNil(doc.modifiedAt, "Scanner should capture contentModificationDate in single pass for \(doc.name)")
            XCTAssertEqual(doc.id, doc.url.standardizedFileURL.path)
        }
    }
}
