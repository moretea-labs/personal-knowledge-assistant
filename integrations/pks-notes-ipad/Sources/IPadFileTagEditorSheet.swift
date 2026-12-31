import LeafspanShared
import SwiftUI

struct IPadLibraryTagEditorTarget: Identifiable, Equatable {
    let document: LeafspanDocument
    let expectedRoot: URL?
    let oneShotAuthorizationEpoch: UInt64?

    var id: String { document.id }
}

enum IPadFileTagEditorProtectionPolicy {
    static func isContentProtected(
        isNoteContentProtected: Bool,
        isAppLocked: Bool,
        authorizedOneShotEpoch: UInt64?,
        currentProtectionEpoch: UInt64
    ) -> Bool {
        if isAppLocked {
            return true
        }
        if let authorizedOneShotEpoch {
            return authorizedOneShotEpoch != currentProtectionEpoch
        }
        return isNoteContentProtected
    }

    static func hasSwitchedWorkspace(expectedRoot: URL?, currentRoot: URL?) -> Bool {
        guard let expectedRoot else { return false }
        return !LeafspanWorkspacePathUtilities.isSamePath(currentRoot, expectedRoot)
    }

    static func canProceedWithMutation(
        expectedRoot: URL?,
        currentRoot: URL?,
        isContentProtected: Bool,
        isCancelled: Bool
    ) -> Bool {
        !isCancelled && !isContentProtected && !hasSwitchedWorkspace(expectedRoot: expectedRoot, currentRoot: currentRoot)
    }

    static func shouldShowEmptyTagsPlaceholder(
        isLoadingTags: Bool,
        loadFailed: Bool,
        tags: [String]
    ) -> Bool {
        !isLoadingTags && !loadFailed && tags.isEmpty
    }

    static func isEditingDisabled(
        isLoadingTags: Bool,
        loadFailed: Bool,
        isSaving: Bool
    ) -> Bool {
        isLoadingTags || loadFailed || isSaving
    }
}

enum IPadFileTagEditorSaveOutcome: Equatable {
    case saved(String)
    case aborted
}

private final class IPadTagEditorCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

/// Coordinates vault-wide tag mutations on iPadOS so dirty editor buffers are flushed
/// first, writes serialize through `IPadMarkdownSaveCoordinator`, caches invalidate, and
/// open Markdown editors/readers reload modified notes via `.leafspanDocumentDidRestore`.
enum IPadVaultTagMutationRunner {
    @MainActor
    static func run(
        operation: LeafspanVaultTagOperation,
        expectedRoot: URL,
        candidateURLs: [URL],
        currentRoot: @escaping @MainActor () -> URL?,
        isContentProtected: @escaping @MainActor (URL) -> Bool,
        flushPendingEdits: @escaping @MainActor (URL) async -> Void = { url in
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(forURL: url, kind: .markdown)
        },
        serializedMutate: @escaping @MainActor (
            URL,
            @escaping @MainActor () -> Bool,
            @escaping @Sendable (URL) throws -> Bool
        ) async throws -> Bool = { url, canExecute, op in
            try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(
                at: url,
                shouldExecute: canExecute,
                operation: op
            )
        },
        postDidRestore: @escaping @MainActor (URL) -> Void = { url in
            NotificationCenter.default.post(name: .leafspanDocumentDidRestore, object: url)
        }
    ) async -> LeafspanVaultTagMutationReport? {
        let standardizedRoot = expectedRoot.standardizedFileURL
        let canonicalRoot = standardizedRoot.resolvingSymlinksInPath().standardizedFileURL
        let uniqueTargets = deduplicatedEligibleTargets(
            candidateURLs,
            rootPrefix: normalizedPrefix(standardizedRoot.path),
            canonicalPrefix: normalizedPrefix(canonicalRoot.path),
            isContentProtected: isContentProtected
        )

        @MainActor
        func isSameWorkspace() -> Bool {
            LeafspanWorkspacePathUtilities.isSamePath(currentRoot(), standardizedRoot)
        }

        for url in uniqueTargets {
            guard !Task.isCancelled, isSameWorkspace() else { return nil }
            await flushPendingEdits(url)
        }
        guard !Task.isCancelled, isSameWorkspace() else { return nil }

        var updatedPaths: [String] = []
        var skippedCloudPaths: [String] = []
        var failedFiles: [LeafspanVaultTagMutationFailure] = []

        for url in uniqueTargets {
            guard !Task.isCancelled, isSameWorkspace() else { return nil }
            let outcome = await mutateSingleTarget(
                url,
                operation: operation,
                isSameWorkspace: isSameWorkspace,
                isContentProtected: isContentProtected,
                serializedMutate: serializedMutate,
                postDidRestore: postDidRestore
            )
            switch outcome {
            case .aborted:
                return nil
            case .unchanged, .skippedProtected:
                break
            case .updated:
                updatedPaths.append(url.path)
            case .skippedCloud:
                skippedCloudPaths.append(url.path)
            case .failed(let message):
                failedFiles.append(LeafspanVaultTagMutationFailure(path: url.path, message: message))
            }
        }

        return LeafspanVaultTagMutationReport(
            updatedPaths: updatedPaths,
            skippedCloudPaths: skippedCloudPaths,
            failedFiles: failedFiles
        )
    }

    private enum TargetOutcome {
        case aborted
        case unchanged
        case skippedProtected
        case updated
        case skippedCloud
        case failed(String)
    }

    @MainActor
    private static func mutateSingleTarget(
        _ url: URL,
        operation: LeafspanVaultTagOperation,
        isSameWorkspace: @escaping @MainActor () -> Bool,
        isContentProtected: @escaping @MainActor (URL) -> Bool,
        serializedMutate: @MainActor (
            URL,
            @escaping @MainActor () -> Bool,
            @escaping @Sendable (URL) throws -> Bool
        ) async throws -> Bool,
        postDidRestore: @MainActor (URL) -> Void
    ) async -> TargetOutcome {
        guard !isContentProtected(url), !LeafspanPathSecurity.isSymbolicLink(at: url) else {
            return .skippedProtected
        }
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url) {
            return .skippedCloud
        }
        let canExecute: @MainActor () -> Bool = {
            !Task.isCancelled && isSameWorkspace() && !isContentProtected(url)
        }
        do {
            let changed = try await serializedMutate(url, canExecute) { targetURL in
                try transformAndWrite(targetURL: targetURL, operation: operation)
            }
            if changed {
                postDidRestore(url)
                return .updated
            }
            return .unchanged
        } catch is CancellationError {
            return (!Task.isCancelled && isSameWorkspace()) ? .skippedProtected : .aborted
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    @MainActor
    private static func deduplicatedEligibleTargets(
        _ urls: [URL],
        rootPrefix: String,
        canonicalPrefix: String,
        isContentProtected: @MainActor (URL) -> Bool
    ) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for url in urls {
            let standardized = url.standardizedFileURL
            guard seen.insert(standardized.path).inserted else { continue }
            guard isContained(standardized, rootPrefix: rootPrefix, canonicalPrefix: canonicalPrefix),
                  !LeafspanPathSecurity.isSymbolicLink(at: standardized),
                  !isContentProtected(standardized) else {
                continue
            }
            result.append(standardized)
        }
        return result
    }

    private static func transformAndWrite(
        targetURL: URL,
        operation: LeafspanVaultTagOperation
    ) throws -> Bool {
        let rawData = try LeafspanCoordinatedFileIO.coordinatedRead(from: targetURL)
        let decoded = try LeafspanTextEncodingPolicy.decode(rawData).get()
        let transformed = LeafspanVaultTagMutator.transform(
            markdown: decoded.textNormalizedLF,
            operation: operation
        )
        guard transformed.changed else { return false }
        let outputData = LeafspanTextEncodingPolicy.encode(
            transformed.markdown,
            preservingLineEnding: decoded.originalLineEnding,
            encoding: decoded.encoding
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(outputData, to: targetURL)
        return true
    }

    private static func normalizedPrefix(_ path: String) -> String {
        path.hasSuffix("/") ? path : path + "/"
    }

    private static func isContained(_ url: URL, rootPrefix: String, canonicalPrefix: String) -> Bool {
        let stdPath = url.standardizedFileURL.path
        if stdPath.hasPrefix(rootPrefix) { return true }
        return url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(canonicalPrefix)
    }
}

enum IPadFileTagEditorSaveRunner {
    @MainActor
    static func save(
        tags: [String],
        targetURL: URL,
        expectedRoot: URL?,
        currentRoot: @escaping @MainActor () -> URL?,
        isContentProtected: @escaping @MainActor () -> Bool,
        flushPendingEdits: @MainActor (URL) async -> Void = { url in
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(forURL: url, kind: .markdown)
        },
        writeTags: @MainActor (URL, [String], @escaping @MainActor () -> Bool) async throws -> String = { url, tags, canMutate in
            try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(
                at: url,
                shouldExecute: canMutate
            ) { resolvedURL in
                try LeafspanFrontmatterTagEditor.saveTags(tags, to: resolvedURL)
            }
        },
        postDidRestore: @MainActor (URL) -> Void = { url in
            NotificationCenter.default.post(name: .leafspanDocumentDidRestore, object: url)
        }
    ) async throws -> IPadFileTagEditorSaveOutcome {
        let standardizedURL = targetURL.standardizedFileURL
        let cancellationToken = IPadTagEditorCancellationToken()
        return try await withTaskCancellationHandler {
            await flushPendingEdits(standardizedURL)
            guard IPadFileTagEditorProtectionPolicy.canProceedWithMutation(
                expectedRoot: expectedRoot,
                currentRoot: currentRoot(),
                isContentProtected: isContentProtected(),
                isCancelled: Task.isCancelled || cancellationToken.isCancelled
            ) else {
                return .aborted
            }

            let canExecuteWrite: @MainActor () -> Bool = {
                IPadFileTagEditorProtectionPolicy.canProceedWithMutation(
                    expectedRoot: expectedRoot,
                    currentRoot: currentRoot(),
                    isContentProtected: isContentProtected(),
                    isCancelled: Task.isCancelled || cancellationToken.isCancelled
                )
            }

            let updated: String
            do {
                updated = try await writeTags(standardizedURL, tags, canExecuteWrite)
            } catch is CancellationError {
                return .aborted
            }

            guard IPadFileTagEditorProtectionPolicy.canProceedWithMutation(
                expectedRoot: expectedRoot,
                currentRoot: currentRoot(),
                isContentProtected: isContentProtected(),
                isCancelled: Task.isCancelled || cancellationToken.isCancelled
            ) else {
                return .aborted
            }

            postDidRestore(standardizedURL)
            return .saved(updated)
        } onCancel: {
            cancellationToken.cancel()
        }
    }
}

enum IPadLibraryTagEditorLaunchPolicy {
    @MainActor
    static func requestOpen(
        for item: LeafspanDocument,
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController,
        onAuthorized: @escaping @MainActor (IPadLibraryTagEditorTarget) -> Void
    ) {
        let expectedRoot = workspace.root?.standardizedFileURL
        let wasContentProtected = appLock.isNoteContentProtected(item.url)
        let epochBeforeAuth = appLock.protectionEpoch
        appLock.performAfterUnlock(
            forDocuments: [item],
            batchReason: String(localized: "Unlock Leafspan to view your notes."),
            onDenied: { errorMessage in
                if let errorMessage, !errorMessage.isEmpty {
                    workspace.errorMessage = errorMessage
                }
            }
        ) {
            guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                  !appLock.isLocked else { return }
            if wasContentProtected, appLock.protectionEpoch != epochBeforeAuth {
                return
            }
            let oneShotEpoch = wasContentProtected ? epochBeforeAuth : nil
            onAuthorized(
                IPadLibraryTagEditorTarget(
                    document: item,
                    expectedRoot: expectedRoot,
                    oneShotAuthorizationEpoch: oneShotEpoch
                )
            )
        }
    }
}

struct IPadFileTagEditorSheet: View {
    let fileURL: URL
    let expectedRoot: URL?
    let suggestedWorkspaceTags: [String]
    let onSaved: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appLock: IPadAppLockController
    @State private var activeOneShotEpoch: UInt64?
    @State private var tags: [String] = []
    @State private var draftTag = ""
    @State private var errorMessage: String?
    @State private var isLoadingTags = true
    @State private var loadFailed = false
    @State private var isSaving = false
    @State private var saveTask: Task<Void, Never>?

    init(
        fileURL: URL,
        expectedRoot: URL? = nil,
        suggestedWorkspaceTags: [String],
        authorizedOneShotEpoch: UInt64? = nil,
        onSaved: @escaping (String) -> Void
    ) {
        self.fileURL = fileURL
        self.expectedRoot = expectedRoot
        self.suggestedWorkspaceTags = suggestedWorkspaceTags
        self.onSaved = onSaved
        self._activeOneShotEpoch = State(initialValue: authorizedOneShotEpoch)
    }

    private var hasSwitchedWorkspace: Bool {
        IPadFileTagEditorProtectionPolicy.hasSwitchedWorkspace(
            expectedRoot: expectedRoot,
            currentRoot: workspace.root
        )
    }

    private var isEditingDisabled: Bool {
        IPadFileTagEditorProtectionPolicy.isEditingDisabled(
            isLoadingTags: isLoadingTags,
            loadFailed: loadFailed,
            isSaving: isSaving
        )
    }

    private var isContentProtected: Bool {
        IPadFileTagEditorProtectionPolicy.isContentProtected(
            isNoteContentProtected: appLock.isNoteContentProtected(fileURL),
            isAppLocked: appLock.isLocked,
            authorizedOneShotEpoch: activeOneShotEpoch,
            currentProtectionEpoch: appLock.protectionEpoch
        )
    }

    private var availableSuggestions: [String] {
        let active = Set(tags.map { $0.lowercased() })
        return suggestedWorkspaceTags
            .filter { !active.contains($0.lowercased()) }
            .prefix(18)
            .map { $0 }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isContentProtected {
                    IPadLockedNoteGateView(document: LeafspanDocument(url: fileURL, kind: .markdown))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            headerSection
                            inputSection
                            currentTagsSection
                            if !availableSuggestions.isEmpty {
                                suggestionsSection
                            }
                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                            }
                        }
                        .padding(20)
                    }
                }
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Manage Tags"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { cancelAndDismiss() }
                        .accessibilityIdentifier("leafspan.tagEditor.cancel")
                }
                if !isContentProtected {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Save Tags")) { saveAndDismiss() }
                            .fontWeight(.semibold)
                            .disabled(isEditingDisabled)
                            .accessibilityIdentifier("leafspan.tagEditor.save")
                    }
                }
            }
        }
        .task { await loadInitialTags() }
        .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
            dismissIfProtectedMidFlight()
        }
        .onChange(of: appLock.isLocked) { _, _ in
            dismissIfProtectedMidFlight()
        }
        .onChange(of: appLock.protectionEpoch) { _, _ in
            dismissIfProtectedMidFlight()
        }
        .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
            if hasSwitchedWorkspace {
                cancelAndDismiss()
            }
        }
        .onDisappear {
            saveTask?.cancel()
            saveTask = nil
        }
    }

    private func cancelAndDismiss() {
        saveTask?.cancel()
        saveTask = nil
        isSaving = false
        activeOneShotEpoch = nil
        dismiss()
    }

    private func dismissIfProtectedMidFlight() {
        if isContentProtected || hasSwitchedWorkspace {
            cancelAndDismiss()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(fileURL.deletingPathExtension().lastPathComponent)
                .font(.headline)
                .foregroundStyle(appearance.theme.ink)
                .lineLimit(1)
            Text(String(localized: "Tags are saved directly into the Markdown file's YAML frontmatter."))
                .font(.footnote)
                .foregroundStyle(appearance.theme.secondaryInk)
        }
    }

    private var inputSection: some View {
        HStack(spacing: 10) {
            TextField(String(localized: "Add tag (comma-separated)…"), text: $draftTag)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appearance.theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                .onSubmit { commitDraftTag() }
                .disabled(isEditingDisabled)
                .accessibilityIdentifier("leafspan.tagEditor.input")

            Button(String(localized: "Add")) { commitDraftTag() }
                .buttonStyle(.borderedProminent)
                .tint(appearance.theme.accent)
                .disabled(
                    isEditingDisabled ||
                    LeafspanFrontmatterTagEditor.normalizedTags(
                        LeafspanFrontmatterTagEditor.splitDraftTagInput(draftTag)
                    ).isEmpty
                )
                .accessibilityIdentifier("leafspan.tagEditor.add")
        }
    }

    private var currentTagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "Current Tags"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk)

            if isLoadingTags {
                ProgressView()
                    .controlSize(.small)
                    .padding(.vertical, 4)
            } else if IPadFileTagEditorProtectionPolicy.shouldShowEmptyTagsPlaceholder(
                isLoadingTags: isLoadingTags,
                loadFailed: loadFailed,
                tags: tags
            ) {
                Text(String(localized: "No tags yet"))
                    .font(.subheadline)
                    .foregroundStyle(appearance.theme.mutedInk)
                    .padding(.vertical, 4)
            } else if !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tags, id: \.self) { tag in
                            HStack(spacing: 5) {
                                Text("#\(tag)")
                                    .font(.subheadline.weight(.medium))
                                Button {
                                    tags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                                .disabled(isEditingDisabled)
                                .accessibilityLabel(String(localized: "Remove Tag"))
                                .accessibilityIdentifier("leafspan.tagEditor.remove.\(tag)")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(appearance.theme.accent.opacity(0.14), in: Capsule())
                            .foregroundStyle(appearance.theme.accent)
                        }
                    }
                }
            }
        }
    }

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "Workspace Tags (tap to add)"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(availableSuggestions, id: \.self) { suggestion in
                        Button {
                            tags = LeafspanFrontmatterTagEditor.normalizedTags(tags + [suggestion])
                        } label: {
                            Text("+ #\(suggestion)")
                                .font(.footnote.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(appearance.theme.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                                .foregroundStyle(appearance.theme.ink)
                        }
                        .buttonStyle(.plain)
                        .disabled(isEditingDisabled)
                    }
                }
            }
        }
    }

    static func localizedTagErrorMessage(for error: Error) -> String {
        switch error as? LeafspanFrontmatterTagError {
        case .evictedPlaceholder:
            return String(localized: "This file is stored in iCloud and has not finished downloading.")
        case .symbolicLinkNotAllowed:
            return String(localized: "Symbolic link targets cannot be modified.")
        case nil:
            return error.localizedDescription
        }
    }

    private func commitDraftTag() {
        guard !isEditingDisabled else { return }
        let parts = LeafspanFrontmatterTagEditor.splitDraftTagInput(draftTag)
        tags = LeafspanFrontmatterTagEditor.normalizedTags(tags + parts)
        draftTag = ""
    }

    private func loadInitialTags() async {
        let targetURL = fileURL.standardizedFileURL
        guard !isContentProtected, !hasSwitchedWorkspace else {
            cancelAndDismiss()
            return
        }
        isLoadingTags = true
        loadFailed = false
        errorMessage = nil
        await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(forURL: targetURL, kind: .markdown)
        guard !Task.isCancelled else { return }
        guard !isContentProtected, !hasSwitchedWorkspace else {
            cancelAndDismiss()
            return
        }
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try LeafspanFrontmatterTagEditor.loadTags(from: targetURL)
            }.value
            guard !Task.isCancelled else { return }
            guard !isContentProtected, !hasSwitchedWorkspace else {
                cancelAndDismiss()
                return
            }
            tags = loaded
            loadFailed = false
        } catch {
            guard !Task.isCancelled else { return }
            guard !isContentProtected, !hasSwitchedWorkspace else {
                cancelAndDismiss()
                return
            }
            loadFailed = true
            errorMessage = Self.localizedTagErrorMessage(for: error)
        }
        isLoadingTags = false
    }

    private func saveAndDismiss() {
        let targetURL = fileURL.standardizedFileURL
        guard !isEditingDisabled else { return }
        guard !isContentProtected, !hasSwitchedWorkspace else {
            cancelAndDismiss()
            return
        }
        if !draftTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            commitDraftTag()
        }
        isSaving = true
        let tagsToSave = tags
        let capturedExpectedRoot = expectedRoot
        saveTask?.cancel()
        saveTask = Task {
            defer { saveTask = nil }
            do {
                let outcome = try await IPadFileTagEditorSaveRunner.save(
                    tags: tagsToSave,
                    targetURL: targetURL,
                    expectedRoot: capturedExpectedRoot,
                    currentRoot: { workspace.root },
                    isContentProtected: { isContentProtected }
                )
                isSaving = false
                switch outcome {
                case .saved(let updated):
                    onSaved(updated)
                    dismiss()
                case .aborted:
                    cancelAndDismiss()
                }
            } catch {
                isSaving = false
                guard !Task.isCancelled, !isContentProtected, !hasSwitchedWorkspace else {
                    cancelAndDismiss()
                    return
                }
                errorMessage = Self.localizedTagErrorMessage(for: error)
            }
        }
    }
}
