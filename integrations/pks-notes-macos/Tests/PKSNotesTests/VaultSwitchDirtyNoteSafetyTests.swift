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
}
