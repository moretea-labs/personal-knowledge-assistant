import LeafspanShared
import SwiftUI

/// Top header bar for `IPadLibraryHubView`, covering compact and regular shelf toolbars.
struct IPadLibraryShelfHeader: View {
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let selectedSection: IPadLibrarySection
    let selectedTag: String?
    var selectedFrontmatterFilter: LeafspanFrontmatterFilter? = nil
    @Binding var folderStack: [LeafspanDocument]
    let isSearchActive: Bool
    let isCompact: Bool
    let isSelecting: Bool
    let isShortNotesFeedActive: Bool
    let displayedItemsCount: Int
    let sortOrder: IPadLibrarySortOrder
    @Binding var sortOrderRaw: String
    let displayMode: IPadLibraryDisplayMode
    @Binding var displayModeRaw: String
    @Binding var isCompactSearchExpanded: Bool
    @Binding var showsAppearancePopover: Bool

    let onSelectTag: (String) -> Void
    var onClearFrontmatterFilter: (() -> Void)? = nil
    let onToggleSelectionMode: () -> Void
    let onCreateNote: (URL?) -> Void
    let onQuickCapture: () -> Void
    let onVoiceCapture: () -> Void
    let onCreateHandwritten: (URL?) -> Void
    let onCreateMindMap: (URL?) -> Void
    let onCreateFolder: (URL?) -> Void
    let onCreateStarterGuide: (URL?) -> Void
    let onImportFile: (URL?) -> Void
    let onOpenDocument: (LeafspanDocument) -> Void
    let onShowToast: (String) -> Void
    let onShowProPaywall: () -> Void
    let onShowFeatureGuide: () -> Void
    let onDropURLs: ([URL], URL?, String) -> Bool

    private var currentFolder: LeafspanDocument? {
        IPadLibraryFeedControlsPolicy.effectiveCurrentFolder(
            section: selectedSection,
            selectedTag: selectedTag,
            selectedFrontmatterFilter: selectedFrontmatterFilter,
            folderStack: folderStack
        )
    }

    var body: some View {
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
                    IPadLibrarySearchField(isCompact: isCompact, isCompactSearchExpanded: $isCompactSearchExpanded)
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
                IPadLibrarySearchField(isCompact: isCompact, isCompactSearchExpanded: $isCompactSearchExpanded)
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
                        displayedItemsCount: displayedItemsCount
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
            if IPadLibraryFeedControlsPolicy.shouldShowFolderBreadcrumb(
                section: selectedSection,
                selectedTag: selectedTag,
                selectedFrontmatterFilter: selectedFrontmatterFilter,
                folderStack: folderStack,
                isSearchActive: isSearchActive
            ) {
                breadcrumbBar
            } else if let selectedTag, !isSearchActive {
                filterHeaderTitle(
                    "#\(selectedTag)",
                    clearLabel: String(localized: "Clear Tag Filter"),
                    clearIdentifier: "leafspan.library.clearTagFilter"
                ) {
                    onSelectTag(selectedTag)
                }
            } else if let selectedFrontmatterFilter, !isSearchActive {
                filterHeaderTitle(
                    IPadLibraryFeedControlsPolicy.frontmatterDisplayLabel(selectedFrontmatterFilter),
                    clearLabel: String(localized: "Clear Filter"),
                    clearIdentifier: "leafspan.library.clearFrontmatterFilter"
                ) {
                    onClearFrontmatterFilter?()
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

    private func filterHeaderTitle(
        _ title: String,
        clearLabel: String,
        clearIdentifier: String,
        onClear: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: isCompact ? 22 : 26, weight: .bold, design: appearance.fontStyle.fontDesign))
                .tracking(-0.3)
                .foregroundStyle(appearance.theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Button(action: onClear) {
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
            .accessibilityLabel(clearLabel)
            .accessibilityIdentifier(clearIdentifier)
        }
    }

    private var breadcrumbBar: some View {
        IPadLibraryBreadcrumbBar(folderStack: $folderStack) { urls, targetURL in
            let destName: String
            if let targetURL,
               let match = folderStack.first(where: { LeafspanWorkspacePathUtilities.isSamePath($0.url, targetURL) }) {
                destName = match.name
            } else {
                destName = String(localized: "All Files")
            }
            return onDropURLs(urls, targetURL, destName)
        }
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
        IPadLibrarySelectModeButton(
            size: size,
            isCompact: isCompact,
            isSelecting: isSelecting,
            onToggle: onToggleSelectionMode
        )
    }

    private func newDocumentMenu(size: CGFloat) -> some View {
        IPadLibraryNewDocumentMenu(
            size: size,
            isCompact: isCompact,
            currentFolderURL: currentFolder?.url,
            onCreateNote: onCreateNote,
            onQuickCapture: onQuickCapture,
            onVoiceCapture: onVoiceCapture,
            onCreateHandwritten: onCreateHandwritten,
            onCreateMindMap: onCreateMindMap,
            onCreateFolder: onCreateFolder,
            onCreateStarterGuide: onCreateStarterGuide,
            onImportFile: onImportFile,
            onOpenDocument: onOpenDocument,
            onShowToast: onShowToast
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
                displayedItemsCount: displayedItemsCount
            ),
            isSelecting: isSelecting,
            onToggleSelectMode: onToggleSelectionMode,
            onShowProPaywall: onShowProPaywall,
            onShowFeatureGuide: onShowFeatureGuide
        )
    }
}
