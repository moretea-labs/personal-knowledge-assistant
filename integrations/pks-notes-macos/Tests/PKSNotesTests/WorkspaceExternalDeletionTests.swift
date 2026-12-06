import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceExternalDeletionTests: XCTestCase {
    private func awaitCondition(
        timeout: Duration = .seconds(4),
        message: String = "The external file change was not observed.",
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(condition(), message)
    }

    func testMovedOrDeletedDirtySourceIsNeverRecreatedAndDraftCanBeRecovered() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-External-Deletion-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let movedNote = root.appendingPathComponent("Moved.md")
        let movedOutside = outside.appendingPathComponent("Moved.md")
        let deletedNote = root.appendingPathComponent("Deleted.md")
        let originalMovedContent = "# Original moved source\n"
        let originalDeletedContent = "# Original deleted source\n"
        try originalMovedContent.write(to: movedNote, atomically: true, encoding: .utf8)
        try originalDeletedContent.write(to: deletedNote, atomically: true, encoding: .utf8)

        let defaults = UserDefaults.standard
        let previousWorkspace = defaults.object(forKey: "PKSNotesWorkspace")
        let previousBookmark = defaults.object(forKey: "PKSNotesWorkspaceBookmark")
        let previousLastOpened = defaults.object(forKey: "PKSNotesLastOpenedMarkdown")
        var recoveredNotes: [URL] = []
        defer {
            NoteNavigationStore.removePath(movedNote, in: root)
            NoteNavigationStore.removePath(deletedNote, in: root)
            for note in recoveredNotes {
                NoteNavigationStore.removePath(note, in: root)
            }
            if let previousWorkspace { defaults.set(previousWorkspace, forKey: "PKSNotesWorkspace") }
            else { defaults.removeObject(forKey: "PKSNotesWorkspace") }
            if let previousBookmark { defaults.set(previousBookmark, forKey: "PKSNotesWorkspaceBookmark") }
            else { defaults.removeObject(forKey: "PKSNotesWorkspaceBookmark") }
            if let previousLastOpened { defaults.set(previousLastOpened, forKey: "PKSNotesLastOpenedMarkdown") }
            else { defaults.removeObject(forKey: "PKSNotesLastOpenedMarkdown") }
        }

        defaults.set(root.path, forKey: "PKSNotesWorkspace")
        defaults.removeObject(forKey: "PKSNotesWorkspaceBookmark")
        defaults.removeObject(forKey: "PKSNotesLastOpenedMarkdown")

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))

        model.openNote(movedNote)
        try await awaitCondition(message: "The moved-source note did not finish opening.") {
            model.selected == movedNote && !model.loadingNote && model.draft == originalMovedContent
        }
        let movedDraft = "# Unsaved draft after external move\n"
        model.draft = movedDraft
        try FileManager.default.moveItem(at: movedNote, to: movedOutside)

        model.noteExternalPaths([movedNote.path], in: root)
        try await awaitCondition(message: "Leafspan did not report that the open source moved.") {
            model.message != nil
        }
        XCTAssertTrue(model.isDirty)
        XCTAssertEqual(model.draft, movedDraft)
        XCTAssertEqual(try String(contentsOf: movedOutside, encoding: .utf8), originalMovedContent)

        model.save()
        XCTAssertFalse(FileManager.default.fileExists(atPath: movedNote.path),
                       "Save must not recreate the externally moved source at its stale path.")
        XCTAssertEqual(try String(contentsOf: movedOutside, encoding: .utf8), originalMovedContent)
        XCTAssertTrue(model.isDirty)
        XCTAssertEqual(model.draft, movedDraft)

        let movedAsyncSaved = await model.saveAsync()
        XCTAssertFalse(movedAsyncSaved,
                       "Production async save must fail closed for an externally moved source.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: movedNote.path),
                       "Async save must not recreate the externally moved source at its stale path.")
        XCTAssertEqual(try String(contentsOf: movedOutside, encoding: .utf8), originalMovedContent)
        XCTAssertTrue(model.isDirty)
        XCTAssertEqual(model.draft, movedDraft)

        let movedRecovery = try XCTUnwrap(model.saveDraftCopy())
        recoveredNotes.append(movedRecovery)
        XCTAssertTrue(WorkspaceFiles.contains(movedRecovery, in: root))
        XCTAssertEqual(try String(contentsOf: movedRecovery, encoding: .utf8), movedDraft)
        XCTAssertFalse(FileManager.default.fileExists(atPath: movedNote.path))
        XCTAssertEqual(try String(contentsOf: movedOutside, encoding: .utf8), originalMovedContent)

        model.draft = model.baseline
        XCTAssertFalse(model.isDirty)
        model.openNote(deletedNote)
        try await awaitCondition(message: "The second note did not finish opening.") {
            model.selected == deletedNote && !model.loadingNote && model.draft == originalDeletedContent
        }
        model.message = nil

        let deletedDraft = "# Unsaved draft after external deletion\n"
        model.draft = deletedDraft
        try FileManager.default.removeItem(at: deletedNote)
        model.noteExternalPaths([deletedNote.path], in: root)
        try await awaitCondition(message: "Leafspan did not report that the open source was deleted.") {
            model.message != nil
        }
        XCTAssertTrue(model.isDirty)
        XCTAssertEqual(model.draft, deletedDraft)

        model.save()
        XCTAssertFalse(FileManager.default.fileExists(atPath: deletedNote.path),
                       "Save must not silently recreate a deleted source file.")
        XCTAssertTrue(model.isDirty)
        XCTAssertEqual(model.draft, deletedDraft)

        let deletedAsyncSaved = await model.saveAsync()
        XCTAssertFalse(deletedAsyncSaved,
                       "Production async save must fail closed for an externally deleted source.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: deletedNote.path),
                       "Async save must not silently recreate a deleted source file.")
        XCTAssertTrue(model.isDirty)
        XCTAssertEqual(model.draft, deletedDraft)

        let deletedRecovery = try XCTUnwrap(model.saveDraftCopy())
        recoveredNotes.append(deletedRecovery)
        XCTAssertTrue(WorkspaceFiles.contains(deletedRecovery, in: root))
        XCTAssertEqual(try String(contentsOf: deletedRecovery, encoding: .utf8), deletedDraft)
        XCTAssertFalse(FileManager.default.fileExists(atPath: deletedNote.path))
    }
}
