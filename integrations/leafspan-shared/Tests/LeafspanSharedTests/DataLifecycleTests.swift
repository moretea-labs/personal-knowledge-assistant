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

    func testSafeFileWriterPreservesExternalEditAndSavesConflictCopy() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-SafeWrite-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let noteURL = root.appendingPathComponent("Note.md")
        let initialOutcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "# Initial",
            to: noteURL,
            expectedModifiedAt: nil
        )
        guard case .written(let initialMod) = initialOutcome else {
            return XCTFail("Expected initial write")
        }

        try "# External Edit".write(to: noteURL, atomically: true, encoding: .utf8)
        let newerDate = (initialMod ?? Date()).addingTimeInterval(10)
        try fm.setAttributes([.modificationDate: newerDate], ofItemAtPath: noteURL.path)

        let conflictOutcome = try LeafspanSafeFileWriter.writeTextAtomically(
            "# Local Draft",
            to: noteURL,
            expectedModifiedAt: initialMod
        )
        guard case .conflictSaved(let conflictURL, _) = conflictOutcome else {
            return XCTFail("Expected conflict copy when disk mtime advanced")
        }
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "# External Edit")
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "# Local Draft")
    }

    func testMarkdownFileIODetectsExternalChangeAndSavesConflictCopy() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-MDConflict-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let noteURL = root.appendingPathComponent("Doc.md")
        try "# V1".write(to: noteURL, atomically: true, encoding: .utf8)
        var state = try LeafspanMarkdownFileIO.load(from: noteURL)
        let originalMod = try XCTUnwrap(state.diskModifiedAt)

        try "# V2 External".write(to: noteURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: originalMod.addingTimeInterval(15)], ofItemAtPath: noteURL.path)

        state.updateDraft("# V2 Local")
        let saved = try LeafspanMarkdownFileIO.save(state)
        let conflict = try XCTUnwrap(saved.lastConflictCopyURL)
        XCTAssertFalse(saved.isDirty)
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "# V2 External")
        XCTAssertEqual(try String(contentsOf: conflict, encoding: .utf8), "# V2 Local")
    }


    func testSafeFileWriterPreservesExistingFileOnPermissionDeniedFault() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Leafspan-SafeWriteFault-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? fm.removeItem(at: root)
        }

        let noteURL = root.appendingPathComponent("Protected.md")
        try "# Original Safe Body".write(to: noteURL, atomically: true, encoding: .utf8)
        var state = try LeafspanMarkdownFileIO.load(from: noteURL)

        // Lock parent directory read-only (0o555) to simulate EACCES / unwritable volume during atomic write.
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)

        state.updateDraft("# Attempted Edit Under Fault")
        XCTAssertThrowsError(try LeafspanMarkdownFileIO.save(state))
        XCTAssertTrue(state.isDirty, "In-memory dirty state must remain intact after a failed save")
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "# Original Safe Body")

        // Ensure no stray temp files were left behind in the directory.
        let entries = try fm.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(entries, ["Protected.md"])
    }

    func testWorkspaceInteractionInspectorStateMachineScopesToFocusedPane() {
        var state = LeafspanWorkspaceInteractionState(
            layout: .split,
            navigation: .hidden,
            focusedPane: .primary,
            inspector: .none,
            primaryDocumentID: "doc-a.md",
            companionDocumentID: "doc-b.pdf"
        )

        state.toggleInspector(.outline)
        XCTAssertTrue(state.isInspectorPresented(.outline, for: "doc-a.md"))
        XCTAssertFalse(state.isInspectorPresented(.outline, for: "doc-b.pdf"))
        XCTAssertFalse(state.isInspectorPresented(.relationships, for: "doc-a.md"))

        state.focusedPane = .companion
        XCTAssertFalse(state.isInspectorPresented(.outline, for: "doc-a.md"))
        XCTAssertTrue(state.isInspectorPresented(.outline, for: "doc-b.pdf"))

        state.toggleInspector(.outline)
        XCTAssertEqual(state.inspector, .none)
        XCTAssertFalse(state.isInspectorPresented(.outline, for: "doc-b.pdf"))
    }

    func testProAccessFeatureGatingAndBadgeVisibility() {
        XCTAssertEqual(LeafspanProAccess.productID, "com.moretea.pks.notes.pro")
        XCTAssertEqual(Set(LeafspanProAccess.benefits.map(\.feature)), Set(LeafspanProFeature.allCases))

        for feature in LeafspanProFeature.allCases {
            XCTAssertFalse(LeafspanProAccess.allows(feature, unlocked: false, isLocalQA: false))
            XCTAssertTrue(LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: false, isLocalQA: false))

            XCTAssertTrue(LeafspanProAccess.allows(feature, unlocked: true, isLocalQA: false))
            XCTAssertFalse(LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: true, isLocalQA: false))

            XCTAssertTrue(LeafspanProAccess.allows(feature, unlocked: false, isLocalQA: true))
            XCTAssertFalse(LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: false, isLocalQA: true))
        }
    }
}
