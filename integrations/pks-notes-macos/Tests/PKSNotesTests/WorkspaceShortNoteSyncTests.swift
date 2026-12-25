import Foundation
import LeafspanShared
import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceShortNoteSyncTests: XCTestCase {
    private func awaitCondition(
        timeout: Duration = .seconds(5),
        message: String = "Condition timed out.",
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), message)
    }

    private func makeVault() throws -> (base: URL, root: URL, cleanup: () -> Void) {
        let defaults = UserDefaults.standard
        let workspaceKeys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark", "PKSNotesLastOpenedMarkdown"]
        let previousWorkspace = workspaceKeys.map { defaults.object(forKey: $0) }
        let metadataKeys = ["PKSNotesRecentByWorkspace", "PKSNotesFavoritesByWorkspace"]
        let previousMetadata = metadataKeys.map { defaults.dictionary(forKey: $0) ?? [:] }

        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-ShortNote-Sync-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let cleanup: () -> Void = {
            for (key, value) in zip(workspaceKeys, previousWorkspace) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            for (key, previous) in zip(metadataKeys, previousMetadata) {
                var current = defaults.dictionary(forKey: key) ?? [:]
                if let value = previous[root.path] { current[root.path] = value }
                else { current.removeValue(forKey: root.path) }
                defaults.set(current, forKey: key)
            }
            try? FileManager.default.removeItem(at: base)
        }
        return (base, root, cleanup)
    }

    func testDeleteShortNoteWhileOpenAndDirtyCancelsAutosaveAndPreventsResurrection() async throws {
        let vault = try makeVault()
        defer { vault.cleanup() }

        let shortURL = try LeafspanShortNoteStore.createShortNote(
            body: "Initial fleeting thought",
            tags: ["idea"],
            workspaceRoot: vault.root
        ).standardizedFileURL

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(vault.root))
        model.openNote(shortURL)
        try await awaitCondition {
            model.selected == shortURL && !model.loadingNote
        }

        model.draft += "\nUnsaved edit before trash"
        XCTAssertTrue(model.isDirty)
        XCTAssertTrue(model.autoSavePending)

        let deleted = await WorkspaceShortNoteCoordinator.shared.deleteShortNote(at: shortURL, model: model)
        XCTAssertTrue(deleted)
        XCTAssertNil(model.selected)
        XCTAssertFalse(model.isDirty)
        XCTAssertFalse(model.autoSavePending)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shortURL.path))

        // Wait past autosave debounce to ensure no ghost file is resurrected.
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: shortURL.path),
            "Pending autosave must not resurrect a trashed short note."
        )
    }

    func testPromoteOpenDirtyShortNoteFlushesEditsAndAvoidsGhostResurrection() async throws {
        let vault = try makeVault()
        defer { vault.cleanup() }

        let shortURL = try LeafspanShortNoteStore.createShortNote(
            body: "Draft idea to promote",
            tags: ["research"],
            workspaceRoot: vault.root
        ).standardizedFileURL

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(vault.root))
        model.openNote(shortURL)
        try await awaitCondition {
            model.selected == shortURL && !model.loadingNote
        }

        model.draft += "\nExtra unsaved paragraph"
        XCTAssertTrue(model.isDirty)

        let promotedURL = try await WorkspaceShortNoteCoordinator.shared.promoteToLongNote(
            at: shortURL,
            model: model
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: shortURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: promotedURL.path))
        XCTAssertEqual(model.pathMutation, WorkspacePathMutation(oldURL: shortURL, newURL: promotedURL))
        XCTAssertNil(model.selected)
        XCTAssertFalse(model.isDirty)

        let promotedText = try String(contentsOf: promotedURL, encoding: .utf8)
        XCTAssertTrue(promotedText.contains("Extra unsaved paragraph"))
        XCTAssertFalse(promotedText.contains("type: short-note"))

        model.openNote(promotedURL)
        try await awaitCondition {
            model.selected == promotedURL && !model.loadingNote
        }
        XCTAssertEqual(model.draft, promotedText)
        XCTAssertFalse(model.isDirty)

        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertFalse(FileManager.default.fileExists(atPath: shortURL.path))
    }

    func testTogglePinOpenDirtyShortNoteFlushesEditsAndReloadsSyncedFrontmatter() async throws {
        let vault = try makeVault()
        defer { vault.cleanup() }

        let shortURL = try LeafspanShortNoteStore.createShortNote(
            body: "Pin sync test body",
            workspaceRoot: vault.root
        ).standardizedFileURL

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(vault.root))
        model.openNote(shortURL)
        try await awaitCondition {
            model.selected == shortURL && !model.loadingNote
        }

        model.draft += "\nAppended line before pin"
        XCTAssertTrue(model.isDirty)

        let pinned = try await WorkspaceShortNoteCoordinator.shared.togglePin(at: shortURL, model: model)
        XCTAssertTrue(pinned)
        try await awaitCondition(message: "Open editor did not reload updated pinned frontmatter.") {
            !model.loadingNote
                && model.selected == shortURL
                && model.draft.contains("pinned: true")
                && model.draft.contains("Appended line before pin")
                && !model.isDirty
        }

        let unpinned = try await WorkspaceShortNoteCoordinator.shared.togglePin(at: shortURL, model: model)
        XCTAssertFalse(unpinned)
        try await awaitCondition(message: "Open editor did not reload updated unpinned frontmatter.") {
            !model.loadingNote
                && model.selected == shortURL
                && !model.draft.contains("pinned: true")
                && model.draft.contains("Appended line before pin")
                && !model.isDirty
        }
    }

    func testSecondarySessionFlushesAndSyncsOnPinPromoteAndPrepareForRead() async throws {
        let vault = try makeVault()
        defer { vault.cleanup() }

        let shortURL = try LeafspanShortNoteStore.createShortNote(
            body: "Secondary pane short note",
            workspaceRoot: vault.root
        ).standardizedFileURL

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(vault.root))

        let opened = await DocumentSessionPersistence.openSession(at: shortURL, readingMode: .edit)
        let session = try opened.get()
        session.updateDraft(session.draft + "\nSecondary unsaved line")
        XCTAssertTrue(session.isDirty)

        try await WorkspaceShortNoteCoordinator.shared.prepareForRead(
            urls: [shortURL],
            model: model,
            secondarySession: session
        )
        XCTAssertFalse(session.isDirty)

        session.updateDraft(session.draft + "\nBefore pin line")
        let pinned = try await WorkspaceShortNoteCoordinator.shared.togglePin(
            at: shortURL,
            model: model,
            secondarySession: session
        )
        XCTAssertTrue(pinned)
        XCTAssertFalse(session.isDirty)
        XCTAssertTrue(session.draft.contains("pinned: true"))
        XCTAssertTrue(session.draft.contains("Before pin line"))

        session.updateDraft(session.draft + "\nBefore promote line")
        let promotedURL = try await WorkspaceShortNoteCoordinator.shared.promoteToLongNote(
            at: shortURL,
            model: model,
            secondarySession: session
        )
        session.replacePath(shortURL, with: promotedURL)
        let reloaded = try await DocumentSessionPersistence.openSession(at: promotedURL, readingMode: .edit).get()
        XCTAssertTrue(reloaded.draft.contains("Before promote line"))
        XCTAssertFalse(reloaded.draft.contains("type: short-note"))
    }
}
