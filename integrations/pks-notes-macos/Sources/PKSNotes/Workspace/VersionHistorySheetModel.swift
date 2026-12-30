import Foundation
import LeafspanShared
import SwiftUI

/// Coordinates primary and secondary editor sessions around macOS Version History
/// mutations so dirty edits flush before snapshotting/restoring, workspace switches
/// block stale mutations, and restored content syncs across open panes.
@MainActor
enum MacVersionHistoryCoordinator {
    static func prepareForMutation(
        documentURL: URL,
        expectedRoot: URL,
        model: NotesModel
    ) async -> Bool {
        let stdDoc = documentURL.standardizedFileURL
        let stdRoot = expectedRoot.standardizedFileURL
        guard LeafspanWorkspacePathUtilities.isSamePath(model.root, stdRoot),
              WorkspaceFiles.contains(stdDoc, in: stdRoot) else {
            return false
        }

        if model.selected?.standardizedFileURL == stdDoc, model.isDirty {
            let saved = await model.saveAsync()
            guard saved, !model.isDirty else { return false }
        }

        for session in model.secondarySessionRegistry.activeSessions() {
            guard session.fileURL?.standardizedFileURL == stdDoc, session.isDirty else { continue }
            switch await DocumentSessionPersistence.flush(session) {
            case .saved:
                if session.isDirty { return false }
            case .unavailable, .failed:
                return false
            }
        }
        return true
    }

    static func syncAfterRestore(
        at url: URL,
        expectedRoot: URL,
        model: NotesModel
    ) async {
        let target = url.standardizedFileURL
        let stdRoot = expectedRoot.standardizedFileURL
        guard LeafspanWorkspacePathUtilities.isSamePath(model.root, stdRoot) else { return }

        LeafspanWorkspaceSearchCache.shared.invalidate(path: target.path)
        model.reloadUnmodifiedNoteIfOpen(at: target, forceIfDirty: false)

        for session in model.secondarySessionRegistry.activeSessions() {
            guard session.fileURL?.standardizedFileURL == target, !session.isDirty else { continue }
            if case .success(let reloaded) = await DocumentSessionPersistence.openSession(
                at: target,
                readingMode: session.readingMode
            ),
               LeafspanWorkspacePathUtilities.isSamePath(model.root, stdRoot),
               session.fileURL?.standardizedFileURL == target,
               !session.isDirty {
                session.reset(
                    to: target,
                    content: reloaded.draft,
                    textEncoding: reloaded.textEncoding,
                    lineEnding: reloaded.lineEnding
                )
            }
        }

        NotificationCenter.default.post(name: .leafspanMacMarkdownDidSave, object: target)
        model.refresh()
    }

    static func syncAfterSavedCopy(
        at destURL: URL,
        expectedRoot: URL,
        model: NotesModel
    ) {
        let stdRoot = expectedRoot.standardizedFileURL
        guard LeafspanWorkspacePathUtilities.isSamePath(model.root, stdRoot),
              WorkspaceFiles.contains(destURL.standardizedFileURL, in: stdRoot) else {
            return
        }
        model.refresh()
    }

    static func makeSheet(
        documentURL: URL,
        workspaceRoot: URL,
        language: AppLanguage,
        model: NotesModel
    ) -> VersionHistorySheet {
        VersionHistorySheet(
            documentURL: documentURL,
            workspaceRoot: workspaceRoot,
            language: language,
            onPrepareForMutation: {
                await prepareForMutation(documentURL: documentURL, expectedRoot: workspaceRoot, model: model)
            },
            onRestored: { url in
                await syncAfterRestore(at: url, expectedRoot: workspaceRoot, model: model)
            },
            onSavedCopy: { destURL in
                syncAfterSavedCopy(at: destURL, expectedRoot: workspaceRoot, model: model)
            }
        )
    }
}

@MainActor
final class VersionHistorySheetModel: ObservableObject {
    let documentURL: URL
    let workspaceRoot: URL
    let language: AppLanguage
    var onPrepareForMutation: (() async -> Bool)?
    var onRestored: ((URL) async -> Void)?
    var onSavedCopy: ((URL) -> Void)?

    @Published var versions: [LeafspanDocumentVersionEntry] = []
    @Published var selectedID: String?
    @Published var diffResult: LeafspanVersionDiffResult?
    @Published var isLoading = true
    @Published var isSavingSnapshot = false
    @Published var isDeletingSnapshot = false
    @Published var isRestoring = false
    @Published var isSavingCopy = false
    @Published var confirmingRestore = false
    @Published var statusBanner: String?
    @Published var errorMessage: String?

    private(set) var reloadGeneration: UInt64 = 0
    private var diffTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?
    private(set) var isDisposed = false

    var isMutating: Bool {
        isSavingSnapshot || isDeletingSnapshot || isRestoring
    }

    var isBusy: Bool {
        isMutating || isSavingCopy
    }

    var selectedEntry: LeafspanDocumentVersionEntry? {
        guard let selectedID else { return nil }
        return versions.first(where: { $0.id == selectedID })
    }

    init(
        documentURL: URL,
        workspaceRoot: URL,
        language: AppLanguage,
        onPrepareForMutation: (() async -> Bool)? = nil,
        onRestored: ((URL) async -> Void)? = nil,
        onSavedCopy: ((URL) -> Void)? = nil
    ) {
        self.documentURL = documentURL.standardizedFileURL
        self.workspaceRoot = workspaceRoot.standardizedFileURL
        self.language = language
        self.onPrepareForMutation = onPrepareForMutation
        self.onRestored = onRestored
        self.onSavedCopy = onSavedCopy
    }

    func dispose() {
        isDisposed = true
        diffTask?.cancel()
        diffTask = nil
        bannerTask?.cancel()
        bannerTask = nil
    }

    func reloadVersions() {
        Task { @MainActor in
            await performReloadVersions()
        }
    }

    func performReloadVersions() async {
        guard !isDisposed, !isMutating else { return }
        reloadGeneration &+= 1
        let generation = reloadGeneration
        let docURL = documentURL
        let rootURL = workspaceRoot
        isLoading = true
        let list = await Task.detached(priority: .userInitiated) {
            LeafspanDocumentVersionHistory.listVersions(
                for: docURL,
                workspaceRoot: rootURL
            )
        }.value
        guard !Task.isCancelled, !isDisposed, generation == reloadGeneration, !isMutating else {
            return
        }
        applyUpdatedVersions(list)
        isLoading = false
    }

    func loadSelectedDiff() {
        diffTask?.cancel()
        diffTask = nil
        guard !isDisposed, let entry = selectedEntry else {
            diffResult = nil
            return
        }
        diffResult = nil
        let docURL = documentURL
        diffTask = Task { @MainActor in
            let computed = await Task.detached(priority: .userInitiated) {
                LeafspanDocumentVersionHistory.loadDiff(
                    currentURL: docURL,
                    versionEntry: entry
                )
            }.value
            guard !Task.isCancelled, !isDisposed, selectedID == entry.id else { return }
            diffResult = computed
        }
    }

    func saveManualSnapshot() {
        Task { @MainActor in
            await performSaveManualSnapshot()
        }
    }

    @discardableResult
    func performSaveManualSnapshot() async -> Bool {
        guard !isDisposed, !isMutating else { return false }
        isSavingSnapshot = true
        defer {
            isSavingSnapshot = false
            if isLoading { isLoading = false }
        }
        reloadGeneration &+= 1

        if let onPrepareForMutation, await !onPrepareForMutation() {
            if !Task.isCancelled, !isDisposed {
                errorMessage = language.text("Could not save unsaved edits before capturing a snapshot.")
            }
            return false
        }
        guard !Task.isCancelled, !isDisposed else { return false }

        let docURL = documentURL
        let rootURL = workspaceRoot
        do {
            let outcome = try await Task.detached(priority: .userInitiated) { () -> (LeafspanDocumentVersionEntry?, [LeafspanDocumentVersionEntry]) in
                let saved = try LeafspanDocumentVersionHistory.recordSnapshot(
                    for: docURL,
                    workspaceRoot: rootURL,
                    label: "Manual Snapshot",
                    force: false
                )
                let updated = LeafspanDocumentVersionHistory.listVersions(
                    for: docURL,
                    workspaceRoot: rootURL
                )
                return (saved, updated)
            }.value
            guard !Task.isCancelled, !isDisposed else { return false }
            reloadGeneration &+= 1
            applyUpdatedVersions(outcome.1)
            isLoading = false
            showStatus(
                outcome.0 != nil
                    ? language.text("Snapshot saved.")
                    : language.text("Content matches the latest snapshot.")
            )
            return true
        } catch {
            if !Task.isCancelled, !isDisposed {
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    func deleteSnapshot(_ entry: LeafspanDocumentVersionEntry) {
        Task { @MainActor in
            await performDeleteSnapshot(entry)
        }
    }

    @discardableResult
    func performDeleteSnapshot(_ entry: LeafspanDocumentVersionEntry) async -> Bool {
        guard !isDisposed, !isMutating else { return false }
        isDeletingSnapshot = true
        defer {
            isDeletingSnapshot = false
            if isLoading { isLoading = false }
        }
        reloadGeneration &+= 1

        let docURL = documentURL
        let rootURL = workspaceRoot
        do {
            let updated = try await Task.detached(priority: .userInitiated) { () -> [LeafspanDocumentVersionEntry] in
                try LeafspanDocumentVersionHistory.deleteSnapshot(
                    entry,
                    for: docURL,
                    workspaceRoot: rootURL
                )
                return LeafspanDocumentVersionHistory.listVersions(
                    for: docURL,
                    workspaceRoot: rootURL
                )
            }.value
            guard !Task.isCancelled, !isDisposed else { return false }
            reloadGeneration &+= 1
            applyUpdatedVersions(updated)
            isLoading = false
            showStatus(language.text("Snapshot deleted."))
            return true
        } catch {
            if !Task.isCancelled, !isDisposed {
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    func restore(_ entry: LeafspanDocumentVersionEntry) {
        Task { @MainActor in
            await performRestore(entry)
        }
    }

    @discardableResult
    func performRestore(_ entry: LeafspanDocumentVersionEntry) async -> Bool {
        guard !isDisposed, !isMutating else { return false }
        isRestoring = true
        defer {
            isRestoring = false
            if isLoading { isLoading = false }
        }
        reloadGeneration &+= 1

        if let onPrepareForMutation, await !onPrepareForMutation() {
            if !Task.isCancelled, !isDisposed {
                errorMessage = language.text("Could not save unsaved edits before restoring. Restore cancelled to protect your changes.")
            }
            return false
        }
        guard !Task.isCancelled, !isDisposed else { return false }

        let docURL = documentURL
        let rootURL = workspaceRoot
        do {
            let updated = try await Task.detached(priority: .userInitiated) { () -> [LeafspanDocumentVersionEntry] in
                _ = try LeafspanDocumentVersionHistory.restoreVersion(
                    entry,
                    to: docURL,
                    workspaceRoot: rootURL
                )
                return LeafspanDocumentVersionHistory.listVersions(
                    for: docURL,
                    workspaceRoot: rootURL
                )
            }.value
            guard !Task.isCancelled, !isDisposed else { return false }
            reloadGeneration &+= 1
            applyUpdatedVersions(updated)
            isLoading = false
            showStatus(language.text("Version restored. A safety snapshot of the previous state was saved."))
            await onRestored?(docURL)
            return true
        } catch {
            if !Task.isCancelled, !isDisposed {
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    @discardableResult
    func performSaveAsCopy(_ entry: LeafspanDocumentVersionEntry, to destURL: URL) async -> Bool {
        guard !isDisposed, !isBusy else { return false }
        isSavingCopy = true
        defer { isSavingCopy = false }

        let rootURL = workspaceRoot
        let targetURL = destURL.standardizedFileURL
        do {
            try await Task.detached(priority: .userInitiated) {
                guard !LeafspanPathSecurity.isSymbolicLink(at: targetURL) else {
                    throw LeafspanDocumentVersionHistoryError.symbolicLinkNotAllowed
                }
                let data = try LeafspanDocumentVersionHistory.readVersionData(
                    entry,
                    workspaceRoot: rootURL
                )
                try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: targetURL)
            }.value
            guard !Task.isCancelled, !isDisposed else { return false }
            showStatus(language.text("Saved as copy."))
            onSavedCopy?(targetURL)
            return true
        } catch {
            if !Task.isCancelled, !isDisposed {
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    func showStatus(_ message: String) {
        statusBanner = message
        bannerTask?.cancel()
        bannerTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, !isDisposed else { return }
            if statusBanner == message {
                statusBanner = nil
            }
        }
    }

    private func applyUpdatedVersions(_ updated: [LeafspanDocumentVersionEntry]) {
        versions = updated
        if let current = selectedID, updated.contains(where: { $0.id == current }) {
            loadSelectedDiff()
        } else {
            selectedID = updated.first?.id
            loadSelectedDiff()
        }
    }
}
