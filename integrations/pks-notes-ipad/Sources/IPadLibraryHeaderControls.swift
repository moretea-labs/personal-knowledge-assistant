import LeafspanShared
import SwiftUI

struct IPadLibraryNewDocumentMenu: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let size: CGFloat
    let isCompact: Bool
    let currentFolderURL: URL?
    let onCreateNote: (URL?) -> Void
    let onQuickCapture: () -> Void
    var onVoiceCapture: (() -> Void)? = nil
    let onCreateHandwritten: (URL?) -> Void
    let onCreateMindMap: (URL?) -> Void
    let onCreateFolder: (URL?) -> Void
    let onCreateStarterGuide: (URL?) -> Void
    let onImportFile: (URL?) -> Void
    let onOpenDocument: (LeafspanDocument) -> Void
    let onShowToast: (String) -> Void

    var body: some View {
        Menu {
            Button { onCreateNote(currentFolderURL) } label: {
                Label(String(localized: "New Note"), systemImage: "doc.badge.plus")
            }
            .accessibilityIdentifier("leafspan.library.newTextNote")
            if !workspace.availableTemplates.isEmpty {
                Menu {
                    ForEach(workspace.availableTemplates) { template in
                        Button {
                            if let doc = workspace.createNoteFromTemplate(template, inDirectory: currentFolderURL) {
                                onOpenDocument(doc)
                            }
                        } label: {
                            Label(template.name, systemImage: "doc.text")
                        }
                    }
                } label: {
                    Label(String(localized: "New from Template"), systemImage: "doc.on.doc")
                }
                .accessibilityIdentifier("leafspan.library.newFromTemplate")
            }
            if !isCompact {
                Button { onQuickCapture() } label: {
                    Label(String(localized: "Quick Note"), systemImage: "bolt.fill")
                }
                .accessibilityIdentifier("leafspan.library.quickCapture")
                if let onVoiceCapture {
                    Button { onVoiceCapture() } label: {
                        Label(String(localized: "Voice Note"), systemImage: "mic.fill")
                    }
                    .accessibilityIdentifier("leafspan.library.voiceCapture")
                }
            }
            Button { onCreateHandwritten(currentFolderURL) } label: {
                Label(String(localized: "Handwritten Canvas"), systemImage: "pencil.and.scribble")
            }
            .accessibilityIdentifier("leafspan.library.newHandwrittenNote")
            Button { onCreateMindMap(currentFolderURL) } label: {
                Label(String(localized: "New Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
            }
            .accessibilityIdentifier("leafspan.library.newMindMap")
            Button { onCreateFolder(currentFolderURL) } label: {
                Label(String(localized: "New Folder"), systemImage: "folder.badge.plus")
            }
            .accessibilityIdentifier("leafspan.library.newFolder")
            Divider()
            Button { onImportFile(currentFolderURL) } label: {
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
            .frame(
                minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
            )
            .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "New"))
        .accessibilityIdentifier("leafspan.library.newMenu")
    }


}

struct IPadLibraryCompactMoreMenu: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let size: CGFloat
    @Binding var showsAppearancePopover: Bool
    var sortOrder: IPadLibrarySortOrder = .name
    var onSelectSortOrder: ((IPadLibrarySortOrder) -> Void)? = nil
    var displayMode: IPadLibraryDisplayMode = .grid
    var onToggleDisplayMode: (() -> Void)? = nil
    var canSelectItems: Bool = false
    var isSelecting: Bool = false
    var onToggleSelectMode: (() -> Void)? = nil
    let onShowProPaywall: () -> Void
    var onShowFeatureGuide: (() -> Void)? = nil

    var body: some View {
        Menu {
            if let onSelectSortOrder {
                Menu {
                    ForEach(IPadLibrarySortOrder.allCases) { order in
                        Button { onSelectSortOrder(order) } label: {
                            if sortOrder == order {
                                Label(order.title, systemImage: "checkmark")
                            } else {
                                Text(order.title)
                            }
                        }
                    }
                } label: {
                    Label(String(localized: "Sort"), systemImage: "arrow.up.arrow.down")
                }
            }
            if let onToggleDisplayMode {
                Button { onToggleDisplayMode() } label: {
                    Label(
                        displayMode == .grid ? String(localized: "List") : String(localized: "Grid"),
                        systemImage: displayMode == .grid ? "list.bullet" : "square.grid.2x2"
                    )
                }
            }
            if canSelectItems, let onToggleSelectMode {
                Button { onToggleSelectMode() } label: {
                    Label(
                        isSelecting ? String(localized: "Done") : String(localized: "Select"),
                        systemImage: "checkmark.circle"
                    )
                }
            }
            if onSelectSortOrder != nil || onToggleDisplayMode != nil || canSelectItems {
                Divider()
            }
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
            if let onShowFeatureGuide {
                Button { onShowFeatureGuide() } label: {
                    Label(String(localized: "Feature Guide"), systemImage: "questionmark.circle")
                }
            }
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
                .frame(
                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                )
                .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "More"))
        .accessibilityIdentifier("leafspan.library.moreMenu")
        .popover(
            isPresented: Binding(
                get: { horizontalSizeClass != .compact && showsAppearancePopover },
                set: { showsAppearancePopover = $0 }
            )
        ) {
            IPadAppearancePopover()
                .environmentObject(appearance)
                .environmentObject(platform)
        }
        .sheet(
            isPresented: Binding(
                get: { horizontalSizeClass == .compact && showsAppearancePopover },
                set: { showsAppearancePopover = $0 }
            )
        ) {
            NavigationStack {
                IPadAppearancePopover()
                    .environmentObject(appearance)
                    .environmentObject(platform)
                    .navigationTitle(String(localized: "Appearance"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(String(localized: "Done")) { showsAppearancePopover = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }


}

struct IPadLibraryBreadcrumbBar: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore

    @Binding var folderStack: [LeafspanDocument]
    var onDropURLs: (([URL], URL?) -> Bool)? = nil

    @State private var targetedBreadcrumbID: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                let isRootTargeted = targetedBreadcrumbID == "__root__"
                Button {
                    folderStack = []
                } label: {
                    Text(String(localized: "All Files"))
                        .font(.system(size: 20, weight: .semibold, design: appearance.fontStyle.fontDesign))
                        .foregroundStyle(isRootTargeted ? appearance.theme.accent : appearance.theme.secondaryInk)
                        .padding(.horizontal, isRootTargeted ? 8 : 0)
                        .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isRootTargeted ? appearance.theme.selectionFill : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .dropDestination(for: URL.self) { urls, _ in
                    guard let onDropURLs else { return false }
                    return onDropURLs(urls, nil)
                } isTargeted: { targeted in
                    guard onDropURLs != nil else { return }
                    withAnimation(.easeInOut(duration: 0.14)) {
                        if targeted {
                            targetedBreadcrumbID = "__root__"
                        } else if targetedBreadcrumbID == "__root__" {
                            targetedBreadcrumbID = nil
                        }
                    }
                }

                ForEach(Array(folderStack.enumerated()), id: \.element.id) { idx, folder in
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.mutedInk)
                    let isLast = idx == folderStack.count - 1
                    let isTargeted = targetedBreadcrumbID == folder.id
                    Button {
                        folderStack = Array(folderStack.prefix(idx + 1))
                    } label: {
                        Text(folder.name)
                            .font(.system(size: 20, weight: isLast ? .bold : .semibold, design: appearance.fontStyle.fontDesign))
                            .foregroundStyle(isTargeted ? appearance.theme.accent : (isLast ? appearance.theme.ink : appearance.theme.secondaryInk))
                            .lineLimit(1)
                            .padding(.horizontal, isTargeted ? 8 : 0)
                            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isTargeted ? appearance.theme.selectionFill : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let onDropURLs else { return false }
                        return onDropURLs(urls, folder.url)
                    } isTargeted: { targeted in
                        guard onDropURLs != nil else { return }
                        withAnimation(.easeInOut(duration: 0.14)) {
                            if targeted {
                                targetedBreadcrumbID = folder.id
                            } else if targetedBreadcrumbID == folder.id {
                                targetedBreadcrumbID = nil
                            }
                        }
                    }
                }
            }
        }
    }


}

struct IPadLibraryCompactSectionStrip: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let selectedSection: IPadLibrarySection
    @Binding var selectedTag: String?
    var selectedFrontmatterFilter: LeafspanFrontmatterFilter? = nil
    let isSearchActive: Bool
    let onSelectSection: (IPadLibrarySection) -> Void
    let onSelectTag: (String) -> Void
    var onClearFrontmatterFilter: (() -> Void)? = nil
    var onShowAllTags: (() -> Void)? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(IPadLibrarySection.compactCoreSections) { section in
                    let isSelected = IPadLibraryFeedControlsPolicy.isSectionActive(
                        section,
                        selectedSection: selectedSection,
                        selectedTag: selectedTag,
                        selectedFrontmatterFilter: selectedFrontmatterFilter,
                        isSearchActive: isSearchActive
                    )
                    Button {
                        onSelectSection(section)
                    } label: {
                        Label(section.title, systemImage: section.symbolName)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : appearance.theme.secondaryInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule(style: .continuous).fill(isSelected ? appearance.theme.accent : appearance.theme.surface))
                            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Menu {
                    if selectedSection.isCompactTypeFilter {
                        Button {
                            onSelectSection(.all)
                        } label: {
                            Label(String(localized: "All Types"), systemImage: "xmark.circle")
                        }
                        Divider()
                    }
                    ForEach(IPadLibrarySection.compactTypeFilterSections) { section in
                        Button {
                            onSelectSection(section)
                        } label: {
                            if IPadLibraryFeedControlsPolicy.isSectionActive(
                                section,
                                selectedSection: selectedSection,
                                selectedTag: selectedTag,
                                selectedFrontmatterFilter: selectedFrontmatterFilter,
                                isSearchActive: false
                            ) {
                                Label(section.title, systemImage: "checkmark")
                            } else {
                                Label(section.title, systemImage: section.symbolName)
                            }
                        }
                    }
                } label: {
                    let typeActive = IPadLibraryFeedControlsPolicy.isCompactTypeFilterActive(
                        selectedSection: selectedSection,
                        selectedTag: selectedTag,
                        selectedFrontmatterFilter: selectedFrontmatterFilter,
                        isSearchActive: isSearchActive
                    )
                    Label(
                        typeActive ? selectedSection.title : String(localized: "Type"),
                        systemImage: typeActive ? selectedSection.symbolName : "line.3.horizontal.decrease.circle"
                    )
                    .font(.caption.weight(typeActive ? .semibold : .medium))
                    .foregroundStyle(typeActive ? Color.white : appearance.theme.secondaryInk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule(style: .continuous).fill(typeActive ? appearance.theme.accent : appearance.theme.surface))
                    .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
                }

                if !workspace.tagIndex.tags.isEmpty || !workspace.tagIndex.frontmatterKeys.isEmpty {
                    Menu {
                        if selectedTag != nil || selectedFrontmatterFilter != nil {
                            Button {
                                selectedTag = nil
                                onClearFrontmatterFilter?()
                            } label: {
                                Label(String(localized: "Clear Tag Filter"), systemImage: "xmark.circle")
                            }
                            Divider()
                        }
                        ForEach(Array(workspace.tagIndex.tags.prefix(20))) { summary in
                            Button {
                                onSelectTag(summary.name)
                            } label: {
                                if selectedTag == summary.name {
                                    Label("#\(summary.name) (\(summary.documentCount))", systemImage: "checkmark")
                                } else {
                                    Text("#\(summary.name) (\(summary.documentCount))")
                                }
                            }
                        }
                        if let onShowAllTags {
                            Divider()
                            Button {
                                onShowAllTags()
                            } label: {
                                Label(String(localized: "All Tags & Properties…"), systemImage: "line.3.horizontal.decrease.circle")
                            }
                        }
                    } label: {
                        let tagActive = (selectedTag != nil || selectedFrontmatterFilter != nil) && !isSearchActive
                        let activeLabel: String = {
                            if let selectedTag { return "#\(selectedTag)" }
                            if let fm = selectedFrontmatterFilter {
                                return IPadLibraryFeedControlsPolicy.frontmatterDisplayLabel(fm)
                            }
                            return String(localized: "Tags")
                        }()
                        Label(
                            activeLabel,
                            systemImage: selectedFrontmatterFilter != nil && selectedTag == nil ? "tag.square" : "number"
                        )
                        .font(.caption.weight(tagActive ? .semibold : .medium))
                        .foregroundStyle(tagActive ? Color.white : appearance.theme.secondaryInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule(style: .continuous).fill(tagActive ? appearance.theme.accent : appearance.theme.surface))
                        .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

struct IPadLibrarySearchField: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let isCompact: Bool
    @Binding var isCompactSearchExpanded: Bool

    private var isSearchActive: Bool {
        !workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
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
                        .frame(
                            minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear Search"))
                .accessibilityIdentifier("leafspan.library.searchClear")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, (isSearchActive || (isCompact && isCompactSearchExpanded)) ? 0 : 12)
        .frame(height: 36)
        .background(Capsule(style: .continuous).fill(appearance.theme.surface))
        .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
    }
}

struct IPadLibrarySortMenuButton: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let size: CGFloat
    let sortOrder: IPadLibrarySortOrder
    let onSelectSortOrder: (IPadLibrarySortOrder) -> Void

    var body: some View {
        Menu {
            ForEach(IPadLibrarySortOrder.allCases) { order in
                Button {
                    onSelectSortOrder(order)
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
                .frame(
                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                )
                .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "Sort"))
        .accessibilityIdentifier("leafspan.library.sortMenu")
    }
}

struct IPadLibraryDisplayModeButton: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let size: CGFloat
    let displayMode: IPadLibraryDisplayMode
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            Image(systemName: displayMode == .grid ? "list.bullet" : "square.grid.2x2")
                .font(.system(size: 14.5, weight: .medium))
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
        .accessibilityLabel(displayMode == .grid ? String(localized: "List") : String(localized: "Grid"))
        .accessibilityIdentifier("leafspan.library.displayMode")
    }
}

struct IPadLibraryCompactRecentActionStrip: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let onCreateNote: () -> Void
    let onCreateHandwritten: () -> Void
    let onQuickOpen: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            actionPill(
                title: String(localized: "New Note"),
                systemImage: "doc.badge.plus",
                tint: appearance.theme.accent,
                identifier: "leafspan.library.homeNewNote",
                action: onCreateNote
            )
            actionPill(
                title: String(localized: "Handwritten"),
                systemImage: "pencil.and.scribble",
                tint: appearance.theme.secondaryInk,
                identifier: "leafspan.library.homeHandwritten",
                action: onCreateHandwritten
            )
            actionPill(
                title: String(localized: "Quick Open"),
                systemImage: "magnifyingglass",
                tint: appearance.theme.secondaryInk,
                identifier: "leafspan.library.homeQuickOpen",
                action: onQuickOpen
            )
        }
    }

    private func actionPill(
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
            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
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
}

struct IPadLibraryPaginationFooter: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let visibleCount: Int
    let totalCount: Int
    let onLoadMore: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(
                String(
                    format: String(localized: "Showing %lld of %lld"),
                    Int64(visibleCount),
                    Int64(totalCount)
                )
            )
            .font(.caption.monospacedDigit())
            .foregroundStyle(appearance.theme.mutedInk)

            Button(action: onLoadMore) {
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
                    .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .padding(.bottom, 26)
    }
}

struct IPadLibrarySelectModeButton: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let size: CGFloat
    let isCompact: Bool
    let isSelecting: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            Group {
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
            .frame(
                minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelecting ? String(localized: "Done") : String(localized: "Select"))
        .accessibilityIdentifier("leafspan.library.selectMode")
    }
}

enum IPadLibraryDocumentSorter {
    nonisolated static func sort(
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
}
