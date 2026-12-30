import LeafspanShared
import PDFKit
import SwiftUI

struct IPadPDFReaderSurfaceView<HighlightsPopover: View>: View {
    let url: URL
    let workspaceRoot: URL?
    let document: PDFDocument?
    let loadedDocumentURL: URL?
    let loadFailed: Bool
    let loadFailedIsCloudEvicted: Bool
    let pendingNavigation: IPadPendingPDFNavigation?
    let onConsumeNavigation: ((UInt64) -> Void)?
    let pdfReloadToken: Int
    let pdfOutlineItems: [IPadPDFOutlineItem]
    let studyNoteURL: URL?
    let showsStudyNote: Bool
    let hasPageReference: Bool
    let copiedReference: Bool
    let draggableCitation: String
    let isPDFPaneActive: Bool
    let effectivePDFDarkComfort: Bool
    let effectivePDFInkPencilOnly: Bool
    let activePDFInkColor: UIColor
    let activePDFInkWidth: CGFloat
    let preferredMarkupPreset: (color: UIColor, subtype: PDFAnnotationSubtype)
    let displayConfig: (displayMode: PDFDisplayMode, displayDirection: PDFDisplayDirection, displaysAsBook: Bool)
    let layoutMode: IPadPDFPageLayoutMode
    let scrollDirection: IPadPDFScrollDirection
    let isCompact: Bool
    let theme: IPadActiveTheme
    let markdownDocuments: [LeafspanDocument]

    @EnvironmentObject private var appLock: IPadAppLockController
    @ObservedObject var annotations: IPadPDFAnnotationSession
    @ObservedObject var searchSession: IPadPDFSearchSession
    @ObservedObject var highlightsFollowUp: IPadPDFHighlightsFollowUpController
    @ObservedObject var dictationFollowUp: IPadPDFDeferredSheetActionController
    @ObservedObject var workspace: IPadWorkspaceCoordinator
    @ObservedObject var foundation: IPadWorkspaceFoundationState
    @ObservedObject var platform: IPadPlatformServices

    @Binding var currentPage: Int
    @Binding var isCompactHUDVisible: Bool
    @Binding var highlightRequest: IPadPDFHighlightRequest?
    @Binding var focusedSelection: PDFSelection?
    @Binding var jumpResolution: IPadPDFJumpResolution?
    @Binding var jumpNavigationToken: UInt64
    @Binding var appliedNavigationToken: UInt64
    @Binding var isPDFInkMode: Bool
    @Binding var isRegionExcerptMode: Bool
    @Binding var pdfInkTool: IPadPDFInkTool
    @Binding var pdfInkColorIndex: Int
    @Binding var pdfInkWidthTier: Int
    @Binding var pdfInkPencilOnly: Bool
    @Binding var pdfLastMarkupTypeKey: String
    @Binding var pdfLastMarkupColorKey: String
    @Binding var showsPDFSearch: Bool
    @Binding var showsPDFHighlights: Bool
    @Binding var showsPDFDictation: Bool
    @Binding var showsPageManager: Bool
    @Binding var showsExportSheet: Bool
    @Binding var showsHighlightReview: Bool
    @Binding var highlightReviewSession: LeafspanPDFHighlightReviewSession?
    @Binding var pdfBookmarks: [LeafspanPDFBookmark]
    @Binding var editingPDFNoteTarget: IPadPDFNoteDraft?
    @Binding var editingPDFNoteText: String

    let isOutlinePresented: Binding<Bool>
    let highlightDigestEntries: () -> [LeafspanPDFHighlightDigestEntry]
    let onActivatePDFPane: () -> Void
    let onRetryLoad: () -> Void
    let onSelectLayoutMode: (IPadPDFPageLayoutMode) -> Void
    let onSelectScrollDirection: (IPadPDFScrollDirection) -> Void
    let onSaveAnnotations: (PDFDocument) -> Void
    let onCaptureRegionExcerpt: (UIImage, Int) -> Void
    let onCiteAction: () -> Void
    let onAddStickyNote: (PDFDocument) -> Void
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
    let onQuoteToNote: (String, Int, LeafspanPDFSourceAnchor?) -> Void
    let formatCitation: (String?, Int, LeafspanPDFSourceAnchor?) -> String
    @ViewBuilder let highlightsPopover: (PDFDocument) -> HighlightsPopover

    @State private var documentMutationRevision: UInt64 = 0
    @State private var pageManagerOriginRoot: URL?

    private var isPDFProtectionActive: Bool {
        IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
            loadedDocumentURL ?? url,
            isAppLocked: appLock.isLocked,
            protectedPaths: appLock.contentProtectedNotePaths
        )
    }

    var body: some View {
        if let document {
            ZStack(alignment: .bottom) {
                PDFKitReader(
                    document: document,
                    currentPage: $currentPage,
                    highlightRequest: $highlightRequest,
                    focusedSelection: $focusedSelection,
                    displayMode: displayConfig.displayMode,
                    displayDirection: displayConfig.displayDirection,
                    displaysAsBook: displayConfig.displaysAsBook,
                    selectedAnnotationBounds: annotations.selectedAnnotation.map { ($0.page, $0.annotation.bounds) },
                    isInkMode: isPDFInkMode,
                    inkTool: pdfInkTool,
                    inkColor: activePDFInkColor,
                    inkLineWidth: activePDFInkWidth,
                    pencilOnly: effectivePDFInkPencilOnly,
                    isRegionExcerptMode: isRegionExcerptMode,
                    citedRegionsRevision: annotations.citedRegionsRevision,
                    documentMutationRevision: documentMutationRevision,
                    onSelectAnnotation: { tapped in
                        onActivatePDFPane()
                        withAnimation(.easeInOut(duration: 0.16)) {
                            annotations.selectedAnnotation = tapped
                        }
                    },
                    onTapCitedRegion: { _ in
                        onActivatePDFPane()
                        showsPDFHighlights = true
                    },
                    onDidAnnotate: { entry, feedback in
                        onActivatePDFPane()
                        if let entry {
                            annotations.pushUndo(entry)
                            annotations.highlights = IPadPDFHighlightItem.extract(from: document)
                            onSaveAnnotations(document)
                        }
                        if let feedback {
                            annotations.showStatus(feedback)
                        }
                    },
                    onCaptureRegionExcerpt: onCaptureRegionExcerpt
                )
                    .colorInvert(if: effectivePDFDarkComfort)
                    .opacity(effectivePDFDarkComfort ? 0.90 : 1.0)
                    .background(theme.canvas)
                    .modifier(
                        IPadPDFJumpFeedbackModifier(
                            url: url,
                            loadedDocumentURL: loadedDocumentURL,
                            document: document,
                            pendingNavigation: pendingNavigation,
                            appliedNavigationToken: $appliedNavigationToken,
                            currentPage: $currentPage,
                            focusedSelection: $focusedSelection,
                            resolution: $jumpResolution,
                            navigationToken: $jumpNavigationToken,
                            onConsumeNavigation: onConsumeNavigation
                        )
                    )
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            onActivatePDFPane()
                            if isCompact && !isPDFInkMode && !isRegionExcerptMode {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    isCompactHUDVisible.toggle()
                                }
                            }
                        }
                    )

                VStack(spacing: 10) {
                    IPadPDFModeOverlayBar(
                        document: document,
                        annotations: annotations,
                        isPDFInkMode: $isPDFInkMode,
                        pdfInkTool: $pdfInkTool,
                        pdfInkColorIndex: $pdfInkColorIndex,
                        pdfInkWidthTier: $pdfInkWidthTier,
                        pdfInkPencilOnly: $pdfInkPencilOnly,
                        effectivePDFInkPencilOnly: effectivePDFInkPencilOnly,
                        isPDFPaneActive: isPDFPaneActive,
                        currentPage: currentPage,
                        theme: theme,
                        formatCitation: formatCitation,
                        onSave: onSaveAnnotations,
                        onEditNote: { draft, text in
                            editingPDFNoteText = text
                            editingPDFNoteTarget = draft
                        },
                        onQuoteToNote: onQuoteToNote,
                        onCopyExcerpt: { platform.copyText($0) }
                    )

                    if IPadPDFActionPillVisibilityPolicy.shouldShow(
                        isCompact: isCompact,
                        isCompactHUDVisible: isCompactHUDVisible,
                        isPDFInkMode: isPDFInkMode,
                        isRegionExcerptMode: isRegionExcerptMode,
                        hasSelectedAnnotation: annotations.selectedAnnotation != nil,
                        isSearchPresented: showsPDFSearch,
                        isHighlightsPresented: showsPDFHighlights || highlightsFollowUp.hasPendingAction,
                        isOutlinePresented: foundation.isInspectorPresented(.outline, forDocumentURL: url),
                        isDictationPresented: showsPDFDictation || dictationFollowUp.hasPendingAction
                    ) {
                        IPadPDFActionPill(
                            currentPage: currentPage,
                            pageCount: document.pageCount,
                            hasPageReference: hasPageReference,
                            copiedReference: copiedReference,
                            draggableCitation: draggableCitation,
                            isPDFPaneActive: isPDFPaneActive,
                            hasOutlineItems: !pdfOutlineItems.isEmpty,
                            isOutlinePresented: isOutlinePresented,
                            showsPDFSearch: $showsPDFSearch,
                            showsPDFHighlights: $showsPDFHighlights,
                            showsPDFDictation: $showsPDFDictation,
                            highlightRequest: $highlightRequest,
                            pdfLastMarkupTypeKey: $pdfLastMarkupTypeKey,
                            pdfLastMarkupColorKey: $pdfLastMarkupColorKey,
                            hasSelectedAnnotation: annotations.selectedAnnotation != nil,
                            canUndo: annotations.canUndo,
                            canRedo: annotations.canRedo,
                            highlightsCount: annotations.highlights.count,
                            citedRegionsCount: annotations.citedRegions.count,
                            onShowPageManager: {
                                guard !isPDFProtectionActive else { return }
                                NotificationCenter.default.post(name: .leafspanPDFInkFlushRequested, object: nil)
                                onActivatePDFPane()
                                pageManagerOriginRoot = (workspaceRoot ?? workspace.root)?.standardizedFileURL
                                showsPageManager = true
                            },
                            onShowExport: {
                                guard !isPDFProtectionActive else { return }
                                onActivatePDFPane()
                                showsExportSheet = true
                            },
                            isPDFInkMode: isPDFInkMode,
                            isRegionExcerptMode: isRegionExcerptMode,
                            pdfDarkComfort: effectivePDFDarkComfort,
                            layoutMode: layoutMode,
                            scrollDirection: scrollDirection,
                            onSelectLayoutMode: onSelectLayoutMode,
                            onSelectScrollDirection: onSelectScrollDirection,
                            hasStudyNote: studyNoteURL != nil,
                            showsStudyNote: showsStudyNote,
                            isCompact: isCompact,
                            theme: theme,
                            onPreviousPage: {
                                currentPage = IPadPDFDisplayConfiguration.pageStep(
                                    layoutMode: layoutMode,
                                    isCompact: isCompact,
                                    currentPage: currentPage,
                                    pageCount: document.pageCount,
                                    forward: false
                                )
                            },
                            onNextPage: {
                                currentPage = IPadPDFDisplayConfiguration.pageStep(
                                    layoutMode: layoutMode,
                                    isCompact: isCompact,
                                    currentPage: currentPage,
                                    pageCount: document.pageCount,
                                    forward: true
                                )
                            },
                            onCiteAction: onCiteAction,
                            onToggleOutline: { foundation.toggleInspector(.outline, forDocumentURL: url) },
                            onPrimaryHighlight: {
                                highlightRequest = .add(color: preferredMarkupPreset.color, subtype: preferredMarkupPreset.subtype)
                            },
                            onAddStickyNote: { onActivatePDFPane(); onAddStickyNote(document) },
                            onUndo: {
                                NotificationCenter.default.post(name: .leafspanPDFInkFlushRequested, object: nil)
                                annotations.undo(in: document, onSave: onSaveAnnotations)
                            },
                            onRedo: {
                                NotificationCenter.default.post(name: .leafspanPDFInkFlushRequested, object: nil)
                                annotations.redo(in: document, onSave: onSaveAnnotations)
                            },
                            onClearSelection: { highlightRequest = .clearSelection; annotations.selectedAnnotation = nil },
                            onShowHighlights: {
                                onActivatePDFPane()
                                annotations.highlights = IPadPDFHighlightItem.extract(from: document)
                                showsPDFHighlights = true
                            },
                            onToggleInkMode: onToggleInkMode,
                            onToggleRegionExcerpt: onToggleRegionExcerpt,
                            onInsertTaskExcerpt: onInsertTaskExcerpt,
                            onToggleDarkComfort: onToggleDarkComfort,
                            onToggleStudyNote: onToggleStudyNote,
                            onChooseStudyNote: onChooseStudyNote,
                            onCreateStudyNote: onCreateStudyNote,
                            onCreateHandwrittenStudyNote: onCreateHandwrittenStudyNote,
                            onCreateMindMapFromPDF: onCreateMindMapFromPDF,
                            onInsertPageReference: onInsertPageReference,
                            onDictateSummary: onDictateSummary,
                            onPrimaryInteraction: onActivatePDFPane,
                            onHighlightsDismiss: { highlightsFollowUp.handleHighlightsDismissed() },
                            onDictationDismiss: { dictationFollowUp.handleDismissed() },
                            searchPopover: {
                                IPadPDFOutlineAndSearchPopovers.search(
                                    query: $searchSession.query,
                                    hits: searchSession.hits,
                                    theme: theme,
                                    onSearch: { searchSession.runSearch(in: document, query: $0) },
                                    onClear: { searchSession.reset(); focusedSelection = nil },
                                    onSelectHit: { hit in
                                        currentPage = hit.pageNumber
                                        focusedSelection = hit.selection
                                        showsPDFSearch = false
                                    }
                                )
                            },
                            outlinePopover: {
                                IPadPDFOutlineAndSearchPopovers.outline(items: pdfOutlineItems, theme: theme) { page in
                                    foundation.closeInspector()
                                    currentPage = page
                                }
                            },
                            highlightsPopover: { highlightsPopover(document) }
                        )
                    }
                }
                .padding(.horizontal, isCompact ? 12 : 0)
                .padding(.bottom, 18)
            }
            .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
                if isPDFProtectionActive {
                    showsPageManager = false
                    showsExportSheet = false
                    showsHighlightReview = false
                }
            }
            .onChange(of: appLock.isLocked) { _, isLocked in
                if isLocked {
                    showsPageManager = false
                    showsExportSheet = false
                    showsHighlightReview = false
                }
            }
            .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
                showsPageManager = false
                showsExportSheet = false
                showsHighlightReview = false
            }
            .sheet(isPresented: $showsPageManager) {
                if !isPDFProtectionActive {
                IPadPDFPageManagerSheet(
                    document: document,
                    pdfURL: loadedDocumentURL ?? url,
                    currentPage: $currentPage,
                    bookmarks: $pdfBookmarks,
                    theme: theme,
                    onDocumentMutated: { newCurrentPage, status in
                        let targetURL = loadedDocumentURL ?? url
                        guard !IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
                            targetURL,
                            isAppLocked: appLock.isLocked,
                            protectedPaths: appLock.contentProtectedNotePaths
                        ) else { return }
                        if let expectedRoot = pageManagerOriginRoot ?? workspaceRoot?.standardizedFileURL,
                           !LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) {
                            return
                        }
                        NotificationCenter.default.post(name: .leafspanPDFInkFlushRequested, object: nil)
                        currentPage = min(max(1, newCurrentPage), max(1, document.pageCount))
                        annotations.invalidateForPageMutation()
                        annotations.citedPageCounts = IPadPDFCitedOverlayRenderer.sync(
                            citedRegions: annotations.citedRegions,
                            in: document
                        )
                        annotations.citedRegionsRevision &+= 1
                        documentMutationRevision &+= 1
                        pdfOutlineItemsForMutation(document)
                        annotations.highlights = IPadPDFHighlightItem.extract(from: document)
                        annotations.scheduleSave(document, to: targetURL, debounceMilliseconds: 0)
                        annotations.showStatus(status)
                    },
                    onExtractedPDF: { extractedURL, count in
                        let sourceURL = loadedDocumentURL ?? url
                        let expectedRoot = pageManagerOriginRoot ?? workspaceRoot?.standardizedFileURL
                        guard IPadPDFPageMutationPolicy.canCompleteExtraction(
                            isCancelled: false,
                            isAppLocked: appLock.isLocked,
                            isContentProtected: appLock.isNoteContentProtected(sourceURL),
                            expectedRoot: expectedRoot,
                            currentRoot: workspace.root?.standardizedFileURL
                        ) else { return }
                        IPadPDFPageMutationPolicy.registerExtractedPDF(
                            at: extractedURL,
                            sourceURL: sourceURL,
                            appLock: appLock,
                            workspace: workspace,
                            expectedRoot: expectedRoot
                        )
                        annotations.showStatus(
                            String(
                                format: String(localized: "Extracted %lld pages to %@"),
                                Int64(count),
                                extractedURL.lastPathComponent
                            )
                        )
                    },
                    onStatus: { message in
                        annotations.showStatus(message)
                    },
                    isContentProtected: {
                        isPDFProtectionActive
                    }
                )
                }
            }
            .sheet(isPresented: $showsExportSheet) {
                if !isPDFProtectionActive {
                    IPadPDFExportSheet(
                        document: document,
                        pdfURL: loadedDocumentURL ?? url,
                        currentPage: currentPage,
                        theme: theme,
                        onStatus: { message in
                            annotations.showStatus(message)
                        }
                    )
                    .environmentObject(appLock)
                }
            }
            .sheet(isPresented: $showsHighlightReview) {
                if !isPDFProtectionActive {
                let entries = highlightDigestEntries()
                IPadPDFHighlightReviewSheet(
                    title: url.deletingPathExtension().lastPathComponent,
                    entries: entries,
                    theme: theme,
                    session: Binding(
                        get: {
                            IPadPDFDocumentHelpers.reconciledReviewSession(
                                highlightReviewSession,
                                entries: entries
                            )
                        },
                        set: { highlightReviewSession = $0 }
                    ),
                    onJumpToPage: { page in
                        currentPage = min(max(1, page), max(1, document.pageCount))
                    }
                )
                }
            }
            .modifier(
                IPadPDFCitedRegionsSyncModifier(
                    url: url,
                    loadedDocumentURL: loadedDocumentURL,
                    document: document,
                    workspaceRoot: workspaceRoot,
                    pdfReloadToken: pdfReloadToken,
                    libraryRevision: workspace.libraryRevision,
                    markdownDocuments: markdownDocuments,
                    protectedNotePaths: appLock.contentProtectedNotePaths,
                    annotations: annotations
                )
            )
        } else if loadFailed {
            IPadPDFLoadFailureView(
                url: url,
                isCloudEvicted: loadFailedIsCloudEvicted,
                onRefresh: onRetryLoad
            )
        } else {
            ProgressView().controlSize(.large)
        }
    }

    private func pdfOutlineItemsForMutation(_ document: PDFDocument) {
        onOutlineRefresh(IPadPDFOutlineItem.extract(from: document))
    }

    let onOutlineRefresh: ([IPadPDFOutlineItem]) -> Void
}
