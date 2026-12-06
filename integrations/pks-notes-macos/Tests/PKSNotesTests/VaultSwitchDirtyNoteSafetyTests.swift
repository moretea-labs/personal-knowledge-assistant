import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class VaultSwitchDirtyNoteSafetyTests: XCTestCase {
    private func awaitCondition(
        timeout: Duration = .seconds(4),
        message: String = "The selected Vault note did not finish opening.",
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(condition(), message)
    }

    func testSwitchingVaultSavesDirtyNoteOnlyToItsOriginalVault() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Vault-Switch-Safety-\(UUID().uuidString)", isDirectory: true)
        let vaultA = base.appendingPathComponent("Vault-A", isDirectory: true)
        let vaultB = base.appendingPathComponent("Vault-B", isDirectory: true)
        let folderA = vaultA.appendingPathComponent("Notes", isDirectory: true)
        let folderB = vaultB.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let noteA = folderA.appendingPathComponent("Shared.md")
        let noteB = folderB.appendingPathComponent("Shared.md")
        let originalA = "# Vault A original\n"
        let originalB = "# Vault B original\n"
        let draftA = "# Vault A edited draft\n"
        try originalA.write(to: noteA, atomically: true, encoding: .utf8)
        try originalB.write(to: noteB, atomically: true, encoding: .utf8)

        let defaults = UserDefaults.standard
        let previousWorkspace = defaults.object(forKey: "PKSNotesWorkspace")
        let previousBookmark = defaults.object(forKey: "PKSNotesWorkspaceBookmark")
        let previousLastOpened = defaults.object(forKey: "PKSNotesLastOpenedMarkdown")
        defer {
            NoteNavigationStore.removePath(noteA, in: vaultA)
            NoteNavigationStore.removePath(noteB, in: vaultB)
            if let previousWorkspace { defaults.set(previousWorkspace, forKey: "PKSNotesWorkspace") }
            else { defaults.removeObject(forKey: "PKSNotesWorkspace") }
            if let previousBookmark { defaults.set(previousBookmark, forKey: "PKSNotesWorkspaceBookmark") }
            else { defaults.removeObject(forKey: "PKSNotesWorkspaceBookmark") }
            if let previousLastOpened { defaults.set(previousLastOpened, forKey: "PKSNotesLastOpenedMarkdown") }
            else { defaults.removeObject(forKey: "PKSNotesLastOpenedMarkdown") }
        }

        defaults.set(vaultA.path, forKey: "PKSNotesWorkspace")
        defaults.removeObject(forKey: "PKSNotesWorkspaceBookmark")
        defaults.removeObject(forKey: "PKSNotesLastOpenedMarkdown")

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(vaultA))
        model.openNote(noteA)
        try await awaitCondition(message: "Vault A note did not finish opening.") {
            model.selected == noteA && !model.loadingNote && model.draft == originalA
        }

        model.draft = draftA
        XCTAssertTrue(model.isDirty)
        XCTAssertTrue(model.openWorkspace(vaultB),
                      "Switching Vaults should safely flush the dirty note under Vault A authority.")
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(try String(contentsOf: noteA, encoding: .utf8), draftA)
        XCTAssertEqual(try String(contentsOf: noteB, encoding: .utf8), originalB,
                       "The same relative path in Vault B must never receive Vault A's draft.")
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: vaultB.appendingPathComponent("Shared.md").path
        ))

        model.openNote(noteB)
        try await awaitCondition(message: "Vault B note did not finish opening.") {
            model.selected == noteB && !model.loadingNote && model.draft == originalB
        }

        XCTAssertTrue(model.openWorkspace(vaultA))
        model.openNote(noteA)
        try await awaitCondition(message: "Returning to Vault A did not reopen its saved note.") {
            model.selected == noteA && !model.loadingNote && model.draft == draftA
        }
        XCTAssertEqual(try String(contentsOf: noteA, encoding: .utf8), draftA)
        XCTAssertEqual(try String(contentsOf: noteB, encoding: .utf8), originalB)
    }

    func testSearchAndRecentsStayScopedWhenSwitchingSameNameNotesAcrossVaults() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Vault-Search-Isolation-\(UUID().uuidString)", isDirectory: true)
        let vaultA = base.appendingPathComponent("Vault-A", isDirectory: true)
        let vaultB = base.appendingPathComponent("Vault-B", isDirectory: true)
        let folderA = vaultA.appendingPathComponent("Notes", isDirectory: true)
        let folderB = vaultB.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let noteA = folderA.appendingPathComponent("Shared.md")
        let noteB = folderB.appendingPathComponent("Shared.md")
        let bodyA = "# Same name\n\nalpha-vault-only-token\n"
        let bodyB = "# Same name\n\nbeta-vault-only-token\n"
        try bodyA.write(to: noteA, atomically: true, encoding: .utf8)
        try bodyB.write(to: noteB, atomically: true, encoding: .utf8)

        let defaults = UserDefaults.standard
        let keys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark", "PKSNotesLastOpenedMarkdown"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            NoteNavigationStore.removePath(noteA, in: vaultA)
            NoteNavigationStore.removePath(noteB, in: vaultB)
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        keys.forEach { defaults.removeObject(forKey: $0) }

        let model = NotesModel()

        XCTAssertTrue(model.openWorkspace(vaultA))
        model.openNote(noteA)
        try await awaitCondition(message: "Vault A note did not finish opening.") {
            model.selected == noteA && !model.loadingNote && model.draft == bodyA
        }
        XCTAssertEqual(model.recentNotes.map(\.standardizedFileURL), [noteA.standardizedFileURL])

        let alphaInA = await model.searchWorkspace("alpha-vault-only-token")
        XCTAssertEqual(alphaInA.hits.map(\.uri), [noteA.path])
        let betaInA = await model.searchWorkspace("beta-vault-only-token")
        XCTAssertTrue(betaInA.hits.isEmpty)

        XCTAssertTrue(model.openWorkspace(vaultB))
        XCTAssertTrue(model.recentNotes.isEmpty,
                      "Vault B must not inherit Vault A's Recent list.")
        let alphaInB = await model.searchWorkspace("alpha-vault-only-token")
        XCTAssertTrue(alphaInB.hits.isEmpty,
                      "Vault A search hits must not leak into Vault B.")
        let betaInB = await model.searchWorkspace("beta-vault-only-token")
        XCTAssertEqual(betaInB.hits.map(\.uri), [noteB.path])

        model.openNote(noteB)
        try await awaitCondition(message: "Vault B note did not finish opening.") {
            model.selected == noteB && !model.loadingNote && model.draft == bodyB
        }
        XCTAssertEqual(model.recentNotes.map(\.standardizedFileURL), [noteB.standardizedFileURL])

        XCTAssertTrue(model.openWorkspace(vaultA))
        XCTAssertEqual(model.recentNotes.map(\.standardizedFileURL), [noteA.standardizedFileURL],
                       "Returning to Vault A must restore only Vault A's Recent list.")
        let betaAfterReturn = await model.searchWorkspace("beta-vault-only-token")
        XCTAssertTrue(betaAfterReturn.hits.isEmpty)
        let alphaAfterReturn = await model.searchWorkspace("alpha-vault-only-token")
        XCTAssertEqual(alphaAfterReturn.hits.map(\.uri), [noteA.path])
    }

}
