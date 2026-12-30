import Foundation
import LeafspanShared
import XCTest
@testable import Leafspan

final class LeafspanIPadLibraryDropTests: XCTestCase {
    private func makeTempWorkspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-drop-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testClassifyInternalMoveAndGuards() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let folderA = root.appendingPathComponent("FolderA", isDirectory: true)
        let folderB = root.appendingPathComponent("FolderB", isDirectory: true)
        let childFolder = folderA.appendingPathComponent("Child", isDirectory: true)
        let noteInRoot = root.appendingPathComponent("Note.md")

        XCTAssertEqual(
            IPadLibraryDropPolicy.classify(droppedURL: noteInRoot, destinationFolder: folderA, workspaceRoot: root),
            .move(sourceURL: noteInRoot)
        )
        // Same parent directory -> ignored
        XCTAssertEqual(
            IPadLibraryDropPolicy.classify(droppedURL: noteInRoot, destinationFolder: root, workspaceRoot: root),
            .ignored
        )
        // Dropping folder onto itself -> ignored
        XCTAssertEqual(
            IPadLibraryDropPolicy.classify(droppedURL: folderA, destinationFolder: folderA, workspaceRoot: root),
            .ignored
        )
        // Dropping folder into its own descendant -> ignored
        XCTAssertEqual(
            IPadLibraryDropPolicy.classify(droppedURL: folderA, destinationFolder: childFolder, workspaceRoot: root),
            .ignored
        )
        // Moving folder into sibling folder -> allowed
        XCTAssertEqual(
            IPadLibraryDropPolicy.classify(droppedURL: folderA, destinationFolder: folderB, workspaceRoot: root),
            .move(sourceURL: folderA)
        )
        // Same-parent and self-drop without trailing slash on destinationFolder -> ignored
        let folderANoSlash = URL(fileURLWithPath: folderA.path, isDirectory: false)
        let rootNoSlash = URL(fileURLWithPath: root.path, isDirectory: false)
        XCTAssertEqual(
            IPadLibraryDropPolicy.classify(droppedURL: noteInRoot, destinationFolder: rootNoSlash, workspaceRoot: rootNoSlash),
            .ignored
        )
        XCTAssertEqual(
            IPadLibraryDropPolicy.classify(droppedURL: folderA, destinationFolder: folderANoSlash, workspaceRoot: rootNoSlash),
            .ignored
        )
    }

    func testClassifyExternalFilesAndNonFileURLs() throws {
        let root = try makeTempWorkspace()
        let externalDir = try makeTempWorkspace()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: externalDir)
        }

        let externalPDF = externalDir.appendingPathComponent("Paper.pdf")
        let externalMD = externalDir.appendingPathComponent("Clip.md")
        let unsupported = externalDir.appendingPathComponent("Archive.zip")
        let webURL = URL(string: "https://example.com/file.pdf")!

        XCTAssertEqual(
            IPadLibraryDropPolicy.classify(droppedURL: externalPDF, destinationFolder: root, workspaceRoot: root),
            .importExternal(sourceURL: externalPDF)
        )
        XCTAssertEqual(
            IPadLibraryDropPolicy.classify(droppedURL: externalMD, destinationFolder: root, workspaceRoot: root),
            .importExternal(sourceURL: externalMD)
        )
        XCTAssertEqual(
            IPadLibraryDropPolicy.classify(droppedURL: unsupported, destinationFolder: root, workspaceRoot: root),
            .ignored
        )
        XCTAssertEqual(
            IPadLibraryDropPolicy.classify(droppedURL: webURL, destinationFolder: root, workspaceRoot: root),
            .ignored
        )
    }

    func testDeduplicatedURLsPreservesOrder() {
        let a = URL(fileURLWithPath: "/tmp/a.md")
        let aDup = URL(fileURLWithPath: "/tmp//a.md")
        let b = URL(fileURLWithPath: "/tmp/b.pdf")

        let deduped = IPadLibraryDropPolicy.deduplicatedURLs([a, aDup, b, b])
        XCTAssertEqual(deduped, [a, b])
    }

    func testSummaryToast() {
        XCTAssertNil(IPadLibraryDropPolicy.summaryToast(movedCount: 0, importedCount: 0, destinationName: "Inbox"))
        XCTAssertEqual(
            IPadLibraryDropPolicy.summaryToast(movedCount: 1, importedCount: 0, destinationName: "Inbox"),
            "Moved 1 item to Inbox"
        )
        XCTAssertEqual(
            IPadLibraryDropPolicy.summaryToast(movedCount: 0, importedCount: 2, destinationName: "All Files"),
            "Imported 2 items to All Files"
        )
        XCTAssertEqual(
            IPadLibraryDropPolicy.summaryToast(movedCount: 1, importedCount: 2, destinationName: "Study"),
            "Moved 1 and imported 2 items to Study"
        )
    }

    func testFallbackDocumentDetectsDirectoryKind() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let folderURL = root.appendingPathComponent("Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let noteURL = root.appendingPathComponent("Draft.md")
        try "# Draft".write(to: noteURL, atomically: true, encoding: .utf8)

        XCTAssertEqual(IPadLibraryDropPolicy.fallbackDocument(for: folderURL).kind, .folder)
        XCTAssertEqual(IPadLibraryDropPolicy.fallbackDocument(for: noteURL).kind, .markdown)
    }

    @MainActor
    func testImportDocumentWithSelectImmediatelyFalseKeepsLibrarySelection() throws {
        let root = try makeTempWorkspace()
        let externalDir = try makeTempWorkspace()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: externalDir)
        }

        let targetFolder = root.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: targetFolder, withIntermediateDirectories: true)
        let externalNote = externalDir.appendingPathComponent("Dropped.md")
        try "# Dropped".write(to: externalNote, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(root)
        coordinator.selectedDocument = nil

        let imported = coordinator.importDocument(
            from: externalNote,
            inDirectory: targetFolder,
            selectImmediately: false
        )
        XCTAssertNotNil(imported)
        XCTAssertNil(coordinator.selectedDocument)
        XCTAssertEqual(imported?.url.deletingLastPathComponent().standardizedFileURL, targetFolder.standardizedFileURL)
    }

    func testBatchMovableDocumentsIncludesFoldersAndOpenableFilesOnly() {
        let folder = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Projects"), kind: .folder)
        let note = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Note.md"), kind: .markdown)
        let pdf = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Paper.pdf"), kind: .pdf)
        let other = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Data.bin"), kind: .other)

        let movable = IPadLibraryBatchPolicy.movableDocuments(from: [folder, note, pdf, other])
        XCTAssertEqual(movable.map(\.id), [folder.id, note.id, pdf.id])
    }

    func testBatchDestinationFoldersExcludesSelectedFoldersAndTheirDescendants() {
        let selectedParent = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Projects"), kind: .folder)
        let nestedChild = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Projects/2026"), kind: .folder)
        let nestedGrandchild = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Projects/2026/Q4"), kind: .folder)
        let siblingSimilarPrefix = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Projects Archive"), kind: .folder)
        let otherFolder = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Inbox"), kind: .folder)
        let note = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Draft.md"), kind: .markdown)

        let destinations = IPadLibraryBatchPolicy.destinationFolders(
            from: [selectedParent, nestedChild, nestedGrandchild, siblingSimilarPrefix, otherFolder],
            excludingSelected: [selectedParent, note]
        )
        XCTAssertEqual(destinations.map(\.id), [siblingSimilarPrefix.id, otherFolder.id])
    }

    func testBatchFavoriteToastUsesActualChangedCount() {
        XCTAssertNil(IPadLibraryBatchPolicy.favoriteToast(changedCount: 0, unfavorited: false))
        XCTAssertNil(IPadLibraryBatchPolicy.favoriteToast(changedCount: 0, unfavorited: true))
        XCTAssertEqual(
            IPadLibraryBatchPolicy.favoriteToast(changedCount: 1, unfavorited: false),
            "Added 1 to Favorites"
        )
        XCTAssertEqual(
            IPadLibraryBatchPolicy.favoriteToast(changedCount: 2, unfavorited: true),
            "Removed 2 from Favorites"
        )
    }

    func testBatchDestinationFoldersExcludesCurrentFolderWhenAllItemsResideInsideIt() {
        let inbox = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Inbox"), kind: .folder)
        let archive = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Archive"), kind: .folder)
        let noteInInbox = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Inbox/A.md"), kind: .markdown)
        let noteInArchive = LeafspanDocument(url: URL(fileURLWithPath: "/tmp/ws/Archive/B.md"), kind: .markdown)

        let sameFolderDestinations = IPadLibraryBatchPolicy.destinationFolders(
            from: [inbox, archive],
            excludingSelected: [noteInInbox],
            currentFolder: inbox
        )
        XCTAssertEqual(sameFolderDestinations.map(\.id), [archive.id])

        let mixedDestinations = IPadLibraryBatchPolicy.destinationFolders(
            from: [inbox, archive],
            excludingSelected: [noteInInbox, noteInArchive],
            currentFolder: inbox
        )
        XCTAssertEqual(mixedDestinations.map(\.id), [inbox.id, archive.id])
    }

    func testBatchMoveAndDeleteToastsHandleSingularPluralAndPartialFailures() {
        XCTAssertNil(IPadLibraryBatchPolicy.moveToast(movedCount: 0, failedCount: 0))
        XCTAssertEqual(IPadLibraryBatchPolicy.moveToast(movedCount: 1, failedCount: 0), "Moved 1 item")
        XCTAssertEqual(IPadLibraryBatchPolicy.moveToast(movedCount: 3, failedCount: 0), "Moved 3 items")
        XCTAssertEqual(IPadLibraryBatchPolicy.moveToast(movedCount: 2, failedCount: 1), "Moved 2 items; 1 could not be moved")
        XCTAssertEqual(IPadLibraryBatchPolicy.moveToast(movedCount: 0, failedCount: 1), "1 item could not be moved")

        XCTAssertNil(IPadLibraryBatchPolicy.deleteToast(deletedCount: 0, failedCount: 0))
        XCTAssertEqual(IPadLibraryBatchPolicy.deleteToast(deletedCount: 1, failedCount: 0), "Moved 1 item to Recently Deleted")
        XCTAssertEqual(IPadLibraryBatchPolicy.deleteToast(deletedCount: 2, failedCount: 0), "Moved 2 items to Recently Deleted")
        XCTAssertEqual(IPadLibraryBatchPolicy.deleteToast(deletedCount: 2, failedCount: 1), "Moved 2 items to Recently Deleted; 1 could not be deleted")
        XCTAssertEqual(IPadLibraryBatchPolicy.deleteToast(deletedCount: 0, failedCount: 2), "2 items could not be deleted")
    }

    func testDroppedFeedbackToastSurfacesFailedImportsAndIgnoredDrops() {
        XCTAssertNil(IPadLibraryDropPolicy.droppedFeedbackToast(movedCount: 0, importedCount: 0, failedImportCount: 0, ignoredCount: 0, destinationName: "Inbox"))
        XCTAssertEqual(
            IPadLibraryDropPolicy.droppedFeedbackToast(movedCount: 0, importedCount: 0, failedImportCount: 1, ignoredCount: 0, destinationName: "Inbox"),
            "1 item could not be imported"
        )
        XCTAssertEqual(
            IPadLibraryDropPolicy.droppedFeedbackToast(movedCount: 0, importedCount: 0, failedImportCount: 2, ignoredCount: 1, destinationName: "Inbox"),
            "2 items could not be imported"
        )
        XCTAssertEqual(
            IPadLibraryDropPolicy.droppedFeedbackToast(movedCount: 0, importedCount: 0, failedImportCount: 0, ignoredCount: 1, destinationName: "Inbox"),
            "Item skipped (already here or unsupported)"
        )
        XCTAssertEqual(
            IPadLibraryDropPolicy.droppedFeedbackToast(movedCount: 0, importedCount: 0, failedImportCount: 0, ignoredCount: 3, destinationName: "Inbox"),
            "3 items skipped (already here or unsupported)"
        )
    }

    func testDisplayedShortNoteDocumentsStrictPathMatchingWhenRootKnown() {
        let root = URL(fileURLWithPath: "/tmp/ws")
        let now = Date()
        let folderANote = LeafspanShortNote(
            id: "FolderA/note.md",
            relativePath: "FolderA/note.md",
            title: "note",
            body: "A",
            previewText: "A",
            tags: [],
            isPinned: false,
            createdAt: now,
            modifiedAt: now,
            source: "quick-capture"
        )
        let folderBDoc = LeafspanDocument(
            url: URL(fileURLWithPath: "/tmp/ws/FolderB/note.md"),
            kind: .markdown
        )

        let resolved = IPadLibraryFeedControlsPolicy.displayedShortNoteDocuments(
            notes: [folderANote],
            documents: [folderBDoc],
            filter: .all,
            workspaceRoot: root,
            protectedPaths: []
        )
        XCTAssertTrue(resolved.isEmpty)
    }
}
