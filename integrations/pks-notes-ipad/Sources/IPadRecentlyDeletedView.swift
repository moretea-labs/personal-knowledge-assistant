import LeafspanShared
import SwiftUI

enum IPadRecentlyDeletedActionPolicy {
    static func isWorkspaceActive(currentRoot: URL?, expectedRoot: URL?) -> Bool {
        guard let expectedRoot else { return false }
        return LeafspanWorkspacePathUtilities.isSamePath(currentRoot, expectedRoot)
    }

    static func canStartMutation(
        isWorkspaceActive: Bool,
        isMutating: Bool,
        isAuthenticating: Bool
    ) -> Bool {
        isWorkspaceActive && !isMutating && !isAuthenticating
    }

    static func canConfirmEmptyTrash(
        currentRoot: URL?,
        pendingRoot: URL?,
        isMutating: Bool,
        isAuthenticating: Bool
    ) -> Bool {
        canStartMutation(
            isWorkspaceActive: isWorkspaceActive(currentRoot: currentRoot, expectedRoot: pendingRoot),
            isMutating: isMutating,
            isAuthenticating: isAuthenticating
        )
    }
}

struct IPadRecentlyDeletedView: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appLock: IPadAppLockController

    @State private var items: [LeafspanTrashedDocument] = []
    @State private var skippedCloudPlaceholderCount = 0
    @State private var showingEmptyConfirm = false
    @State private var pendingEmptyWorkspaceRoot: URL?
    @State private var isMutating = false
    @State private var isEmptying = false
    @State private var mutatingEntryIDs: Set<String> = []
    @State private var mutationGeneration: UInt64 = 0
    @State private var statusBanner: String?
    @State private var errorMessage: String?

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    private var isBusy: Bool {
        isMutating || appLock.isAuthenticating
    }

    var body: some View {
        Group {
            if items.isEmpty && skippedCloudPlaceholderCount == 0 {
                ContentUnavailableView(
                    String(localized: "No Recently Deleted Items"),
                    systemImage: "trash",
                    description: Text(String(localized: "Deleted notes, PDFs, and folders stay here for 30 days before permanent removal."))
                )
            } else {
                List {
                    if skippedCloudPlaceholderCount > 0 {
                        Section {
                            Label {
                                Text(String(format: String(localized: "%d deleted item(s) are in iCloud and not downloaded yet."), skippedCloudPlaceholderCount))
                                    .font(.footnote)
                                    .foregroundStyle(appearance.theme.secondaryInk)
                            } icon: {
                                Image(systemName: "icloud.and.arrow.down")
                                    .foregroundStyle(appearance.theme.accent)
                            }
                        }
                    }
                    Section {
                        ForEach(items) { entry in
                        row(for: entry)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    deletePermanently(entry)
                                } label: {
                                    Label(String(localized: "Delete Permanently"), systemImage: "trash")
                                }
                                .disabled(isBusy)
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    restore(entry)
                                } label: {
                                    Label(String(localized: "Restore"), systemImage: "arrow.uturn.backward")
                                }
                                .tint(appearance.theme.accent)
                                .disabled(isBusy)
                            }
                        }
                    } footer: {
                        if !items.isEmpty {
                            Text(String(localized: "Items are permanently removed after 30 days."))
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle(String(localized: "Recently Deleted"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !items.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        guard !isBusy, let root = workspace.root?.standardizedFileURL else { return }
                        pendingEmptyWorkspaceRoot = root
                        showingEmptyConfirm = true
                    } label: {
                        if isEmptying {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "Empty Trash"))
                        }
                    }
                    .disabled(isBusy)
                    .accessibilityIdentifier("leafspan.trash.empty")
                }
            }
        }
        .alert(
            String(localized: "Empty Recently Deleted?"),
            isPresented: $showingEmptyConfirm
        ) {
            Button(String(localized: "Cancel"), role: .cancel) {
                pendingEmptyWorkspaceRoot = nil
            }
            Button(String(localized: "Delete All Permanently"), role: .destructive) {
                emptyAllItems()
            }
        } message: {
            Text(String(format: String(localized: "This will permanently remove %d items. This cannot be undone."), items.count))
        }
        .overlay(alignment: .bottom) {
            if let statusBanner {
                Text(statusBanner)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule(style: .continuous).fill(appearance.theme.surface))
                    .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear { reload() }
        .onChange(of: workspace.trashRevision) { _, _ in
            reload()
        }
        .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
            mutationGeneration &+= 1
            showingEmptyConfirm = false
            pendingEmptyWorkspaceRoot = nil
            mutatingEntryIDs.removeAll()
            isEmptying = false
            isMutating = false
            statusBanner = nil
            errorMessage = nil
            reload()
        }
        .alert(
            String(localized: "Action Failed"),
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button(String(localized: "OK"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func row(for entry: LeafspanTrashedDocument) -> some View {
        HStack(spacing: 12) {
            Image(systemName: iconName(for: entry.record.kind))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(appearance.theme.secondaryInk)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.record.itemName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if entry.record.hasLockedContent {
                        Image(systemName: "lock.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(String(localized: "Locked"))
                    }
                }
                HStack(spacing: 6) {
                    if let folder = parentFolderLabel(for: entry.record.originalRelativePath) {
                        Text(folder)
                            .lineLimit(1)
                        Text("·")
                    }
                    Text(entry.record.trashedAt, style: .relative)
                    let daysLeft = entry.record.daysRemaining()
                    Text("·")
                    Text(String(format: String(localized: "%dd left"), daysLeft))
                        .foregroundStyle(daysLeft <= 3 ? Color.orange : .secondary)
                    if entry.record.byteSize > 0 {
                        Text("·")
                        Text(Self.byteFormatter.string(fromByteCount: Int64(clamping: entry.record.byteSize)))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if mutatingEntryIDs.contains(entry.id) {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button {
                    restore(entry)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 14, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .tint(appearance.theme.accent)
                .disabled(isBusy)
                .accessibilityLabel(String(localized: "Restore"))
            }
        }
        .contentShape(Rectangle())
    }

    private func iconName(for kind: LeafspanDocumentKind) -> String {
        switch kind {
        case .folder: return "folder"
        case .markdown: return "doc.text"
        case .pdf: return "doc.richtext"
        case .image: return "photo"
        case .mindMap: return "point.3.connected.trianglepath.dotted"
        case .handwritten: return "pencil.and.outline"
        case .other: return "doc"
        }
    }

    private func parentFolderLabel(for relativePath: String) -> String? {
        guard let slash = relativePath.lastIndex(of: "/") else { return nil }
        let parent = String(relativePath[..<slash])
        return parent.isEmpty ? nil : parent
    }

    private func reload() {
        guard let currentRoot = workspace.root else {
            items = []
            skippedCloudPlaceholderCount = 0
            return
        }
        let purged = LeafspanDocumentTrashManager.purgeExpired(workspaceRoot: currentRoot)
        let listing = LeafspanDocumentTrashManager.listTrashedDetailed(workspaceRoot: currentRoot)
        items = listing.items
        skippedCloudPlaceholderCount = listing.skippedCloudPlaceholderCount
        if purged > 0 {
            workspace.refresh(selecting: workspace.selectedDocument?.url)
        }
    }

    private func restore(_ entry: LeafspanTrashedDocument) {
        let expectedRoot = workspace.root?.standardizedFileURL
        guard IPadRecentlyDeletedActionPolicy.canStartMutation(
            isWorkspaceActive: IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: workspace.root, expectedRoot: expectedRoot),
            isMutating: isMutating,
            isAuthenticating: appLock.isAuthenticating
        ), let expectedRoot else { return }
        let generation = mutationGeneration
        isMutating = true
        mutatingEntryIDs.insert(entry.id)
        Task { @MainActor in
            defer {
                if generation == mutationGeneration {
                    mutatingEntryIDs.remove(entry.id)
                    isMutating = false
                }
            }
            if entry.record.hasLockedContent {
                let reason = String(format: String(localized: "Verify your identity to restore “%@”."), entry.record.itemName)
                guard await appLock.authenticateAction(reason: reason) else {
                    if generation == mutationGeneration,
                       IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: workspace.root, expectedRoot: expectedRoot),
                       let error = appLock.lastErrorMessage, !error.isEmpty {
                        showStatus(error)
                    }
                    return
                }
            }
            guard !Task.isCancelled,
                  generation == mutationGeneration,
                  IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: workspace.root, expectedRoot: expectedRoot)
            else { return }
            do {
                let result = try workspace.restoreTrashedDocumentOrThrow(entry)
                reload()
                let message = result.disambiguated
                    ? String(format: String(localized: "Restored as %@"), result.restoredURL.lastPathComponent)
                    : String(localized: "Item restored")
                showStatus(message)
            } catch {
                reload()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func deletePermanently(_ entry: LeafspanTrashedDocument) {
        let expectedRoot = workspace.root?.standardizedFileURL
        guard IPadRecentlyDeletedActionPolicy.canStartMutation(
            isWorkspaceActive: IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: workspace.root, expectedRoot: expectedRoot),
            isMutating: isMutating,
            isAuthenticating: appLock.isAuthenticating
        ), let expectedRoot else { return }
        let generation = mutationGeneration
        isMutating = true
        mutatingEntryIDs.insert(entry.id)
        Task { @MainActor in
            defer {
                if generation == mutationGeneration {
                    mutatingEntryIDs.remove(entry.id)
                    isMutating = false
                }
            }
            if entry.record.hasLockedContent {
                let reason = String(format: String(localized: "Verify your identity to permanently delete “%@”."), entry.record.itemName)
                guard await appLock.authenticateAction(reason: reason) else {
                    if generation == mutationGeneration,
                       IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: workspace.root, expectedRoot: expectedRoot),
                       let error = appLock.lastErrorMessage, !error.isEmpty {
                        showStatus(error)
                    }
                    return
                }
            }
            guard !Task.isCancelled,
                  generation == mutationGeneration,
                  IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: workspace.root, expectedRoot: expectedRoot)
            else { return }
            do {
                try workspace.permanentlyDeleteTrashedDocumentOrThrow(entry)
                reload()
                showStatus(String(localized: "Deleted permanently"))
            } catch {
                reload()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func emptyAllItems() {
        let expectedRoot = pendingEmptyWorkspaceRoot
        pendingEmptyWorkspaceRoot = nil
        guard IPadRecentlyDeletedActionPolicy.canConfirmEmptyTrash(
            currentRoot: workspace.root,
            pendingRoot: expectedRoot,
            isMutating: isMutating,
            isAuthenticating: appLock.isAuthenticating
        ), let expectedRoot else {
            reload()
            return
        }
        let generation = mutationGeneration
        let hasLockedItems = items.contains(where: \.record.hasLockedContent)
            || workspace.trashedDocuments().contains(where: \.record.hasLockedContent)
        isMutating = true
        isEmptying = true
        Task { @MainActor in
            defer {
                if generation == mutationGeneration {
                    isEmptying = false
                    isMutating = false
                }
            }
            if hasLockedItems {
                let reason = String(localized: "Verify your identity to permanently delete locked items from Recently Deleted.")
                guard await appLock.authenticateAction(reason: reason) else {
                    if generation == mutationGeneration,
                       IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: workspace.root, expectedRoot: expectedRoot),
                       let error = appLock.lastErrorMessage, !error.isEmpty {
                        showStatus(error)
                    }
                    return
                }
            }
            guard !Task.isCancelled,
                  generation == mutationGeneration,
                  IPadRecentlyDeletedActionPolicy.isWorkspaceActive(currentRoot: workspace.root, expectedRoot: expectedRoot)
            else { return }
            if !hasLockedItems, workspace.trashedDocuments().contains(where: \.record.hasLockedContent) {
                reload()
                return
            }
            do {
                let count = try workspace.emptyRecentlyDeletedOrThrow()
                reload()
                if count > 0 {
                    showStatus(String(format: String(localized: "Permanently deleted %d items"), count))
                }
            } catch {
                reload()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func showStatus(_ message: String) {
        withAnimation(.easeInOut(duration: 0.18)) { statusBanner = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(.easeInOut(duration: 0.2)) {
                if statusBanner == message { statusBanner = nil }
            }
        }
    }
}
