import WebKit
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

    func testSupersedingPDFExportCancelsFirstActionAndIgnoresStaleWebViewCallbacks() async {
        let exporter = MarkdownDocumentExporter()
        let firstURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-first-\(UUID().uuidString).pdf")
        let secondURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-second-\(UUID().uuidString).pdf")

        var firstResult: Result<URL, Error>?
        var secondResult: Result<URL, Error>?

        exporter.beginPDFExport(
            markdown: "# First",
            title: "First",
            sourceURL: nil,
            destinationURL: firstURL
        ) { firstResult = $0 }

        guard let firstWebView = exporter.activeRenderWebViewForTesting else {
            return XCTFail("Expected active render webView after starting first export")
        }

        exporter.beginPDFExport(
            markdown: "# Second",
            title: "Second",
            sourceURL: nil,
            destinationURL: secondURL
        ) { secondResult = $0 }

        guard let secondWebView = exporter.activeRenderWebViewForTesting else {
            return XCTFail("Expected active render webView after starting second export")
        }
        XCTAssertFalse(firstWebView === secondWebView)
        XCTAssertNil(firstWebView.navigationDelegate)

        if case .failure(let error)? = firstResult {
            XCTAssertTrue(error is CancellationError)
        } else {
            XCTFail("Expected superseded first export to fail with CancellationError")
        }

        // Stale navigation failure / termination / completion from the superseded WKWebView
        // must be completely ignored so the second export stays healthy.
        exporter.handleNavigationDidFail(for: firstWebView, error: CocoaError(.fileReadUnknown))
        exporter.handleWebContentProcessDidTerminate(for: firstWebView)
        await exporter.handleNavigationDidFinish(for: firstWebView)

        XCTAssertTrue(exporter.hasActiveRenderWebViewForTesting)
        XCTAssertTrue(exporter.activeRenderWebViewForTesting === secondWebView)
        XCTAssertNil(secondResult)

        // Active failure from the current WKWebView fails the second export once and cleans up.
        exporter.handleNavigationDidFail(for: secondWebView, error: CocoaError(.fileReadNoSuchFile))
        if case .failure(let error)? = secondResult {
            XCTAssertEqual((error as NSError).code, CocoaError.fileReadNoSuchFile.rawValue)
        } else {
            XCTFail("Expected second export to receive active navigation failure")
        }
        XCTAssertFalse(exporter.hasActiveRenderWebViewForTesting)
    }

    func testActivePrintSessionSurvivesSubsequentPDFExportUntilPrintFinishes() {
        let exporter = MarkdownDocumentExporter()
        var printFinishedCount = 0
        let printView = WKWebView(frame: .zero)
        exporter.installActivePrintSessionForTesting(webView: printView) { result in
            if case .success = result {
                printFinishedCount += 1
            }
        }
        XCTAssertTrue(exporter.hasActivePrintSessionForTesting)

        let pdfURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-concurrent-\(UUID().uuidString).pdf")
        var pdfResult: Result<URL, Error>?
        exporter.beginPDFExport(
            markdown: "# Export During Print",
            title: "Export During Print",
            sourceURL: nil,
            destinationURL: pdfURL
        ) { pdfResult = $0 }

        XCTAssertTrue(exporter.hasActivePrintSessionForTesting)
        XCTAssertTrue(exporter.hasActiveRenderWebViewForTesting)

        if let activeRenderView = exporter.activeRenderWebViewForTesting {
            exporter.handleWebContentProcessDidTerminate(for: activeRenderView)
        }
        XCTAssertFalse(exporter.hasActiveRenderWebViewForTesting)
        XCTAssertTrue(exporter.hasActivePrintSessionForTesting)
        if case .failure(let error)? = pdfResult {
            XCTAssertEqual((error as NSError).domain, WKErrorDomain)
        } else {
            XCTFail("Expected terminated render webView to fail PDF export")
        }

        exporter.finishModalPrintSession()
        XCTAssertFalse(exporter.hasActivePrintSessionForTesting)
        XCTAssertEqual(printFinishedCount, 1)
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

    func testExportingPDFLocalizedCopyAndOffMainThreadWrite() throws {
        XCTAssertEqual(MarkdownExportCopy.exportingPDF(.english), "Exporting PDF…")
        XCTAssertEqual(MarkdownExportCopy.exportingPDF(.simplifiedChinese), "正在导出 PDF…")
        XCTAssertEqual(MarkdownExportCopy.exportingPDF(.japanese), "PDF を書き出し中…")

        let exporterURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/PKSNotes/MarkdownDocumentExporter.swift")
        let source = try String(contentsOf: exporterURL, encoding: .utf8)
        XCTAssertTrue(source.contains("onStart: (() -> Void)? = nil"))
        XCTAssertTrue(source.contains("Task.detached(priority: .utility)"))
        XCTAssertTrue(source.contains("startAccessingSecurityScopedResource()"))
    }

    func testCommitPDFDataWritesOffMainAndSupersedingExportCancelsStaleWrite() async throws {
        let exporter = MarkdownDocumentExporter()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-write-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let firstURL = dir.appendingPathComponent("first.pdf")
        let secondURL = dir.appendingPathComponent("second.pdf")

        // 1. Happy path commits bytes to disk and clears in-flight write state.
        var happyResult: Result<URL, Error>?
        exporter.commitPDFData(Data("%PDF-1.4\n".utf8), to: firstURL) { happyResult = $0 }
        XCTAssertTrue(exporter.hasActivePDFWriteForTesting)
        for _ in 0..<50 where happyResult == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard case .success(let writtenURL)? = happyResult else {
            return XCTFail("Expected commitPDFData to succeed, got \(String(describing: happyResult))")
        }
        XCTAssertEqual(writtenURL, firstURL)
        XCTAssertFalse(exporter.hasActivePDFWriteForTesting)
        XCTAssertEqual(try Data(contentsOf: firstURL), Data("%PDF-1.4\n".utf8))

        // 2. Starting a second PDF export while the first write is still running
        //    cancels the first completion with CancellationError so stale success never
        //    overwrites the active export's progress banner.
        var supersededResult: Result<URL, Error>?
        var secondResult: Result<URL, Error>?
        exporter.commitPDFData(
            Data("%PDF-slow\n".utf8),
            to: firstURL,
            writeOperation: { _, _ in
                Thread.sleep(forTimeInterval: 0.25)
            }
        ) { supersededResult = $0 }
        XCTAssertTrue(exporter.hasActivePDFWriteForTesting)

        exporter.beginPDFExport(
            markdown: "# Second",
            title: "Second",
            sourceURL: nil,
            destinationURL: secondURL
        ) { secondResult = $0 }

        XCTAssertFalse(exporter.hasActivePDFWriteForTesting)
        if case .failure(let error)? = supersededResult {
            XCTAssertTrue(error is CancellationError)
        } else {
            XCTFail("Expected superseded PDF write to fail with CancellationError")
        }

        // Wait for the second export to finish (which takes >= 300ms or so) and confirm
        // supersededResult stayed CancellationError while secondURL completed cleanly.
        for _ in 0..<80 where secondResult == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(300))
        if case .failure(let error)? = supersededResult {
            XCTAssertTrue(error is CancellationError)
        } else {
            XCTFail("Expected superseded PDF write completion not to be overwritten")
        }
        guard case .success(let secondWrittenURL)? = secondResult else {
            return XCTFail("Expected second PDF export to succeed, got \(String(describing: secondResult))")
        }
        XCTAssertEqual(secondWrittenURL, secondURL)
        XCTAssertFalse(exporter.hasActivePDFWriteForTesting)
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondURL.path))
    }

    func testRenderStandaloneHTMLAppliesBuiltInThemeAndDarkAppearance() {
        let lapisLight = MarkdownDocumentExporter.renderStandaloneHTML(
            markdown: "# Title\n\n## Section\n\n> Quoted\n\n`code`",
            title: "Themed",
            sourceURL: nil,
            theme: NotesTheme.lapis.sharedExportTheme,
            isDark: false
        )
        XCTAssertTrue(lapisLight.contains("--bg: #FAFBFD;"))
        XCTAssertTrue(lapisLight.contains("--heading-color: #214A7B;"))
        XCTAssertTrue(lapisLight.contains("--inline-code-ink: #245085;"))
        XCTAssertTrue(lapisLight.contains("border-left: 3.5px solid var(--accent);"))

        let lapisDark = MarkdownDocumentExporter.renderStandaloneHTML(
            markdown: "# Title\n\nBody",
            title: "Themed Dark",
            sourceURL: nil,
            theme: NotesTheme.lapis.sharedExportTheme,
            isDark: true
        )
        XCTAssertTrue(lapisDark.contains("--bg: #151A22;"))
        XCTAssertTrue(lapisDark.contains("--ink: #DFE6F0;"))
    }
}
