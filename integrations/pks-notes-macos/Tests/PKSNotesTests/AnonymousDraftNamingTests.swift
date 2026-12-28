import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class AnonymousDraftNamingTests: XCTestCase {
    func testDraftNameIsIndependentFromMarkdownHeadingAndSurvivesReopenAndSave() async throws {
        let defaults = UserDefaults.standard
        let keys = [
            "PKSNotesWorkspace",
            "PKSNotesWorkspaceBookmark",
            "PKSNotesLastOpenedMarkdown",
            "LeafspanActiveAnonymousDraftID",
            "LeafspanAnonymousDraftFolders",
            "LeafspanAnonymousDraftWorkspaces"
        ]
        let previous = keys.map { defaults.object(forKey: $0) }
        keys.forEach { defaults.removeObject(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Draft-Naming-\(UUID().uuidString)", isDirectory: true)
        let draftDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Draft-Naming-Store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: draftDirectory)
        }

        let store = AnonymousDraftStore(directory: draftDirectory)
        let model = NotesModel(anonymousDraftStore: store)
        XCTAssertTrue(model.openWorkspace(root))
        XCTAssertTrue(model.beginAnonymousDraft())
        let id = try XCTUnwrap(model.anonymousDraftID)

        let initial = "# Markdown heading\n\nDraft body"
        model.draft = initial
        try await waitUntil { (try? store.load(id)) == initial && !model.isDirty && !model.autoSavePending }
        XCTAssertEqual(model.displayTitle, "Untitled", "The active untitled name must not follow the first Markdown heading.")

        XCTAssertTrue(model.renameAnonymousDraft(id, to: "Independent draft name"))
        XCTAssertEqual(model.displayTitle, "Independent draft name")
        XCTAssertEqual(model.draft, initial, "Renaming a draft must not rewrite its Markdown body.")

        let edited = "# Updated Markdown heading\n\nUpdated body"
        model.draft = edited
        try await waitUntil { (try? store.load(id)) == edited && !model.isDirty && !model.autoSavePending }
        XCTAssertEqual(model.displayTitle, "Independent draft name",
                       "The explicit draft name must not follow later H1 edits.")

        XCTAssertTrue(model.confirmLeavingNote(), "Leaving a draft should persist it without a Save As prompt.")
        XCTAssertNil(model.anonymousDraftID)
        XCTAssertTrue(model.openAnonymousDraft(id))
        XCTAssertEqual(model.draft, edited)
        XCTAssertEqual(model.displayTitle, "Independent draft name",
                       "The explicit name must survive reopening the saved draft.")

        let target = root.appendingPathComponent("Independent draft name.md")
        XCTAssertTrue(model.saveAnonymousDraft(to: target))
        XCTAssertEqual(model.selected, target)
        XCTAssertEqual(model.displayTitle, "Independent draft name")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), edited)
        XCTAssertThrowsError(try store.load(id), "Promotion should remove the private draft body.")
        XCTAssertNil(store.displayNameOverride(for: id), "Promotion should remove draft-only metadata.")
    }

    func testEmptyDraftUsesOneStableUntitledName() {
        XCTAssertEqual(AnonymousDraftStore.title(from: ""), "Untitled")
    }

    func testDraftStoreKeepsLegacyHeadingFallbackUntilExplicitlyRenamed() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Draft-Metadata-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AnonymousDraftStore(directory: directory)
        let id = UUID()
        try store.save("# Existing heading\n\nBody", id: id)

        XCTAssertEqual(store.summaries().first?.title, "Existing heading")
        XCTAssertEqual(try store.rename(id, to: "Separate title.md"), "Separate title")
        try store.save("# Changed heading\n\nUpdated body", id: id)

        XCTAssertEqual(store.summaries().first?.title, "Separate title")
        XCTAssertEqual(try store.load(id), "# Changed heading\n\nUpdated body")
        XCTAssertNil(try? store.rename(id, to: "../outside"))
        XCTAssertTrue(AnonymousDraftStore.normalizedDisplayName("../outside") == nil)
    }


    func testUnsavedDraftSurvivesSimulatedCrashAndReadOnlyStoreFaultPreservesLastSavedBody() async throws {
        let defaults = UserDefaults.standard
        let keys = [
            "PKSNotesWorkspace",
            "PKSNotesWorkspaceBookmark",
            "PKSNotesLastOpenedMarkdown",
            "LeafspanActiveAnonymousDraftID",
            "LeafspanAnonymousDraftFolders",
            "LeafspanAnonymousDraftWorkspaces"
        ]
        let previous = keys.map { defaults.object(forKey: $0) }
        keys.forEach { defaults.removeObject(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Draft-Crash-\(UUID().uuidString)", isDirectory: true)
        let draftDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Draft-Crash-Store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: draftDirectory.path)
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: draftDirectory)
        }

        let store = AnonymousDraftStore(directory: draftDirectory)
        let crashedModel = NotesModel(anonymousDraftStore: store)
        XCTAssertTrue(crashedModel.openWorkspace(root))
        XCTAssertTrue(crashedModel.beginAnonymousDraft())
        let id = try XCTUnwrap(crashedModel.anonymousDraftID)
        XCTAssertTrue(crashedModel.renameAnonymousDraft(id, to: "Crash Recovery Note"))

        let autosavedBody = "# Crash Recovery\n\nUnsaved work must survive abrupt termination."
        crashedModel.draft = autosavedBody
        try await waitUntil { (try? store.load(id)) == autosavedBody && !crashedModel.isDirty && !crashedModel.autoSavePending }

        // Simulate abrupt crash: do NOT call confirmLeavingNote(); open a brand-new model on the same store.
        let recoveredModel = NotesModel(anonymousDraftStore: store)
        XCTAssertTrue(recoveredModel.openWorkspace(root))
        XCTAssertEqual(store.summaries().map(\.id), [id])
        XCTAssertTrue(recoveredModel.openAnonymousDraft(id))
        XCTAssertEqual(recoveredModel.draft, autosavedBody)
        XCTAssertEqual(recoveredModel.displayTitle, "Crash Recovery Note")

        // Fault injection: make draft store read-only (0o555) and verify failed write never corrupts last saved draft.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: draftDirectory.path)
        XCTAssertThrowsError(try store.save("# Unwritable Update", id: id))
        XCTAssertEqual(try store.load(id), autosavedBody)
    }

    func testStaleGenerationSaveCannotResurrectRemovedDraftWhileReTypingStillSaves() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Draft-Generation-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = AnonymousDraftStore(directory: directory)
        let id = UUID()
        let initialGen = store.currentGeneration(for: id)
        XCTAssertTrue(try store.save("# Initial draft\n\nBody", id: id, expectedGeneration: initialGen))
        XCTAssertEqual(try store.load(id), "# Initial draft\n\nBody")

        // Simulate promoting or discarding the draft while an older autosave captured `initialGen`.
        try store.remove(id)
        XCTAssertFalse(
            try store.save("# Stale in-flight snapshot", id: id, expectedGeneration: initialGen),
            "A stale autosave write captured before remove(id) must not resurrect the deleted draft."
        )
        XCTAssertThrowsError(try store.load(id))
        XCTAssertTrue(store.summaries().isEmpty)

        // Clearing a draft and typing again in the same draft ID uses the new generation and succeeds.
        let nextGen = store.currentGeneration(for: id)
        XCTAssertNotEqual(nextGen, initialGen)
        XCTAssertTrue(try store.save("# Fresh typing after clear", id: id, expectedGeneration: nextGen))
        XCTAssertEqual(try store.load(id), "# Fresh typing after clear")
    }

    func testAnonymousDraftFolderRegistryRemembersRebasesRemovesAndIsolatesByVault() throws {
        let suiteName = "Leafspan-DraftFolderRegistry-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Registry-\(UUID().uuidString)", isDirectory: true)
        let vaultA = tempRoot.appendingPathComponent("VaultA", isDirectory: true)
        let vaultB = tempRoot.appendingPathComponent("VaultB", isDirectory: true)
        let projects = vaultA.appendingPathComponent("Projects", isDirectory: true)
        let renamed = vaultA.appendingPathComponent("Archive", isDirectory: true)
        let nested = projects.appendingPathComponent("Sub", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vaultB.appendingPathComponent("Projects", isDirectory: true), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let draftID = UUID()
        AnonymousDraftFolderRegistry.remember(nested, id: draftID, in: vaultA, defaults: defaults)
        XCTAssertEqual(
            AnonymousDraftFolderRegistry.rememberedFolder(for: draftID, in: vaultA, defaults: defaults)?.standardizedFileURL,
            nested.standardizedFileURL
        )
        XCTAssertEqual(
            AnonymousDraftFolderRegistry.rememberedFolder(for: draftID, in: vaultB, defaults: defaults)?.standardizedFileURL,
            vaultB.standardizedFileURL,
            "A different vault with matching folder names must not inherit another vault's subfolder."
        )

        try FileManager.default.moveItem(at: projects, to: renamed)
        let rebasedCurrent = AnonymousDraftFolderRegistry.rebaseFolders(
            using: WorkspacePathMutation(oldURL: projects, newURL: renamed),
            in: vaultA,
            currentFolder: nested,
            defaults: defaults
        )
        let expectedRenamedSub = renamed.appendingPathComponent("Sub", isDirectory: true).standardizedFileURL
        XCTAssertEqual(rebasedCurrent?.standardizedFileURL, expectedRenamedSub)
        XCTAssertEqual(
            AnonymousDraftFolderRegistry.rememberedFolder(for: draftID, in: vaultA, defaults: defaults)?.standardizedFileURL,
            expectedRenamedSub
        )

        let removedCurrent = AnonymousDraftFolderRegistry.removeFolders(
            using: WorkspacePathRemoval(url: renamed),
            in: vaultA,
            currentFolder: expectedRenamedSub,
            defaults: defaults
        )
        XCTAssertEqual(removedCurrent?.standardizedFileURL, vaultA.standardizedFileURL)
        XCTAssertEqual(
            AnonymousDraftFolderRegistry.rememberedFolder(for: draftID, in: vaultA, defaults: defaults)?.standardizedFileURL,
            vaultA.standardizedFileURL
        )

        let ephemeral = vaultA.appendingPathComponent("Ephemeral", isDirectory: true)
        try FileManager.default.createDirectory(at: ephemeral, withIntermediateDirectories: true)
        AnonymousDraftFolderRegistry.remember(ephemeral, id: draftID, in: vaultA, defaults: defaults)
        try FileManager.default.removeItem(at: ephemeral)
        XCTAssertEqual(
            AnonymousDraftFolderRegistry.rememberedFolder(for: draftID, in: vaultA, defaults: defaults)?.standardizedFileURL,
            vaultA.standardizedFileURL
        )
        XCTAssertNil(defaults.dictionary(forKey: AnonymousDraftFolderRegistry.foldersDefaultsKey))
        XCTAssertNil(defaults.dictionary(forKey: AnonymousDraftFolderRegistry.workspacesDefaultsKey))
    }

    func testDraftStoreRejectsSymlinkedBodyAndMetadataWithoutFollowingLinks() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Draft-Symlink-\(UUID().uuidString)", isDirectory: true)
        let directory = base.appendingPathComponent("Drafts", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let secret = base.appendingPathComponent("secret.md")
        try "# Secret\n\nDo not read or overwrite".write(to: secret, atomically: true, encoding: .utf8)
        let secretMeta = base.appendingPathComponent("secret.json")
        try Data("{\"displayName\":\"Leaked\"}".utf8).write(to: secretMeta)

        let id = UUID()
        let draftLink = directory.appendingPathComponent("\(id.uuidString.lowercased()).md")
        let metaLink = directory.appendingPathComponent("\(id.uuidString.lowercased()).json")
        try FileManager.default.createSymbolicLink(at: draftLink, withDestinationURL: secret)
        try FileManager.default.createSymbolicLink(at: metaLink, withDestinationURL: secretMeta)

        let store = AnonymousDraftStore(directory: directory)
        XCTAssertThrowsError(try store.load(id))
        XCTAssertThrowsError(try store.save("# Overwrite", id: id))
        XCTAssertThrowsError(try store.rename(id, to: "Safe Name"))
        XCTAssertNil(store.displayNameOverride(for: id))
        XCTAssertTrue(store.summaries().isEmpty)
        XCTAssertEqual(try String(contentsOf: secret, encoding: .utf8), "# Secret\n\nDo not read or overwrite")
        XCTAssertEqual(try String(contentsOf: secretMeta, encoding: .utf8), "{\"displayName\":\"Leaked\"}")
    }

    private func waitUntil(
        timeout: Duration = .seconds(5),
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), "The anonymous draft operation did not settle before the timeout.")
    }
}
