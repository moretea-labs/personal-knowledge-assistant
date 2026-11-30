import Foundation
import XCTest
@testable import PKSNotes

private actor EmptyWorkspaceNavigationLibraryProvider: LibrarySearchProviding {
    func search(
        _ query: String,
        mode: String,
        limit: Int,
        excludeURI: String?
    ) async throws -> [SearchHit] {
        []
    }
}

final class WorkspaceNavigationRestorationTests: XCTestCase {
    func testLastOpenedAndExpandedFoldersAreVaultScopedAndFollowFolderMoves() throws {
        let suite = "PKSNotesTests.NavigationState.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("Could not create isolated defaults")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let vaultA = base.appendingPathComponent("Vault-A", isDirectory: true)
        let vaultB = base.appendingPathComponent("Vault-B", isDirectory: true)
        let notesA = vaultA.appendingPathComponent("Notes", isDirectory: true)
        let notesB = vaultB.appendingPathComponent("Notes", isDirectory: true)
        try fm.createDirectory(at: notesA, withIntermediateDirectories: true)
        try fm.createDirectory(at: notesB, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let noteA = notesA.appendingPathComponent("Overview.md")
        let noteB = notesB.appendingPathComponent("Overview.md")
        try "# Vault A".write(to: noteA, atomically: true, encoding: .utf8)
        try "# Vault B".write(to: noteB, atomically: true, encoding: .utf8)

        NoteNavigationStore.recordLastOpened(noteA, in: vaultA, defaults: defaults)
        NoteNavigationStore.recordLastOpened(noteB, in: vaultB, defaults: defaults)
        NoteNavigationStore.setExpandedFolders(
            [notesA.path, vaultA.appendingPathComponent("Missing", isDirectory: true).path],
            in: vaultA,
            defaults: defaults
        )
        NoteNavigationStore.setExpandedFolders([notesB.path], in: vaultB, defaults: defaults)

        XCTAssertEqual(NoteNavigationStore.lastOpened(in: vaultA, defaults: defaults), noteA)
        XCTAssertEqual(NoteNavigationStore.lastOpened(in: vaultB, defaults: defaults), noteB)
        XCTAssertEqual(NoteNavigationStore.expandedFolders(in: vaultA, defaults: defaults), [notesA.path])
        XCTAssertEqual(NoteNavigationStore.expandedFolders(in: vaultB, defaults: defaults), [notesB.path])

        let movedA = vaultA.appendingPathComponent("Writing", isDirectory: true)
        try fm.moveItem(at: notesA, to: movedA)
        NoteNavigationStore.replacePath(notesA, with: movedA, in: vaultA, defaults: defaults)

        let movedNoteA = movedA.appendingPathComponent("Overview.md")
        XCTAssertEqual(NoteNavigationStore.lastOpened(in: vaultA, defaults: defaults), movedNoteA)
        XCTAssertEqual(NoteNavigationStore.expandedFolders(in: vaultA, defaults: defaults), [movedA.path])
        XCTAssertEqual(NoteNavigationStore.lastOpened(in: vaultB, defaults: defaults), noteB)
        XCTAssertEqual(NoteNavigationStore.expandedFolders(in: vaultB, defaults: defaults), [notesB.path])

        NoteNavigationStore.removePath(movedA, in: vaultA, defaults: defaults)
        XCTAssertNil(NoteNavigationStore.lastOpened(in: vaultA, defaults: defaults))
        XCTAssertTrue(NoteNavigationStore.expandedFolders(in: vaultA, defaults: defaults).isEmpty)
        XCTAssertEqual(NoteNavigationStore.lastOpened(in: vaultB, defaults: defaults), noteB)
    }

    func testTreeScrollAnchorIsVaultScopedAndFollowsFolderMovesAndRemoval() throws {
        let suite = "PKSNotesTests.TreeScrollAnchor.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("Could not create isolated defaults")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let vaultA = base.appendingPathComponent("Vault-A", isDirectory: true)
        let vaultB = base.appendingPathComponent("Vault-B", isDirectory: true)
        let notesA = vaultA.appendingPathComponent("Notes", isDirectory: true)
        let notesB = vaultB.appendingPathComponent("Notes", isDirectory: true)
        try fm.createDirectory(at: notesA, withIntermediateDirectories: true)
        try fm.createDirectory(at: notesB, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        NoteNavigationStore.setTreeScrollAnchor(notesA, in: vaultA, defaults: defaults)
        NoteNavigationStore.setTreeScrollAnchor(notesB, in: vaultB, defaults: defaults)
        XCTAssertEqual(NoteNavigationStore.treeScrollAnchor(in: vaultA, defaults: defaults), notesA)
        XCTAssertEqual(NoteNavigationStore.treeScrollAnchor(in: vaultB, defaults: defaults), notesB)

        let movedA = vaultA.appendingPathComponent("Writing", isDirectory: true)
        try fm.moveItem(at: notesA, to: movedA)
        NoteNavigationStore.replacePath(notesA, with: movedA, in: vaultA, defaults: defaults)
        XCTAssertEqual(NoteNavigationStore.treeScrollAnchor(in: vaultA, defaults: defaults), movedA)
        XCTAssertEqual(NoteNavigationStore.treeScrollAnchor(in: vaultB, defaults: defaults), notesB)

        NoteNavigationStore.removePath(movedA, in: vaultA, defaults: defaults)
        XCTAssertNil(NoteNavigationStore.treeScrollAnchor(in: vaultA, defaults: defaults))
        XCTAssertEqual(NoteNavigationStore.treeScrollAnchor(in: vaultB, defaults: defaults), notesB)
    }

    @MainActor
    func testSwitchingVaultsRestoresEachVaultLastOpenedMarkdown() async throws {
        let defaults = UserDefaults.standard
        let keys = [
            "PKSNotesWorkspace",
            "PKSNotesWorkspaceBookmark",
            "PKSNotesLastOpenedMarkdown",
            "PKSNotesLastOpenedByWorkspace",
            "PKSNotesExpandedFoldersByWorkspace",
            "PKSNotesRecentByWorkspace",
            "PKSNotesFavoritesByWorkspace",
            "LeafspanActiveAnonymousDraftID"
        ]
        let previous = keys.map { defaults.object(forKey: $0) }
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(
            "Leafspan-Workspace-Restore-\(UUID().uuidString)",
            isDirectory: true
        )
        let vaultA = base.appendingPathComponent("Vault-A", isDirectory: true)
        let vaultB = base.appendingPathComponent("Vault-B", isDirectory: true)
        let notesA = vaultA.appendingPathComponent("Notes", isDirectory: true)
        let notesB = vaultB.appendingPathComponent("Notes", isDirectory: true)
        var model: NotesModel?
        defer {
            model = nil
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            try? fm.removeItem(at: base)
        }

        try fm.createDirectory(at: notesA, withIntermediateDirectories: true)
        try fm.createDirectory(at: notesB, withIntermediateDirectories: true)
        let noteA = notesA.appendingPathComponent("Overview.md")
        let noteB = notesB.appendingPathComponent("Overview.md")
        let bodyA = "# Vault A\nA-only content\n"
        let bodyB = "# Vault B\nB-only content\n"
        try bodyA.write(to: noteA, atomically: true, encoding: .utf8)
        try bodyB.write(to: noteB, atomically: true, encoding: .utf8)

        defaults.set(vaultA.path, forKey: "PKSNotesWorkspace")
        defaults.removeObject(forKey: "PKSNotesWorkspaceBookmark")
        defaults.removeObject(forKey: "LeafspanActiveAnonymousDraftID")
        NoteNavigationStore.recordLastOpened(noteA, in: vaultA, defaults: defaults)
        NoteNavigationStore.recordLastOpened(noteB, in: vaultB, defaults: defaults)
        defaults.set(noteA.path, forKey: "PKSNotesLastOpenedMarkdown")

        model = NotesModel(libraryProvider: EmptyWorkspaceNavigationLibraryProvider())

        func assertRestored(_ expected: URL, body: String) async throws {
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(5))
            while clock.now < deadline {
                if model?.selected == expected,
                   model?.loadingNote == false,
                   model?.draft == body {
                    break
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(model?.selected, expected)
            XCTAssertFalse(model?.loadingNote ?? true)
            XCTAssertEqual(model?.draft, body)
        }

        try await assertRestored(noteA, body: bodyA)
        XCTAssertTrue(model?.openWorkspace(vaultB) ?? false)
        try await assertRestored(noteB, body: bodyB)
        XCTAssertTrue(model?.openWorkspace(vaultA) ?? false)
        try await assertRestored(noteA, body: bodyA)
    }
}
