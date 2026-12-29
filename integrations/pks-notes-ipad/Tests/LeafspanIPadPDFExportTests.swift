import CoreGraphics
import LeafspanShared
import PDFKit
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
