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

    func testSidebarReloadTaskKeyTracksWorkspaceRevisionRootAndNonce() {
        let rootA = URL(fileURLWithPath: "/tmp/vault-a")
        let rootB = URL(fileURLWithPath: "/tmp/vault-b")

        let key1 = SidebarShortNotesSyncPolicy.reloadTaskKey(root: rootA, workspaceRevision: 1, reloadNonce: 0)
        let key2 = SidebarShortNotesSyncPolicy.reloadTaskKey(root: rootA, workspaceRevision: 2, reloadNonce: 0)
        let key3 = SidebarShortNotesSyncPolicy.reloadTaskKey(root: rootB, workspaceRevision: 2, reloadNonce: 0)
        let key4 = SidebarShortNotesSyncPolicy.reloadTaskKey(root: rootB, workspaceRevision: 2, reloadNonce: 1)

        XCTAssertNotEqual(key1, key2)
        XCTAssertNotEqual(key2, key3)
        XCTAssertNotEqual(key3, key4)
    }

    func testSavedMarkdownReloadPolicyTargetsShortNotesAndIgnoresOrdinaryLongNotes() throws {
        let vault = try makeVault()
        defer { vault.cleanup() }

        let shortInFolder = try LeafspanShortNoteStore.createShortNote(
            body: "Inside Short Notes folder #idea",
            workspaceRoot: vault.root
        ).standardizedFileURL

        let frontmatterShort = vault.root.appendingPathComponent("tagged-short.md")
        try "\u{FEFF}---\ntype: short-note\ntags: [\"voice\"]\n---\n\nQuick memo".write(
            to: frontmatterShort,
            atomically: true,
            encoding: .utf8
        )

        let demotedKnownShort = vault.root.appendingPathComponent("was-short.md")
        try "# Demoted Note\n\nNo longer short-note in frontmatter.".write(
            to: demotedKnownShort,
            atomically: true,
            encoding: .utf8
        )

        let ordinaryLongNote = vault.root.appendingPathComponent("long-note.md")
        try "# Architecture\n\nMentions short-note in body prose only.".write(
            to: ordinaryLongNote,
            atomically: true,
            encoding: .utf8
        )

        let outsideNote = vault.base.appendingPathComponent("outside.md")
        try "---\ntype: short-note\n---\n\nOutside vault".write(
            to: outsideNote,
            atomically: true,
            encoding: .utf8
        )

        XCTAssertTrue(
            SidebarShortNotesSyncPolicy.shouldReloadForSavedMarkdown(
                url: shortInFolder,
                workspaceRoot: vault.root,
                knownShortNoteURLs: []
            )
        )
        XCTAssertTrue(
            SidebarShortNotesSyncPolicy.shouldReloadForSavedMarkdown(
                url: frontmatterShort,
                workspaceRoot: vault.root,
                knownShortNoteURLs: []
            )
        )
        XCTAssertTrue(
            SidebarShortNotesSyncPolicy.shouldReloadForSavedMarkdown(
                url: demotedKnownShort,
                workspaceRoot: vault.root,
                knownShortNoteURLs: [demotedKnownShort.standardizedFileURL]
            )
        )
        XCTAssertFalse(
            SidebarShortNotesSyncPolicy.shouldReloadForSavedMarkdown(
                url: ordinaryLongNote,
                workspaceRoot: vault.root,
                knownShortNoteURLs: []
            )
        )
        XCTAssertFalse(
            SidebarShortNotesSyncPolicy.shouldReloadForSavedMarkdown(
                url: outsideNote,
                workspaceRoot: vault.root,
                knownShortNoteURLs: [outsideNote.standardizedFileURL]
            )
        )
    }

    func testVoiceCaptureRefreshIncrementsRevisionForShortNotesSidebarSync() throws {
        let vault = try makeVault()
        defer { vault.cleanup() }

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(vault.root))

        let revisionBefore = model.globalFileIndexRevision
        let keyBefore = SidebarShortNotesSyncPolicy.reloadTaskKey(
            root: model.root,
            workspaceRevision: revisionBefore,
            reloadNonce: 0
        )

        _ = try LeafspanShortNoteStore.createShortNote(
            body: "Voice memo #roadmap",
            tags: ["roadmap"],
            source: "voice-mac",
            workspaceRoot: vault.root
        )
        model.refresh()

        XCTAssertNotEqual(model.globalFileIndexRevision, revisionBefore)
        let keyAfter = SidebarShortNotesSyncPolicy.reloadTaskKey(
            root: model.root,
            workspaceRevision: model.globalFileIndexRevision,
            reloadNonce: 0
        )
        XCTAssertNotEqual(keyBefore, keyAfter)
    }

    private struct SimulatedTrashFailure: LocalizedError {
        var errorDescription: String? { "trash permission denied" }
    }

    func testPromoteToLongNoteReportSurfacesTrashFailureWithoutRemovingOriginalAndFormatsMessages() async throws {
        let vault = try makeVault()
        defer { vault.cleanup() }

        let shortURL = try LeafspanShortNoteStore.createShortNote(
            body: "Promote failure guard body",
            tags: ["guard"],
            workspaceRoot: vault.root
        ).standardizedFileURL

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(vault.root))

        let report = try await WorkspaceShortNoteCoordinator.shared.promoteToLongNoteReport(
            at: shortURL,
            model: model,
            trashOriginal: { _ in throw SimulatedTrashFailure() }
        )

        XCTAssertFalse(report.didTrashOriginal)
        XCTAssertEqual(report.trashErrorMessage, "trash permission denied")
        XCTAssertTrue(FileManager.default.fileExists(atPath: shortURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: report.url.path))
        XCTAssertEqual(
            WorkspaceShortNoteCoordinator.shared.consumePromoteTrashWarning(for: shortURL),
            "trash permission denied"
        )
        XCTAssertNil(WorkspaceShortNoteCoordinator.shared.consumePromoteTrashWarning(for: shortURL))

        let zhPromoteWarning = SidebarShortNotesFeedback.promoteMessage(
            didTrashOriginal: false,
            trashErrorMessage: "trash permission denied",
            language: .simplifiedChinese
        )
        XCTAssertTrue(zhPromoteWarning.contains("未能移至废纸篓"))
        XCTAssertTrue(zhPromoteWarning.contains("trash permission denied"))

        let enMergeWarning = SidebarShortNotesMergeSheet.completionMessage(
            count: 2,
            removedOriginals: true,
            failedTrashCount: 1,
            firstTrashError: "locked",
            language: .english
        )
        XCTAssertTrue(enMergeWarning.contains("1 original(s) could not be moved to Trash"))
        XCTAssertTrue(enMergeWarning.contains("locked"))
    }
}
