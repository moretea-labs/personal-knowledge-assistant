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
        XCTAssertEqual(legacy.paperTemplate, .dotGrid)
        XCTAssertEqual(legacy.paperColorStyle, .theme)
    }

    func testPaperTemplateAndColorStyleRoundTripAndLegacyDecoding() throws {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        for template in LeafspanInkPaperTemplate.allCases {
            for colorStyle in LeafspanInkPaperColorStyle.allCases {
                let descriptor = LeafspanInkDocumentDescriptor(
                    paperTemplate: template,
                    paperColorStyle: colorStyle,
                    pages: [
                        LeafspanInkPageDescriptor(
                            id: pageID,
                            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkPaperPreset.a4.canvasSize())
                        )
                    ],
                    layers: []
                )
                let encoded = try JSONEncoder().encode(descriptor)
                let decoded = try JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: encoded)
                XCTAssertEqual(decoded.paperTemplate, template)
                XCTAssertEqual(decoded.paperColorStyle, colorStyle)
            }
        }

        // Legacy manifest omitting paperTemplate/paperColorStyle defaults safely without crash.
        let legacyJSON = """
        {"schemaVersion":1,"canvasMode":"paged","paperPreset":"a4","orientation":"portrait","pages":[{"id":"page-1","coordinateSpace":{"canvasSize":{"width":840,"height":1188}}}],"layers":[]}
        """.data(using: .utf8)!
        let legacy = try JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: legacyJSON)
        XCTAssertEqual(legacy.paperTemplate, .dotGrid)
        XCTAssertEqual(legacy.paperColorStyle, .theme)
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

    func testExcalidrawSketchPathsHachureAndFontRoundTrip() throws {
        let rect = CGRect(x: 10, y: 20, width: 180, height: 80)
        for shape in [LeafspanCanvasNodeShape.rectangle, .rounded, .diamond, .ellipse] {
            let pathsA = LeafspanSketchGeometry.shapePaths(for: shape, in: rect, seed: "shape-\(shape.rawValue)", roughness: 1.0)
            let pathsB = LeafspanSketchGeometry.shapePaths(for: shape, in: rect, seed: "shape-\(shape.rawValue)", roughness: 1.0)
            XCTAssertEqual(pathsA.count, 2)
            XCTAssertEqual(pathsA, pathsB)

            let hachure = LeafspanSketchGeometry.hachurePath(for: shape, in: rect, seed: "shape-\(shape.rawValue)", crossHatch: false)
            let cross = LeafspanSketchGeometry.hachurePath(for: shape, in: rect, seed: "shape-\(shape.rawValue)", crossHatch: true)
            XCTAssertFalse(hachure.ops.isEmpty)
            XCTAssertGreaterThan(cross.ops.count, hachure.ops.count)
        }

        let sketch = LeafspanSketchGeometry.connectorSketch(from: .zero, to: CGPoint(x: 200, y: 120), style: .curved, seed: "edge-1")
        XCTAssertFalse(sketch.curve.ops.isEmpty)
        XCTAssertFalse(sketch.arrowhead.ops.isEmpty)

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let node = LeafspanCanvasNode(
            id: "ex-1",
            pageID: pageID,
            shape: .diamond,
            title: "决策分支",
            x: 240,
            y: 180,
            fillStyle: .crossHatch,
            fontFamily: .handwritten,
            roughness: 1.65
        )
        let conn = LeafspanCanvasConnector(
            id: "conn-1",
            pageID: pageID,
            fromNodeID: "ex-1",
            toNodeID: "ex-1",
            label: "是",
            style: .dashed,
            fontFamily: .code
        )
        let desc = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: .init(canvasSize: .init(width: 840, height: 1188)))],
            layers: [],
            nodes: [node],
            connectors: [conn]
        )
        let data = try JSONEncoder().encode(desc)
        let decoded = try JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: data)
        XCTAssertEqual(decoded.nodes.first?.fillStyle, .crossHatch)
        XCTAssertEqual(decoded.nodes.first?.fontFamily, .handwritten)
        XCTAssertEqual(decoded.nodes.first?.roughness, 1.65)
        XCTAssertEqual(decoded.connectors.first?.fontFamily, .code)

        // Legacy node JSON without new style keys uses Excalidraw defaults cleanly
        let legacyNodeJSON = """
        {"id":"old","pageID":"page-1","shape":"rectangle","title":"Legacy","x":100,"y":100,"width":160,"height":64}
        """.data(using: .utf8)!
        let legacyNode = try JSONDecoder().decode(LeafspanCanvasNode.self, from: legacyNodeJSON)
        XCTAssertEqual(legacyNode.effectiveFillStyle, .hachure)
        XCTAssertEqual(legacyNode.effectiveFontFamily, .handwritten)
        XCTAssertEqual(legacyNode.effectiveRoughness, 1.0)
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

    func testDiagramMutatorLayoutEngineAndMermaidExporter() {
        let p1 = LeafspanInkPageID(rawValue: "page-1")
        let l1 = LeafspanInkLayerID(rawValue: "layer-page-1")
        let pageSize = LeafspanInkCanvasSize(width: 840, height: 1188)
        var desc = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: p1, coordinateSpace: .init(canvasSize: pageSize))],
            layers: [LeafspanInkLayerDescriptor(id: l1, pageID: p1)]
        )

        let n1 = LeafspanDiagramMutator.addNode(to: &desc, pageID: p1, shape: .rounded, title: "Start", x: 120, y: 120)
        let step = LeafspanDiagramMutator.addConnectedStep(
            from: n1,
            in: &desc,
            nextTitle: "Validate",
            connectorStyle: .dashed,
            canvasSize: CGSize(width: pageSize.width, height: pageSize.height),
            isInfinite: false
        )
        let n3 = LeafspanDiagramMutator.duplicateNode(step.node, in: &desc)
        XCTAssertEqual(desc.nodes.count, 3)
        XCTAssertEqual(desc.connectors.count, 1)

        // Reverse connector
        let origFrom = desc.connectors[0].fromNodeID
        let origTo = desc.connectors[0].toNodeID
        LeafspanDiagramMutator.reverseConnector(desc.connectors[0].id, in: &desc)
        XCTAssertEqual(desc.connectors[0].fromNodeID, origTo)
        XCTAssertEqual(desc.connectors[0].toNodeID, origFrom)

        // Duplicate page preserves connector label and fontFamily
        desc.connectors[0].label = "Retry?"
        desc.connectors[0].fontFamily = .code
        guard let dup = LeafspanDiagramMutator.duplicatePage(at: 0, in: &desc) else {
            return XCTFail("Expected duplicatePage to succeed")
        }
        XCTAssertEqual(dup.insertIndex, 1)
        XCTAssertEqual(desc.pages.count, 2)
        let newPageID = desc.pages[1].id
        let copiedConns = desc.connectors.filter { $0.pageID == newPageID }
        XCTAssertEqual(copiedConns.count, 1)
        XCTAssertEqual(copiedConns.first?.label, "Retry?")
        XCTAssertEqual(copiedConns.first?.fontFamily, .code)

        // Auto-arrange and align center X
        let arranged = LeafspanDiagramLayoutEngine.autoArrangeVertically(
            in: &desc,
            pageID: p1,
            canvasSize: CGSize(width: pageSize.width, height: pageSize.height),
            isInfinite: false
        )
        XCTAssertEqual(arranged, 3)
        XCTAssertTrue(LeafspanDiagramLayoutEngine.alignCenterX(in: &desc, pageID: p1))

        // Mermaid export includes dashed arrow + label
        let page1Nodes = desc.nodes.filter { $0.pageID == p1 }
        let page1Conns = desc.connectors.filter { $0.pageID == p1 }
        let mermaid = LeafspanDiagramExporter.mermaid(nodes: page1Nodes, connectors: page1Conns)
        XCTAssertTrue(mermaid.contains("flowchart TD"))
        XCTAssertTrue(mermaid.contains("-.->|Retry?|"))

        // Mermaid export normalizes CRLF/CR/newlines in node titles & edge labels and falls back on empty node title
        let blankNode = LeafspanCanvasNode(pageID: p1, shape: .rectangle, title: "   \r\n ", x: 100, y: 100)
        let multiNode = LeafspanCanvasNode(pageID: p1, shape: .rounded, title: "Line 1\r\nLine 2\rLine 3", x: 100, y: 220)
        let multiConn = LeafspanCanvasConnector(
            pageID: p1,
            fromNodeID: blankNode.id,
            toNodeID: multiNode.id,
            label: "Yes|\r\nGo",
            style: .curved
        )
        let exported = LeafspanDiagramExporter.mermaid(nodes: [blankNode, multiNode], connectors: [multiConn])
        XCTAssertFalse(exported.contains("\r"))
        XCTAssertTrue(exported.contains("N1[\"N1\"]"))
        XCTAssertTrue(exported.contains("N2([\"Line 1<br/>Line 2<br/>Line 3\"])"))
        XCTAssertTrue(exported.contains("N1 -->|Yes-<br/>Go| N2"))
        let roundTripped = LeafspanMermaidToLeafnoteConverter.parseFlowchart(source: exported)
        XCTAssertEqual(roundTripped.nodes.count, 2)
        XCTAssertEqual(roundTripped.connectors.first?.label, "Yes-\nGo")

        // Deleting node removes attached connectors
        LeafspanDiagramMutator.deleteNode(n3.id, in: &desc)
        LeafspanDiagramMutator.deleteNode(n1.id, in: &desc)
        XCTAssertEqual(desc.connectors.filter { $0.pageID == p1 }.count, 0)

        // Deleting page removes its layers, nodes, connectors
        let removedLayers = LeafspanDiagramMutator.deletePage(at: 1, in: &desc)
        XCTAssertEqual(removedLayers.count, 1)
        XCTAssertEqual(desc.pages.count, 1)
        XCTAssertTrue(desc.nodes.filter { $0.pageID == newPageID }.isEmpty)
        XCTAssertTrue(desc.connectors.filter { $0.pageID == newPageID }.isEmpty)
    }

    func testHandwrittenStarterTemplates() {
        let p1 = LeafspanInkPageID(rawValue: "page-1")
        let size = LeafspanInkCanvasSize(width: 840, height: 1188)
        let flow = LeafspanHandwrittenStarterTemplate.starterDiagram(for: .flowchart, pageID: p1, canvasSize: size)
        XCTAssertEqual(flow.nodes.count, 5)
        XCTAssertEqual(flow.connectors.count, 4)
        XCTAssertTrue(LeafspanHandwrittenStarterTemplate.starterDiagram(for: .blank, pageID: p1, canvasSize: size).nodes.isEmpty)
    }

    func testWorkspaceSearchIndexesLeafnoteDiagramAndRecognizedHandwriting() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-search-leafnote-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let noteURL = tempRoot.appendingPathComponent("Architecture.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: noteURL, withIntermediateDirectories: true)

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let descriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: .init(canvasSize: .init(width: 840, height: 1188)))],
            layers: [LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-1"), pageID: pageID)],
            nodes: [
                LeafspanCanvasNode(
                    id: "n1",
                    pageID: pageID,
                    shape: .rounded,
                    title: "Quantum Cache Layer",
                    x: 100,
                    y: 100,
                    width: 180,
                    height: 64
                )
            ],
            connectors: [
                LeafspanCanvasConnector(id: "c1", pageID: pageID, fromNodeID: "n1", toNodeID: "n1", label: "Warm Hit")
            ],
            recognizedTextByPage: [
                pageID.rawValue: "手写会议纪要：季度架构评审结论"
            ]
        )
        let encoded = try JSONEncoder().encode(descriptor)
        try encoded.write(to: noteURL.appendingPathComponent("document.json"))

        let doc = LeafspanSearchDocument(
            url: noteURL,
            name: noteURL.deletingPathExtension().lastPathComponent,
            isMarkdown: false
        )
        let entries = [LeafspanSearchEntry(item: doc, insertionOrder: 0)]

        let nodeHits = LeafspanWorkspaceSearch.search(entries: entries, root: tempRoot, query: "Quantum Cache")
        XCTAssertEqual(nodeHits.hits.count, 1)
        XCTAssertEqual(nodeHits.hits.first?.title, "Architecture")

        let ocrHits = LeafspanWorkspaceSearch.search(entries: entries, root: tempRoot, query: "季度架构评审")
        XCTAssertEqual(ocrHits.hits.count, 1)
        XCTAssertEqual(ocrHits.hits.first?.title, "Architecture")
    }

    func testWorkspaceSearchIndexesCanonicalManifestLeafnoteAndRespectsCacheAndEviction() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-search-manifest-leafnote-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let page = LeafspanInkPageDescriptor(
            id: pageID,
            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 840, height: 1188))
        )
        let layer = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-1"), pageID: pageID)

        // 1. Canonical .leafnote saved via LeafspanInkPackageStore writes manifest.json
        let canonicalNoteURL = tempRoot.appendingPathComponent("Whiteboard.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: canonicalNoteURL)
        let descriptor = LeafspanInkDocumentDescriptor(
            pages: [page],
            layers: [layer],
            nodes: [
                LeafspanCanvasNode(
                    id: "n1",
                    pageID: pageID,
                    shape: .rounded,
                    title: "Raft Consensus Flow",
                    x: 100,
                    y: 120,
                    width: 200,
                    height: 64
                )
            ],
            connectors: [
                LeafspanCanvasConnector(id: "c1", pageID: pageID, fromNodeID: "n1", toNodeID: "n1", label: "AppendEntries")
            ],
            recognizedTextByPage: [
                pageID.rawValue: "白板手写总结：分布式锁租约"
            ]
        )
        try await store.saveDocument(descriptor)

        // 2. Evicted manifest.json placeholder must block fallback to stale document.json
        let evictedNoteURL = tempRoot.appendingPathComponent("EvictedBoard.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: evictedNoteURL, withIntermediateDirectories: true)
        try Data("evicted".utf8).write(to: evictedNoteURL.appendingPathComponent(".manifest.json.icloud"))
        let staleLegacy = LeafspanInkDocumentDescriptor(
            pages: [page],
            layers: [layer],
            nodes: [
                LeafspanCanvasNode(
                    id: "n2",
                    pageID: pageID,
                    shape: .rounded,
                    title: "Raft Consensus Stale",
                    x: 80,
                    y: 80,
                    width: 180,
                    height: 60
                )
            ]
        )
        try JSONEncoder().encode(staleLegacy).write(to: evictedNoteURL.appendingPathComponent("document.json"))

        let entries = [
            LeafspanSearchEntry(
                item: LeafspanSearchDocument(url: canonicalNoteURL, name: "Whiteboard", isMarkdown: false),
                insertionOrder: 0
            ),
            LeafspanSearchEntry(
                item: LeafspanSearchDocument(url: evictedNoteURL, name: "EvictedBoard", isMarkdown: false),
                insertionOrder: 1
            )
        ]

        let cache = LeafspanWorkspaceSearchCache()
        let nodeHits = LeafspanWorkspaceSearch.search(entries: entries, root: tempRoot, query: "Raft Consensus", cache: cache)
        XCTAssertEqual(nodeHits.hits.map(\.title), ["Whiteboard"])
        XCTAssertEqual(nodeHits.coverage.readFiles, 1)
        XCTAssertEqual(nodeHits.coverage.skippedFiles, 1)

        let connectorHits = LeafspanWorkspaceSearch.search(entries: entries, root: tempRoot, query: "AppendEntries", cache: cache)
        XCTAssertEqual(connectorHits.hits.map(\.title), ["Whiteboard"])

        let ocrHits = LeafspanWorkspaceSearch.search(entries: entries, root: tempRoot, query: "分布式锁租约", cache: cache)
        XCTAssertEqual(ocrHits.hits.map(\.title), ["Whiteboard"])
        XCTAssertEqual(cache.count, 1)

        // 3. prune(underRoot:keepingPaths:) keeps manifest.json entry when Whiteboard.leafnote is valid
        let prunedKeep = cache.prune(underRoot: tempRoot.path, keepingPaths: [canonicalNoteURL.path])
        XCTAssertEqual(prunedKeep, 0)
        XCTAssertEqual(cache.count, 1)

        // 4. invalidate(path:) clears cached manifest.json so updated content is visible immediately
        let updatedDescriptor = LeafspanInkDocumentDescriptor(
            pages: [page],
            layers: [layer],
            recognizedTextByPage: [pageID.rawValue: "UpdatedCanvasMarker"]
        )
        try await store.saveDocument(updatedDescriptor)
        cache.invalidate(path: canonicalNoteURL.path)
        XCTAssertEqual(cache.count, 0)

        let updatedHits = LeafspanWorkspaceSearch.search(
            entries: [entries[0]],
            root: tempRoot,
            query: "UpdatedCanvasMarker",
            cache: cache
        )
        XCTAssertEqual(updatedHits.hits.map(\.title), ["Whiteboard"])

        let prunedRemove = cache.prune(underRoot: tempRoot.path, keepingPaths: [])
        XCTAssertEqual(prunedRemove, 1)
        XCTAssertEqual(cache.count, 0)
    }

    func testLeafnotePackageStoreSequentialPageDuplicateAndOCRPersistenceRoundTrip() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-seq-persist-\(UUID().uuidString).leafnote", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = LeafspanInkPackageStore(rootURL: tempRoot)
        let p1 = LeafspanInkPageID(rawValue: "page-1")
        let l1 = LeafspanInkLayerID(rawValue: "layer-page-1")
        let pageSize = LeafspanInkCanvasSize(width: 1024, height: 1366)
        var descriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: p1, coordinateSpace: .init(canvasSize: pageSize))],
            layers: [LeafspanInkLayerDescriptor(id: l1, pageID: p1)],
            recognizedTextByPage: [p1.rawValue: "第一页手写笔记"]
        )
        let n1 = LeafspanDiagramMutator.addNode(to: &descriptor, pageID: p1, shape: .rounded, title: "Start", x: 200, y: 200)
        _ = LeafspanDiagramMutator.addConnectedStep(from: n1, in: &descriptor, nextTitle: "Next", canvasSize: CGSize(width: pageSize.width, height: pageSize.height), isInfinite: false)

        // Duplicate page 0, then persist original ink + duplicated ink + new descriptor sequentially
        let page1Payload = Data([0xAA, 0xBB, 0xCC, 0xDD])
        guard let dup = LeafspanDiagramMutator.duplicatePage(at: 0, in: &descriptor) else {
            return XCTFail("Expected duplicatePage to succeed")
        }
        try await store.savePayload(page1Payload, for: LeafspanInkLayerDescriptor(id: l1, pageID: p1))
        try await store.savePayload(page1Payload, for: dup.newLayer)
        try await store.saveDocument(descriptor)

        // Reload from disk and verify zero stale-descriptor overwrite
        let reloaded = try await store.loadDocument()
        XCTAssertEqual(reloaded?.pages.count, 2)
        XCTAssertEqual(reloaded?.layers.count, 2)
        XCTAssertEqual(reloaded?.nodes.count, 4)
        XCTAssertEqual(reloaded?.connectors.count, 2)
        XCTAssertEqual(reloaded?.recognizedTextByPage[p1.rawValue], "第一页手写笔记")

        let reloadedP1Ink = try await store.loadPayload(for: LeafspanInkLayerDescriptor(id: l1, pageID: p1))
        let reloadedP2Ink = try await store.loadPayload(for: dup.newLayer)
        XCTAssertEqual(reloadedP1Ink, page1Payload)
        XCTAssertEqual(reloadedP2Ink, page1Payload)
    }

    func testWorkspaceSearchRejectsSymlinkAndOversizedLeafnoteDescriptors() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-search-leafnote-guard-\(UUID().uuidString)", isDirectory: true)
        let outsideDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-search-leafnote-outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempRoot)
            try? FileManager.default.removeItem(at: outsideDir)
        }

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let secretDescriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: .init(canvasSize: .init(width: 840, height: 1188)))],
            layers: [LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-1"), pageID: pageID)],
            recognizedTextByPage: [pageID.rawValue: "SECRET_OUTSIDE_TOKEN"]
        )
        let outsideDescriptorURL = outsideDir.appendingPathComponent("secret.json")
        try JSONEncoder().encode(secretDescriptor).write(to: outsideDescriptorURL)

        let symlinkNoteURL = tempRoot.appendingPathComponent("Symlinked.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkNoteURL, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: symlinkNoteURL.appendingPathComponent("document.json"),
            withDestinationURL: outsideDescriptorURL
        )

        let oversizedNoteURL = tempRoot.appendingPathComponent("Oversized.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: oversizedNoteURL, withIntermediateDirectories: true)
        let largeDescriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: .init(canvasSize: .init(width: 840, height: 1188)))],
            layers: [LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-1"), pageID: pageID)],
            recognizedTextByPage: [pageID.rawValue: String(repeating: "OversizedMarker ", count: 200)]
        )
        try JSONEncoder().encode(largeDescriptor).write(to: oversizedNoteURL.appendingPathComponent("document.json"))

        let symlinkEntry = LeafspanSearchEntry(
            item: LeafspanSearchDocument(url: symlinkNoteURL, name: "Symlinked", isMarkdown: false),
            insertionOrder: 0
        )
        let symlinkSearch = LeafspanWorkspaceSearch.search(
            entries: [symlinkEntry],
            root: tempRoot,
            query: "SECRET_OUTSIDE_TOKEN"
        )
        XCTAssertTrue(symlinkSearch.hits.isEmpty)
        XCTAssertEqual(symlinkSearch.coverage.skippedFiles, 1)
        XCTAssertEqual(symlinkSearch.coverage.readFiles, 0)

        let oversizedEntry = LeafspanSearchEntry(
            item: LeafspanSearchDocument(url: oversizedNoteURL, name: "Oversized", isMarkdown: false),
            insertionOrder: 1
        )
        let oversizedSearch = LeafspanWorkspaceSearch.search(
            entries: [oversizedEntry],
            root: tempRoot,
            query: "OversizedMarker",
            limits: LeafspanWorkspaceSearch.Limits(files: 10, bytesPerFile: 256, totalBytes: 4096)
        )
        XCTAssertTrue(oversizedSearch.hits.isEmpty)
        XCTAssertEqual(oversizedSearch.coverage.skippedFiles, 1)
        XCTAssertEqual(oversizedSearch.coverage.readFiles, 0)

        let symlinkManifestNoteURL = tempRoot.appendingPathComponent("SymlinkedManifest.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkManifestNoteURL, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: symlinkManifestNoteURL.appendingPathComponent("manifest.json"),
            withDestinationURL: outsideDescriptorURL
        )

        let symlinkManifestEntry = LeafspanSearchEntry(
            item: LeafspanSearchDocument(url: symlinkManifestNoteURL, name: "SymlinkedManifest", isMarkdown: false),
            insertionOrder: 2
        )
        let symlinkManifestSearch = LeafspanWorkspaceSearch.search(
            entries: [symlinkManifestEntry],
            root: tempRoot,
            query: "SECRET_OUTSIDE_TOKEN"
        )
        XCTAssertTrue(symlinkManifestSearch.hits.isEmpty)
        XCTAssertEqual(symlinkManifestSearch.coverage.skippedFiles, 1)
        XCTAssertEqual(symlinkManifestSearch.coverage.readFiles, 0)
    }

    func testInkPackageStoreProtectsEvictedCloudPlaceholdersSymlinksAndOversizedIDs() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("leafspan-ink-hardening-\(UUID().uuidString)", isDirectory: true)
        let outsideDir = fm.temporaryDirectory
            .appendingPathComponent("leafspan-ink-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: tempRoot)
            try? fm.removeItem(at: outsideDir)
        }

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layer = LeafspanInkLayerDescriptor(
            id: LeafspanInkLayerID(rawValue: "layer-1"),
            pageID: pageID
        )
        let doc = LeafspanInkDocumentDescriptor(
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(
                        canvasSize: LeafspanInkCanvasSize(width: 840, height: 1188)
                    )
                )
            ],
            layers: [layer]
        )

        // 1. Evicted manifest placeholder (.manifest.json.icloud) must never look like an empty package.
        let evictedPkg = tempRoot.appendingPathComponent("EvictedManifest.leafnote", isDirectory: true)
        try fm.createDirectory(at: evictedPkg, withIntermediateDirectories: true)
        try Data().write(to: evictedPkg.appendingPathComponent(".manifest.json.icloud"))
        let evictedStore = LeafspanInkPackageStore(rootURL: evictedPkg)
        do {
            _ = try await evictedStore.loadDocument()
            XCTFail("Expected loadDocument to reject evicted manifest placeholder")
        } catch let error as LeafspanInkPackageStore.Failure {
            XCTAssertEqual(error, .cloudPlaceholderEvicted)
        }
        do {
            try await evictedStore.saveDocument(doc)
            XCTFail("Expected saveDocument not to overwrite an evicted manifest placeholder")
        } catch let error as LeafspanInkPackageStore.Failure {
            XCTAssertEqual(error, .cloudPlaceholderEvicted)
        }
        let evictedManifestReport = try await evictedStore.verifyPackageIntegrity()
        XCTAssertFalse(evictedManifestReport.manifestPresent)
        XCTAssertFalse(evictedManifestReport.isComplete)

        // 2. Evicted layer placeholder (.icloud) must throw on loadPayload and report evicted in integrity check.
        let partialPkg = tempRoot.appendingPathComponent("EvictedLayer.leafnote", isDirectory: true)
        let partialStore = LeafspanInkPackageStore(rootURL: partialPkg)
        try await partialStore.saveDocument(doc)
        let layerStem = Data("layer-1".utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        let evictedLayerPlaceholder = partialPkg
            .appendingPathComponent("layers", isDirectory: true)
            .appendingPathComponent(".\(layerStem).ink.icloud")
        try Data().write(to: evictedLayerPlaceholder)
        do {
            _ = try await partialStore.loadPayload(for: layer)
            XCTFail("Expected loadPayload to reject evicted layer placeholder")
        } catch let error as LeafspanInkPackageStore.Failure {
            XCTAssertEqual(error, .cloudPlaceholderEvicted)
        }
        let layerReport = try await partialStore.verifyPackageIntegrity()
        XCTAssertTrue(layerReport.manifestPresent)
        XCTAssertEqual(layerReport.evictedLayerIDs, [layer.id])
        XCTAssertTrue(layerReport.missingLayerIDs.isEmpty)
        XCTAssertFalse(layerReport.isComplete)

        // 3. Symlinked package root or layer target escaping the package must be rejected.
        let outsideFile = outsideDir.appendingPathComponent("secret.ink")
        try Data("secret".utf8).write(to: outsideFile)

        let symlinkRootPkg = tempRoot.appendingPathComponent("SymlinkRoot.leafnote", isDirectory: true)
        try fm.createSymbolicLink(at: symlinkRootPkg, withDestinationURL: outsideDir)
        let symlinkRootStore = LeafspanInkPackageStore(rootURL: symlinkRootPkg)
        do {
            _ = try await symlinkRootStore.loadDocument()
            XCTFail("Expected symlinked package root to be rejected")
        } catch is LeafspanPathSecurityError {
            // Expected
        }

        let symlinkLayerPkg = tempRoot.appendingPathComponent("SymlinkLayer.leafnote", isDirectory: true)
        let symlinkLayerStore = LeafspanInkPackageStore(rootURL: symlinkLayerPkg)
        try await symlinkLayerStore.saveDocument(doc)
        let layerFileURL = symlinkLayerPkg
            .appendingPathComponent("layers", isDirectory: true)
            .appendingPathComponent("\(layerStem).ink")
        try fm.createSymbolicLink(at: layerFileURL, withDestinationURL: outsideFile)
        do {
            _ = try await symlinkLayerStore.loadPayload(for: layer)
            XCTFail("Expected symlinked layer payload to be rejected")
        } catch is LeafspanPathSecurityError {
            // Expected
        }
        do {
            try await symlinkLayerStore.deletePayload(for: layer)
            XCTFail("Expected deletePayload on symlinked layer to be rejected")
        } catch is LeafspanPathSecurityError {
            // Expected
        }
        XCTAssertTrue(fm.fileExists(atPath: outsideFile.path))

        // 4. Oversized page/layer identifiers exceeding APFS filename safety bounds must be rejected.
        let longID = LeafspanInkLayerDescriptor(
            id: LeafspanInkLayerID(rawValue: String(repeating: "a", count: 200)),
            pageID: pageID
        )
        do {
            _ = try await partialStore.loadPayload(for: longID)
            XCTFail("Expected oversized layer ID to be rejected")
        } catch let error as LeafspanInkPackageStore.Failure {
            XCTAssertEqual(error, .invalidIdentifier)
        }
    }

    func testLinkedOCRMarkdownFormatsEmbedPageAnchorAndTrimsText() {
        let rendered = LeafspanInkDocumentDescriptor.linkedOCRMarkdown(
            noteTitleBase: "线性代数笔记",
            leafnoteFilename: "线性代数笔记.leafnote",
            pageIndex: 2,
            recognizedText: "  特征值与特征向量  \n"
        )
        XCTAssertEqual(
            rendered,
            "# 线性代数笔记\n\n![[线性代数笔记.leafnote#page-3]]\n\n特征值与特征向量\n"
        )
        XCTAssertEqual(
            LeafspanInkDocumentDescriptor.linkedOCRMarkdown(
                noteTitleBase: "Sketch",
                leafnoteFilename: "Sketch.leafnote",
                pageIndex: -5,
                recognizedText: "First page"
            ),
            "# Sketch\n\n![[Sketch.leafnote#page-1]]\n\nFirst page\n"
        )
    }

    func testSnapshotUndoHistoryDrawUndoDrawUndoNeverResurrectsUndoneState() {
        var history = LeafspanSnapshotUndoHistory<[String]>(maxEntries: 3)
        var current: [String] = []

        // Draw S1, then S2
        history.recordPrevious(current, current: ["S1"])
        current = ["S1"]
        history.recordPrevious(current, current: ["S1", "S2"])
        current = ["S1", "S2"]

        // No-op commit must not pollute history
        history.recordPrevious(current, current: current)
        XCTAssertEqual(history.snapshots, [[], ["S1"]])

        // Undo S2 -> back to S1
        current = history.popUndo(from: current, emptyFallback: []) ?? current
        XCTAssertEqual(current, ["S1"])

        // Draw S3 from S1 -> previous must be S1 (never S2)
        history.recordPrevious(current, current: ["S1", "S3"])
        current = ["S1", "S3"]

        // Undo S3 -> back to S1 (S2 is never resurrected)
        current = history.popUndo(from: current, emptyFallback: []) ?? current
        XCTAssertEqual(current, ["S1"])

        // Undo S1 -> back to empty
        current = history.popUndo(from: current, emptyFallback: []) ?? current
        XCTAssertEqual(current, [])
        XCTAssertNil(history.popUndo(from: current, emptyFallback: []))

        // Capacity bound: exceeding maxEntries still falls back to emptyFallback when popped past cap
        history.recordPrevious([], current: ["1"])
        history.recordPrevious(["1"], current: ["1", "2"])
        history.recordPrevious(["1", "2"], current: ["1", "2", "3"])
        history.recordPrevious(["1", "2", "3"], current: ["1", "2", "3", "4"])
        XCTAssertEqual(history.snapshots.count, 3)
        XCTAssertEqual(history.popUndo(from: ["1", "2", "3", "4"], emptyFallback: []), ["1", "2", "3"])
        XCTAssertEqual(history.popUndo(from: ["1", "2", "3"], emptyFallback: []), ["1", "2"])
        XCTAssertEqual(history.popUndo(from: ["1", "2"], emptyFallback: []), ["1"])
        XCTAssertEqual(history.popUndo(from: ["1"], emptyFallback: []), [])
        XCTAssertNil(history.popUndo(from: [], emptyFallback: []))
    }

    func testOCRSourceHashSkipsUnchangedPagesAndDetectsEdits() {
        let space = LeafspanInkCoordinateSpace(
            canvasSize: LeafspanInkCanvasSize(width: 1024, height: 1366)
        )
        let p1 = LeafspanInkPageID(rawValue: "p1")
        let p2 = LeafspanInkPageID(rawValue: "p2")
        let layer1 = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "l1"), pageID: p1)
        let layer2 = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "l2"), pageID: p2)
        var desc = LeafspanInkDocumentDescriptor(
            pages: [
                LeafspanInkPageDescriptor(id: p1, coordinateSpace: space),
                LeafspanInkPageDescriptor(id: p2, coordinateSpace: space)
            ],
            layers: [layer1, layer2]
        )

        XCTAssertFalse(desc.needsOCRUpdate(forPageID: p1.rawValue, payload: Data()))

        let payloadV1 = Data("stroke-v1".utf8)
        XCTAssertTrue(desc.needsOCRUpdate(forPageID: p1.rawValue, payload: payloadV1))

        let hashV1 = LeafspanInkDocumentDescriptor.ocrPayloadFingerprint(for: payloadV1)
        desc.ocrSourceHashesByPage[p1.rawValue] = hashV1
        desc.recognizedTextByPage[p1.rawValue] = "Quantum Notes"
        XCTAssertFalse(desc.needsOCRUpdate(forPageID: p1.rawValue, payload: payloadV1))

        let payloadV2 = Data("stroke-v2".utf8)
        XCTAssertTrue(desc.needsOCRUpdate(forPageID: p1.rawValue, payload: payloadV2))
        XCTAssertFalse(desc.needsOCRUpdate(forPageID: p2.rawValue, payload: Data()))

        XCTAssertTrue(desc.needsOCRUpdate(forPageID: p1.rawValue, payload: Data()))
    }

    func testPageAwareSearchableTextAndHandwrittenPageExtraction() {
        let space = LeafspanInkCoordinateSpace(
            canvasSize: LeafspanInkCanvasSize(width: 1024, height: 1366)
        )
        let p1 = LeafspanInkPageID(rawValue: "p1")
        let p2 = LeafspanInkPageID(rawValue: "p2")
        let desc = LeafspanInkDocumentDescriptor(
            pages: [
                LeafspanInkPageDescriptor(id: p1, coordinateSpace: space),
                LeafspanInkPageDescriptor(id: p2, coordinateSpace: space)
            ],
            layers: [
                LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "l1"), pageID: p1),
                LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "l2"), pageID: p2)
            ],
            recognizedTextByPage: [
                p1.rawValue: "Intro notes",
                p2.rawValue: "手写关键词 日本語メモ Architecture"
            ]
        )

        let text = desc.pageAwareSearchableText
        XCTAssertTrue(text.contains("[Page 1] Intro notes"))
        XCTAssertTrue(text.contains("[Page 2] 手写关键词 日本語メモ Architecture"))

        let hit = LeafspanSearchHit(
            documentId: "workspace:/Vault/Notebook.leafnote",
            chunkId: nil,
            title: "Notebook.leafnote",
            uri: "/Vault/Notebook.leafnote",
            sourceType: "local",
            snippet: "…[Page 2] 手写关键词 日本語メモ Architecture…",
            score: nil,
            headingPath: nil
        )
        XCTAssertEqual(
            LeafspanPDFSearchNavigator.matchedPage(for: hit, isPDF: false, isHandwritten: true),
            2
        )
        XCTAssertEqual(
            LeafspanPDFSearchNavigator.matchedPage(for: hit, isPDF: true, isHandwritten: false),
            2
        )
        XCTAssertNil(
            LeafspanPDFSearchNavigator.matchedPage(for: hit, isPDF: false, isHandwritten: false)
        )
    }

    func testWorkspaceSearchFindsHandwrittenOCRTextWithPageMarker() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanOCRSearch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let noteURL = root.appendingPathComponent("FieldNotes.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: noteURL)
        let space = LeafspanInkCoordinateSpace(
            canvasSize: LeafspanInkCanvasSize(width: 1024, height: 1366)
        )
        let p1 = LeafspanInkPageID(rawValue: "page-1")
        let p2 = LeafspanInkPageID(rawValue: "page-2")
        let desc = LeafspanInkDocumentDescriptor(
            pages: [
                LeafspanInkPageDescriptor(id: p1, coordinateSpace: space),
                LeafspanInkPageDescriptor(id: p2, coordinateSpace: space)
            ],
            layers: [
                LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-1"), pageID: p1),
                LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-2"), pageID: p2)
            ],
            recognizedTextByPage: [
                p1.rawValue: "Cover sketch",
                p2.rawValue: "光学文字認識 HandOCRToken2026 手写检索"
            ],
            ocrSourceHashesByPage: [
                p2.rawValue: LeafspanInkDocumentDescriptor.ocrPayloadFingerprint(for: Data("ink".utf8))
            ]
        )
        try await store.saveDocument(desc)

        let entry = LeafspanSearchEntry(
            item: LeafspanSearchDocument(url: noteURL, name: noteURL.lastPathComponent, isMarkdown: false),
            insertionOrder: 0
        )
        let cache = LeafspanWorkspaceSearchCache()
        let result = LeafspanWorkspaceSearch.search(
            entries: [entry],
            root: root,
            query: "HandOCRToken2026",
            cache: cache
        )
        XCTAssertEqual(result.hits.count, 1)
        XCTAssertEqual(
            LeafspanPDFSearchNavigator.matchedPage(
                for: result.hits[0],
                isPDF: false,
                isHandwritten: true
            ),
            2
        )

        let jaResult = LeafspanWorkspaceSearch.search(
            entries: [entry],
            root: root,
            query: "光学文字認識",
            cache: cache
        )
        XCTAssertEqual(jaResult.hits.count, 1)
        XCTAssertEqual(
            LeafspanPDFSearchNavigator.matchedPage(
                for: jaResult.hits[0],
                isPDF: false,
                isHandwritten: true
            ),
            2
        )
    }

    func testLegacyLeafnoteManifestDecodesWithoutOCRSourceHashes() throws {
        let json = """
        {
          "schemaVersion": 1,
          "canvasMode": "paged",
          "paperPreset": "a4",
          "orientation": "portrait",
          "pages": [{
            "id": "p1",
            "coordinateSpace": {
              "origin": { "x": 0, "y": 0 },
              "canvasSize": { "width": 1024, "height": 1366 },
              "zoomScale": 1
            }
          }],
          "layers": [{ "id": "l1", "pageID": "p1", "payloadFormat": "pencilKitDrawingV1", "revision": 0 }],
          "recognizedTextByPage": { "p1": "Legacy OCR" }
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: json)
        XCTAssertEqual(decoded.recognizedTextByPage["p1"], "Legacy OCR")
        XCTAssertTrue(decoded.ocrSourceHashesByPage.isEmpty)
        XCTAssertTrue(decoded.needsOCRUpdate(forPageID: "p1", payload: Data("nonempty".utf8)))
    }

    func testCustomPaperTemplateNameRoundTripAndLegacyFallback() throws {
        let pageID = LeafspanInkPageID(rawValue: "p1")
        let page = LeafspanInkPageDescriptor(
            id: pageID,
            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkPaperPreset.a4.canvasSize())
        )
        let layer = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "l1"), pageID: pageID)
        let descriptor = LeafspanInkDocumentDescriptor(
            paperTemplate: .lined,
            paperColorStyle: .ivory,
            customPaperTemplateName: "Cornell_Exam.pdf",
            pages: [page],
            layers: [layer]
        )

        let data = try JSONEncoder().encode(descriptor)
        let decoded = try JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: data)
        XCTAssertEqual(decoded.customPaperTemplateName, "Cornell_Exam.pdf")
        XCTAssertEqual(decoded.paperTemplate, .lined)
        XCTAssertEqual(decoded.paperColorStyle, .ivory)
    }

    func testBackgroundTemplatePDFPersistenceAndValidation() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafnote-pdf-tpl-\(UUID().uuidString).leafnote", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = LeafspanInkPackageStore(rootURL: root)
        let initial = try await store.loadBackgroundTemplatePDF()
        XCTAssertNil(initial)

        do {
            try await store.saveBackgroundTemplatePDF(Data("not a pdf".utf8))
            XCTFail("Expected invalidTemplatePDF error")
        } catch let error as LeafspanInkPackageStore.Failure {
            if case .invalidTemplatePDF = error { } else {
                XCTFail("Unexpected failure: \(error)")
            }
        }

        let pdfData = Data("%PDF-1.4\n1 0 obj<<>>endobj\n%%EOF\n".utf8)
        try await store.saveBackgroundTemplatePDF(pdfData)
        let loaded = try await store.loadBackgroundTemplatePDF()
        XCTAssertEqual(loaded, pdfData)

        let oversized = Data("%PDF-1.4".utf8) + Data(count: LeafspanInkPackageStore.maxBackgroundTemplateBytes)
        do {
            try await store.saveBackgroundTemplatePDF(oversized)
            XCTFail("Expected templateTooLarge error")
        } catch let error as LeafspanInkPackageStore.Failure {
            if case .templateTooLarge = error { } else {
                XCTFail("Unexpected failure: \(error)")
            }
        }

        try await store.deleteBackgroundTemplatePDF()
        let afterDelete = try await store.loadBackgroundTemplatePDF()
        XCTAssertNil(afterDelete)
    }

    func testDeleteBackgroundTemplatePDFRemovesEvictedPlaceholderAndRejectsSymlinks() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafnote-pdf-evicted-\(UUID().uuidString).leafnote", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let templatesDir = root.appendingPathComponent("templates", isDirectory: true)
        try fm.createDirectory(at: templatesDir, withIntermediateDirectories: true)
        let placeholder = templatesDir.appendingPathComponent(".background.pdf.icloud", isDirectory: false)
        try Data("evicted".utf8).write(to: placeholder)

        let store = LeafspanInkPackageStore(rootURL: root)
        do {
            _ = try await store.loadBackgroundTemplatePDF()
            XCTFail("Expected cloudPlaceholderEvicted")
        } catch let error as LeafspanInkPackageStore.Failure {
            XCTAssertEqual(error, .cloudPlaceholderEvicted)
        }

        // Deleting background template must remove the evicted placeholder so a subsequent save succeeds.
        try await store.deleteBackgroundTemplatePDF()
        XCTAssertFalse(fm.fileExists(atPath: placeholder.path))

        let pdfData = Data("%PDF-1.4\n1 0 obj<<>>endobj\n%%EOF\n".utf8)
        try await store.saveBackgroundTemplatePDF(pdfData)
        let loadedAfter = try await store.loadBackgroundTemplatePDF()
        XCTAssertEqual(loadedAfter, pdfData)

        // Symlinked template file must be rejected without following or removing the target.
        let outsideFile = root.appendingPathComponent("outside.pdf", isDirectory: false)
        try pdfData.write(to: outsideFile)
        let bgFile = templatesDir.appendingPathComponent("background.pdf", isDirectory: false)
        try fm.removeItem(at: bgFile)
        try fm.createSymbolicLink(at: bgFile, withDestinationURL: outsideFile)

        do {
            try await store.deleteBackgroundTemplatePDF()
            XCTFail("Expected symlink rejection")
        } catch {
            XCTAssertTrue(fm.fileExists(atPath: outsideFile.path))
        }
    }

    func testInkBrushStyleCodableAndLegacyToolStateFallback() throws {
        XCTAssertEqual(
            LeafspanInkBrushStyle.allCases,
            [.ballpoint, .fountainPen, .pencil, .watercolor, .monoline]
        )

        let legacyJSON = Data(#"{"kind":"pen","color":{"red":0,"green":0,"blue":0,"alpha":1},"width":3,"opacity":1}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(LeafspanInkToolState.self, from: legacyJSON)
        XCTAssertEqual(legacyDecoded.kind, .pen)
        XCTAssertEqual(legacyDecoded.brushStyle, .ballpoint)

        let styled = LeafspanInkToolState(
            kind: .pen,
            brushStyle: .fountainPen,
            color: .init(red: 0.1, green: 0.2, blue: 0.3, alpha: 1),
            width: 3.5,
            opacity: 1
        )
        let encoded = try JSONEncoder().encode(styled)
        let decoded = try JSONDecoder().decode(LeafspanInkToolState.self, from: encoded)
        XCTAssertEqual(decoded, styled)
        XCTAssertEqual(decoded.brushStyle, .fountainPen)
    }

    func testInkBrushPresetStoreDefaultsRoundTripAndLimits() {
        let defaults = LeafspanInkBrushPreset.defaultPresets
        XCTAssertEqual(defaults.count, 3)
        XCTAssertEqual(LeafspanInkBrushPresetStore.decode(from: nil), defaults)
        XCTAssertEqual(LeafspanInkBrushPresetStore.decode(from: Data()), defaults)
        XCTAssertEqual(LeafspanInkBrushPresetStore.decode(from: Data("corrupt".utf8)), defaults)

        let encoded = LeafspanInkBrushPresetStore.encode(defaults)
        XCTAssertNotNil(encoded)
        XCTAssertEqual(LeafspanInkBrushPresetStore.decode(from: encoded), defaults)

        // Duplicate detection and non-brush rejection
        let dup = LeafspanInkBrushPresetStore.saveCurrent(
            kind: .pen,
            brushStyle: .fountainPen,
            swatchIndex: 0,
            widthTier: 0,
            into: defaults
        )
        XCTAssertTrue(dup.wasDuplicate)
        XCTAssertNil(dup.added)
        XCTAssertEqual(dup.presets.count, 3)

        let nonBrush = LeafspanInkBrushPresetStore.saveCurrent(
            kind: .eraser,
            brushStyle: .ballpoint,
            swatchIndex: 0,
            widthTier: 0,
            into: defaults
        )
        XCTAssertFalse(nonBrush.wasDuplicate)
        XCTAssertNil(nonBrush.added)
        XCTAssertEqual(nonBrush.presets.count, 3)

        // Adding up to maxPresets (6) then rejecting 7th
        var list = defaults
        for idx in 3..<LeafspanInkBrushPreset.maxPresets {
            let res = LeafspanInkBrushPresetStore.saveCurrent(
                kind: .pen,
                brushStyle: .pencil,
                swatchIndex: idx,
                widthTier: 1,
                into: list,
                idProvider: { "custom-\(idx)" }
            )
            XCTAssertNotNil(res.added)
            XCTAssertFalse(res.reachedLimit)
            list = res.presets
        }
        XCTAssertEqual(list.count, LeafspanInkBrushPreset.maxPresets)

        let over = LeafspanInkBrushPresetStore.saveCurrent(
            kind: .pen,
            brushStyle: .watercolor,
            swatchIndex: 2,
            widthTier: 2,
            into: list
        )
        XCTAssertTrue(over.reachedLimit)
        XCTAssertNil(over.added)

        // Remove by id and clamp normalization
        let afterRemove = LeafspanInkBrushPresetStore.remove(id: "custom-4", from: list)
        XCTAssertEqual(afterRemove.count, 5)
        XCTAssertFalse(afterRemove.contains { $0.id == "custom-4" })

        let unclamped = [
            LeafspanInkBrushPreset(id: "u1", kind: .highlighter, brushStyle: .fountainPen, swatchIndex: 99, widthTier: -5),
            LeafspanInkBrushPreset(id: "u2", kind: .highlighter, brushStyle: .ballpoint, swatchIndex: 99, widthTier: -5),
        ]
        let normalized = LeafspanInkBrushPresetStore.normalize(unclamped)
        XCTAssertEqual(normalized.count, 1)
        XCTAssertEqual(normalized[0].brushStyle, .monoline)
        XCTAssertEqual(normalized[0].swatchIndex, 5)
        XCTAssertEqual(normalized[0].widthTier, 0)
    }

    func testPageDuplicateDeleteClearAndRestoreSynchronizeOCRAndSearchIndex() throws {
        let p1 = LeafspanInkPageID(rawValue: "page-1")
        let l1 = LeafspanInkLayerID(rawValue: "layer-1")
        let pageSize = LeafspanInkCanvasSize(width: 840, height: 1188)
        let p1Hash = LeafspanInkDocumentDescriptor.ocrPayloadFingerprint(for: Data([1, 2, 3]))
        var desc = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: p1, coordinateSpace: .init(canvasSize: pageSize))],
            layers: [LeafspanInkLayerDescriptor(id: l1, pageID: p1)],
            recognizedTextByPage: [p1.rawValue: "Fourier Transform Proof"],
            ocrSourceHashesByPage: [p1.rawValue: p1Hash]
        )

        // 1. Duplicating a page carries OCR text and hash to the new page ID.
        guard let dup = LeafspanDiagramMutator.duplicatePage(at: 0, in: &desc) else {
            return XCTFail("Expected duplicatePage to succeed")
        }
        let p2 = desc.pages[dup.insertIndex].id
        XCTAssertEqual(desc.recognizedTextByPage[p2.rawValue], "Fourier Transform Proof")
        XCTAssertEqual(desc.ocrSourceHashesByPage[p2.rawValue], p1Hash)
        XCTAssertTrue(desc.pageAwareSearchableText.contains("[Page 1] Fourier Transform Proof"))
        XCTAssertTrue(desc.pageAwareSearchableText.contains("[Page 2] Fourier Transform Proof"))
        XCTAssertFalse(desc.needsOCRUpdate(forPageID: p2.rawValue, payload: Data([1, 2, 3])))

        // 2. Deleting a page purges its OCR text and hash so deleted ink cannot match search.
        desc.recognizedTextByPage[p2.rawValue] = "DeletedSecretEquation"
        let removedLayers = LeafspanDiagramMutator.deletePage(at: 1, in: &desc)
        XCTAssertEqual(removedLayers.count, 1)
        XCTAssertNil(desc.recognizedTextByPage[p2.rawValue])
        XCTAssertNil(desc.ocrSourceHashesByPage[p2.rawValue])
        XCTAssertFalse(desc.pageAwareSearchableText.contains("DeletedSecretEquation"))
        XCTAssertFalse(desc.searchableText.contains("DeletedSecretEquation"))

        // 3. Clearing OCR returns snapshot and restores cleanly on undo.
        let snapshot = LeafspanDiagramMutator.clearPageOCR(forPageID: p1, in: &desc)
        XCTAssertEqual(snapshot.recognizedText, "Fourier Transform Proof")
        XCTAssertEqual(snapshot.ocrSourceHash, p1Hash)
        XCTAssertTrue(desc.recognizedTextByPage.isEmpty)
        XCTAssertTrue(desc.ocrSourceHashesByPage.isEmpty)
        XCTAssertFalse(desc.searchableText.contains("Fourier Transform Proof"))

        LeafspanDiagramMutator.restorePageOCR(snapshot, forPageID: p1, in: &desc)
        XCTAssertEqual(desc.recognizedTextByPage[p1.rawValue], "Fourier Transform Proof")
        XCTAssertEqual(desc.ocrSourceHashesByPage[p1.rawValue], p1Hash)

        // 4. Setting blank/whitespace OCR removes the key instead of persisting empty text.
        LeafspanDiagramMutator.setRecognizedText("  \n\t ", forPageKey: p1.rawValue, in: &desc)
        XCTAssertNil(desc.recognizedTextByPage[p1.rawValue])
    }
}
