import AppKit
import LeafspanShared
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

    func testInvalidPDFFailureDoesNotPoisonRetryAfterFileIsRepaired() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Invalid-Retry-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }

        try Data("not a pdf".utf8).write(to: url)
        let first = await PDFDocumentLoading.load(url)
        guard case .failure(let failure) = first else {
            return XCTFail("Corrupt PDF data must not load successfully.")
        }
        XCTAssertEqual(failure, .invalidPDF)
        XCTAssertFalse(failure.message.isEmpty)

        let repaired = try makeDocument()
        let repairedData = try XCTUnwrap(repaired.dataRepresentation())
        try repairedData.write(to: url, options: .atomic)

        let second = await PDFDocumentLoading.load(url)
        guard case .success(let document) = second else {
            return XCTFail("A repaired PDF must be loadable on retry.")
        }
        XCTAssertEqual(document.pageCount, 2)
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

    func testProjectPDFToMindMapFailsFastForEvictedOrDatalessPDF() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Proj-Evicted-\(UUID().uuidString)")
        let pdfURL = dir.appendingPathComponent("CloudBook.pdf")
        var didOpen = false
        let result = PDFStudyExportHelper.projectPDFToMindMap(
            pdfURL: pdfURL,
            workspaceRoot: dir,
            baseName: "CloudBook - Mind Map",
            isEvicted: { _ in true },
            openDocument: { _ in
                didOpen = true
                return nil
            }
        )
        XCTAssertFalse(didOpen, "Evicted/dataless PDF must fail fast without calling PDFDocument(url:).")
        XCTAssertEqual(result, .failure(.cloudUnavailable))
    }

    func testProjectPDFToMindMapRejectsInvalidOrEmptyPDF() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Proj-Invalid-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appendingPathComponent("Corrupt.pdf")
        try Data("not a pdf".utf8).write(to: pdfURL)
        let corruptResult = PDFStudyExportHelper.projectPDFToMindMap(
            pdfURL: pdfURL,
            workspaceRoot: dir,
            baseName: "Corrupt - Mind Map",
            isEvicted: { _ in false }
        )
        XCTAssertEqual(corruptResult, .failure(.invalidPDF))

        let emptyResult = PDFStudyExportHelper.projectPDFToMindMap(
            pdfURL: pdfURL,
            workspaceRoot: dir,
            baseName: "Empty - Mind Map",
            isEvicted: { _ in false },
            openDocument: { _ in PDFDocument() }
        )
        XCTAssertEqual(emptyResult, .failure(.invalidPDF))
    }

    func testProjectPDFToMindMapWritesUniqueMarkdownFiles() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Proj-OK-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let doc = try makeDocument()
        let pdfURL = dir.appendingPathComponent("Guide.pdf")
        try XCTUnwrap(doc.dataRepresentation()).write(to: pdfURL)

        let first = PDFStudyExportHelper.projectPDFToMindMap(
            pdfURL: pdfURL,
            workspaceRoot: dir,
            baseName: "Guide - Mind Map",
            isEvicted: { _ in false }
        )
        guard case .success(let firstURL) = first else {
            return XCTFail("Expected first projection to succeed, got \(first)")
        }
        XCTAssertEqual(firstURL.lastPathComponent, "Guide - Mind Map.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstURL.path))

        let second = PDFStudyExportHelper.projectPDFToMindMap(
            pdfURL: pdfURL,
            workspaceRoot: dir,
            baseName: "Guide - Mind Map",
            isEvicted: { _ in false }
        )
        guard case .success(let secondURL) = second else {
            return XCTFail("Expected second projection to succeed, got \(second)")
        }
        XCTAssertEqual(secondURL.lastPathComponent, "Guide - Mind Map 2.md")
    }

    func testProjectPDFToMindMapAndWriteUniqueMarkdownSkipEvictedPlaceholdersAndSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Proj-Collision-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let doc = try makeDocument()
        let pdfURL = dir.appendingPathComponent("Guide.pdf")
        try XCTUnwrap(doc.dataRepresentation()).write(to: pdfURL)

        let evictedStub = dir.appendingPathComponent(".Guide - Mind Map.md.icloud")
        try Data("cloud-stub".utf8).write(to: evictedStub)
        let symlinkTarget = dir.appendingPathComponent("LinkedTarget.md")
        try Data("keep-target".utf8).write(to: symlinkTarget)
        let symlinkPath = dir.appendingPathComponent("Guide - Mind Map 2.md")
        try FileManager.default.createSymbolicLink(at: symlinkPath, withDestinationURL: symlinkTarget)

        let projected = PDFStudyExportHelper.projectPDFToMindMap(
            pdfURL: pdfURL,
            workspaceRoot: dir,
            baseName: "Guide - Mind Map",
            isEvicted: { _ in false }
        )
        guard case .success(let projectedURL) = projected else {
            return XCTFail("Expected projection to skip evicted placeholder and symlink, got \(projected)")
        }
        XCTAssertEqual(projectedURL.lastPathComponent, "Guide - Mind Map 3.md")
        XCTAssertEqual(try String(contentsOf: evictedStub, encoding: .utf8), "cloud-stub")
        XCTAssertEqual(try String(contentsOf: symlinkTarget, encoding: .utf8), "keep-target")
    }

    func testProjectPDFToMindMapIncludesLiveSidecarRecordsAndLocalizesSkeleton() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Proj-LiveSidecar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let doc = try makeDocument()
        let pdfURL = dir.appendingPathComponent("Guide.pdf")
        try XCTUnwrap(doc.dataRepresentation()).write(to: pdfURL)

        let liveSidecar = [
            LeafspanPDFStudyRecord(
                pdfKey: "Guide.pdf",
                page: 1,
                quote: "Live highlight",
                note: "Unsaved comment"
            )
        ]
        let zhWithSidecar = PDFStudyExportHelper.projectPDFToMindMap(
            pdfURL: pdfURL,
            workspaceRoot: dir,
            baseName: "Guide 思维导图",
            sidecarRecords: liveSidecar,
            language: .simplifiedChinese,
            isEvicted: { _ in false }
        )
        guard case .success(let zhURL) = zhWithSidecar else {
            return XCTFail("Expected ZH sidecar projection to succeed, got \(zhWithSidecar)")
        }
        let zhContent = try String(contentsOf: zhURL, encoding: .utf8)
        XCTAssertTrue(zhContent.contains("- [第 1 页](Guide.pdf#page=1)"))
        XCTAssertTrue(zhContent.contains("Live highlight"))
        XCTAssertTrue(zhContent.contains("Unsaved comment"))

        let jaEmpty = PDFStudyExportHelper.projectPDFToMindMap(
            pdfURL: pdfURL,
            workspaceRoot: dir,
            baseName: "Guide マインドマップ",
            sidecarRecords: [],
            language: .japanese,
            isEvicted: { _ in false }
        )
        guard case .success(let jaURL) = jaEmpty else {
            return XCTFail("Expected JA skeleton projection to succeed, got \(jaEmpty)")
        }
        let jaContent = try String(contentsOf: jaURL, encoding: .utf8)
        XCTAssertTrue(jaContent.contains("- 出典（[1 ページ](Guide.pdf#page=1)）"))
        XCTAssertTrue(jaContent.contains("- 重要なポイント"))
    }

    func testProjectAndSyncPDFMindMapOptionsAndCrossFolderRelativeLink() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pdf-mm-sync-\(UUID().uuidString)", isDirectory: true)
        let pdfDir = root.appendingPathComponent("papers", isDirectory: true)
        let mapDir = root.appendingPathComponent("maps", isDirectory: true)
        try FileManager.default.createDirectory(at: pdfDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: mapDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = pdfDir.appendingPathComponent("Guide.pdf")
        let mapURL = mapDir.appendingPathComponent("Guide Mind Map.md")
        let first = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "papers/Guide.pdf",
            page: 1,
            quote: "First highlight",
            note: "",
            color: .yellow,
            createdAt: Date(timeIntervalSince1970: 1_798_538_400)
        )
        let second = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "papers/Guide.pdf",
            page: 2,
            quote: "Second highlight",
            note: "Added later",
            color: .green,
            createdAt: Date(timeIntervalSince1970: 1_798_538_700)
        )
        let existing = "- Custom Outline\n"
        let sync1 = PDFStudyExportHelper.syncPDFAnnotationsToMindMap(
            existingMarkdown: existing,
            mindMapURL: mapURL,
            pdfURL: pdfURL,
            workspaceRoot: root,
            annotations: [first, second],
            options: LeafspanPDFMindMapProjectionOptions(maxQuoteLength: 80),
            language: .english
        )
        XCTAssertEqual(sync1.addedCount, 2)
        XCTAssertTrue(sync1.markdown.contains("../papers/Guide.pdf#page=1"))
        XCTAssertTrue(sync1.markdown.contains("../papers/Guide.pdf#page=2"))
        XCTAssertTrue(sync1.markdown.contains("Added later"))

        let sync2 = PDFStudyExportHelper.syncPDFAnnotationsToMindMap(
            existingMarkdown: sync1.markdown,
            mindMapURL: mapURL,
            pdfURL: pdfURL,
            workspaceRoot: root,
            annotations: [first, second],
            language: .english
        )
        XCTAssertEqual(sync2.addedCount, 0)
    }

    func testEligibleMarkdownMindMapTargetAndFileSyncGuardPreserveNonEmptyNote() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("macos-mm-sync-guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Guide.pdf")
        let leafnoteURL = root.appendingPathComponent("Board.leafnote")
        XCTAssertFalse(LeafspanPDFMindMapProjector.isEligibleMarkdownMindMapTarget(leafnoteURL))

        let noteURL = root.appendingPathComponent("Study.md")
        try "- User Notes\n".write(to: noteURL, atomically: true, encoding: .utf8)
        let rec = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "Guide.pdf",
            page: 4,
            quote: "Key finding",
            note: "",
            color: .yellow,
            createdAt: Date(timeIntervalSince1970: 1_798_538_400)
        )

        XCTAssertThrowsError(
            try LeafspanPDFMindMapProjector.syncAnnotationsToFile(
                mindMapURL: noteURL,
                pdfURL: pdfURL,
                workspaceRoot: root,
                annotations: [rec],
                isEvicted: { _ in true }
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanPDFMindMapSyncError, .cloudPlaceholderNotDownloaded)
        }
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "- User Notes\n")
    }
}
