import Foundation
import Testing
@testable import LeafspanShared

@Suite("Cloud Conflict Resolution")
struct CloudConflictResolutionTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-ConflictRes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("loadDiff resolves evicted placeholder download target to canonical URL")
    func loadDiffEvictedPlaceholder() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let placeholder = root.appendingPathComponent(".CloudNote.md.icloud")
        try Data("bplist00".utf8).write(to: placeholder)
        let item = LeafspanCloudConflictItem(
            url: placeholder,
            relativePath: ".CloudNote.md.icloud",
            kind: .evictedPlaceholder,
            unresolvedVersionCount: 0,
            conflictCopyURLs: []
        )

        let payload = LeafspanCloudConflictDetector.loadDiff(for: item)
        #expect(payload.status == .evictedPlaceholder(downloadTarget: placeholder))
        #expect(payload.lines.isEmpty)
        #expect(payload.selectedConflictVersionURL == nil)
    }

    @Test("loadDiff diffs unresolved file provider versions using newest snapshot and flags evicted or binary states")
    func loadDiffFileProviderVersions() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let current = root.appendingPathComponent("Lecture.md")
        try "line 1\nlocal edit\nline 3".write(to: current, atomically: true, encoding: .utf8)

        let olderVersion = root.appendingPathComponent("older-version.md")
        let newerVersion = root.appendingPathComponent("newer-version.md")
        try "line 1\nolder\nline 3".write(to: olderVersion, atomically: true, encoding: .utf8)
        try "line 1\nremote edit\nline 3".write(to: newerVersion, atomically: true, encoding: .utf8)

        let item = LeafspanCloudConflictItem(
            url: current,
            relativePath: "Lecture.md",
            kind: .unresolvedFileProviderVersions,
            unresolvedVersionCount: 2,
            conflictCopyURLs: []
        )

        let payload = LeafspanCloudConflictDetector.loadDiff(
            for: item,
            versionsProvider: { _ in
                [
                    LeafspanCloudConflictVersionSnapshot(url: olderVersion, modificationDate: Date(timeIntervalSince1970: 100)),
                    LeafspanCloudConflictVersionSnapshot(url: newerVersion, modificationDate: Date(timeIntervalSince1970: 200))
                ]
            }
        )
        #expect(payload.status == .available)
        #expect(payload.selectedConflictVersionURL == newerVersion)
        #expect(payload.unresolvedVersionCount == 2)
        #expect(payload.lines.map(\.kind) == [.unchanged, .removed, .added, .unchanged])
        #expect(payload.lines[1].text == "local edit")
        #expect(payload.lines[2].text == "remote edit")

        // Evicted selected version surfaces downloadTarget instead of Preview Unavailable.
        let evictedVersion = root.appendingPathComponent("RemoteVersion.md")
        let evictedPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedVersion)
        try Data("bplist00".utf8).write(to: evictedPlaceholder)

        let evictedPayload = LeafspanCloudConflictDetector.loadDiff(
            for: item,
            versionsProvider: { _ in
                [LeafspanCloudConflictVersionSnapshot(url: evictedVersion, modificationDate: Date(timeIntervalSince1970: 300))]
            }
        )
        #expect(evictedPayload.status == .evictedPlaceholder(downloadTarget: evictedPlaceholder))
        #expect(evictedPayload.selectedConflictVersionURL == evictedVersion)

        // Binary conflict version keeps selectedConflictVersionURL so user can still choose Use Cloud Version.
        let binaryVersion = root.appendingPathComponent("binary.dat")
        try Data([0xFF, 0xFE, 0x00, 0x01]).write(to: binaryVersion)
        let binaryPayload = LeafspanCloudConflictDetector.loadDiff(
            for: item,
            versionsProvider: { _ in
                [LeafspanCloudConflictVersionSnapshot(url: binaryVersion, modificationDate: Date(timeIntervalSince1970: 400))]
            }
        )
        #expect(binaryPayload.status == .binaryOrUnavailable)
        #expect(binaryPayload.selectedConflictVersionURL == binaryVersion)

        // Empty versions list safely reports unavailable with nil selection.
        let emptyPayload = LeafspanCloudConflictDetector.loadDiff(for: item, versionsProvider: { _ in [] })
        #expect(emptyPayload.status == .binaryOrUnavailable)
        #expect(emptyPayload.selectedConflictVersionURL == nil)
    }

    @Test("loadDiff for conflictCopy detects evicted original and binary original")
    func loadDiffConflictCopyGuards() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let orig = root.appendingPathComponent("Deck.md")
        let copy = root.appendingPathComponent("Deck (Conflict 2026-12-28 10-00-00).md")
        try "conflict content".write(to: copy, atomically: true, encoding: .utf8)

        let item = LeafspanCloudConflictItem(
            url: copy,
            relativePath: copy.lastPathComponent,
            kind: .conflictCopy,
            unresolvedVersionCount: 0,
            conflictCopyURLs: [copy]
        )

        // Missing original compares against empty baseline.
        let missingOrigPayload = LeafspanCloudConflictDetector.loadDiff(for: item)
        #expect(missingOrigPayload.status == .available)
        #expect(missingOrigPayload.lines.map(\.kind) == [.removed, .added])
        #expect(missingOrigPayload.lines.last?.text == "conflict content")

        // Evicted original prompts download for original file.
        let origPlaceholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: orig)
        try Data("bplist00".utf8).write(to: origPlaceholder)
        let evictedOrigPayload = LeafspanCloudConflictDetector.loadDiff(for: item)
        #expect(evictedOrigPayload.status == .evictedPlaceholder(downloadTarget: origPlaceholder))
        try? FileManager.default.removeItem(at: origPlaceholder)

        // Binary original returns unavailable rather than false full-file diff.
        try Data([0xFF, 0x00, 0xFE]).write(to: orig)
        let binaryOrigPayload = LeafspanCloudConflictDetector.loadDiff(for: item)
        #expect(binaryOrigPayload.status == .binaryOrUnavailable)
    }

    @Test("requestDownloadForEvictedItem triggers canonical ubiquitous download and surfaces errors")
    func requestDownloadForEvictedItem() throws {
        final class RecordingFileManager: FileManager, @unchecked Sendable {
            var requestedURLs: [URL] = []
            var errorToThrow: Error?

            override func startDownloadingUbiquitousItem(at url: URL) throws {
                requestedURLs.append(url)
                if let errorToThrow {
                    throw errorToThrow
                }
            }
        }

        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let placeholder = root.appendingPathComponent(".Draft.md.icloud")
        try Data("bplist00".utf8).write(to: placeholder)

        let fm = RecordingFileManager()
        let target = try LeafspanCloudConflictDetector.requestDownloadForEvictedItem(at: placeholder, fileManager: fm)
        #expect(target == placeholder)
        #expect(fm.requestedURLs == [placeholder])

        fm.errorToThrow = CocoaError(.ubiquitousFileNotUploadedDueToQuota)
        #expect(throws: CocoaError.self) {
            try LeafspanCloudConflictDetector.requestDownloadForEvictedItem(at: placeholder, fileManager: fm)
        }
    }

    @Test("resolveConflict archives replaced original into resolved-conflicts without re-triggering scan")
    func resolveConflictArchivesWithoutRetriggeringScan() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let note = root.appendingPathComponent("Specs.md")
        let replacement = root.appendingPathComponent("incoming-version.md")
        try "old local".write(to: note, atomically: true, encoding: .utf8)
        try "new cloud".write(to: replacement, atomically: true, encoding: .utf8)

        let archived = try LeafspanCloudConflictDetector.resolveConflict(
            at: note,
            strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: replacement),
            workspaceRoot: root,
            now: Date(timeIntervalSince1970: 1_766_900_000)
        )
        #expect(archived != nil)
        #expect(archived?.path.contains(LeafspanCloudConflictDetector.resolvedArchiveDirectoryName) == true)
        #expect(try String(contentsOf: note, encoding: .utf8) == "new cloud")
        if let archived {
            #expect(try String(contentsOf: archived, encoding: .utf8) == "old local")
        }
        #expect(LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root).isEmpty)
    }

    @Test("resolveStandaloneConflictCopy replaces .leafnote directory package without EISDIR and rejects package symlinks")
    func resolveStandaloneConflictCopyDirectoryPackage() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let origPkg = root.appendingPathComponent("Sketch.leafnote", isDirectory: true)
        let copyPkg = root.appendingPathComponent("Sketch (Conflict 2026-12-29 10-00-00).leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: origPkg, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: copyPkg, withIntermediateDirectories: true)
        try Data("orig-doc".utf8).write(to: origPkg.appendingPathComponent("document.json"))
        try Data("copy-doc".utf8).write(to: copyPkg.appendingPathComponent("document.json"))

        let item = LeafspanCloudConflictItem(
            url: copyPkg,
            relativePath: copyPkg.lastPathComponent,
            kind: .conflictCopy,
            unresolvedVersionCount: 0,
            conflictCopyURLs: [copyPkg]
        )
        let diffPayload = LeafspanCloudConflictDetector.loadDiff(for: item)
        #expect(diffPayload.status == .binaryOrUnavailable)

        let archived = try LeafspanCloudConflictDetector.resolveStandaloneConflictCopy(
            at: copyPkg,
            strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: copyPkg),
            workspaceRoot: root,
            now: Date(timeIntervalSince1970: 1_766_900_000)
        )
        #expect(archived != nil)
        #expect(!FileManager.default.fileExists(atPath: copyPkg.path))
        #expect(try Data(contentsOf: origPkg.appendingPathComponent("document.json")) == Data("copy-doc".utf8))
        if let archived {
            #expect(archived.path.contains(LeafspanCloudConflictDetector.resolvedArchiveDirectoryName))
            #expect(try Data(contentsOf: archived.appendingPathComponent("document.json")) == Data("orig-doc".utf8))
        }
        #expect(LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root).isEmpty)

        // Symlink inside conflict package must be rejected without modifying the original package.
        let badCopyPkg = root.appendingPathComponent("Sketch (Conflict 2026-12-29 10-05-00).leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: badCopyPkg, withIntermediateDirectories: true)
        let secretTarget = root.appendingPathComponent("secret.txt")
        try "secret".write(to: secretTarget, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: badCopyPkg.appendingPathComponent("leak.txt"),
            withDestinationURL: secretTarget
        )
        #expect(throws: Error.self) {
            try LeafspanCloudConflictDetector.resolveStandaloneConflictCopy(
                at: badCopyPkg,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: badCopyPkg),
                workspaceRoot: root
            )
        }
        #expect(try Data(contentsOf: origPkg.appendingPathComponent("document.json")) == Data("copy-doc".utf8))
    }
}
