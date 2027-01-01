import LeafspanShared
import SwiftUI

typealias IPadShortNotesMutationGate = LeafspanShortNotesMutationGate

typealias IPadShortNotesFeedFilter = LeafspanShortNotesFilter

enum IPadShortNotesFeedFilterPolicy {
    static func topTags(from notes: [LeafspanShortNote], limit: Int = 8) -> [String] {
        LeafspanShortNotesFilter.topTags(from: notes, limit: limit)
    }

    static func filter(
        _ notes: [LeafspanShortNote],
        by filter: IPadShortNotesFeedFilter
    ) -> [LeafspanShortNote] {
        LeafspanShortNotesFilter.filter(notes, by: filter)
    }

    static func reconciledFilter(
        _ current: IPadShortNotesFeedFilter,
        for notes: [LeafspanShortNote]
    ) -> IPadShortNotesFeedFilter {
        LeafspanShortNotesFilter.reconciled(current, for: notes)
    }

    static func filterForEnteringMerge(
        current: IPadShortNotesFeedFilter,
        notes: [LeafspanShortNote]
    ) -> IPadShortNotesFeedFilter {
        LeafspanShortNotesFilter.filterForEnteringMerge(current: current, notes: notes)
    }

    static func matchesTag(_ filter: IPadShortNotesFeedFilter, tag: String) -> Bool {
        LeafspanShortNotesFilter.matchesTag(filter, tag: tag)
    }
}

struct IPadShortNotesFeedView: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController

    let isCompact: Bool
    var isBatchSelecting: Bool = false
    var selectedDocumentIDs: Set<String> = []
    @Binding var activeFilter: IPadShortNotesFeedFilter
    var onToggleBatchSelection: ((LeafspanDocument) -> Void)? = nil
    let onOpenDocument: (LeafspanDocument) -> Void
    let onQuickCapture: (_ voice: Bool) -> Void
    let onShowToast: (String) -> Void

    @State private var isSelectingForMerge = false
    @State private var mergeSelection: Set<URL> = []
    @State private var showsLegacyMigrationBanner = false
    @State private var mutationGate = IPadShortNotesMutationGate()

    private static let dateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    private var metadataVisibleNotes: [LeafspanShortNote] {
        IPadLockedNotePrivacyPolicy.visibleShortNotesForMetadata(
            workspace.shortNotes,
            workspaceRoot: workspace.root,
            protectedPaths: appLock.contentProtectedNotePaths
        )
    }

    private var availableTags: [String] {
        IPadShortNotesFeedFilterPolicy.topTags(from: metadataVisibleNotes, limit: 8)
    }

    private var hasPinnedNotes: Bool {
        metadataVisibleNotes.contains(where: \.isPinned)
    }

    private var hasVoiceNotes: Bool {
        metadataVisibleNotes.contains { $0.source?.hasPrefix("voice") == true }
    }

    private var filteredShortNotes: [LeafspanShortNote] {
        IPadLockedNotePrivacyPolicy.filterShortNotes(
            workspace.shortNotes,
            by: activeFilter,
            workspaceRoot: workspace.root,
            protectedPaths: appLock.contentProtectedNotePaths
        )
    }

    private var visibleShortNoteURLs: Set<URL> {
        Set(filteredShortNotes.compactMap { documentForNote($0)?.url.standardizedFileURL })
    }

    private var showsFilterBar: Bool {
        !isBatchSelecting && !isSelectingForMerge && !workspace.shortNotes.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if isSelectingForMerge {
                mergeActionBar
                    .padding(.horizontal, isCompact ? 16 : 24)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
            } else if showsFilterBar {
                filterAndActionBar
                    .padding(.horizontal, isCompact ? 16 : 24)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if showsLegacyMigrationBanner {
                        legacyMigrationBanner
                    }

                    if workspace.evictedShortNotesCount > 0 {
                        evictedCloudBanner
                    }

                    if workspace.shortNotes.isEmpty {
                        emptyStateView
                    } else if filteredShortNotes.isEmpty {
                        filteredEmptyStateView
                    } else {
                        ForEach(filteredShortNotes) { note in
                            shortNoteCard(note)
                        }
                    }
                }
                .padding(.horizontal, isCompact ? 16 : 24)
                .padding(.top, showsFilterBar ? 8 : 14)
                .padding(.bottom, (isCompact || isBatchSelecting) ? 88 : 24)
            }
        }
        .background(appearance.theme.canvas)
        .onChange(of: isBatchSelecting) { _, selecting in
            if IPadLibraryFeedControlsPolicy.shouldClearMergeSelection(isBatchSelecting: selecting) {
                isSelectingForMerge = false
                mergeSelection.removeAll()
            }
        }
        .task(id: workspace.root) {
            let root = workspace.root
            let hasLegacy = await Task.detached(priority: .utility) {
                IPadShortNoteService.hasLegacyQuickCapture(in: root)
            }.value
            if !Task.isCancelled {
                showsLegacyMigrationBanner = hasLegacy
            }
        }
        .onAppear {
            reconcileActiveFilter()
        }
        .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
            reconcileActiveFilter()
            reconcileMergeSelection()
        }
        .onChange(of: activeFilter) { _, _ in
            reconcileMergeSelection()
        }
        .onChange(of: workspace.shortNotes) { _, _ in
            reconcileActiveFilter()
            reconcileMergeSelection()
        }
    }

    private var filterAndActionBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterChip(title: String(localized: "All"), isSelected: activeFilter == .all) {
                        activeFilter = .all
                    }
                    if hasPinnedNotes {
                        filterChip(
                            title: String(localized: "Pinned"),
                            systemImage: "pin.fill",
                            isSelected: activeFilter == .pinned
                        ) {
                            activeFilter = activeFilter == .pinned ? .all : .pinned
                        }
                    }
                    if hasVoiceNotes {
                        filterChip(
                            title: String(localized: "Voice"),
                            systemImage: "waveform",
                            isSelected: activeFilter == .voice
                        ) {
                            activeFilter = activeFilter == .voice ? .all : .voice
                        }
                    }
                    ForEach(availableTags, id: \.self) { tag in
                        let selected = IPadShortNotesFeedFilterPolicy.matchesTag(activeFilter, tag: tag)
                        filterChip(
                            title: "#\(tag)",
                            isSelected: selected
                        ) {
                            activeFilter = selected ? .all : .tag(tag)
                        }
                    }
                }
            }

            if workspace.shortNotes.count >= 2 {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        activeFilter = IPadLockedNotePrivacyPolicy.shortNoteFilterForEnteringMerge(
                            current: activeFilter,
                            notes: workspace.shortNotes,
                            workspaceRoot: workspace.root,
                            protectedPaths: appLock.contentProtectedNotePaths
                        )
                        isSelectingForMerge = true
                        mergeSelection.removeAll()
                    }
                } label: {
                    Label(String(localized: "Merge"), systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule(style: .continuous).fill(appearance.theme.surface))
                        .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.shortNotes.startMerge")
            }
        }
    }

    private func filterChip(
        title: String,
        systemImage: String? = nil,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? Color.white : appearance.theme.secondaryInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? appearance.theme.accent : appearance.theme.surface)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isSelected ? Color.clear : appearance.theme.hairline, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
    }

    private var filteredEmptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(appearance.theme.mutedInk)
            Text(String(localized: "No matching short notes"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(appearance.theme.ink)
            Button(String(localized: "Clear Filter")) {
                activeFilter = .all
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("leafspan.shortNotes.clearFilter")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }

    private var legacyMigrationBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(appearance.theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Legacy Quick Capture.md found"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                Text(String(localized: "Convert entries into individual Short Notes for widgets and pinning."))
                    .font(.caption)
                    .foregroundStyle(appearance.theme.secondaryInk)
            }
            Spacer(minLength: 8)
            Button(String(localized: "Migrate")) {
                guard let root = workspace.root, mutationGate.beginLegacyMigration() else { return }
                let expectedRoot = root.standardizedFileURL
                Task {
                    defer { mutationGate.endLegacyMigration() }
                    do {
                        let count = try await Task.detached(priority: .userInitiated) {
                            try IPadShortNoteService.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: root)
                        }.value
                        guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
                        if count > 0 {
                            showsLegacyMigrationBanner = false
                            workspace.refresh()
                            onShowToast(String(format: String(localized: "Migrated %d short notes"), count))
                        }
                    } catch {
                        guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
                        workspace.errorMessage = error.localizedDescription
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(mutationGate.isMigratingLegacy)
            .accessibilityIdentifier("leafspan.shortNotes.migrateLegacy")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
    }

    private var evictedCloudBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "icloud.and.arrow.down")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.orange)
            Text(String(format: String(localized: "%d short notes are in iCloud and not yet downloaded."), workspace.evictedShortNotesCount))
                .font(.caption)
                .foregroundStyle(appearance.theme.ink)
            Spacer(minLength: 8)
            Button(String(localized: "Download")) {
                guard let root = workspace.root else { return }
                let expectedRoot = root.standardizedFileURL
                let folder = root.appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
                Task {
                    let result = await Task.detached(priority: .userInitiated) {
                        LeafspanCloudFileInspector.startDownloadingEvictedItemsDetailed(under: folder)
                    }.value
                    guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
                    workspace.refresh()
                    if let firstError = result.failedItems.first?.message {
                        workspace.errorMessage = firstError
                    } else if result.requestedCount > 0 {
                        onShowToast(String(format: String(localized: "Requested iCloud download for %d short notes."), result.requestedCount))
                    } else {
                        onShowToast(String(localized: "No downloadable iCloud placeholders found."))
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("leafspan.shortNotes.downloadEvicted")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(appearance.theme.accent)
                .frame(width: 56, height: 56)
                .background(Circle().fill(appearance.theme.selectionFill))

            Text(String(localized: "No Short Notes Yet"))
                .font(.headline)
                .foregroundStyle(appearance.theme.ink)

            Text(String(localized: "Capture fleeting thoughts, quotes, or voice memos in one tap. Pin favorites to your Home Screen widget or promote them to long notes anytime."))
                .font(.subheadline)
                .foregroundStyle(appearance.theme.secondaryInk)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            HStack(spacing: 10) {
                Button {
                    onQuickCapture(false)
                } label: {
                    Label(String(localized: "Quick Note"), systemImage: "square.and.pencil")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("leafspan.shortNotes.emptyQuickNote")

                Button {
                    onQuickCapture(true)
                } label: {
                    Label(String(localized: "Voice Note"), systemImage: "mic.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("leafspan.shortNotes.emptyVoiceNote")
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private var mergeActionBar: some View {
        HStack(spacing: 10) {
            Button(String(localized: "Cancel")) {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isSelectingForMerge = false
                    mergeSelection.removeAll()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("leafspan.shortNotes.mergeCancel")

            Text(String(format: String(localized: "%d selected"), mergeSelection.count))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(appearance.theme.secondaryInk)

            Spacer(minLength: 8)

            Button {
                mergeSelectedShortNotes()
            } label: {
                Label(String(localized: "Merge into Long Note"), systemImage: "doc.on.doc")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(mergeSelection.count < 2 || mutationGate.isMerging)
            .accessibilityIdentifier("leafspan.shortNotes.mergeConfirm")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(appearance.theme.accent.opacity(0.3), lineWidth: 0.75))
    }

    private func handleCardTap(_ doc: LeafspanDocument?) {
        guard let doc else { return }
        switch IPadLibraryFeedControlsPolicy.tapBehavior(
            isBatchSelecting: isBatchSelecting,
            isMergeSelecting: isSelectingForMerge
        ) {
        case .toggleBatchSelection:
            onToggleBatchSelection?(doc)
        case .toggleMergeSelection:
            toggleMergeSelection(doc.url)
        case .openDocument:
            onOpenDocument(doc)
        }
    }

    private func performGuardedItemUnlock(
        for doc: LeafspanDocument,
        action: @escaping @MainActor (URL?) -> Void
    ) {
        let expectedRoot = workspace.root?.standardizedFileURL
        appLock.performAfterUnlock(
            forDocuments: [doc],
            batchReason: String(localized: "Unlock Leafspan to view your notes."),
            onDenied: { errorMessage in
                if let errorMessage, !errorMessage.isEmpty { onShowToast(errorMessage) }
            }
        ) {
            guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                  mutationGate.beginItemMutation(doc.url) else { return }
            action(expectedRoot)
        }
    }

    private func performTogglePin(for doc: LeafspanDocument) {
        let wasProtected = appLock.isNoteContentProtected(doc.url)
        performGuardedItemUnlock(for: doc) { expectedRoot in
            let authorizedEpoch = appLock.protectionEpoch
            Task {
                defer { mutationGate.endItemMutation(doc.url) }
                do {
                    let pinned = try await IPadShortNoteService.togglePinSerialized(at: doc.url)
                    guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                          !appLock.isLocked,
                          appLock.protectionEpoch == authorizedEpoch,
                          (wasProtected || !appLock.isNoteContentProtected(doc.url)) else { return }
                    workspace.refreshShortNotes()
                    onShowToast(pinned ? String(localized: "Pinned to Widget") : String(localized: "Unpinned"))
                } catch is CancellationError {
                    return
                } catch {
                    guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                          !appLock.isLocked,
                          appLock.protectionEpoch == authorizedEpoch,
                          (wasProtected || !appLock.isNoteContentProtected(doc.url)) else { return }
                    workspace.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func performPromote(for doc: LeafspanDocument) {
        let wasProtected = appLock.isNoteContentProtected(doc.url)
        performGuardedItemUnlock(for: doc) { expectedRoot in
            let authorizedEpoch = appLock.protectionEpoch
            Task {
                defer { mutationGate.endItemMutation(doc.url) }
                let priorError = workspace.errorMessage
                guard let promotedDoc = await workspace.promoteShortNote(
                    doc,
                    selectImmediately: false,
                    appLock: appLock,
                    wasOneShotAuthorized: wasProtected,
                    authorizedEpoch: authorizedEpoch
                ), LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
                mergeSelection.remove(doc.url.standardizedFileURL)
                guard !appLock.isNoteContentProtected(doc.url),
                      !appLock.isNoteContentProtected(promotedDoc.url) else { return }
                if workspace.errorMessage == priorError {
                    onShowToast(String(localized: "Promoted to Long Note"))
                }
                onOpenDocument(promotedDoc)
            }
        }
    }

    private func shortNoteCard(_ note: LeafspanShortNote) -> some View {
        let doc = documentForNote(note)
        let isProtected = IPadLockedNotePrivacyPolicy.isShortNoteProtected(
            note,
            workspaceRoot: workspace.root,
            protectedPaths: appLock.contentProtectedNotePaths
        )
        let isSelectedForBatch = isBatchSelecting && (doc.map { selectedDocumentIDs.contains($0.id) } ?? false)
        let isSelectedForMerge = !isBatchSelecting && (doc.map { mergeSelection.contains($0.url.standardizedFileURL) } ?? false)
        let showSelectionIndicator = isBatchSelecting || isSelectingForMerge
        let isSelected = isBatchSelecting ? isSelectedForBatch : isSelectedForMerge
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                handleCardTap(doc)
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    if showSelectionIndicator {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18))
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.mutedInk)
                            .padding(.top, 1)
                    }
                    if isProtected {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(appearance.theme.accent)
                            Text(String(localized: "This Note is Locked"))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(appearance.theme.secondaryInk)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(note.previewText.isEmpty ? note.title : note.previewText)
                            .font(.body)
                            .foregroundStyle(appearance.theme.ink)
                            .lineLimit(4)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.shortNotes.card.\(doc?.url.lastPathComponent ?? note.id)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityRemoveTraits(isSelected ? [] : .isSelected)

            shortNoteCardFooter(note: note, doc: doc, isProtected: isProtected, showSelectionIndicator: showSelectionIndicator)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.surface))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder((isSelected || note.isPinned) ? appearance.theme.accent.opacity(isSelected ? 0.65 : 0.35) : appearance.theme.hairline, lineWidth: isSelected ? 1.25 : 0.75)
        )
        .contextMenu {
            if let doc {
                shortNoteContextMenu(note: note, doc: doc)
            }
        }
    }

    private func shortNoteCardFooter(
        note: LeafspanShortNote,
        doc: LeafspanDocument?,
        isProtected: Bool,
        showSelectionIndicator: Bool
    ) -> some View {
        HStack(spacing: 8) {
            if !isProtected && note.isPinned {
                Label(String(localized: "Pinned"), systemImage: "pin.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(appearance.theme.accent)
            }
            if !isProtected && note.source?.hasPrefix("voice") == true {
                Image(systemName: "waveform")
                    .font(.caption2)
                    .foregroundStyle(appearance.theme.mutedInk)
                    .accessibilityLabel(String(localized: "Voice"))
            }
            Text(Self.dateFormatter.localizedString(for: note.createdAt, relativeTo: Date()))
                .font(.caption2)
                .foregroundStyle(appearance.theme.mutedInk)

            Spacer(minLength: 4)

            if !isProtected && !note.tags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(note.tags.prefix(2), id: \.self) { tag in
                        if showSelectionIndicator {
                            Text("#\(tag)")
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .foregroundStyle(appearance.theme.secondaryInk)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(appearance.theme.canvas))
                        } else {
                            let isTagActive = IPadShortNotesFeedFilterPolicy.matchesTag(activeFilter, tag: tag)
                            Button {
                                activeFilter = isTagActive ? .all : .tag(tag)
                            } label: {
                                Text("#\(tag)")
                                    .font(.caption2.weight(isTagActive ? .semibold : .medium))
                                    .lineLimit(1)
                                    .foregroundStyle(isTagActive ? Color.white : appearance.theme.secondaryInk)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(isTagActive ? appearance.theme.accent : appearance.theme.canvas))
                                    .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(format: String(localized: "Filter by tag %@"), tag))
                        }
                    }
                }
            }

            if !showSelectionIndicator, let doc {
                let isItemBusy = mutationGate.isItemInFlight(doc.url)
                HStack(spacing: 0) {
                    Button {
                        performTogglePin(for: doc)
                    } label: {
                        Image(systemName: note.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(note.isPinned ? appearance.theme.accent : appearance.theme.mutedInk)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isItemBusy)
                    .accessibilityLabel(note.isPinned ? String(localized: "Unpin") : String(localized: "Pin to Widget"))
                    .accessibilityIdentifier("leafspan.shortNotes.pin.\(doc.url.lastPathComponent)")

                    Button {
                        performPromote(for: doc)
                    } label: {
                        Image(systemName: "arrow.up.doc")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(appearance.theme.mutedInk)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isItemBusy)
                    .accessibilityLabel(String(localized: "Promote to Long Note"))
                    .accessibilityIdentifier("leafspan.shortNotes.promote.\(doc.url.lastPathComponent)")
                }
            }
        }
    }

    @ViewBuilder
    private func shortNoteContextMenu(note: LeafspanShortNote, doc: LeafspanDocument) -> some View {
        let isItemBusy = mutationGate.isItemInFlight(doc.url)
        Button {
            performTogglePin(for: doc)
        } label: {
            Label(
                note.isPinned ? String(localized: "Unpin") : String(localized: "Pin to Widget"),
                systemImage: note.isPinned ? "pin.slash" : "pin"
            )
        }
        .disabled(isItemBusy)

        Button {
            performPromote(for: doc)
        } label: {
            Label(String(localized: "Promote to Long Note"), systemImage: "arrow.up.doc")
        }
        .disabled(isItemBusy)

        if IPadLibraryFeedControlsPolicy.allowsMergeSelectionContextMenu(
            isBatchSelecting: isBatchSelecting,
            shortNotesCount: workspace.shortNotes.count
        ) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    activeFilter = IPadLockedNotePrivacyPolicy.shortNoteFilterForEnteringMerge(
                        current: activeFilter,
                        notes: workspace.shortNotes,
                        workspaceRoot: workspace.root,
                        protectedPaths: appLock.contentProtectedNotePaths
                    )
                    isSelectingForMerge = true
                    toggleMergeSelection(doc.url)
                }
            } label: {
                Label(String(localized: "Select to Merge"), systemImage: "doc.on.doc")
            }
        }

        Divider()

        Button(role: .destructive) {
            performGuardedItemUnlock(for: doc) { _ in
                defer { mutationGate.endItemMutation(doc.url) }
                if workspace.deleteDocument(doc) {
                    mergeSelection.remove(doc.url.standardizedFileURL)
                    onShowToast(String(localized: "Moved to Recently Deleted"))
                }
            }
        } label: {
            Label(String(localized: "Delete"), systemImage: "trash")
        }
        .disabled(isItemBusy)
    }

    private func toggleMergeSelection(_ url: URL) {
        let key = url.standardizedFileURL
        if mergeSelection.contains(key) {
            mergeSelection.remove(key)
        } else {
            mergeSelection.insert(key)
        }
    }

    private func mergeSelectedShortNotes() {
        guard let root = workspace.root, mergeSelection.count >= 2 else { return }
        let rootStd = root.standardizedFileURL
        let selectedDocs = filteredShortNotes
            .compactMap { documentForNote($0) }
            .filter { mergeSelection.contains($0.url.standardizedFileURL) }
        let orderedURLs = selectedDocs.map(\.url)
        guard orderedURLs.count >= 2 else { return }
        appLock.performAfterUnlock(
            forDocuments: selectedDocs,
            batchReason: String(localized: "Unlock Leafspan to view your notes."),
            onDenied: { errorMessage in
                guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, rootStd),
                      let errorMessage, !errorMessage.isEmpty else { return }
                workspace.errorMessage = errorMessage
            }
        ) {
            guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, rootStd),
                  mutationGate.beginMerge() else { return }
            let title = String(localized: "Short Notes Synthesis")
            Task {
                defer { mutationGate.endMerge() }
                do {
                    let outcome = try await IPadShortNoteService.performMergeToLongNote(
                        urls: orderedURLs,
                        title: title,
                        workspaceRoot: rootStd,
                        workspace: workspace,
                        appLock: appLock
                    )
                    guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, rootStd) else { return }
                    let mergedDoc = LeafspanDocument(url: outcome.url, kind: .markdown, modifiedAt: Date())
                    isSelectingForMerge = false
                    mergeSelection.removeAll()
                    onShowToast(String(localized: "Merged into Long Note"))
                    if outcome.shouldOpenImmediately {
                        onOpenDocument(workspace.document(at: outcome.url) ?? mergedDoc)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, rootStd) else { return }
                    workspace.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func reconcileActiveFilter() {
        if isSelectingForMerge {
            activeFilter = IPadLockedNotePrivacyPolicy.shortNoteFilterForEnteringMerge(
                current: activeFilter,
                notes: workspace.shortNotes,
                workspaceRoot: workspace.root,
                protectedPaths: appLock.contentProtectedNotePaths
            )
        } else {
            activeFilter = IPadLockedNotePrivacyPolicy.reconciledShortNoteFilter(
                activeFilter,
                for: workspace.shortNotes,
                workspaceRoot: workspace.root,
                protectedPaths: appLock.contentProtectedNotePaths
            )
        }
    }

    private func reconcileMergeSelection() {
        guard isSelectingForMerge else { return }
        let visibleURLs = visibleShortNoteURLs
        mergeSelection = IPadLibraryFeedControlsPolicy.prunedMergeSelection(
            mergeSelection,
            visibleURLs: visibleURLs
        )
        if IPadLibraryFeedControlsPolicy.shouldExitMergeSelection(
            isMergeSelecting: isSelectingForMerge,
            visibleCount: visibleURLs.count
        ) {
            isSelectingForMerge = false
            mergeSelection.removeAll()
        }
    }

    static func resolveDocument(
        for note: LeafspanShortNote,
        workspaceRoot: URL?,
        lookup: (URL) -> LeafspanDocument?,
        candidates: [LeafspanDocument]
    ) -> LeafspanDocument? {
        guard let root = workspaceRoot else { return nil }
        let targetURL = root.appendingPathComponent(note.relativePath)
        if let exact = lookup(targetURL) {
            return exact
        }
        return candidates.first { LeafspanWorkspacePathUtilities.isSamePath($0.url, targetURL) }
    }

    private func documentForNote(_ note: LeafspanShortNote) -> LeafspanDocument? {
        Self.resolveDocument(
            for: note,
            workspaceRoot: workspace.root,
            lookup: workspace.document(at:),
            candidates: workspace.shortNoteDocuments
        )
    }
}
