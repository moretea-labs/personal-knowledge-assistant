import CoreGraphics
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
}
