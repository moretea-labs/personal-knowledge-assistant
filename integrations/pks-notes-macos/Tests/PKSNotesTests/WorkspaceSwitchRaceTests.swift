import Foundation
import XCTest
@testable import PKSNotes

private actor EmptyWorkspaceRaceLibraryProvider: LibrarySearchProviding {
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
final class WorkspaceSwitchRaceTests: XCTestCase {
    private func awaitCondition(
        timeout: Duration = .seconds(4),
        message: String,
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), message)
    }

    func testLateWorkspaceRefreshCannotReplaceWinningWorkspaceAfterRapidSwitch() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Workspace-Race-\(UUID().uuidString)", isDirectory: true)
        let workspaceA = base.appendingPathComponent("Workspace-A", isDirectory: true)
        let workspaceB = base.appendingPathComponent("Workspace-B", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workspaceB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let noteA = workspaceA.appendingPathComponent("A-only.md")
        let noteB = workspaceB.appendingPathComponent("B-only.md")
        try "# A\n".write(to: noteA, atomically: true, encoding: .utf8)
        try "# B\n".write(to: noteB, atomically: true, encoding: .utf8)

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

        let aScanStarted = DispatchSemaphore(value: 0)
        let releaseAScan = DispatchSemaphore(value: 0)
        let canonicalA = workspaceA.standardizedFileURL.resolvingSymlinksInPath()
        let model = NotesModel(
            libraryProvider: EmptyWorkspaceRaceLibraryProvider(),
            workspaceTreeLoader: { root, recursive in
                if root.standardizedFileURL.resolvingSymlinksInPath() == canonicalA {
                    aScanStarted.signal()
                    _ = releaseAScan.wait(timeout: .now() + 3)
                }
                return WorkspaceFiles.tree(in: root, recursive: recursive)
            }
        )

        XCTAssertTrue(model.openWorkspace(workspaceA))
        XCTAssertEqual(
            aScanStarted.wait(timeout: .now() + 2),
            .success,
            "Workspace A refresh must start before switching away."
        )

        XCTAssertTrue(model.openWorkspace(workspaceB))
        try await awaitCondition(
            message: "Workspace B should publish its own shallow tree while A is still delayed."
        ) {
            model.root?.standardizedFileURL == workspaceB.standardizedFileURL
                && model.files.map(\.url.standardizedFileURL) == [noteB.standardizedFileURL]
        }

        releaseAScan.signal()
        try await Task.sleep(for: .milliseconds(250))

        XCTAssertEqual(model.root?.standardizedFileURL, workspaceB.standardizedFileURL)
        XCTAssertEqual(
            model.files.map(\.url.standardizedFileURL),
            [noteB.standardizedFileURL],
            "A late Workspace A refresh must never replace Workspace B's published tree."
        )
        XCTAssertFalse(
            model.files.contains { $0.url.standardizedFileURL == noteA.standardizedFileURL },
            "No stale Workspace A row may leak into the winning Workspace B tree."
        )
    }
}
