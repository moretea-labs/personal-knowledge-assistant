import Foundation
import XCTest
@testable import PKSNotes

private actor EmptyVaultLibraryProvider: LibrarySearchProviding {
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
final class VaultSwitchIsolationTests: XCTestCase {
    private func awaitCondition(
        timeout: Duration = .seconds(4),
        message: String = "The workspace search did not settle.",
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), message)
    }

    func testSwitchingVaultIsolatesSearchRecentAndFavorites() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Vault-Isolation-\(UUID().uuidString)", isDirectory: true)
        let vaultA = base.appendingPathComponent("Vault-A", isDirectory: true)
        let vaultB = base.appendingPathComponent("Vault-B", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vaultB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let noteA = vaultA.appendingPathComponent("Overview.md")
        let noteB = vaultB.appendingPathComponent("Overview.md")
        try "# Vault A\nvault-a-only-needle\n".write(to: noteA, atomically: true, encoding: .utf8)
        try "# Vault B\nvault-b-only-needle\n".write(to: noteB, atomically: true, encoding: .utf8)

        let defaults = UserDefaults.standard
        let workspaceKeys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark", "PKSNotesLastOpenedMarkdown"]
        let previousWorkspaceValues = workspaceKeys.map { defaults.object(forKey: $0) }
        let metadataKeys = ["PKSNotesRecentByWorkspace", "PKSNotesFavoritesByWorkspace"]
        let previousMetadata = metadataKeys.map { key -> [String: Any] in
            let dictionary = defaults.dictionary(forKey: key) ?? [:]
            return [
                vaultA.path: dictionary[vaultA.path] ?? NSNull(),
                vaultB.path: dictionary[vaultB.path] ?? NSNull()
            ]
        }
        defer {
            for (key, value) in zip(workspaceKeys, previousWorkspaceValues) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            for (key, previous) in zip(metadataKeys, previousMetadata) {
                var current = defaults.dictionary(forKey: key) ?? [:]
                for root in [vaultA.path, vaultB.path] {
                    if let value = previous[root], !(value is NSNull) { current[root] = value }
                    else { current.removeValue(forKey: root) }
                }
                defaults.set(current, forKey: key)
            }
        }

        _ = NoteNavigationStore.recordRecent(noteA, in: vaultA)
        _ = NoteNavigationStore.toggleFavorite(noteA, in: vaultA)
        _ = NoteNavigationStore.recordRecent(noteB, in: vaultB)
        _ = NoteNavigationStore.toggleFavorite(noteB, in: vaultB)

        let model = NotesModel(libraryProvider: EmptyVaultLibraryProvider())
        XCTAssertTrue(model.openWorkspace(vaultA))
        XCTAssertEqual(model.recentNotes, [noteA])
        XCTAssertEqual(model.favoriteNotes, [noteA])

        model.query = "vault-a-only-needle"
        model.search()
        try await awaitCondition(message: "Vault A's unique search hit was not published.") {
            !model.searching && model.hits.map(\.uri) == [noteA.path]
        }

        XCTAssertTrue(model.openWorkspace(vaultB))
        XCTAssertEqual(model.query, "")
        XCTAssertTrue(model.hits.isEmpty)
        XCTAssertEqual(model.recentNotes, [noteB],
                       "Vault B must not inherit Vault A's Recent entries.")
        XCTAssertEqual(model.favoriteNotes, [noteB],
                       "Vault B must not inherit Vault A's Favorites.")

        model.query = "vault-a-only-needle"
        model.search()
        try await awaitCondition(message: "Vault B's search did not settle.") {
            !model.searching
        }
        XCTAssertTrue(model.hits.isEmpty,
                      "A Vault A-only body match must never appear in Vault B search results.")
        XCTAssertEqual(try String(contentsOf: noteA, encoding: .utf8),
                       "# Vault A\nvault-a-only-needle\n")
        XCTAssertEqual(try String(contentsOf: noteB, encoding: .utf8),
                       "# Vault B\nvault-b-only-needle\n")
    }
}
