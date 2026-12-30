import CoreGraphics
import LeafspanShared
import PDFKit
import PencilKit
import UIKit
import XCTest
@testable import Leafspan

final class LeafspanIPadPDFExportTests: XCTestCase {
    private func makeSyntheticPDF(pageCount: Int = 3, withAnnotationOnFirstPage: Bool = true) -> PDFDocument {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 300, height: 400)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else {
            fatalError("Failed to create synthetic PDF context")
        }
        for i in 1...pageCount {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(i == 1 ? UIColor.white.cgColor : UIColor.lightGray.cgColor)
            ctx.fill(mediaBox)
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let doc = PDFDocument(data: data as Data)!
        if withAnnotationOnFirstPage, let page = doc.page(at: 0) {
            let note = PDFAnnotation(
                bounds: CGRect(x: 20, y: 20, width: 120, height: 30),
                forType: .text,
                withProperties: nil
            )
            note.contents = "Export test note"
            note.color = .yellow
            page.addAnnotation(note)
        }
        return doc
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-export-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testParsePageRange() {
        XCTAssertEqual(IPadPDFExportService.parsePageRange("2", pageCount: 5), 2...2)
        XCTAssertEqual(IPadPDFExportService.parsePageRange(" 1 - 3 ", pageCount: 5), 1...3)
        XCTAssertNil(IPadPDFExportService.parsePageRange("3-1", pageCount: 5))
        XCTAssertNil(IPadPDFExportService.parsePageRange("0-2", pageCount: 5))
        XCTAssertNil(IPadPDFExportService.parsePageRange("1-6", pageCount: 5))
        XCTAssertNil(IPadPDFExportService.parsePageRange("abc", pageCount: 5))
        XCTAssertNil(IPadPDFExportService.parsePageRange("", pageCount: 5))
    }

    func testResolvePageIndices() throws {
        XCTAssertEqual(
            try IPadPDFExportService.resolvePageIndices(
                scope: .allPages, currentPage: 2, customRangeText: "", pageCount: 3
            ),
            [0, 1, 2]
        )
        XCTAssertEqual(
            try IPadPDFExportService.resolvePageIndices(
                scope: .currentPage, currentPage: 2, customRangeText: "", pageCount: 3
            ),
            [1]
        )
        XCTAssertEqual(
            try IPadPDFExportService.resolvePageIndices(
                scope: .currentPage, currentPage: 99, customRangeText: "", pageCount: 3
            ),
            [2]
        )
        XCTAssertEqual(
            try IPadPDFExportService.resolvePageIndices(
                scope: .customRange, currentPage: 1, customRangeText: "2-3", pageCount: 3
            ),
            [1, 2]
        )
        XCTAssertThrowsError(
            try IPadPDFExportService.resolvePageIndices(
                scope: .customRange, currentPage: 1, customRangeText: "2-9", pageCount: 3
            )
        ) { error in
            XCTAssertEqual(error as? IPadPDFExportError, .invalidPageRange)
        }
    }

    func testSanitizedFileName() {
        XCTAssertEqual(
            IPadPDFExportService.sanitizedFileName(baseName: "Lecture 1/Notes:A", mode: .flattened),
            "Lecture 1-Notes-A-flattened.pdf"
        )
        XCTAssertEqual(
            IPadPDFExportService.sanitizedFileName(baseName: "   ", mode: .editable),
            "Document-export.pdf"
        )
        XCTAssertEqual(
            IPadPDFExportService.sanitizedFileName(baseName: ".", mode: .flattened),
            "Document-flattened.pdf"
        )
        XCTAssertEqual(
            IPadPDFExportService.sanitizedFileName(baseName: "..", mode: .editable),
            "Document-export.pdf"
        )
        XCTAssertEqual(
            IPadPDFExportService.sanitizedFileName(baseName: "Line\nBreak\0Title", mode: .flattened),
            "Line BreakTitle-flattened.pdf"
        )
    }

    func testParseMultiSegmentPageIndices() throws {
        XCTAssertEqual(IPadPDFExportService.parsePageIndices("1-3, 5", pageCount: 6), [0, 1, 2, 4])
        XCTAssertEqual(IPadPDFExportService.parsePageIndices("5, 1–2, 2，4", pageCount: 6), [0, 1, 3, 4])
        XCTAssertNil(IPadPDFExportService.parsePageIndices("1,,3", pageCount: 6))
        XCTAssertNil(IPadPDFExportService.parsePageIndices("1-2,", pageCount: 6))
        XCTAssertNil(IPadPDFExportService.parsePageIndices("1, 9", pageCount: 6))
        XCTAssertNil(IPadPDFExportService.parsePageIndices("4-2, 1", pageCount: 6))

        XCTAssertEqual(
            try IPadPDFExportService.resolvePageIndices(
                scope: .customRange, currentPage: 1, customRangeText: "1, 3", pageCount: 3
            ),
            [0, 2]
        )
    }

    func testFlattenedExportNormalizesRotationAndMediaBoxOrigin() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let data = NSMutableData()
        var offsetBox = CGRect(x: 50, y: 100, width: 300, height: 400)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &offsetBox, nil)
        else {
            XCTFail("Failed to create offset PDF context")
            return
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(UIColor.blue.cgColor)
        ctx.fill(offsetBox)
        ctx.endPDFPage()
        ctx.closePDF()

        let doc = try XCTUnwrap(PDFDocument(data: data as Data))
        let page = try XCTUnwrap(doc.page(at: 0))
        page.rotation = 90

        let url = try IPadPDFExportService.exportPDF(
            document: doc,
            baseName: "Rotated",
            mode: .flattened,
            scope: .allPages,
            currentPage: 1,
            includeAnnotations: true,
            outputDirectory: dir
        )

        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let outPage = try XCTUnwrap(reopened.page(at: 0))
        let outBox = outPage.bounds(for: .mediaBox)
        XCTAssertEqual(outBox.origin.x, 0, accuracy: 0.5)
        XCTAssertEqual(outBox.origin.y, 0, accuracy: 0.5)
        XCTAssertEqual(outBox.width, 400, accuracy: 0.5)
        XCTAssertEqual(outBox.height, 300, accuracy: 0.5)
        XCTAssertEqual(outPage.rotation, 0)

        // Verify the rendered pixel near the center is blue, not blank white from origin offset
        let image = outPage.thumbnail(of: CGSize(width: 40, height: 30), for: .mediaBox)
        let cgImage = try XCTUnwrap(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let bitmap = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Failed to create pixel context")
            return
        }
        bitmap.draw(cgImage, in: CGRect(x: -20, y: -15, width: 40, height: 30))
        XCTAssertGreaterThan(pixel[2], 150, "Expected blue center pixel, got RGBA=\(pixel)")
    }

    func testFlattenedExportRemovesEditableAnnotationsAndRespectsScope() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let doc = makeSyntheticPDF(pageCount: 3, withAnnotationOnFirstPage: true)
        let initialCount = try XCTUnwrap(doc.page(at: 0)?.annotations.count)
        XCTAssertGreaterThanOrEqual(initialCount, 1)
        let url = try IPadPDFExportService.exportPDF(
            document: doc,
            baseName: "Study",
            mode: .flattened,
            scope: .customRange,
            currentPage: 1,
            customRangeText: "1-2",
            includeAnnotations: true,
            outputDirectory: dir
        )

        let reopened = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(reopened.pageCount, 2)
        XCTAssertTrue(reopened.page(at: 0)?.annotations.isEmpty ?? false)
        // Original document annotation must remain untouched (PDFKit pairs .text notes with a popup)
        XCTAssertEqual(doc.page(at: 0)?.annotations.count, initialCount)
        XCTAssertTrue(doc.page(at: 0)?.annotations.contains(where: { $0.contents == "Export test note" }) ?? false)
    }

    func testEditableExportPreservesOrStripsAnnotationsWithoutMutatingSource() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let doc = makeSyntheticPDF(pageCount: 3, withAnnotationOnFirstPage: true)
        let initialCount = try XCTUnwrap(doc.page(at: 0)?.annotations.count)
        XCTAssertGreaterThanOrEqual(initialCount, 1)

        let withAnnURL = try IPadPDFExportService.exportPDF(
            document: doc,
            baseName: "KeepAnn",
            mode: .editable,
            scope: .currentPage,
            currentPage: 1,
            includeAnnotations: true,
            outputDirectory: dir
        )
        let withAnn = try XCTUnwrap(PDFDocument(url: withAnnURL))
        XCTAssertEqual(withAnn.pageCount, 1)
        XCTAssertEqual(withAnn.page(at: 0)?.annotations.count, initialCount)
        XCTAssertTrue(withAnn.page(at: 0)?.annotations.contains(where: { $0.contents == "Export test note" }) ?? false)

        let strippedURL = try IPadPDFExportService.exportPDF(
            document: doc,
            baseName: "NoAnn",
            mode: .editable,
            scope: .allPages,
            currentPage: 1,
            includeAnnotations: false,
            outputDirectory: dir
        )
        let stripped = try XCTUnwrap(PDFDocument(url: strippedURL))
        XCTAssertEqual(stripped.pageCount, 3)
        XCTAssertTrue(stripped.page(at: 0)?.annotations.isEmpty ?? false)
        XCTAssertEqual(doc.page(at: 0)?.annotations.count, initialCount)
        XCTAssertTrue(doc.page(at: 0)?.annotations.contains(where: { $0.contents == "Export test note" }) ?? false)
    }

    func testHandwrittenNotebookPDFExportSupportsScopeAndPaperTemplates() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let ivory = IPadPDFExportService.HandwrittenPageColor(red: 0.985, green: 0.968, blue: 0.925)
        let darkPattern = IPadPDFExportService.HandwrittenPageColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 0.35)
        let pages: [IPadPDFExportService.HandwrittenPageInput] = [
            .init(
                size: CGSize(width: 600, height: 800),
                template: .lined,
                backgroundColor: ivory,
                patternColor: darkPattern,
                drawingPayload: Data(),
                nodes: [],
                connectors: []
            ),
            .init(
                size: CGSize(width: 800, height: 600),
                template: .dotGrid,
                backgroundColor: .init(red: 1, green: 1, blue: 1),
                patternColor: darkPattern,
                drawingPayload: Data(),
                nodes: [],
                connectors: []
            ),
            .init(
                size: CGSize(width: 600, height: 800),
                template: .cornell,
                backgroundColor: ivory,
                patternColor: darkPattern,
                drawingPayload: Data(),
                nodes: [],
                connectors: []
            )
        ]

        let rangeURL = try IPadPDFExportService.exportNotebookPDF(
            pages: pages,
            baseName: "Notebook/A:1",
            scope: .customRange,
            currentPage: 1,
            customRangeText: "1, 3",
            includePaperTemplate: true,
            outputDirectory: dir
        )
        XCTAssertEqual(rangeURL.lastPathComponent, "Notebook-A-1-flattened.pdf")
        let rangeDoc = try XCTUnwrap(PDFDocument(url: rangeURL))
        XCTAssertEqual(rangeDoc.pageCount, 2)
        XCTAssertEqual(rangeDoc.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 600, height: 800))

        let noPaperURL = try IPadPDFExportService.exportNotebookPDF(
            pages: pages,
            baseName: "NoPaper",
            scope: .currentPage,
            currentPage: 2,
            includePaperTemplate: false,
            outputDirectory: dir
        )
        let noPaperDoc = try XCTUnwrap(PDFDocument(url: noPaperURL))
        XCTAssertEqual(noPaperDoc.pageCount, 1)
        XCTAssertEqual(noPaperDoc.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 800, height: 600))

        let withPaperURL = try IPadPDFExportService.exportNotebookPDF(
            pages: pages,
            baseName: "WithPaper",
            scope: .currentPage,
            currentPage: 1,
            includePaperTemplate: true,
            outputDirectory: dir
        )
        let withPaperBytes = try Data(contentsOf: withPaperURL)
        let plainBytes = try Data(contentsOf: noPaperURL)
        XCTAssertNotEqual(withPaperBytes, plainBytes)

        XCTAssertThrowsError(
            try IPadPDFExportService.exportNotebookPDF(
                pages: pages,
                baseName: "Bad",
                scope: .customRange,
                currentPage: 1,
                customRangeText: "9",
                includePaperTemplate: true,
                outputDirectory: dir
            )
        ) { error in
            XCTAssertEqual(error as? IPadPDFExportError, .invalidPageRange)
        }
    }

    func testPDFPageMutationPolicyRespectsLockedAndSinglePageGuards() {
        XCTAssertFalse(IPadPDFPageMutationPolicy.canMutatePages(isLocked: true, pageCount: 5))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canMutatePages(isLocked: false, pageCount: 0))
        XCTAssertTrue(IPadPDFPageMutationPolicy.canMutatePages(isLocked: false, pageCount: 1))

        XCTAssertFalse(IPadPDFPageMutationPolicy.canDeletePage(isLocked: true, pageCount: 5))
        XCTAssertFalse(IPadPDFPageMutationPolicy.canDeletePage(isLocked: false, pageCount: 1))
        XCTAssertTrue(IPadPDFPageMutationPolicy.canDeletePage(isLocked: false, pageCount: 2))
    }

    func testUniqueExtractedURLSkipsEvictedCloudPlaceholders() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appendingPathComponent("Paper.pdf")
        try Data("pdf".utf8).write(to: sourceURL)
        try Data("icloud".utf8).write(to: dir.appendingPathComponent(".Paper-p1.pdf.icloud"))

        let candidate = LeafspanPDFPageOperations.uniqueExtractedURL(nextTo: sourceURL, pages: [1])
        XCTAssertEqual(candidate.lastPathComponent, "Paper-p1-2.pdf")
    }

    func testPDFPageRemappingPreservesViewedPageAcrossMoveAndDelete() {
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterMove(2, fromOneBasedPage: 1, toOneBasedPage: 2), 1)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterMove(2, fromOneBasedPage: 3, toOneBasedPage: 2), 3)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterDelete(3, deletedOneBasedPage: 1, remainingPageCount: 3), 2)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterDelete(4, deletedOneBasedPage: 4, remainingPageCount: 3), 3)
    }

    func testExportPDFReplacesAtomicallyAndLeavesNoStagingFiles() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let doc = makeSyntheticPDF(pageCount: 2)
        let existingURL = try IPadPDFExportService.exportPDF(
            document: doc,
            baseName: "AtomicDoc",
            mode: .editable,
            scope: .currentPage,
            currentPage: 1,
            outputDirectory: dir
        )
        let sentinel = Data("%PDF-old".utf8)
        try sentinel.write(to: existingURL)

        XCTAssertThrowsError(
            try IPadPDFExportService.exportPDF(
                document: doc,
                baseName: "AtomicDoc",
                mode: .editable,
                scope: .customRange,
                currentPage: 1,
                customRangeText: "99",
                outputDirectory: dir
            )
        )
        XCTAssertEqual(try Data(contentsOf: existingURL), sentinel)

        let replacedURL = try IPadPDFExportService.exportPDF(
            document: doc,
            baseName: "AtomicDoc",
            mode: .editable,
            scope: .allPages,
            currentPage: 1,
            outputDirectory: dir
        )
        XCTAssertEqual(replacedURL, existingURL)
        XCTAssertEqual(PDFDocument(url: replacedURL)?.pageCount, 2)
        let contents = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertFalse(contents.contains(where: { $0.hasPrefix(".leafspan-export-") }))
    }

    func testExportPDFThrowsOnMissingOrUncopyablePageWithoutPartialOutput() throws {
        final class MissingSecondPagePDFDocument: PDFDocument {
            private let backing: PDFDocument

            init(backing: PDFDocument) {
                self.backing = backing
                super.init()
            }

            override var pageCount: Int { 2 }

            override func page(at index: Int) -> PDFPage? {
                index == 0 ? backing.page(at: 0) : nil
            }
        }

        final class UncopyablePDFPage: PDFPage {
            override func copy(with zone: NSZone? = nil) -> Any {
                NSObject()
            }
        }

        final class UncopyablePagePDFDocument: PDFDocument {
            private let fakePage = UncopyablePDFPage()
            override var pageCount: Int { 1 }
            override func page(at index: Int) -> PDFPage? {
                index == 0 ? fakePage : nil
            }
        }

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let backing = makeSyntheticPDF(pageCount: 2)
        let missingPageDoc = MissingSecondPagePDFDocument(backing: backing)

        for mode in [IPadPDFExportMode.editable, IPadPDFExportMode.flattened] {
            XCTAssertThrowsError(
                try IPadPDFExportService.exportPDF(
                    document: missingPageDoc,
                    baseName: "MissingPage-\(mode.rawValue)",
                    mode: mode,
                    scope: .allPages,
                    currentPage: 1,
                    outputDirectory: dir
                )
            ) { error in
                XCTAssertEqual(error as? IPadPDFExportError, .invalidDocument)
            }
            let expectedURL = dir.appendingPathComponent(
                IPadPDFExportService.sanitizedFileName(baseName: "MissingPage-\(mode.rawValue)", mode: mode)
            )
            XCTAssertFalse(FileManager.default.fileExists(atPath: expectedURL.path))
        }

        let uncopyableDoc = UncopyablePagePDFDocument()
        for mode in [IPadPDFExportMode.editable, IPadPDFExportMode.flattened] {
            XCTAssertThrowsError(
                try IPadPDFExportService.exportPDF(
                    document: uncopyableDoc,
                    baseName: "Uncopyable-\(mode.rawValue)",
                    mode: mode,
                    scope: .allPages,
                    currentPage: 1,
                    includeAnnotations: false,
                    outputDirectory: dir
                )
            ) { error in
                XCTAssertEqual(error as? IPadPDFExportError, .invalidDocument)
            }
        }

        let contents = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertFalse(contents.contains(where: { $0.hasPrefix(".leafspan-export-") }))
    }

    func testExportNotebookPDFThrowsOnCorruptDrawingPayloadAndKeepsContextBalanced() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let pages: [IPadPDFExportService.HandwrittenPageInput] = [
            .init(
                size: CGSize(width: 400, height: 600),
                template: .blank,
                backgroundColor: .init(red: 1, green: 1, blue: 1),
                patternColor: .init(red: 0, green: 0, blue: 0),
                drawingPayload: Data("corrupt-ink-payload".utf8),
                nodes: [],
                connectors: []
            )
        ]

        XCTAssertThrowsError(
            try IPadPDFExportService.exportNotebookPDF(
                pages: pages,
                baseName: "CorruptNotebook",
                scope: .allPages,
                currentPage: 1,
                includePaperTemplate: true,
                outputDirectory: dir
            )
        ) { error in
            XCTAssertEqual(error as? IPadPDFExportError, .invalidDocument)
        }
        XCTAssertNil(UIGraphicsGetCurrentContext())
        let expectedURL = dir.appendingPathComponent("CorruptNotebook-flattened.pdf")
        XCTAssertFalse(FileManager.default.fileExists(atPath: expectedURL.path))
        let contents = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertFalse(contents.contains(where: { $0.hasPrefix(".leafspan-export-") }))
    }

    func testExportPDFRejectsEvictedCloudPlaceholderAtDestination() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let placeholder = dir.appendingPathComponent(".CloudPaper-export.pdf.icloud")
        try Data("evicted".utf8).write(to: placeholder)
        let doc = makeSyntheticPDF(pageCount: 1)

        XCTAssertThrowsError(
            try IPadPDFExportService.exportPDF(
                document: doc,
                baseName: "CloudPaper",
                mode: .editable,
                scope: .allPages,
                currentPage: 1,
                outputDirectory: dir
            )
        ) { error in
            XCTAssertEqual(error as? IPadPDFExportError, .cloudUnavailable)
        }
        let contents = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertFalse(contents.contains(where: { $0.hasPrefix(".leafspan-export-") }))
    }

    @MainActor
    func testExportSheetControllerSurfacesPrintFeedbackAndErrorsInSheet() async throws {
        let controller = IPadPDFExportSheetController()
        let fakeURL = URL(fileURLWithPath: "/tmp/test-export.pdf")
        var parentStatuses: [String] = []

        controller.runPrint(
            jobName: "Notes",
            isProtected: { false },
            onProtected: {},
            export: { fakeURL },
            presentPrint: { url, jobName, completion in
                XCTAssertEqual(url, fakeURL)
                XCTAssertEqual(jobName, "Notes")
                completion(true, nil)
                return true
            },
            onStatus: { parentStatuses.append($0) }
        )

        await waitUntil { !controller.isWorking && controller.statusMessage != nil }
        XCTAssertEqual(controller.statusMessage, String(localized: "Print job sent."))
        XCTAssertNil(controller.errorMessage)
        XCTAssertEqual(parentStatuses, [String(localized: "Print job sent.")])

        struct PrintError: LocalizedError {
            var errorDescription: String? { "Printer offline" }
        }
        controller.runPrint(
            jobName: "Notes",
            isProtected: { false },
            onProtected: {},
            export: { fakeURL },
            presentPrint: { _, _, completion in
                completion(false, PrintError())
                return true
            },
            onStatus: { parentStatuses.append($0) }
        )

        await waitUntil { !controller.isWorking && controller.errorMessage != nil }
        XCTAssertEqual(controller.errorMessage, "Printer offline")
        XCTAssertNil(controller.statusMessage)
        XCTAssertEqual(parentStatuses.last, "Printer offline")

        controller.runPrint(
            jobName: "Notes",
            isProtected: { false },
            onProtected: {},
            export: { fakeURL },
            presentPrint: { _, _, _ in false },
            onStatus: nil
        )

        await waitUntil { !controller.isWorking && controller.errorMessage != nil }
        XCTAssertEqual(controller.errorMessage, String(localized: "Printing is unavailable on this device."))
    }

    @MainActor
    func testExportSheetControllerCancelStopsInFlightWorkWithoutPresenting() async throws {
        let controller = IPadPDFExportSheetController()
        let fakeURL = URL(fileURLWithPath: "/tmp/cancelled-export.pdf")
        var didPresentPrint = false

        controller.runPrint(
            jobName: "Cancelled",
            isProtected: { false },
            onProtected: {},
            export: {
                try await Task.sleep(for: .milliseconds(250))
                return fakeURL
            },
            presentPrint: { _, _, _ in
                didPresentPrint = true
                return true
            }
        )

        XCTAssertTrue(controller.isWorking)
        controller.cancelActiveWork()
        XCTAssertFalse(controller.isWorking)
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertFalse(didPresentPrint)
        XCTAssertNil(controller.shareRequest)
        XCTAssertNil(controller.errorMessage)
        XCTAssertNil(controller.statusMessage)
    }

    @MainActor
    func testExportSheetControllerAbortsPresentationWhenNoteBecomesProtected() async throws {
        let controller = IPadPDFExportSheetController()
        let fakeURL = URL(fileURLWithPath: "/tmp/locked-export.pdf")
        var protectedTriggered = false

        controller.runShare(
            isProtected: { true },
            onProtected: { protectedTriggered = true },
            export: { fakeURL }
        )

        await waitUntil { !controller.isWorking && protectedTriggered }
        XCTAssertTrue(protectedTriggered)
        XCTAssertNil(controller.shareRequest)
        XCTAssertNil(controller.errorMessage)
    }

    @MainActor
    func testExportSheetControllerAbortsWhenProtectionEngagesMidExport() async throws {
        let controller = IPadPDFExportSheetController()
        let fakeURL = URL(fileURLWithPath: "/tmp/midflight-locked-export.pdf")
        var protectedNow = false
        var protectedTriggered = false
        var didPresentPrint = false

        controller.runShare(
            isProtected: { protectedNow },
            onProtected: { protectedTriggered = true },
            export: {
                protectedNow = true
                return fakeURL
            }
        )

        await waitUntil { !controller.isWorking && protectedTriggered }
        XCTAssertTrue(protectedTriggered)
        XCTAssertNil(controller.shareRequest)
        XCTAssertNil(controller.errorMessage)

        protectedNow = false
        protectedTriggered = false
        controller.runPrint(
            jobName: "LockedMidflight",
            isProtected: { protectedNow },
            onProtected: { protectedTriggered = true },
            export: {
                protectedNow = true
                return fakeURL
            },
            presentPrint: { _, _, _ in
                didPresentPrint = true
                return true
            }
        )

        await waitUntil { !controller.isWorking && protectedTriggered }
        XCTAssertTrue(protectedTriggered)
        XCTAssertFalse(didPresentPrint)
        XCTAssertNil(controller.errorMessage)
    }

    @MainActor
    func testHandwrittenExportLoaderFlushesPendingCoordinatorWritesAndRendersInk() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("PendingInk.leafnote", isDirectory: true).standardizedFileURL
        let store = LeafspanInkPackageStore(rootURL: noteURL)
        let page1ID = LeafspanInkPageID(rawValue: "page-1")
        let page2ID = LeafspanInkPageID(rawValue: "page-2")
        let layer1 = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-page-1"), pageID: page1ID)
        let layer2 = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-page-2"), pageID: page2ID)
        let canvasSize = LeafspanInkCanvasSize(width: 400, height: 400)
        let descriptor = LeafspanInkDocumentDescriptor(
            paperPreset: .a4,
            orientation: .portrait,
            paperTemplate: .blank,
            pages: [
                LeafspanInkPageDescriptor(id: page1ID, coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: canvasSize)),
                LeafspanInkPageDescriptor(id: page2ID, coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: canvasSize))
            ],
            layers: [layer1, layer2]
        )
        try await store.saveDocument(descriptor)
        try await store.savePayload(Data(), for: layer1)
        try await store.savePayload(Data(), for: layer2)

        let points = [
            PKStrokePoint(location: CGPoint(x: 40, y: 200), timeOffset: 0, size: CGSize(width: 24, height: 24), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
            PKStrokePoint(location: CGPoint(x: 360, y: 200), timeOffset: 0.1, size: CGSize(width: 24, height: 24), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        ]
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: path)
        let drawingData = PKDrawing(strokes: [stroke]).dataRepresentation()

        IPadInkPackageSaveCoordinator.shared.enqueueWrite(for: noteURL) { resolvedURL in
            try await Task.sleep(for: .milliseconds(80))
            try await LeafspanInkPackageStore(rootURL: resolvedURL).savePayload(drawingData, for: layer1)
        }

        var flushedURLs: [URL] = []
        let observer = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentFlushPendingEdits,
            object: nil,
            queue: .main
        ) { notification in
            if let target = notification.object as? URL {
                flushedURLs.append(target.standardizedFileURL)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let exportDir = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)

        let exportedURL = try await IPadHandwrittenPDFExportLoader.exportPDF(
            descriptor: descriptor,
            noteURL: noteURL,
            baseName: "PendingInk",
            scope: .allPages,
            currentPageIndex: 1,
            customRangeText: "",
            includePaperTemplate: false,
            currentDrawingPayload: Data(),
            backgroundColor: .init(red: 1, green: 1, blue: 1),
            patternColor: .init(red: 0, green: 0, blue: 0),
            store: store,
            outputDirectory: exportDir
        )

        XCTAssertEqual(flushedURLs, [noteURL])
        let pdf = try XCTUnwrap(PDFDocument(url: exportedURL))
        XCTAssertEqual(pdf.pageCount, 2)
        let firstPage = try XCTUnwrap(pdf.page(at: 0))
        let thumb = firstPage.thumbnail(of: CGSize(width: 40, height: 40), for: .mediaBox)
        let cgImage = try XCTUnwrap(thumb.cgImage)
        var pixel = [UInt8](repeating: 255, count: 4)
        guard let bitmap = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Failed to create pixel context")
            return
        }
        bitmap.draw(cgImage, in: CGRect(x: -20, y: -20, width: 40, height: 40))
        XCTAssertLessThan(pixel[0], 200, "Expected dark ink stroke rendered on page 1, got RGBA=\(pixel)")
    }

    @MainActor
    func testHandwrittenExportLoaderSurfacesCloudUnavailableWhenLayerEvicted() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("EvictedInk.leafnote", isDirectory: true).standardizedFileURL
        let store = LeafspanInkPackageStore(rootURL: noteURL)
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layer = LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-page-1"), pageID: pageID)
        let descriptor = LeafspanInkDocumentDescriptor(
            paperPreset: .a4,
            orientation: .portrait,
            paperTemplate: .blank,
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 400, height: 400)))],
            layers: [layer]
        )
        try await store.saveDocument(descriptor)
        let layersDir = noteURL.appendingPathComponent("layers", isDirectory: true)
        try FileManager.default.createDirectory(at: layersDir, withIntermediateDirectories: true)
        let encodedLayerName = Data(layer.id.rawValue.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        let placeholder = layersDir.appendingPathComponent(".\(encodedLayerName).ink.icloud")
        try Data("evicted".utf8).write(to: placeholder)

        do {
            _ = try await IPadHandwrittenPDFExportLoader.exportPDF(
                descriptor: descriptor,
                noteURL: noteURL,
                baseName: "EvictedInk",
                scope: .allPages,
                currentPageIndex: 0,
                customRangeText: "",
                includePaperTemplate: false,
                currentDrawingPayload: Data(),
                backgroundColor: .init(red: 1, green: 1, blue: 1),
                patternColor: .init(red: 0, green: 0, blue: 0),
                store: store,
                outputDirectory: dir
            )
            XCTFail("Expected cloudUnavailable error")
        } catch let error as IPadPDFExportError {
            XCTAssertEqual(error, .cloudUnavailable)
        }
    }

    @MainActor
    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @MainActor () -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while !condition() && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
