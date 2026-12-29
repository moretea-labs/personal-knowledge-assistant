import Foundation
import XCTest
@testable import LeafspanShared

final class DocumentVersionHistoryTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-vh-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testRecordSnapshotDeduplicatesAndPrunesOldest() throws {
        let doc = tempRoot.appendingPathComponent("Notes.md")
        try "v1".write(to: doc, atomically: true, encoding: .utf8)

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try LeafspanDocumentVersionHistory.recordSnapshot(
            for: doc,
            workspaceRoot: tempRoot,
            label: "Initial",
            now: t0,
            maxSnapshotsPerDocument: 2
        )
        XCTAssertNotNil(first)
        XCTAssertEqual(first?.label, "Initial")

        // Same content should deduplicate
        let dup = try LeafspanDocumentVersionHistory.recordSnapshot(
            for: doc,
            workspaceRoot: tempRoot,
            now: t0.addingTimeInterval(10),
            maxSnapshotsPerDocument: 2
        )
        XCTAssertNil(dup)

        try "v2".write(to: doc, atomically: true, encoding: .utf8)
        let second = try LeafspanDocumentVersionHistory.recordSnapshot(
            for: doc,
            workspaceRoot: tempRoot,
            now: t0.addingTimeInterval(60),
            maxSnapshotsPerDocument: 2
        )
        XCTAssertNotNil(second)

        try "v3".write(to: doc, atomically: true, encoding: .utf8)
        let third = try LeafspanDocumentVersionHistory.recordSnapshot(
            for: doc,
            workspaceRoot: tempRoot,
            now: t0.addingTimeInterval(120),
            maxSnapshotsPerDocument: 2
        )
        XCTAssertNotNil(third)

        let versions = LeafspanDocumentVersionHistory.listVersions(for: doc, workspaceRoot: tempRoot)
        XCTAssertEqual(versions.count, 2)
        XCTAssertEqual(versions.first?.id, third?.id)
        XCTAssertEqual(versions.last?.id, second?.id)
    }

    func testListVersionsMergesLocalSnapshotsConflictCopiesAndResolvedArchives() throws {
        let doc = tempRoot.appendingPathComponent("Draft.md")
        try "current content".write(to: doc, atomically: true, encoding: .utf8)

        let snapTime = Date(timeIntervalSince1970: 1_700_000_100)
        _ = try LeafspanDocumentVersionHistory.recordSnapshot(
            for: doc,
            workspaceRoot: tempRoot,
            label: "Checkpoint",
            now: snapTime
        )

        // Sibling conflict copy
        let conflictCopy = tempRoot.appendingPathComponent("Draft (Conflict 2026-12-27 10-00-00).md")
        try "conflict content".write(to: conflictCopy, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: snapTime.addingTimeInterval(120)],
            ofItemAtPath: conflictCopy.path
        )

        // Archived resolved conflict copy
        let archiveDir = tempRoot.appendingPathComponent(
            LeafspanCloudConflictDetector.resolvedArchiveDirectoryName,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: archiveDir, withIntermediateDirectories: true)
        let archivedCopy = archiveDir.appendingPathComponent("Draft (Conflict 2026-12-26 09-00-00).md")
        try "archived content".write(to: archivedCopy, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: snapTime.addingTimeInterval(-120)],
            ofItemAtPath: archivedCopy.path
        )

        let versions = LeafspanDocumentVersionHistory.listVersions(for: doc, workspaceRoot: tempRoot)
        XCTAssertEqual(versions.count, 3)
        XCTAssertEqual(versions[0].source, .conflictCopy)
        XCTAssertEqual(versions[1].source, .localSnapshot)
        XCTAssertEqual(versions[2].source, .resolvedConflictArchive)
        XCTAssertFalse(versions[0].isDeletable)
        XCTAssertTrue(versions[1].isDeletable)
        XCTAssertFalse(versions[2].isDeletable)
    }

    func testLoadDiffReturnsLineDiffAndHandlesBinary() throws {
        let doc = tempRoot.appendingPathComponent("Plan.md")
        try "line 1\nline 2\nline 3".write(to: doc, atomically: true, encoding: .utf8)
        let snap = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(for: doc, workspaceRoot: tempRoot)
        )

        try "line 1\nline 2 updated\nline 3".write(to: doc, atomically: true, encoding: .utf8)

        let diff = LeafspanDocumentVersionHistory.loadDiff(currentURL: doc, versionEntry: snap)
        guard case .text(let lines) = diff else {
            return XCTFail("Expected text diff")
        }
        XCTAssertTrue(lines.contains { $0.kind == .removed && $0.text == "line 2 updated" })
        XCTAssertTrue(lines.contains { $0.kind == .added && $0.text == "line 2" })

        let binURL = tempRoot.appendingPathComponent("blob.bin")
        try Data([0xFF, 0xFE, 0x00, 0x80]).write(to: binURL)
        let binEntry = LeafspanDocumentVersionEntry(
            id: "bin:1",
            source: .localSnapshot,
            displayDate: Date(),
            versionURL: binURL
        )
        XCTAssertEqual(
            LeafspanDocumentVersionHistory.loadDiff(currentURL: doc, versionEntry: binEntry),
            .binaryOrUnavailable
        )
    }

    func testRestoreCreatesSafetySnapshotBeforeOverwriting() throws {
        let doc = tempRoot.appendingPathComponent("Journal.md")
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        try "original version".write(to: doc, atomically: true, encoding: .utf8)
        let originalSnap = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(for: doc, workspaceRoot: tempRoot, now: t0)
        )

        try "newer edited version".write(to: doc, atomically: true, encoding: .utf8)

        let result = try LeafspanDocumentVersionHistory.restoreVersion(
            originalSnap,
            to: doc,
            workspaceRoot: tempRoot,
            now: t0.addingTimeInterval(60)
        )

        XCTAssertEqual(try String(contentsOf: doc, encoding: .utf8), "original version")
        XCTAssertNotNil(result.safetySnapshot)
        XCTAssertEqual(result.safetySnapshot?.label, "Before Restore")
        XCTAssertEqual(
            try String(contentsOf: XCTUnwrap(result.safetySnapshot?.versionURL), encoding: .utf8),
            "newer edited version"
        )
    }

    func testDeleteSnapshotRemovesLocalAndRefusesNonLocal() throws {
        let doc = tempRoot.appendingPathComponent("Spec.md")
        try "alpha".write(to: doc, atomically: true, encoding: .utf8)
        let snap = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(for: doc, workspaceRoot: tempRoot)
        )

        let conflictCopy = tempRoot.appendingPathComponent("Spec (Conflict 2026-12-27 11-00-00).md")
        try "beta".write(to: conflictCopy, atomically: true, encoding: .utf8)
        let conflictEntry = try XCTUnwrap(
            LeafspanDocumentVersionHistory.listVersions(for: doc, workspaceRoot: tempRoot)
                .first { $0.source == .conflictCopy }
        )

        XCTAssertThrowsError(
            try LeafspanDocumentVersionHistory.deleteSnapshot(conflictEntry, for: doc, workspaceRoot: tempRoot)
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentVersionHistoryError, .deleteNotAllowedForSource)
        }

        try LeafspanDocumentVersionHistory.deleteSnapshot(snap, for: doc, workspaceRoot: tempRoot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: snap.versionURL.path))
        let remaining = LeafspanDocumentVersionHistory.listVersions(for: doc, workspaceRoot: tempRoot)
        XCTAssertFalse(remaining.contains { $0.id == snap.id })
    }

    func testRejectsTamperedManifestPathTraversalAndSymlinkSnapshots() throws {
        let doc = tempRoot.appendingPathComponent("Notes.md")
        let victim = tempRoot.appendingPathComponent("Important.md")
        try "keep me".write(to: victim, atomically: true, encoding: .utf8)
        try "v1".write(to: doc, atomically: true, encoding: .utf8)

        let snap = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(for: doc, workspaceRoot: tempRoot)
        )
        let bucket = snap.versionURL.deletingLastPathComponent()
        let manifestURL = bucket.appendingPathComponent("index.json")

        let symlinkSnap = bucket.appendingPathComponent("link-snap.md")
        try FileManager.default.createSymbolicLink(at: symlinkSnap, withDestinationURL: victim)

        let tamperedManifest = """
        {
          "relativePath" : "Notes.md",
          "snapshots" : [
            {
              "byteSize" : 7,
              "contentSHA256" : "abc",
              "createdAt" : "2026-12-28T00:00:00Z",
              "filename" : "../../../Important.md",
              "id" : "escape-id"
            },
            {
              "byteSize" : 7,
              "contentSHA256" : "def",
              "createdAt" : "2026-12-28T00:01:00Z",
              "filename" : "link-snap.md",
              "id" : "symlink-id"
            }
          ]
        }
        """
        try Data(tamperedManifest.utf8).write(to: manifestURL)

        // listVersions must omit both traversal and symlink entries.
        let versions = LeafspanDocumentVersionHistory.listVersions(for: doc, workspaceRoot: tempRoot)
        XCTAssertTrue(versions.isEmpty)

        // deleteSnapshot must refuse path traversal and symlink deletion without touching victim.
        let traversalEntry = LeafspanDocumentVersionEntry(
            id: "local:escape-id",
            source: .localSnapshot,
            displayDate: Date(),
            versionURL: victim,
            isDeletable: true
        )
        XCTAssertThrowsError(
            try LeafspanDocumentVersionHistory.deleteSnapshot(traversalEntry, for: doc, workspaceRoot: tempRoot)
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentVersionHistoryError, .outsideWorkspace)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: victim.path))

        let symlinkEntry = LeafspanDocumentVersionEntry(
            id: "local:symlink-id",
            source: .localSnapshot,
            displayDate: Date(),
            versionURL: symlinkSnap,
            isDeletable: true
        )
        XCTAssertThrowsError(
            try LeafspanDocumentVersionHistory.deleteSnapshot(symlinkEntry, for: doc, workspaceRoot: tempRoot)
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentVersionHistoryError, .symbolicLinkNotAllowed)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: victim.path))
    }

    func testGuardsSymlinkHistoryDirectoriesSymlinkDiffAndEvictedManifest() throws {
        let externalDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-vh-ext-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: externalDir) }

        let doc = tempRoot.appendingPathComponent("Doc.md")
        try "hello".write(to: doc, atomically: true, encoding: .utf8)

        // Symlinked .leafspan directory must block recordSnapshot.
        let leafspanDir = tempRoot.appendingPathComponent(".leafspan", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: leafspanDir, withDestinationURL: externalDir)
        XCTAssertThrowsError(
            try LeafspanDocumentVersionHistory.recordSnapshot(for: doc, workspaceRoot: tempRoot)
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentVersionHistoryError, .symbolicLinkNotAllowed)
        }
        try FileManager.default.removeItem(at: leafspanDir)

        // Record real snapshot, then test symlinked currentURL in loadDiff and symlinked resolved archive dir.
        let snap = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(for: doc, workspaceRoot: tempRoot)
        )
        let externalFile = externalDir.appendingPathComponent("External.md")
        try "secret".write(to: externalFile, atomically: true, encoding: .utf8)
        let symlinkDoc = tempRoot.appendingPathComponent("SymlinkDoc.md")
        try FileManager.default.createSymbolicLink(at: symlinkDoc, withDestinationURL: externalFile)

        XCTAssertEqual(
            LeafspanDocumentVersionHistory.loadDiff(currentURL: symlinkDoc, versionEntry: snap),
            .binaryOrUnavailable
        )

        let archiveLink = tempRoot.appendingPathComponent(
            LeafspanCloudConflictDetector.resolvedArchiveDirectoryName,
            isDirectory: true
        )
        let externalConflict = externalDir.appendingPathComponent("Doc (Conflict 2026-12-28 01-00-00).md")
        try "conflict".write(to: externalConflict, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: archiveLink, withDestinationURL: externalDir)

        let listed = LeafspanDocumentVersionHistory.listVersions(for: doc, workspaceRoot: tempRoot)
        XCTAssertFalse(listed.contains { $0.source == .resolvedConflictArchive })

        // Evicted index.json placeholder must block overwriting the manifest in recordSnapshot.
        let bucket = snap.versionURL.deletingLastPathComponent()
        let manifestURL = bucket.appendingPathComponent("index.json")
        try FileManager.default.removeItem(at: manifestURL)
        let placeholderManifest = bucket.appendingPathComponent(".index.json.icloud")
        try Data("evicted".utf8).write(to: placeholderManifest)
        try "hello v2".write(to: doc, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(
            try LeafspanDocumentVersionHistory.recordSnapshot(for: doc, workspaceRoot: tempRoot)
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentVersionHistoryError, .cloudPlaceholderNotDownloaded)
        }
    }

    func testReadVersionDataAndLoadDiffSupportUTF8BOMAndRejectEvictedOrDirectoryRestore() throws {
        let doc = tempRoot.appendingPathComponent("Unicode.md")
        let bomData = Data([0xEF, 0xBB, 0xBF]) + Data("line 1\nline 2".utf8)
        try bomData.write(to: doc)

        let snap = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(for: doc, workspaceRoot: tempRoot)
        )
        let readBack = try LeafspanDocumentVersionHistory.readVersionData(snap, workspaceRoot: tempRoot)
        XCTAssertEqual(readBack, bomData)

        try "line 1\nline 2 edited".write(to: doc, atomically: true, encoding: .utf8)
        let diff = LeafspanDocumentVersionHistory.loadDiff(currentURL: doc, versionEntry: snap)
        guard case .text(let lines) = diff else {
            return XCTFail("Expected text diff for UTF-8 BOM snapshot")
        }
        XCTAssertTrue(lines.contains { $0.kind == .unchanged && $0.text == "line 1" })

        // Evicted target file must block restoreVersion before overwriting.
        try FileManager.default.removeItem(at: doc)
        let evictedTarget = tempRoot.appendingPathComponent(".Unicode.md.icloud")
        try Data("placeholder".utf8).write(to: evictedTarget)
        XCTAssertThrowsError(
            try LeafspanDocumentVersionHistory.restoreVersion(snap, to: doc, workspaceRoot: tempRoot)
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentVersionHistoryError, .cloudPlaceholderNotDownloaded)
        }

        // Local snapshot entry pointing outside history root must fail readVersionData.
        let outside = tempRoot.appendingPathComponent("Outside.md")
        try "outside".write(to: outside, atomically: true, encoding: .utf8)
        let forgedEntry = LeafspanDocumentVersionEntry(
            id: "local:forged",
            source: .localSnapshot,
            displayDate: Date(),
            versionURL: outside,
            isDeletable: true
        )
        XCTAssertThrowsError(
            try LeafspanDocumentVersionHistory.readVersionData(forgedEntry, workspaceRoot: tempRoot)
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentVersionHistoryError, .outsideWorkspace)
        }
    }

    func testRelocateHistoryPreservesFileAndFolderSnapshots() throws {
        // Single file rename
        let oldDoc = tempRoot.appendingPathComponent("Original.md")
        let newDoc = tempRoot.appendingPathComponent("Renamed.md")
        try "alpha".write(to: oldDoc, atomically: true, encoding: .utf8)
        let snap1 = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(for: oldDoc, workspaceRoot: tempRoot, label: "Before rename")
        )
        try FileManager.default.moveItem(at: oldDoc, to: newDoc)

        let fileMoved = try LeafspanDocumentVersionHistory.relocateHistory(
            from: oldDoc,
            to: newDoc,
            workspaceRoot: tempRoot,
            isDirectory: false
        )
        XCTAssertEqual(fileMoved, 1)
        let relocatedVersions = LeafspanDocumentVersionHistory.listVersions(for: newDoc, workspaceRoot: tempRoot)
        XCTAssertEqual(relocatedVersions.count, 1)
        XCTAssertEqual(relocatedVersions.first?.id, snap1.id)
        XCTAssertEqual(LeafspanDocumentVersionHistory.listVersions(for: oldDoc, workspaceRoot: tempRoot).count, 0)

        // Missing bucket returns 0
        let ghostOld = tempRoot.appendingPathComponent("NoHistory.md")
        let ghostNew = tempRoot.appendingPathComponent("NoHistoryRenamed.md")
        let noneMoved = try LeafspanDocumentVersionHistory.relocateHistory(
            from: ghostOld,
            to: ghostNew,
            workspaceRoot: tempRoot,
            isDirectory: false
        )
        XCTAssertEqual(noneMoved, 0)

        // Directory rename migrates nested note histories
        let oldFolder = tempRoot.appendingPathComponent("FolderA", isDirectory: true)
        let newFolder = tempRoot.appendingPathComponent("FolderB", isDirectory: true)
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        let nestedOld = oldFolder.appendingPathComponent("Nested.md")
        let nestedNew = newFolder.appendingPathComponent("Nested.md")
        try "nested content".write(to: nestedOld, atomically: true, encoding: .utf8)
        let nestedSnap = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(for: nestedOld, workspaceRoot: tempRoot, label: "Nested")
        )
        try FileManager.default.moveItem(at: oldFolder, to: newFolder)

        let folderMoved = try LeafspanDocumentVersionHistory.relocateHistory(
            from: oldFolder,
            to: newFolder,
            workspaceRoot: tempRoot,
            isDirectory: true
        )
        XCTAssertEqual(folderMoved, 1)
        let nestedVersions = LeafspanDocumentVersionHistory.listVersions(for: nestedNew, workspaceRoot: tempRoot)
        XCTAssertEqual(nestedVersions.count, 1)
        XCTAssertEqual(nestedVersions.first?.id, nestedSnap.id)
        XCTAssertEqual(LeafspanDocumentVersionHistory.listVersions(for: nestedOld, workspaceRoot: tempRoot).count, 0)
    }

    func testLoadDiffNormalizesUTF8CRLFLineEndingsAndPreservesCorruptManifestBackup() throws {
        let doc = tempRoot.appendingPathComponent("LineEndings.md")
        try "first\r\nsecond\r\nthird".write(to: doc, atomically: true, encoding: .utf8)
        let snap = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(for: doc, workspaceRoot: tempRoot, label: "CRLF")
        )

        // Same content normalized to LF must diff as unchanged (no false-positive full-file diff).
        try "first\nsecond\nthird".write(to: doc, atomically: true, encoding: .utf8)
        guard case .text(let identicalLines) = LeafspanDocumentVersionHistory.loadDiff(currentURL: doc, versionEntry: snap) else {
            return XCTFail("Expected text diff")
        }
        XCTAssertTrue(identicalLines.allSatisfy { $0.kind == .unchanged })

        // Corrupt index.json must be backed up before delete/record overwrites it.
        let bucket = snap.versionURL.deletingLastPathComponent()
        let manifestURL = bucket.appendingPathComponent("index.json")
        let corruptPayload = Data("{not-valid-json".utf8)
        try corruptPayload.write(to: manifestURL)

        XCTAssertThrowsError(
            try LeafspanDocumentVersionHistory.deleteSnapshot(snap, for: doc, workspaceRoot: tempRoot)
        ) { error in
            XCTAssertEqual(error as? LeafspanDocumentVersionHistoryError, .unreadableVersion)
        }
        let backupsAfterDelete = try FileManager.default.contentsOfDirectory(atPath: bucket.path)
            .filter { $0.hasPrefix("index.corrupt-") }
        XCTAssertEqual(backupsAfterDelete.count, 1)

        try "first\nsecond edited\nthird".write(to: doc, atomically: true, encoding: .utf8)
        try corruptPayload.write(to: manifestURL)
        let recorded = try XCTUnwrap(
            LeafspanDocumentVersionHistory.recordSnapshot(for: doc, workspaceRoot: tempRoot, label: "Recovered")
        )
        XCTAssertEqual(LeafspanDocumentVersionHistory.listVersions(for: doc, workspaceRoot: tempRoot).first?.id, recorded.id)
        let backupsAfterRecord = try FileManager.default.contentsOfDirectory(atPath: bucket.path)
            .filter { $0.hasPrefix("index.corrupt-") }
        XCTAssertEqual(backupsAfterRecord.count, 2)
    }
}
