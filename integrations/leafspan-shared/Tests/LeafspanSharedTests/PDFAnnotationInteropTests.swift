import CoreGraphics
import Foundation
import LeafspanShared
import PDFKit
import XCTest

final class PDFAnnotationInteropTests: XCTestCase {
    private func makeSamplePDFDocument() throws -> PDFDocument {
        let data = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        return try XCTUnwrap(PDFDocument(data: data))
    }

    func testExtractEmbeddedAnnotationsReadsHighlightAndStickyNoteAndSkipsMacOverlays() throws {
        let doc = try makeSamplePDFDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let pageBounds = page.bounds(for: .cropBox)

        // Simulate an iPadOS embedded highlight over real text on page 1
        let selection = try XCTUnwrap(doc.findString("Leafspan unites plain Markdown", withOptions: .caseInsensitive).first)
        let selBounds = selection.bounds(for: page)
        let highlight = PDFAnnotation(bounds: selBounds, forType: .highlight, withProperties: nil)
        highlight.color = LeafspanPDFHighlightColor.green.platformColor
        highlight.contents = "Great summary from iPad"
        page.addAnnotation(highlight)

        // Simulate an iPadOS sticky note
        let sticky = PDFAnnotation(bounds: CGRect(x: 60, y: 120, width: 24, height: 24), forType: .text, withProperties: nil)
        sticky.color = LeafspanPDFHighlightColor.pink.platformColor
        sticky.contents = "Follow up on citation loop"
        page.addAnnotation(sticky)

        // Simulate transient macOS overlay annotations that MUST be ignored
        let macOverlay = PDFAnnotation(bounds: CGRect(x: 50, y: 200, width: 100, height: 14), forType: .highlight, withProperties: nil)
        macOverlay.userName = "\(LeafspanPDFAnnotationInterop.sidecarOverlayPrefix)\(UUID().uuidString)"
        page.addAnnotation(macOverlay)

        let citedOverlay = PDFAnnotation(bounds: CGRect(x: 50, y: 220, width: 100, height: 14), forType: .underline, withProperties: nil)
        citedOverlay.userName = "\(LeafspanPDFAnnotationInterop.citedRegionPrefix)note:1"
        page.addAnnotation(citedOverlay)

        _ = pageBounds
        let extracted = LeafspanPDFAnnotationInterop.extractEmbeddedRecords(
            from: doc,
            pdfKey: "sample.pdf"
        )
        XCTAssertEqual(extracted.count, 2)

        let extractedHighlight = try XCTUnwrap(extracted.first(where: { $0.resolvedKind == .highlight }))
        XCTAssertEqual(extractedHighlight.page, 1)
        XCTAssertTrue(extractedHighlight.quote.contains("Leafspan"))
        XCTAssertEqual(extractedHighlight.note, "Great summary from iPad")
        XCTAssertEqual(extractedHighlight.color, .green)
        XCTAssertNotNil(extractedHighlight.anchor)

        let extractedSticky = try XCTUnwrap(extracted.first(where: { $0.resolvedKind == .note }))
        XCTAssertEqual(extractedSticky.note, "Follow up on citation loop")
        XCTAssertEqual(extractedSticky.color, .pink)
    }

    func testApplySidecarRecordsBridgesMacHighlightsOntoIPadPDFIdempotently() throws {
        let doc = try makeSamplePDFDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let pageBounds = page.bounds(for: .cropBox)

        let anchor = try XCTUnwrap(LeafspanPDFSourceAnchor(
            page: 1,
            normalizedRects: [CGRect(x: 0.1, y: 0.7, width: 0.5, height: 0.03)],
            fingerprint: "0123456789abcdef"
        ))
        let record = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "sample.pdf",
            page: 1,
            quote: "Bridged from macOS sidecar",
            note: "Review on iPad",
            color: .blue,
            anchorFragment: anchor.fragment,
            createdAt: Date(),
            kind: .highlight
        )

        let firstCount = LeafspanPDFAnnotationInterop.applySidecarRecords([record], to: doc)
        XCTAssertEqual(firstCount, 1)

        // Second application must be completely idempotent (zero duplicates)
        let secondCount = LeafspanPDFAnnotationInterop.applySidecarRecords([record], to: doc)
        XCTAssertEqual(secondCount, 0)

        let bridged = page.annotations.first(where: {
            $0.userName == "\(LeafspanPDFAnnotationInterop.bridgedSidecarPrefix)\(record.id.uuidString)"
        })
        XCTAssertNotNil(bridged)
        XCTAssertEqual(bridged?.contents, "Review on iPad")
        XCTAssertEqual(bridged?.type, "Highlight")
        _ = pageBounds
    }
}
