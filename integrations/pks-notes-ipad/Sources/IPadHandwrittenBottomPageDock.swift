import LeafspanShared
import SwiftUI
import UniformTypeIdentifiers

struct IPadHandwrittenBottomPageDock<PagesPopover: View>: View {
    @ObservedObject var inkState: IPadInkHostState
    @ObservedObject var pagesFollowUp: IPadHandwrittenPagesFollowUpController
    @ObservedObject var purchases: LeafspanProPurchases
    let theme: IPadActiveTheme
    let isCompact: Bool
    let isReadOnly: Bool
    let isInfiniteCanvas: Bool
    let isExporting: Bool
    let descriptor: LeafspanInkDocumentDescriptor?
    let activePageCount: Int
    let activePagePaperTemplate: LeafspanInkPaperTemplate
    let activePageNodeCount: Int
    let paperTemplate: LeafspanInkPaperTemplate
    let paperColorStyle: LeafspanInkPaperColorStyle
    let paperSizeLabel: String
    let notebookTitle: String
    let noteFilename: String
    @Binding var currentPageIndex: Int
    @Binding var showsPagesPopover: Bool
    @Binding var showsInsertPageSheet: Bool
    @Binding var showsCoverPickerSheet: Bool
    @Binding var showsTemplatePDFImporter: Bool
    @Binding var showingProPaywall: Bool
    @Binding var showingPDFExportSheet: Bool
    @Binding var activePageConfirmation: IPadHandwrittenPageConfirmation?
    let onInsertPage: (LeafspanDiagramMutator.PageInsertionPosition, LeafspanInkPaperTemplate) -> Void
    let onDuplicatePage: (Int) -> Void
    let onUpdateCoverStyle: (LeafspanNotebookCoverStyle) -> Void
    let onImportTemplatePDF: (URL) -> Void
    let onRemoveTemplatePDF: () -> Void
    let onUpdatePaperStyle: (LeafspanInkPaperTemplate, LeafspanInkPaperColorStyle, Bool) -> Void
    let onToggleCanvasMode: () -> Void
    let onUpdatePaperFormat: (LeafspanInkPaperPreset, LeafspanInkPageOrientation) -> Void
    let onExportPNG: () async -> Void
    let onCopyImage: () async -> Void
    let onCopyDiagramAsMermaid: () -> Void
    let onRecognizeHandwriting: () -> Void
    let onCopyMarkdownEmbed: (String) -> Void
    let onStatus: (String) -> Void
    @ViewBuilder let pagesPopover: () -> PagesPopover

    var body: some View {
        IPadFloatingGlassPill(cornerRadius: 18) {
            ViewThatFits(in: .horizontal) {
                dockContent
                ScrollView(.horizontal, showsIndicators: false) {
                    dockContent
                }
            }
        }
        .popover(
            isPresented: Binding(
                get: {
                    IPadHandwrittenPagesFollowUpPolicy.presentationKind(
                        isCompact: isCompact
                    ) == .popover && showsPagesPopover
                },
                set: { showsPagesPopover = $0 }
            )
        ) {
            pagesPopover()
        }
        .sheet(isPresented: $showsInsertPageSheet) {
            IPadInsertPageSheet(
                currentPageNumber: currentPageIndex + 1,
                totalPages: activePageCount,
                defaultTemplate: activePagePaperTemplate,
                onInsert: { position, template in
                    showsInsertPageSheet = false
                    onInsertPage(position, template)
                },
                onDuplicateCurrent: {
                    showsInsertPageSheet = false
                    onDuplicatePage(currentPageIndex)
                },
                onCancel: {
                    showsInsertPageSheet = false
                }
            )
        }
        .sheet(isPresented: $showsCoverPickerSheet) {
            IPadNotebookCoverPickerSheet(
                notebookTitle: notebookTitle,
                currentStyle: descriptor?.coverStyle ?? .none,
                onSelect: { style in
                    onUpdateCoverStyle(style)
                    showsCoverPickerSheet = false
                },
                onCancel: {
                    showsCoverPickerSheet = false
                }
            )
        }
        .fileImporter(
            isPresented: $showsTemplatePDFImporter,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let first = urls.first {
                    onImportTemplatePDF(first)
                }
            case .failure:
                onStatus(String(localized: "Could not import PDF template."))
            }
        }
        .sheet(
            isPresented: Binding(
                get: {
                    IPadHandwrittenPagesFollowUpPolicy.presentationKind(
                        isCompact: isCompact
                    ) == .sheet && showsPagesPopover
                },
                set: { showsPagesPopover = $0 }
            ),
            onDismiss: {
                pagesFollowUp.handlePagesDismissed()
            }
        ) {
            pagesPopover()
        }
    }

    private var dockContent: some View {
        HStack(spacing: 4) {
            if isInfiniteCanvas {
                infiniteCanvasControls
            } else {
                pagedNavigationControls
            }

            IPadZoomResetBadge(
                viewport: inkState.viewport,
                alwaysShow: isInfiniteCanvas,
                onReset: { inkState.resetViewport() }
            )

            dividerBar
            if !isReadOnly {
                paperOptionsMenu
                dividerBar
            }

            shareAndExportMenu
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 0)
    }

    @ViewBuilder
    private var infiniteCanvasControls: some View {
        HStack(spacing: 6) {
            Image(systemName: "infinity")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.accent)
            Text(String(localized: "Infinite Canvas"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.ink)
        }
        .padding(.horizontal, 10)

        dividerBar

        Button {
            inkState.centerViewport()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "scope")
                    .font(.system(size: 13.5, weight: .medium))
                Text(String(localized: "Center"))
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 10)
            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("leafspan.handwritten.centerViewport")
    }

    @ViewBuilder
    private var pagedNavigationControls: some View {
        Button {
            currentPageIndex = max(0, currentPageIndex - 1)
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(currentPageIndex > 0 ? theme.ink : theme.mutedInk)
                .handwrittenDockTarget()
        }
        .buttonStyle(.plain)
        .disabled(currentPageIndex <= 0)
        .accessibilityLabel(String(localized: "Previous Page"))
        .accessibilityIdentifier("leafspan.handwritten.prevPage")

        pagesMenuButton

        Button {
            currentPageIndex = min(activePageCount - 1, currentPageIndex + 1)
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(currentPageIndex + 1 < activePageCount ? theme.ink : theme.mutedInk)
                .handwrittenDockTarget()
        }
        .buttonStyle(.plain)
        .disabled(currentPageIndex + 1 >= activePageCount)
        .accessibilityLabel(String(localized: "Next Page"))
        .accessibilityIdentifier("leafspan.handwritten.nextPage")

        if !isReadOnly {
            dividerBar
            Button {
                showsInsertPageSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                    Text(isCompact ? String(localized: "Page") : String(localized: "Add Page"))
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(theme.accent)
                .padding(.horizontal, isCompact ? 8 : 10)
                .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.handwritten.addPage")
        }
    }

    private var pagesMenuButton: some View {
        Button {
            showsPagesPopover.toggle()
        } label: {
            HStack(spacing: 4) {
                Text("\(currentPageIndex + 1) / \(activePageCount)")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.mutedInk)
            }
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 8)
            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("leafspan.handwritten.pages")
    }

    private var paperOptionsMenu: some View {
        Menu {
            Picker(
                String(localized: "Paper"),
                selection: Binding(
                    get: { activePagePaperTemplate },
                    set: { onUpdatePaperStyle($0, paperColorStyle, true) }
                )
            ) {
                ForEach(LeafspanInkPaperTemplate.allCases) { template in
                    Label(template.localizedTitle, systemImage: template.symbolName)
                        .tag(template)
                }
            }

            Menu(String(localized: "Paper Color")) {
                ForEach(LeafspanInkPaperColorStyle.allCases) { style in
                    Button {
                        onUpdatePaperStyle(paperTemplate, style, false)
                    } label: {
                        if paperColorStyle == style {
                            Label(style.localizedTitle, systemImage: "checkmark")
                        } else {
                            Text(style.localizedTitle)
                        }
                    }
                }
            }

            if !isInfiniteCanvas {
                Divider()
                if let templateName = descriptor?.customPaperTemplateName {
                    Label(templateName, systemImage: "doc.richtext")
                    Button(role: .destructive, action: onRemoveTemplatePDF) {
                        Label(String(localized: "Remove PDF Template"), systemImage: "trash")
                    }
                    .accessibilityIdentifier("leafspan.handwritten.removePDFTemplate")
                }
                Button {
                    showsTemplatePDFImporter = true
                } label: {
                    Label(String(localized: "Import PDF Template…"), systemImage: "doc.badge.plus")
                }
                .accessibilityIdentifier("leafspan.handwritten.importPDFTemplate")
            }

            Divider()
            Button {
                showsCoverPickerSheet = true
            } label: {
                Label(String(localized: "Notebook Cover"), systemImage: "book.closed")
            }
            .accessibilityIdentifier("leafspan.handwritten.notebookCover")

            Button(action: onToggleCanvasMode) {
                Label(
                    isInfiniteCanvas
                        ? String(localized: "Switch to Paged Notebook")
                        : String(localized: "Switch to Infinite Canvas"),
                    systemImage: isInfiniteCanvas ? "doc.on.doc" : "infinity"
                )
            }

            if !isInfiniteCanvas {
                Menu(String(localized: "Paper Size")) {
                    ForEach(LeafspanInkPaperPreset.pagedPresets, id: \.self) { preset in
                        Button {
                            onUpdatePaperFormat(preset, descriptor?.orientation ?? .portrait)
                        } label: {
                            if descriptor?.paperPreset == preset {
                                Label(IPadHandwrittenToolStyleHelper.presetDisplayName(preset), systemImage: "checkmark")
                            } else {
                                Text(IPadHandwrittenToolStyleHelper.presetDisplayName(preset))
                            }
                        }
                    }
                }

                Button {
                    let next: LeafspanInkPageOrientation = (descriptor?.orientation == .landscape) ? .portrait : .landscape
                    onUpdatePaperFormat(descriptor?.paperPreset ?? .a4, next)
                } label: {
                    Label(
                        descriptor?.orientation == .landscape
                            ? String(localized: "Portrait")
                            : String(localized: "Landscape"),
                        systemImage: "rotate.right"
                    )
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: paperTemplate.symbolName)
                    .font(.system(size: 13.5, weight: .medium))
                if !isInfiniteCanvas {
                    Text(paperSizeLabel)
                        .font(.caption2.weight(.semibold))
                }
            }
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 8)
            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "Paper"))
    }

    private var shareAndExportMenu: some View {
        Menu {
            Button {
                if purchases.allows(.whiteboardStudio) {
                    Task { await onExportPNG() }
                } else {
                    showingProPaywall = true
                }
            } label: {
                Label(
                    LeafspanProAccess.menuTitle(
                        String(localized: "Export PNG"),
                        for: .whiteboardStudio,
                        unlocked: purchases.allows(.whiteboardStudio)
                    ),
                    systemImage: "photo"
                )
            }

            Button {
                if purchases.allows(.whiteboardStudio) {
                    showingPDFExportSheet = true
                } else {
                    showingProPaywall = true
                }
            } label: {
                Label(
                    LeafspanProAccess.menuTitle(
                        String(localized: "Export PDF"),
                        for: .whiteboardStudio,
                        unlocked: purchases.allows(.whiteboardStudio)
                    ),
                    systemImage: "doc.richtext"
                )
            }

            Button {
                Task { await onCopyImage() }
            } label: {
                Label(String(localized: "Copy Image"), systemImage: "doc.on.clipboard")
            }

            if activePageNodeCount > 0 {
                Button(action: onCopyDiagramAsMermaid) {
                    Label(String(localized: "Copy as Mermaid"), systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }

            Button {
                if purchases.allows(.whiteboardStudio) {
                    onRecognizeHandwriting()
                } else {
                    showingProPaywall = true
                }
            } label: {
                Label(
                    LeafspanProAccess.menuTitle(
                        String(localized: "Recognize Handwriting"),
                        for: .whiteboardStudio,
                        unlocked: purchases.allows(.whiteboardStudio)
                    ),
                    systemImage: "text.viewfinder"
                )
            }

            Button {
                onCopyMarkdownEmbed("![[\(noteFilename)]]")
            } label: {
                Label(String(localized: "Copy Markdown Embed"), systemImage: "link")
            }

            if !isReadOnly {
                Divider()
                Button(role: .destructive) {
                    activePageConfirmation = .clearPage
                } label: {
                    Label(String(localized: "Clear Page"), systemImage: "eraser.line.dashed")
                }
                .accessibilityIdentifier("leafspan.handwritten.clearPage")
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.ink)
                .handwrittenDockTarget()
        }
        .disabled(isExporting)
        .accessibilityLabel(String(localized: "Share"))
        .accessibilityIdentifier("leafspan.handwritten.share")
    }

    private var dividerBar: some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(width: 1, height: 20)
            .padding(.horizontal, 2)
    }
}
