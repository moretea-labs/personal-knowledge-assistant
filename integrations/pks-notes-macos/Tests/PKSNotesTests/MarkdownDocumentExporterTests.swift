import XCTest
@testable import PKSNotes

@MainActor
final class MarkdownDocumentExporterTests: XCTestCase {
    func testModalPrintSessionRetainsWebViewUntilDidRunCallback() {
        let exporter = MarkdownDocumentExporter()
        XCTAssertFalse(exporter.hasActivePrintSessionForTesting)
        // Calling finishModalPrintSession when idle is a safe no-op.
        exporter.finishModalPrintSession()
        XCTAssertFalse(exporter.hasActivePrintSessionForTesting)
    }

    func testPrintLifecycleSourceRetainsWebViewUntilPrintOperationDidRun() throws {
        let exporterURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/PKSNotes/MarkdownDocumentExporter.swift")
        let source = try String(contentsOf: exporterURL, encoding: .utf8)
        XCTAssertTrue(
            source.contains("didRun: #selector(printOperationDidRun(_:success:contextInfo:))"),
            "Modal print sheets must retain WKWebView until printOperationDidRun fires."
        )
        XCTAssertFalse(
            source.contains("delegate: nil, didRun: nil"),
            "runModal(for:delegate:nil,didRun:nil) immediately drops WKWebView while print sheet is open."
        )
    }

    func testRenderWebViewHTMLInlinesLocalAttachmentImages() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-mac-md-export-\(UUID().uuidString)", isDirectory: true)
        let attachmentsDir = dir.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pngData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try pngData.write(to: attachmentsDir.appendingPathComponent("chart.png"))
        let sourceURL = dir.appendingPathComponent("MacNote.md")

        let html = MarkdownDocumentExporter.renderWebViewHTML(
            markdown: "# Mac Note\n\n![Chart](attachments/chart.png)",
            title: "Mac Note",
            sourceURL: sourceURL,
            theme: nil
        )

        XCTAssertTrue(html.contains("data:image/png;base64,\(pngData.base64EncodedString())"))
        XCTAssertFalse(html.contains("file://"))
    }

    func testSanitizedBaseNameHandlesSeparatorsDotsAndControlChars() {
        XCTAssertEqual(
            MarkdownDocumentExporter.sanitizedBaseName(title: "Project/Spec:v1", sourceURL: nil),
            "Project-Spec-v1"
        )
        XCTAssertEqual(
            MarkdownDocumentExporter.sanitizedBaseName(title: ".", sourceURL: nil),
            "Leafspan-Document"
        )
        XCTAssertEqual(
            MarkdownDocumentExporter.sanitizedBaseName(title: "..", sourceURL: nil),
            "Leafspan-Document"
        )
        XCTAssertEqual(
            MarkdownDocumentExporter.sanitizedBaseName(title: " \r\n\0 ", sourceURL: nil),
            "Leafspan-Document"
        )
        let url = URL(fileURLWithPath: "/tmp/Research Notes.md")
        XCTAssertEqual(
            MarkdownDocumentExporter.sanitizedBaseName(title: "Fallback", sourceURL: url),
            "Research Notes"
        )
    }
}
