import LeafspanShared
import PDFKit
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadPDFCitedRegionsTests: XCTestCase {
    private func makePDF(at url: URL, pages pageTexts: [String]) throws -> PDFDocument {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = UIGraphicsPDFRenderer(bounds: pageRect).pdfData { ctx in
            for text in pageTexts {
                ctx.beginPage()
                (text as NSString).draw(
                    in: CGRect(x: 56, y: 72, width: 500, height: 200),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 16),
                        .foregroundColor: UIColor.black
                    ]
                )
            }
        }
        try data.write(to: url)
        guard let doc = PDFDocument(url: url) else {
            throw NSError(domain: "LeafspanIPadPDFCitedRegionsTests", code: 1)
        }
        return doc
    }

    func testCitedOverlayRendererSyncsReplacesAndExcludesTransientOverlaysFromHighlights() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cited-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("Paper.pdf")
        let doc = try makePDF(at: pdfURL, pages: ["Intro", "Cited passage on page two."])
        guard let page2 = doc.page(at: 1),
              let sel = doc.findString("Cited passage", withOptions: .caseInsensitive).first,
              let anchor = IPadPDFAnchorHelper.sourceAnchor(for: page2, bounds: sel.bounds(for: page2), pageNumber: 2) else {
            return XCTFail("Expected selection anchor")
        }

        // Add a real user highlight on page 1.
        let userHighlight = PDFAnnotation(bounds: CGRect(x: 56, y: 700, width: 120, height: 18), forType: .highlight, withProperties: nil)
        userHighlight.color = .systemYellow.withAlphaComponent(0.45)
        doc.page(at: 0)?.addAnnotation(userHighlight)

        let region = LeafspanPDFCitedRegion(
            id: "note:1",
            sourceNote: dir.appendingPathComponent("Notes.md"),
            sourceTitle: "Notes",
            lineIndex: 1,
            anchor: anchor,
            excerpt: "Cited passage on page two."
        )
        let counts = IPadPDFCitedOverlayRenderer.sync(citedRegions: [region], in: doc)
        XCTAssertEqual(counts, [2: 1])
        XCTAssertTrue(
            page2.annotations.contains { $0.userName == "\(LeafspanPDFAnnotationInterop.citedRegionPrefix)note:1" }
        )

        // User highlights list must exclude transient cited overlays.
        let extracted = IPadPDFHighlightItem.extract(from: doc)
        XCTAssertEqual(extracted.count, 1)
        XCTAssertEqual(extracted.first?.pageNumber, 1)

        // Re-syncing with empty regions removes transient overlays cleanly.
        let cleared = IPadPDFCitedOverlayRenderer.sync(citedRegions: [], in: doc)
        XCTAssertTrue(cleared.isEmpty)
        XCTAssertFalse(
            page2.annotations.contains { ($0.userName ?? "").hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix) }
        )
    }

    func testPersistPDFDocumentStripsTransientCitedOverlaysOnDiskWhileKeepingThemInMemory() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-cited-persist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("Paper.pdf")
        let doc = try makePDF(at: pdfURL, pages: ["Intro", "Energy conservation holds."])
        guard let page2 = doc.page(at: 1),
              let sel = doc.findString("Energy conservation", withOptions: .caseInsensitive).first,
              let anchor = IPadPDFAnchorHelper.sourceAnchor(for: page2, bounds: sel.bounds(for: page2), pageNumber: 2) else {
            return XCTFail("Expected anchor")
        }

        // Add one real user highlight + one transient cited overlay.
        let userHighlight = PDFAnnotation(bounds: CGRect(x: 60, y: 680, width: 100, height: 16), forType: .highlight, withProperties: nil)
        userHighlight.color = .systemYellow.withAlphaComponent(0.45)
        doc.page(at: 0)?.addAnnotation(userHighlight)

        let region = LeafspanPDFCitedRegion(
            id: "note:2",
            sourceNote: dir.appendingPathComponent("Notes.md"),
            sourceTitle: "Notes",
            lineIndex: 2,
            anchor: anchor
        )
        IPadPDFCitedOverlayRenderer.sync(citedRegions: [region], in: doc)

        let saved = await IPadPDFDocumentHelpers.persistPDFDocument(doc, to: pdfURL)
        XCTAssertTrue(saved)

        // In-memory document keeps transient overlays visible.
        XCTAssertTrue(
            page2.annotations.contains { $0.userName == "\(LeafspanPDFAnnotationInterop.citedRegionPrefix)note:2" }
        )

        // On-disk PDF must contain user highlight and zero transient overlays.
        guard let reloaded = PDFDocument(url: pdfURL) else {
            return XCTFail("Expected reloaded PDF")
        }
        XCTAssertEqual(reloaded.page(at: 0)?.annotations.count, 1)
        let page2Tags = reloaded.page(at: 1)?.annotations.compactMap(\.userName) ?? []
        XCTAssertFalse(page2Tags.contains { $0.hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix) })
    }
}
