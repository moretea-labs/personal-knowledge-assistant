import Foundation
import LeafspanShared
import PDFKit
import XCTest

final class PDFSearchNavigatorTests: XCTestCase {
    func testExtractPageNumberParsesExtractorMarkerAndFallbackFormats() {
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "[Page 7]\nLocal-first knowledge"), 7)
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "...context [Page 14] more text..."), 14)
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "/Papers/Guide.pdf#page=3&sel=0.1"), 3)
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "See quote on p. 9 for details"), 9)
        XCTAssertNil(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "No page indicator here"))
        XCTAssertNil(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: "[Page 0] invalid"))
    }

    func testSearchPagesAndWorkspacePDFsLocateExactPagesInRuntimeSamplePDF() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfData = try LeafspanStarterGuideKit.generateSamplePDFData(isChinese: false)
        let pdfURL = root.appendingPathComponent("Leafspan-Sample.pdf")
        try pdfData.write(to: pdfURL)

        let doc = try XCTUnwrap(PDFDocument(data: pdfData))
        let page1Matches = LeafspanPDFSearchNavigator.searchPages(query: "local-first", in: doc)
        XCTAssertEqual(page1Matches.first?.page, 1)
        XCTAssertTrue(page1Matches.first?.snippet.hasPrefix("[Page 1]") == true)

        // Page 2 of the starter sample PDF covers citations & jump-back workflow.
        let page2Match = LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "jump-back", in: doc)
            ?? LeafspanPDFSearchNavigator.findFirstMatchingPage(for: "citation", in: doc)
        XCTAssertNotNil(page2Match)

        let entry = LeafspanSearchEntry(item: LeafspanSearchDocument(url: pdfURL, name: "Leafspan-Sample", isMarkdown: false), insertionOrder: 0)
        let hits = LeafspanPDFSearchNavigator.searchWorkspacePDFs(
            entries: [entry],
            root: root,
            query: "local-first"
        )
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].title, "Leafspan-Sample")
        XCTAssertEqual(LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: hits[0].snippet ?? ""), 1)
    }
}
