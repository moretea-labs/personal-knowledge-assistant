import Foundation
import XCTest
@testable import PKSNotes

final class VaultRegistryTests: XCTestCase {
    func testRegistrationDeduplicatesCanonicalPathAndPersistsMostRecentBookmark() throws {
        let suiteName = "VaultRegistryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Vault-Registry-\(UUID().uuidString)", isDirectory: true)
        let vaultA = base.appendingPathComponent("Vault A", isDirectory: true)
        let vaultB = base.appendingPathComponent("Vault B", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vaultB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let registry = VaultRegistry(defaults: defaults)
        registry.register(
            url: vaultA,
            bookmarkData: Data([1]),
            lastOpenedAt: Date(timeIntervalSince1970: 1)
        )
        registry.register(
            url: vaultB,
            bookmarkData: Data([2]),
            lastOpenedAt: Date(timeIntervalSince1970: 2)
        )
        registry.register(
            url: vaultA,
            bookmarkData: Data([3]),
            lastOpenedAt: Date(timeIntervalSince1970: 3)
        )

        let restored = VaultRegistry(defaults: defaults).all()
        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(restored.map(\.path), [vaultA.resolvingSymlinksInPath().path, vaultB.resolvingSymlinksInPath().path])
        XCTAssertEqual(restored.first?.name, "Vault A")
        XCTAssertEqual(restored.first?.bookmarkData, Data([3]))
    }

    func testRemovingRegistrationNeverDeletesTheVaultOrItsFiles() throws {
        let suiteName = "VaultRegistryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let vault = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Vault-Forget-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: vault) }
        let note = vault.appendingPathComponent("Keep.md")
        try "# Keep".write(to: note, atomically: true, encoding: .utf8)

        let registry = VaultRegistry(defaults: defaults)
        registry.register(url: vault, bookmarkData: Data([7]))
        registry.remove(path: vault.path)

        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
        XCTAssertTrue(VaultRegistry(defaults: defaults).all().isEmpty)
    }
}
