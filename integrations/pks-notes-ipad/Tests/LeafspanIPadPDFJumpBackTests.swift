import LeafspanShared
import PDFKit
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadPDFJumpBackTests: XCTestCase {
    private func makePDFDocument(pages pageTexts: [String]) throws -> PDFDocument {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-ipad-pdf-jump-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        let pdfURL = dir.appendingPathComponent("Sample.pdf")
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let data = renderer.pdfData { ctx in
            for text in pageTexts {
                ctx.beginPage()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 16),
                    .foregroundColor: UIColor.black
                ]
                (text as NSString).draw(
                    in: CGRect(x: 56, y: 72, width: 500, height: 200),
                    withAttributes: attrs
                )
            }
        }
        try data.write(to: pdfURL)
        guard let doc = PDFDocument(url: pdfURL) else {
            XCTFail("Failed to load rendered PDFDocument")
            return PDFDocument()
        }
        return doc
    }

    func testSourceAnchorCaptureAndCitationFormattingPreserveAnchorAndFallbackCleanly() throws {
        let doc = try makePDFDocument(pages: [
            "Page one introduction.",
            "Theorem 2: Every bounded monotone sequence converges."
        ])
        guard let page2 = doc.page(at: 1) else {
            return XCTFail("Expected page 2")
        }
        let matches = doc.findString("bounded monotone sequence", withOptions: .caseInsensitive)
        guard let selection = matches.first else {
            return XCTFail("Expected text selection on rendered PDF")
        }
        let bounds = selection.bounds(for: page2)
        let anchor = IPadPDFAnchorHelper.sourceAnchor(for: page2, bounds: bounds, pageNumber: 2)
        XCTAssertNotNil(anchor)
        XCTAssertEqual(anchor?.page, 2)

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-root-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let pdfURL = root.appendingPathComponent("Calculus.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let citation = IPadPDFDocumentHelpers.formattedCitation(
            url: pdfURL,
            workspaceRoot: root,
            excerpt: "bounded monotone sequence",
            pageNumber: 2,
            anchor: anchor
        )
        XCTAssertTrue(citation.contains("#page=2&rects="), "Expected anchor rects in citation: \(citation)")
        XCTAssertTrue(citation.contains("&fp=\(anchor!.fingerprint)"), "Expected fingerprint in citation: \(citation)")

        // Empty/off-page bounds must return nil anchor and degrade cleanly to #page=N.
        XCTAssertNil(IPadPDFAnchorHelper.sourceAnchor(for: page2, bounds: .zero, pageNumber: 2))
        let pageOnlyCitation = IPadPDFDocumentHelpers.formattedCitation(
            url: pdfURL,
            workspaceRoot: root,
            excerpt: "Note without text anchor",
            pageNumber: 2,
            anchor: nil
        )
        XCTAssertTrue(pageOnlyCitation.contains("#page=2)"))
        XCTAssertFalse(pageOnlyCitation.contains("&rects="))
    }

    func testResolveNavigationTargetMatchesAnchorHandlesMovedTextAndRejectsOutOfRangePage() throws {
        let doc = try makePDFDocument(pages: [
            "First page content.",
            "Key insight: energy conservation holds across closed systems."
        ])
        guard let page2 = doc.page(at: 1),
              let sel = doc.findString("energy conservation holds", withOptions: .caseInsensitive).first else {
            return XCTFail("Expected text selection on page 2")
        }
        guard let anchor = IPadPDFAnchorHelper.sourceAnchor(
            for: page2,
            bounds: sel.bounds(for: page2),
            pageNumber: 2
        ) else {
            return XCTFail("Expected anchor")
        }

        // 1. Exact anchor match resolves .matchedAnchor + PDFSelection.
        guard let exactTarget = LeafspanPDFNavigationTarget(page: 2, anchor: anchor) else {
            return XCTFail("Expected target")
        }
        let exactResult = IPadPDFAnchorHelper.resolveNavigationTarget(exactTarget, in: doc)
        XCTAssertEqual(exactResult.resolution, .matchedAnchor(page: 2))
        XCTAssertNotNil(exactResult.selection)
        XCTAssertTrue(
            exactResult.selection?.string?.localizedCaseInsensitiveContains("energy conservation") == true
        )

        // 2. Stale fingerprint resolves .movedFallback on the target page.
        guard let staleAnchor = LeafspanPDFSourceAnchor(
            page: 2,
            normalizedRects: anchor.normalizedRects,
            fingerprint: "0123456789abcdef"
        ),
        let staleTarget = LeafspanPDFNavigationTarget(page: 2, anchor: staleAnchor) else {
            return XCTFail("Expected stale target")
        }
        let staleResult = IPadPDFAnchorHelper.resolveNavigationTarget(staleTarget, in: doc)
        XCTAssertEqual(staleResult.resolution, .movedFallback(page: 2))
        XCTAssertNil(staleResult.selection)

        // 3. Page-only target resolves .pageOnly.
        guard let pageOnlyTarget = LeafspanPDFNavigationTarget(page: 1) else {
            return XCTFail("Expected page-only target")
        }
        let pageOnlyResult = IPadPDFAnchorHelper.resolveNavigationTarget(pageOnlyTarget, in: doc)
        XCTAssertEqual(pageOnlyResult.resolution, .pageOnly(page: 1))
        XCTAssertNil(pageOnlyResult.selection)

        // 4. Out-of-range page resolves .invalidPage.
        guard let outOfRange = LeafspanPDFNavigationTarget(page: 99) else {
            return XCTFail("Expected out-of-range target")
        }
        let invalidResult = IPadPDFAnchorHelper.resolveNavigationTarget(outOfRange, in: doc)
        XCTAssertEqual(invalidResult.resolution, .invalidPage(requestedPage: 99))
        XCTAssertNil(invalidResult.selection)
    }

    func testMatchingStudyNotePDFTargetPreservesAnchorAcrossWorkspacePaths() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-studynote-target-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Paper.pdf")
        let noteURL = root.appendingPathComponent("Paper - Notes.md")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        try "# Paper\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let doc = try makePDFDocument(pages: ["One", "Quoted lemma appears here."])
        guard let page2 = doc.page(at: 1),
              let sel = doc.findString("Quoted lemma", withOptions: .caseInsensitive).first,
              let anchor = IPadPDFAnchorHelper.sourceAnchor(for: page2, bounds: sel.bounds(for: page2), pageNumber: 2),
              let linkString = LeafspanPDFPageReference.markdown(for: pdfURL, page: 2, root: root, anchor: anchor) else {
            return XCTFail("Expected anchored markdown link")
        }
        let urlStart = try XCTUnwrap(linkString.range(of: "](")?.upperBound)
        let rawLink = String(linkString[urlStart...].dropLast())
        let linkURL = try XCTUnwrap(URL(string: rawLink))

        let coordinator = IPadWorkspaceCoordinator()
        let matched = IPadPDFDocumentHelpers.matchingStudyNotePDFTarget(
            for: linkURL,
            pdfURL: pdfURL,
            studyNoteURL: noteURL,
            workspaceRoot: root,
            workspace: coordinator
        )
        XCTAssertEqual(matched?.page, 2)
        XCTAssertEqual(matched?.anchor?.page, anchor.page)
        XCTAssertEqual(matched?.anchor?.fingerprint, anchor.fingerprint)
        XCTAssertEqual(matched?.anchor?.fragment, anchor.fragment)
    }

    func testBannerMessagesArePopulatedForAllJumpResolutionCases() {
        let matched = IPadPDFAnchorHelper.bannerMessage(for: .matchedAnchor(page: 3))
        XCTAssertFalse(matched.message.isEmpty)
        XCTAssertFalse(matched.isWarning)

        let moved = IPadPDFAnchorHelper.bannerMessage(for: .movedFallback(page: 3))
        XCTAssertFalse(moved.message.isEmpty)
        XCTAssertTrue(moved.isWarning)

        let pageOnly = IPadPDFAnchorHelper.bannerMessage(for: .pageOnly(page: 3))
        XCTAssertFalse(pageOnly.message.isEmpty)
        XCTAssertFalse(pageOnly.isWarning)

        let invalid = IPadPDFAnchorHelper.bannerMessage(for: .invalidPage(requestedPage: 99))
        XCTAssertFalse(invalid.message.isEmpty)
        XCTAssertTrue(invalid.isWarning)
    }

    func testMarkdownLinkResolverEnqueuesPDFNavigationWithAnchorAndSupportsSplitAndMigration() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-md-pdf-jump-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let doc = try makePDFDocument(pages: [
            "Page one introduction.",
            "Theorem 2: Every bounded monotone sequence converges."
        ])
        let pdfURL = root.appendingPathComponent("Calculus.pdf")
        XCTAssertTrue(doc.write(to: pdfURL))
        let noteURL = root.appendingPathComponent("Study.md")
        try "# Study\n".write(to: noteURL, atomically: true, encoding: .utf8)

        guard let page2 = doc.page(at: 1),
              let sel = doc.findString("bounded monotone sequence", withOptions: .caseInsensitive).first,
              let anchor = IPadPDFAnchorHelper.sourceAnchor(for: page2, bounds: sel.bounds(for: page2), pageNumber: 2),
              let citation = LeafspanPDFPageReference.markdown(for: pdfURL, page: 2, root: root, anchor: anchor) else {
            return XCTFail("Expected anchored PDF citation")
        }
        let urlStart = try XCTUnwrap(citation.range(of: "](")?.upperBound)
        let rawLink = String(citation[urlStart...].dropLast())
        let linkURL = try XCTUnwrap(URL(string: rawLink))

        let coordinator = IPadWorkspaceCoordinator()
        let foundation = IPadWorkspaceFoundationState()
        coordinator.openWorkspaceForUITest(root)
        for _ in 0..<200 where coordinator.isLoadingWorkspace || coordinator.documents.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
        }
        let pdfDoc = try XCTUnwrap(coordinator.document(at: pdfURL))
        let noteDoc = try XCTUnwrap(coordinator.document(at: noteURL))
        foundation.bindWorkspace(root: root, documents: coordinator.documents)

        // 1. Standalone Markdown note -> PDF link preserves anchor + enqueues navigation token.
        XCTAssertTrue(
            IPadMarkdownLinkResolver.open(
                link: linkURL,
                sourceURL: noteURL,
                workspace: coordinator,
                foundation: foundation
            )
        )
        XCTAssertEqual(coordinator.selectedDocument?.id, pdfDoc.id)
        let firstPending = try XCTUnwrap(foundation.pendingPDFNavigation(for: pdfDoc))
        XCTAssertEqual(firstPending.target.page, 2)
        let decodedAnchor = try XCTUnwrap(firstPending.target.anchor)
        XCTAssertEqual(decodedAnchor.page, anchor.page)
        XCTAssertEqual(decodedAnchor.fingerprint, anchor.fingerprint)
        XCTAssertEqual(decodedAnchor.normalizedRects.count, anchor.normalizedRects.count)
        if let lhs = decodedAnchor.normalizedRects.first, let rhs = anchor.normalizedRects.first {
            XCTAssertEqual(lhs.minX, rhs.minX, accuracy: 0.0001)
            XCTAssertEqual(lhs.minY, rhs.minY, accuracy: 0.0001)
            XCTAssertEqual(lhs.width, rhs.width, accuracy: 0.0001)
            XCTAssertEqual(lhs.height, rhs.height, accuracy: 0.0001)
        }
        XCTAssertNil(foundation.session(for: pdfDoc).viewport.page)

        // 2. Stale token consumption must not drop a newer navigation request.
        foundation.activatePrimary(noteDoc)
        foundation.activateCompanion(pdfDoc)
        foundation.focusPane(.primary)
        let pageOnlyLink = try XCTUnwrap(URL(string: "Calculus.pdf#page=1"))
        XCTAssertTrue(
            IPadMarkdownLinkResolver.open(
                link: pageOnlyLink,
                sourceURL: noteURL,
                workspace: coordinator,
                foundation: foundation
            )
        )
        XCTAssertEqual(foundation.interaction.focusedPane, .companion)
        let secondPending = try XCTUnwrap(foundation.pendingPDFNavigation(for: pdfDoc))
        XCTAssertGreaterThan(secondPending.token, firstPending.token)
        XCTAssertEqual(secondPending.target.page, 1)
        XCTAssertNil(secondPending.target.anchor)

        foundation.consumePDFNavigation(token: firstPending.token, for: pdfDoc)
        XCTAssertEqual(foundation.pendingPDFNavigation(for: pdfDoc)?.token, secondPending.token)

        // 3. Location migration preserves pending navigation across file moves/renames.
        let movedPDFURL = root.appendingPathComponent("Calculus Renamed.pdf")
        let movedPDFDoc = LeafspanDocument(url: movedPDFURL, kind: .pdf)
        foundation.migrateDocumentLocation(from: pdfURL, to: movedPDFURL)
        XCTAssertNil(foundation.pendingPDFNavigation(for: pdfDoc))
        XCTAssertEqual(foundation.pendingPDFNavigation(for: movedPDFDoc)?.token, secondPending.token)

        foundation.consumePDFNavigation(token: secondPending.token, for: movedPDFDoc)
        XCTAssertNil(foundation.pendingPDFNavigation(for: movedPDFDoc))
    }
}
