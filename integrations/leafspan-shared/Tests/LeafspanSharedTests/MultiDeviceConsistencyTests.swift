import Foundation
import Testing
@testable import LeafspanShared

@Suite("MultiDeviceConsistency")
struct MultiDeviceConsistencyTests {
    private func makeTempDir(prefix: String = "leafspan-mdc") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("WorkspaceIdentity computes stable IDs and guards prefix collisions")
    func workspaceIdentityAndPrefixGuard() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws1 = base.appendingPathComponent("vault", isDirectory: true)
        let ws2 = base.appendingPathComponent("vault-other", isDirectory: true)
        try FileManager.default.createDirectory(at: ws1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ws2, withIntermediateDirectories: true)

        let id1 = LeafspanWorkspaceIdentity.computeID(for: ws1)
        let id2 = LeafspanWorkspaceIdentity.computeID(for: ws2)
        #expect(id1.count == 24)
        #expect(id1 != id2)

        let insideNote = ws1.appendingPathComponent("Notes/alpha.md")
        let siblingNote = ws2.appendingPathComponent("Notes/beta.md")
        #expect(LeafspanWorkspaceIdentity.relativePath(of: ws1, under: ws1) == "")
        #expect(LeafspanWorkspaceIdentity.relativePath(of: insideNote, under: ws1) == "Notes/alpha.md")
        #expect(LeafspanWorkspaceIdentity.relativePath(of: siblingNote, under: ws1) == nil)
        #expect(LeafspanWorkspaceIsolationGuard.contains(insideNote, in: ws1))
        #expect(!LeafspanWorkspaceIsolationGuard.contains(siblingNote, in: ws1))

        let key1 = LeafspanWorkspaceIsolationGuard.scopedPreferenceKey(
            prefix: "leafspan.ui.",
            workspaceRoot: ws1,
            itemKey: "lastNote"
        )
        let key2 = LeafspanWorkspaceIsolationGuard.scopedPreferenceKey(
            prefix: "leafspan.ui.",
            workspaceRoot: ws2,
            itemKey: "lastNote"
        )
        #expect(key1 != key2)
        #expect(key1.hasPrefix("leafspan.ui.\(id1).lastNote"))
    }

    @Test("FileIdentityResolver resolves contained files and rejects escapes or missing files")
    func fileIdentityResolverBoundaries() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let outside = base.appendingPathComponent("outside.md")
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)
        try "secret".write(to: outside, atomically: true, encoding: .utf8)

        let note = ws.appendingPathComponent("note.md")
        try "hello world".write(to: note, atomically: true, encoding: .utf8)

        let resolved = try LeafspanFileIdentityResolver.resolve(
            url: note,
            workspaceRoot: ws,
            includeContentHash: true
        )
        #expect(resolved.relativePath == "note.md")
        #expect(resolved.workspaceID == LeafspanWorkspaceIdentity.computeID(for: ws))
        #expect(resolved.contentSHA256 != nil)
        #expect(resolved.fileSize == Int64("hello world".utf8.count))

        let otherWorkspace = LeafspanFileIdentity(
            workspaceID: "different-workspace-id",
            relativePath: "note.md",
            fileResourceIdentifierHex: resolved.fileResourceIdentifierHex,
            documentIdentifier: resolved.documentIdentifier,
            modifiedAt: nil,
            fileSize: nil,
            contentSHA256: nil
        )
        #expect(!resolved.matchesPhysicalIdentity(of: otherWorkspace))

        #expect(throws: LeafspanWorkspaceIsolationError.self) {
            try LeafspanFileIdentityResolver.resolve(url: outside, workspaceRoot: ws)
        }

        let missing = ws.appendingPathComponent("missing.md")
        #expect(throws: LeafspanWorkspaceIsolationError.missingSourceFile(path: LeafspanWorkspaceIdentity.canonicalRoot(missing).path)) {
            try LeafspanFileIdentityResolver.resolve(url: missing, workspaceRoot: ws)
        }
    }

    @Test("OfflineWriteJournal deduplicates, applies, preserves conflicts, and rejects traversal")
    func offlineWriteJournalReplayAndSecurity() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let journalURL = base.appendingPathComponent("journal.json")
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)

        let target = ws.appendingPathComponent("note.md")
        try "v1".write(to: target, atomically: true, encoding: .utf8)
        let v1Hash = LeafspanSafeFileWriter.sha256Hex(Data("v1".utf8))

        let journal = LeafspanOfflineWriteJournal(workspaceRoot: ws, journalURL: journalURL)
        try journal.enqueue(
            relativePath: "note.md",
            content: "v2-stale",
            expectedModifiedAt: nil,
            expectedSHA256: v1Hash,
            reason: "offline-edit-1"
        )
        try journal.enqueue(
            relativePath: "note.md",
            content: "v2-latest",
            expectedModifiedAt: nil,
            expectedSHA256: v1Hash,
            reason: "offline-edit-2"
        )
        try journal.enqueue(
            relativePath: "../escape.md",
            content: "evil",
            expectedModifiedAt: nil,
            expectedSHA256: nil,
            reason: "traversal-test"
        )
        #expect(journal.pendingEntries().count == 2)

        let statuses = try journal.replayAll()
        #expect(statuses.contains(.applied(relativePath: "note.md")))
        #expect(statuses.contains { status in
            if case .deferred(let path, _) = status { return path == "../escape.md" }
            return false
        })
        #expect(try String(contentsOf: target, encoding: .utf8) == "v2-latest")
        #expect(!FileManager.default.fileExists(atPath: base.appendingPathComponent("escape.md").path))
        #expect(journal.pendingEntries().isEmpty)

        // Conflict preservation (non-LWW): write with stale hash saves conflict copy.
        try "remote-change".write(to: target, atomically: true, encoding: .utf8)
        try journal.enqueue(
            relativePath: "note.md",
            content: "offline-conflict-edit",
            expectedModifiedAt: nil,
            expectedSHA256: v1Hash,
            reason: "conflict-test"
        )
        let conflictStatuses = try journal.replayAll()
        let savedConflict = conflictStatuses.compactMap { status -> URL? in
            if case .conflictSaved("note.md", let url) = status { return url }
            return nil
        }.first
        #expect(savedConflict != nil)
        #expect(try String(contentsOf: target, encoding: .utf8) == "remote-change")
        if let savedConflict {
            #expect(try String(contentsOf: savedConflict, encoding: .utf8) == "offline-conflict-edit")
        }
    }

    @Test("OfflineWriteJournal handles UTF-8 BOM and backs up corrupt journal files")
    func offlineWriteJournalBOMAndCorruptBackup() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let journalURL = base.appendingPathComponent("journal.json")
        try FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)

        let journal = LeafspanOfflineWriteJournal(workspaceRoot: ws, journalURL: journalURL)
        let entry = LeafspanOfflineWriteEntry(
            workspaceID: journal.workspaceID,
            relativePath: "bom.md",
            content: "bom-content",
            expectedModifiedAt: nil,
            expectedSHA256: nil,
            reason: "bom-test"
        )
        var bomData = Data([0xEF, 0xBB, 0xBF])
        bomData.append(try JSONEncoder().encode([entry]))
        try bomData.write(to: journalURL, options: .atomic)
        #expect(journal.pendingEntries().map(\.relativePath) == ["bom.md"])

        try Data("{corrupt json".utf8).write(to: journalURL, options: .atomic)
        #expect(journal.pendingEntries().isEmpty)
        let backupURL = journalURL.deletingPathExtension().appendingPathExtension("corrupt.bak")
        #expect(FileManager.default.fileExists(atPath: backupURL.path))
    }

    @Test("WorkspaceAccessEvaluator reports missing, revoked, and stale-accessible states")
    func workspaceAccessEvaluatorStates() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let revoked = LeafspanWorkspaceAccessEvaluator.evaluate(
            resolvedURL: nil,
            bookmarkIsStale: false,
            securityScopeGranted: false,
            lastKnownPath: "/missing/path"
        )
        if case .permissionRevokedNeedsReauthorization(let path, _) = revoked {
            #expect(path == "/missing/path")
        } else {
            Issue.record("Expected permissionRevokedNeedsReauthorization, got \(revoked)")
        }

        let missingURL = base.appendingPathComponent("does-not-exist", isDirectory: true)
        let missing = LeafspanWorkspaceAccessEvaluator.evaluate(
            resolvedURL: missingURL,
            bookmarkIsStale: false,
            securityScopeGranted: true,
            lastKnownPath: missingURL.path
        )
        #expect(missing == .missingDirectory(lastKnownPath: LeafspanWorkspaceIdentity.canonicalRoot(missingURL).path))

        let regularFile = base.appendingPathComponent("file.md")
        try "not a dir".write(to: regularFile, atomically: true, encoding: .utf8)
        let fileAsRoot = LeafspanWorkspaceAccessEvaluator.evaluate(
            resolvedURL: regularFile,
            bookmarkIsStale: false,
            securityScopeGranted: true,
            lastKnownPath: regularFile.path
        )
        #expect(fileAsRoot == .missingDirectory(lastKnownPath: LeafspanWorkspaceIdentity.canonicalRoot(regularFile).path))

        let accessible = LeafspanWorkspaceAccessEvaluator.evaluate(
            resolvedURL: base,
            bookmarkIsStale: true,
            securityScopeGranted: true,
            lastKnownPath: base.path
        )
        #expect(accessible == .accessible(resolvedURL: LeafspanWorkspaceIdentity.canonicalRoot(base), needsBookmarkRefresh: true))
    }

    @Test("PlatformParityContract forbids unauthorized cloud accounts")
    func platformParityContractInvariant() {
        let contract = LeafspanPlatformParityContract.current()
        #expect(!contract.allowsUnauthorizedCloudAccounts)
        #expect(contract.sharedCapabilities.contains("offline_write_journal_and_non_lww_replay"))
    }

    @Test("FileIdentityResolver matches renamed or moved files and respects ignore/symlink/workspace guards")
    func fileIdentityMatchRenamedOrMoved() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let otherWS = base.appendingPathComponent("other-ws", isDirectory: true)
        let notesDir = ws.appendingPathComponent("Notes", isDirectory: true)
        let ignoredDir = ws.appendingPathComponent("Ignored", isDirectory: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherWS, withIntermediateDirectories: true)

        try "Ignored/\n".write(
            to: ws.appendingPathComponent(".leafspanignore"),
            atomically: true,
            encoding: .utf8
        )

        let original = ws.appendingPathComponent("original.md")
        try "tracked content".write(to: original, atomically: true, encoding: .utf8)
        let identity = try LeafspanFileIdentityResolver.resolve(url: original, workspaceRoot: ws)

        // Direct hit while still at original path.
        let directMatch = LeafspanFileIdentityResolver.matchRenamedOrMoved(identity: identity, in: ws)
        #expect(directMatch?.standardizedFileURL.resolvingSymlinksInPath() == original.standardizedFileURL.resolvingSymlinksInPath())

        // Cross-workspace lookup must return nil.
        #expect(LeafspanFileIdentityResolver.matchRenamedOrMoved(identity: identity, in: otherWS) == nil)

        // Move file inside workspace and confirm physical-identity match.
        let moved = notesDir.appendingPathComponent("renamed.md")
        try FileManager.default.moveItem(at: original, to: moved)
        let movedMatch = LeafspanFileIdentityResolver.matchRenamedOrMoved(identity: identity, in: ws)
        #expect(movedMatch?.standardizedFileURL.resolvingSymlinksInPath() == moved.standardizedFileURL.resolvingSymlinksInPath())

        // Symlink pointing to the moved file must never be returned over ignored paths.
        let symlink = ws.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: moved)
        let ignoredTarget = ignoredDir.appendingPathComponent("hidden-by-ignore.md")
        try FileManager.default.moveItem(at: moved, to: ignoredTarget)
        #expect(LeafspanFileIdentityResolver.matchRenamedOrMoved(identity: identity, in: ws) == nil)
    }

    @Test("CloudConflictDetector inspects, scans sorted conflicts, and skips hidden/ignored/symlink entries")
    func cloudConflictDetectorInspectAndScan() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws = base.appendingPathComponent("ws", isDirectory: true)
        let sub = ws.appendingPathComponent("Sub", isDirectory: true)
        let ignored = ws.appendingPathComponent("Archive", isDirectory: true)
        let hiddenDir = ws.appendingPathComponent(".secret", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ignored, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: hiddenDir, withIntermediateDirectories: true)

        try "Archive/\n".write(
            to: ws.appendingPathComponent(".leafspanignore"),
            atomically: true,
            encoding: .utf8
        )

        #expect(LeafspanCloudConflictDetector.isConflictCopyFilename("Note (Conflict 2026-12-24).md"))
        #expect(!LeafspanCloudConflictDetector.isConflictCopyFilename("Note.md"))

        let normal = ws.appendingPathComponent("normal.md")
        let conflictCopy = sub.appendingPathComponent("alpha (Conflict 1).md")
        let evicted = ws.appendingPathComponent(".beta.md.icloud")
        let hiddenNonPlaceholder = ws.appendingPathComponent(".dotfiles")
        let ignoredConflict = ignored.appendingPathComponent("ignored (Conflict 1).md")
        let hiddenDirConflict = hiddenDir.appendingPathComponent("inside (Conflict 1).md")
        let outsideConflict = base.appendingPathComponent("outside (Conflict 1).md")
        let symlinkConflict = ws.appendingPathComponent("sym (Conflict 1).md")

        for url in [normal, conflictCopy, evicted, hiddenNonPlaceholder, ignoredConflict, hiddenDirConflict, outsideConflict] {
            try "data".write(to: url, atomically: true, encoding: .utf8)
        }
        try FileManager.default.createSymbolicLink(at: symlinkConflict, withDestinationURL: conflictCopy)

        #expect(LeafspanCloudConflictDetector.inspectFile(at: normal, workspaceRoot: ws) == nil)
        #expect(LeafspanCloudConflictDetector.inspectFile(at: outsideConflict, workspaceRoot: ws) == nil)
        #expect(LeafspanCloudConflictDetector.inspectFile(at: symlinkConflict, workspaceRoot: ws) == nil)

        let scanned = LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: ws)
        #expect(scanned.map(\.relativePath) == [".beta.md.icloud", "Sub/alpha (Conflict 1).md"])
        #expect(scanned[0].kind == .evictedPlaceholder)
        #expect(scanned[1].kind == .conflictCopy)
        #expect(scanned[1].conflictCopyURLs == [conflictCopy.standardizedFileURL.resolvingSymlinksInPath()])
    }

    @Test("CloudConflictDetector resolveConflict archives current safely and rejects symlinks or missing copies")
    func cloudConflictDetectorResolveConflict() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let target = base.appendingPathComponent("note.md")
        let conflictCopy = base.appendingPathComponent("note (Conflict 1).md")
        try "current-v1".write(to: target, atomically: true, encoding: .utf8)
        try "incoming-v2".write(to: conflictCopy, atomically: true, encoding: .utf8)

        // Self-replacement is a safe no-op returning nil.
        let selfArchive = try LeafspanCloudConflictDetector.resolveConflict(
            at: target,
            strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: target)
        )
        #expect(selfArchive == nil)
        #expect(try String(contentsOf: target, encoding: .utf8) == "current-v1")

        // Missing replacement copy throws before creating any orphan backup.
        let missingCopy = base.appendingPathComponent("does-not-exist (Conflict 9).md")
        #expect(throws: Error.self) {
            try LeafspanCloudConflictDetector.resolveConflict(
                at: target,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: missingCopy)
            )
        }
        let entriesAfterFailure = try FileManager.default.contentsOfDirectory(atPath: base.path)
        #expect(Set(entriesAfterFailure) == Set(["note.md", "note (Conflict 1).md"]))

        // Valid replacement archives current copy and updates target.
        let fixedNow = Date(timeIntervalSince1970: 1_766_500_000)
        let archived = try LeafspanCloudConflictDetector.resolveConflict(
            at: target,
            strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: conflictCopy),
            now: fixedNow
        )
        #expect(archived != nil)
        #expect(try String(contentsOf: target, encoding: .utf8) == "incoming-v2")
        if let archived {
            #expect(try String(contentsOf: archived, encoding: .utf8) == "current-v1")
        }

        // Symlink target and symlink conflict copy are rejected.
        let symTarget = base.appendingPathComponent("sym-target.md")
        let symCopy = base.appendingPathComponent("sym-copy.md")
        try FileManager.default.createSymbolicLink(at: symTarget, withDestinationURL: target)
        try FileManager.default.createSymbolicLink(at: symCopy, withDestinationURL: conflictCopy)
        #expect(throws: CocoaError.self) {
            try LeafspanCloudConflictDetector.resolveConflict(
                at: symTarget,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: conflictCopy)
            )
        }
        #expect(throws: CocoaError.self) {
            try LeafspanCloudConflictDetector.resolveConflict(
                at: target,
                strategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: symCopy)
            )
        }
    }

    @Test("OfflineWriteJournal isolates workspaces, handles empty replay, and rejects symlink journal files")
    func offlineWriteJournalIsolationAndSymlinkGuard() throws {
        let base = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: base) }

        let ws1 = base.appendingPathComponent("ws1", isDirectory: true)
        let ws2 = base.appendingPathComponent("ws2", isDirectory: true)
        let sharedJournalURL = base.appendingPathComponent("shared-journal.json")
        try FileManager.default.createDirectory(at: ws1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ws2, withIntermediateDirectories: true)

        let journal1 = LeafspanOfflineWriteJournal(workspaceRoot: ws1, journalURL: sharedJournalURL)
        let journal2 = LeafspanOfflineWriteJournal(workspaceRoot: ws2, journalURL: sharedJournalURL)

        #expect(try journal1.replayAll().isEmpty)

        let otherEntry = LeafspanOfflineWriteEntry(
            workspaceID: journal2.workspaceID,
            relativePath: "ws2-only.md",
            content: "foreign",
            expectedModifiedAt: nil,
            expectedSHA256: nil,
            reason: "isolation-test"
        )
        try JSONEncoder().encode([otherEntry]).write(to: sharedJournalURL, options: .atomic)
        #expect(journal1.pendingEntries().isEmpty)
        #expect(journal2.pendingEntries().map(\.relativePath) == ["ws2-only.md"])

        let realFile = base.appendingPathComponent("real.json")
        try "[]".write(to: realFile, atomically: true, encoding: .utf8)
        let symJournalURL = base.appendingPathComponent("sym-journal.json")
        try FileManager.default.createSymbolicLink(at: symJournalURL, withDestinationURL: realFile)
        let symJournal = LeafspanOfflineWriteJournal(workspaceRoot: ws1, journalURL: symJournalURL)
        #expect(symJournal.pendingEntries().isEmpty)
        #expect(throws: CocoaError.self) {
            try symJournal.enqueue(
                relativePath: "note.md",
                content: "blocked",
                expectedModifiedAt: nil,
                expectedSHA256: nil,
                reason: "symlink-guard"
            )
        }
    }
}
