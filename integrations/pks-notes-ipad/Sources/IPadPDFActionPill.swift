import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

enum IPadPDFSearchPresentationKind: Equatable {
    case sheet
    case popover
}

enum IPadPDFSearchPresentationPolicy {
    static func presentationKind(isCompact: Bool) -> IPadPDFSearchPresentationKind {
        isCompact ? .sheet : .popover
    }
}

enum IPadPDFActionPillLayoutPolicy {
    static var minimumInteractiveTarget: CGFloat {
        LeafspanDesignMetrics.minimumInteractiveTarget
    }

    static func spacing(isCompact: Bool) -> CGFloat {
        isCompact ? 0 : 2
    }

    static func horizontalPadding(isCompact: Bool) -> CGFloat {
        isCompact ? 6 : 8
    }

    static func dividerHorizontalPadding(isCompact: Bool) -> CGFloat {
        isCompact ? 2 : 4
    }
}

extension View {
    func pdfPillInteractiveTarget() -> some View {
        frame(
            minWidth: IPadPDFActionPillLayoutPolicy.minimumInteractiveTarget,
            minHeight: IPadPDFActionPillLayoutPolicy.minimumInteractiveTarget
        )
        .contentShape(Rectangle())
    }
}

struct IPadPDFActionPill<SearchPopover: View, OutlinePopover: View, HighlightsPopover: View>: View {
    let currentPage: Int
    let pageCount: Int
    let hasPageReference: Bool
    let copiedReference: Bool
    let draggableCitation: String
    let isPDFPaneActive: Bool
    let hasOutlineItems: Bool
    let isOutlinePresented: Binding<Bool>
    @Binding var showsPDFSearch: Bool
    @Binding var showsPDFHighlights: Bool
    @Binding var showsPDFDictation: Bool
    @Binding var highlightRequest: IPadPDFHighlightRequest?
    @Binding var pdfLastMarkupTypeKey: String
    @Binding var pdfLastMarkupColorKey: String
    let hasSelectedAnnotation: Bool
    let canUndo: Bool
    let canRedo: Bool
    let highlightsCount: Int
    var citedRegionsCount: Int = 0
    var onShowPageManager: (() -> Void)? = nil
    var onShowExport: (() -> Void)? = nil
    let isPDFInkMode: Bool
    let isRegionExcerptMode: Bool
    let pdfDarkComfort: Bool
    var layoutMode: IPadPDFPageLayoutMode = .singlePage
    var scrollDirection: IPadPDFScrollDirection = .vertical
    var onSelectLayoutMode: ((IPadPDFPageLayoutMode) -> Void)? = nil
    var onSelectScrollDirection: ((IPadPDFScrollDirection) -> Void)? = nil
    let hasStudyNote: Bool
    let showsStudyNote: Bool
    let isCompact: Bool
    let theme: IPadActiveTheme
    let onPreviousPage: () -> Void
    let onNextPage: () -> Void
    let onCiteAction: () -> Void
    let onToggleOutline: () -> Void
    let onPrimaryHighlight: () -> Void
    let onAddStickyNote: () -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onClearSelection: () -> Void
    let onShowHighlights: () -> Void
    let onToggleInkMode: () -> Void
    let onToggleRegionExcerpt: () -> Void
    let onInsertTaskExcerpt: () -> Void
    let onToggleDarkComfort: () -> Void
    let onToggleStudyNote: () -> Void
    let onChooseStudyNote: () -> Void
    let onCreateStudyNote: () -> Void
    let onCreateHandwrittenStudyNote: () -> Void
    let onCreateMindMapFromPDF: () -> Void
    let onInsertPageReference: () -> Void
    let onDictateSummary: (String) -> Void
    var onPrimaryInteraction: (() -> Void)? = nil
    var onHighlightsDismiss: (() -> Void)? = nil
    var onDictationDismiss: (() -> Void)? = nil
    @ViewBuilder let searchPopover: () -> SearchPopover
    @ViewBuilder let outlinePopover: () -> OutlinePopover
    @ViewBuilder let highlightsPopover: () -> HighlightsPopover

    var body: some View {
        IPadFloatingGlassPill(cornerRadius: 20) {
            if isCompact {
                HStack(spacing: IPadPDFActionPillLayoutPolicy.spacing(isCompact: true)) {
                    pageNavigationControls
                    divider
                    highlightMenu
                    IPadDictationSummaryButton(
                        theme: theme,
                        compact: true,
                        isCompactLayout: true,
                        pageNumber: currentPage,
                        isPresented: $showsPDFDictation,
                        onPrimaryInteraction: onPrimaryInteraction,
                        onInsertSummary: onDictateSummary
                    )
                    searchButton
                    compactMoreMenu
                }
                .padding(.horizontal, IPadPDFActionPillLayoutPolicy.horizontalPadding(isCompact: true))
                .padding(.vertical, 2)
                .background {
                    Color.clear
                        .sheet(isPresented: isOutlinePresented) {
                            outlinePopover()
                        }
                }
                .background {
                    Color.clear
                        .sheet(isPresented: $showsPDFHighlights, onDismiss: onHighlightsDismiss) {
                            highlightsPopover()
                        }
                }
                .background {
                    Color.clear
                        .sheet(isPresented: $showsPDFDictation, onDismiss: onDictationDismiss) {
                            IPadPDFDictationSheet(
                                theme: theme,
                                pageNumber: currentPage,
                                onInsertSummary: onDictateSummary
                            )
                        }
                }
                .background {
                    Color.clear
                        .sheet(isPresented: $showsPDFSearch) {
                            searchPopover()
                        }
                }
            } else {
                HStack(spacing: IPadPDFActionPillLayoutPolicy.spacing(isCompact: false)) {
                    pageNavigationControls
                    if hasPageReference {
                        divider
                        citeButton
                    }
                    IPadDictationSummaryButton(
                        theme: theme,
                        compact: true,
                        isCompactLayout: false,
                        pageNumber: currentPage,
                        isPresented: $showsPDFDictation,
                        onPrimaryInteraction: onPrimaryInteraction,
                        onDismiss: onDictationDismiss,
                        onInsertSummary: onDictateSummary
                    )
                    divider
                    searchButton
                    if hasOutlineItems {
                        outlineButton
                    }
                    if onShowPageManager != nil {
                        pageManagerButton
                    }
                    if citedRegionsCount > 0 {
                        citedBadgeButton
                    }
                    highlightMenu
                    regionExcerptButton
                    inkModeButton
                    displayModeMenu
                    darkComfortButton
                    divider
                    studyNoteMenu
                }
                .padding(.horizontal, IPadPDFActionPillLayoutPolicy.horizontalPadding(isCompact: false))
                .padding(.vertical, 2)
                .fixedSize(horizontal: true, vertical: true)
            }
        }
    }

    private var compactMoreMenu: some View {
        IPadPDFCompactMoreMenu(
            hasPageReference: hasPageReference,
            copiedReference: copiedReference,
            hasOutlineItems: hasOutlineItems,
            isOutlinePresented: isOutlinePresented,
            showsPDFHighlights: $showsPDFHighlights,
            showsPDFSearch: $showsPDFSearch,
            showsPDFDictation: $showsPDFDictation,
            highlightsCount: highlightsCount,
            citedRegionsCount: citedRegionsCount,
            isPDFInkMode: isPDFInkMode,
            isRegionExcerptMode: isRegionExcerptMode,
            pdfDarkComfort: pdfDarkComfort,
            scrollDirection: scrollDirection,
            hasStudyNote: hasStudyNote,
            showsStudyNote: showsStudyNote,
            theme: theme,
            onCiteAction: onCiteAction,
            onShowPageManager: onShowPageManager,
            onToggleOutline: onToggleOutline,
            onShowHighlights: onShowHighlights,
            onPrimaryHighlight: onPrimaryHighlight,
            onAddStickyNote: onAddStickyNote,
            onToggleRegionExcerpt: onToggleRegionExcerpt,
            onToggleInkMode: onToggleInkMode,
            onToggleDarkComfort: onToggleDarkComfort,
            onSelectScrollDirection: onSelectScrollDirection,
            onToggleStudyNote: onToggleStudyNote,
            onChooseStudyNote: onChooseStudyNote,
            onCreateStudyNote: onCreateStudyNote,
            onCreateHandwrittenStudyNote: onCreateHandwrittenStudyNote,
            onCreateMindMapFromPDF: onCreateMindMapFromPDF,
            onInsertTaskExcerpt: onInsertTaskExcerpt,
            onShowExport: onShowExport,
            onInsertPageReference: onInsertPageReference
        )
    }

    private var divider: some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(width: 1, height: 18)
            .padding(.horizontal, IPadPDFActionPillLayoutPolicy.dividerHorizontalPadding(isCompact: isCompact))
    }

    @ViewBuilder
    private var pageNavigationControls: some View {
        Button {
            onPrimaryInteraction?()
            onPreviousPage()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 14, weight: .semibold))
                .pdfPillInteractiveTarget()
        }
        .buttonStyle(.plain)
        .disabled(currentPage <= 1)
        .foregroundStyle(currentPage <= 1 ? theme.mutedInk : theme.ink)
        .accessibilityLabel(String(localized: "Previous Page"))

        Text(
            IPadPDFDisplayConfiguration.pageIndicatorText(
                currentPage: currentPage,
                pageCount: pageCount,
                layoutMode: layoutMode,
                isCompact: isCompact
            )
        )
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 6)

        Button {
            onPrimaryInteraction?()
            onNextPage()
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .pdfPillInteractiveTarget()
        }
        .buttonStyle(.plain)
        .disabled(currentPage >= pageCount)
        .foregroundStyle(currentPage >= pageCount ? theme.mutedInk : theme.ink)
        .accessibilityLabel(String(localized: "Next Page"))
    }

    private var citeButton: some View {
        Button {
            onCiteAction()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: copiedReference ? "checkmark" : (showsStudyNote ? "text.badge.plus" : "quote.opening"))
                    .font(.system(size: 13, weight: .semibold))
                Text(copiedReference ? String(localized: "Copied") : String(localized: "Cite"))
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(copiedReference ? theme.accent : theme.ink)
            .padding(.horizontal, 10)
            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .draggable(draggableCitation)
    }

    private var searchButton: some View {
        Button {
            onPrimaryInteraction?()
            if !showsPDFSearch {
                IPadPDFActionPillModalBridge.preparePresentation(
                    for: .search,
                    isOutlinePresented: isOutlinePresented,
                    showsHighlights: $showsPDFHighlights,
                    showsSearch: $showsPDFSearch,
                    showsDictation: $showsPDFDictation
                )
            }
            showsPDFSearch.toggle()
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(showsPDFSearch ? theme.accent : theme.ink)
                .pdfPillInteractiveTarget()
        }
        .buttonStyle(.plain)
        .conditionalKeyboardShortcut(isPDFPaneActive, "f", modifiers: .command)
        .accessibilityLabel(String(localized: "Search PDF"))
        .accessibilityAddTraits(showsPDFSearch ? .isSelected : [])
        .accessibilityRemoveTraits(showsPDFSearch ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.pdf.search")
        .popover(
            isPresented: Binding(
                get: {
                    IPadPDFSearchPresentationPolicy.presentationKind(isCompact: isCompact) == .popover
                        && showsPDFSearch
                },
                set: { showsPDFSearch = $0 }
            )
        ) {
            searchPopover().adaptivePopoverFrame(width: 340, height: 420)
        }
    }

    private var outlineButton: some View {
        Button {
            onPrimaryInteraction?()
            onToggleOutline()
        } label: {
            Image(systemName: "list.bullet.indent")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isOutlinePresented.wrappedValue ? theme.accent : theme.ink)
                .pdfPillInteractiveTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Outline"))
        .accessibilityAddTraits(isOutlinePresented.wrappedValue ? .isSelected : [])
        .accessibilityRemoveTraits(isOutlinePresented.wrappedValue ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.pdf.outline")
        .popover(isPresented: isOutlinePresented) {
            outlinePopover().adaptivePopoverFrame(width: 320, height: 420)
        }
    }

    private var citedBadgeButton: some View {
        Button {
            onPrimaryInteraction?()
            IPadPDFActionPillModalBridge.preparePresentation(
                for: .highlights,
                isOutlinePresented: isOutlinePresented,
                showsHighlights: $showsPDFHighlights,
                showsSearch: $showsPDFSearch,
                showsDictation: $showsPDFDictation
            )
            onShowHighlights()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "text.quote")
                    .font(.system(size: 12, weight: .semibold))
                Text("\(citedRegionsCount)")
                    .font(.caption.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(Capsule(style: .continuous).fill(theme.selectionFill))
            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: String(localized: "Cited in Notes (%d)"), citedRegionsCount))
        .accessibilityIdentifier("leafspan.pdf.citedBadge")
    }

    private var highlightMenu: some View {
        IPadPDFHighlightMenu(
            isCompact: isCompact,
            isOutlinePresented: isOutlinePresented,
            showsPDFHighlights: $showsPDFHighlights,
            showsPDFSearch: $showsPDFSearch,
            showsPDFDictation: $showsPDFDictation,
            highlightRequest: $highlightRequest,
            pdfLastMarkupTypeKey: $pdfLastMarkupTypeKey,
            pdfLastMarkupColorKey: $pdfLastMarkupColorKey,
            hasSelectedAnnotation: hasSelectedAnnotation,
            canUndo: canUndo,
            canRedo: canRedo,
            highlightsCount: highlightsCount,
            citedRegionsCount: citedRegionsCount,
            theme: theme,
            onPrimaryInteraction: onPrimaryInteraction,
            onPrimaryHighlight: onPrimaryHighlight,
            onAddStickyNote: onAddStickyNote,
            onUndo: onUndo,
            onRedo: onRedo,
            onClearSelection: onClearSelection,
            onShowHighlights: onShowHighlights,
            highlightsPopover: highlightsPopover
        )
    }

    private var pageManagerButton: some View {
        Button {
            onPrimaryInteraction?()
            onShowPageManager?()
        } label: {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.ink)
                .pdfPillInteractiveTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Pages & Bookmarks"))
        .accessibilityIdentifier("leafspan.pdf.pageManager")
    }

    private var regionExcerptButton: some View {
        Button {
            onPrimaryInteraction?()
            onToggleRegionExcerpt()
        } label: {
            Image(systemName: isRegionExcerptMode ? "crop.rotate" : "crop")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isRegionExcerptMode ? theme.accent : theme.ink)
                .pdfPillInteractiveTarget()
        }
        .buttonStyle(.plain)
        .conditionalKeyboardShortcut(isPDFPaneActive, "e", modifiers: [.command, .shift])
        .accessibilityLabel(String(localized: "Box Excerpt"))
        .accessibilityAddTraits(isRegionExcerptMode ? .isSelected : [])
        .accessibilityRemoveTraits(isRegionExcerptMode ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.pdf.regionExcerpt")
    }

    private var inkModeButton: some View {
        Button {
            onPrimaryInteraction?()
            onToggleInkMode()
        } label: {
            Image(systemName: isPDFInkMode ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isPDFInkMode ? theme.accent : theme.ink)
                .pdfPillInteractiveTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Draw on PDF"))
        .accessibilityAddTraits(isPDFInkMode ? .isSelected : [])
        .accessibilityRemoveTraits(isPDFInkMode ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.pdf.ink")
    }

    private var displayModeIconName: String {
        switch layoutMode {
        case .singlePage:
            return scrollDirection == .horizontal ? "doc.plaintext" : "doc"
        case .twoPageSpread:
            return "book"
        case .bookMode:
            return "book.pages"
        }
    }

    private var displayModeMenu: some View {
        Menu {
            Section(String(localized: "Page Layout")) {
                Button {
                    onSelectLayoutMode?(.singlePage)
                } label: {
                    Label(
                        String(localized: "Single Page"),
                        systemImage: layoutMode == .singlePage ? "checkmark" : "doc"
                    )
                }
                .accessibilityIdentifier("leafspan.pdf.layout.single")
                Button {
                    onSelectLayoutMode?(.twoPageSpread)
                } label: {
                    Label(
                        String(localized: "Two-Page Spread"),
                        systemImage: layoutMode == .twoPageSpread ? "checkmark" : "book"
                    )
                }
                .accessibilityIdentifier("leafspan.pdf.layout.twoUp")
                Button {
                    onSelectLayoutMode?(.bookMode)
                } label: {
                    Label(
                        String(localized: "Book Mode (Cover Separate)"),
                        systemImage: layoutMode == .bookMode ? "checkmark" : "book.pages"
                    )
                }
                .accessibilityIdentifier("leafspan.pdf.layout.book")
            }
            Divider()
            Section(String(localized: "Scroll Direction")) {
                Button {
                    onSelectScrollDirection?(.vertical)
                } label: {
                    Label(
                        String(localized: "Vertical Scroll"),
                        systemImage: scrollDirection == .vertical ? "checkmark" : "arrow.up.and.down"
                    )
                }
                .accessibilityIdentifier("leafspan.pdf.scroll.vertical")
                Button {
                    onSelectScrollDirection?(.horizontal)
                } label: {
                    Label(
                        String(localized: "Horizontal Paging"),
                        systemImage: scrollDirection == .horizontal ? "checkmark" : "arrow.left.and.right"
                    )
                }
                .accessibilityIdentifier("leafspan.pdf.scroll.horizontal")
            }
        } label: {
            Image(systemName: displayModeIconName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(layoutMode == .singlePage && scrollDirection == .vertical ? theme.ink : theme.accent)
                .pdfPillInteractiveTarget()
        }
        .accessibilityLabel(String(localized: "Page Layout"))
        .accessibilityIdentifier("leafspan.pdf.displayMode")
    }

    private var darkComfortButton: some View {
        Button {
            onPrimaryInteraction?()
            onToggleDarkComfort()
        } label: {
            Image(systemName: pdfDarkComfort ? "moon.stars.fill" : "moon.stars")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(pdfDarkComfort ? theme.accent : theme.ink)
                .pdfPillInteractiveTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "PDF Dark Comfort"))
        .accessibilityAddTraits(pdfDarkComfort ? .isSelected : [])
        .accessibilityRemoveTraits(pdfDarkComfort ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.pdf.darkComfort")
    }

    private var studyNoteMenu: some View {
        Menu {
            IPadPDFStudyNoteMenuItems(
                hasStudyNote: hasStudyNote,
                showsStudyNote: showsStudyNote,
                hasPageReference: hasPageReference,
                exportAccessibilityIdentifier: "leafspan.pdf.export.studyMenuItem",
                onToggleStudyNote: onToggleStudyNote,
                onChooseStudyNote: onChooseStudyNote,
                onCreateStudyNote: onCreateStudyNote,
                onCreateHandwrittenStudyNote: onCreateHandwrittenStudyNote,
                onCreateMindMapFromPDF: onCreateMindMapFromPDF,
                onInsertTaskExcerpt: onInsertTaskExcerpt,
                onShowExport: onShowExport,
                onInsertPageReference: onInsertPageReference
            )
        } label: {
            Image(systemName: showsStudyNote ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(showsStudyNote ? theme.accent : theme.ink)
                .pdfPillInteractiveTarget()
        } primaryAction: {
            if hasStudyNote {
                onToggleStudyNote()
            } else {
                onChooseStudyNote()
            }
        }
        .accessibilityLabel(String(localized: "Study Notes"))
        .accessibilityIdentifier("leafspan.pdf.studyNote")
    }
}
