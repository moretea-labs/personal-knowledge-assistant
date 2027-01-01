import Foundation
import XCTest
@testable import LeafspanShared

final class DocumentTrashManagerTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanDocTrashTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testMoveToTrashAndRestoreMarkdownFile() throws {
        let folder = tempRoot.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let noteURL = folder.appendingPathComponent("Draft.md")
        try Data("# Hello\nBody".utf8).write(to: noteURL)

        let trashed = try LeafspanDocumentTrashManager.moveToTrash(
            itemURL: noteURL,
            kind: .markdown,
            workspaceRoot: tempRoot
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))
        XCTAssertEqual(trashed.record.originalRelativePath, "Notes/Draft.md")
        XCTAssertEqual(trashed.record.kind, .markdown)
        XCTAssertFalse(trashed.record.isDirectory)
        XCTAssertGreaterThan(trashed.record.byteSize, 0)

        let list = LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot)
        XCTAssertEqual(list.map(\.id), [trashed.id])

        let restored = try LeafspanDocumentTrashManager.restore(trashed.id, workspaceRoot: tempRoot)
        XCTAssertFalse(restored.disambiguated)
        XCTAssertEqual(restored.restoredRelativePath, "Notes/Draft.md")
        XCTAssertEqual(try String(contentsOf: restored.restoredURL, encoding: .utf8), "# Hello\nBody")
        XCTAssertTrue(LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot).isEmpty)
    }

    func testRestoreDisambiguatesWhenOriginalPathExists() throws {
        let noteURL = tempRoot.appendingPathComponent("Plan.md")
        try Data("Original".utf8).write(to: noteURL)

        let trashed = try LeafspanDocumentTrashManager.moveToTrash(
            itemURL: noteURL,
            kind: .markdown,
            workspaceRoot: tempRoot
        )
        try Data("New file".utf8).write(to: noteURL)

        let restored = try LeafspanDocumentTrashManager.restore(trashed.id, workspaceRoot: tempRoot)
        XCTAssertTrue(restored.disambiguated)
        XCTAssertEqual(restored.restoredRelativePath, "Plan-restored-1.md")
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "New file")
        XCTAssertEqual(try String(contentsOf: restored.restoredURL, encoding: .utf8), "Original")
    }

    func testMoveToTrashAndRestoreLeafnotePackageDirectory() throws {
        let pkgURL = tempRoot.appendingPathComponent("Sketch.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: pkgURL, withIntermediateDirectories: true)
        let manifest = pkgURL.appendingPathComponent("manifest.json")
        try Data("{\"pages\":[]}".utf8).write(to: manifest)

        let trashed = try LeafspanDocumentTrashManager.moveToTrash(
            itemURL: pkgURL,
            kind: .handwritten,
            workspaceRoot: tempRoot
        )
        XCTAssertTrue(trashed.record.isDirectory)
        XCTAssertEqual(trashed.record.kind, .handwritten)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pkgURL.path))

        let restored = try LeafspanDocumentTrashManager.restore(trashed.id, workspaceRoot: tempRoot)
        XCTAssertEqual(restored.restoredRelativePath, "Sketch.leafnote")
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.path))
    }

    func testPermanentlyDeleteAndEmptyTrash() throws {
        let a = tempRoot.appendingPathComponent("A.md")
        let b = tempRoot.appendingPathComponent("B.md")
        try Data("A".utf8).write(to: a)
        try Data("B".utf8).write(to: b)

        let ta = try LeafspanDocumentTrashManager.moveToTrash(itemURL: a, kind: .markdown, workspaceRoot: tempRoot)
        _ = try LeafspanDocumentTrashManager.moveToTrash(itemURL: b, kind: .markdown, workspaceRoot: tempRoot)

        try LeafspanDocumentTrashManager.permanentlyDelete(ta.id, workspaceRoot: tempRoot)
        XCTAssertEqual(LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot).count, 1)

        let emptied = try LeafspanDocumentTrashManager.emptyTrash(workspaceRoot: tempRoot)
        XCTAssertEqual(emptied, 1)
        XCTAssertTrue(LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot).isEmpty)
    }

    func testRejectsProtectedLeafspanPathAndSymlink() throws {
        let metaDir = tempRoot.appendingPathComponent(".leafspan", isDirectory: true)
        try FileManager.default.createDirectory(at: metaDir, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try LeafspanDocumentTrashManager.moveToTrash(
                itemURL: metaDir,
                kind: .folder,
                workspaceRoot: tempRoot
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentTrashError, .protectedPath)
        }

        let target = tempRoot.appendingPathComponent("Real.md")
        try Data("real".utf8).write(to: target)
        let link = tempRoot.appendingPathComponent("Link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertThrowsError(
            try LeafspanDocumentTrashManager.moveToTrash(
                itemURL: link,
                kind: .markdown,
                workspaceRoot: tempRoot
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentTrashError, .symbolicLinkNotAllowed)
        }
    }

    func testLockedRelativePathsPersistAcrossTrashRestoreAndLegacyDecode() throws {
        // 1. Single locked file disambiguated on restore preserves [""] lock marker.
        let noteURL = tempRoot.appendingPathComponent("Secret.md")
        try Data("Top secret".utf8).write(to: noteURL)
        let trashedNote = try LeafspanDocumentTrashManager.moveToTrash(
            itemURL: noteURL,
            kind: .markdown,
            workspaceRoot: tempRoot,
            lockedRelativePaths: ["", "../escape.md", "/abs.md", ""]
        )
        XCTAssertTrue(trashedNote.record.hasLockedContent)
        XCTAssertEqual(trashedNote.record.lockedRelativePaths, [""])

        let listed = LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot)
        XCTAssertEqual(listed.first?.record.lockedRelativePaths, [""])
        XCTAssertTrue(listed.first?.record.hasLockedContent == true)

        try Data("New unrelated note".utf8).write(to: noteURL)
        let restoredNote = try LeafspanDocumentTrashManager.restore(trashedNote.id, workspaceRoot: tempRoot)
        XCTAssertTrue(restoredNote.disambiguated)
        XCTAssertEqual(restoredNote.restoredRelativePath, "Secret-restored-1.md")
        XCTAssertEqual(restoredNote.lockedRelativePaths, [""])

        // 2. Folder with nested locked note preserves nested relative lock path on disambiguated restore.
        let vault = tempRoot.appendingPathComponent("Vault", isDirectory: true)
        let sub = vault.appendingPathComponent("Sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data("Diary".utf8).write(to: sub.appendingPathComponent("Diary.md"))
        try Data("Public".utf8).write(to: vault.appendingPathComponent("Public.md"))

        let trashedVault = try LeafspanDocumentTrashManager.moveToTrash(
            itemURL: vault,
            kind: .folder,
            workspaceRoot: tempRoot,
            lockedRelativePaths: ["Sub/Diary.md", "./Sub/Diary.md", "../outside.md"]
        )
        XCTAssertEqual(trashedVault.record.lockedRelativePaths, ["Sub/Diary.md"])

        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let restoredVault = try LeafspanDocumentTrashManager.restore(trashedVault.id, workspaceRoot: tempRoot)
        XCTAssertTrue(restoredVault.disambiguated)
        XCTAssertEqual(restoredVault.restoredRelativePath, "Vault-restored-1")
        XCTAssertEqual(restoredVault.lockedRelativePaths, ["Sub/Diary.md"])

        // 3. Legacy manifest JSON without lockedRelativePaths decodes cleanly.
        let legacyJSON = """
        {
          "byteSize" : 12,
          "id" : "legacy-1",
          "isDirectory" : false,
          "itemName" : "Legacy.md",
          "kind" : "markdown",
          "originalRelativePath" : "Legacy.md",
          "trashedAt" : "2026-12-28T00:00:00Z"
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedLegacy = try decoder.decode(LeafspanTrashedDocumentRecord.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.lockedRelativePaths, [])
        XCTAssertFalse(decodedLegacy.hasLockedContent)
    }

    func testRejectsNestedEvictedPlaceholdersAndSymlinksOnMoveAndRestore() throws {
        // 1. Folder containing an evicted .icloud placeholder cannot be moved to trash.
        let folderWithEvicted = tempRoot.appendingPathComponent("CloudFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: folderWithEvicted, withIntermediateDirectories: true)
        try Data("ok".utf8).write(to: folderWithEvicted.appendingPathComponent("Ready.md"))
        try Data("stub".utf8).write(to: folderWithEvicted.appendingPathComponent(".Pending.md.icloud"))

        XCTAssertThrowsError(
            try LeafspanDocumentTrashManager.moveToTrash(
                itemURL: folderWithEvicted,
                kind: .folder,
                workspaceRoot: tempRoot
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentTrashError, .cloudPlaceholderNotDownloaded)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: folderWithEvicted.path))
        XCTAssertTrue(LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot).isEmpty)

        // 2. .leafnote package containing a nested dangling symlink cannot be moved to trash.
        let pkgWithSymlink = tempRoot.appendingPathComponent("BadSketch.leafnote", isDirectory: true)
        let layersDir = pkgWithSymlink.appendingPathComponent("layers", isDirectory: true)
        try FileManager.default.createDirectory(at: layersDir, withIntermediateDirectories: true)
        try Data("{\"pages\":[]}".utf8).write(to: pkgWithSymlink.appendingPathComponent("document.json"))
        try FileManager.default.createSymbolicLink(
            at: layersDir.appendingPathComponent("escape.bin"),
            withDestinationURL: tempRoot.appendingPathComponent("nonexistent-target.bin")
        )

        XCTAssertThrowsError(
            try LeafspanDocumentTrashManager.moveToTrash(
                itemURL: pkgWithSymlink,
                kind: .handwritten,
                workspaceRoot: tempRoot
            )
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentTrashError, .symbolicLinkNotAllowed)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: pkgWithSymlink.path))
        XCTAssertTrue(LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempRoot).isEmpty)

        // 3. Clean .leafnote package measures non-zero byteSize and rejects restore if nested file becomes evicted or symlinked in trash.
        let cleanPkg = tempRoot.appendingPathComponent("ValidSketch.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: cleanPkg, withIntermediateDirectories: true)
        try Data("{\"pages\":[{\"id\":\"p1\"}]}".utf8).write(to: cleanPkg.appendingPathComponent("document.json"))
        let trashedPkg = try LeafspanDocumentTrashManager.moveToTrash(
            itemURL: cleanPkg,
            kind: .handwritten,
            workspaceRoot: tempRoot
        )
        XCTAssertGreaterThan(trashedPkg.record.byteSize, 0)

        let trashedPlaceholder = trashedPkg.trashedItemURL.appendingPathComponent(".layer1.bin.icloud")
        try Data("evicted".utf8).write(to: trashedPlaceholder)
        XCTAssertThrowsError(
            try LeafspanDocumentTrashManager.restore(trashedPkg.id, workspaceRoot: tempRoot)
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentTrashError, .cloudPlaceholderNotDownloaded)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cleanPkg.path))

        try FileManager.default.removeItem(at: trashedPlaceholder)
        let trashedSymlink = trashedPkg.trashedItemURL.appendingPathComponent("nested-link")
        try FileManager.default.createSymbolicLink(
            at: trashedSymlink,
            withDestinationURL: tempRoot.appendingPathComponent("outside")
        )
        XCTAssertThrowsError(
            try LeafspanDocumentTrashManager.restore(trashedPkg.id, workspaceRoot: tempRoot)
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentTrashError, .symbolicLinkNotAllowed)
        }

        try FileManager.default.removeItem(at: trashedSymlink)
        let restored = try LeafspanDocumentTrashManager.restore(trashedPkg.id, workspaceRoot: tempRoot)
        XCTAssertEqual(restored.restoredRelativePath, "ValidSketch.leafnote")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cleanPkg.appendingPathComponent("document.json").path))
    }

    func testPurgeExpiredRemovesOnlyItemsOlderThanRetentionWindowAndComputesDaysRemaining() throws {
        let recent = tempRoot.appendingPathComponent("Recent.md")
        let expired = tempRoot.appendingPathComponent("Expired.md")
        try "recent".write(to: recent, atomically: true, encoding: .utf8)
        try "expired".write(to: expired, atomically: true, encoding: .utf8)

        let recentTrashed = try LeafspanDocumentTrashManager.moveToTrash(itemURL: recent, kind: .markdown, workspaceRoot: tempRoot)
        let expiredTrashed = try LeafspanDocumentTrashManager.moveToTrash(itemURL: expired, kind: .markdown, workspaceRoot: tempRoot)

        let now = Date()
        let oldDate = now.addingTimeInterval(-31 * LeafspanDocumentTrashManager.retentionSecondsPerDay)
        let expiredManifestURL = expiredTrashed.trashedItemURL.deletingLastPathComponent().appendingPathComponent("manifest.json")
        let oldRecord = LeafspanTrashedDocumentRecord(
            id: expiredTrashed.record.id,
            originalRelativePath: expiredTrashed.record.originalRelativePath,
            itemName: expiredTrashed.record.itemName,
            kind: expiredTrashed.record.kind,
            isDirectory: expiredTrashed.record.isDirectory,
            byteSize: expiredTrashed.record.byteSize,
            trashedAt: oldDate
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(oldRecord).write(to: expiredManifestURL, options: .atomic)

        XCTAssertTrue(oldRecord.isExpired(retentionDays: 30, now: now))
        XCTAssertEqual(oldRecord.daysRemaining(retentionDays: 30, now: now), 0)
        XCTAssertFalse(recentTrashed.record.isExpired(retentionDays: 30, now: now))
        XCTAssertEqual(recentTrashed.record.daysRemaining(retentionDays: 30, now: now), 30)

        let purgedCount = LeafspanDocumentTrashManager.purgeExpired(workspaceRoot: tempRoot, retentionDays: 30, now: now)
        XCTAssertEqual(purgedCount, 1)

        let remaining = LeafspanDocumentTrashManager.listTrashedDetailed(workspaceRoot: tempRoot)
        XCTAssertEqual(remaining.skippedCloudPlaceholderCount, 0)
        XCTAssertEqual(remaining.items.map(\.id), [recentTrashed.id])
    }

    func testListTrashedDetailedReportsEvictedCloudPlaceholderCount() throws {
        let note = tempRoot.appendingPathComponent("CloudDeleted.md")
        try "cloud".write(to: note, atomically: true, encoding: .utf8)
        let trashed = try LeafspanDocumentTrashManager.moveToTrash(itemURL: note, kind: .markdown, workspaceRoot: tempRoot)
        let entryDir = trashed.trashedItemURL.deletingLastPathComponent()
        try FileManager.default.removeItem(at: trashed.trashedItemURL)
        try Data().write(to: entryDir.appendingPathComponent(".CloudDeleted.md.icloud"))

        let listing = LeafspanDocumentTrashManager.listTrashedDetailed(workspaceRoot: tempRoot)
        XCTAssertTrue(listing.items.isEmpty)
        XCTAssertEqual(listing.skippedCloudPlaceholderCount, 1)
    }
}
