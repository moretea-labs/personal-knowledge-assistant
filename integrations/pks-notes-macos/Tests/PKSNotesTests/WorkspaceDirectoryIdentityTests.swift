import Foundation
import XCTest
@testable import PKSNotes

final class WorkspaceDirectoryIdentityTests: XCTestCase {
    func testCanonicalDirectoryResolvesSymlinkAndRejectsFiles() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Directory-Identity-\(UUID().uuidString)", isDirectory: true)
        let real = base.appendingPathComponent("Real Notes", isDirectory: true)
        let alias = base.appendingPathComponent("Notes Alias", isDirectory: true)
        let file = base.appendingPathComponent("Note.md")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        try "# Note".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: base) }

        XCTAssertEqual(
            WorkspaceFiles.canonicalDirectoryURL(alias)?.path,
            real.standardizedFileURL.resolvingSymlinksInPath().path
        )
        XCTAssertNil(WorkspaceFiles.canonicalDirectoryURL(file))
    }

    func testRegistryDeduplicatesLegacySymlinkAliasesByRealPath() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Directory-Registry-\(UUID().uuidString)", isDirectory: true)
        let real = base.appendingPathComponent("Real Notes", isDirectory: true)
        let alias = base.appendingPathComponent("Notes Alias", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        defer { try? FileManager.default.removeItem(at: base) }

        let suiteName = "Leafspan-Directory-Registry-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let realPath = real.standardizedFileURL.resolvingSymlinksInPath().path
        let aliasPath = alias.standardizedFileURL.path
        let oldEntries = [
            RegisteredVault(
                path: realPath,
                name: "Old Name",
                bookmarkData: Data([1]),
                lastOpenedAt: Date(timeIntervalSince1970: 1)
            ),
            RegisteredVault(
                path: aliasPath,
                name: "Alias Name",
                bookmarkData: Data([2]),
                lastOpenedAt: Date(timeIntervalSince1970: 2)
            )
        ]
        defaults.set(try JSONEncoder().encode(oldEntries), forKey: "LeafspanRegisteredVaultsV1")

        let registry = VaultRegistry(defaults: defaults)
        let entries = registry.all()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.path, realPath)
        XCTAssertEqual(entries.first?.name, real.lastPathComponent)
        XCTAssertEqual(entries.first?.bookmarkData, Data([2]))

        let persisted = try XCTUnwrap(defaults.data(forKey: "LeafspanRegisteredVaultsV1"))
        let persistedEntries = try JSONDecoder().decode([RegisteredVault].self, from: persisted)
        XCTAssertEqual(persistedEntries.count, 1)
        XCTAssertEqual(persistedEntries.first?.path, realPath)
    }

    func testDistinctPhysicalDirectoriesRemainSeparateWorkspaces() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Multiple-Workspaces-\(UUID().uuidString)", isDirectory: true)
        let notes = base.appendingPathComponent("Notes", isDirectory: true)
        let spring = base.appendingPathComponent("Spring", isDirectory: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: spring, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let suiteName = "Leafspan-Multiple-Workspaces-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let registry = VaultRegistry(defaults: defaults)
        registry.register(url: notes, bookmarkData: Data([1]))
        registry.register(url: spring, bookmarkData: Data([2]))

        let entries = registry.all()
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(Set(entries.map(\.path)), Set([notes.path, spring.path]))
        XCTAssertNotEqual(entries[0].path, entries[1].path)
    }
}
