import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceTrashRestoreIntegrationTests: XCTestCase {
    private func awaitCondition(
        timeout: Duration = .seconds(5),
        message: String = "The expected workspace state did not become active.",
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), message)
    }

    func testTrashHidesNavigationAndFinderRestoreReturnsSameLinkedFile() async throws {
        let defaults = UserDefaults.standard
        let workspaceKeys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark", "PKSNotesLastOpenedMarkdown"]
        let previousWorkspace = workspaceKeys.map { defaults.object(forKey: $0) }
        let metadataKeys = ["PKSNotesRecentByWorkspace", "PKSNotesFavoritesByWorkspace"]
        let previousMetadata = metadataKeys.map { defaults.dictionary(forKey: $0) ?? [:] }

        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Trash-Restore-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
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

        let source = root.appendingPathComponent("Source.md")
        let target = root.appendingPathComponent("Target.md")
        let sourceContents = "# Source\n[Target section](Target.md#section)\n"
        let targetContents = "# Target\nThe original linked content remains unchanged.\n"
        try sourceContents.write(to: source, atomically: true, encoding: .utf8)
        try targetContents.write(to: target, atomically: true, encoding: .utf8)

        _ = NoteNavigationStore.recordRecent(target, in: root)
        _ = NoteNavigationStore.toggleFavorite(target, in: root)
        XCTAssertEqual(NoteNavigationStore.recent(in: root), [target])
        XCTAssertEqual(NoteNavigationStore.favorites(in: root), [target])

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(source)
        try await awaitCondition {
            model.selected == source && !model.loadingNote && model.draft == sourceContents
        }

        var trashed: URL?
        defer {
            if let trashed, FileManager.default.fileExists(atPath: trashed.path) {
                try? FileManager.default.moveItem(at: trashed, to: target)
            }
        }

        trashed = model.moveToTrash(target)
        let trashURL = try XCTUnwrap(trashed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashURL.path))
        XCTAssertEqual(try String(contentsOf: trashURL, encoding: .utf8), targetContents)
        XCTAssertEqual(model.selected, source.standardizedFileURL)
        XCTAssertEqual(NoteNavigationStore.recent(in: root), [source])
        XCTAssertFalse(NoteNavigationStore.recent(in: root).contains(target))
        XCTAssertEqual(NoteNavigationStore.favorites(in: root), [])
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), sourceContents)

        // Simulate Finder's Put Back action; the original path and file identity are restored.
        try FileManager.default.moveItem(at: trashURL, to: target)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashURL.path))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), targetContents)
        XCTAssertEqual(
            Set(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { !$0.hasPrefix(".") }),
            ["Source.md", "Target.md"]
        )

        let restored = NotesModel()
        XCTAssertTrue(restored.openWorkspace(root))
        restored.openNote(source)
        try await awaitCondition {
            restored.selected == source && !restored.loadingNote && restored.draft == sourceContents
        }
        XCTAssertTrue(restored.openKnowledgeLink("Target.md#section"))
        try await awaitCondition(message: "The restored original link did not resolve to the returned file.") {
            restored.selected == target.standardizedFileURL && !restored.loadingNote
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), targetContents)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), sourceContents)
        XCTAssertEqual(
            Set(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { !$0.hasPrefix(".") }),
            ["Source.md", "Target.md"],
            "Restoring from Trash must not create a duplicate or alternate target."
        )
    }
}
