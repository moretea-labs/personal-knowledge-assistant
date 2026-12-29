import Foundation
import PDFKit
import XCTest
@testable import LeafspanShared

final class PDFPageManagementTests: XCTestCase {
    private func makePDF(pageCount: Int, size: CGSize = CGSize(width: 400, height: 600)) -> PDFDocument {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            XCTFail("Failed to create PDF context")
            return PDFDocument()
        }
        for _ in 0..<pageCount {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(mediaBox)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return PDFDocument(data: data as Data) ?? PDFDocument()
    }

    func testNormalizedRotationSnapsAndWraps() {
        XCTAssertEqual(LeafspanPDFPageOperations.normalizedRotation(0), 0)
        XCTAssertEqual(LeafspanPDFPageOperations.normalizedRotation(90), 90)
        XCTAssertEqual(LeafspanPDFPageOperations.normalizedRotation(360), 0)
        XCTAssertEqual(LeafspanPDFPageOperations.normalizedRotation(-90), 270)
        XCTAssertEqual(LeafspanPDFPageOperations.normalizedRotation(450), 90)
    }

    func testRotatePageClockwiseAndCounterClockwise() {
        let doc = makePDF(pageCount: 2)
        XCTAssertTrue(LeafspanPDFPageOperations.rotatePage(doc, at: 0, clockwise: true))
        XCTAssertEqual(doc.page(at: 0)?.rotation, 90)
        XCTAssertTrue(LeafspanPDFPageOperations.rotatePage(doc, at: 0, clockwise: false))
        XCTAssertEqual(doc.page(at: 0)?.rotation, 0)
        XCTAssertTrue(LeafspanPDFPageOperations.rotatePage(doc, at: 0, clockwise: false))
        XCTAssertEqual(doc.page(at: 0)?.rotation, 270)
        XCTAssertFalse(LeafspanPDFPageOperations.rotatePage(doc, at: 5, clockwise: true))
    }

    func testInsertBlankPageInheritsSizeAndUpdatesCount() {
        let doc = makePDF(pageCount: 2, size: CGSize(width: 500, height: 700))
        let inserted = LeafspanPDFPageOperations.insertBlankPage(in: doc, after: 0)
        XCTAssertEqual(inserted, 2)
        XCTAssertEqual(doc.pageCount, 3)
        let insertedSize = doc.page(at: 1)?.bounds(for: .mediaBox).size
        XCTAssertEqual(insertedSize?.width, 500)
        XCTAssertEqual(insertedSize?.height, 700)
    }

    func testDeletePageGuardsLastRemainingPage() {
        let doc = makePDF(pageCount: 2)
        XCTAssertTrue(LeafspanPDFPageOperations.deletePage(in: doc, at: 1))
        XCTAssertEqual(doc.pageCount, 1)
        XCTAssertFalse(LeafspanPDFPageOperations.deletePage(in: doc, at: 0))
        XCTAssertEqual(doc.pageCount, 1)
    }

    func testMovePageReordersDocument() {
        let doc = makePDF(pageCount: 3)
        doc.page(at: 0)?.rotation = 90
        doc.page(at: 1)?.rotation = 180
        doc.page(at: 2)?.rotation = 270

        XCTAssertTrue(LeafspanPDFPageOperations.movePage(in: doc, from: 0, to: 2))
        XCTAssertEqual(doc.page(at: 0)?.rotation, 180)
        XCTAssertEqual(doc.page(at: 1)?.rotation, 270)
        XCTAssertEqual(doc.page(at: 2)?.rotation, 90)
        XCTAssertFalse(LeafspanPDFPageOperations.movePage(in: doc, from: 1, to: 1))
    }

    func testExtractPagesWritesValidSubsetAndRejectsEmpty() throws {
        let doc = makePDF(pageCount: 4)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-extract-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let targetURL = tempDir.appendingPathComponent("subset.pdf")
        XCTAssertFalse(LeafspanPDFPageOperations.extractPages(from: doc, oneBasedPages: [], to: targetURL))
        XCTAssertFalse(LeafspanPDFPageOperations.extractPages(from: doc, oneBasedPages: [99], to: targetURL))
        XCTAssertTrue(LeafspanPDFPageOperations.extractPages(from: doc, oneBasedPages: [2, 4, 2], to: targetURL))

        let extracted = PDFDocument(url: targetURL)
        XCTAssertEqual(extracted?.pageCount, 2)
    }

    func testUniqueExtractedURLAvoidsCollisions() {
        let source = URL(fileURLWithPath: "/tmp/Lecture.pdf")
        let first = LeafspanPDFPageOperations.uniqueExtractedURL(
            nextTo: source,
            pages: [3],
            fileExists: { _ in false }
        )
        XCTAssertEqual(first.lastPathComponent, "Lecture-p3.pdf")

        let second = LeafspanPDFPageOperations.uniqueExtractedURL(
            nextTo: source,
            pages: [3],
            fileExists: { $0.hasSuffix("Lecture-p3.pdf") }
        )
        XCTAssertEqual(second.lastPathComponent, "Lecture-p3-2.pdf")

        let range = LeafspanPDFPageOperations.uniqueExtractedURL(
            nextTo: source,
            pages: [5, 2, 2],
            fileExists: { _ in false }
        )
        XCTAssertEqual(range.lastPathComponent, "Lecture-p2-5.pdf")

        let emptyDotStem = URL(fileURLWithPath: "/tmp/.pdf")
        XCTAssertEqual(
            LeafspanPDFPageOperations.uniqueExtractedURL(nextTo: emptyDotStem, pages: [1], fileExists: { _ in false }).lastPathComponent,
            "Document-p1.pdf"
        )
        let dotStem = URL(fileURLWithPath: "/tmp/..pdf")
        XCTAssertEqual(
            LeafspanPDFPageOperations.uniqueExtractedURL(nextTo: dotStem, pages: [1], fileExists: { _ in false }).lastPathComponent,
            "Document-p1.pdf"
        )
        let doubleDotStem = URL(fileURLWithPath: "/tmp/...pdf")
        XCTAssertEqual(
            LeafspanPDFPageOperations.uniqueExtractedURL(nextTo: doubleDotStem, pages: [1], fileExists: { _ in false }).lastPathComponent,
            "Document-p1.pdf"
        )
        let controlStem = URL(fileURLWithPath: "/tmp/Slide\nDeck\t1.pdf")
        XCTAssertEqual(
            LeafspanPDFPageOperations.uniqueExtractedURL(nextTo: controlStem, pages: [2], fileExists: { _ in false }).lastPathComponent,
            "Slide Deck 1-p2.pdf"
        )
    }

    func testCurrentPageRemappingAfterMoveAndDelete() {
        // Move forward: [1, 2, 3, 4] -> move 1 to 3 => [2, 3, 1, 4]
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterMove(1, fromOneBasedPage: 1, toOneBasedPage: 3), 3)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterMove(2, fromOneBasedPage: 1, toOneBasedPage: 3), 1)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterMove(3, fromOneBasedPage: 1, toOneBasedPage: 3), 2)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterMove(4, fromOneBasedPage: 1, toOneBasedPage: 3), 4)

        // Move backward: [1, 2, 3, 4] -> move 4 to 2 => [1, 4, 2, 3]
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterMove(1, fromOneBasedPage: 4, toOneBasedPage: 2), 1)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterMove(2, fromOneBasedPage: 4, toOneBasedPage: 2), 3)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterMove(3, fromOneBasedPage: 4, toOneBasedPage: 2), 4)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterMove(4, fromOneBasedPage: 4, toOneBasedPage: 2), 2)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterMove(2, fromOneBasedPage: 2, toOneBasedPage: 2), 2)

        // Delete earlier, current, and later pages across a 4-page PDF (3 remaining)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterDelete(3, deletedOneBasedPage: 1, remainingPageCount: 3), 2)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterDelete(3, deletedOneBasedPage: 3, remainingPageCount: 3), 3)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterDelete(4, deletedOneBasedPage: 4, remainingPageCount: 3), 3)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterDelete(2, deletedOneBasedPage: 4, remainingPageCount: 3), 2)
        XCTAssertEqual(LeafspanPDFPageOperations.pageNumberAfterDelete(1, deletedOneBasedPage: 1, remainingPageCount: 1), 1)
    }

    func testBookmarkToggleAndRebasing() {
        var bookmarks: [LeafspanPDFBookmark] = []
        bookmarks = LeafspanPDFPageOperations.toggleBookmark(bookmarks, page: 2, label: "Midterm", createdAt: 100)
        bookmarks = LeafspanPDFPageOperations.toggleBookmark(bookmarks, page: 5, label: "Formula", createdAt: 200)
        XCTAssertEqual(bookmarks.map(\.pageNumber), [2, 5])

        // Insert after page 2 -> page 5 shifts to 6, page 2 stays 2
        bookmarks = LeafspanPDFPageOperations.bookmarksAfterInsert(in: bookmarks, afterOneBasedPage: 2)
        XCTAssertEqual(bookmarks.map(\.pageNumber), [2, 6])

        // Move page 2 to page 6 -> page 6 shifts to 5, former 2 becomes 6
        bookmarks = LeafspanPDFPageOperations.bookmarksAfterMove(in: bookmarks, fromOneBasedPage: 2, toOneBasedPage: 6)
        XCTAssertEqual(bookmarks.map(\.pageNumber), [5, 6])
        XCTAssertEqual(bookmarks.first(where: { $0.pageNumber == 6 })?.label, "Midterm")

        // Delete page 5 -> removes page 5, shifts page 6 down to 5
        bookmarks = LeafspanPDFPageOperations.bookmarksAfterDelete(in: bookmarks, deletedOneBasedPage: 5)
        XCTAssertEqual(bookmarks.map(\.pageNumber), [5])
        XCTAssertEqual(bookmarks.first?.label, "Midterm")

        // Toggle off
        bookmarks = LeafspanPDFPageOperations.toggleBookmark(bookmarks, page: 5)
        XCTAssertTrue(bookmarks.isEmpty)
    }

    func testBookmarkStoreRoundTrip() {
        let suiteName = "leafspan.pdf.bookmarks.test.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("Failed to create isolated UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LeafspanPDFBookmarkStore(defaults: defaults)
        let pdfURL = URL(fileURLWithPath: "/tmp/Textbook.pdf")
        XCTAssertTrue(store.loadBookmarks(for: pdfURL).isEmpty)

        let items = [
            LeafspanPDFBookmark(pageNumber: 7, label: "Theorem 1", createdAt: 10),
            LeafspanPDFBookmark(pageNumber: 1, label: nil, createdAt: 20)
        ]
        store.saveBookmarks(items, for: pdfURL)
        let loaded = store.loadBookmarks(for: pdfURL)
        XCTAssertEqual(loaded.map(\.pageNumber), [1, 7])
        XCTAssertEqual(loaded.last?.label, "Theorem 1")

        store.saveBookmarks([], for: pdfURL)
        XCTAssertTrue(store.loadBookmarks(for: pdfURL).isEmpty)
    }

    func testLockedPDFRejectsAllPageMutationsAndExtraction() throws {
        let doc = makePDF(pageCount: 3)
        guard let encryptedData = doc.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: "owner-secret",
            PDFDocumentWriteOption.userPasswordOption: "user-secret"
        ]),
              let locked = PDFDocument(data: encryptedData) else {
            return XCTFail("Failed to create locked PDF")
        }
        XCTAssertTrue(locked.isLocked)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-locked-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let outURL = tempDir.appendingPathComponent("out.pdf")

        XCTAssertFalse(LeafspanPDFPageOperations.rotatePage(locked, at: 0, clockwise: true))
        XCTAssertNil(LeafspanPDFPageOperations.insertBlankPage(in: locked, after: 0))
        XCTAssertFalse(LeafspanPDFPageOperations.deletePage(in: locked, at: 0))
        XCTAssertFalse(LeafspanPDFPageOperations.movePage(in: locked, from: 0, to: 1))
        XCTAssertFalse(LeafspanPDFPageOperations.extractPages(from: locked, oneBasedPages: [1], to: outURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outURL.path))
    }

    func testExtractPagesRejectsSymlinkAndAvoidsEvictedCloudPlaceholders() throws {
        let doc = makePDF(pageCount: 3)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-safe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourcePDF = tempDir.appendingPathComponent("Deck.pdf")
        let evictedFirst = tempDir.appendingPathComponent(".Deck-p2.pdf.icloud")
        try Data("evicted".utf8).write(to: evictedFirst)

        let nextAvailable = LeafspanPDFPageOperations.uniqueExtractedURL(nextTo: sourcePDF, pages: [2])
        XCTAssertEqual(nextAvailable.lastPathComponent, "Deck-p2-2.pdf")

        let realTarget = tempDir.appendingPathComponent("Real.pdf")
        let symlinkTarget = tempDir.appendingPathComponent("Alias.pdf")
        try FileManager.default.createSymbolicLink(at: symlinkTarget, withDestinationURL: realTarget)

        XCTAssertFalse(LeafspanPDFPageOperations.extractPages(from: doc, oneBasedPages: [1], to: symlinkTarget))
        XCTAssertFalse(FileManager.default.fileExists(atPath: realTarget.path))
    }

    func testBookmarkStoreMigrateAndPruneAcrossRenameMoveAndDelete() {
        let suiteName = "leafspan.pdf.bookmarks.migrate.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("Failed to create isolated UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LeafspanPDFBookmarkStore(defaults: defaults)
        let workspaceRoot = URL(fileURLWithPath: "/tmp/WorkspaceA")
        let otherRoot = URL(fileURLWithPath: "/tmp/WorkspaceB")

        let fileA = workspaceRoot.appendingPathComponent("Papers/Lecture1.pdf")
        let folderPDF = workspaceRoot.appendingPathComponent("Course/Week1/Slides.pdf")
        let otherPDF = otherRoot.appendingPathComponent("Papers/Lecture1.pdf")

        store.saveBookmarks([LeafspanPDFBookmark(pageNumber: 3, label: "Intro", createdAt: 1)], for: fileA)
        store.saveBookmarks([LeafspanPDFBookmark(pageNumber: 9, label: "Summary", createdAt: 2)], for: folderPDF)
        store.saveBookmarks([LeafspanPDFBookmark(pageNumber: 4, label: "Other", createdAt: 3)], for: otherPDF)

        // Single-file rename
        let renamedFileA = workspaceRoot.appendingPathComponent("Papers/Lecture1-v2.pdf")
        store.migrateBookmarks(fromPath: fileA.path, toPath: renamedFileA.path)
        XCTAssertTrue(store.loadBookmarks(for: fileA).isEmpty)
        XCTAssertEqual(store.loadBookmarks(for: renamedFileA).map(\.pageNumber), [3])
        XCTAssertEqual(store.loadBookmarks(for: renamedFileA).first?.label, "Intro")

        // Folder move rebases nested PDFs without touching sibling workspace
        let oldFolder = workspaceRoot.appendingPathComponent("Course")
        let newFolder = workspaceRoot.appendingPathComponent("Archive/Course")
        let movedFolderPDF = newFolder.appendingPathComponent("Week1/Slides.pdf")
        store.migrateBookmarks(fromPath: oldFolder.path, toPath: newFolder.path)
        XCTAssertTrue(store.loadBookmarks(for: folderPDF).isEmpty)
        XCTAssertEqual(store.loadBookmarks(for: movedFolderPDF).map(\.pageNumber), [9])
        XCTAssertEqual(store.loadBookmarks(for: otherPDF).map(\.pageNumber), [4])

        // Delete removes matching bookmarks
        store.migrateBookmarks(fromPath: renamedFileA.path, toPath: nil)
        XCTAssertTrue(store.loadBookmarks(for: renamedFileA).isEmpty)

        // Stale pruning scopes strictly to workspaceRoot
        let stalePDF = workspaceRoot.appendingPathComponent("Deleted.pdf")
        store.saveBookmarks([LeafspanPDFBookmark(pageNumber: 2, label: "Stale", createdAt: 4)], for: stalePDF)
        let removed = store.pruneStaleBookmarks(
            workspaceRoot: workspaceRoot,
            validDocumentPaths: [movedFolderPDF.standardizedFileURL.path]
        )
        XCTAssertEqual(removed, 1)
        XCTAssertTrue(store.loadBookmarks(for: stalePDF).isEmpty)
        XCTAssertEqual(store.loadBookmarks(for: movedFolderPDF).map(\.pageNumber), [9])
        XCTAssertEqual(store.loadBookmarks(for: otherPDF).map(\.pageNumber), [4])
    }

    func testExtractPagesStripsTransientOverlaysAndPreservesUserAnnotations() throws {
        let doc = makePDF(pageCount: 2)
        guard let page1 = doc.page(at: 0) else {
            return XCTFail("Missing page 1")
        }

        let userHighlight = PDFAnnotation(
            bounds: CGRect(x: 20, y: 20, width: 100, height: 24),
            forType: .highlight,
            withProperties: nil
        )
        userHighlight.contents = "Keep me"
        page1.addAnnotation(userHighlight)

        let citedOverlay = PDFAnnotation(
            bounds: CGRect(x: 20, y: 60, width: 100, height: 24),
            forType: .highlight,
            withProperties: nil
        )
        citedOverlay.userName = "\(LeafspanPDFAnnotationInterop.citedRegionPrefix)note:1"
        page1.addAnnotation(citedOverlay)

        let sidecarOverlay = PDFAnnotation(
            bounds: CGRect(x: 20, y: 100, width: 100, height: 24),
            forType: .highlight,
            withProperties: nil
        )
        sidecarOverlay.userName = "\(LeafspanPDFAnnotationInterop.sidecarOverlayPrefix)overlay-1"
        page1.addAnnotation(sidecarOverlay)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-strip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outURL = tempDir.appendingPathComponent("CleanExtract.pdf")
        XCTAssertTrue(LeafspanPDFPageOperations.extractPages(from: doc, oneBasedPages: [1], to: outURL))

        // Source page must keep its transient overlays intact
        XCTAssertEqual(page1.annotations.count, 3)

        let extracted = try XCTUnwrap(PDFDocument(url: outURL))
        let extractedPage1 = try XCTUnwrap(extracted.page(at: 0))
        let remainingNames = extractedPage1.annotations.compactMap(\.userName)
        XCTAssertFalse(remainingNames.contains { $0.hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix) })
        XCTAssertFalse(remainingNames.contains { $0.hasPrefix(LeafspanPDFAnnotationInterop.sidecarOverlayPrefix) })
        XCTAssertTrue(extractedPage1.annotations.contains { $0.contents == "Keep me" })
    }

    func testWriteExtractedPDFDataRefusesExistingFileAndExtractToUniqueSiblingSkipsCollision() throws {
        let doc = makePDF(pageCount: 2)
        let pdfData = try XCTUnwrap(LeafspanPDFPageOperations.extractedPDFData(from: doc, oneBasedPages: [2]))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-excl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourcePDF = tempDir.appendingPathComponent("Deck.pdf")
        let existingExtract = tempDir.appendingPathComponent("Deck-p2.pdf")
        let sentinel = Data("%PDF-existing-sentinel".utf8)
        try sentinel.write(to: existingExtract)

        XCTAssertFalse(LeafspanPDFPageOperations.writeExtractedPDFData(pdfData, to: existingExtract))
        XCTAssertEqual(try Data(contentsOf: existingExtract), sentinel)

        let writtenURL = try XCTUnwrap(
            LeafspanPDFPageOperations.extractPagesToUniqueSibling(
                pdfData: pdfData,
                nextTo: sourcePDF,
                pages: [2]
            )
        )
        XCTAssertEqual(writtenURL.lastPathComponent, "Deck-p2-2.pdf")
        XCTAssertEqual(PDFDocument(url: writtenURL)?.pageCount, 1)
    }
}
