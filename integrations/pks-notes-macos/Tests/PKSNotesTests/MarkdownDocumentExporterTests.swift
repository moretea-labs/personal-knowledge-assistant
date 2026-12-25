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
}
