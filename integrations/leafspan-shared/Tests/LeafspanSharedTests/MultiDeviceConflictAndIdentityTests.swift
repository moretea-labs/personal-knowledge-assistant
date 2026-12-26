import Foundation
import Testing
@testable import LeafspanShared

@Suite("MultiDeviceConflictAndIdentity")
struct MultiDeviceConflictAndIdentityTests {
    private func makeTempDir(prefix: String = "leafspan-mdci") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("matchRenamedOrMoved finds relocated file inside workspace and ignores other workspaces")
    func matchRenamedOrMovedFindsRelocatedFile() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let otherWS = base.appendingPathComponent("other-ws", isDirectory: true)
        try FileManager.default.createDirectory(at: ws.appendingPathComponent("Sub"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherWS, withIntermediateDirectories: true)

        let original = ws.appendingPathComponent("draft.md")
        try "important note".write(to: original, atomically: true, encoding: .utf8)

        let identity = try LeafspanFileIdentityResolver.resolve(url: original, workspaceRoot: ws)

        // Direct hit before moving
        let directMatch = LeafspanFileIdentityResolver.matchRenamedOrMoved(identity: identity, in: ws)
        #expect(directMatch?.standardizedFileURL.path == LeafspanWorkspaceIdentity.canonicalRoot(original).path)

        // Different workspace must never match even if file exists
        #expect(LeafspanFileIdentityResolver.matchRenamedOrMoved(identity: identity, in: otherWS) == nil)

        // Rename/move preserves physical identity (inode / documentIdentifier)
        let moved = ws.appendingPathComponent("Sub/renamed.md")
        try FileManager.default.moveItem(at: original, to: moved)

        let relocatedMatch = LeafspanFileIdentityResolver.matchRenamedOrMoved(identity: identity, in: ws)
        #expect(relocatedMatch?.standardizedFileURL.path == LeafspanWorkspaceIdentity.canonicalRoot(moved).path)
    }

    @Test("matchRenamedOrMoved returns nil after file deletion and skips symlinks")
    func matchRenamedOrMovedMissingAndSymlinkSafety() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws = base.appendingPathComponent("ws", isDirectory: true)
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)

        let outside = base.appendingPathComponent("outside.md")
        try "outside".write(to: outside, atomically: true, encoding: .utf8)

        let target = ws.appendingPathComponent("temp.md")
        try "temp".write(to: target, atomically: true, encoding: .utf8)
        let identity = try LeafspanFileIdentityResolver.resolve(url: target, workspaceRoot: ws)

        try FileManager.default.removeItem(at: target)
        let symlink = ws.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: outside)

        #expect(LeafspanFileIdentityResolver.matchRenamedOrMoved(identity: identity, in: ws) == nil)
    }

    @Test("CloudConflictDetector detects hidden iCloud placeholders and conflict copies accurately")
    func cloudConflictDetectorClassification() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws = base.appendingPathComponent("ws", isDirectory: true)
        try FileManager.default.createDirectory(at: ws.appendingPathComponent("Notes"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ws.appendingPathComponent(".git"), withIntermediateDirectories: true)

        let normalNote = ws.appendingPathComponent("Notes/alpha.md")
        try "ok".write(to: normalNote, atomically: true, encoding: .utf8)

        let conflictCopy = ws.appendingPathComponent("Notes/alpha (Conflict 2026-12-24 10-00-00).md")
        try "conflict".write(to: conflictCopy, atomically: true, encoding: .utf8)

        let placeholder = ws.appendingPathComponent("Notes/.beta.md.icloud")
        try Data().write(to: placeholder)

        // Ignored hidden directory conflict copy should not be returned by scan
        let hiddenDirCopy = ws.appendingPathComponent(".git/config (Conflict 2026-12-24).md")
        try "hidden".write(to: hiddenDirCopy, atomically: true, encoding: .utf8)

        // Outside workspace file must return nil from inspectFile
        let outsideCopy = base.appendingPathComponent("out (Conflict 2026-12-24).md")
        try "out".write(to: outsideCopy, atomically: true, encoding: .utf8)

        #expect(LeafspanCloudConflictDetector.isConflictCopyFilename(conflictCopy.lastPathComponent))
        #expect(!LeafspanCloudConflictDetector.isConflictCopyFilename(normalNote.lastPathComponent))
        #expect(!LeafspanCloudConflictDetector.hasUnresolvedCloudConflicts(at: normalNote))
        #expect(LeafspanCloudConflictDetector.inspectFile(at: normalNote, workspaceRoot: ws) == nil)
        #expect(LeafspanCloudConflictDetector.inspectFile(at: outsideCopy, workspaceRoot: ws) == nil)

        let scanned = LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: ws)
        #expect(scanned.map(\.relativePath) == [
            "Notes/.beta.md.icloud",
            "Notes/alpha (Conflict 2026-12-24 10-00-00).md"
        ])
        #expect(scanned[0].kind == .evictedPlaceholder)
        #expect(scanned[1].kind == .conflictCopy)
        #expect(scanned[1].conflictCopyURLs.count == 1)
    }

    @Test("resolveConflict archives current file, refuses missing copy without orphan backup, and rejects symlinks")
    func resolveConflictSafetyAndNoOrphanBackup() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws = base.appendingPathComponent("ws", isDirectory: true)
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)

        let target = ws.appendingPathComponent("note.md")
        let conflictCopy = ws.appendingPathComponent("note (Conflict 2026-12-24).md")
        try "current body".write(to: target, atomically: true, encoding: .utf8)
        try "replacement body".write(to: conflictCopy, atomically: true, encoding: .utf8)

        // Same URL is a no-op
        let sameResult = try LeafspanCloudConflictDetector.resolveConflict(
            at: target,
            strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: target)
        )
        #expect(sameResult == nil)
        #expect(try String(contentsOf: target, encoding: .utf8) == "current body")

        // Missing conflict copy must throw and leave zero backup files behind
        let missingCopy = ws.appendingPathComponent("missing (Conflict 2026-12-24).md")
        #expect(throws: (any Error).self) {
            try LeafspanCloudConflictDetector.resolveConflict(
                at: target,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: missingCopy)
            )
        }
        let entriesBefore = try FileManager.default.contentsOfDirectory(atPath: ws.path)
        #expect(entriesBefore.count == 2)

        // Valid replacement archives current body and writes replacement body
        let fixedNow = Date(timeIntervalSince1970: 1_798_000_000)
        let archivedURL = try LeafspanCloudConflictDetector.resolveConflict(
            at: target,
            strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: conflictCopy),
            now: fixedNow
        )
        #expect(archivedURL != nil)
        #expect(try String(contentsOf: target, encoding: .utf8) == "replacement body")
        if let archivedURL {
            #expect(try String(contentsOf: archivedURL, encoding: .utf8) == "current body")
        }

        // Symlink target or symlink conflict copy must fail closed
        let outside = base.appendingPathComponent("outside.md")
        try "secret".write(to: outside, atomically: true, encoding: .utf8)
        let symlinkTarget = ws.appendingPathComponent("sym-target.md")
        try FileManager.default.createSymbolicLink(at: symlinkTarget, withDestinationURL: outside)

        #expect(throws: CocoaError.self) {
            try LeafspanCloudConflictDetector.resolveConflict(
                at: symlinkTarget,
                strategy: .keepCurrentAndPreserveConflictCopies
            )
        }
        #expect(throws: CocoaError.self) {
            try LeafspanCloudConflictDetector.resolveConflict(
                at: target,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: symlinkTarget)
            )
        }
    }

    @Test("OfflineWriteJournal isolates foreign workspace entries and refuses symlink journalURL")
    func offlineWriteJournalWorkspaceIsolationAndSymlinkGuard() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws = base.appendingPathComponent("ws", isDirectory: true)
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)

        let journalURL = base.appendingPathComponent("journal.json")
        let journal = LeafspanOfflineWriteJournal(workspaceRoot: ws, journalURL: journalURL)

        let foreignEntry = LeafspanOfflineWriteEntry(
            workspaceID: "foreign-workspace-id",
            relativePath: "foreign.md",
            content: "foreign",
            expectedModifiedAt: nil,
            expectedSHA256: nil,
            reason: "isolation-check"
        )
        let ownEntry = LeafspanOfflineWriteEntry(
            workspaceID: journal.workspaceID,
            relativePath: "own.md",
            content: "own",
            expectedModifiedAt: nil,
            expectedSHA256: nil,
            reason: "isolation-check"
        )
        try JSONEncoder().encode([foreignEntry, ownEntry]).write(to: journalURL, options: .atomic)
        #expect(journal.pendingEntries().map(\.relativePath) == ["own.md"])

        // Symlink journalURL must not be read or written
        let realTarget = base.appendingPathComponent("real-journal.json")
        try JSONEncoder().encode([ownEntry]).write(to: realTarget, options: .atomic)
        let symlinkJournal = base.appendingPathComponent("link-journal.json")
        try FileManager.default.createSymbolicLink(at: symlinkJournal, withDestinationURL: realTarget)

        let symJournal = LeafspanOfflineWriteJournal(workspaceRoot: ws, journalURL: symlinkJournal)
        #expect(symJournal.pendingEntries().isEmpty)
        #expect(throws: CocoaError.self) {
            try symJournal.enqueue(
                relativePath: "blocked.md",
                content: "nope",
                expectedModifiedAt: nil,
                expectedSHA256: nil,
                reason: "symlink-check"
            )
        }
    }
}
