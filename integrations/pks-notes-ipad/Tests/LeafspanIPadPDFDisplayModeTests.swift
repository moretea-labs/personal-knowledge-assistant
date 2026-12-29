import LeafspanShared
import PDFKit
import SwiftUI
import UIKit
import XCTest
@testable import Leafspan

final class LeafspanIPadPDFDisplayModeTests: XCTestCase {
    private func makePDF(pageCount: Int) -> PDFDocument {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = UIGraphicsPDFRenderer(bounds: pageRect).pdfData { ctx in
            for idx in 1...pageCount {
                ctx.beginPage()
                ("Page \(idx)" as NSString).draw(
                    in: CGRect(x: 40, y: 40, width: 200, height: 40),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 20)]
                )
            }
        }
        return PDFDocument(data: data)!
    }

    func testResolveDisplayConfigurationForRegularAndCompact() {
        let singleV = IPadPDFDisplayConfiguration.resolve(layoutMode: .singlePage, scrollDirection: .vertical, isCompact: false)
        XCTAssertEqual(singleV.displayMode, .singlePageContinuous)
        XCTAssertEqual(singleV.displayDirection, .vertical)
        XCTAssertFalse(singleV.displaysAsBook)

        let singleH = IPadPDFDisplayConfiguration.resolve(layoutMode: .singlePage, scrollDirection: .horizontal, isCompact: false)
        XCTAssertEqual(singleH.displayMode, .singlePage)
        XCTAssertEqual(singleH.displayDirection, .horizontal)
        XCTAssertFalse(singleH.displaysAsBook)

        let twoUpV = IPadPDFDisplayConfiguration.resolve(layoutMode: .twoPageSpread, scrollDirection: .vertical, isCompact: false)
        XCTAssertEqual(twoUpV.displayMode, .twoUpContinuous)
        XCTAssertEqual(twoUpV.displayDirection, .vertical)
        XCTAssertFalse(twoUpV.displaysAsBook)

        let bookH = IPadPDFDisplayConfiguration.resolve(layoutMode: .bookMode, scrollDirection: .horizontal, isCompact: false)
        XCTAssertEqual(bookH.displayMode, .twoUp)
        XCTAssertEqual(bookH.displayDirection, .horizontal)
        XCTAssertTrue(bookH.displaysAsBook)

        // Compact width always falls back to single page to keep text legible.
        let compactBook = IPadPDFDisplayConfiguration.resolve(layoutMode: .bookMode, scrollDirection: .horizontal, isCompact: true)
        XCTAssertEqual(compactBook.displayMode, .singlePage)
        XCTAssertEqual(compactBook.displayDirection, .horizontal)
        XCTAssertFalse(compactBook.displaysAsBook)
    }

    func testPageStepRespectsSpreadAndBookCover() {
        // Two-page spread jumps by 2.
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageStep(layoutMode: .twoPageSpread, isCompact: false, currentPage: 1, pageCount: 6, forward: true), 3)
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageStep(layoutMode: .twoPageSpread, isCompact: false, currentPage: 5, pageCount: 6, forward: true), 6)
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageStep(layoutMode: .twoPageSpread, isCompact: false, currentPage: 3, pageCount: 6, forward: false), 1)

        // Book mode keeps cover (page 1) standalone.
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageStep(layoutMode: .bookMode, isCompact: false, currentPage: 1, pageCount: 6, forward: true), 2)
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageStep(layoutMode: .bookMode, isCompact: false, currentPage: 2, pageCount: 6, forward: true), 4)
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageStep(layoutMode: .bookMode, isCompact: false, currentPage: 2, pageCount: 6, forward: false), 1)
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageStep(layoutMode: .bookMode, isCompact: false, currentPage: 4, pageCount: 6, forward: false), 2)

        // Compact falls back to 1-page step.
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageStep(layoutMode: .twoPageSpread, isCompact: true, currentPage: 1, pageCount: 6, forward: true), 2)
    }

    func testPageIndicatorTextFormatting() {
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageIndicatorText(currentPage: 1, pageCount: 6, layoutMode: .singlePage, isCompact: false), "1 / 6")
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageIndicatorText(currentPage: 1, pageCount: 6, layoutMode: .twoPageSpread, isCompact: false), "1–2 / 6")
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageIndicatorText(currentPage: 2, pageCount: 6, layoutMode: .twoPageSpread, isCompact: false), "1–2 / 6")
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageIndicatorText(currentPage: 5, pageCount: 5, layoutMode: .twoPageSpread, isCompact: false), "5 / 5")

        XCTAssertEqual(IPadPDFDisplayConfiguration.pageIndicatorText(currentPage: 1, pageCount: 6, layoutMode: .bookMode, isCompact: false), "1 / 6")
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageIndicatorText(currentPage: 2, pageCount: 6, layoutMode: .bookMode, isCompact: false), "2–3 / 6")
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageIndicatorText(currentPage: 3, pageCount: 6, layoutMode: .bookMode, isCompact: false), "2–3 / 6")
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageIndicatorText(currentPage: 6, pageCount: 6, layoutMode: .bookMode, isCompact: false), "6 / 6")

        XCTAssertEqual(IPadPDFDisplayConfiguration.pageIndicatorText(currentPage: 2, pageCount: 6, layoutMode: .bookMode, isCompact: true), "2 / 6")
        XCTAssertEqual(IPadPDFDisplayConfiguration.pageIndicatorText(currentPage: 1, pageCount: 1, layoutMode: .twoPageSpread, isCompact: false), "1 / 1")
    }

    @MainActor
    func testPDFViewSpreadAndBookCoordinateRoundTrip() {
        let doc = makePDF(pageCount: 4)
        let pdfView = PDFView(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        pdfView.document = doc
        pdfView.displayMode = .twoUp
        pdfView.displayDirection = .horizontal
        pdfView.displaysAsBook = true
        pdfView.autoScales = true
        pdfView.layoutDocumentView()

        if let page2 = doc.page(at: 1), let page3 = doc.page(at: 2) {
            pdfView.go(to: page2)
            pdfView.layoutDocumentView()

            let pt2 = CGPoint(x: 120, y: 200)
            let viewPt2 = pdfView.convert(pt2, from: page2)
            let resolved2 = pdfView.convert(viewPt2, to: page2)
            XCTAssertEqual(resolved2.x, pt2.x, accuracy: 1.5)
            XCTAssertEqual(resolved2.y, pt2.y, accuracy: 1.5)

            let pt3 = CGPoint(x: 180, y: 320)
            let viewPt3 = pdfView.convert(pt3, from: page3)
            let resolved3 = pdfView.convert(viewPt3, to: page3)
            XCTAssertEqual(resolved3.x, pt3.x, accuracy: 1.5)
            XCTAssertEqual(resolved3.y, pt3.y, accuracy: 1.5)
        } else {
            XCTFail("Expected 4 pages in synthetic PDF")
        }
    }

    @MainActor
    func testCoordinatorAttachDetachRegionScrollLockAndInkOverlayState() {
        let doc = makePDF(pageCount: 3)
        let pdfView = PDFView(frame: CGRect(x: 0, y: 0, width: 800, height: 1000))
        pdfView.document = doc
        pdfView.layoutDocumentView()

        var page = 1
        let binding = Binding(get: { page }, set: { page = $0 })
        let coordinator = IPadPDFKitReaderCoordinator(
            currentPage: binding,
            onSelectAnnotation: nil,
            onDidAnnotate: nil
        )
        coordinator.attach(to: pdfView)

        let scrollView = pdfView.subviews.first { $0 is UIScrollView } as? UIScrollView
        XCTAssertEqual(scrollView?.isScrollEnabled, true)

        coordinator.updateRegionExcerptMode(true)
        XCTAssertEqual(scrollView?.isScrollEnabled, false)

        coordinator.updateRegionExcerptMode(false)
        XCTAssertEqual(scrollView?.isScrollEnabled, true)
        XCTAssertNil(coordinator.regionOverlay.pendingRegionRect)

        coordinator.updateInkOverlay(
            enabled: true,
            tool: .pen,
            color: .systemBlue,
            lineWidth: 3.0,
            pencilOnly: false
        )
        coordinator.flushPendingInkIfNeeded()
        coordinator.updateInkOverlay(
            enabled: false,
            tool: .pen,
            color: .systemBlue,
            lineWidth: 3.0,
            pencilOnly: false
        )

        coordinator.detach()
        XCTAssertEqual(page, 1)
    }

    @MainActor
    func testRefreshAfterDocumentMutationReanchorsPageAndUpdatesWindowedPDFView() {
        let doc = makePDF(pageCount: 3)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 1000))
        let pdfView = PDFView(frame: window.bounds)
        window.addSubview(pdfView)
        window.makeKeyAndVisible()

        pdfView.document = doc
        pdfView.displayMode = .singlePageContinuous
        pdfView.autoScales = true
        pdfView.layoutDocumentView()

        var page = 1
        let binding = Binding(get: { page }, set: { page = $0 })
        let coordinator = IPadPDFKitReaderCoordinator(
            currentPage: binding,
            onSelectAnnotation: nil,
            onDidAnnotate: nil
        )
        coordinator.attach(to: pdfView)
        defer { coordinator.detach() }

        XCTAssertTrue(LeafspanPDFPageOperations.rotatePage(doc, at: 0, clockwise: true))
        let insertedPage = LeafspanPDFPageOperations.insertBlankPage(in: doc, after: 0)
        XCTAssertEqual(insertedPage, 2)

        page = 2
        coordinator.refreshAfterDocumentMutation(
            in: pdfView,
            document: doc,
            targetPageNumber: 2,
            selectionBounds: nil
        )

        XCTAssertEqual(doc.page(at: 0)?.rotation, 90)
        XCTAssertEqual(doc.pageCount, 4)
        XCTAssertEqual(pdfView.currentPage, doc.page(at: 1))
        XCTAssertEqual(coordinator.pendingTargetPage, 2)
    }
}
