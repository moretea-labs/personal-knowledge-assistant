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
        XCTAssertEqual(loaded.pages.count, 1)
        XCTAssertEqual(loaded.orientation, .landscape)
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
}
