import XCTest
@testable import LeafspanShared

final class DataLifecycleTests: XCTestCase {
    func testPruneStaleStudyNoteKeysOnlyRemovesDeletedDocsInsideActiveWorkspace() {
        let suite = "Leafspan-Lifecycle-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let base = FileManager.default.temporaryDirectory
        let workspace = base.appendingPathComponent("LeafspanVault", isDirectory: true)
        let alivePDF = workspace.appendingPathComponent("Alive.pdf").path
        let deletedPDF = workspace.appendingPathComponent("Deleted.pdf").path
        let otherVaultPDF = base.appendingPathComponent("OtherVault").appendingPathComponent("External.pdf").path

        defaults.set("AliveNote.md", forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + alivePDF)
        defaults.set("DeletedNote.md", forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + deletedPDF)
        defaults.set("OtherNote.md", forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + otherVaultPDF)

        let removed = LeafspanWorkspacePreferenceCleanup.pruneStaleStudyNoteKeys(
            in: defaults,
            workspaceRoot: workspace,
            validDocumentPaths: [alivePDF]
        )
        XCTAssertEqual(removed, 1)
        XCTAssertEqual(defaults.string(forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + alivePDF), "AliveNote.md")
        XCTAssertNil(defaults.string(forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + deletedPDF))
        XCTAssertEqual(defaults.string(forKey: LeafspanWorkspacePreferenceCleanup.studyNotePrefix + otherVaultPDF), "OtherNote.md")
    }

    func testAttachmentAuditorDetectsOrphanedAttachmentsWithoutDeletingOriginals() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-AttachAudit-\(UUID().uuidString)", isDirectory: true)
        let sub = root.appendingPathComponent("sub", isDirectory: true)
        let attachDir = root.appendingPathComponent("attachments", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try fm.createDirectory(at: attachDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let usedRel = attachDir.appendingPathComponent("used.png")
        let usedWiki = attachDir.appendingPathComponent("wiki.jpg")
        let orphan = attachDir.appendingPathComponent("orphan.png")
        try Data([1, 2, 3]).write(to: usedRel)
        try Data([4, 5, 6, 7]).write(to: usedWiki)
        try Data([8, 9, 10, 11, 12]).write(to: orphan)

        try "# Note\n![Used](../attachments/used.png)\n![[wiki.jpg]]".write(
            to: sub.appendingPathComponent("Note.md"),
            atomically: true,
            encoding: .utf8
        )

        let report = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
        XCTAssertEqual(report.scannedNotes, 1)
        XCTAssertEqual(report.scannedAttachments, 3)
        XCTAssertEqual(report.orphanedAttachments.count, 1)
        XCTAssertEqual(report.orphanedAttachments.first?.url.lastPathComponent, "orphan.png")
        XCTAssertEqual(report.reclaimableBytes, 5)
        XCTAssertTrue(fm.fileExists(atPath: orphan.path))
    }
}
