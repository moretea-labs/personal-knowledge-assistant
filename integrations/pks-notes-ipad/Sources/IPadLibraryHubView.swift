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
    @State private var isCompactSearchExpanded = false
    @State private var cachedDisplayedItems: [LeafspanDocument] = []
    @State private var visibleLimit: Int = 24
    @State private var searchVisibleLimit: Int = 20
    @State private var isSelecting = false
    @State private var selectedDocumentIDs: Set<String> = []
    @State private var showsBatchDeleteAlert = false
    @State private var shelfToastMessage: String?
    @State private var shelfToastTask: Task<Void, Never>?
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
        if section == .recent || sortOrder == .name {
            cachedDisplayedItems = base
        } else if base.count <= 80 {
            cachedDisplayedItems = Self.sortDocuments(base, by: sortOrder, modificationDates: workspace.modificationDates)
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
            cachedDisplayedItems = Self.sortDocuments(base, by: sortOrder, modificationDates: workspace.modificationDates)
        }
    }

    private func recomputeDisplayedItems() async {
        let base = baseItemsForCurrentScope()
        if selectedSection == .recent || sortOrder == .name {
            cachedDisplayedItems = base
            return
        }
        let order = sortOrder
        let mtimes = workspace.modificationDates
        if base.count <= 80 {
            cachedDisplayedItems = Self.sortDocuments(base, by: order, modificationDates: mtimes)
            return
        }
        let sorted = await Task.detached(priority: .userInitiated) {
            Self.sortDocuments(base, by: order, modificationDates: mtimes)
        }.value
        if !Task.isCancelled {
            cachedDisplayedItems = sorted
        }
    }

    private nonisolated static func sortDocuments(
        _ base: [LeafspanDocument],
        by order: IPadLibrarySortOrder,
        modificationDates: [String: Date]
    ) -> [LeafspanDocument] {
        switch order {
        case .name:
            return base
        case .type:
            return base.sorted { lhs, rhs in
                if lhs.kind == .folder, rhs.kind != .folder { return true }
                if lhs.kind != .folder, rhs.kind == .folder { return false }
                let lTag = IPadLibraryFormatters.kindBadgeLabel(for: lhs.kind)
                let rTag = IPadLibraryFormatters.kindBadgeLabel(for: rhs.kind)
                if lTag != rTag { return lTag < rTag }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        case .modified:
            return base.sorted { lhs, rhs in
                if lhs.kind == .folder, rhs.kind != .folder { return true }
                if lhs.kind != .folder, rhs.kind == .folder { return false }
                let lDate = lhs.modifiedAt ?? modificationDates[lhs.id] ?? .distantPast
                let rDate = rhs.modifiedAt ?? modificationDates[rhs.id] ?? .distantPast
                if lDate != rDate { return lDate > rDate }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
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
                onCapture: { text, title, tags, openAfterSave, source in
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
            )
            .environmentObject(appearance)
        }
        .onAppear {
            consumeLibraryDeepLinkIfPending()
        }
        .onChange(of: platform.pendingDeepLinkAction) { _, _ in
            consumeLibraryDeepLinkIfPending()
        }
        .sheet(isPresented: $showsFeatureGuide) {
            IPadFeatureGuideView(
                onCreateStarterGuide: { onCreateStarterGuide(currentFolder?.url) },
                onShowProPaywall: onShowProPaywall
            )
            .environmentObject(appearance)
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
        .onChange(of: cachedDisplayedItems) { _, items in
            if !selectedDocumentIDs.isEmpty {
                selectedDocumentIDs.formIntersection(Set(items.map(\.id)))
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
                    showShelfToast(String(format: String(localized: "Deleted %d items"), deletedCount))
                }
            }
        } message: {
            Text(String(format: String(localized: "This will permanently delete %d selected items from your workspace."), selectedDocumentIDs.count))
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

            if isSearchActive {
                searchResultsShelf
            } else if selectedSection == .shortNotes && selectedTag == nil && currentFolder == nil {
                IPadShortNotesFeedView(
                    isCompact: isCompact,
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
                        if isCompact && selectedSection == .recent && selectedTag == nil && !isSearchActive {
                            compactRecentActionStrip
                                .padding(.horizontal, 16)
                                .padding(.top, 12)
                        }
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
                        visibleLimit = initialBatchSize
                        if isSelecting { exitSelectionMode() }
                        proxy.scrollTo("shelf-top-anchor", anchor: .top)
                    }
                }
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
                    if isSelecting && !isSearchActive {
                        selectModeButton(size: 34)
                    } else {
                        compactSearchToggleButton(size: 34)
                        newDocumentMenu(size: 34)
                        compactMoreMenu(size: 34)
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
            HStack(spacing: 12) {
                shelfTitleCluster
                Spacer(minLength: 10)
                shelfSearchField
                    .frame(width: 220, height: 36)
                sortMenuButton(size: 36)
                displayModeButton(size: 36)
                if !isSearchActive && !cachedDisplayedItems.isEmpty {
                    selectModeButton(size: 36)
                }
                newDocumentMenu(size: 36)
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
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(appearance.theme.mutedInk)
            TextField(
                String(localized: "Search notes"),
                text: Binding(
                    get: { workspace.searchQuery },
                    set: { workspace.updateSearch($0) }
                )
            )
            .font(.subheadline)
            .foregroundStyle(appearance.theme.ink)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled(true)
            .accessibilityIdentifier("leafspan.library.searchField")

            if isSearchActive || (isCompact && isCompactSearchExpanded) {
                Button {
                    workspace.updateSearch("")
                    if isCompact {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isCompactSearchExpanded = false
                        }
                    }
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(appearance.theme.mutedInk)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.library.searchClear")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Capsule(style: .continuous).fill(appearance.theme.surface))
        .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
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
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Quick Open"))
        .accessibilityIdentifier("leafspan.library.searchToggle")
    }

    private func sortMenuButton(size: CGFloat) -> some View {
        Menu {
            ForEach(IPadLibrarySortOrder.allCases) { order in
                Button {
                    sortOrderRaw = order.rawValue
                } label: {
                    if sortOrder == order {
                        Label(order.title, systemImage: "checkmark")
                    } else {
                        Text(order.title)
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(appearance.theme.ink)
                .frame(width: size, height: size)
                .background(Circle().fill(appearance.theme.surface))
                .overlay(Circle().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
        }
        .accessibilityLabel(String(localized: "Sort"))
    }

    private func displayModeButton(size: CGFloat) -> some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                displayModeRaw = displayMode == .grid
                    ? IPadLibraryDisplayMode.list.rawValue
                    : IPadLibraryDisplayMode.grid.rawValue
            }
        } label: {
            Image(systemName: displayMode == .grid ? "list.bullet" : "square.grid.2x2")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(appearance.theme.ink)
                .frame(width: size, height: size)
                .background(Circle().fill(appearance.theme.surface))
                .overlay(Circle().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(displayMode == .grid ? String(localized: "List") : String(localized: "Grid"))
    }

    private func selectModeButton(size: CGFloat) -> some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                if isSelecting {
                    isSelecting = false
                    selectedDocumentIDs.removeAll()
                } else {
                    isSelecting = true
                }
            }
        } label: {
            if isSelecting {
                Text(String(localized: "Done"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appearance.theme.accent)
                    .padding(.horizontal, isCompact ? 10 : 14)
                    .frame(height: size)
                    .background(Capsule(style: .continuous).fill(appearance.theme.selectionFill))
                    .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.accent.opacity(0.35), lineWidth: 0.75))
            } else {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(appearance.theme.ink)
                    .frame(width: size, height: size)
                    .background(Circle().fill(appearance.theme.surface))
                    .overlay(Circle().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelecting ? String(localized: "Done") : String(localized: "Select"))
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
        IPadLibraryCompactMoreMenu(
            size: size,
            showsAppearancePopover: $showsAppearancePopover,
            sortOrder: sortOrder,
            onSelectSortOrder: { sortOrderRaw = $0.rawValue },
            displayMode: displayMode,
            onToggleDisplayMode: {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    displayModeRaw = displayMode == .grid
                        ? IPadLibraryDisplayMode.list.rawValue
                        : IPadLibraryDisplayMode.grid.rawValue
                }
            },
            canSelectItems: !isSearchActive && !cachedDisplayedItems.isEmpty,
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

    private var breadcrumbBar: some View {
        IPadLibraryBreadcrumbBar(folderStack: $folderStack)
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
        HStack(spacing: 10) {
            compactActionPill(
                title: String(localized: "New Note"),
                systemImage: "doc.badge.plus",
                tint: appearance.theme.accent,
                identifier: "leafspan.library.homeNewNote"
            ) {
                onCreateNote(nil)
            }
            compactActionPill(
                title: String(localized: "Handwritten"),
                systemImage: "pencil.and.scribble",
                tint: appearance.theme.secondaryInk,
                identifier: "leafspan.library.homeHandwritten"
            ) {
                onCreateHandwritten(nil)
            }
            compactActionPill(
                title: String(localized: "Quick Open"),
                systemImage: "magnifyingglass",
                tint: appearance.theme.secondaryInk,
                identifier: "leafspan.library.homeQuickOpen"
            ) {
                platform.requestQuickOpen()
            }
        }
    }

    private func compactActionPill(
        title: String,
        systemImage: String,
        tint: Color,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(appearance.theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(IPadShelfCardButtonStyle())
        .accessibilityIdentifier(identifier)
    }

    private func compactFolderCard(_ item: LeafspanDocument) -> some View {
        IPadLibraryCompactFolderCard(
            item: item,
            isSelecting: isSelecting,
            isSelected: isSelecting && selectedDocumentIDs.contains(item.id),
            onTap: { handleItemTap(item) },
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
        HStack(spacing: 12) {
            Text(
                String(
                    format: String(localized: "Showing %lld of %lld"),
                    Int64(min(visibleLimit, cachedDisplayedItems.count)),
                    Int64(cachedDisplayedItems.count)
                )
            )
            .font(.caption.monospacedDigit())
            .foregroundStyle(appearance.theme.mutedInk)

            Button {
                loadNextBatchIfNeeded()
            } label: {
                Text(String(localized: "Load More"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appearance.theme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(appearance.theme.surface)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .padding(.bottom, 26)
    }

    private func shelfListRow(_ item: LeafspanDocument) -> some View {
        IPadLibraryShelfListRow(
            item: item,
            isSelecting: isSelecting,
            isSelected: isSelecting && selectedDocumentIDs.contains(item.id),
            onTap: { handleItemTap(item) },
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
