import LeafspanShared
import SwiftUI

struct IPadVersionHistorySheet: View {
    let document: LeafspanDocument
    let workspaceRoot: URL
    var onRestored: ((String) -> Void)? = nil

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController
    @Environment(\.dismiss) private var dismiss

    @State private var versions: [LeafspanDocumentVersionEntry] = []
    @State private var isLoading = true
    @State private var isSavingSnapshot = false
    @State private var loadGeneration: UInt64 = 0
    @State private var selectedEntry: LeafspanDocumentVersionEntry?
    @State private var statusBanner: String?
    @State private var errorMessage: String?

    private var isContentProtected: Bool {
        appLock.isNoteContentProtected(document.url)
    }

    var body: some View {
        NavigationStack {
            Group {
                if isContentProtected {
                    IPadLockedNoteGateView(document: document)
                } else if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if versions.isEmpty {
                    ContentUnavailableView(
                        String(localized: "No Version History Yet"),
                        systemImage: "clock.arrow.circlepath",
                        description: Text(String(localized: "Save a snapshot to keep a checkpoint, or wait for cloud versions and resolved conflict copies to appear here."))
                    )
                } else {
                    List {
                        ForEach(versions) { entry in
                            Button {
                                selectedEntry = entry
                            } label: {
                                versionRow(for: entry)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("leafspan.versionHistory.row.\(entry.id)")
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                if entry.isDeletable {
                                    Button(role: .destructive) {
                                        deleteSnapshot(entry)
                                    } label: {
                                        Label(String(localized: "Delete"), systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(String(localized: "Version History"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(String(localized: "Done")) {
                        dismiss()
                    }
                    .accessibilityIdentifier("leafspan.versionHistory.done")
                }
                if !isContentProtected {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            saveManualSnapshot()
                        } label: {
                            if isSavingSnapshot {
                                ProgressView().controlSize(.small)
                            } else {
                                Label(String(localized: "Save Snapshot"), systemImage: "camera.aperture")
                            }
                        }
                        .disabled(isSavingSnapshot)
                        .accessibilityIdentifier("leafspan.versionHistory.saveSnapshot")
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule(style: .continuous).fill(appearance.theme.surface))
                        .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .alert(
                String(localized: "Version History Error"),
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button(String(localized: "OK"), role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .sheet(item: $selectedEntry) { entry in
                IPadVersionHistoryDetailSheet(
                    document: document,
                    workspaceRoot: workspaceRoot,
                    entry: entry,
                    onRestored: { message in
                        loadVersions()
                        showStatus(message)
                        onRestored?(message)
                    }
                )
                .environmentObject(appearance)
                .environmentObject(appLock)
            }
            .task(id: "\(document.id)#\(isContentProtected)") {
                if isContentProtected {
                    clearLoadedVersionsState()
                } else {
                    loadVersions()
                }
            }
            .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
                if isContentProtected {
                    clearLoadedVersionsState()
                }
            }
        }
        .accessibilityIdentifier("leafspan.versionHistory.sheet")
    }

    @ViewBuilder
    private func versionRow(for entry: LeafspanDocumentVersionEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbolName(for: entry.source))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tintColor(for: entry.source))
                .frame(width: 32, height: 32)
                .background(tintColor(for: entry.source).opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(rowTitle(for: entry))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(appearance.theme.ink)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(sourceTitle(for: entry.source))
                    if let size = entry.fileSize {
                        Text("·")
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    }
                }
                .font(.caption)
                .foregroundStyle(appearance.theme.secondaryInk)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk)
        }
        .padding(.vertical, 2)
    }

    private func rowTitle(for entry: LeafspanDocumentVersionEntry) -> String {
        let formattedDate = entry.displayDate.formatted(date: .abbreviated, time: .shortened)
        if let label = entry.label, !label.isEmpty, entry.source == .localSnapshot {
            return "\(NSLocalizedString(label, comment: "")) · \(formattedDate)"
        }
        return formattedDate
    }

    private func symbolName(for source: LeafspanDocumentVersionSource) -> String {
        switch source {
        case .localSnapshot: return "clock.arrow.circlepath"
        case .cloudVersion: return "icloud"
        case .conflictCopy: return "doc.on.doc"
        case .resolvedConflictArchive: return "archivebox"
        }
    }

    private func tintColor(for source: LeafspanDocumentVersionSource) -> Color {
        switch source {
        case .localSnapshot: return appearance.theme.accent
        case .cloudVersion: return .blue
        case .conflictCopy: return .orange
        case .resolvedConflictArchive: return .secondary
        }
    }

    private func sourceTitle(for source: LeafspanDocumentVersionSource) -> String {
        switch source {
        case .localSnapshot: return String(localized: "Local Snapshot")
        case .cloudVersion: return String(localized: "Cloud Version")
        case .conflictCopy: return String(localized: "Conflict Copy")
        case .resolvedConflictArchive: return String(localized: "Archived Conflict")
        }
    }

    private func clearLoadedVersionsState() {
        loadGeneration &+= 1
        versions = []
        selectedEntry = nil
        errorMessage = nil
        statusBanner = nil
        isLoading = false
    }

    private func loadVersions() {
        guard !isContentProtected else {
            clearLoadedVersionsState()
            return
        }
        loadGeneration &+= 1
        let expectedGeneration = loadGeneration
        let targetDocument = document
        let docURL = document.url
        let rootURL = workspaceRoot
        Task { @MainActor in
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(for: targetDocument)
            guard loadGeneration == expectedGeneration, !isContentProtected else {
                if isContentProtected { clearLoadedVersionsState() }
                return
            }
            let loaded = await Task.detached(priority: .userInitiated) {
                LeafspanDocumentVersionHistory.listVersions(
                    for: docURL,
                    workspaceRoot: rootURL
                )
            }.value
            guard loadGeneration == expectedGeneration, !isContentProtected else {
                if isContentProtected { clearLoadedVersionsState() }
                return
            }
            versions = loaded
            isLoading = false
        }
    }

    private func saveManualSnapshot() {
        guard !isContentProtected, !isSavingSnapshot else { return }
        isSavingSnapshot = true
        let targetDocument = document
        let docURL = document.url
        let rootURL = workspaceRoot
        Task { @MainActor in
            do {
                let created = try await IPadWorkspaceSaveLifecycle.performManualVersionSnapshot(
                    for: targetDocument,
                    workspaceRoot: rootURL,
                    canMutate: { !isContentProtected }
                )
                guard !Task.isCancelled, !isContentProtected else {
                    isSavingSnapshot = false
                    if isContentProtected { clearLoadedVersionsState() }
                    return
                }
                let loaded = await Task.detached(priority: .userInitiated) {
                    LeafspanDocumentVersionHistory.listVersions(
                        for: docURL,
                        workspaceRoot: rootURL
                    )
                }.value
                guard !Task.isCancelled, !isContentProtected else {
                    isSavingSnapshot = false
                    if isContentProtected { clearLoadedVersionsState() }
                    return
                }
                loadGeneration &+= 1
                versions = loaded
                isSavingSnapshot = false
                if created != nil {
                    showStatus(String(localized: "Snapshot saved"))
                } else {
                    showStatus(String(localized: "No changes since latest snapshot"))
                }
            } catch is CancellationError {
                isSavingSnapshot = false
                if isContentProtected {
                    clearLoadedVersionsState()
                }
            } catch {
                isSavingSnapshot = false
                if isContentProtected {
                    clearLoadedVersionsState()
                } else if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func deleteSnapshot(_ entry: LeafspanDocumentVersionEntry) {
        guard !isContentProtected else { return }
        let targetDocument = document
        let rootURL = workspaceRoot
        Task { @MainActor in
            do {
                try await IPadWorkspaceSaveLifecycle.performVersionDelete(
                    entry,
                    for: targetDocument,
                    workspaceRoot: rootURL,
                    canMutate: { !isContentProtected }
                )
                guard !Task.isCancelled, !isContentProtected else {
                    if isContentProtected { clearLoadedVersionsState() }
                    return
                }
                loadGeneration &+= 1
                versions.removeAll { $0.id == entry.id }
                if selectedEntry?.id == entry.id {
                    selectedEntry = nil
                }
                showStatus(String(localized: "Snapshot deleted"))
            } catch is CancellationError {
                if isContentProtected {
                    clearLoadedVersionsState()
                }
            } catch {
                if isContentProtected {
                    clearLoadedVersionsState()
                } else if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func showStatus(_ message: String) {
        withAnimation(.easeInOut(duration: 0.18)) {
            statusBanner = message
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            withAnimation(.easeInOut(duration: 0.2)) {
                if statusBanner == message {
                    statusBanner = nil
                }
            }
        }
    }
}

private struct IPadVersionHistoryDetailSheet: View {
    let document: LeafspanDocument
    let workspaceRoot: URL
    let entry: LeafspanDocumentVersionEntry
    var onRestored: ((String) -> Void)?

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController
    @Environment(\.dismiss) private var dismiss

    @State private var diffLines: [LeafspanCloudConflictDetector.DiffLine] = []
    @State private var isBinaryOrUnavailable = false
    @State private var isLoading = true
    @State private var isRestoring = false
    @State private var showRestoreConfirm = false
    @State private var errorMessage: String?

    private var isContentProtected: Bool {
        appLock.isNoteContentProtected(document.url)
    }

    private var addedCount: Int {
        diffLines.filter { $0.kind == .added }.count
    }

    private var removedCount: Int {
        diffLines.filter { $0.kind == .removed }.count
    }

    var body: some View {
        NavigationStack {
            Group {
                if isContentProtected {
                    IPadLockedNoteGateView(document: document)
                } else {
                    VStack(spacing: 0) {
                        summaryHeader
                        Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)

                        if isLoading {
                            ProgressView()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if isBinaryOrUnavailable {
                            ContentUnavailableView(
                                String(localized: "Preview Unavailable"),
                                systemImage: "doc.questionmark",
                                description: Text(String(localized: "Binary or cloud-evicted files cannot be diffed inline. You can still restore this version safely."))
                            )
                        } else if addedCount == 0 && removedCount == 0 {
                            ContentUnavailableView(
                                String(localized: "Matches Current Document"),
                                systemImage: "checkmark.circle",
                                description: Text(String(localized: "This version is identical to the current file."))
                            )
                        } else {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 1) {
                                    ForEach(diffLines) { line in
                                        diffLineView(line)
                                    }
                                }
                                .padding(.vertical, 10)
                            }
                        }
                    }
                }
            }
            .background(appearance.theme.canvas)
            .navigationTitle(entry.displayDate.formatted(date: .abbreviated, time: .shortened))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(String(localized: "Close")) {
                        dismiss()
                    }
                }
                if !isContentProtected {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showRestoreConfirm = true
                        } label: {
                            if isRestoring {
                                ProgressView().controlSize(.small)
                            } else {
                                Text(String(localized: "Restore"))
                                    .fontWeight(.semibold)
                            }
                        }
                        .disabled(isRestoring)
                        .accessibilityIdentifier("leafspan.versionHistory.restore")
                    }
                }
            }
            .confirmationDialog(
                String(localized: "Restore this version?"),
                isPresented: $showRestoreConfirm,
                titleVisibility: .visible
            ) {
                Button(String(localized: "Restore Version")) {
                    performRestore()
                }
                Button(String(localized: "Cancel"), role: .cancel) {}
            } message: {
                Text(String(localized: "Your current document will be saved as a safety snapshot before restoring."))
            }
            .alert(
                String(localized: "Restore Failed"),
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button(String(localized: "OK"), role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .task(id: "\(entry.id)#\(isContentProtected)") {
                if isContentProtected {
                    clearLoadedDiffState()
                    return
                }
                let targetDocument = document
                let docURL = document.url
                let targetEntry = entry
                await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(for: targetDocument)
                guard !Task.isCancelled, !isContentProtected else {
                    if isContentProtected { clearLoadedDiffState() }
                    return
                }
                let result = await Task.detached(priority: .userInitiated) {
                    LeafspanDocumentVersionHistory.loadDiff(
                        currentURL: docURL,
                        versionEntry: targetEntry
                    )
                }.value
                guard !Task.isCancelled, !isContentProtected else {
                    if isContentProtected { clearLoadedDiffState() }
                    return
                }
                switch result {
                case .text(let lines):
                    diffLines = lines
                    isBinaryOrUnavailable = false
                case .binaryOrUnavailable:
                    isBinaryOrUnavailable = true
                }
                isLoading = false
            }
            .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
                if isContentProtected {
                    clearLoadedDiffState()
                }
            }
        }
    }

    private var summaryHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let label = entry.label, !label.isEmpty {
                    Text(entry.source == .localSnapshot ? NSLocalizedString(label, comment: "") : label)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(1)
                }
                Text(document.name)
                    .font(.caption)
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .lineLimit(1)
            }
            Spacer()
            if !isLoading && !isBinaryOrUnavailable {
                HStack(spacing: 8) {
                    Text("+\(addedCount)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.green)
                    Text("-\(removedCount)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(appearance.theme.surface)
    }

    private func diffLineView(_ line: LeafspanCloudConflictDetector.DiffLine) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(line.kind == .added ? "+" : (line.kind == .removed ? "-" : " "))
                .font(.caption.monospaced().weight(.bold))
                .foregroundStyle(lineTint(line.kind))
                .frame(width: 14, alignment: .center)
            Text(line.text.isEmpty ? " " : line.text)
                .font(.caption.monospaced())
                .foregroundStyle(appearance.theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
        .background(lineBackground(line.kind))
    }

    private func lineTint(_ kind: LeafspanCloudConflictDetector.DiffLine.Kind) -> Color {
        switch kind {
        case .added: return .green
        case .removed: return .red
        case .unchanged: return appearance.theme.mutedInk
        }
    }

    private func lineBackground(_ kind: LeafspanCloudConflictDetector.DiffLine.Kind) -> Color {
        switch kind {
        case .added: return Color.green.opacity(0.10)
        case .removed: return Color.red.opacity(0.10)
        case .unchanged: return .clear
        }
    }

    private func clearLoadedDiffState() {
        diffLines = []
        isBinaryOrUnavailable = false
        showRestoreConfirm = false
        errorMessage = nil
        isLoading = false
    }

    private func performRestore() {
        guard !isContentProtected, !isRestoring else { return }
        isRestoring = true
        let targetEntry = entry
        let targetDocument = document
        let rootURL = workspaceRoot
        Task { @MainActor in
            do {
                _ = try await IPadWorkspaceSaveLifecycle.performVersionRestore(
                    targetEntry,
                    for: targetDocument,
                    workspaceRoot: rootURL,
                    canMutate: { !isContentProtected }
                )
                isRestoring = false
                guard !isContentProtected else {
                    clearLoadedDiffState()
                    return
                }
                onRestored?(String(localized: "Version restored (safety snapshot saved)"))
                dismiss()
            } catch is CancellationError {
                isRestoring = false
                if isContentProtected {
                    clearLoadedDiffState()
                }
            } catch {
                isRestoring = false
                if isContentProtected {
                    clearLoadedDiffState()
                } else if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
