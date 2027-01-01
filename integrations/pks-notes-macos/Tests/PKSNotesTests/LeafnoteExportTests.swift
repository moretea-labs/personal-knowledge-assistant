import LeafspanShared
import XCTest
@testable import PKSNotes

final class LeafnoteExportTests: XCTestCase {
    @MainActor
    func testLeafnoteCanvasExporterProducesValidPNGAndMultiPagePDF() {
        let page1 = LeafspanInkPageDescriptor(
            id: LeafspanInkPageID(rawValue: "page-1"),
            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 800, height: 600))
        )
        let page2 = LeafspanInkPageDescriptor(
            id: LeafspanInkPageID(rawValue: "page-2"),
            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 800, height: 600))
        )
        let nodeA = LeafspanCanvasNode(
            id: "a",
            pageID: page1.id,
            shape: .rectangle,
            title: "Start",
            x: 80,
            y: 120,
            width: 140,
            height: 64
        )
        let nodeB = LeafspanCanvasNode(
            id: "b",
            pageID: page1.id,
            shape: .diamond,
            title: "Decision",
            x: 320,
            y: 120,
            width: 160,
            height: 80
        )
        let conn = LeafspanCanvasConnector(
            id: "c1",
            pageID: page1.id,
            fromNodeID: "a",
            toNodeID: "b",
            style: .curved
        )

        let png = LeafnoteCanvasExporter.pngData(
            page: page1,
            inkImage: nil,
            nodes: [nodeA, nodeB],
            connectors: [conn]
        )
        XCTAssertNotNil(png)
        XCTAssertEqual(Array((png ?? Data()).prefix(4)), [0x89, 0x50, 0x4E, 0x47])

        let pdf = LeafnoteCanvasExporter.pdfData(pages: [
            (page1, nil, [nodeA, nodeB], [conn]),
            (page2, nil, [], []),
        ])
        XCTAssertNotNil(pdf)
        XCTAssertEqual(String(data: (pdf ?? Data()).prefix(5), encoding: .ascii), "%PDF-")
    }

    @MainActor
    func testCreateNewWhiteboardCreatesLeafnotePackageAndSelectsIt() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Mac-Whiteboard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let model = NotesModel()
        model.openWorkspace(base)

        let created = await model.createNewWhiteboard(named: "Architecture Flow", in: base)
        let whiteboardURL = try XCTUnwrap(created)
        XCTAssertEqual(whiteboardURL.pathExtension, "leafnote")
        XCTAssertTrue(FileManager.default.fileExists(atPath: whiteboardURL.path))
        XCTAssertEqual(model.previewLeafnote?.standardizedFileURL, whiteboardURL.standardizedFileURL)

        let rawLoaded = try await LeafspanInkPackageStore(rootURL: whiteboardURL).loadDocument()
        let loaded = try XCTUnwrap(rawLoaded)
        XCTAssertEqual(loaded.canvasMode, .infinite)
        XCTAssertEqual(loaded.paperPreset, .infinite)
        XCTAssertEqual(loaded.pages.count, 1)
        XCTAssertEqual(loaded.orientation, .landscape)
    }

    func testInfiniteViewportGeometryTransformZoomAndFit() {
        let pan = CGSize(width: 120, height: -40)
        let zoom: CGFloat = 1.5
        let world = CGPoint(x: 400, y: 260)
        let screen = LeafnoteInfiniteViewportGeometry.screenPoint(fromWorld: world, panOffset: pan, zoom: zoom)
        XCTAssertEqual(screen.x, 720, accuracy: 0.001)
        XCTAssertEqual(screen.y, 350, accuracy: 0.001)

        let roundTrip = LeafnoteInfiniteViewportGeometry.worldPoint(fromScreen: screen, panOffset: pan, zoom: zoom)
        XCTAssertEqual(roundTrip.x, world.x, accuracy: 0.001)
        XCTAssertEqual(roundTrip.y, world.y, accuracy: 0.001)

        let anchor = CGPoint(x: 500, y: 300)
        let worldBefore = LeafnoteInfiniteViewportGeometry.worldPoint(fromScreen: anchor, panOffset: pan, zoom: zoom)
        let nextZoom: CGFloat = 2.2
        let nextPan = LeafnoteInfiniteViewportGeometry.panOffsetPreservingAnchor(
            pan,
            from: zoom,
            to: nextZoom,
            screenAnchor: anchor
        )
        let worldAfter = LeafnoteInfiniteViewportGeometry.worldPoint(fromScreen: anchor, panOffset: nextPan, zoom: nextZoom)
        XCTAssertEqual(worldAfter.x, worldBefore.x, accuracy: 0.001)
        XCTAssertEqual(worldAfter.y, worldBefore.y, accuracy: 0.001)

        let emptyFit = LeafnoteInfiniteViewportGeometry.fittingViewport(
            nodes: [],
            defaultCenter: CGPoint(x: 2400, y: 1800),
            viewportSize: CGSize(width: 1000, height: 700)
        )
        XCTAssertEqual(emptyFit.zoom, 1.0, accuracy: 0.001)
        let emptyCenterOnScreen = LeafnoteInfiniteViewportGeometry.screenPoint(
            fromWorld: CGPoint(x: 2400, y: 1800),
            panOffset: emptyFit.panOffset,
            zoom: emptyFit.zoom
        )
        XCTAssertEqual(emptyCenterOnScreen.x, 500, accuracy: 0.001)
        XCTAssertEqual(emptyCenterOnScreen.y, 350, accuracy: 0.001)

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let n1 = LeafspanCanvasNode(id: "n1", pageID: pageID, shape: .rectangle, title: "A", x: 2000, y: 1600, width: 160, height: 60)
        let n2 = LeafspanCanvasNode(id: "n2", pageID: pageID, shape: .diamond, title: "B", x: 2600, y: 2000, width: 160, height: 96)
        let fit = LeafnoteInfiniteViewportGeometry.fittingViewport(
            nodes: [n1, n2],
            defaultCenter: CGPoint(x: 2400, y: 1800),
            viewportSize: CGSize(width: 1000, height: 700)
        )
        let midScreen = LeafnoteInfiniteViewportGeometry.screenPoint(
            fromWorld: CGPoint(x: 2300, y: 1809),
            panOffset: fit.panOffset,
            zoom: fit.zoom
        )
        XCTAssertEqual(midScreen.x, 500, accuracy: 1.0)
        XCTAssertEqual(midScreen.y, 350, accuracy: 1.0)
    }

    func testWholeDiagramThemePresetAndExtendedFlowchartShapes() {
        XCTAssertEqual(LeafspanCanvasNodeShape.allCases.count, 11)
        XCTAssertEqual(LeafspanRawTokens.HorizontalRhythm.headerBandHeight, NotesGeometry.secondaryToolbarHeight)
        XCTAssertEqual(LeafspanRawTokens.HorizontalRhythm.headerBandHeight, NotesGeometry.auxiliaryPanelHeaderHeight)

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        var descriptor = LeafspanInkDocumentDescriptor(
            canvasMode: .infinite,
            paperPreset: .infinite,
            orientation: .landscape,
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkPaperPreset.infinite.canvasSize(orientation: .landscape))
                )
            ],
            layers: []
        )
        let n1 = LeafspanDiagramMutator.addNode(to: &descriptor, pageID: pageID, shape: .database, title: "DB", x: 100, y: 100)
        let n2 = LeafspanDiagramMutator.addNode(to: &descriptor, pageID: pageID, shape: .parallelogram, title: "Input", x: 300, y: 100)
        _ = LeafspanDiagramMutator.connectNodes(in: &descriptor, pageID: pageID, from: n1.id, to: n2.id, style: .curved)

        LeafspanDiagramMutator.applyThemePreset(.modern, to: &descriptor, pageID: pageID)
        XCTAssertTrue(descriptor.nodes.allSatisfy { $0.fillStyle == .solid && $0.fontFamily == .sans && $0.roughness == 0.0 })
        XCTAssertTrue(descriptor.connectors.allSatisfy { $0.style == .straight && $0.fontFamily == .sans })

        LeafspanDiagramMutator.applyThemePreset(.colorful, to: &descriptor, pageID: pageID)
        XCTAssertEqual(descriptor.nodes.first(where: { $0.shape == .database })?.fillColorHex, "#EDE9FE")
        XCTAssertEqual(descriptor.nodes.first(where: { $0.shape == .parallelogram })?.fillColorHex, "#FCE7F3")
        XCTAssertTrue(descriptor.connectors.allSatisfy { $0.style == .curved })

        let mermaid = LeafspanDiagramExporter.mermaid(nodes: descriptor.nodes, connectors: descriptor.connectors)
        XCTAssertTrue(mermaid.contains("[(\"DB\")]"))
        XCTAssertTrue(mermaid.contains("[/\"Input\"/]"))
    }

    func testSnapGuideEngineSnapsWithinThresholdAndClampsResize() {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let anchor = LeafspanCanvasNode(id: "a", pageID: pageID, shape: .rectangle, title: "A", x: 500, y: 300, width: 164, height: 60)
        let other = LeafspanCanvasNode(id: "b", pageID: pageID, shape: .rectangle, title: "B", x: 800, y: 600, width: 164, height: 60)

        let snapped = LeafnoteSnapGuideEngine.snap(
            point: CGPoint(x: 504, y: 596),
            excluding: nil,
            against: [anchor, other]
        )
        XCTAssertEqual(snapped.snappedWorldPoint.x, 500, accuracy: 0.001)
        XCTAssertEqual(snapped.snappedWorldPoint.y, 600, accuracy: 0.001)
        XCTAssertEqual(snapped.verticalGuideX, 500)
        XCTAssertEqual(snapped.horizontalGuideY, 600)

        let selfExcluded = LeafnoteSnapGuideEngine.snap(
            point: CGPoint(x: 504, y: 303),
            excluding: "a",
            against: [anchor, other]
        )
        XCTAssertNil(selfExcluded.verticalGuideX)
        XCTAssertNil(selfExcluded.horizontalGuideY)

        let tiny = LeafnoteSnapGuideEngine.clampedNodeSize(CGSize(width: 20, height: 10))
        XCTAssertEqual(tiny.width, 96)
        XCTAssertEqual(tiny.height, 44)
        let huge = LeafnoteSnapGuideEngine.clampedNodeSize(CGSize(width: 2000, height: 1000))
        XCTAssertEqual(huge.width, 640)
        XCTAssertEqual(huge.height, 420)
    }

    func testFigmaWhiteboardShortcutResolverMappings() {
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "v", keyCode: 9, modifiers: []), .selectTool(.select))
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "h", keyCode: 4, modifiers: []), .selectTool(.pan))
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "a", keyCode: 0, modifiers: []), .selectTool(.connect))
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "l", keyCode: 37, modifiers: []), .selectTool(.connect))
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "r", keyCode: 15, modifiers: []), .addShape(.rectangle))
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "d", keyCode: 2, modifiers: []), .addShape(.diamond))
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "o", keyCode: 31, modifiers: []), .addShape(.rounded))
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "t", keyCode: 17, modifiers: []), .addShape(.text))
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "s", keyCode: 1, modifiers: []), .addShape(.sticky))
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "0", keyCode: 29, modifiers: [.shift]), .zoomReset100)
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "1", keyCode: 18, modifiers: [.shift]), .zoomToFit)
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "2", keyCode: 19, modifiers: [.shift]), .zoomToSelection)
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "+", keyCode: 24, modifiers: []), .zoomIn)
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "-", keyCode: 27, modifiers: []), .zoomOut)
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: nil, keyCode: 124, modifiers: []), .nudge(dx: 4, dy: 0))
        XCTAssertEqual(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: nil, keyCode: 126, modifiers: [.shift]), .nudge(dx: 0, dy: -16))
        // Command-modified keys must not hijack system shortcuts like Cmd+A / Cmd+S / Cmd+R
        XCTAssertNil(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "a", keyCode: 0, modifiers: [.command]))
        XCTAssertNil(LeafnoteCanvasShortcutResolver.resolve(charactersIgnoringModifiers: "s", keyCode: 1, modifiers: [.command]))

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let n1 = LeafspanCanvasNode(id: "n1", pageID: pageID, shape: .rectangle, title: "A", x: 100, y: 100, width: 120, height: 60)
        let n2 = LeafspanCanvasNode(id: "n2", pageID: pageID, shape: .database, title: "DB", x: 260, y: 120, width: 140, height: 80)
        let n3 = LeafspanCanvasNode(id: "n3", pageID: pageID, shape: .diamond, title: "Far", x: 900, y: 900, width: 150, height: 90)
        let hits = LeafnoteSnapGuideEngine.nodeIDsIntersecting(
            worldRect: CGRect(x: 50, y: 50, width: 250, height: 150),
            in: [n1, n2, n3]
        )
        XCTAssertEqual(hits, ["n1", "n2"])
    }

    func testAutoArrangeZeroOverlapAndObstacleAvoidingConnectorRouting() {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        var descriptor = LeafspanInkDocumentDescriptor(
            canvasMode: .infinite,
            paperPreset: .infinite,
            orientation: .landscape,
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkPaperPreset.infinite.canvasSize(orientation: .landscape))
                )
            ],
            layers: []
        )

        // Create a wide fan-out near x=50 (which previously caused per-node clamping overlaps!)
        // plus a skip-level DAG edge (root -> leaf) alongside (root -> mid -> leaf).
        let root = LeafspanDiagramMutator.addNode(to: &descriptor, pageID: pageID, shape: .rounded, title: "Root", x: 50, y: 50)
        var children: [LeafspanCanvasNode] = []
        for i in 0..<6 {
            let child = LeafspanDiagramMutator.addNode(to: &descriptor, pageID: pageID, shape: .rectangle, title: "Child \(i)", x: 40 + Double(i) * 10, y: 80)
            children.append(child)
            _ = LeafspanDiagramMutator.connectNodes(in: &descriptor, pageID: pageID, from: root.id, to: child.id, style: .straight)
        }
        let leaf = LeafspanDiagramMutator.addNode(to: &descriptor, pageID: pageID, shape: .database, title: "Leaf", x: 50, y: 120)
        _ = LeafspanDiagramMutator.connectNodes(in: &descriptor, pageID: pageID, from: children[2].id, to: leaf.id, style: .straight)
        _ = LeafspanDiagramMutator.connectNodes(in: &descriptor, pageID: pageID, from: root.id, to: leaf.id, style: .straight)

        let arranged = LeafspanDiagramLayoutEngine.autoArrangeVertically(
            in: &descriptor,
            pageID: pageID,
            canvasSize: CGSize(width: 4800, height: 3600),
            isInfinite: true
        )
        XCTAssertEqual(arranged, 8)

        // Pairwise zero-overlap invariant across all arranged nodes
        let rects: [CGRect] = descriptor.nodes.map {
            CGRect(x: $0.x - $0.width * 0.5, y: $0.y - $0.height * 0.5, width: $0.width, height: $0.height)
        }
        for i in 0..<rects.count {
            for j in (i + 1)..<rects.count {
                XCTAssertFalse(rects[i].intersects(rects[j]), "Arranged nodes \(i) and \(j) overlapped: \(rects[i]) vs \(rects[j])")
            }
        }

        // Longest-path layering puts `leaf` strictly below `children[2]`
        let placedMid = descriptor.nodes.first(where: { $0.id == children[2].id })!
        let placedLeaf = descriptor.nodes.first(where: { $0.id == leaf.id })!
        XCTAssertGreaterThan(placedLeaf.y, placedMid.y + 40)

        // Obstacle-avoiding connector routing: straight line from A(300,100) to C(300,400) blocked by B(300,250)
        let obstacleRect = CGRect(x: 300 - 82, y: 250 - 30, width: 164, height: 60)
        let route = LeafspanDiagramLayoutEngine.routeConnector(
            fromCenter: CGPoint(x: 300, y: 100),
            fromSize: CGSize(width: 164, height: 60),
            fromShape: .rectangle,
            toCenter: CGPoint(x: 300, y: 400),
            toSize: CGSize(width: 164, height: 60),
            toShape: .rectangle,
            obstacleRects: [obstacleRect],
            style: .straight
        )
        XCTAssertTrue(route.detoured)
        XCTAssertEqual(route.waypoints.count, 4)
        XCTAssertFalse(obstacleRect.contains(route.labelPoint))
        for idx in 0..<(route.waypoints.count - 1) {
            XCTAssertFalse(
                LeafspanDiagramLayoutEngine.segmentIntersectsRect(route.waypoints[idx], route.waypoints[idx + 1], rect: obstacleRect),
                "Detoured segment \(idx) should not intersect obstacle"
            )
        }

        // Global connector style switching
        LeafspanDiagramMutator.applyConnectorStyle(.elbow, to: &descriptor, pageID: pageID)
        XCTAssertTrue(descriptor.connectors.allSatisfy { $0.style == .elbow })
    }

    func testLeafnotePageOperationsAddDuplicateAndDeleteWithLayerCleanup() async throws {
        let pkgURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafnotePageOps-\(UUID().uuidString).leafnote", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pkgURL) }

        let store = LeafspanInkPackageStore(rootURL: pkgURL)
        let p1 = LeafspanInkPageID(rawValue: "page-1")
        let l1 = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-page-1"), pageID: p1)
        var descriptor = LeafspanInkDocumentDescriptor(
            canvasMode: .paged,
            paperPreset: .widescreen16x9,
            orientation: .landscape,
            pages: [
                LeafspanInkPageDescriptor(
                    id: p1,
                    coordinateSpace: LeafspanInkCoordinateSpace(
                        canvasSize: LeafspanInkPaperPreset.widescreen16x9.canvasSize(orientation: .landscape)
                    )
                )
            ],
            layers: [l1],
            nodes: [
                LeafspanCanvasNode(
                    id: "n1",
                    pageID: p1,
                    shape: .diamond,
                    title: "Decision",
                    x: 240,
                    y: 180,
                    width: 160,
                    height: 80,
                    fillStyle: .crossHatch,
                    fontFamily: .code
                ),
                LeafspanCanvasNode(
                    id: "n2",
                    pageID: p1,
                    shape: .rounded,
                    title: "Ship",
                    x: 520,
                    y: 180,
                    width: 140,
                    height: 56
                )
            ],
            connectors: [
                LeafspanCanvasConnector(
                    pageID: p1,
                    fromNodeID: "n1",
                    toNodeID: "n2",
                    label: "Yes",
                    style: .dashed,
                    fontFamily: .sans
                )
            ]
        )
        let inkBytes = Data("synthetic-ink-payload".utf8)
        try await store.saveDocument(descriptor)
        try await store.savePayload(inkBytes, for: l1)

        // 1. Add blank page
        let addedIndex = try await LeafnotePageOperations.addPage(to: &descriptor, store: store)
        XCTAssertEqual(addedIndex, 1)
        XCTAssertEqual(descriptor.pages.count, 2)

        // 2. Duplicate page 0 -> clones nodes, connectors, styles, and ink payload
        let dupIndex = try await LeafnotePageOperations.duplicatePage(at: 0, in: &descriptor, store: store)
        XCTAssertEqual(dupIndex, 1)
        XCTAssertEqual(descriptor.pages.count, 3)
        let dupPageID = descriptor.pages[1].id
        let dupLayer = try XCTUnwrap(descriptor.layers.first(where: { $0.pageID == dupPageID }))
        let copiedInk = try await store.loadPayload(for: dupLayer)
        XCTAssertEqual(copiedInk, inkBytes)
        let dupNodes = descriptor.nodes.filter { $0.pageID == dupPageID }
        let dupConns = descriptor.connectors.filter { $0.pageID == dupPageID }
        XCTAssertEqual(dupNodes.count, 2)
        XCTAssertEqual(dupConns.count, 1)
        XCTAssertEqual(dupConns.first?.label, "Yes")
        XCTAssertEqual(dupConns.first?.style, .dashed)
        XCTAssertEqual(dupNodes.first(where: { $0.title == "Decision" })?.fillStyle, .crossHatch)
        XCTAssertEqual(dupNodes.first(where: { $0.title == "Decision" })?.fontFamily, .code)

        // 3. Delete duplicated page -> cleans up orphaned layer payload and persists
        let nextIndex = try await LeafnotePageOperations.deletePage(at: 1, in: &descriptor, store: store)
        XCTAssertEqual(nextIndex, 1)
        XCTAssertEqual(descriptor.pages.count, 2)
        let deletedInk = try await store.loadPayload(for: dupLayer)
        XCTAssertNil(deletedInk)

        let rawReloaded = try await store.loadDocument()
        let reloaded = try XCTUnwrap(rawReloaded)
        XCTAssertEqual(reloaded.pages.count, 2)
        XCTAssertEqual(reloaded.nodes.count, 2)
    }

    @MainActor
    func testLeafnotePageFragmentParserAndKnowledgeLinkNavigation() async throws {
        XCTAssertEqual(NotesModel.leafnotePage(fromFragment: "page-2"), 2)
        XCTAssertEqual(NotesModel.leafnotePage(fromFragment: "page=3"), 3)
        XCTAssertEqual(NotesModel.leafnotePage(fromFragment: "p4"), 4)
        XCTAssertEqual(NotesModel.leafnotePage(fromFragment: "5"), 5)
        XCTAssertNil(NotesModel.leafnotePage(fromFragment: "page-0"))
        XCTAssertNil(NotesModel.leafnotePage(fromFragment: "heading-intro"))

        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Leafnote-Link-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let model = NotesModel()
        model.openWorkspace(base)

        let rawBoardURL = await model.createNewWhiteboard(named: "System Board", in: base)
        let boardURL = try XCTUnwrap(rawBoardURL)
        let noteURL = base.appendingPathComponent("Overview.md")
        try "# Overview\n\nSee [[System Board.leafnote#page-2]].\n"
            .write(to: noteURL, atomically: true, encoding: .utf8)
        model.openFile(noteURL)

        XCTAssertTrue(model.openKnowledgeLink("System Board.leafnote#page-2"))
        XCTAssertEqual(model.previewLeafnote?.standardizedFileURL, boardURL.standardizedFileURL)
        XCTAssertEqual(model.previewLeafnotePage, 2)
        let seq1 = model.previewLeafnoteNavigationSequence

        XCTAssertTrue(model.openKnowledgeLink("System Board.leafnote#page-3"))
        XCTAssertEqual(model.previewLeafnote?.standardizedFileURL, boardURL.standardizedFileURL)
        XCTAssertEqual(model.previewLeafnotePage, 3)
        XCTAssertGreaterThan(model.previewLeafnoteNavigationSequence, seq1)
    }

    @MainActor
    func testRenamingAndMovingOpenLeafnoteRebasesPreviewLeafnote() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Leafnote-Move-\(UUID().uuidString)", isDirectory: true)
        let folderA = base.appendingPathComponent("Drafts", isDirectory: true)
        let folderB = base.appendingPathComponent("Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let model = NotesModel()
        model.openWorkspace(base)

        let rawBoard = await model.createNewWhiteboard(named: "Initial Flow", in: folderA)
        let boardURL = try XCTUnwrap(rawBoard)
        XCTAssertEqual(model.previewLeafnote?.standardizedFileURL, boardURL.standardizedFileURL)

        let renamed = await model.renameItem(boardURL, to: "Final Flow")
        let renamedURL = try XCTUnwrap(renamed)
        XCTAssertEqual(renamedURL.lastPathComponent, "Final Flow.leafnote")
        XCTAssertEqual(model.previewLeafnote?.standardizedFileURL, renamedURL.standardizedFileURL)

        let moved = await model.moveItem(renamedURL, to: folderB)
        let movedURL = try XCTUnwrap(moved)
        XCTAssertEqual(movedURL.deletingLastPathComponent().standardizedFileURL, folderB.standardizedFileURL)
        XCTAssertEqual(model.previewLeafnote?.standardizedFileURL, movedURL.standardizedFileURL)
    }

    @MainActor
    func testNodeAppearanceTokensAndExtendedShapesExport() {
        let page = LeafspanInkPageDescriptor(
            id: LeafspanInkPageID(rawValue: "page-1"),
            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 1200, height: 800))
        )
        let nodes: [LeafspanCanvasNode] = [
            LeafspanCanvasNode(
                id: "db",
                pageID: page.id,
                shape: .database,
                title: "Postgres",
                x: 160,
                y: 160,
                width: 150,
                height: 90,
                fillColorHex: "#E3F2FD",
                strokeColorHex: "#1565C0",
                fillStyle: .hachure,
                roughness: 0.0
            ),
            LeafspanCanvasNode(
                id: "sub",
                pageID: page.id,
                shape: .subprocess,
                title: "Worker",
                x: 400,
                y: 160,
                width: 160,
                height: 80,
                fillStyle: .crossHatch,
                roughness: 1.0
            ),
            LeafspanCanvasNode(
                id: "doc",
                pageID: page.id,
                shape: .document,
                title: "Spec",
                x: 640,
                y: 160,
                width: 140,
                height: 80,
                fillStyle: .solid,
                roughness: 1.0
            ),
            LeafspanCanvasNode(
                id: "txt",
                pageID: page.id,
                shape: .text,
                title: "Caption",
                x: 860,
                y: 160,
                width: 120,
                height: 48
            ),
        ]

        let liveNormal = LeafnoteCanvasNodeAppearance.live(
            node: nodes[0],
            zoomScale: 1.5,
            isSelected: false,
            isSource: false,
            isDropTarget: false,
            isHovered: false
        )
        XCTAssertEqual(liveNormal.zoomScale, 1.5, accuracy: 0.001)
        XCTAssertEqual(liveNormal.lineWidth, 1.45, accuracy: 0.001)
        XCTAssertFalse(liveNormal.isSelected)

        let liveSelected = LeafnoteCanvasNodeAppearance.live(
            node: nodes[0],
            zoomScale: 1.0,
            isSelected: true,
            isSource: false,
            isDropTarget: false,
            isHovered: false
        )
        XCTAssertEqual(liveSelected.lineWidth, 2.1, accuracy: 0.001)
        XCTAssertTrue(liveSelected.isSelected)

        let exportStyle = LeafnoteCanvasNodeAppearance.export(node: nodes[1])
        XCTAssertEqual(exportStyle.zoomScale, 1.0, accuracy: 0.001)
        XCTAssertFalse(exportStyle.isSelected)

        let png = LeafnoteCanvasExporter.pngData(
            page: page,
            inkImage: nil,
            nodes: nodes,
            connectors: [
                LeafspanCanvasConnector(id: "c1", pageID: page.id, fromNodeID: "db", toNodeID: "sub", style: .straight),
                LeafspanCanvasConnector(id: "c2", pageID: page.id, fromNodeID: "sub", toNodeID: "doc", style: .dashed),
            ]
        )
        XCTAssertNotNil(png)
        XCTAssertGreaterThan(png?.count ?? 0, 500)
        XCTAssertEqual(Array((png ?? Data()).prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    @MainActor
    func testDiagramExportFeedbackCopyAndReentrancyGuard() {
        XCTAssertEqual(LeafspanDiagramCopy.exporting(.english), "Exporting…")
        XCTAssertEqual(LeafspanDiagramCopy.exporting(.simplifiedChinese), "正在导出…")
        XCTAssertEqual(LeafspanDiagramCopy.exporting(.japanese), "書き出し中…")
        XCTAssertEqual(LeafspanDiagramCopy.exported(.english, filename: "diagram.png"), "Exported diagram.png")
        XCTAssertEqual(LeafspanDiagramCopy.exported(.simplifiedChinese, filename: "diagram.png"), "已导出 diagram.png")
        XCTAssertEqual(LeafspanDiagramCopy.exported(.japanese, filename: "diagram.png"), "diagram.png を書き出しました")
        XCTAssertEqual(LeafspanDiagramCopy.copiedImage(.english), "Copied image")

        let controller = LeafspanRichWebBlockController()
        XCTAssertFalse(controller.isExporting)
        XCTAssertNil(controller.statusMessage)
        controller.isExporting = true
        controller.exportPNG()
        controller.exportPDF()
        controller.exportSVG()
        controller.copyRenderedImage()
        XCTAssertTrue(controller.isExporting)
        XCTAssertNil(controller.errorMessage)
        controller.isExporting = false
        controller.flashStatus(LeafspanDiagramCopy.copiedImage(.english))
        XCTAssertEqual(controller.statusMessage, "Copied image")
    }

    @MainActor
    func testLeafnoteCanvasExporterRendersConnectorLabelsInPNGAndPDF() {
        let page = LeafspanInkPageDescriptor(
            id: LeafspanInkPageID(rawValue: "label-page"),
            coordinateSpace: LeafspanInkCoordinateSpace(
                canvasSize: LeafspanInkCanvasSize(width: 800, height: 600)
            )
        )
        let nodes = [
            LeafspanCanvasNode(id: "start", pageID: page.id, shape: .diamond, title: "Valid?", x: 200, y: 260, width: 150, height: 80),
            LeafspanCanvasNode(id: "end", pageID: page.id, shape: .rectangle, title: "Approve", x: 560, y: 260, width: 150, height: 70),
        ]
        let unlabeled = [
            LeafspanCanvasConnector(id: "edge-1", pageID: page.id, fromNodeID: "start", toNodeID: "end", label: nil, style: .straight)
        ]
        let labeled = [
            LeafspanCanvasConnector(id: "edge-1", pageID: page.id, fromNodeID: "start", toNodeID: "end", label: "Yes", style: .straight)
        ]
        let pngUnlabeled = LeafnoteCanvasExporter.pngData(page: page, inkImage: nil, nodes: nodes, connectors: unlabeled)
        let pngLabeled = LeafnoteCanvasExporter.pngData(page: page, inkImage: nil, nodes: nodes, connectors: labeled)
        XCTAssertNotNil(pngUnlabeled)
        XCTAssertNotNil(pngLabeled)
        XCTAssertNotEqual(pngUnlabeled, pngLabeled, "Connector label pill must change rendered PNG output")

        let pdfLabeled = LeafnoteCanvasExporter.pdfData(pages: [(page: page, inkImage: nil, nodes: nodes, connectors: labeled)])
        XCTAssertNotNil(pdfLabeled)
        XCTAssertEqual(String(data: (pdfLabeled ?? Data()).prefix(4), encoding: .ascii), "%PDF")
    }

    @MainActor
    func testLeafnoteCanvasExporterTightCropsInfiniteCanvasWithInkAndNodes() {
        let page = LeafspanInkPageDescriptor(
            id: LeafspanInkPageID(rawValue: "infinite-page"),
            coordinateSpace: LeafspanInkCoordinateSpace(
                canvasSize: LeafspanInkCanvasSize(width: 3600, height: 3600)
            )
        )
        // Create a 360x360 transparent NSImage (1:10 scale to 3600x3600 canvas) with a small opaque stroke at (180..200, 120..140)
        // which maps to roughly (1800..2000, 1200..1400) in canvas coordinates.
        let inkSize = NSSize(width: 360, height: 360)
        let inkImage = NSImage(size: inkSize)
        inkImage.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: inkSize).fill()
        NSColor.black.setFill()
        // In NSImage lockFocus (bottom-left origin), y=220..240 is top-down y=120..140.
        NSRect(x: 180, y: 220, width: 20, height: 20).fill()
        inkImage.unlockFocus()

        let node = LeafspanCanvasNode(id: "n1", pageID: page.id, shape: .rectangle, title: "Step", x: 1500, y: 1200, width: 160, height: 70)
        let combinedBounds = LeafnoteCanvasExporter.exportBounds(page: page, inkImage: inkImage, nodes: [node])
        XCTAssertLessThan(combinedBounds.width, 1000, "Infinite canvas with ink + node must still tight-crop instead of exporting full 3600px width")
        XCTAssertLessThan(combinedBounds.height, 800, "Infinite canvas with ink + node must still tight-crop instead of exporting full 3600px height")
        XCTAssertLessThanOrEqual(combinedBounds.minX, 1420)
        XCTAssertGreaterThanOrEqual(combinedBounds.maxX, 1980)

        let inkOnlyBounds = LeafnoteCanvasExporter.exportBounds(page: page, inkImage: inkImage, nodes: [])
        XCTAssertLessThan(inkOnlyBounds.width, 600, "Infinite canvas with ink-only strokes must tight-crop around ink")
        XCTAssertLessThan(inkOnlyBounds.height, 600)

        let png = LeafnoteCanvasExporter.pngData(page: page, inkImage: inkImage, nodes: [node], connectors: [])
        XCTAssertNotNil(png)
        XCTAssertEqual(Array((png ?? Data()).prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }
}
