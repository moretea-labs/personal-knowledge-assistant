import LeafspanShared
import PDFKit
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadMindMapExportTests: XCTestCase {
    private func makeSnapshot(
        markdown: String = "# Study Plan\n- Topic A\n  - Subtopic 1\n- Topic B\n",
        title: String = "Study: Plan/v1",
        collapseFirstChild: Bool = false
    ) -> IPadMindMapExportSnapshot {
        let session = IPadMindMapSession(dragSessionID: "export-test")
        let nodes = LeafspanMindMapProjection.nodes(in: markdown)
        session.applyProjection(
            nodes,
            markdown: markdown,
            requestedSelectionID: nil,
            clearSelectionRequest: {}
        )
        if collapseFirstChild, let child = nodes.dropFirst().first {
            session.toggleCollapse(child.id)
        }
        return IPadMindMapExportSnapshot(
            markdown: markdown,
            title: title,
            nodes: session.nodes,
            layout: session.layout,
            presentationsByID: session.presentationsByID,
            collapsed: session.collapsed
        )
    }

    func testExportOPMLProducesValidRoundTrippableFileAndSanitizesTitle() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPadMMExportOPML-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let snapshot = makeSnapshot()
        let url = try await IPadMindMapExportService.export(
            format: .opml,
            snapshot: snapshot,
            theme: IPadActiveTheme.from(preset: .paper),
            directory: tempDir
        )

        XCTAssertEqual(url.lastPathComponent, "Study- Plan-v1.opml")
        let data = try Data(contentsOf: url)
        let xml = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(xml.contains("<title>Study: Plan/v1</title>"))
        let reimported = try LeafspanOPMLMindMapImport.markdown(from: data)
        XCTAssertEqual(reimported, snapshot.markdown)
    }

    func testSanitizedBaseNameGuardsDotSegmentsAndControlCharacters() {
        XCTAssertEqual(IPadMindMapExportService.sanitizedBaseName(title: "."), "Mind Map")
        XCTAssertEqual(IPadMindMapExportService.sanitizedBaseName(title: ".."), "Mind Map")
        XCTAssertEqual(IPadMindMapExportService.sanitizedBaseName(title: " \r\n\0 "), "Mind Map")
        XCTAssertEqual(IPadMindMapExportService.sanitizedBaseName(title: "Q1:\nRoadmap/v2"), "Q1- Roadmap-v2")
    }

    func testExportPNGAndPDFProduceValidNonEmptyFiles() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPadMMExportRender-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let snapshot = makeSnapshot(collapseFirstChild: true)
        let theme = IPadActiveTheme.from(preset: .midnight)

        let pngURL = try await IPadMindMapExportService.export(
            format: .png,
            snapshot: snapshot,
            theme: theme,
            directory: tempDir
        )
        XCTAssertEqual(pngURL.pathExtension, "png")
        let pngData = try Data(contentsOf: pngURL)
        let image = try XCTUnwrap(UIImage(data: pngData))
        XCTAssertGreaterThan(image.size.width, 100)
        XCTAssertGreaterThan(image.size.height, 100)

        let pdfURL = try await IPadMindMapExportService.export(
            format: .pdf,
            snapshot: snapshot,
            theme: theme,
            directory: tempDir
        )
        XCTAssertEqual(pdfURL.pathExtension, "pdf")
        let pdfData = try Data(contentsOf: pdfURL)
        let pdfDoc = try XCTUnwrap(PDFDocument(data: pdfData))
        XCTAssertEqual(pdfDoc.pageCount, 1)
    }

    func testExportRejectsEmptyMapAndOversizedPNG() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPadMMExportErr-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let emptySnapshot = IPadMindMapExportSnapshot(
            markdown: "Just prose",
            title: "Empty",
            nodes: [],
            layout: LeafspanMindMapLayoutGeometry(placements: [], size: CGSize(width: 400, height: 300)),
            presentationsByID: [:],
            collapsed: []
        )

        for format in IPadMindMapExportFormat.allCases {
            do {
                _ = try await IPadMindMapExportService.export(
                    format: format,
                    snapshot: emptySnapshot,
                    theme: IPadActiveTheme.from(preset: .paper),
                    directory: tempDir
                )
                XCTFail("Expected emptyMap error for \(format)")
            } catch let error as IPadMindMapExportError {
                XCTAssertEqual(error, .emptyMap)
            }
        }

        let valid = makeSnapshot()
        let oversized = IPadMindMapExportSnapshot(
            markdown: valid.markdown,
            title: valid.title,
            nodes: valid.nodes,
            layout: LeafspanMindMapLayoutGeometry(
                placements: valid.layout.placements,
                size: CGSize(width: 10_000, height: 10_000)
            ),
            presentationsByID: valid.presentationsByID,
            collapsed: []
        )
        do {
            _ = try await IPadMindMapExportService.export(
                format: .png,
                snapshot: oversized,
                theme: IPadActiveTheme.from(preset: .paper),
                directory: tempDir
            )
            XCTFail("Expected imageTooLarge error")
        } catch let error as IPadMindMapExportError {
            XCTAssertEqual(error, .imageTooLarge)
        }
    }
}
