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
}
