import Foundation
import Testing
@testable import LeafspanShared

@Suite("SecurityAndPortability edge cases")
struct SecurityAndPortabilityTests {
    @Test("Export rejects metadata keys with leading or trailing whitespace")
    func exportRejectsUntrimmedMetadataKey() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("leafspan-sec-\(UUID().uuidString)", isDirectory: true)
        let workspace = tempRoot.appendingPathComponent("workspace", isDirectory: true)
        let backup = tempRoot.appendingPathComponent("backup", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try Data("# Note\n".utf8).write(to: workspace.appendingPathComponent("note.md"))

        do {
            _ = try LeafspanPortableExportManager.exportBackup(
                from: workspace,
                to: backup,
                appVersion: "1.5",
                coreSchemaVersion: 1,
                extraUserMetadata: ["settings.json ": Data("{}".utf8)],
                fileManager: fm
            )
            Issue.record("Expected unsafePath error for metadata key with trailing whitespace")
        } catch let error as LeafspanBackupError {
            #expect(error == .unsafePath(".leafspan/settings.json "))
        }
    }

    @Test("Restore rejects duplicate manifest entries differing only by path separator")
    func restoreRejectsDuplicateBackslashPath() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("leafspan-sec-\(UUID().uuidString)", isDirectory: true)
        let backup = tempRoot.appendingPathComponent("backup", isDirectory: true)
        let payload = backup.appendingPathComponent("payload/docs", isDirectory: true)
        let target = tempRoot.appendingPathComponent("target", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        try fm.createDirectory(at: payload, withIntermediateDirectories: true)
        let fileData = Data("hello".utf8)
        try fileData.write(to: payload.appendingPathComponent("a.md"))
        let digest = LeafspanSafeFileWriter.sha256Hex(fileData)

        let manifest = LeafspanUserDataBackupManifest(
            formatVersion: LeafspanCompatibilityMatrix.currentBackupFormatVersion,
            appVersion: "1.5",
            coreSchemaVersion: 1,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            workspaceFingerprint: "fp",
            entries: [
                LeafspanBackupManifestEntry(
                    relativePath: "docs/a.md",
                    sha256: digest,
                    byteCount: UInt64(fileData.count),
                    category: .canonicalDocument
                ),
                LeafspanBackupManifestEntry(
                    relativePath: "docs\\a.md",
                    sha256: digest,
                    byteCount: UInt64(fileData.count),
                    category: .canonicalDocument
                )
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: backup.appendingPathComponent("manifest.json"))

        do {
            _ = try LeafspanPortableExportManager.restoreBackup(
                from: backup,
                to: target,
                fileManager: fm
            )
            Issue.record("Expected invalidManifest error for duplicate normalized relative paths")
        } catch let error as LeafspanBackupError {
            #expect(error == .invalidManifest)
        }
    }
}
