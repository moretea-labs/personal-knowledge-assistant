import Foundation
import XCTest
@testable import PKSNotes

private actor EmptyBookmarkRecoveryLibraryProvider: LibrarySearchProviding {
    func search(
        _ query: String,
        mode: String,
        limit: Int,
        excludeURI: String?
    ) async throws -> [SearchHit] {
        []
    }
}

@MainActor
final class WorkspaceBookmarkRecoveryTests: XCTestCase {
    func testUnavailableRegisteredWorkspaceFailsClosedWithoutReplacingCurrentWorkspace() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Workspace-Bookmark-Recovery-\(UUID().uuidString)", isDirectory: true)
        let currentWorkspace = base.appendingPathComponent("Current", isDirectory: true)
        try FileManager.default.createDirectory(at: currentWorkspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = currentWorkspace.appendingPathComponent("Keep.md")
        try "# Keep\n".write(to: note, atomically: true, encoding: .utf8)

        let defaults = UserDefaults.standard
        let keys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark"]
        let previous = keys.map { defaults.object(forKey: $0) }
        keys.forEach { defaults.removeObject(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        let model = NotesModel(libraryProvider: EmptyBookmarkRecoveryLibraryProvider())
        XCTAssertTrue(model.openWorkspace(currentWorkspace))
        let originalRoot = model.root

        let unavailable = RegisteredVault(
            path: base.appendingPathComponent("Missing", isDirectory: true).path,
            name: "Missing",
            bookmarkData: Data("not-a-bookmark".utf8),
            lastOpenedAt: Date()
        )

        XCTAssertFalse(model.openRegisteredVault(unavailable))
        XCTAssertEqual(
            model.root,
            originalRoot,
            "An unreadable registered Workspace must not replace the current Workspace with an empty or unrelated root."
        )
        XCTAssertEqual(
            model.message,
            AppLanguage.current.text("This Workspace is no longer available. Choose it again.")
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
    }

    func testCurrentWorkspaceCannotBeForgottenWithoutSwitchingAway() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Workspace-Forget-Guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let defaults = UserDefaults.standard
        let keys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark"]
        let previous = keys.map { defaults.object(forKey: $0) }
        keys.forEach { defaults.removeObject(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        let model = NotesModel(libraryProvider: EmptyBookmarkRecoveryLibraryProvider())
        XCTAssertTrue(model.openWorkspace(base))

        let current = RegisteredVault(
            path: base.standardizedFileURL.resolvingSymlinksInPath().path,
            name: base.lastPathComponent,
            bookmarkData: Data(),
            lastOpenedAt: Date()
        )
        model.forgetRegisteredVault(current)

        XCTAssertEqual(model.root, base.standardizedFileURL.resolvingSymlinksInPath())
        XCTAssertEqual(
            model.message,
            AppLanguage.current.text("Switch to another directory before removing the current one.")
        )
    }
}
