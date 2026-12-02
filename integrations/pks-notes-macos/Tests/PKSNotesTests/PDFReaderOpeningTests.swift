import AppKit
import PDFKit
import XCTest
@testable import PKSNotes

@MainActor
final class PDFReaderOpeningTests: XCTestCase {
    private final class NavigationRecordingView: PDFView {
        var navigatedPages: [PDFPage] = []
        var modeAtDocumentAssignment: PDFDisplayMode?

        override var document: PDFDocument? {
            get { super.document }
            set {
                modeAtDocumentAssignment = displayMode
                super.document = newValue
            }
        }

        override func go(to page: PDFPage) {
            navigatedPages.append(page)
            super.go(to: page)
        }
    }

    private func makeDocument() throws -> PDFDocument {
        let document = PDFDocument()
        for text in ["First page", "Second page"] {
            let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
            view.string = text
            let source = try XCTUnwrap(PDFDocument(data: view.dataWithPDF(inside: view.bounds)))
            document.insert(try XCTUnwrap(source.page(at: 0)), at: document.pageCount)
        }
        return document
    }

    func testNewPDFDoesNotForceFirstPageNavigationBeforePresentation() throws {
        let document = try makeDocument()
        let view = NavigationRecordingView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        let controller = PDFReaderController()
        let url = URL(fileURLWithPath: "/tmp/Leafspan-First-Page-\(UUID()).pdf")
        defer { controller.detach(view: view) }

        controller.attach(view: view, document: document, url: url,
                          requestedPage: nil, requestedAnchor: nil)

        XCTAssertTrue(view.navigatedPages.isEmpty,
                      "The default page must render without synchronous go(to:) layout.")
        XCTAssertEqual(view.modeAtDocumentAssignment, .singlePageContinuous)
        XCTAssertEqual(controller.currentPageIndex, 0)
        XCTAssertTrue(view.currentPage === document.page(at: 0),
                      "PDFKit must already expose the first page without explicit navigation.")
        XCTAssertEqual(controller.pageCount, 2)
    }

    func testSavedFirstPageDoesNotForceNavigationButLaterPagesStillRestore() throws {
        for savedIndex in [0, 1] {
            let document = try makeDocument()
            let view = NavigationRecordingView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
            let controller = PDFReaderController()
            let url = URL(fileURLWithPath: "/tmp/Leafspan-Saved-Page-\(UUID()).pdf")
            defer {
                controller.detach(view: view)
                PDFReadingPositionStore.save(pageIndex: 0, for: url)
            }
            PDFReadingPositionStore.save(pageIndex: savedIndex, for: url)
            controller.attach(view: view, document: document, url: url,
                              requestedPage: nil, requestedAnchor: nil)
            XCTAssertEqual(view.navigatedPages.count, savedIndex == 0 ? 0 : 1)
            XCTAssertEqual(controller.currentPageIndex, savedIndex)
        }
    }

    func testExplicitFirstPageLinkStillNavigatesOnEveryRequest() throws {
        let document = try makeDocument()
        let view = NavigationRecordingView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        let controller = PDFReaderController()
        let url = URL(fileURLWithPath: "/tmp/Leafspan-Page-Link-\(UUID()).pdf")
        defer { controller.detach(view: view) }
        controller.attach(view: view, document: document, url: url,
                          requestedPage: 1, requestedAnchor: nil, navigationSequence: 1)
        XCTAssertEqual(view.navigatedPages.count, 1)
        controller.attach(view: view, document: document, url: url,
                          requestedPage: 1, requestedAnchor: nil, navigationSequence: 2)
        XCTAssertEqual(view.navigatedPages.count, 2)
    }
}
