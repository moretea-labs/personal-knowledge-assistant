import LeafspanShared
import SwiftUI

enum IPadCloudConflictActionPolicy {
    static func canStartAction(
        isContentProtected: Bool,
        isResolving: Bool,
        isDownloading: Bool
    ) -> Bool {
        !isContentProtected && !isResolving && !isDownloading
    }
}

extension LeafspanCloudConflictItem: Identifiable {
    public var id: String {
        "\(kind.rawValue):\(relativePath)"
    }
}

struct IPadCloudConflictListView: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appLock: IPadAppLockController
    @Environment(\.dismiss) private var dismiss

    var showsDoneButton: Bool = false

    @State private var selectedConflict: LeafspanCloudConflictItem?
    @State private var isRescanning = false
    @State private var rescanGeneration: UInt64 = 0
    @State private var statusBanner: String?

    var body: some View {
        Group {
            if workspace.unresolvedCloudConflicts.isEmpty {
                ContentUnavailableView(
                    String(localized: "No Cloud Conflicts"),
                    systemImage: "checkmark.icloud",
                    description: Text(String(localized: "All documents in this workspace are in sync."))
                )
            } else {
                List {
                    ForEach(workspace.unresolvedCloudConflicts) { item in
                        Button {
                            openConflict(item)
                        } label: {
                            conflictRow(for: item)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.conflicts.row.\(item.url.lastPathComponent)")
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle(String(localized: "Cloud Conflicts"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .topBarLeading) {
                    Button(String(localized: "Done")) {
                        dismiss()
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    guard !isRescanning else { return }
                    let generation = rescanGeneration
                    isRescanning = true
                    Task { @MainActor in
                        await workspace.refreshCloudConflicts()
                        guard generation == rescanGeneration else { return }
                        isRescanning = false
                    }
                } label: {
                    if isRescanning {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(String(localized: "Rescan"), systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isRescanning)
                .accessibilityIdentifier("leafspan.conflicts.rescan")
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
        .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
            rescanGeneration &+= 1
            isRescanning = false
            selectedConflict = nil
            statusBanner = nil
        }
        .sheet(item: $selectedConflict) { item in
            IPadCloudConflictDetailSheet(
                item: item,
                onResolved: { message in
                    showStatus(message)
                }
            )
            .environmentObject(appearance)
            .environmentObject(workspace)
            .environmentObject(appLock)
        }
        .accessibilityIdentifier("leafspan.conflicts.list")
    }

    @ViewBuilder
    private func conflictRow(for item: LeafspanCloudConflictItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbolName(for: item.kind))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tintColor(for: item.kind))
                .frame(width: 32, height: 32)
                .background(tintColor(for: item.kind).opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(item.url.lastPathComponent)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(appearance.theme.ink)
                    .lineLimit(1)
                Text(subtitle(for: item))
                    .font(.caption)
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if IPadLockedNotePrivacyPolicy.isConflictProtected(item, protectedPaths: appLock.lockedNotePaths) {
                Image(systemName: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appearance.theme.mutedInk)
                    .accessibilityLabel(String(localized: "Locked"))
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk)
        }
        .padding(.vertical, 2)
    }

    private func openConflict(_ item: LeafspanCloudConflictItem) {
        guard !appLock.isAuthenticating else { return }
        if let protectedURL = IPadLockedNotePrivacyPolicy.conflictProtectedURL(
            item,
            protectedPaths: appLock.contentProtectedNotePaths
        ) {
            let title = protectedURL.deletingPathExtension().lastPathComponent
            let expectedRoot = workspace.root?.standardizedFileURL
            Task { @MainActor in
                guard await appLock.unlockNote(at: protectedURL, title: title) else { return }
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                      IPadLockedNotePrivacyPolicy.conflictProtectedURL(
                          item,
                          protectedPaths: appLock.contentProtectedNotePaths
                      ) == nil
                else { return }
                selectedConflict = item
            }
        } else {
            selectedConflict = item
        }
    }

    private func symbolName(for kind: LeafspanCloudConflictKind) -> String {
        switch kind {
        case .conflictCopy: return "doc.on.doc"
        case .unresolvedFileProviderVersions: return "exclamationmark.icloud"
        case .evictedPlaceholder: return "icloud.and.arrow.down"
        }
    }

    private func tintColor(for kind: LeafspanCloudConflictKind) -> Color {
        switch kind {
        case .conflictCopy: return .orange
        case .unresolvedFileProviderVersions: return .red
        case .evictedPlaceholder: return .blue
        }
    }

    private func subtitle(for item: LeafspanCloudConflictItem) -> String {
        switch item.kind {
        case .conflictCopy:
            return String(localized: "Conflict copy ready to compare")
        case .unresolvedFileProviderVersions:
            return String(localized: "Cloud version conflict")
        case .evictedPlaceholder:
            return String(localized: "iCloud file not downloaded yet")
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

struct IPadCloudConflictDetailSheet: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appLock: IPadAppLockController
    @Environment(\.dismiss) private var dismiss

    let item: LeafspanCloudConflictItem
    var onResolved: ((String) -> Void)?
    var onReplacedOriginal: (() -> Void)?

    @State private var diffLines: [LeafspanCloudConflictDetector.DiffLine] = []
    @State private var isBinaryOrUnavailable = false
    @State private var evictedDownloadTarget: URL?
    @State private var selectedConflictVersionURL: URL?
    @State private var unresolvedVersionCount: Int = 0
    @State private var isLoading = true
    @State private var isResolving = false
    @State private var isDownloading = false
    @State private var actionGeneration: UInt64 = 0
    @State private var downloadRequested = false
    @State private var errorMessage: String?

    private var originalURL: URL? {
        if item.kind == .conflictCopy {
            return LeafspanCloudConflictDetector.originalDocumentURL(forConflictCopy: item.url)
        }
        return item.url
    }

    private var addedCount: Int {
        diffLines.filter { $0.kind == .added }.count
    }

    private var removedCount: Int {
        diffLines.filter { $0.kind == .removed }.count
    }

    private var lockedTargetURL: URL? {
        IPadLockedNotePrivacyPolicy.conflictProtectedURL(
            item,
            protectedPaths: appLock.contentProtectedNotePaths
        )
    }

    private var isContentProtected: Bool {
        lockedTargetURL != nil
    }

    var body: some View {
        NavigationStack {
            Group {
                if let gateURL = lockedTargetURL {
                    IPadLockedNoteGateView(
                        document: LeafspanDocument(
                            url: gateURL,
                            kind: LeafspanDocumentKind(url: gateURL)
                        )
                    )
                } else {
                    VStack(spacing: 0) {
                        headerCard
                        Divider()
                        contentBody
                        if !isLoading {
                            Divider()
                            actionFooter
                        }
                    }
                }
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Compare & Resolve"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Close")) {
                        dismiss()
                    }
                    .disabled(isResolving)
                }
            }
            .task(id: "\(item.id)#\(isContentProtected)") {
                if isContentProtected {
                    clearLoadedDiffState()
                } else {
                    await loadDiff()
                }
            }
            .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
                if isContentProtected {
                    clearLoadedDiffState()
                }
            }
            .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
                clearLoadedDiffState()
                dismiss()
            }
            .alert(
                String(localized: "Resolution Failed"),
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button(String(localized: "OK"), role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var headerIconName: String {
        switch item.kind {
        case .conflictCopy: return "doc.on.doc"
        case .unresolvedFileProviderVersions: return "exclamationmark.icloud"
        case .evictedPlaceholder: return "icloud.and.arrow.down"
        }
    }

    private var headerIconColor: Color {
        switch item.kind {
        case .conflictCopy: return .orange
        case .unresolvedFileProviderVersions: return .red
        case .evictedPlaceholder: return .blue
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: headerIconName)
                    .foregroundStyle(headerIconColor)
                Text(item.url.lastPathComponent)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                    .lineLimit(1)
            }
            if let originalURL, originalURL != item.url {
                Text(String(format: String(localized: "Original: %@"), originalURL.lastPathComponent))
                    .font(.caption)
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .lineLimit(1)
            }
            if !isLoading && !isBinaryOrUnavailable && evictedDownloadTarget == nil {
                HStack(spacing: 12) {
                    Text("+\(addedCount)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.green)
                    Text("-\(removedCount)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.red)
                    Spacer()
                    Text(String(localized: "Archived copies stay recoverable"))
                        .font(.caption2)
                        .foregroundStyle(appearance.theme.mutedInk)
                }
            } else if !isLoading && item.kind == .unresolvedFileProviderVersions && unresolvedVersionCount > 1 {
                Text(String(format: String(localized: "%lld unresolved cloud versions"), Int64(unresolvedVersionCount)))
                    .font(.caption2)
                    .foregroundStyle(appearance.theme.secondaryInk)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(appearance.theme.surface)
    }

    @ViewBuilder
    private var contentBody: some View {
        if isLoading {
            VStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else if let evictedDownloadTarget {
            let displayName = cleanDownloadDisplayName(for: evictedDownloadTarget)
            let descriptionText = downloadRequested
                ? String(format: String(localized: "iCloud download started for %@. Tap Rescan once syncing finishes."), displayName)
                : String(localized: "Download this file from iCloud Drive to compare versions and resolve it.")
            ContentUnavailableView(
                String(localized: "File Not Downloaded"),
                systemImage: "icloud.and.arrow.down",
                description: Text(descriptionText)
            )
        } else if isBinaryOrUnavailable {
            ContentUnavailableView(
                String(localized: "Preview Unavailable"),
                systemImage: "doc.questionmark",
                description: Text(String(localized: "This file cannot be diffed as plain text. You can still keep one version and archive the other safely."))
            )
        } else if diffLines.isEmpty {
            ContentUnavailableView(
                String(localized: "No Text Differences"),
                systemImage: "checkmark.circle",
                description: Text(String(localized: "Both versions appear identical."))
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(diffLines) { line in
                        diffRow(line)
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    private func diffRow(_ line: LeafspanCloudConflictDetector.DiffLine) -> some View {
        let prefix: String
        let bg: Color
        let fg: Color
        switch line.kind {
        case .added:
            prefix = "+"
            bg = Color.green.opacity(0.12)
            fg = appearance.theme.ink
        case .removed:
            prefix = "−"
            bg = Color.red.opacity(0.12)
            fg = appearance.theme.ink
        case .unchanged:
            prefix = " "
            bg = .clear
            fg = appearance.theme.secondaryInk
        }

        return HStack(alignment: .top, spacing: 8) {
            Text(prefix)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(line.kind == .added ? .green : (line.kind == .removed ? .red : appearance.theme.mutedInk))
                .frame(width: 14, alignment: .leading)
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(fg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .background(bg)
    }

    private var actionFooter: some View {
        VStack(spacing: 10) {
            if evictedDownloadTarget != nil {
                evictedActionFooter
            } else if item.kind == .unresolvedFileProviderVersions {
                fileProviderActionFooter
            } else {
                threeWayActionFooter(
                    keepCurrentMessage: String(localized: "Kept current version and archived conflict copy"),
                    useConflictLabel: String(localized: "Use Conflict Copy"),
                    useConflictStrategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: item.url),
                    useConflictMessage: String(localized: "Restored conflict copy and archived previous version"),
                    useConflictDisabled: originalURL == nil
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(appearance.theme.surface)
    }

    @ViewBuilder
    private var evictedActionFooter: some View {
        HStack(spacing: 10) {
            Button {
                triggerDownload()
            } label: {
                HStack(spacing: 6) {
                    if isDownloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "icloud.and.arrow.down")
                    }
                    Text(downloadRequested ? String(localized: "Download Requested") : String(localized: "Download from iCloud"))
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(appearance.theme.accent)
            .disabled(isDownloading || isResolving)
            .accessibilityIdentifier("leafspan.conflicts.downloadFromICloud")

            Button {
                rescanAndReload()
            } label: {
                Text(String(localized: "Rescan"))
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(isDownloading || isResolving)
            .accessibilityIdentifier("leafspan.conflicts.detailRescan")
        }
    }

    @ViewBuilder
    private var fileProviderActionFooter: some View {
        if let selectedConflictVersionURL {
            threeWayActionFooter(
                keepCurrentMessage: String(localized: "Kept current version and archived cloud versions"),
                useConflictLabel: String(localized: "Use Cloud Version"),
                useConflictStrategy: .keepConflictCopyAndArchiveCurrent(conflictCopyURL: selectedConflictVersionURL),
                useConflictMessage: String(localized: "Restored cloud version and archived previous version"),
                useConflictDisabled: false
            )
        } else {
            Button {
                applyResolution(
                    .keepCurrentAndPreserveConflictCopies,
                    message: String(localized: "Saved cloud versions as conflict copies")
                )
            } label: {
                Text(String(localized: "Keep Current & Save Versions"))
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(appearance.theme.accent)
            .disabled(isResolving || isDownloading)
            .accessibilityIdentifier("leafspan.conflicts.keepCurrent")
        }
    }

    @ViewBuilder
    private func threeWayActionFooter(
        keepCurrentMessage: String,
        useConflictLabel: String,
        useConflictStrategy: LeafspanCloudConflictResolutionStrategy,
        useConflictMessage: String,
        useConflictDisabled: Bool
    ) -> some View {
        HStack(spacing: 10) {
            Button {
                applyResolution(.keepCurrentAndPreserveConflictCopies, message: keepCurrentMessage)
            } label: {
                Text(String(localized: "Keep Current"))
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(isResolving || isDownloading)
            .accessibilityIdentifier("leafspan.conflicts.keepCurrent")

            Button {
                applyResolution(useConflictStrategy, message: useConflictMessage)
            } label: {
                Text(useConflictLabel)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(appearance.theme.accent)
            .disabled(isResolving || isDownloading || useConflictDisabled)
            .accessibilityIdentifier("leafspan.conflicts.useConflictCopy")
        }

        Button {
            applyResolution(.keepBoth, message: String(localized: "Kept both versions as separate notes"))
        } label: {
            Text(String(localized: "Keep Both"))
                .font(.caption.weight(.medium))
                .foregroundStyle(appearance.theme.secondaryInk)
        }
        .disabled(isResolving || isDownloading)
        .accessibilityIdentifier("leafspan.conflicts.keepBoth")
    }

    private func clearLoadedDiffState() {
        actionGeneration &+= 1
        isDownloading = false
        isResolving = false
        diffLines = []
        selectedConflictVersionURL = nil
        unresolvedVersionCount = 0
        evictedDownloadTarget = nil
        isBinaryOrUnavailable = false
        errorMessage = nil
        isLoading = false
    }

    private func loadDiff() async {
        guard !isContentProtected else {
            clearLoadedDiffState()
            return
        }
        let expectedRoot = workspace.root?.standardizedFileURL
        isLoading = true
        let targetItem = item
        let copyURL = targetItem.kind == .conflictCopy ? targetItem.url.standardizedFileURL : nil
        let originalTarget = IPadWorkspaceMaintenanceService.targetOriginalURL(for: targetItem)
        await IPadWorkspaceMaintenanceService.flushAffectedConflictDocuments(
            copyURL: copyURL,
            targetOriginalURL: originalTarget
        )
        guard !Task.isCancelled, !isContentProtected, LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
            if isContentProtected || !LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) {
                clearLoadedDiffState()
            } else {
                isLoading = false
            }
            return
        }
        let payload = await Task.detached(priority: .userInitiated) {
            LeafspanCloudConflictDetector.loadDiff(for: targetItem)
        }.value
        guard !Task.isCancelled, !isContentProtected, LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
            if isContentProtected || !LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) {
                clearLoadedDiffState()
            } else {
                isLoading = false
            }
            return
        }
        diffLines = payload.lines
        selectedConflictVersionURL = payload.selectedConflictVersionURL
        unresolvedVersionCount = payload.unresolvedVersionCount
        switch payload.status {
        case .available:
            isBinaryOrUnavailable = false
            evictedDownloadTarget = nil
        case .binaryOrUnavailable:
            isBinaryOrUnavailable = true
            evictedDownloadTarget = nil
        case .evictedPlaceholder(let downloadTarget):
            isBinaryOrUnavailable = false
            evictedDownloadTarget = downloadTarget
        }
        isLoading = false
    }

    private func triggerDownload() {
        guard !isContentProtected else {
            clearLoadedDiffState()
            return
        }
        guard IPadCloudConflictActionPolicy.canStartAction(
            isContentProtected: isContentProtected,
            isResolving: isResolving,
            isDownloading: isDownloading
        ) else { return }
        let expectedRoot = workspace.root?.standardizedFileURL
        let generation = actionGeneration
        isDownloading = true
        Task { @MainActor in
            defer {
                if generation == actionGeneration {
                    isDownloading = false
                }
            }
            do {
                _ = try await workspace.requestCloudDownload(for: item)
                guard generation == actionGeneration,
                      !Task.isCancelled,
                      !isContentProtected,
                      LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
                    if isContentProtected || !LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) {
                        clearLoadedDiffState()
                    }
                    return
                }
                downloadRequested = true
                if !workspace.unresolvedCloudConflicts.contains(where: { $0.id == item.id }) {
                    onResolved?(String(localized: "Downloaded file from iCloud"))
                    dismiss()
                    return
                }
                await loadDiff()
            } catch {
                guard generation == actionGeneration else { return }
                if isContentProtected || !LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) {
                    clearLoadedDiffState()
                } else if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func rescanAndReload() {
        guard !isContentProtected else {
            clearLoadedDiffState()
            return
        }
        guard IPadCloudConflictActionPolicy.canStartAction(
            isContentProtected: isContentProtected,
            isResolving: isResolving,
            isDownloading: isDownloading
        ) else { return }
        let expectedRoot = workspace.root?.standardizedFileURL
        let generation = actionGeneration
        isLoading = true
        Task { @MainActor in
            await workspace.refreshCloudConflicts()
            guard generation == actionGeneration,
                  !Task.isCancelled,
                  !isContentProtected,
                  LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
                if isContentProtected || !LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) {
                    clearLoadedDiffState()
                } else if generation == actionGeneration {
                    isLoading = false
                }
                return
            }
            if !workspace.unresolvedCloudConflicts.contains(where: { $0.id == item.id }) {
                onResolved?(String(localized: "Downloaded file from iCloud"))
                dismiss()
                return
            }
            await loadDiff()
        }
    }

    private func cleanDownloadDisplayName(for url: URL) -> String {
        let name = url.lastPathComponent
        if name.hasPrefix(".") && name.hasSuffix(".icloud") && name.count > ".icloud".count + 1 {
            return String(name.dropFirst().dropLast(".icloud".count))
        }
        return name
    }

    private func applyResolution(_ strategy: LeafspanCloudConflictResolutionStrategy, message: String) {
        guard !isContentProtected else {
            clearLoadedDiffState()
            return
        }
        guard IPadCloudConflictActionPolicy.canStartAction(
            isContentProtected: isContentProtected,
            isResolving: isResolving,
            isDownloading: isDownloading
        ) else { return }
        let expectedRoot = workspace.root?.standardizedFileURL
        let generation = actionGeneration
        isResolving = true
        Task { @MainActor in
            defer {
                if generation == actionGeneration {
                    isResolving = false
                }
            }
            do {
                let resultURL = try await workspace.resolveCloudConflict(
                    item,
                    strategy: strategy,
                    canMutate: {
                        !Task.isCancelled
                            && generation == actionGeneration
                            && !isContentProtected
                            && LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot)
                    }
                )
                guard generation == actionGeneration,
                      !Task.isCancelled,
                      !isContentProtected,
                      LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
                    if isContentProtected || !LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) {
                        clearLoadedDiffState()
                    }
                    return
                }
                if strategy == .keepBoth, let keptURL = resultURL {
                    appLock.inheritLockIfAnySourceLocked(
                        sourceURLs: [originalURL, item.url].compactMap { $0 },
                        destinationURL: keptURL
                    )
                }
                if case .keepConflictCopyAndArchiveCurrent = strategy {
                    onReplacedOriginal?()
                }
                onResolved?(message)
                dismiss()
            } catch IPadWorkspaceMaintenanceService.ConflictResolutionError.aborted {
                guard generation == actionGeneration else { return }
                if isContentProtected || !LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) {
                    clearLoadedDiffState()
                }
            } catch {
                guard generation == actionGeneration else { return }
                if isContentProtected || !LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) {
                    clearLoadedDiffState()
                } else if !Task.isCancelled {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
