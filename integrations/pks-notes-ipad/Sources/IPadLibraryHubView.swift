import LeafspanShared
import SwiftUI

enum IPadLibrarySection: String, CaseIterable, Identifiable {
    case all, recent, favorites, notes, handwritten, pdfs, mindMaps
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: String(localized: "All Files")
        case .recent: String(localized: "Recent")
        case .favorites: String(localized: "Favorites")
        case .notes: String(localized: "Notes")
        case .handwritten: String(localized: "Handwritten")
        case .pdfs: String(localized: "PDFs")
        case .mindMaps: String(localized: "Mind Maps")
        }
    }

    var symbolName: String {
        switch self {
        case .all: "square.grid.2x2"
        case .recent: "clock"
        case .favorites: "star"
        case .notes: "doc.text"
        case .handwritten: "pencil.and.scribble"
        case .pdfs: "doc.richtext"
        case .mindMaps: "point.3.connected.trianglepath.dotted"
        }
    }

    static var primarySections: [IPadLibrarySection] { [.all, .recent, .favorites] }
    static var typeSections: [IPadLibrarySection] { [.notes, .handwritten, .pdfs, .mindMaps] }
}

enum IPadLibraryDisplayMode: String {
    case grid, list
}

enum IPadLibrarySortOrder: String, CaseIterable, Identifiable {
    case name, modified, type
    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: String(localized: "Name")
        case .modified: String(localized: "Modified")
        case .type: String(localized: "Type")
        }
    }
}

struct IPadLibraryHubView: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var purchases: LeafspanProPurchases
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

    @State private var selectedSection: IPadLibrarySection = .all
    @State private var selectedTag: String? = nil
    @State private var folderStack: [LeafspanDocument] = []
    @State private var showsAppearancePopover = false
    @State private var showsQuickCaptureSheet = false
    @State private var cachedDisplayedItems: [LeafspanDocument] = []
    @State private var visibleLimit: Int = 24
    @State private var searchVisibleLimit: Int = 20
    @State private var isSelecting = false
    @State private var selectedDocumentIDs: Set<String> = []
    @State private var showsBatchDeleteAlert = false
    @State private var shelfToastMessage: String?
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
        withAnimation(.easeInOut(duration: 0.18)) {
            shelfToastMessage = message
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            if shelfToastMessage == message {
                withAnimation(.easeInOut(duration: 0.2)) {
                    shelfToastMessage = nil
                }
            }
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
                let lTag = Self.staticKindBadgeLabel(for: lhs.kind)
                let rTag = Self.staticKindBadgeLabel(for: rhs.kind)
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
                        Button {
                            showsQuickCaptureSheet = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                Text(String(localized: "Quick Capture"))
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(appearance.theme.accent)
                                    .shadow(color: appearance.theme.accent.opacity(0.32), radius: 10, y: 4)
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 16)
                        .padding(.bottom, 16)
                        .accessibilityIdentifier("leafspan.library.quickCaptureFAB")
                    }
                }
        }
        .sheet(isPresented: $showsQuickCaptureSheet) {
            IPadQuickCaptureSheet(
                suggestedTags: Array(workspace.tagIndex.tags.prefix(8).map(\.name)),
                onCapture: { text, title, tags, openAfterSave in
                    if let doc = workspace.quickCapture(
                        text: text,
                        title: title,
                        tags: tags,
                        inDirectory: currentFolder?.url,
                        openAfterSave: openAfterSave
                    ) {
                        if openAfterSave {
                            onOpenDocument(doc)
                        } else {
                            showShelfToast(String(localized: "Saved to Quick Capture"))
                        }
                    }
                }
            )
            .environmentObject(appearance)
        }
        .onChange(of: workspace.root) { _, _ in
            folderStack = []
            selectedSection = .all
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
        .onChange(of: workspace.libraryRevision) { _, _ in
            if !selectedDocumentIDs.isEmpty {
                let validIDs = Set(cachedDisplayedItems.map(\.id))
                selectedDocumentIDs.formIntersection(validIDs)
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
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(appearance.theme.accent)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(appearance.theme.selectionFill))

                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.root?.lastPathComponent ?? "Leafspan")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(1)
                    Text("\(workspace.flattenedOpenableDocuments.count) \(String(localized: "Items"))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(appearance.theme.mutedInk)
                }
                Spacer(minLength: 4)
                Button { platform.requestWorkspacePicker() } label: {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Switch Workspace…"))
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 16)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    railSection(title: String(localized: "Library"), sections: IPadLibrarySection.primarySections)
                    railSection(title: String(localized: "Types"), sections: IPadLibrarySection.typeSections)
                    if !workspace.tagIndex.tags.isEmpty {
                        railTagsSection(tags: Array(workspace.tagIndex.tags.prefix(16)))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
            }

            Spacer(minLength: 0)
            Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)

            Button {
                onShowProPaywall()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: purchases.unlocked ? "checkmark.seal.fill" : "sparkles")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(purchases.unlocked ? Color.green : appearance.theme.accent)
                    Text(purchases.unlocked ? String(localized: "Pro Unlocked") : String(localized: "Leafspan Pro"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                    Spacer(minLength: 4)
                    if purchases.shouldShowProBadge(for: .mindMap) {
                        LeafspanProBadge(compact: true)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(appearance.theme.accent.opacity(purchases.unlocked ? 0.06 : 0.10))
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .accessibilityIdentifier("leafspan.library.proButton")

            HStack(spacing: 8) {
                Button { platform.requestQuickOpen() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium))
                        Text(String(localized: "Quick Open")).font(.caption.weight(.medium))
                    }
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(appearance.theme.canvas.opacity(0.8)))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.library.quickOpen")

                Button { workspace.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Refresh"))

                Button { showsAppearancePopover.toggle() } label: {
                    Image(systemName: "textformat.size")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Appearance"))
                .popover(isPresented: $showsAppearancePopover) {
                    IPadAppearancePopover()
                        .environmentObject(appearance)
                        .environmentObject(platform)
                }

                Button { platform.requestSettings() } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Settings"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func railSection(title: String, sections: [IPadLibrarySection]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(appearance.theme.mutedInk)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)

            ForEach(sections) { section in
                let isSelected = selectedSection == section && selectedTag == nil && !isSearchActive
                let count = countForSection(section)
                Button {
                    selectSection(section)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.symbolName)
                            .font(.system(size: 14.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.secondaryInk)
                            .frame(width: 20, alignment: .center)
                        Text(section.title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? appearance.theme.ink : appearance.theme.ink.opacity(0.84))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if count > 0 {
                            Text("\(count)")
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.mutedInk)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(minHeight: 38, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? appearance.theme.selectionFill : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func railTagsSection(tags: [LeafspanTagSummary]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(localized: "Tags"))
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(appearance.theme.mutedInk)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)

            ForEach(tags) { summary in
                let isSelected = selectedTag == summary.name && !isSearchActive
                Button {
                    selectTag(summary.name)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "number")
                            .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.secondaryInk)
                            .frame(width: 20, alignment: .center)
                        Text(summary.name)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? appearance.theme.ink : appearance.theme.ink.opacity(0.84))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(summary.documentCount)")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.mutedInk)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(minHeight: 36, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? appearance.theme.selectionFill : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func countForSection(_ section: IPadLibrarySection) -> Int {
        switch section {
        case .all: workspace.sectionCounts.all
        case .recent: workspace.recentDocuments.count
        case .favorites: workspace.favoriteDocuments.count
        case .notes: workspace.sectionCounts.markdown
        case .handwritten: workspace.sectionCounts.handwritten
        case .pdfs: workspace.sectionCounts.pdfs
        case .mindMaps: workspace.sectionCounts.mindMaps
        }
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
                            LazyVGrid(columns: activeGridColumns, alignment: .leading, spacing: isCompact ? 16 : 20) {
                                ForEach(Array(slice.enumerated()), id: \.element.id) { idx, item in
                                    shelfCard(item)
                                        .onAppear {
                                            if idx >= prefetchIndex {
                                                loadNextBatchIfNeeded()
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
                    sortMenuButton(size: 34)
                    displayModeButton(size: 34)
                    if !isSearchActive && !cachedDisplayedItems.isEmpty {
                        selectModeButton(size: 34)
                    }
                    newDocumentMenu(size: 34)
                    compactMoreMenu(size: 34)
                }

                shelfSearchField
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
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

            let activeTotal = isSearchActive ? workspace.searchResult.hits.count : cachedDisplayedItems.count
            if activeTotal > 0 {
                Text("\(activeTotal)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(appearance.theme.mutedInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule(style: .continuous).fill(appearance.theme.surface))
                    .fixedSize()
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

            if isSearchActive {
                Button {
                    workspace.updateSearch("")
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
        Menu {
            Button { onCreateNote(currentFolder?.url) } label: {
                Label(String(localized: "New Text Note"), systemImage: "doc.badge.plus")
            }
            .accessibilityIdentifier("leafspan.library.newTextNote")
            Menu {
                if workspace.availableTemplates.isEmpty {
                    Button {
                        workspace.seedStarterTemplates()
                        showShelfToast(String(localized: "Created starter templates in Templates/"))
                    } label: {
                        Label(String(localized: "Create Starter Templates"), systemImage: "doc.on.doc")
                    }
                } else {
                    ForEach(workspace.availableTemplates) { template in
                        Button {
                            if let doc = workspace.createNoteFromTemplate(template, inDirectory: currentFolder?.url) {
                                onOpenDocument(doc)
                            }
                        } label: {
                            Label(template.name, systemImage: "doc.text")
                        }
                    }
                    Divider()
                    Button {
                        workspace.seedStarterTemplates()
                        showShelfToast(String(localized: "Created starter templates in Templates/"))
                    } label: {
                        Label(String(localized: "Add Starter Templates"), systemImage: "doc.on.doc")
                    }
                }
            } label: {
                Label(String(localized: "New from Template"), systemImage: "doc.on.doc")
            }
            .accessibilityIdentifier("leafspan.library.newFromTemplate")
            Button { showsQuickCaptureSheet = true } label: {
                Label(String(localized: "Quick Capture"), systemImage: "bolt.fill")
            }
            .accessibilityIdentifier("leafspan.library.quickCapture")
            Button { onCreateHandwritten(currentFolder?.url) } label: {
                Label(String(localized: "New Handwritten Note"), systemImage: "pencil.and.scribble")
            }
            .accessibilityIdentifier("leafspan.library.newHandwrittenNote")
            Button { onCreateMindMap(currentFolder?.url) } label: {
                Label(String(localized: "New Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
            }
            .accessibilityIdentifier("leafspan.library.newMindMap")
            Button { onCreateFolder(currentFolder?.url) } label: {
                Label(String(localized: "New Folder"), systemImage: "folder.badge.plus")
            }
            .accessibilityIdentifier("leafspan.library.newFolder")
            Divider()
            Button { onCreateStarterGuide(currentFolder?.url) } label: {
                Label(String(localized: "Create Starter Guide"), systemImage: "sparkles")
            }
            .accessibilityIdentifier("leafspan.library.createStarterGuide")
            Button { onImportFile(currentFolder?.url) } label: {
                Label(String(localized: "Import File…"), systemImage: "square.and.arrow.down")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 14, weight: .bold))
                if !isCompact {
                    Text(String(localized: "New")).font(.subheadline.weight(.semibold))
                }
            }
            .foregroundStyle(Color.white)
            .frame(width: isCompact ? size : nil, height: size)
            .padding(.horizontal, isCompact ? 0 : 15)
            .background(
                Capsule(style: .continuous)
                    .fill(appearance.theme.accent)
                    .shadow(color: appearance.theme.accent.opacity(0.24), radius: 6, y: 2)
            )
        }
        .accessibilityIdentifier("leafspan.library.newMenu")
    }

    private func compactMoreMenu(size: CGFloat) -> some View {
        Menu {
            Button { platform.requestQuickOpen() } label: {
                Label(String(localized: "Quick Open"), systemImage: "magnifyingglass")
            }
            Button { workspace.refresh() } label: {
                Label(String(localized: "Refresh"), systemImage: "arrow.clockwise")
            }
            Divider()
            Button { showsAppearancePopover = true } label: {
                Label(String(localized: "Appearance"), systemImage: "textformat.size")
            }
            Button { platform.requestWorkspacePicker() } label: {
                Label(String(localized: "Switch Workspace…"), systemImage: "folder.badge.gearshape")
            }
            Button { platform.requestSettings() } label: {
                Label(String(localized: "Settings"), systemImage: "gearshape")
            }
            Divider()
            Button { onShowProPaywall() } label: {
                Label(
                    purchases.unlocked ? String(localized: "Pro Unlocked") : String(localized: "Leafspan Pro"),
                    systemImage: purchases.unlocked ? "checkmark.seal.fill" : "sparkles"
                )
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(appearance.theme.ink)
                .frame(width: size, height: size)
                .background(Circle().fill(appearance.theme.surface))
                .overlay(Circle().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
        }
        .accessibilityLabel(String(localized: "More"))
        .popover(isPresented: $showsAppearancePopover) {
            IPadAppearancePopover()
                .environmentObject(appearance)
                .environmentObject(platform)
        }
    }

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    folderStack = []
                } label: {
                    Text(String(localized: "All Files"))
                        .font(.system(size: 20, weight: .semibold, design: appearance.fontStyle.fontDesign))
                        .foregroundStyle(appearance.theme.secondaryInk)
                }
                .buttonStyle(.plain)

                ForEach(Array(folderStack.enumerated()), id: \.element.id) { idx, folder in
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.mutedInk)
                    let isLast = idx == folderStack.count - 1
                    Button {
                        folderStack = Array(folderStack.prefix(idx + 1))
                    } label: {
                        Text(folder.name)
                            .font(.system(size: 20, weight: isLast ? .bold : .semibold, design: appearance.fontStyle.fontDesign))
                            .foregroundStyle(isLast ? appearance.theme.ink : appearance.theme.secondaryInk)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var compactSectionStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(IPadLibrarySection.allCases) { section in
                    let isSelected = selectedSection == section && selectedTag == nil && !isSearchActive
                    Button {
                        selectSection(section)
                    } label: {
                        Label(section.title, systemImage: section.symbolName)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : appearance.theme.secondaryInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule(style: .continuous).fill(isSelected ? appearance.theme.accent : appearance.theme.surface))
                    }
                    .buttonStyle(.plain)
                }

                if !workspace.tagIndex.tags.isEmpty {
                    Menu {
                        if selectedTag != nil {
                            Button {
                                selectedTag = nil
                            } label: {
                                Label(String(localized: "Clear Tag Filter"), systemImage: "xmark.circle")
                            }
                            Divider()
                        }
                        ForEach(Array(workspace.tagIndex.tags.prefix(20))) { summary in
                            Button {
                                selectTag(summary.name)
                            } label: {
                                if selectedTag == summary.name {
                                    Label("#\(summary.name) (\(summary.documentCount))", systemImage: "checkmark")
                                } else {
                                    Text("#\(summary.name) (\(summary.documentCount))")
                                }
                            }
                        }
                    } label: {
                        let tagActive = selectedTag != nil && !isSearchActive
                        Label(
                            selectedTag.map { "#\($0)" } ?? String(localized: "Tags"),
                            systemImage: "number"
                        )
                        .font(.caption.weight(tagActive ? .semibold : .medium))
                        .foregroundStyle(tagActive ? Color.white : appearance.theme.secondaryInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule(style: .continuous).fill(tagActive ? appearance.theme.accent : appearance.theme.surface))
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func shelfCard(_ item: LeafspanDocument) -> some View {
        let isSelected = isSelecting && selectedDocumentIDs.contains(item.id)
        return Button {
            if isSelecting {
                toggleSelection(for: item)
            } else if item.kind == .folder {
                folderStack.append(item)
            } else if item.kind.opensInsideLeafspan {
                onOpenDocument(item)
            }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                IPadShelfCardCover(
                    item: item,
                    isFavorite: item.kind.opensInsideLeafspan && workspace.isFavorite(item),
                    badgeLabel: kindBadgeLabel(for: item.kind)
                )
                .overlay(alignment: .topTrailing) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.mutedInk)
                            .background(Circle().fill(appearance.theme.canvas.opacity(0.92)).padding(2))
                            .padding(8)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(appearance.theme.accent, lineWidth: isSelected ? 2.2 : 0)
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(subtitle(for: item))
                        .font(.caption2)
                        .foregroundStyle(appearance.theme.mutedInk)
                        .lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(IPadShelfCardButtonStyle())
        .hoverEffect(.lift)
        .accessibilityIdentifier("leafspan.library.card.\(item.url.lastPathComponent)")
        .draggable(item.url)
        .contextMenu { documentContextMenu(for: item) }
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
        let tint = item.kind.iPadTint(theme: appearance.theme)
        let isFav = item.kind.opensInsideLeafspan && workspace.isFavorite(item)
        let isSelected = isSelecting && selectedDocumentIDs.contains(item.id)
        return HStack(spacing: 12) {
            Button {
                if isSelecting {
                    toggleSelection(for: item)
                } else if item.kind == .folder {
                    folderStack.append(item)
                } else if item.kind.opensInsideLeafspan {
                    onOpenDocument(item)
                }
            } label: {
                HStack(spacing: 12) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.mutedInk)
                    }
                    Image(systemName: item.kind.iPadSymbolName)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(tint)
                        .frame(width: 34, height: 34)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.11)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(appearance.theme.ink).lineLimit(1)
                        Text(subtitle(for: item)).font(.caption).foregroundStyle(appearance.theme.mutedInk).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.library.row.\(item.url.lastPathComponent)")

            if item.kind.opensInsideLeafspan {
                Button {
                    workspace.toggleFavorite(item)
                } label: {
                    Image(systemName: isFav ? "star.fill" : "star")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isFav ? appearance.theme.accent : appearance.theme.mutedInk.opacity(0.55))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFav ? String(localized: "Remove Favorite") : String(localized: "Add to Favorites"))
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk.opacity(0.7))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isSelected ? appearance.theme.selectionFill : appearance.theme.surface.opacity(0.65)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isSelected ? appearance.theme.accent.opacity(0.55) : appearance.theme.hairline.opacity(0.6), lineWidth: isSelected ? 1.2 : 0.5))
        .hoverEffect(.highlight)
        .draggable(item.url)
        .contextMenu { documentContextMenu(for: item) }
    }

    @ViewBuilder
    private var searchResultsShelf: some View {
        if workspace.isSearching && workspace.searchResult.hits.isEmpty {
            VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity)
        } else if workspace.searchResult.hits.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "magnifyingglass").font(.system(size: 28, weight: .light)).foregroundStyle(appearance.theme.mutedInk)
                Text(String(localized: "No Results")).font(.headline).foregroundStyle(appearance.theme.ink)
                Text(String(localized: "No matching notes found.")).font(.subheadline).foregroundStyle(appearance.theme.secondaryInk)
                Spacer()
            }.frame(maxWidth: .infinity)
        } else {
            let allHits = workspace.searchResult.hits
            let visibleHits = allHits.prefix(searchVisibleLimit)
            let prefetchIdx = max(0, visibleHits.count - 4)
            let hasMoreHits = searchVisibleLimit < allHits.count
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(Array(visibleHits.enumerated()), id: \.element.id) { idx, hit in
                        Button {
                            if let url = hit.localFileURL, let doc = workspace.document(at: url) {
                                onOpenDocument(doc)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.title).font(.subheadline.weight(.semibold)).foregroundStyle(appearance.theme.ink).lineLimit(1)
                                if !hit.sourceLocation.isEmpty {
                                    Text(hit.sourceLocation).font(.caption2).foregroundStyle(appearance.theme.mutedInk).lineLimit(1)
                                }
                                if let snippet = hit.snippet, !snippet.isEmpty {
                                    Text(snippet).font(.caption).foregroundStyle(appearance.theme.secondaryInk).lineLimit(2)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(appearance.theme.surface))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if idx >= prefetchIdx && searchVisibleLimit < allHits.count {
                                searchVisibleLimit = min(allHits.count, searchVisibleLimit + 20)
                            }
                        }
                    }

                    if hasMoreHits {
                        HStack(spacing: 12) {
                            Text(
                                String(
                                    format: String(localized: "Showing %lld of %lld"),
                                    Int64(visibleHits.count),
                                    Int64(allHits.count)
                                )
                            )
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(appearance.theme.mutedInk)

                            Button {
                                searchVisibleLimit = min(allHits.count, searchVisibleLimit + 20)
                            } label: {
                                Text(String(localized: "Load More"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(appearance.theme.accent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule(style: .continuous).fill(appearance.theme.surface))
                                    .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 12)
                        .onAppear {
                            searchVisibleLimit = min(allHits.count, searchVisibleLimit + 20)
                        }
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 16)
            }
        }
    }

    private var emptyShelfTitle: String {
        if currentFolder != nil {
            return String(localized: "This folder is empty.")
        }
        switch selectedSection {
        case .all, .notes: return String(localized: "This folder is empty.")
        case .recent: return String(localized: "No Recent Documents")
        case .favorites: return String(localized: "No Favorites Yet")
        case .handwritten: return String(localized: "No Handwritten Notes Yet")
        case .pdfs: return String(localized: "No PDFs Yet")
        case .mindMaps: return String(localized: "No Mind Maps Yet")
        }
    }

    private var emptyShelfSubtitle: String? {
        guard currentFolder == nil else { return nil }
        switch selectedSection {
        case .favorites: return String(localized: "Long-press any document to add it to Favorites.")
        case .handwritten: return String(localized: "Create a sketch, flowchart, or Apple Pencil notebook.")
        case .pdfs: return String(localized: "Import PDFs to read, highlight, and study side by side.")
        default: return nil
        }
    }

    private var emptyShelfView: some View {
        VStack(spacing: 16) {
            Spacer()
            ZStack {
                Circle()
                    .fill(appearance.theme.surface)
                    .frame(width: 76, height: 76)
                    .overlay(Circle().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                Image(systemName: selectedSection.symbolName)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(appearance.theme.accent.opacity(0.85))
            }

            VStack(spacing: 6) {
                Text(emptyShelfTitle)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                if let sub = emptyShelfSubtitle {
                    Text(sub)
                        .font(.subheadline)
                        .foregroundStyle(appearance.theme.mutedInk)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                }
            }

            HStack(spacing: 10) {
                switch selectedSection {
                case .handwritten:
                    Button { onCreateHandwritten(currentFolder?.url) } label: {
                        Label(String(localized: "New Handwritten Note"), systemImage: "pencil.and.scribble")
                    }
                    .buttonStyle(.borderedProminent)
                case .pdfs:
                    Button { onImportFile(currentFolder?.url) } label: {
                        Label(String(localized: "Import File…"), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                case .mindMaps:
                    Button { onCreateMindMap(currentFolder?.url) } label: {
                        Label(String(localized: "New Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .buttonStyle(.borderedProminent)
                case .favorites:
                    Button { selectedSection = .all } label: {
                        Label(String(localized: "All Files"), systemImage: "square.grid.2x2")
                    }
                    .buttonStyle(.bordered)
                case .all, .recent, .notes:
                    Button { onCreateNote(currentFolder?.url) } label: {
                        Label(String(localized: "New Note"), systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    Button { onCreateStarterGuide(currentFolder?.url) } label: {
                        Label(String(localized: "Create Starter Guide"), systemImage: "sparkles")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(32)
    }

    private var batchActionBar: some View {
        let count = selectedDocumentIDs.count
        let allSelected = !cachedDisplayedItems.isEmpty && count == cachedDisplayedItems.count
        let movableDocs = selectedOpenableDocuments
        return IPadFloatingGlassPill(cornerRadius: 20) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                Text(String(format: String(localized: "%d selected"), count))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(appearance.theme.ink)
                    .padding(.leading, 6)

                Button {
                    if allSelected {
                        selectedDocumentIDs.removeAll()
                    } else {
                        selectedDocumentIDs = Set(cachedDisplayedItems.map(\.id))
                    }
                } label: {
                    Text(allSelected ? String(localized: "Deselect All") : String(localized: "Select All"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appearance.theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(appearance.theme.selectionFill))
                }
                .buttonStyle(.plain)

                Rectangle()
                    .fill(appearance.theme.hairline)
                    .frame(width: 0.75, height: 18)

                Button {
                    let targets = selectedOpenableDocuments
                    guard !targets.isEmpty else { return }
                    let shouldUnfavorite = allSelectedAreFavorites
                    for doc in targets {
                        if shouldUnfavorite == workspace.isFavorite(doc) {
                            workspace.toggleFavorite(doc)
                        }
                    }
                    showShelfToast(
                        shouldUnfavorite
                            ? String(format: String(localized: "Removed %d from Favorites"), targets.count)
                            : String(format: String(localized: "Added %d to Favorites"), targets.count)
                    )
                } label: {
                    Label(
                        allSelectedAreFavorites ? String(localized: "Unfavorite") : String(localized: "Favorite"),
                        systemImage: allSelectedAreFavorites ? "star.slash" : "star"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(movableDocs.isEmpty ? appearance.theme.mutedInk : appearance.theme.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .disabled(movableDocs.isEmpty)

                if let rootURL = workspace.root {
                    let excludedFolderIDs = selectedDocumentIDs
                    let destinationFolders = workspace.allFolders.filter { !excludedFolderIDs.contains($0.id) }
                    Menu {
                        Button {
                            var moved = 0
                            for doc in movableDocs {
                                if workspace.moveDocument(doc, toFolder: rootURL) {
                                    moved += 1
                                }
                            }
                            exitSelectionMode()
                            if moved > 0 {
                                showShelfToast(String(format: String(localized: "Moved %d items"), moved))
                            }
                        } label: {
                            Label(String(localized: "Workspace Root"), systemImage: "house")
                        }
                        ForEach(destinationFolders) { folder in
                            Button {
                                var moved = 0
                                for doc in movableDocs {
                                    if workspace.moveDocument(doc, toFolder: folder.url) {
                                        moved += 1
                                    }
                                }
                                exitSelectionMode()
                                if moved > 0 {
                                    showShelfToast(String(format: String(localized: "Moved %d items"), moved))
                                }
                            } label: {
                                Label(folder.name, systemImage: "folder")
                            }
                        }
                    } label: {
                        Label(String(localized: "Move"), systemImage: "folder")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(movableDocs.isEmpty ? appearance.theme.mutedInk : appearance.theme.ink)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                    }
                    .disabled(movableDocs.isEmpty)
                }

                Button(role: .destructive) {
                    showsBatchDeleteAlert = true
                } label: {
                    Label(String(localized: "Delete"), systemImage: "trash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(count == 0 ? appearance.theme.mutedInk : Color.red)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .disabled(count == 0)

                Rectangle()
                    .fill(appearance.theme.hairline)
                    .frame(width: 0.75, height: 18)

                Button {
                    exitSelectionMode()
                } label: {
                    Text(String(localized: "Cancel"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .fixedSize(horizontal: !isCompact, vertical: true)
        }
    }

    @ViewBuilder
    private func documentContextMenu(for item: LeafspanDocument) -> some View {
        if !isSearchActive {
            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    isSelecting = true
                    selectedDocumentIDs.insert(item.id)
                }
            } label: {
                Label(String(localized: "Select Items"), systemImage: "checkmark.circle")
            }
            Divider()
        }
        if item.kind.opensInsideLeafspan {
            Button {
                openWindow(id: "document-window", value: item.url)
            } label: {
                Label(String(localized: "Open in New Window"), systemImage: "rectangle.badge.plus")
            }
            Button { workspace.toggleFavorite(item) } label: {
                Label(workspace.isFavorite(item) ? String(localized: "Remove Favorite") : String(localized: "Add to Favorites"),
                      systemImage: workspace.isFavorite(item) ? "star.slash" : "star")
            }
            Divider()
            Button { onRenameDocument(item) } label: { Label(String(localized: "Rename"), systemImage: "pencil") }
            Button { workspace.duplicateDocument(item) } label: { Label(String(localized: "Duplicate"), systemImage: "doc.on.doc") }
            if let rootURL = workspace.root {
                let rootPath = rootURL.standardized.path
                let currentParentPath = (item.id as NSString).deletingLastPathComponent
                let folders = workspace.allFolders.filter {
                    $0.id != currentParentPath
                }
                if rootPath != currentParentPath || !folders.isEmpty {
                    Menu {
                        if rootPath != currentParentPath {
                            Button {
                                workspace.moveDocument(item, toFolder: rootURL)
                            } label: {
                                Label(String(localized: "Workspace Root"), systemImage: "house")
                            }
                        }
                        ForEach(folders) { folder in
                            Button {
                                workspace.moveDocument(item, toFolder: folder.url)
                            } label: {
                                Label(folder.name, systemImage: "folder")
                            }
                        }
                    } label: {
                        Label(String(localized: "Move to Folder"), systemImage: "folder")
                    }
                }
            }
            Button { platform.share(url: item.url) } label: { Label(String(localized: "Share"), systemImage: "square.and.arrow.up") }
            Divider()
            Button(role: .destructive) { onDeleteDocument(item) } label: { Label(String(localized: "Delete"), systemImage: "trash") }
        } else if item.kind == .folder {
            Button { onRenameDocument(item) } label: { Label(String(localized: "Rename"), systemImage: "pencil") }
            if let rootURL = workspace.root {
                let rootPath = rootURL.standardized.path
                let currentParentPath = (item.id as NSString).deletingLastPathComponent
                let itemPath = item.id
                let itemPrefix = itemPath.hasSuffix("/") ? itemPath : itemPath + "/"
                let folders = workspace.allFolders.filter {
                    let fPath = $0.id
                    return fPath != currentParentPath
                        && fPath != itemPath
                        && !fPath.hasPrefix(itemPrefix)
                }
                if rootPath != currentParentPath || !folders.isEmpty {
                    Menu {
                        if rootPath != currentParentPath {
                            Button {
                                workspace.moveDocument(item, toFolder: rootURL)
                            } label: {
                                Label(String(localized: "Workspace Root"), systemImage: "house")
                            }
                        }
                        ForEach(folders) { folder in
                            Button {
                                workspace.moveDocument(item, toFolder: folder.url)
                            } label: {
                                Label(folder.name, systemImage: "folder")
                            }
                        }
                    } label: {
                        Label(String(localized: "Move to Folder"), systemImage: "folder")
                    }
                }
            }
            Divider()
            Button(role: .destructive) { onDeleteDocument(item) } label: { Label(String(localized: "Delete"), systemImage: "trash") }
        }
    }

    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    private func subtitle(for item: LeafspanDocument) -> String {
        if item.kind == .folder {
            return "\(item.children.count) \(String(localized: "Items"))"
        }
        let parent = item.url.deletingLastPathComponent().lastPathComponent
        let base = parent.isEmpty ? kindBadgeLabel(for: item.kind) : parent
        if let mod = item.modifiedAt ?? workspace.modificationDates[item.id] {
            let rel = Self.relativeDateFormatter.localizedString(for: mod, relativeTo: Date())
            return "\(base) · \(rel)"
        }
        return base
    }

    private func kindBadgeLabel(for kind: LeafspanDocumentKind) -> String {
        Self.staticKindBadgeLabel(for: kind)
    }

    private nonisolated static func staticKindBadgeLabel(for kind: LeafspanDocumentKind) -> String {
        switch kind {
        case .markdown: "MD"
        case .pdf: "PDF"
        case .handwritten: "NOTE"
        case .mindMap: "MAP"
        case .image: "IMG"
        case .folder: "DIR"
        case .other: "FILE"
        }
    }
}


private struct IPadShelfCardCover: View {
    let item: LeafspanDocument
    let isFavorite: Bool
    let badgeLabel: String

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var thumbnail: UIImage?
    @State private var excerpt: String?
    @State private var refreshRevision = 0

    init(item: LeafspanDocument, isFavorite: Bool, badgeLabel: String) {
        self.item = item
        self.isFavorite = isFavorite
        self.badgeLabel = badgeLabel
        switch item.kind {
        case .pdf, .image, .handwritten:
            _thumbnail = State(initialValue: IPadShelfThumbnailCache.shared.cachedImage(forPath: item.id))
            _excerpt = State(initialValue: nil)
        case .markdown:
            _thumbnail = State(initialValue: nil)
            _excerpt = State(initialValue: IPadShelfThumbnailCache.shared.cachedExcerpt(forPath: item.id, modifiedAt: item.modifiedAt))
        case .mindMap, .folder, .other:
            _thumbnail = State(initialValue: nil)
            _excerpt = State(initialValue: nil)
        }
    }

    var body: some View {
        let tint = item.kind.iPadTint(theme: appearance.theme)
        ZStack(alignment: .topTrailing) {
            if item.kind == .folder {
                folderCover(tint: tint)
            } else {
                documentCover(tint: tint)
            }

            if isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(appearance.theme.accent)
                    .padding(7)
                    .background(Circle().fill(appearance.theme.canvas.opacity(0.92)))
                    .padding(10)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .leafspanThumbnailDidInvalidate)) { note in
            if let path = note.object as? String,
               path == item.id {
                refreshRevision &+= 1
            }
        }
        .task(id: "\(item.id)#\(refreshRevision)") {
            switch item.kind {
            case .pdf, .image, .handwritten:
                if let cached = IPadShelfThumbnailCache.shared.cachedImage(forPath: item.id) {
                    if thumbnail !== cached { thumbnail = cached }
                } else {
                    let loaded = await IPadShelfThumbnailCache.shared.loadThumbnail(for: item)
                    if !Task.isCancelled {
                        thumbnail = loaded
                    }
                }
            case .markdown:
                if let cached = IPadShelfThumbnailCache.shared.cachedExcerpt(forPath: item.id, modifiedAt: item.modifiedAt) {
                    if excerpt != cached { excerpt = cached }
                } else {
                    let loaded = await IPadShelfThumbnailCache.shared.loadMarkdownExcerpt(for: item)
                    if !Task.isCancelled {
                        excerpt = loaded
                    }
                }
            case .mindMap, .folder, .other:
                break
            }
        }
    }

    private func folderCover(tint: Color) -> some View {
        ZStack {
            // Subtle back-sheet depth cue so folders feel tactile & dimensional
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.08))
                .padding(.horizontal, 10)
                .offset(y: -4)

            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [appearance.theme.surface, appearance.theme.surface.opacity(0.92)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(color: Color.black.opacity(0.04), radius: 7, y: 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                )

            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.11))
                        .frame(width: 68, height: 68)
                    Image(systemName: "folder.fill")
                        .font(.system(size: 36, weight: .regular))
                        .foregroundStyle(tint.opacity(0.88))
                }

                Text("\(item.children.count) \(String(localized: "Items"))")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule(style: .continuous).fill(appearance.theme.canvas.opacity(0.9)))
                    .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline.opacity(0.6), lineWidth: 0.5))
            }
        }
        .aspectRatio(0.84, contentMode: .fit)
    }

    private func documentCover(tint: Color) -> some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(appearance.theme.surface)
                .shadow(color: Color.black.opacity(0.05), radius: 8, y: 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                )

            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .leading) {
                        LinearGradient(
                            colors: [Color.black.opacity(0.07), Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 7)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                    )
                    .overlay(alignment: .bottomLeading) {
                        Text(badgeLabel)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .tracking(0.5)
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule(style: .continuous).fill(tint.opacity(0.92)))
                            .padding(10)
                    }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: item.kind.iPadSymbolName)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(tint)
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.12)))
                        Spacer()
                    }

                    if let excerpt, !excerpt.isEmpty {
                        Text(excerpt)
                            .font(.system(size: 10.5, weight: .regular, design: appearance.fontStyle.fontDesign))
                            .foregroundStyle(appearance.theme.secondaryInk)
                            .lineSpacing(2.5)
                            .lineLimit(5)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Spacer(minLength: 4)
                        VStack(alignment: .leading, spacing: 6) {
                            RoundedRectangle(cornerRadius: 2).fill(appearance.theme.ink.opacity(0.12)).frame(height: 5)
                            RoundedRectangle(cornerRadius: 2).fill(appearance.theme.ink.opacity(0.08)).frame(width: 96, height: 5)
                            RoundedRectangle(cornerRadius: 2).fill(appearance.theme.ink.opacity(0.06)).frame(width: 68, height: 5)
                        }
                    }

                    Spacer(minLength: 4)

                    Text(badgeLabel)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(0.5)
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .continuous).fill(tint.opacity(0.12)))
                }
                .padding(13)
            }
        }
        .aspectRatio(0.84, contentMode: .fit)
    }
}

private struct IPadShelfCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.972 : 1.0)
            .opacity(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

private struct IPadQuickCaptureSheet: View {
    let suggestedTags: [String]
    let onCapture: (_ text: String, _ title: String, _ tags: [String], _ openAfterSave: Bool) -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.dismiss) private var dismiss
    @State private var titleText = ""
    @State private var bodyText = ""
    @State private var selectedTags: Set<String> = []
    @FocusState private var bodyFocused: Bool

    private var canSave: Bool {
        !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField(String(localized: "Optional Title (blank appends to Quick Capture.md)"), text: $titleText)
                    .font(.headline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(appearance.theme.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                    )

                if !suggestedTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggestedTags, id: \.self) { tag in
                                let active = selectedTags.contains(tag)
                                Button {
                                    if active { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
                                } label: {
                                    Text("#\(tag)")
                                        .font(.caption.weight(active ? .semibold : .medium))
                                        .foregroundStyle(active ? Color.white : appearance.theme.secondaryInk)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(active ? appearance.theme.accent : appearance.theme.surface)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $bodyText)
                        .font(.body)
                        .focused($bodyFocused)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(appearance.theme.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                        )

                    if bodyText.isEmpty {
                        Text(String(localized: "Capture a quick thought, quote, or link…"))
                            .font(.body)
                            .foregroundStyle(appearance.theme.mutedInk)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .frame(minHeight: 150)

                HStack(spacing: 10) {
                    Button {
                        onCapture(bodyText, titleText, Array(selectedTags).sorted(), false)
                        dismiss()
                    } label: {
                        Text(String(localized: "Save"))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(canSave ? appearance.theme.accent : appearance.theme.mutedInk.opacity(0.3))
                            )
                            .foregroundStyle(Color.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSave)

                    Button {
                        onCapture(bodyText, titleText, Array(selectedTags).sorted(), true)
                        dismiss()
                    } label: {
                        Text(String(localized: "Save & Open"))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(appearance.theme.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                            )
                            .foregroundStyle(canSave ? appearance.theme.ink : appearance.theme.mutedInk)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSave)
                }
            }
            .padding(16)
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Quick Capture"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { bodyFocused = true }
    }
}
