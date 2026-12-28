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

private extension View {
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
        Menu {
            if hasPageReference {
                Button {
                    onCiteAction()
                } label: {
                    Label(
                        copiedReference ? String(localized: "Copied") : String(localized: "Cite"),
                        systemImage: copiedReference ? "checkmark" : (showsStudyNote ? "text.badge.plus" : "quote.opening")
                    )
                }
            }
            if let onShowPageManager {
                Button {
                    onShowPageManager()
                } label: {
                    Label(String(localized: "Pages & Bookmarks"), systemImage: "square.grid.2x2")
                }
                .accessibilityIdentifier("leafspan.pdf.pageManager.menuItem")
            }
            if hasOutlineItems {
                Button {
                    var outline = isOutlinePresented.wrappedValue
                    IPadPDFModalCoordinationPolicy.clearCompetingModals(
                        for: .outline,
                        isOutlinePresented: &outline,
                        showsHighlights: &showsPDFHighlights,
                        showsSearch: &showsPDFSearch,
                        showsDictation: &showsPDFDictation
                    )
                    onToggleOutline()
                } label: {
                    Label(String(localized: "Outline"), systemImage: "list.bullet.indent")
                }
            }
            Button {
                var outline = isOutlinePresented.wrappedValue
                IPadPDFModalCoordinationPolicy.clearCompetingModals(
                    for: .highlights,
                    isOutlinePresented: &outline,
                    showsHighlights: &showsPDFHighlights,
                    showsSearch: &showsPDFSearch,
                    showsDictation: &showsPDFDictation
                )
                if outline != isOutlinePresented.wrappedValue {
                    isOutlinePresented.wrappedValue = outline
                }
                onShowHighlights()
            } label: {
                let totalCount = highlightsCount + citedRegionsCount
                Label(
                    totalCount == 0
                        ? String(localized: "Highlights")
                        : "\(String(localized: "Highlights")) (\(totalCount))",
                    systemImage: "list.bullet.rectangle"
                )
            }
            Divider()
            Button {
                onPrimaryHighlight()
            } label: {
                Label(String(localized: "Highlight"), systemImage: "highlighter")
            }
            Button {
                onAddStickyNote()
            } label: {
                Label(String(localized: "Add Note"), systemImage: "note.text.badge.plus")
            }
            Button {
                onToggleRegionExcerpt()
            } label: {
                Label(String(localized: "Box Excerpt"), systemImage: isRegionExcerptMode ? "crop.rotate" : "crop")
            }
            Button {
                onToggleInkMode()
            } label: {
                Label(String(localized: "Draw on PDF"), systemImage: isPDFInkMode ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
            }
            Button {
                onToggleDarkComfort()
            } label: {
                Label(String(localized: "PDF Dark Comfort"), systemImage: pdfDarkComfort ? "moon.stars.fill" : "moon.stars")
            }
            .accessibilityIdentifier("leafspan.pdf.darkComfort")
            if let onSelectScrollDirection {
                Menu {
                    Button {
                        onSelectScrollDirection(.vertical)
                    } label: {
                        Label(
                            String(localized: "Vertical Scroll"),
                            systemImage: scrollDirection == .vertical ? "checkmark" : "arrow.up.and.down"
                        )
                    }
                    Button {
                        onSelectScrollDirection(.horizontal)
                    } label: {
                        Label(
                            String(localized: "Horizontal Paging"),
                            systemImage: scrollDirection == .horizontal ? "checkmark" : "arrow.left.and.right"
                        )
                    }
                } label: {
                    Label(String(localized: "Page Layout"), systemImage: scrollDirection == .horizontal ? "arrow.left.and.right" : "arrow.up.and.down")
                }
                .accessibilityIdentifier("leafspan.pdf.displayMode.compact")
            }
            Divider()
            if hasStudyNote {
                Button {
                    onToggleStudyNote()
                } label: {
                    Label(
                        showsStudyNote
                            ? String(localized: "Hide Study Note")
                            : String(localized: "Show Study Note"),
                        systemImage: showsStudyNote ? "rectangle" : "rectangle.split.2x1"
                    )
                }
            }
            Button {
                onChooseStudyNote()
            } label: {
                Label(String(localized: "Choose Study Note"), systemImage: "doc.text")
            }
            Button {
                onCreateStudyNote()
            } label: {
                Label(String(localized: "New Study Note"), systemImage: "doc.badge.plus")
            }
            Button {
                onCreateHandwrittenStudyNote()
            } label: {
                Label(String(localized: "New Handwritten Study Note"), systemImage: "pencil.and.scribble")
            }
            Button {
                onCreateMindMapFromPDF()
            } label: {
                Label(String(localized: "Project to Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
            }
            Button {
                onInsertTaskExcerpt()
            } label: {
                Label(String(localized: "Add as Task"), systemImage: "checklist")
            }
            if let onShowExport {
                Divider()
                Button {
                    onShowExport()
                } label: {
                    Label(String(localized: "Export & Print"), systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("leafspan.pdf.export.menuItem")
            }
            if hasStudyNote, hasPageReference {
                Divider()
                Button {
                    onInsertPageReference()
                } label: {
                    Label(
                        String(localized: "Insert Page Reference"),
                        systemImage: "text.badge.plus"
                    )
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle((isPDFInkMode || isRegionExcerptMode || showsStudyNote) ? theme.accent : theme.ink)
                .pdfPillInteractiveTarget()
        }
        .accessibilityLabel(String(localized: "More Actions"))
        .accessibilityIdentifier("leafspan.pdf.more")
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
                var outline = isOutlinePresented.wrappedValue
                IPadPDFModalCoordinationPolicy.clearCompetingModals(
                    for: .search,
                    isOutlinePresented: &outline,
                    showsHighlights: &showsPDFHighlights,
                    showsSearch: &showsPDFSearch,
                    showsDictation: &showsPDFDictation
                )
                if outline != isOutlinePresented.wrappedValue {
                    isOutlinePresented.wrappedValue = outline
                }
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
            var outline = isOutlinePresented.wrappedValue
            IPadPDFModalCoordinationPolicy.clearCompetingModals(
                for: .highlights,
                isOutlinePresented: &outline,
                showsHighlights: &showsPDFHighlights,
                showsSearch: &showsPDFSearch,
                showsDictation: &showsPDFDictation
            )
            if outline != isOutlinePresented.wrappedValue {
                isOutlinePresented.wrappedValue = outline
            }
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
        Menu {
            Button {
                pdfLastMarkupTypeKey = "highlight"
                pdfLastMarkupColorKey = "yellow"
                highlightRequest = .add(color: UIColor.systemYellow.withAlphaComponent(0.45), subtype: .highlight)
            } label: {
                Label(String(localized: "Yellow"), systemImage: "highlighter")
            }
            Button {
                pdfLastMarkupTypeKey = "highlight"
                pdfLastMarkupColorKey = "green"
                highlightRequest = .add(color: UIColor.systemGreen.withAlphaComponent(0.38), subtype: .highlight)
            } label: {
                Label(String(localized: "Green"), systemImage: "highlighter")
            }
            Button {
                pdfLastMarkupTypeKey = "highlight"
                pdfLastMarkupColorKey = "blue"
                highlightRequest = .add(color: UIColor.systemBlue.withAlphaComponent(0.32), subtype: .highlight)
            } label: {
                Label(String(localized: "Blue"), systemImage: "highlighter")
            }
            Button {
                pdfLastMarkupTypeKey = "highlight"
                pdfLastMarkupColorKey = "pink"
                highlightRequest = .add(color: UIColor.systemPink.withAlphaComponent(0.36), subtype: .highlight)
            } label: {
                Label(String(localized: "Pink"), systemImage: "highlighter")
            }
            Divider()
            Button {
                pdfLastMarkupTypeKey = "underline"
                highlightRequest = .add(color: UIColor.systemBlue.withAlphaComponent(0.85), subtype: .underline)
            } label: {
                Label(String(localized: "Underline"), systemImage: "underline")
            }
            Button {
                pdfLastMarkupTypeKey = "strikeOut"
                highlightRequest = .add(color: UIColor.systemRed.withAlphaComponent(0.82), subtype: .strikeOut)
            } label: {
                Label(String(localized: "Strikethrough"), systemImage: "strikethrough")
            }
            Button {
                onAddStickyNote()
            } label: {
                Label(String(localized: "Add Note"), systemImage: "note.text.badge.plus")
            }
            Divider()
            Button(role: .destructive) {
                highlightRequest = .removeInSelection
            } label: {
                Label(String(localized: "Remove Highlight on Selection"), systemImage: "eraser")
            }
            if canUndo {
                Button {
                    onUndo()
                } label: {
                    Label(String(localized: "Undo Last Markup"), systemImage: "arrow.uturn.backward")
                }
            }
            if canRedo {
                Button {
                    onRedo()
                } label: {
                    Label(String(localized: "Redo"), systemImage: "arrow.uturn.forward")
                }
            }
            Button {
                onClearSelection()
            } label: {
                Label(String(localized: "Clear Selection"), systemImage: "xmark.circle")
            }
            Divider()
            Button {
                onShowHighlights()
            } label: {
                let totalCount = highlightsCount + citedRegionsCount
                Label(
                    totalCount == 0
                        ? String(localized: "Highlights")
                        : "\(String(localized: "Highlights")) (\(totalCount))",
                    systemImage: "list.bullet.rectangle"
                )
            }
        } label: {
            Image(systemName: "highlighter")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(hasSelectedAnnotation ? theme.accent : theme.ink)
                .pdfPillInteractiveTarget()
        } primaryAction: {
            onPrimaryInteraction?()
            onPrimaryHighlight()
        }
        .accessibilityLabel(String(localized: "Highlight"))
        .accessibilityIdentifier("leafspan.pdf.highlight")
        .popover(
            isPresented: Binding(
                get: {
                    IPadPDFHighlightsFollowUpPolicy.presentationKind(isCompact: isCompact) == .popover
                        && showsPDFHighlights
                },
                set: { showsPDFHighlights = $0 }
            )
        ) {
            highlightsPopover().adaptivePopoverFrame(width: 340, height: 420)
        }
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
            if hasStudyNote {
                Button {
                    onToggleStudyNote()
                } label: {
                    Label(
                        showsStudyNote
                            ? String(localized: "Hide Study Note")
                            : String(localized: "Show Study Note"),
                        systemImage: showsStudyNote ? "rectangle" : "rectangle.split.2x1"
                    )
                }
            }
            Button {
                onChooseStudyNote()
            } label: {
                Label(String(localized: "Choose Study Note"), systemImage: "doc.text")
            }
            Button {
                onCreateStudyNote()
            } label: {
                Label(String(localized: "New Study Note"), systemImage: "doc.badge.plus")
            }
            Button {
                onCreateHandwrittenStudyNote()
            } label: {
                Label(String(localized: "New Handwritten Study Note"), systemImage: "pencil.and.scribble")
            }
            Button {
                onCreateMindMapFromPDF()
            } label: {
                Label(String(localized: "Project to Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
            }
            Button {
                onInsertTaskExcerpt()
            } label: {
                Label(String(localized: "Add as Task"), systemImage: "checklist")
            }
            if let onShowExport {
                Divider()
                Button {
                    onShowExport()
                } label: {
                    Label(String(localized: "Export & Print"), systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("leafspan.pdf.export.studyMenuItem")
            }
            if hasStudyNote, hasPageReference {
                Divider()
                Button {
                    onInsertPageReference()
                } label: {
                    Label(
                        String(localized: "Insert Page Reference"),
                        systemImage: "text.badge.plus"
                    )
                }
            }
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
