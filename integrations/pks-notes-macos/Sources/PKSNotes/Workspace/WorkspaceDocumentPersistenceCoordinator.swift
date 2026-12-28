import Foundation
import LeafspanShared

/// Owns the single canonical Markdown persistence path for macOS (`ARCH-05`).
///
/// Both debounced off-main autosave (`saveAsync` / `autoSaveNamedNote`) and
/// synchronous `save()` execute through `performCanonicalMarkdownWrite` so
/// containment, iCloud/File Provider conflict checks, POSIX stamp drift checks,
/// line-ending preservation, and atomic disk writes share one authoritative kernel.
@MainActor
final class WorkspaceDocumentPersistenceCoordinator {
    struct Host {
        let root: () -> URL?
        let selected: () -> URL?
        let anonymousDraftID: () -> UUID?
        let isAnonymousDraft: () -> Bool
        let hasAnonymousDraftContent: () -> Bool
        let loadingNote: () -> Bool
        let isDirty: () -> Bool
        let draft: () -> String
        let baseline: () -> String
        let setBaseline: (String) -> Void
        let draftRevision: () -> UInt64
        let autoSavePending: () -> Bool
        let setAutoSavePending: (Bool) -> Void
        let savedFileStamp: () -> WorkspaceFileStamp?
        let setSavedFileStamp: (WorkspaceFileStamp?) -> Void
        let savedLineEnding: () -> LeafspanLineEnding
        let savedTextEncoding: () -> LeafspanTextEncodingKind
        let cloudConflictChecker: @Sendable (URL) -> Bool
        let cacheNote: (URL, String, WorkspaceFileStamp, LeafspanTextEncodingKind, LeafspanLineEnding) -> Void
        let setMessage: (String?) -> Void
        let saveAs: () -> Bool
        let autoSaveAnonymousDraft: (UUID, UInt64) async -> Void
        let createRecoveredNote: (String, URL, String) -> URL?
    }

    enum CanonicalMarkdownWriteOutcome: Sendable {
        case saved(WorkspaceFileStamp)
        case cloudConflict
        case conflict
        case failed(String)
    }

    private var autoSaveTask: Task<Void, Never>?

    func cancelAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = nil
    }

    /// Single authoritative Markdown write kernel shared by sync save and async autosave.
    nonisolated static func performCanonicalMarkdownWrite(
        note: URL,
        root: URL,
        snapshot: String,
        expectedBaseline: String,
        expectedStamp: WorkspaceFileStamp?,
        textEncoding: LeafspanTextEncodingKind = .utf8,
        lineEnding: LeafspanLineEnding,
        cloudConflictChecker: @Sendable (URL) -> Bool
    ) -> CanonicalMarkdownWriteOutcome {
        guard WorkspaceFiles.contains(note, in: root) else { return .conflict }
        do {
            if cloudConflictChecker(note) {
                return .cloudConflict
            }
            // Check evicted/dataless cloud state before regular-file existence because an
            // evicted iCloud item removes the local file and leaves `.Name.icloud`.
            if WorkspaceFiles.isDataless(note) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: note) {
                return .cloudConflict
            }
            if !WorkspaceFiles.isRegularFile(note) {
                return .conflict
            }
            guard let actualStamp = WorkspaceFiles.fileStamp(note) else {
                return .conflict
            }
            if actualStamp != expectedStamp {
                // File Provider hydration/metadata updates may change ctime without
                // changing Markdown. Verify the single authoritative regular file content
                // before classifying the stamp drift as an external edit.
                guard let decoded = WorkspaceFiles.readDecodedMarkdownSync(at: note),
                      decoded.textNormalizedLF == LeafspanLineEnding.normalizeToLF(expectedBaseline) else {
                    return .conflict
                }
            }
            let payload = LeafspanTextEncodingPolicy.encode(
                snapshot,
                preservingLineEnding: lineEnding,
                encoding: textEncoding
            )
            try LeafspanCoordinatedFileIO.coordinatedWrite(payload, to: note)
            guard let updatedStamp = WorkspaceFiles.fileStamp(note) else {
                throw CocoaError(.fileReadUnknown)
            }
            return .saved(updatedStamp)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Named notes retain the single-file writer. Anonymous drafts use a plain
    /// Markdown scratch file outside the workspace until the first explicit Save.
    func scheduleAutoSave(host: Host) {
        autoSaveTask?.cancel()
        let draft = host.draft()
        let baseline = host.baseline()
        let dirty = draft.utf8.count != baseline.utf8.count || draft != baseline
        guard !host.loadingNote(), host.selected() != nil || host.isAnonymousDraft(), dirty else {
            if host.autoSavePending() { host.setAutoSavePending(false) }
            return
        }
        if !host.autoSavePending() { host.setAutoSavePending(true) }
        let revision = host.draftRevision()
        let note = host.selected()
        let draftID = host.anonymousDraftID()
        autoSaveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) }
            catch { return }
            guard !Task.isCancelled, let self,
                  host.selected() == note, host.anonymousDraftID() == draftID,
                  host.draftRevision() == revision, host.draft() != host.baseline() else { return }
            if let draftID {
                await host.autoSaveAnonymousDraft(draftID, revision)
            } else {
                _ = await self.autoSaveNamedNote(
                    expectedNote: note,
                    expectedRevision: revision,
                    host: host
                )
            }
        }
    }

    /// Off-main atomic file write for debounced autosave so pausing typing never stalls
    /// the UI thread on APFS or iCloud Drive, while preserving the exact conflict checks
    /// and single-writer authority of synchronous save().
    @discardableResult
    func autoSaveNamedNote(
        expectedNote: URL?,
        expectedRevision: UInt64,
        host: Host
    ) async -> Bool {
        guard !host.loadingNote(), host.isDirty(),
              let root = host.root(), let note = host.selected(), note == expectedNote else {
            if !host.isDirty(), host.autoSavePending() { host.setAutoSavePending(false) }
            return !host.isDirty()
        }
        let snapshot = host.draft()
        let expectedBaseline = host.baseline()
        let expectedStamp = host.savedFileStamp()
        let textEncoding = host.savedTextEncoding()
        let lineEnding = host.savedLineEnding()
        let checkCloudConflicts = host.cloudConflictChecker
        let outcome = await Task.detached(priority: .utility) {
            Self.performCanonicalMarkdownWrite(
                note: note,
                root: root,
                snapshot: snapshot,
                expectedBaseline: expectedBaseline,
                expectedStamp: expectedStamp,
                textEncoding: textEncoding,
                lineEnding: lineEnding,
                cloudConflictChecker: checkCloudConflicts
            )
        }.value

        guard host.selected() == note else { return false }
        return applyWriteOutcome(
            outcome,
            note: note,
            snapshot: snapshot,
            textEncoding: textEncoding,
            lineEnding: lineEnding,
            expectedRevision: expectedRevision,
            host: host
        )
    }

    /// Explicit user save without main-thread filesystem I/O.
    ///
    /// Join a cancelled autosave first because its detached writer may already
    /// be in flight; otherwise that older snapshot could finish after the
    /// explicit save and overwrite newer content.
    @discardableResult
    func saveAsync(host: Host) async -> Bool {
        guard !host.loadingNote() else { return false }
        if host.isAnonymousDraft() {
            guard host.hasAnonymousDraftContent() else { return false }
            _ = host.saveAs()
            return !host.isDirty()
        }

        let pendingAutoSave = autoSaveTask
        autoSaveTask = nil
        pendingAutoSave?.cancel()
        await pendingAutoSave?.value

        while host.isDirty() {
            guard !host.loadingNote(), let note = host.selected() else { return false }
            let revision = host.draftRevision()
            if !host.autoSavePending() { host.setAutoSavePending(true) }
            guard await autoSaveNamedNote(
                expectedNote: note,
                expectedRevision: revision,
                host: host
            ), host.selected() == note else {
                return false
            }

            if host.draftRevision() == revision || !host.isDirty() {
                AppReviewPromptPolicy.shared.recordPositiveMilestone()
                return true
            }
            // A newer edit arrived while the disk write was in flight. Explicit
            // Save means flush the latest revision too rather than returning with
            // an unsaved tail.
        }
        if host.autoSavePending() { host.setAutoSavePending(false) }
        return true
    }

    func save(host: Host) {
        guard !host.loadingNote() else { return }
        if host.isAnonymousDraft() {
            guard host.hasAnonymousDraftContent() else { return }
            _ = host.saveAs()
            return
        }
        guard host.isDirty(), let root = host.root(), let note = host.selected() else { return }
        cancelAutoSave()
        defer { if host.autoSavePending() { host.setAutoSavePending(false) } }

        let snapshot = host.draft()
        let textEncoding = host.savedTextEncoding()
        let lineEnding = host.savedLineEnding()
        let outcome = Self.performCanonicalMarkdownWrite(
            note: note,
            root: root,
            snapshot: snapshot,
            expectedBaseline: host.baseline(),
            expectedStamp: host.savedFileStamp(),
            textEncoding: textEncoding,
            lineEnding: lineEnding,
            cloudConflictChecker: host.cloudConflictChecker
        )
        if applyWriteOutcome(
            outcome,
            note: note,
            snapshot: snapshot,
            textEncoding: textEncoding,
            lineEnding: lineEnding,
            expectedRevision: nil,
            host: host
        ) {
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
        }
    }

    /// Preserve a conflicted draft using the existing exclusive note writer.
    /// Never overwrite the external edit or discard/navigate away from the draft.
    @discardableResult
    func saveDraftCopy(host: Host) -> URL? {
        guard !host.loadingNote(), host.isDirty(),
              let root = host.root(), let selected = host.selected() else { return nil }
        let parent = selected.deletingLastPathComponent()
        let folder = parent == root || WorkspaceFiles.contains(parent, in: root) ? parent : root
        let title = selected.deletingPathExtension().lastPathComponent + " (Recovered)"
        let content = LeafspanLineEnding.apply(host.savedLineEnding(), to: host.draft())
        let createdInFolder: URL? = {
            guard let name = WorkspaceFiles.nextAvailableNoteName(basedOn: title, in: folder) else { return nil }
            return host.createRecoveredNote(name, folder, content)
        }()
        let created: URL?
        if let createdInFolder {
            created = createdInFolder
        } else if folder != root,
                  let fallbackName = WorkspaceFiles.nextAvailableNoteName(basedOn: title, in: root) {
            created = host.createRecoveredNote(fallbackName, root, content)
        } else {
            created = nil
        }
        guard let created else { return nil }
        host.setMessage(AppLanguage.current.text("Draft saved as a separate note") + ": " + created.lastPathComponent)
        return created
    }

    private func applyWriteOutcome(
        _ outcome: CanonicalMarkdownWriteOutcome,
        note: URL,
        snapshot: String,
        textEncoding: LeafspanTextEncodingKind,
        lineEnding: LeafspanLineEnding,
        expectedRevision: UInt64?,
        host: Host
    ) -> Bool {
        switch outcome {
        case .saved(let updatedStamp):
            host.setBaseline(snapshot)
            host.setSavedFileStamp(updatedStamp)
            host.cacheNote(note, snapshot, updatedStamp, textEncoding, lineEnding)
            if let expectedRevision {
                if host.draftRevision() == expectedRevision, host.autoSavePending() {
                    host.setAutoSavePending(false)
                }
            } else if host.autoSavePending() {
                host.setAutoSavePending(false)
            }
            NotificationCenter.default.post(name: .leafspanMacMarkdownDidSave, object: note.standardizedFileURL)
            return true
        case .cloudConflict:
            if host.autoSavePending() { host.setAutoSavePending(false) }
            host.setMessage(AppLanguage.current.text("The file has unresolved iCloud / File Provider conflicts. Resolve or save a copy before overwriting."))
            return false
        case .conflict:
            if host.autoSavePending() { host.setAutoSavePending(false) }
            host.setMessage(AppLanguage.current.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits."))
            return false
        case .failed(let description):
            if host.autoSavePending() { host.setAutoSavePending(false) }
            host.setMessage("\(AppLanguage.current.text("Save failed")): \(description)")
            return false
        }
    }
}
