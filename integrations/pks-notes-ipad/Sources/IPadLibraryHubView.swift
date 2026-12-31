import LeafspanShared
import SwiftUI

struct IPadLibraryHubView: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let onOpenDocument: (LeafspanDocument) -> Void
    let onCreateNote: (URL?) -> Void
    let onCreateHandwritten: (URL?) -> Void
    let onCreateMindMap: (URL?) -> Void
    let onCreateFolder: (URL?) -> Void
    let onCreateStarterGuide: (URL?) -> Void
    let onImportFile: (URL?) -> Void
    let onRenameDocument: (LeafspanDocument) -> Void
    let onDeleteDocument: (LeafspanDocument) -> Void
    let onShowProPaywall: () -> Void

    @State private var selectedSection: IPadLibrarySection = UIDevice.current.userInterfaceIdiom == .phone ? .recent : .all
    @State private var selectedTag: String? = nil
    @State private var selectedFrontmatterFilter: LeafspanFrontmatterFilter? = nil
    @State private var showsAllTagsSheet = false
    @State private var folderStack: [LeafspanDocument] = []
    @State private var showsAppearancePopover = false
    private struct QuickCapturePresentation: Identifiable {
        let id = UUID()
        let initialVoiceMode: Bool
    }
    @State private var quickCapturePresentation: QuickCapturePresentation?
    @State private var tagEditorTarget: IPadLibraryTagEditorTarget? = nil
    @State private var showsFeatureGuide = false
    @State private var showsCloudConflictsSheet = false
    @State private var pendingPaywallAfterFeatureGuide = false
    @State private var isCompactSearchExpanded = false
    @State private var cachedDisplayedItems: [LeafspanDocument] = []
    @State private var visibleLimit: Int = 24
    @State private var searchVisibleLimit: Int = 20
    @State private var isSelecting = false
    @State private var selectedDocumentIDs: Set<String> = []
    @State private var shortNotesFilter: IPadShortNotesFeedFilter = .all
    @State private var lockPrivacyRevision: UInt64 = 0
    @State private var showsBatchDeleteAlert = false
    @State private var shelfToastMessage: String?
    @State private var shelfToastTask: Task<Void, Never>?
    @State private var isShelfDropTargeted = false
    @AppStorage("leafspan.ipad.libraryDisplayMode") private var displayModeRaw = IPadLibraryDisplayMode.grid.rawValue
    @AppStorage("leafspan.ipad.librarySortOrder") private var sortOrderRaw = IPadLibrarySortOrder.name.rawValue

    private var sortOrder: IPadLibrarySortOrder {
        IPadLibrarySortOrder(rawValue: sortOrderRaw) ?? .name
    }

    private var displayMode: IPadLibraryDisplayMode {
        IPadLibraryDisplayMode(rawValue: displayModeRaw) ?? .grid
    }
    private var initialBatchSize: Int {
        displayMode == .grid ? 24 : 30
    }
    private var isSearchActive: Bool {
        !workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var isCompact: Bool { horizontalSizeClass == .compact }

    private var currentFolder: LeafspanDocument? {
        IPadLibraryFeedControlsPolicy.effectiveCurrentFolder(
            section: selectedSection,
            selectedTag: selectedTag,
            selectedFrontmatterFilter: selectedFrontmatterFilter,
            folderStack: folderStack
        )
    }

    private var isShortNotesFeedActive: Bool {
        IPadLibraryFeedControlsPolicy.isShortNotesFeedActive(
            section: selectedSection,
            selectedTag: selectedTag,
            selectedFrontmatterFilter: selectedFrontmatterFilter,
            currentFolder: currentFolder,
            isSearchActive: isSearchActive
        )
    }

    private var shortNotesFilterCacheKey: String {
        guard isShortNotesFeedActive else { return "" }
        switch shortNotesFilter {
        case .all: return "all"
        case .pinned: return "pinned"
        case .voice: return "voice"
        case .tag(let tag): return "tag:\(tag.lowercased())"
        }
    }

    private var listCacheKey: String {
        let folderKey = currentFolder?.id ?? ""
        let tagKey = (selectedTag ?? "") + "|" + (selectedFrontmatterFilter.map { "\($0.key):\($0.value ?? "*")" } ?? "")
        let lockKey = selectedSection == .shortNotes ? String(lockPrivacyRevision) : ""
        return "\(workspace.libraryRevision)|\(selectedSection.rawValue)|\(tagKey)|\(folderKey)|\(sortOrderRaw)|\(shortNotesFilterCacheKey)|\(lockKey)"
    }

    private var navigationScopeKey: String {
        let folderKey = currentFolder?.id ?? ""
        let tagKey = (selectedTag ?? "") + "|" + (selectedFrontmatterFilter.map { "\($0.key):\($0.value ?? "*")" } ?? "")
        return "\(selectedSection.rawValue)|\(tagKey)|\(folderKey)|\(sortOrderRaw)|\(displayModeRaw)"
    }

    private var visibleItems: ArraySlice<LeafspanDocument> {
        cachedDisplayedItems.prefix(visibleLimit)
    }

    private var hasMoreItems: Bool {
        visibleLimit < cachedDisplayedItems.count
    }

    private var selectedDocuments: [LeafspanDocument] {
        guard !selectedDocumentIDs.isEmpty else { return [] }
        return cachedDisplayedItems.filter { selectedDocumentIDs.contains($0.id) }
    }

    private var selectedOpenableDocuments: [LeafspanDocument] {
        selectedDocuments.filter { $0.kind.opensInsideLeafspan }
    }

    private var allSelectedAreFavorites: Bool {
        let openable = selectedOpenableDocuments
        return !openable.isEmpty && openable.allSatisfy { workspace.isFavorite($0) }
    }

    private func toggleSelection(for item: LeafspanDocument) {
        if selectedDocumentIDs.contains(item.id) {
            selectedDocumentIDs.remove(item.id)
        } else {
            selectedDocumentIDs.insert(item.id)
        }
    }

    private func exitSelectionMode() {
        withAnimation(.easeInOut(duration: 0.18)) {
            isSelecting = false
            selectedDocumentIDs.removeAll()
        }
    }

    private func toggleSelectionMode() {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            if isSelecting {
                isSelecting = false
                selectedDocumentIDs.removeAll()
            } else {
                isSelecting = true
            }
        }
    }

    private func showShelfToast(_ message: String) {
        shelfToastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.18)) { shelfToastMessage = message }
        shelfToastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) { shelfToastMessage = nil }
        }
    }

    private func handleHoldVoiceCaptured(_ spoken: String) {
        let trimmed = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showShelfToast(String(localized: "No speech detected"))
            return
        }
        guard let targetDir = currentFolder?.url ?? workspace.root else { return }
        let root = workspace.root
        let expectedRoot = root?.standardizedFileURL
        Task {
            do {
                _ = try await IPadShortNoteService.createQuickCaptureDocumentAsync(
                    body: trimmed, title: "", tags: [],
                    targetDirectory: targetDir, workspaceRoot: root, source: "voice-hold"
                )
                guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
                workspace.refresh()
                showShelfToast(String(localized: "Saved Voice Note"))
            } catch {
                guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
                workspace.errorMessage = error.localizedDescription
            }
        }
    }

    private func handleQuickCapture(
        text: String,
        title: String,
        tags: [String],
        openAfterSave: Bool,
        source: String?
    ) {
        let trimmedBody = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty, let targetDir = currentFolder?.url ?? workspace.root else { return }
        let root = workspace.root
        let expectedRoot = root?.standardizedFileURL
        Task {
            do {
                let result = try await IPadShortNoteService.createQuickCaptureDocumentAsync(
                    body: trimmedBody, title: title, tags: tags,
                    targetDirectory: targetDir, workspaceRoot: root, source: source
                )
                guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
                let doc = LeafspanDocument(url: result.url, kind: .markdown, modifiedAt: Date())
                workspace.refresh(selecting: openAfterSave ? result.url : nil)
                if openAfterSave { onOpenDocument(doc) } else { showShelfToast(result.isShortNote ? String(localized: "Saved Short Note") : String(localized: "Saved Note")) }
            } catch {
                guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
                workspace.errorMessage = error.localizedDescription
            }
        }
    }

    private func consumeLibraryDeepLinkIfPending() {
        guard let action = platform.pendingDeepLinkAction else { return }
        switch action {
        case .quickCapture:
            quickCapturePresentation = QuickCapturePresentation(initialVoiceMode: false); platform.pendingDeepLinkAction = nil
        case .voiceCapture:
            quickCapturePresentation = QuickCapturePresentation(initialVoiceMode: true); platform.pendingDeepLinkAction = nil
        case .shortNotes:
            selectSection(.shortNotes); platform.pendingDeepLinkAction = nil
        case .openDocument:
            break
        }
    }

    private func baseItems(for section: IPadLibrarySection, folder: LeafspanDocument?) -> [LeafspanDocument] {
        if let selectedTag {
            return workspace.documents(matchingTag: selectedTag)
        }
        if let selectedFrontmatterFilter {
            return IPadFrontmatterFilterMatcher.documents(matching: selectedFrontmatterFilter, in: workspace, protectedPaths: appLock.contentProtectedNotePaths)
        }
        if let folder {
            return workspace.document(at: folder.url)?.children ?? folder.children
        }
        switch section {
        case .all: return workspace.documents
        case .recent: return workspace.recentDocuments
        case .favorites: return workspace.favoriteDocuments
        case .shortNotes:
            return IPadLibraryFeedControlsPolicy.displayedShortNoteDocuments(
                notes: workspace.shortNotes,
                documents: workspace.shortNoteDocuments,
                filter: shortNotesFilter,
                workspaceRoot: workspace.root,
                protectedPaths: appLock.contentProtectedNotePaths
            )
        case .notes: return workspace.markdownDocuments
        case .handwritten: return workspace.handwrittenDocuments
        case .pdfs: return workspace.pdfDocuments
        case .mindMaps: return workspace.mindMapDocuments
        }
    }

    private func baseItemsForCurrentScope() -> [LeafspanDocument] {
        baseItems(for: selectedSection, folder: currentFolder)
    }

    private func selectSection(_ section: IPadLibrarySection) {
        if isSearchActive { workspace.updateSearch("") }
        guard selectedSection != section || selectedTag != nil || selectedFrontmatterFilter != nil || !folderStack.isEmpty else { return }
        selectedTag = nil
        selectedFrontmatterFilter = nil
        selectedSection = section
        if section != .shortNotes {
            shortNotesFilter = .all
        }
        folderStack = []
        visibleLimit = initialBatchSize
        let base = baseItems(for: section, folder: nil)
        if IPadLibraryFeedControlsPolicy.shouldPreserveNativeOrder(section: section, selectedTag: nil) || sortOrder == .name {
            cachedDisplayedItems = base
        } else if base.count <= 80 {
            cachedDisplayedItems = IPadLibraryDocumentSorter.sort(base, by: sortOrder, modificationDates: workspace.modificationDates)
        }
    }

    private func selectTag(_ tag: String) {
        if isSearchActive { workspace.updateSearch("") }
        selectedFrontmatterFilter = nil
        if selectedTag == tag {
            selectedTag = nil
        } else {
            selectedTag = tag
            folderStack = []
        }
        visibleLimit = initialBatchSize
        let base = baseItemsForCurrentScope()
        if sortOrder == .name {
            cachedDisplayedItems = base
        } else if base.count <= 80 {
            cachedDisplayedItems = IPadLibraryDocumentSorter.sort(base, by: sortOrder, modificationDates: workspace.modificationDates)
        }
    }

    private func recomputeDisplayedItems() async {
        let base = baseItemsForCurrentScope()
        if IPadLibraryFeedControlsPolicy.shouldPreserveNativeOrder(
            section: selectedSection,
            selectedTag: selectedTag,
            selectedFrontmatterFilter: selectedFrontmatterFilter
        )
            || sortOrder == .name {
            cachedDisplayedItems = base
            return
        }
        let order = sortOrder
        let mtimes = workspace.modificationDates
        if base.count <= 80 {
            cachedDisplayedItems = IPadLibraryDocumentSorter.sort(base, by: order, modificationDates: mtimes)
            return
        }
        let sorted = await Task.detached(priority: .userInitiated) {
            IPadLibraryDocumentSorter.sort(base, by: order, modificationDates: mtimes)
        }.value
        if !Task.isCancelled {
            cachedDisplayedItems = sorted
        }
    }

    private func loadNextBatchIfNeeded() {
        guard visibleLimit < cachedDisplayedItems.count else { return }
        visibleLimit = min(cachedDisplayedItems.count, visibleLimit + initialBatchSize)
    }

    var body: some View {
        HStack(spacing: 0) {
            if !isCompact {
                categoryRail
                    .frame(width: 236)
                    .background(appearance.theme.sidebarCanvas)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(appearance.theme.hairline).frame(width: 0.75)
                    }
            }
            mainShelfArea
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .background(appearance.theme.canvas)
                .overlay(alignment: .bottomTrailing) {
                    if isCompact && !isSelecting {
                        IPadLibraryQuickCaptureFAB(
                            onQuickNote: { quickCapturePresentation = QuickCapturePresentation(initialVoiceMode: false) },
                            onVoiceNote: { quickCapturePresentation = QuickCapturePresentation(initialVoiceMode: true) },
                            onHoldVoiceCaptured: handleHoldVoiceCaptured,
                            onNewLongNote: { onCreateNote(currentFolder?.url) },
                            onNewHandwritten: { onCreateHandwritten(currentFolder?.url) }
                        )
                    }
                }
        }
        .sheet(item: $quickCapturePresentation) { presentation in
            IPadQuickCaptureSheet(
                suggestedTags: Array(workspace.tagIndex.tags.prefix(8).map(\.name)),
                initialVoiceMode: presentation.initialVoiceMode,
                onCapture: handleQuickCapture
            )
            .environmentObject(appearance)
        }
        .onAppear {
            consumeLibraryDeepLinkIfPending()
        }
        .onChange(of: platform.pendingDeepLinkAction) { _, _ in
            consumeLibraryDeepLinkIfPending()
        }
        .sheet(
            isPresented: $showsFeatureGuide,
            onDismiss: {
                guard pendingPaywallAfterFeatureGuide else { return }
                pendingPaywallAfterFeatureGuide = false
                onShowProPaywall()
            }
        ) {
            IPadFeatureGuideView(
                onCreateStarterGuide: { onCreateStarterGuide(currentFolder?.url) },
                onShowProPaywall: {
                    pendingPaywallAfterFeatureGuide = true
                    showsFeatureGuide = false
                }
            )
            .environmentObject(appearance)
        }
        .sheet(isPresented: $showsAllTagsSheet) {
            IPadAllTagsSheet(
                selectedTag: selectedTag,
                selectedFrontmatterFilter: selectedFrontmatterFilter,
                onSelectTag: { tag in
                    showsAllTagsSheet = false
                    selectTag(tag)
                },
                onSelectFrontmatter: { filter in
                    showsAllTagsSheet = false
                    if isSearchActive { workspace.updateSearch("") }
                    selectedTag = nil
                    selectedFrontmatterFilter = (selectedFrontmatterFilter == filter) ? nil : filter
                    folderStack = []
                },
                isNoteProtected: { appLock.isNoteContentProtected($0) },
                onVaultTagMutated: { operation, report, summary in
                    selectedTag = LeafspanVaultTagMutator.rewriteSelectedTag(selectedTag, for: operation)
                    if !report.updatedPaths.isEmpty || report.hasWarnings {
                        showShelfToast(summary)
                    }
                }
            )
            .environmentObject(workspace)
            .environmentObject(appearance)
        }
        .sheet(isPresented: $showsCloudConflictsSheet) {
            NavigationStack {
                IPadCloudConflictListView(showsDoneButton: true)
            }
            .environmentObject(appearance)
            .environmentObject(workspace)
            .environmentObject(appLock)
        }
        .sheet(item: $tagEditorTarget) { target in
            IPadFileTagEditorSheet(
                fileURL: target.document.url,
                expectedRoot: target.expectedRoot,
                suggestedWorkspaceTags: workspace.tagIndex.tags.map(\.name),
                authorizedOneShotEpoch: target.oneShotAuthorizationEpoch,
                onSaved: { _ in
                    IPadMarkdownMemoryCache.shared.invalidate(url: target.document.url)
                    guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, target.expectedRoot) else { return }
                    workspace.refresh()
                    showShelfToast(String(localized: "Tags updated"))
                }
            )
            .environmentObject(appearance)
            .environmentObject(workspace)
            .environmentObject(appLock)
            .presentationDetents([.medium, .large])
        }
        .onChange(of: workspace.root) { _, _ in
            folderStack = []
            selectedTag = nil
            selectedFrontmatterFilter = nil
            shortNotesFilter = .all
            tagEditorTarget = nil
            quickCapturePresentation = nil
            showsCloudConflictsSheet = false
            isCompactSearchExpanded = false
            selectedSection = isCompact ? .recent : .all
            visibleLimit = initialBatchSize
            exitSelectionMode()
        }
        .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
            lockPrivacyRevision &+= 1
        }
        .task(id: listCacheKey) {
            await recomputeDisplayedItems()
        }
        .onChange(of: workspace.searchQuery) { _, _ in
            searchVisibleLimit = 20
            if isSelecting { exitSelectionMode() }
        }
        .onChange(of: navigationScopeKey) { _, _ in
            visibleLimit = initialBatchSize
            if isSelecting { exitSelectionMode() }
        }
        .onChange(of: cachedDisplayedItems) { _, items in
            if !selectedDocumentIDs.isEmpty {
                selectedDocumentIDs.formIntersection(Set(items.map(\.id)))
            }
            if IPadLibraryFeedControlsPolicy.shouldExitSelectionMode(
                isSelecting: isSelecting,
                displayedItemsCount: items.count
            ) {
                exitSelectionMode()
            }
        }
        .onChange(of: workspace.libraryRevision) { _, _ in
            if let activeTag = selectedTag, workspace.documents(matchingTag: activeTag).isEmpty {
                selectedTag = nil
            }
            if let activeFilter = selectedFrontmatterFilter,
               IPadFrontmatterFilterMatcher.documents(
                   matching: activeFilter,
                   in: workspace,
                   protectedPaths: appLock.contentProtectedNotePaths
               ).isEmpty {
                selectedFrontmatterFilter = nil
            }
            guard !folderStack.isEmpty else { return }
            let reconciled = folderStack.compactMap { workspace.document(withID: $0.id) }
            if reconciled != folderStack {
                folderStack = reconciled
            }
        }
        .alert(
            String(localized: "Delete Selected Items?"),
            isPresented: $showsBatchDeleteAlert
        ) {
            Button(String(localized: "Cancel"), role: .cancel) {}
            Button(String(localized: "Delete"), role: .destructive) {
                IPadLibraryBatchPolicy.performPartitionedBatchDelete(
                    selectedDocuments,
                    workspace: workspace,
                    appLock: appLock,
                    onProcessedDocumentIDs: { selectedDocumentIDs.subtract($0) },
                    onExitSelectionMode: exitSelectionMode,
                    onShowToast: showShelfToast
                )
            }
        } message: {
            Text(
                selectedDocumentIDs.count == 1
                    ? String(localized: "Move 1 selected item to Recently Deleted? You can restore it from Settings.")
                    : String(format: String(localized: "Move %d selected items to Recently Deleted? You can restore them from Settings."), selectedDocumentIDs.count)
            )
        }
    }

    private var categoryRail: some View {
        IPadLibraryCategoryRail(
            selectedSection: selectedSection,
            selectedTag: selectedTag,
            selectedFrontmatterFilter: selectedFrontmatterFilter,
            isSearchActive: isSearchActive,
            showsAppearancePopover: $showsAppearancePopover,
            onSelectSection: selectSection,
            onSelectTag: selectTag,
            onShowAllTags: { showsAllTagsSheet = true },
            onShowProPaywall: onShowProPaywall,
            onShowFeatureGuide: { showsFeatureGuide = true }
        )
    }

    private var mainShelfArea: some View {
        VStack(spacing: 0) {
            shelfHeader
            if isCompact {
                compactSectionStrip.padding(.bottom, 10)
            }
            Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)

            if !workspace.unresolvedCloudConflicts.isEmpty {
                Button {
                    showsCloudConflictsSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.icloud")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text(String(format: String(localized: "%d cloud conflict(s) need attention"), workspace.unresolvedCloudConflicts.count))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.theme.ink)
                            .lineLimit(1)
                        Spacer()
                        Text(String(localized: "Review"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.theme.accent)
                    }
                    .padding(.horizontal, isCompact ? 16 : 26)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.08))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.library.cloudConflictBanner")
                Rectangle().fill(Color.orange.opacity(0.18)).frame(height: 0.5)
            }

            if isSearchActive {
                searchResultsShelf
            } else if isShortNotesFeedActive {
                IPadShortNotesFeedView(
                    isCompact: isCompact,
                    isBatchSelecting: isSelecting,
                    selectedDocumentIDs: selectedDocumentIDs,
                    activeFilter: $shortNotesFilter,
                    onToggleBatchSelection: { toggleSelection(for: $0) },
                    onOpenDocument: onOpenDocument,
                    onQuickCapture: { voice in
                        quickCapturePresentation = QuickCapturePresentation(initialVoiceMode: voice)
                    },
                    onShowToast: showShelfToast
                )
            } else if workspace.isLoadingWorkspace && cachedDisplayedItems.isEmpty {
                VStack { Spacer(); ProgressView().controlSize(.regular); Spacer() }
                    .frame(maxWidth: .infinity)
            } else if cachedDisplayedItems.isEmpty {
                emptyShelfView
            } else {
                IPadLibraryShelfContent(
                    visibleItems: visibleItems,
                    hasMoreItems: hasMoreItems,
                    visibleCount: min(visibleLimit, cachedDisplayedItems.count),
                    totalCount: cachedDisplayedItems.count,
                    displayMode: displayMode,
                    isCompact: isCompact,
                    isSelecting: isSelecting,
                    selectedDocumentIDs: selectedDocumentIDs,
                    navigationScopeKey: navigationScopeKey,
                    onTapItem: handleItemTap,
                    onDropURLsToFolder: { urls, folder in
                        handleLibraryDrop(urls: urls, onto: folder.url, destinationName: folder.name)
                    },
                    onLoadMore: loadNextBatchIfNeeded,
                    onRefresh: { workspace.refresh() },
                    contextMenuContent: { documentContextMenu(for: $0) }
                )
            }
        }
        .overlay {
            if isShelfDropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(appearance.theme.accent.opacity(0.65), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            handleLibraryDrop(
                urls: urls,
                onto: currentFolder?.url,
                destinationName: currentFolder?.name ?? String(localized: "All Files")
            )
        } isTargeted: { targeted in
            withAnimation(.easeInOut(duration: 0.14)) {
                isShelfDropTargeted = targeted
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if let shelfToastMessage {
                    IPadFloatingGlassPill(cornerRadius: 16) {
                        Text(shelfToastMessage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.theme.ink)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if isSelecting && !isSearchActive {
                    batchActionBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.bottom, isCompact ? 14 : 18)
            .padding(.horizontal, isCompact ? 12 : 16)
        }
    }

    private var shelfHeader: some View {
        IPadLibraryShelfHeader(
            selectedSection: selectedSection,
            selectedTag: selectedTag,
            selectedFrontmatterFilter: selectedFrontmatterFilter,
            folderStack: $folderStack,
            isSearchActive: isSearchActive,
            isCompact: isCompact,
            isSelecting: isSelecting,
            isShortNotesFeedActive: isShortNotesFeedActive,
            displayedItemsCount: cachedDisplayedItems.count,
            sortOrder: sortOrder,
            sortOrderRaw: $sortOrderRaw,
            displayMode: displayMode,
            displayModeRaw: $displayModeRaw,
            isCompactSearchExpanded: $isCompactSearchExpanded,
            showsAppearancePopover: $showsAppearancePopover,
            onSelectTag: selectTag,
            onClearFrontmatterFilter: { selectedFrontmatterFilter = nil },
            onToggleSelectionMode: toggleSelectionMode,
            onCreateNote: onCreateNote,
            onQuickCapture: { quickCapturePresentation = QuickCapturePresentation(initialVoiceMode: false) },
            onVoiceCapture: { quickCapturePresentation = QuickCapturePresentation(initialVoiceMode: true) },
            onCreateHandwritten: onCreateHandwritten,
            onCreateMindMap: onCreateMindMap,
            onCreateFolder: onCreateFolder,
            onCreateStarterGuide: onCreateStarterGuide,
            onImportFile: onImportFile,
            onOpenDocument: onOpenDocument,
            onShowToast: showShelfToast,
            onShowProPaywall: onShowProPaywall,
            onShowFeatureGuide: { showsFeatureGuide = true },
            onDropURLs: handleLibraryDrop
        )
    }

    private func handleLibraryDrop(
        urls: [URL],
        onto targetFolderURL: URL?,
        destinationName: String
    ) -> Bool {
        guard let root = workspace.root, !appLock.isLocked else { return false }
        let destination = targetFolderURL ?? root
        let uniqueURLs = IPadLibraryDropPolicy.deduplicatedURLs(urls)
        var moveDocs: [LeafspanDocument] = []
        var importedCount = 0
        var failedImportCount = 0
        var ignoredCount = 0

        for url in uniqueURLs {
            switch IPadLibraryDropPolicy.classify(
                droppedURL: url,
                destinationFolder: destination,
                workspaceRoot: root
            ) {
            case .move(let sourceURL):
                let doc = workspace.document(at: sourceURL)
                    ?? IPadLibraryDropPolicy.fallbackDocument(for: sourceURL)
                moveDocs.append(doc)
            case .importExternal(let sourceURL):
                if workspace.importDocument(from: sourceURL, inDirectory: destination, selectImmediately: false) != nil {
                    importedCount += 1
                } else {
                    failedImportCount += 1
                }
            case .ignored:
                ignoredCount += 1
            }
        }

        let handled = IPadLibraryBatchPolicy.performPartitionedDropMoves(
            moveDocs: moveDocs,
            importedCount: importedCount,
            destination: destination,
            destinationName: destinationName,
            expectedRoot: root,
            workspace: workspace,
            appLock: appLock,
            onShowToast: showShelfToast
        )
        if !handled,
           let feedback = IPadLibraryDropPolicy.droppedFeedbackToast(
               movedCount: 0,
               importedCount: importedCount,
               failedImportCount: failedImportCount,
               ignoredCount: ignoredCount,
               destinationName: destinationName
           ) {
            showShelfToast(feedback)
        }
        return handled
    }

    private var compactSectionStrip: some View {
        IPadLibraryCompactSectionStrip(
            selectedSection: selectedSection,
            selectedTag: $selectedTag,
            selectedFrontmatterFilter: selectedFrontmatterFilter,
            isSearchActive: isSearchActive,
            onSelectSection: selectSection,
            onSelectTag: selectTag,
            onClearFrontmatterFilter: { selectedFrontmatterFilter = nil },
            onShowAllTags: { showsAllTagsSheet = true }
        )
    }

    private var compactRecentActionStrip: some View {
        IPadLibraryCompactRecentActionStrip(
            onCreateNote: { onCreateNote(nil) },
            onCreateHandwritten: { onCreateHandwritten(nil) },
            onQuickOpen: { platform.requestQuickOpen() }
        )
    }

    private func handleItemTap(_ item: LeafspanDocument) {
        if isSelecting {
            toggleSelection(for: item)
        } else if item.kind == .folder {
            folderStack.append(item)
        } else if item.kind.opensInsideLeafspan {
            onOpenDocument(item)
        }
    }

    private var searchResultsShelf: some View {
        IPadLibrarySearchResultsShelf(
            searchVisibleLimit: $searchVisibleLimit,
            onOpenDocument: onOpenDocument
        )
    }

    private var emptyShelfView: some View {
        IPadLibraryEmptyShelfView(
            currentFolder: currentFolder,
            selectedSection: selectedSection,
            onSelectAll: { selectSection(.all) },
            onCreateNote: onCreateNote,
            onCreateHandwritten: onCreateHandwritten,
            onCreateMindMap: onCreateMindMap,
            onCreateStarterGuide: onCreateStarterGuide,
            onImportFile: onImportFile
        )
    }

    private var batchActionBar: some View {
        IPadLibraryBatchActionBar(
            cachedDisplayedItems: cachedDisplayedItems,
            selectedDocumentIDs: $selectedDocumentIDs,
            selectedDocuments: selectedDocuments,
            selectedOpenableDocuments: selectedOpenableDocuments,
            allSelectedAreFavorites: allSelectedAreFavorites,
            currentFolder: currentFolder,
            isCompact: isCompact,
            onRequestBatchDelete: { showsBatchDeleteAlert = true },
            onExitSelectionMode: exitSelectionMode,
            onShowToast: showShelfToast
        )
    }

    private func documentContextMenu(for item: LeafspanDocument) -> some View {
        IPadLibraryDocumentContextMenu(
            item: item,
            isSearchActive: isSearchActive,
            onStartSelection: { target in
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    isSelecting = true
                    selectedDocumentIDs.insert(target.id)
                }
            },
            onRenameDocument: onRenameDocument,
            onDeleteDocument: onDeleteDocument,
            onEditTags: { tagEditorTarget = $0 }
        )
    }
}
