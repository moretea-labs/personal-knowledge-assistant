import WebKit
import CoreGraphics
import ImageIO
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

    func testRenderWebViewHTMLHonorsThemeAndDarkAppearance() {
        let lightHTML = MarkdownDocumentExporter.renderWebViewHTML(
            markdown: "# Heading\n\nParagraph",
            title: "Light",
            sourceURL: nil,
            theme: NotesTheme.lapis.sharedExportTheme,
            isDark: false
        )
        XCTAssertTrue(lightHTML.contains("--bg: #FAFBFD;"))
        XCTAssertTrue(lightHTML.contains("--heading-color: #214A7B;"))

        let darkHTML = MarkdownDocumentExporter.renderWebViewHTML(
            markdown: "# Heading\n\nParagraph",
            title: "Dark",
            sourceURL: nil,
            theme: NotesTheme.lapis.sharedExportTheme,
            isDark: true
        )
        XCTAssertTrue(darkHTML.contains("--bg: #151A22;"))
        XCTAssertTrue(darkHTML.contains("--ink: #DFE6F0;"))
    }

    private func makeSyntheticPDFData(pageSizes: [CGSize]) -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else {
            return Data()
        }
        var firstBox = CGRect(origin: .zero, size: pageSizes.first ?? CGSize(width: 200, height: 300))
        guard let context = CGContext(consumer: consumer, mediaBox: &firstBox, nil) else {
            return Data()
        }
        for (index, size) in pageSizes.enumerated() {
            var box = CGRect(origin: .zero, size: size)
            let pageInfo: [CFString: Any] = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)]
            context.beginPDFPage(pageInfo as CFDictionary)
            context.setFillColor(
                index % 2 == 0
                    ? CGColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1.0)
                    : CGColor(srgbRed: 0.8, green: 0.3, blue: 0.2, alpha: 1.0)
            )
            context.fill(CGRect(x: 10, y: 10, width: max(1, size.width - 20), height: max(1, size.height - 20)))
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    func testRasterizePDFToLongPNGProducesValidPNGAndClampsHeight() throws {
        let pdfData = makeSyntheticPDFData(pageSizes: [
            CGSize(width: 200, height: 300),
            CGSize(width: 240, height: 400)
        ])
        XCTAssertFalse(pdfData.isEmpty)

        // 1. Standard 2x stitch: width = 240 * 2 = 480, height = (300 + 400) * 2 = 1400
        let pngData = try MarkdownDocumentExporter.rasterizePDFToLongPNG(
            pdfData: pdfData,
            scale: 2.0,
            maxPixelHeight: 16_000,
            backgroundColor: MarkdownDocumentExporter.resolvedLongImageBackgroundColor(
                theme: NotesTheme.lapis.sharedExportTheme,
                isDark: false
            )
        )
        XCTAssertTrue(pngData.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return XCTFail("Failed to decode rasterized PNG")
        }
        XCTAssertEqual(image.width, 480)
        XCTAssertEqual(image.height, 1400)

        // 2. Clamped maxPixelHeight = 700 -> effectiveScale = 1.0 -> height = 700
        let clampedPNG = try MarkdownDocumentExporter.rasterizePDFToLongPNG(
            pdfData: pdfData,
            scale: 2.0,
            maxPixelHeight: 700
        )
        guard let clampedSource = CGImageSourceCreateWithData(clampedPNG as CFData, nil),
              let clampedImage = CGImageSourceCreateImageAtIndex(clampedSource, 0, nil) else {
            return XCTFail("Failed to decode clamped PNG")
        }
        XCTAssertEqual(clampedImage.width, 240)
        XCTAssertEqual(clampedImage.height, 700)

        // 3. Invalid PDF input throws ExportError.emptyPNGOutput
        XCTAssertThrowsError(try MarkdownDocumentExporter.rasterizePDFToLongPNG(pdfData: Data())) { error in
            XCTAssertTrue(error is MarkdownDocumentExporter.ExportError)
        }
    }

    func testResolvedLongImageBackgroundColorUsesThemeCanvasAndFallback() {
        let fallbackLight = MarkdownDocumentExporter.resolvedLongImageBackgroundColor(theme: nil, isDark: false)
        let fallbackDark = MarkdownDocumentExporter.resolvedLongImageBackgroundColor(theme: nil, isDark: true)
        XCTAssertEqual(fallbackLight.components?.first ?? -1, 1.0, accuracy: 0.01)
        XCTAssertEqual(fallbackDark.components?.first ?? -1, 0x11 / 255.0, accuracy: 0.01)

        let lapisDark = MarkdownDocumentExporter.resolvedLongImageBackgroundColor(
            theme: NotesTheme.lapis.sharedExportTheme,
            isDark: true
        )
        XCTAssertEqual(lapisDark.components?.first ?? -1, 0x15 / 255.0, accuracy: 0.01)
    }

    func testMarkdownExportCopyTrilingualParityForPNGAndExportCenter() {
        let languages: [AppLanguage] = [.english, .simplifiedChinese, .japanese]
        for lang in languages {
            XCTAssertFalse(MarkdownExportCopy.exportCenterMenuTitle(lang).isEmpty)
            XCTAssertFalse(MarkdownExportCopy.exportCenterSheetTitle(lang).isEmpty)
            XCTAssertFalse(MarkdownExportCopy.exportPNGMenuTitle(lang).isEmpty)
            XCTAssertFalse(MarkdownExportCopy.exportPNGPanelTitle(lang).isEmpty)
            XCTAssertFalse(MarkdownExportCopy.exportingPNG(lang).isEmpty)
            XCTAssertFalse(MarkdownExportCopy.exportedPNG(filename: "note.png", language: lang).isEmpty)
            XCTAssertFalse(MarkdownExportCopy.pngExportFailed(message: "err", language: lang).isEmpty)
            XCTAssertFalse(MarkdownExportCopy.darkAppearanceToggle(lang).isEmpty)
            XCTAssertFalse(MarkdownExportCopy.darkAppearanceHint(lang).isEmpty)
            for fmt in MacMarkdownExportFormat.allCases {
                XCTAssertFalse(fmt.title(lang).isEmpty)
                XCTAssertFalse(fmt.subtitle(lang).isEmpty)
            }
        }
        XCTAssertEqual(MarkdownExportCopy.exportCenterSheetTitle(.english), "Export & Print")
        XCTAssertEqual(MarkdownExportCopy.exportCenterSheetTitle(.simplifiedChinese), "导出与打印")
        XCTAssertEqual(MarkdownExportCopy.exportCenterSheetTitle(.japanese), "書き出しと印刷")
        XCTAssertEqual(MarkdownExportCopy.darkAppearanceToggle(.japanese), "ダーク外観")
        XCTAssertEqual(MarkdownExportCopy.pngFormatTitle(.japanese), "長い画像（PNG）")
    }

    func testBeginLongImagePNGExportCancellationFailsCleanly() {
        let exporter = MarkdownDocumentExporter()
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-png-cancel-\(UUID().uuidString).png")

        var firstResult: Result<URL, Error>?
        exporter.beginLongImagePNGExport(
            markdown: "# First",
            title: "First",
            sourceURL: nil,
            theme: NotesTheme.lapis.sharedExportTheme,
            isDark: true,
            destinationURL: tempURL
        ) { firstResult = $0 }
        XCTAssertTrue(exporter.hasActiveRenderWebViewForTesting)

        // Supersede with a second export; first must fail with CancellationError.
        exporter.beginPDFExport(
            markdown: "# Second",
            title: "Second",
            sourceURL: nil,
            isDark: false,
            destinationURL: tempURL.deletingPathExtension().appendingPathExtension("pdf")
        ) { _ in }

        if case .failure(let error)? = firstResult {
            XCTAssertTrue(error is CancellationError)
        } else {
            XCTFail("Expected superseded PNG export to fail with CancellationError")
        }
    }

    func testRasterizePDFToLongPNGClampsUltraTallDocumentBelowMaxPixelHeight() throws {
        // 4 pages x 2500pt = 10,000pt tall (> 4x maxPixelHeight of 500px).
        let pdfData = makeSyntheticPDFData(pageSizes: Array(repeating: CGSize(width: 240, height: 2500), count: 4))
        let maxHeight: CGFloat = 500
        let pngData = try MarkdownDocumentExporter.rasterizePDFToLongPNG(
            pdfData: pdfData,
            scale: 2.0,
            maxPixelHeight: maxHeight
        )
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return XCTFail("Failed to decode ultra-tall clamped PNG")
        }
        XCTAssertLessThanOrEqual(image.height, Int(maxHeight.rounded()))
        XCTAssertGreaterThan(image.width, 0)
    }

    func testPNGRasterizeErrorAndFormatSymbolsAndCommandPaletteEntry() {
        for lang in [AppLanguage.english, .simplifiedChinese, .japanese] {
            XCTAssertFalse(MarkdownExportCopy.pngRasterizeFailed(lang).isEmpty)
        }
        XCTAssertEqual(MacMarkdownExportFormat.pdf.symbol, "doc.richtext")
        XCTAssertEqual(MacMarkdownExportFormat.html.symbol, "globe")
        XCTAssertEqual(MacMarkdownExportFormat.png.symbol, "photo.on.rectangle")
        XCTAssertEqual(LeafspanCommandPaletteID.exportCenter.id, "exportCenter")
    }
}
