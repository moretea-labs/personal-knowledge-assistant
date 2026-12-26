import CoreGraphics
import Foundation
import LeafspanShared
import PDFKit
import XCTest

final class PDFAnnotationInteropBoundaryTests: XCTestCase {
    private func makeSamplePDFDocument() throws -> PDFDocument {
        let data = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        return try XCTUnwrap(PDFDocument(data: data))
    }

    func testDecodedStudyRecordClampsInvalidPageValues() throws {
        let id = UUID()
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        for rawPage in [0, -1, -999, Int.min] {
            let payload: [String: Any] = [
                "id": id.uuidString,
                "pdfKey": "paper.pdf",
                "page": rawPage,
                "quote": "Sample quote",
                "note": "Sample note",
                "color": "yellow",
                "createdAt": baseDate.timeIntervalSinceReferenceDate
            ]
            let data = try JSONSerialization.data(withJSONObject: payload)
            let decoded = try JSONDecoder().decode(LeafspanPDFStudyRecord.self, from: data)
            XCTAssertEqual(decoded.page, 1, "Expected rawPage=\(rawPage) to clamp to 1")
            XCTAssertEqual(decoded.resolvedKind, .highlight)
            XCTAssertNil(decoded.anchor)
        }
    }

    func testApplySidecarRecordsSkipsOutOfRangePagesAndMissingAnchors() throws {
        let doc = try makeSamplePDFDocument()
        let outOfRange = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "sample.pdf",
            page: doc.pageCount + 10,
            quote: "Past end",
            anchorFragment: LeafspanPDFSourceAnchor(
                page: doc.pageCount + 10,
                normalizedRects: [CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05)],
                fingerprint: "0123456789abcdef"
            )?.fragment
        )
        let missingAnchor = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "sample.pdf",
            page: 1,
            quote: "No anchor"
        )

        XCTAssertEqual(LeafspanPDFAnnotationInterop.applySidecarRecords([], to: doc), 0)
        XCTAssertEqual(LeafspanPDFAnnotationInterop.applySidecarRecords([outOfRange, missingAnchor], to: doc), 0)
    }

    func testHighlightColorNearestHandlesNonFiniteAndExactPaletteColors() {
        XCTAssertEqual(LeafspanPDFHighlightColor.nearest(r: .nan, g: 0.5, b: 0.5), .yellow)
        XCTAssertEqual(LeafspanPDFHighlightColor.nearest(r: .infinity, g: 0.2, b: 0.2), .yellow)
        XCTAssertEqual(LeafspanPDFHighlightColor.nearest(r: 0.5, g: -.infinity, b: 0.5), .yellow)

        for color in LeafspanPDFHighlightColor.allCases {
            let c = color.rgba
            XCTAssertEqual(LeafspanPDFHighlightColor.nearest(r: c.r, g: c.g, b: c.b), color)
        }
    }

    func testMarkupKindFromPDFTypeName() {
        XCTAssertEqual(LeafspanPDFMarkupKind(pdfTypeName: "Highlight"), .highlight)
        XCTAssertEqual(LeafspanPDFMarkupKind(pdfTypeName: "Underline"), .underline)
        XCTAssertEqual(LeafspanPDFMarkupKind(pdfTypeName: "StrikeOut"), .strikeOut)
        XCTAssertEqual(LeafspanPDFMarkupKind(pdfTypeName: "Text"), .note)
        XCTAssertNil(LeafspanPDFMarkupKind(pdfTypeName: nil))
        XCTAssertNil(LeafspanPDFMarkupKind(pdfTypeName: ""))
        XCTAssertNil(LeafspanPDFMarkupKind(pdfTypeName: "FreeText"))
        XCTAssertNil(LeafspanPDFMarkupKind(pdfTypeName: "Link"))
    }

    func testPDFKeyInsideOutsideAndWithoutWorkspaceRoot() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-pdfkey-\(UUID().uuidString)", isDirectory: true)
        let sub = root.appendingPathComponent("Papers", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let inside = sub.appendingPathComponent("note.pdf")
        let outside = fm.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString).pdf")
        XCTAssertEqual(LeafspanPDFAnnotationInterop.pdfKey(for: inside, in: root), "Papers/note.pdf")
        XCTAssertEqual(
            LeafspanPDFAnnotationInterop.pdfKey(for: outside, in: root),
            outside.standardizedFileURL.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(
            LeafspanPDFAnnotationInterop.pdfKey(for: inside, in: nil),
            inside.standardizedFileURL.resolvingSymlinksInPath().path
        )
    }

    func testLoadSidecarRecordsRejectsMissingMalformedAndSymlinkedSidecars() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-pdfsidecar-boundary-\(UUID().uuidString)", isDirectory: true)
        let outside = fm.temporaryDirectory.appendingPathComponent("leafspan-pdfsidecar-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: outside)
        }

        let pdfURL = root.appendingPathComponent("doc.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        XCTAssertEqual(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: pdfURL, in: nil), [])
        XCTAssertEqual(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: pdfURL, in: root), [])

        let sidecarDir = root.appendingPathComponent(".leafspan", isDirectory: true)
        try fm.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
        let sidecarURL = sidecarDir.appendingPathComponent("pdf-annotations.json")

        try Data("{not valid json".utf8).write(to: sidecarURL)
        XCTAssertEqual(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: pdfURL, in: root), [])

        // Symlinked sidecar must be rejected by allowSymlinks: false.
        let externalFile = outside.appendingPathComponent("external.json")
        let validJSON = #"{"version":1,"annotations":{"doc.pdf":[]}}"#
        try Data(validJSON.utf8).write(to: externalFile)
        try fm.removeItem(at: sidecarURL)
        try fm.createSymbolicLink(at: sidecarURL, withDestinationURL: externalFile)
        XCTAssertEqual(LeafspanPDFAnnotationInterop.loadSidecarRecords(for: pdfURL, in: root), [])
    }

    func testExtractEmbeddedRecordsIgnoresEmptyDocumentAndUnsupportedSubtypes() throws {
        let emptyDoc = PDFDocument()
        XCTAssertEqual(LeafspanPDFAnnotationInterop.extractEmbeddedRecords(from: emptyDoc, pdfKey: "empty.pdf"), [])

        let doc = try makeSamplePDFDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let freeText = PDFAnnotation(bounds: CGRect(x: 40, y: 40, width: 120, height: 24), forType: .freeText, withProperties: nil)
        freeText.contents = "Ignored free text"
        page.addAnnotation(freeText)

        let extracted = LeafspanPDFAnnotationInterop.extractEmbeddedRecords(from: doc, pdfKey: "sample.pdf")
        XCTAssertTrue(extracted.isEmpty)
    }

    func testExtractEmbeddedRecordsReturnsEmptyForLockedPDF() throws {
        let doc = try makeSamplePDFDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let highlight = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 80, height: 18), forType: .highlight, withProperties: nil)
        highlight.contents = "Locked note"
        page.addAnnotation(highlight)

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-locked-interop-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        XCTAssertTrue(doc.write(
            to: tmpURL,
            withOptions: [
                .ownerPasswordOption: "owner-secret",
                .userPasswordOption: "user-secret"
            ]
        ))

        let locked = try XCTUnwrap(PDFDocument(url: tmpURL))
        XCTAssertTrue(locked.isLocked)
        XCTAssertTrue(LeafspanPDFAnnotationInterop.extractEmbeddedRecords(from: locked, pdfKey: "locked.pdf").isEmpty)
    }
}
