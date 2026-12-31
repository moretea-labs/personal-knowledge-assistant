import Foundation
import LeafspanShared
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadMarkdownExportTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-md-export-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testSanitizedBaseNameReplacesPathSeparatorsAndHandlesEmpty() {
        XCTAssertEqual(
            IPadMarkdownExportService.sanitizedBaseName(title: "Project/Spec:v1", sourceURL: nil),
            "Project-Spec-v1"
        )
        XCTAssertEqual(
            IPadMarkdownExportService.sanitizedBaseName(title: "   ", sourceURL: nil),
            "Leafspan-Document"
        )
        XCTAssertEqual(
            IPadMarkdownExportService.sanitizedBaseName(title: ".", sourceURL: nil),
            "Leafspan-Document"
        )
        XCTAssertEqual(
            IPadMarkdownExportService.sanitizedBaseName(title: "..", sourceURL: nil),
            "Leafspan-Document"
        )
        XCTAssertEqual(
            IPadMarkdownExportService.sanitizedBaseName(title: "Plan\r\nNotes\0", sourceURL: nil),
            "Plan  Notes"
        )
        let url = URL(fileURLWithPath: "/tmp/Research Notes.md")
        XCTAssertEqual(
            IPadMarkdownExportService.sanitizedBaseName(title: "Fallback", sourceURL: url),
            "Research Notes"
        )
    }

    func testRenderStandaloneHTMLIncludesContentAndEscapesTitle() {
        let html = IPadMarkdownExportService.renderStandaloneHTML(
            markdown: "# Hello Leafspan\n\n- [x] Export parity\n\n| A | B |\n| --- | --- |\n| 1 | 2 |",
            title: "Note <1>",
            sourceURL: URL(fileURLWithPath: "/tmp/note.md"),
            theme: nil,
            isDark: false
        )
        XCTAssertTrue(html.contains("<title>Note &lt;1&gt;</title>"))
        XCTAssertTrue(html.contains("Hello Leafspan"))
        XCTAssertTrue(html.contains("Export parity"))
        XCTAssertTrue(html.contains("<table>"))
        XCTAssertTrue(html.contains("data-leafspan-inline-ready") || html.contains("<!doctype html>"))
    }

    func testExportHTMLWritesUTF8FileToRequestedDirectory() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appendingPathComponent("Quarterly Review.md")
        let outputURL = try IPadMarkdownExportService.exportHTML(
            markdown: "## Summary\n\nShipped **Markdown** export.",
            title: "Quarterly Review",
            sourceURL: sourceURL,
            theme: nil,
            isDark: true,
            outputDirectory: dir
        )

        XCTAssertEqual(outputURL.lastPathComponent, "Quarterly Review.html")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))
        let content = try String(contentsOf: outputURL, encoding: .utf8)
        XCTAssertTrue(content.contains("Summary"))
        XCTAssertTrue(content.contains("<strong>Markdown</strong>"))
        XCTAssertTrue(content.contains("#111318"))
    }

    func testExportFormatsIncludePDFHTMLAndPNG() {
        XCTAssertEqual(IPadMarkdownExportFormat.allCases, [.pdf, .html, .png])
        XCTAssertEqual(IPadMarkdownExportFormat.png.title, "PNG")
        XCTAssertFalse(IPadMarkdownExportFormat.png.subtitle.isEmpty)
        XCTAssertFalse(IPadMarkdownExportFormat.png.shareActionTitle.isEmpty)
    }

    func testRasterizePDFToLongPNGStitchesMultiPagePDF() throws {
        let pageBounds = CGRect(x: 0, y: 0, width: 200, height: 300)
        let pdfRenderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        let pdfData = pdfRenderer.pdfData { ctx in
            ctx.beginPage()
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 20, y: 20, width: 160, height: 100))
            ctx.beginPage()
            UIColor.systemGreen.setFill()
            ctx.fill(CGRect(x: 20, y: 20, width: 160, height: 100))
        }

        let pngData = try IPadMarkdownExportService.rasterizePDFToLongPNG(
            pdfData: pdfData,
            scale: 2.0,
            maxPixelHeight: 4_000,
            backgroundColor: .white
        )

        XCTAssertEqual(Array(pngData.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let image = try XCTUnwrap(UIImage(data: pngData))
        let cgImage = try XCTUnwrap(image.cgImage)
        XCTAssertEqual(cgImage.width, 400)
        XCTAssertEqual(cgImage.height, 1200)
    }

    func testRasterizePDFToLongPNGClampsScaleToMaxPixelHeight() throws {
        let pageBounds = CGRect(x: 0, y: 0, width: 200, height: 1000)
        let pdfRenderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        let pdfData = pdfRenderer.pdfData { ctx in
            ctx.beginPage()
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 10, y: 10, width: 180, height: 980))
        }

        let pngData = try IPadMarkdownExportService.rasterizePDFToLongPNG(
            pdfData: pdfData,
            scale: 2.0,
            maxPixelHeight: 500,
            backgroundColor: .white
        )

        let image = try XCTUnwrap(UIImage(data: pngData))
        let cgImage = try XCTUnwrap(image.cgImage)
        XCTAssertLessThanOrEqual(cgImage.height, 500)
        XCTAssertGreaterThan(cgImage.height, 0)
    }

    func testRasterizePDFToLongPNGRejectsEmptyOrInvalidData() {
        XCTAssertThrowsError(
            try IPadMarkdownExportService.rasterizePDFToLongPNG(pdfData: Data())
        ) { error in
            XCTAssertEqual(error as? IPadMarkdownExportError, .emptyPNGOutput)
        }
        XCTAssertThrowsError(
            try IPadMarkdownExportService.rasterizePDFToLongPNG(pdfData: Data("not-a-pdf".utf8))
        ) { error in
            XCTAssertEqual(error as? IPadMarkdownExportError, .emptyPNGOutput)
        }
    }

    func testRasterizePDFToLongPNGSanitizesNonFiniteScaleAndMaxHeight() throws {
        let pageBounds = CGRect(x: 0, y: 0, width: 120, height: 180)
        let pdfRenderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        let pdfData = pdfRenderer.pdfData { ctx in
            ctx.beginPage()
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 10, y: 10, width: 100, height: 160))
        }

        let pngData = try IPadMarkdownExportService.rasterizePDFToLongPNG(
            pdfData: pdfData,
            scale: .nan,
            maxPixelHeight: -10,
            backgroundColor: .white
        )

        let image = try XCTUnwrap(UIImage(data: pngData))
        let cgImage = try XCTUnwrap(image.cgImage)
        XCTAssertEqual(cgImage.width, 240)
        XCTAssertEqual(cgImage.height, 360)
    }

    func testRasterizePDFToLongPNGHandlesNonZeroMediaBoxOrigin() throws {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 50, y: 80, width: 100, height: 120)
        guard let consumer = CGDataConsumer(data: data),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return XCTFail("Failed to create PDF context")
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(UIColor.systemPurple.cgColor)
        ctx.fill(CGRect(x: 50, y: 80, width: 100, height: 120))
        ctx.endPDFPage()
        ctx.closePDF()

        let pngData = try IPadMarkdownExportService.rasterizePDFToLongPNG(
            pdfData: data as Data,
            scale: 1.0,
            maxPixelHeight: 1_000,
            backgroundColor: .white
        )

        let image = try XCTUnwrap(UIImage(data: pngData))
        let cgImage = try XCTUnwrap(image.cgImage)
        XCTAssertEqual(cgImage.width, 100)
        XCTAssertEqual(cgImage.height, 120)
    }

    func testExportHTMLAtomicallyReplacesExistingOutputWithoutPreDeleting() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-md-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let firstURL = try IPadMarkdownExportService.exportHTML(
            markdown: "# First",
            title: "AtomicNote",
            sourceURL: nil,
            outputDirectory: dir
        )
        let secondURL = try IPadMarkdownExportService.exportHTML(
            markdown: "# Second",
            title: "AtomicNote",
            sourceURL: nil,
            outputDirectory: dir
        )
        XCTAssertEqual(firstURL, secondURL)
        let html = try String(contentsOf: secondURL, encoding: .utf8)
        XCTAssertTrue(html.contains("Second"))
        XCTAssertFalse(html.contains("First"))
    }

    func testExportHTMLInlinesLocalAttachmentImageAsDataURI() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let attachmentsDir = dir.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        let pngData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try pngData.write(to: attachmentsDir.appendingPathComponent("sketch.png"))

        let sourceURL = dir.appendingPathComponent("Illustrated Note.md")
        let outputURL = try IPadMarkdownExportService.exportHTML(
            markdown: "# Visual Note\n\n![Sketch](attachments/sketch.png)",
            title: "Illustrated Note",
            sourceURL: sourceURL,
            theme: nil,
            isDark: false,
            outputDirectory: dir
        )

        let html = try String(contentsOf: outputURL, encoding: .utf8)
        XCTAssertTrue(html.contains("data:image/png;base64,\(pngData.base64EncodedString())"))
        XCTAssertFalse(html.contains("file://"))
    }

    func testLoadFreshMarkdownForExportFlushesPendingEditsBeforeReading() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("DraftNote.md").standardizedFileURL
        try Data("# Stale Disk Copy".utf8).write(to: noteURL)
        let doc = LeafspanDocument(url: noteURL, kind: .markdown, modifiedAt: Date())

        let observer = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentFlushPendingEdits,
            object: nil,
            queue: .main
        ) { notification in
            let targetPath = (notification.object as? URL)?.standardizedFileURL.path
            guard targetPath == noteURL.path else {
                return
            }
            MainActor.assumeIsolated {
                let snapshot = LeafspanMarkdownDocumentState(
                    fileURL: noteURL,
                    draft: "# Latest Live Draft\n\nUnsaved edits flushed.",
                    diskModifiedAt: nil,
                    textEncoding: .utf8,
                    lineEnding: .lf
                )
                IPadMarkdownSaveCoordinator.shared.enqueueSave(snapshot, for: noteURL)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let exportedMarkdown = try await IPadMarkdownExportService.loadFreshMarkdownForExport(document: doc)
        XCTAssertEqual(exportedMarkdown, "# Latest Live Draft\n\nUnsaved edits flushed.")
    }

    func testReadExportableMarkdownRejectsSymlinkAndEvictedCloudPlaceholder() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let targetURL = dir.appendingPathComponent("RealNote.md")
        try Data("# Real".utf8).write(to: targetURL)
        let symlinkURL = dir.appendingPathComponent("LinkNote.md")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: targetURL)

        XCTAssertThrowsError(try IPadMarkdownExportService.readExportableMarkdown(at: symlinkURL)) { error in
            XCTAssertEqual(error as? IPadMarkdownExportError, .unreadableDocument)
        }

        let evictedURL = dir.appendingPathComponent("CloudNote.md")
        var downloadTriggeredCount = 0
        XCTAssertThrowsError(
            try IPadMarkdownExportService.readExportableMarkdown(
                at: evictedURL,
                isEvicted: { $0.standardizedFileURL == evictedURL.standardizedFileURL },
                triggerDownload: { url in
                    XCTAssertEqual(url.standardizedFileURL, evictedURL.standardizedFileURL)
                    downloadTriggeredCount += 1
                }
            )
        ) { error in
            XCTAssertEqual(error as? IPadMarkdownExportError, .cloudUnavailable)
        }
        XCTAssertEqual(downloadTriggeredCount, 1)
    }

    func testExportControllerCancelsShareWhenNoteBecomesProtectedMidExport() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let controller = IPadPDFExportSheetController()
        var isProtected = false
        var protectedTriggered = false

        controller.runShare(
            isProtected: { isProtected },
            onProtected: { protectedTriggered = true },
            export: {
                isProtected = true
                return dir.appendingPathComponent("Exported.pdf")
            }
        )

        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(protectedTriggered)
        XCTAssertNil(controller.shareRequest)
        XCTAssertFalse(controller.isWorking)
    }

    func testRenderWebViewHTMLInlinesLocalAttachmentImagesForPDFAndPNGExport() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let attachmentsDir = dir.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        let pngData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try pngData.write(to: attachmentsDir.appendingPathComponent("sketch.png"))

        let sourceURL = dir.appendingPathComponent("Illustrated Note.md")
        let html = IPadMarkdownExportService.renderWebViewHTML(
            markdown: "# Visual Note\n\n![Sketch](attachments/sketch.png)",
            title: "Illustrated Note",
            sourceURL: sourceURL,
            theme: nil,
            isDark: false
        )

        XCTAssertTrue(html.contains("data:image/png;base64,\(pngData.base64EncodedString())"))
        XCTAssertFalse(html.contains("file://"))
    }

    func testExportDestinationURLUsesDedicatedSubdirectoryAndRejectsSymlink() throws {
        let defaultURL = try IPadMarkdownExportService.exportDestinationURL(
            title: "Subdir\nCheck",
            sourceURL: nil,
            pathExtension: "html"
        )
        XCTAssertEqual(defaultURL.deletingLastPathComponent().lastPathComponent, "LeafspanMarkdownExports")
        XCTAssertEqual(defaultURL.pathExtension, "html")
        XCTAssertFalse(defaultURL.lastPathComponent.contains("\n"))

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("real.html")
        try Data("secret".utf8).write(to: target)
        let link = dir.appendingPathComponent("LinkedNote.html")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertThrowsError(
            try IPadMarkdownExportService.exportHTML(
                markdown: "# Should Fail",
                title: "LinkedNote",
                sourceURL: nil,
                outputDirectory: dir
            )
        ) { error in
            XCTAssertEqual(error as? IPadMarkdownExportError, .writeFailed)
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "secret")
    }

    func testExportControllerBlocksBeforeInvokingExportWhenAlreadyProtected() {
        let controller = IPadPDFExportSheetController()
        var protectedTriggered = false
        var exportInvoked = false

        controller.runShare(
            isProtected: { true },
            onProtected: { protectedTriggered = true },
            export: {
                exportInvoked = true
                return URL(fileURLWithPath: "/tmp/ShouldNotRun.pdf")
            }
        )

        XCTAssertTrue(protectedTriggered)
        XCTAssertFalse(exportInvoked)
        XCTAssertNil(controller.shareRequest)
        XCTAssertNil(controller.errorMessage)
        XCTAssertFalse(controller.isWorking)
    }

    func testExportControllerSuppressesErrorAndCallsOnProtectedWhenLockedMidFlight() async throws {
        let controller = IPadPDFExportSheetController()
        var isProtected = false
        var protectedTriggered = false

        controller.runShare(
            isProtected: { isProtected },
            onProtected: { protectedTriggered = true },
            export: {
                isProtected = true
                throw IPadMarkdownExportError.unreadableDocument
            }
        )

        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(protectedTriggered)
        XCTAssertNil(controller.errorMessage)
        XCTAssertNil(controller.shareRequest)
        XCTAssertFalse(controller.isWorking)
    }

    func testHandwrittenExportLoaderAbortsBeforeFlushWhenCanExportIsFalse() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("Locked.leafnote", isDirectory: true)
        let store = LeafspanInkPackageStore(rootURL: noteURL)
        let descriptor = LeafspanInkDocumentDescriptor(
            paperPreset: .a4,
            orientation: .portrait,
            paperTemplate: .blank,
            pages: [
                LeafspanInkPageDescriptor(
                    id: LeafspanInkPageID(rawValue: "page-1"),
                    coordinateSpace: LeafspanInkCoordinateSpace(
                        canvasSize: LeafspanInkCanvasSize(width: 400, height: 400)
                    )
                )
            ],
            layers: []
        )
        var flushCalled = false

        do {
            _ = try await IPadHandwrittenPDFExportLoader.exportPDF(
                descriptor: descriptor,
                noteURL: noteURL,
                baseName: "Locked",
                scope: .allPages,
                currentPageIndex: 0,
                customRangeText: "1",
                includePaperTemplate: false,
                currentDrawingPayload: Data(),
                backgroundColor: .init(red: 1, green: 1, blue: 1, alpha: 1),
                patternColor: .init(red: 0, green: 0, blue: 0, alpha: 0.1),
                store: store,
                outputDirectory: dir,
                canExport: { false },
                flushPendingEdits: { _ in flushCalled = true }
            )
            XCTFail("Expected CancellationError when canExport is false")
        } catch is CancellationError {
            XCTAssertFalse(flushCalled)
        }
    }

    func testAllBuiltInPresetsExportValidV3SharedExportThemes() {
        for preset in IPadThemePreset.allCases {
            let active = IPadActiveTheme.from(preset: preset)
            let exported = active.sharedExportTheme(fontStyle: .sans, readingScale: .comfortable)
            XCTAssertEqual(exported.formatVersion, LeafspanCommunityTheme.latestFormatVersion, "preset=\(preset.rawValue)")
            XCTAssertNil(exported.validationError(), "preset=\(preset.rawValue) failed: \(exported.validationError() ?? "")")
        }

        let lapis = IPadActiveTheme.from(preset: .lapis).sharedExportTheme(fontStyle: .serif, readingScale: .large)
        XCTAssertEqual(lapis.typography.fontDesign, "serif")
        XCTAssertEqual(lapis.typography.bodySize, 19.0)
        XCTAssertEqual(lapis.blocks.heading2RuleStyle, "accentBar")
        XCTAssertEqual(lapis.blocks.headingColor?.light, "#214A7B")
        XCTAssertEqual(lapis.colors.link.light, "#2B5C99")

        let newsprint = IPadActiveTheme.from(preset: .newsprint).sharedExportTheme(fontStyle: .sans, readingScale: .small)
        XCTAssertEqual(newsprint.typography.bodySize, 14.0)
        XCTAssertEqual(newsprint.typography.codePadding, 18.0, accuracy: 0.001)
        XCTAssertEqual(newsprint.typography.codeCorner, 6.0, accuracy: 0.001)
        XCTAssertEqual(newsprint.blocks.heading1RuleStyle, "underlined")
        XCTAssertEqual(newsprint.blocks.heading2RuleStyle, "underlined")
        XCTAssertEqual(newsprint.blocks.quoteRuleWidth, 2.0, accuracy: 0.001)
        XCTAssertEqual(newsprint.blocks.quoteOpacity, 0.84, accuracy: 0.001)
        XCTAssertEqual(newsprint.blocks.codeBlockScale, 0.86, accuracy: 0.001)
        XCTAssertTrue(newsprint.blocks.quoteItalic)
    }

    func testRenderStandaloneHTMLAppliesBuiltInPresetV3TokensAndLongImageBackgroundColor() {
        let newsprintExport = IPadActiveTheme.from(preset: .newsprint).sharedExportTheme()
        let lightHTML = IPadMarkdownExportService.renderStandaloneHTML(
            markdown: "# Issue\n\n## Section\n\n> Editorial quote\n\n[Link](https://example.com)",
            title: "Issue",
            sourceURL: nil,
            theme: newsprintExport,
            isDark: false
        )
        XCTAssertTrue(lightHTML.contains("--bg: #F4F0E6;"))
        XCTAssertTrue(lightHTML.contains("--heading-color: #221E1A;"))
        XCTAssertTrue(lightHTML.contains("font-style: italic;"))
        XCTAssertTrue(lightHTML.contains("border-bottom: 1px solid var(--heading-rule);"))

        let lightBg = IPadMarkdownExportService.resolvedLongImageBackgroundColor(theme: newsprintExport, isDark: false)
        let darkBg = IPadMarkdownExportService.resolvedLongImageBackgroundColor(theme: newsprintExport, isDark: true)
        XCTAssertEqual(lightBg, IPadThemePreset.hexColor("#F4F0E6"))
        XCTAssertEqual(darkBg, IPadThemePreset.hexColor("#1D1B18"))

        let fallbackLight = IPadMarkdownExportService.resolvedLongImageBackgroundColor(theme: nil, isDark: false)
        XCTAssertEqual(fallbackLight, .white)
    }

    func testAppearanceStoreSharedExportThemeAndStarterExportReflectActiveSelection() throws {
        let suiteName = "leafspan.export.parity.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = IPadAppearanceStore(
            userDefaults: defaults,
            communityStore: LeafspanCommunityThemeStore(directoryURL: dir),
            loadInstalledAsync: false
        )
        store.selectPreset(.lapis)
        let presetExport = store.sharedExportTheme
        XCTAssertEqual(presetExport.id, "export-lapis")
        XCTAssertEqual(presetExport.blocks.heading2RuleStyle, "accentBar")

        let starterURL = try store.exportStarterThemeTempURL()
        defer { try? FileManager.default.removeItem(at: starterURL) }
        let starterData = try Data(contentsOf: starterURL)
        let decodedStarter = try LeafspanCommunityThemeStore.decode(starterData)
        XCTAssertEqual(decodedStarter.id, "starter-lapis")
        XCTAssertEqual(decodedStarter.blocks.heading2RuleStyle, "accentBar")
        XCTAssertNil(decodedStarter.validationError())
    }
}
