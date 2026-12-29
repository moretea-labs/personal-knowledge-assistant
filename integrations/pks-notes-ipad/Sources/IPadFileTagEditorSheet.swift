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
            guard workspace.root?.standardizedFileURL == expectedRoot,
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
    let suggestedWorkspaceTags: [String]
    let onSaved: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController
    @State private var activeOneShotEpoch: UInt64?
    @State private var tags: [String] = []
    @State private var draftTag = ""
    @State private var errorMessage: String?
    @State private var isLoadingTags = true
    @State private var loadFailed = false
    @State private var isSaving = false

    init(
        fileURL: URL,
        suggestedWorkspaceTags: [String],
        authorizedOneShotEpoch: UInt64? = nil,
        onSaved: @escaping (String) -> Void
    ) {
        self.fileURL = fileURL
        self.suggestedWorkspaceTags = suggestedWorkspaceTags
        self.onSaved = onSaved
        self._activeOneShotEpoch = State(initialValue: authorizedOneShotEpoch)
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
                    Button(String(localized: "Cancel")) { dismiss() }
                        .accessibilityIdentifier("leafspan.tagEditor.cancel")
                }
                if !isContentProtected {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Save Tags")) { saveAndDismiss() }
                            .fontWeight(.semibold)
                            .disabled(isLoadingTags || loadFailed || isSaving)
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
    }

    private func dismissIfProtectedMidFlight() {
        if isContentProtected {
            activeOneShotEpoch = nil
            dismiss()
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
                .accessibilityIdentifier("leafspan.tagEditor.input")

            Button(String(localized: "Add")) { commitDraftTag() }
                .buttonStyle(.borderedProminent)
                .tint(appearance.theme.accent)
                .disabled(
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
            } else if tags.isEmpty {
                Text(String(localized: "No tags yet"))
                    .font(.subheadline)
                    .foregroundStyle(appearance.theme.mutedInk)
                    .padding(.vertical, 4)
            } else {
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
        let parts = LeafspanFrontmatterTagEditor.splitDraftTagInput(draftTag)
        tags = LeafspanFrontmatterTagEditor.normalizedTags(tags + parts)
        draftTag = ""
    }

    private func loadInitialTags() async {
        let targetURL = fileURL.standardizedFileURL
        guard !isContentProtected else {
            activeOneShotEpoch = nil
            dismiss()
            return
        }
        isLoadingTags = true
        loadFailed = false
        errorMessage = nil
        await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(forURL: targetURL, kind: .markdown)
        guard !Task.isCancelled else { return }
        guard !isContentProtected else {
            activeOneShotEpoch = nil
            dismiss()
            return
        }
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try LeafspanFrontmatterTagEditor.loadTags(from: targetURL)
            }.value
            guard !Task.isCancelled else { return }
            guard !isContentProtected else {
                activeOneShotEpoch = nil
                dismiss()
                return
            }
            tags = loaded
            loadFailed = false
        } catch {
            guard !Task.isCancelled else { return }
            guard !isContentProtected else {
                activeOneShotEpoch = nil
                dismiss()
                return
            }
            loadFailed = true
            errorMessage = Self.localizedTagErrorMessage(for: error)
        }
        isLoadingTags = false
    }

    private func saveAndDismiss() {
        let targetURL = fileURL.standardizedFileURL
        guard !isLoadingTags, !loadFailed, !isSaving else { return }
        guard !isContentProtected else {
            activeOneShotEpoch = nil
            dismiss()
            return
        }
        if !draftTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            commitDraftTag()
        }
        isSaving = true
        let tagsToSave = tags
        Task {
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(forURL: targetURL, kind: .markdown)
            guard !isContentProtected else {
                isSaving = false
                activeOneShotEpoch = nil
                dismiss()
                return
            }
            do {
                let updated = try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(at: targetURL) { url in
                    try LeafspanFrontmatterTagEditor.saveTags(tagsToSave, to: url)
                }
                NotificationCenter.default.post(name: .leafspanDocumentDidRestore, object: targetURL)
                isSaving = false
                guard !Task.isCancelled, !isContentProtected else {
                    activeOneShotEpoch = nil
                    dismiss()
                    return
                }
                onSaved(updated)
                dismiss()
            } catch {
                isSaving = false
                guard !Task.isCancelled, !isContentProtected else {
                    activeOneShotEpoch = nil
                    dismiss()
                    return
                }
                errorMessage = Self.localizedTagErrorMessage(for: error)
            }
        }
    }
}
