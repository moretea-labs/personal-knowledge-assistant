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
}
