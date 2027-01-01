import CoreGraphics
import Foundation
import LeafspanShared
import PDFKit
import XCTest
@testable import PKSNotes

final class MacPDFDocumentExporterTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-mac-pdf-export-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func makeSampleDocument(pageCount: Int = 3, withAnnotationOnFirstPage: Bool = true) throws -> PDFDocument {
        let url = tempDir.appendingPathComponent("sample-\(UUID().uuidString).pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 300, height: 400)
        guard let ctx = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            throw NSError(domain: "MacPDFDocumentExporterTests", code: 1)
        }
        for i in 0..<pageCount {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(mediaBox)
            ctx.setFillColor(CGColor(red: CGFloat(i) * 0.25, green: 0.4, blue: 0.7, alpha: 1))
            ctx.fill(CGRect(x: 20, y: 20, width: 100, height: 100))
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let doc = try XCTUnwrap(PDFDocument(url: url))
        if withAnnotationOnFirstPage, let page0 = doc.page(at: 0) {
            let note = PDFAnnotation(bounds: CGRect(x: 30, y: 30, width: 80, height: 24), forType: .highlight, withProperties: nil)
            note.color = .yellow
            page0.addAnnotation(note)
        }
        return doc
    }

    func testPreparePrintableDocumentScopesAndAnnotationToggle() throws {
        let doc = try makeSampleDocument(pageCount: 4, withAnnotationOnFirstPage: true)

        let allWithAnn = try MacPDFDocumentExporter.preparePrintableDocument(
            from: doc,
            scope: .allPages,
            currentPage: 2,
            includeAnnotations: true
        )
        XCTAssertEqual(allWithAnn.pageCount, 4)
        XCTAssertEqual(allWithAnn.page(at: 0)?.annotations.count, 1)

        let currentOnly = try MacPDFDocumentExporter.preparePrintableDocument(
            from: doc,
            scope: .currentPage,
            currentPage: 1,
            includeAnnotations: false
        )
        XCTAssertEqual(currentOnly.pageCount, 1)
        XCTAssertEqual(currentOnly.page(at: 0)?.annotations.count, 0)

        let customRange = try MacPDFDocumentExporter.preparePrintableDocument(
            from: doc,
            scope: .customRange,
            currentPage: 1,
            customRangeText: "1, 3-4",
            includeAnnotations: true
        )
        XCTAssertEqual(customRange.pageCount, 3)

        XCTAssertThrowsError(
            try MacPDFDocumentExporter.preparePrintableDocument(
                from: doc,
                scope: .customRange,
                currentPage: 1,
                customRangeText: "9-10"
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanPDFExportError, .invalidPageRange)
        }
    }

    func testWriteExportWithSecurityScopeFlattenedAndEditable() throws {
        let doc = try makeSampleDocument(pageCount: 3, withAnnotationOnFirstPage: true)
        doc.page(at: 0)?.rotation = 90

        let flatDest = tempDir.appendingPathComponent("mac-flat.pdf")
        let flatResult = try MacPDFDocumentExporter.writeExportWithSecurityScope(
            document: doc,
            baseName: "Lecture",
            mode: .flattened,
            scope: .customRange,
            currentPage: 1,
            customRangeText: "1, 3",
            includeAnnotations: true,
            destinationURL: flatDest
        )
        XCTAssertEqual(flatResult.standardizedFileURL, flatDest.standardizedFileURL)
        let flatDoc = try XCTUnwrap(PDFDocument(url: flatResult))
        XCTAssertEqual(flatDoc.pageCount, 2)
        XCTAssertEqual(flatDoc.page(at: 0)?.annotations.count, 0)
        // Rotated 90° page (300x400) should flatten upright to 400x300
        let page0Bounds = try XCTUnwrap(flatDoc.page(at: 0)?.bounds(for: .mediaBox))
        XCTAssertEqual(page0Bounds.width, 400, accuracy: 0.5)
        XCTAssertEqual(page0Bounds.height, 300, accuracy: 0.5)

        let editDest = tempDir.appendingPathComponent("mac-edit.pdf")
        let editResult = try MacPDFDocumentExporter.writeExportWithSecurityScope(
            document: doc,
            baseName: "Lecture",
            mode: .editable,
            scope: .currentPage,
            currentPage: 1,
            includeAnnotations: true,
            destinationURL: editDest
        )
        let editDoc = try XCTUnwrap(PDFDocument(url: editResult))
        XCTAssertEqual(editDoc.pageCount, 1)
        XCTAssertEqual(editDoc.page(at: 0)?.annotations.count, 1)
    }

    func testTrilingualCopyNonEmptyAcrossLanguages() {
        let languages: [AppLanguage] = [.english, .simplifiedChinese, .japanese]
        let errors: [LeafspanPDFExportError] = [
            .invalidDocument,
            .emptyPageSelection,
            .invalidPageRange,
            .cloudUnavailable,
            .writeFailed
        ]
        for lang in languages {
            XCTAssertFalse(MacPDFExportCopy.exportCenterTitle(lang).isEmpty)
            XCTAssertFalse(MacPDFExportCopy.flattenedTitle(lang).isEmpty)
            XCTAssertFalse(MacPDFExportCopy.editableTitle(lang).isEmpty)
            XCTAssertFalse(MacPDFExportCopy.printAction(lang).isEmpty)
            XCTAssertFalse(MacPDFExportCopy.exportAction(lang).isEmpty)
            for err in errors {
                XCTAssertFalse(MacPDFExportCopy.localizedError(err, language: lang).isEmpty)
            }
        }
    }
}
