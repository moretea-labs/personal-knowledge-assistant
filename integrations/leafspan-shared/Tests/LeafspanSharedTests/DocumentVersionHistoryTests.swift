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
}
