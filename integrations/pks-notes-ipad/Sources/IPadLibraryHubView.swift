import LeafspanShared
import SwiftUI

struct IPadLibraryHubView: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appearance: IPadAppearanceStore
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
    @State private var folderStack: [LeafspanDocument] = []
    @State private var showsAppearancePopover = false
    private struct QuickCapturePresentation: Identifiable {
        let id = UUID()
        let initialVoiceMode: Bool
    }
    @State private var quickCapturePresentation: QuickCapturePresentation?
    @State private var tagEditorTarget: LeafspanDocument? = nil
    @State private var showsFeatureGuide = false
    @State private var showsCloudConflictsSheet = false
    @State private var pendingPaywallAfterFeatureGuide = false
    @State private var isCompactSearchExpanded = false
    @State private var cachedDisplayedItems: [LeafspanDocument] = []
    @State private var visibleLimit: Int = 24
    @State private var searchVisibleLimit: Int = 20
    @State private var isSelecting = false
    @State private var selectedDocumentIDs: Set<String> = []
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
        guard selectedSection == .all, selectedTag == nil else { return nil }
        return folderStack.last
    }

    private var isShortNotesFeedActive: Bool {
        IPadLibraryFeedControlsPolicy.isShortNotesFeedActive(
            section: selectedSection,
            selectedTag: selectedTag,
            currentFolder: currentFolder,
            isSearchActive: isSearchActive
        )
    }

    private var listCacheKey: String {
        let folderKey = currentFolder?.id ?? ""
        let tagKey = selectedTag ?? ""
        return "\(workspace.libraryRevision)|\(selectedSection.rawValue)|\(tagKey)|\(folderKey)|\(sortOrderRaw)"
    }

    private var navigationScopeKey: String {
        let folderKey = currentFolder?.id ?? ""
        let tagKey = selectedTag ?? ""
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
        Task {
            do {
                _ = try await IPadShortNoteService.createQuickCaptureDocumentAsync(
                    body: trimmed, title: "", tags: [],
                    targetDirectory: targetDir, workspaceRoot: root, source: "voice-hold"
                )
                workspace.refresh()
                showShelfToast(String(localized: "Saved Voice Note"))
            } catch { workspace.errorMessage = error.localizedDescription }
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
        Task {
            do {
                let result = try await IPadShortNoteService.createQuickCaptureDocumentAsync(
                    body: trimmedBody, title: title, tags: tags,
                    targetDirectory: targetDir, workspaceRoot: root, source: source
                )
                let doc = LeafspanDocument(url: result.url, kind: .markdown, modifiedAt: Date())
                workspace.refresh(selecting: openAfterSave ? result.url : nil)
                if openAfterSave { onOpenDocument(doc) } else { showShelfToast(result.isShortNote ? String(localized: "Saved Short Note") : String(localized: "Saved Note")) }
            } catch { workspace.errorMessage = error.localizedDescription }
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
        if let folder {
            return workspace.document(at: folder.url)?.children ?? folder.children
        }
        switch section {
        case .all: return workspace.documents
        case .recent: return workspace.recentDocuments
        case .favorites: return workspace.favoriteDocuments
        case .shortNotes: return workspace.shortNoteDocuments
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
        guard selectedSection != section || selectedTag != nil || !folderStack.isEmpty else { return }
        selectedTag = nil
        selectedSection = section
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
        if IPadLibraryFeedControlsPolicy.shouldPreserveNativeOrder(section: selectedSection, selectedTag: selectedTag)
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

    private var activeGridColumns: [GridItem] {
        if isCompact {
            [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        } else {
            [GridItem(.adaptive(minimum: 164, maximum: 204), spacing: 18)]
        }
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
        .sheet(isPresented: $showsCloudConflictsSheet) {
            NavigationStack {
                IPadCloudConflictListView(showsDoneButton: true)
            }
            .environmentObject(appearance)
            .environmentObject(workspace)
        }
        .sheet(item: $tagEditorTarget) { target in
            IPadFileTagEditorSheet(
                fileURL: target.url,
                suggestedWorkspaceTags: workspace.tagIndex.tags.map(\.name),
                onSaved: { _ in
                    IPadMarkdownMemoryCache.shared.invalidate(url: target.url)
                    workspace.refresh()
                    showShelfToast(String(localized: "Tags updated"))
                }
            )
            .environmentObject(appearance)
            .presentationDetents([.medium, .large])
        }
        .onChange(of: workspace.root) { _, _ in
            folderStack = []
            selectedSection = isCompact ? .recent : .all
            visibleLimit = initialBatchSize
            exitSelectionMode()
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
                let targets = selectedDocuments
                var deletedCount = 0
                for item in targets {
                    if workspace.deleteDocument(item) {
                        deletedCount += 1
                    }
                }
                exitSelectionMode()
                if deletedCount > 0 {
                    showShelfToast(String(format: String(localized: "Moved %d items to Recently Deleted"), deletedCount))
                }
            }
        } message: {
            Text(String(format: String(localized: "Move %d selected items to Recently Deleted? You can restore them from Settings."), selectedDocumentIDs.count))
        }
    }

    private var categoryRail: some View {
        IPadLibraryCategoryRail(
            selectedSection: selectedSection,
            selectedTag: selectedTag,
            isSearchActive: isSearchActive,
            showsAppearancePopover: $showsAppearancePopover,
            onSelectSection: selectSection,
            onSelectTag: selectTag,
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
                let slice = visibleItems
                let prefetchIndex = max(0, slice.count - 6)
                ScrollViewReader { proxy in
                    ScrollView {
                        Color.clear.frame(height: 0).id("shelf-top-anchor")

                        if displayMode == .grid {
                            let folders = slice.filter { $0.kind == .folder }
                            let files = slice.filter { $0.kind != .folder }
                            VStack(alignment: .leading, spacing: 14) {
                                if !folders.isEmpty {
                                    LazyVGrid(columns: activeGridColumns, alignment: .leading, spacing: 10) {
                                        ForEach(Array(folders.enumerated()), id: \.element.id) { _, item in
                                            compactFolderCard(item)
                                        }
                                    }
                                }
                                if !files.isEmpty {
                                    LazyVGrid(columns: activeGridColumns, alignment: .leading, spacing: isCompact ? 16 : 20) {
                                        ForEach(Array(files.enumerated()), id: \.element.id) { idx, item in
                                            shelfCard(item)
                                                .onAppear {
                                                    if idx >= max(0, files.count - 6) {
                                                        loadNextBatchIfNeeded()
                                                    }
                                                }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, isCompact ? 16 : 26)
                            .padding(.top, isCompact ? 14 : 22)
                            .padding(.bottom, hasMoreItems ? 14 : (isCompact ? 88 : 40))
                        } else {
                            LazyVStack(spacing: 5) {
                                ForEach(Array(slice.enumerated()), id: \.element.id) { idx, item in
                                    shelfListRow(item)
                                        .onAppear {
                                            if idx >= prefetchIndex {
                                                loadNextBatchIfNeeded()
                                            }
                                        }
                                }
                            }
                            .padding(.horizontal, isCompact ? 14 : 22)
                            .padding(.top, isCompact ? 10 : 14)
                            .padding(.bottom, hasMoreItems ? 14 : (isCompact ? 88 : 40))
                        }

                        if hasMoreItems {
                            paginationFooter
                                .onAppear {
                                    loadNextBatchIfNeeded()
                                }
                        }
                    }
                    .refreshable {
                        workspace.refresh()
                    }
                    .onChange(of: navigationScopeKey) { _, _ in
                        proxy.scrollTo("shelf-top-anchor", anchor: .top)
                    }
                }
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

    @ViewBuilder
    private var shelfHeader: some View {
        if isCompact {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    shelfTitleCluster
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 2) {
                        if isSelecting && !isSearchActive {
                            selectModeButton(size: 34)
                        } else {
                            compactSearchToggleButton(size: 34)
                            newDocumentMenu(size: 34)
                            compactMoreMenu(size: 34)
                        }
                    }
                }

                if isCompactSearchExpanded || isSearchActive {
                    shelfSearchField
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 10)
        } else {
            HStack(spacing: 10) {
                shelfTitleCluster
                Spacer(minLength: 10)
                shelfSearchField
                    .frame(width: 220, height: 36)
                HStack(spacing: 4) {
                    if IPadLibraryFeedControlsPolicy.showsSortAndDisplayModeControls(
                        isShortNotesFeedActive: isShortNotesFeedActive
                    ) {
                        sortMenuButton(size: 36)
                        displayModeButton(size: 36)
                    }
                    if IPadLibraryFeedControlsPolicy.showsSelectModeControl(
                        isSearchActive: isSearchActive,
                        displayedItemsCount: cachedDisplayedItems.count
                    ) {
                        selectModeButton(size: 36)
                    }
                    newDocumentMenu(size: 36)
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 16)
        }
    }

    private var shelfTitleCluster: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if !folderStack.isEmpty && selectedSection == .all && selectedTag == nil && !isSearchActive {
                breadcrumbBar
            } else if let selectedTag, !isSearchActive {
                HStack(spacing: 8) {
                    Text("#\(selectedTag)")
                        .font(.system(size: isCompact ? 22 : 26, weight: .bold, design: appearance.fontStyle.fontDesign))
                        .tracking(-0.3)
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Button {
                        selectTag(selectedTag)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(appearance.theme.mutedInk)
                            .frame(
                                minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Clear Tag Filter"))
                }
            } else {
                Text(isSearchActive ? String(localized: "Search notes") : selectedSection.title)
                    .font(.system(size: isCompact ? 22 : 26, weight: .bold, design: appearance.fontStyle.fontDesign))
                    .tracking(-0.3)
                    .foregroundStyle(appearance.theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

        }
    }

    private var shelfSearchField: some View {
        IPadLibrarySearchField(isCompact: isCompact, isCompactSearchExpanded: $isCompactSearchExpanded)
    }

    private func compactSearchToggleButton(size: CGFloat) -> some View {
        Button {
            platform.requestQuickOpen()
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(appearance.theme.ink)
                .frame(width: size, height: size)
                .background(Circle().fill(appearance.theme.surface))
                .overlay(Circle().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                .frame(
                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Quick Open"))
        .accessibilityIdentifier("leafspan.library.searchToggle")
    }

    private func sortMenuButton(size: CGFloat) -> some View {
        IPadLibrarySortMenuButton(size: size, sortOrder: sortOrder) { sortOrderRaw = $0.rawValue }
    }

    private func displayModeButton(size: CGFloat) -> some View {
        IPadLibraryDisplayModeButton(size: size, displayMode: displayMode) {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                displayModeRaw = displayMode == .grid
                    ? IPadLibraryDisplayMode.list.rawValue
                    : IPadLibraryDisplayMode.grid.rawValue
            }
        }
    }

    private func selectModeButton(size: CGFloat) -> some View {
        IPadLibrarySelectModeButton(size: size, isCompact: isCompact, isSelecting: isSelecting) {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                if isSelecting {
                    isSelecting = false
                    selectedDocumentIDs.removeAll()
                } else {
                    isSelecting = true
                }
            }
        }
    }

    private func newDocumentMenu(size: CGFloat) -> some View {
        IPadLibraryNewDocumentMenu(
            size: size,
            isCompact: isCompact,
            currentFolderURL: currentFolder?.url,
            onCreateNote: onCreateNote,
            onQuickCapture: { quickCapturePresentation = QuickCapturePresentation(initialVoiceMode: false) },
            onVoiceCapture: { quickCapturePresentation = QuickCapturePresentation(initialVoiceMode: true) },
            onCreateHandwritten: onCreateHandwritten,
            onCreateMindMap: onCreateMindMap,
            onCreateFolder: onCreateFolder,
            onCreateStarterGuide: onCreateStarterGuide,
            onImportFile: onImportFile,
            onOpenDocument: onOpenDocument,
            onShowToast: showShelfToast
        )
    }

    private func compactMoreMenu(size: CGFloat) -> some View {
        let showSortDisplay = IPadLibraryFeedControlsPolicy.showsSortAndDisplayModeControls(
            isShortNotesFeedActive: isShortNotesFeedActive
        )
        return IPadLibraryCompactMoreMenu(
            size: size,
            showsAppearancePopover: $showsAppearancePopover,
            sortOrder: sortOrder,
            onSelectSortOrder: showSortDisplay ? { sortOrderRaw = $0.rawValue } : nil,
            displayMode: displayMode,
            onToggleDisplayMode: showSortDisplay ? {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    displayModeRaw = displayMode == .grid
                        ? IPadLibraryDisplayMode.list.rawValue
                        : IPadLibraryDisplayMode.grid.rawValue
                }
            } : nil,
            canSelectItems: IPadLibraryFeedControlsPolicy.showsSelectModeControl(
                isSearchActive: isSearchActive,
                displayedItemsCount: cachedDisplayedItems.count
            ),
            isSelecting: isSelecting,
            onToggleSelectMode: {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    if isSelecting {
                        isSelecting = false
                        selectedDocumentIDs.removeAll()
                    } else {
                        isSelecting = true
                    }
                }
            },
            onShowProPaywall: onShowProPaywall,
            onShowFeatureGuide: { showsFeatureGuide = true }
        )
    }

    private func handleLibraryDrop(
        urls: [URL],
        onto targetFolderURL: URL?,
        destinationName: String
    ) -> Bool {
        guard let root = workspace.root else { return false }
        let destination = targetFolderURL ?? root
        let uniqueURLs = IPadLibraryDropPolicy.deduplicatedURLs(urls)
        var movedCount = 0
        var importedCount = 0

        for url in uniqueURLs {
            switch IPadLibraryDropPolicy.classify(
                droppedURL: url,
                destinationFolder: destination,
                workspaceRoot: root
            ) {
            case .move(let sourceURL):
                let doc = workspace.document(at: sourceURL)
                    ?? IPadLibraryDropPolicy.fallbackDocument(for: sourceURL)
                if workspace.moveDocument(doc, toFolder: destination) {
                    movedCount += 1
                }
            case .importExternal(let sourceURL):
                if workspace.importDocument(from: sourceURL, inDirectory: destination, selectImmediately: false) != nil {
                    importedCount += 1
                }
            case .ignored:
                continue
            }
        }

        if let toast = IPadLibraryDropPolicy.summaryToast(
            movedCount: movedCount,
            importedCount: importedCount,
            destinationName: destinationName
        ) {
            showShelfToast(toast)
        }
        return movedCount > 0 || importedCount > 0
    }

    private var breadcrumbBar: some View {
        IPadLibraryBreadcrumbBar(folderStack: $folderStack) { urls, targetURL in
            let destName: String
            if let targetURL,
               let match = folderStack.first(where: { $0.url.standardizedFileURL == targetURL.standardizedFileURL }) {
                destName = match.name
            } else {
                destName = String(localized: "All Files")
            }
            return handleLibraryDrop(urls: urls, onto: targetURL, destinationName: destName)
        }
    }

    private var compactSectionStrip: some View {
        IPadLibraryCompactSectionStrip(
            selectedSection: selectedSection,
            selectedTag: $selectedTag,
            isSearchActive: isSearchActive,
            onSelectSection: selectSection,
            onSelectTag: selectTag
        )
    }

    private var compactRecentActionStrip: some View {
        IPadLibraryCompactRecentActionStrip(
            onCreateNote: { onCreateNote(nil) },
            onCreateHandwritten: { onCreateHandwritten(nil) },
            onQuickOpen: { platform.requestQuickOpen() }
        )
    }

    private func compactFolderCard(_ item: LeafspanDocument) -> some View {
        IPadLibraryCompactFolderCard(
            item: item,
            isSelecting: isSelecting,
            isSelected: isSelecting && selectedDocumentIDs.contains(item.id),
            onTap: { handleItemTap(item) },
            onDropURLs: { urls in
                handleLibraryDrop(urls: urls, onto: item.url, destinationName: item.name)
            },
            contextMenuContent: { documentContextMenu(for: item) }
        )
    }

    private func shelfCard(_ item: LeafspanDocument) -> some View {
        IPadLibraryShelfCard(
            item: item,
            isSelecting: isSelecting,
            isSelected: isSelecting && selectedDocumentIDs.contains(item.id),
            onTap: { handleItemTap(item) },
            contextMenuContent: { documentContextMenu(for: item) }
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

    private var paginationFooter: some View {
        IPadLibraryPaginationFooter(
            visibleCount: min(visibleLimit, cachedDisplayedItems.count),
            totalCount: cachedDisplayedItems.count,
            onLoadMore: loadNextBatchIfNeeded
        )
    }

    private func shelfListRow(_ item: LeafspanDocument) -> some View {
        IPadLibraryShelfListRow(
            item: item,
            isSelecting: isSelecting,
            isSelected: isSelecting && selectedDocumentIDs.contains(item.id),
            onTap: { handleItemTap(item) },
            onDropURLs: item.kind == .folder ? { urls in
                handleLibraryDrop(urls: urls, onto: item.url, destinationName: item.name)
            } : nil,
            contextMenuContent: { documentContextMenu(for: item) }
        )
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
            onSelectAll: { selectedSection = .all },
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
            selectedOpenableDocuments: selectedOpenableDocuments,
            allSelectedAreFavorites: allSelectedAreFavorites,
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
