import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

struct PDFFilePreview: View {
    let url: URL
    let workspaceRoot: URL?
    var initialPage: Int? = nil
    var pendingNavigation: IPadPendingPDFNavigation? = nil
    var onConsumeNavigation: ((UInt64) -> Void)? = nil
    var onPageChange: ((Int) -> Void)? = nil
    var onStudyModeChange: ((Bool) -> Void)? = nil
    var onCompactHUDVisibilityChange: ((Bool) -> Void)? = nil
    var isActive: Bool = true
    var onActivate: (() -> Void)? = nil

    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var document: PDFDocument?
    @State private var loadedDocumentURL: URL?
    @State private var studyNoteURL: URL?
    @State private var showsStudyNote = false
    @State private var studyPane: IPadCompanionPane = .primary
    @State private var isChoosingStudyNote = false
    @State private var studyNoteError: String?
    @State private var pendingPageReference: String?
    @State private var currentPage = 1
    @State private var isCompactHUDVisible = false
    @State private var pagePersistTask: Task<Void, Never>?
    @State private var loadFailed = false
    @State private var pdfReloadToken = 0
    @State private var copiedReference = false
    @State private var pdfOutlineItems: [IPadPDFOutlineItem] = []
    @State private var pdfBookmarks: [LeafspanPDFBookmark] = []
    @State private var showsPageManager = false
    @State private var showsExportSheet = false
    @State private var showsHighlightReview = false
    @StateObject private var annotations = IPadPDFAnnotationSession()
    @StateObject private var searchSession = IPadPDFSearchSession()
    @StateObject private var highlightsFollowUp = IPadPDFHighlightsFollowUpController()
    @StateObject private var dictationFollowUp = IPadPDFDeferredSheetActionController()
    @State private var showsPDFHighlights = false
    @State private var showsPDFSearch = false
    @State private var showsPDFDictation = false
    @State private var focusedSelection: PDFSelection?
    @State private var highlightRequest: IPadPDFHighlightRequest?
    @State private var isPDFInkMode = false
    @State private var isRegionExcerptMode = false
    @State private var pdfInkTool: IPadPDFInkTool = .pen
    @State private var pdfInkColorIndex = 0
    @State private var pdfInkWidthTier = 0
    @State private var editingPDFNoteTarget: IPadPDFNoteDraft?
    @State private var editingPDFNoteText = ""
    @State private var jumpNavigationToken: UInt64 = 0
    @State private var jumpResolution: IPadPDFJumpResolution?
    @State private var appliedNavigationToken: UInt64 = 0
    @AppStorage("leafspan.ipad.pdfInkPencilOnly") private var pdfInkPencilOnly = true
    @AppStorage("leafspan.ipad.pdfLastMarkupColor") private var pdfLastMarkupColorKey = "yellow"
    @AppStorage("leafspan.ipad.pdfLastMarkupType") private var pdfLastMarkupTypeKey = "highlight"
    @AppStorage("leafspan.ipad.pdfPageLayoutMode") private var pdfPageLayoutModeRaw = IPadPDFPageLayoutMode.singlePage.rawValue
    @AppStorage("leafspan.ipad.pdfScrollDirection") private var pdfScrollDirectionRaw = IPadPDFScrollDirection.vertical.rawValue

    private var pdfPageLayoutMode: IPadPDFPageLayoutMode {
        IPadPDFPageLayoutMode(rawValue: pdfPageLayoutModeRaw) ?? .singlePage
    }

    private var pdfScrollDirection: IPadPDFScrollDirection {
        IPadPDFScrollDirection(rawValue: pdfScrollDirectionRaw) ?? .vertical
    }

    private var resolvedPDFDisplayConfiguration: (displayMode: PDFDisplayMode, displayDirection: PDFDisplayDirection, displaysAsBook: Bool) {
        IPadPDFDisplayConfiguration.resolve(
            layoutMode: pdfPageLayoutMode,
            scrollDirection: pdfScrollDirection,
            isCompact: horizontalSizeClass == .compact
        )
    }

    init(
        url: URL,
        workspaceRoot: URL?,
        initialPage: Int? = nil,
        pendingNavigation: IPadPendingPDFNavigation? = nil,
        onConsumeNavigation: ((UInt64) -> Void)? = nil,
        onPageChange: ((Int) -> Void)? = nil,
        onStudyModeChange: ((Bool) -> Void)? = nil,
        onCompactHUDVisibilityChange: ((Bool) -> Void)? = nil,
        isActive: Bool = true,
        onActivate: (() -> Void)? = nil
    ) {
        self.url = url; self.workspaceRoot = workspaceRoot; self.initialPage = initialPage
        self.pendingNavigation = pendingNavigation; self.onConsumeNavigation = onConsumeNavigation
        self.onPageChange = onPageChange
        self.onStudyModeChange = onStudyModeChange; self.onCompactHUDVisibilityChange = onCompactHUDVisibilityChange; self.isActive = isActive
        self.onActivate = onActivate
        let cached = IPadPDFDocumentMemoryCache.shared.cachedDocument(for: url)
        _document = State(initialValue: cached)
        _loadedDocumentURL = State(initialValue: cached != nil ? url.standardizedFileURL : nil)
        if let initialPage, let cached, cached.pageCount > 0 {
            _currentPage = State(initialValue: min(max(1, initialPage), cached.pageCount))
        } else {
            _currentPage = State(initialValue: max(1, initialPage ?? 1))
        }
    }
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("leafspan.ipad.pdfDarkComfort") private var pdfDarkComfort = false
    @AppStorage("leafspan.ipad.pdfDarkFollowsAppearance") private var pdfDarkFollowsAppearance = false
    @State private var darkComfortSessionOverride: Bool?

    private var darkComfortPolicyState: LeafspanPDFDarkComfortPolicy.State {
        LeafspanPDFDarkComfortPolicy.State(
            manualEnabled: pdfDarkComfort,
            autoFollowsDarkAppearance: pdfDarkFollowsAppearance,
            isDarkAppearance: colorScheme == .dark,
            sessionOverride: darkComfortSessionOverride
        )
    }

    private var effectivePDFDarkComfort: Bool {
        darkComfortPolicyState.isEffectiveDarkComfort
    }

    private var effectivePDFInkPencilOnly: Bool {
        UIDevice.current.userInterfaceIdiom == .phone ? false : pdfInkPencilOnly
    }

    private var activePDFInkColor: UIColor {
        IPadPDFDocumentHelpers.activeInkColor(index: pdfInkColorIndex)
    }

    private var activePDFInkWidth: CGFloat {
        pdfInkTool == .marker ? 14 : (pdfInkWidthTier == 0 ? 2.5 : 5.0)
    }

    private var preferredMarkupPreset: (color: UIColor, subtype: PDFAnnotationSubtype) {
        IPadPDFDocumentHelpers.preferredMarkupPreset(typeKey: pdfLastMarkupTypeKey, colorKey: pdfLastMarkupColorKey)
    }

    private var isPDFPaneActive: Bool {
        IPadPDFDocumentHelpers.isPDFPaneActive(hostActive: isActive, showsStudyNote: showsStudyNote, studyPane: studyPane)
    }

    private func activatePDFPane() {
        onActivate?()
        let next = IPadPDFDocumentHelpers.paneForPrimaryInteraction(current: studyPane, showsStudyNote: showsStudyNote)
        if studyPane != next { studyPane = next }
    }

    var body: some View {
        Group {
            if showsStudyNote, let studyNoteURL {
                IPadPDFStudyNoteSplitView(
                    studyPane: $studyPane,
                    studyNoteURL: studyNoteURL,
                    pendingPageReference: $pendingPageReference,
                    isActive: isActive,
                    onOpenStudyNoteLink: openStudyNoteLink,
                    onCloseStudyNote: { setStudyNoteVisible(false) },
                    pdfSurface: { pdfSurface }
                )
            } else {
                pdfSurface
            }
        }
        .task(id: "\(url.standardizedFileURL.path)#\(pdfReloadToken)") {
            let targetURL = url.standardizedFileURL
            if let previousURL = loadedDocumentURL,
               previousURL.standardizedFileURL.path != targetURL.path {
                flushPendingPagePersistIfNeeded()
                annotations.flushPendingSave(document, to: previousURL)
                document = nil
                loadedDocumentURL = nil
                resetAllModals()
                currentPage = max(1, initialPage ?? 1)
            }
            let hadCachedDocument = (document != nil && loadedDocumentURL?.standardizedFileURL.path == targetURL.path)
            if !hadCachedDocument {
                document = nil
                loadedDocumentURL = nil
                resetAllModals()
                currentPage = max(1, initialPage ?? 1)
                focusedSelection = nil
                jumpResolution = nil
                jumpNavigationToken = 0
                appliedNavigationToken = 0
            }
            loadFailed = false
            showsStudyNote = false
            studyPane = .primary
            pendingPageReference = nil
            let prefKey = studyNotePreferenceKey
            let storedPath = UserDefaults.standard.string(forKey: prefKey)
            let loadedResult = await Task.detached(priority: .userInitiated) {
                IPadPDFDocumentHelpers.loadDocumentAndMetadata(
                    url: targetURL,
                    workspaceRoot: workspaceRoot,
                    storedStudyNotePath: storedPath
                )
            }.value
            guard !Task.isCancelled else { return }
            studyNoteURL = loadedResult.studyNoteURL
            if let loaded = loadedResult.document, loaded.pageCount > 0 {
                document = loaded
                loadedDocumentURL = targetURL
                pdfOutlineItems = loadedResult.outlines
                pdfBookmarks = LeafspanPDFBookmarkStore.shared.loadBookmarks(for: targetURL)
                annotations.reset(highlights: loadedResult.highlights)
                searchSession.reset()
                if jumpNavigationToken == 0 {
                    focusedSelection = nil
                    if let initialPage {
                        currentPage = min(max(1, initialPage), loaded.pageCount)
                    }
                }
            } else {
                document = nil
                loadedDocumentURL = nil
                pdfOutlineItems = []
                pdfBookmarks = []
                annotations.reset(highlights: [])
                loadFailed = true
            }
        }
        .onChange(of: initialPage) { _, newPage in
            guard let newPage else { return }
            let clamped = document.map { min(max(1, newPage), max(1, $0.pageCount)) } ?? max(1, newPage)
            if currentPage != clamped {
                currentPage = clamped
            }
        }
        .onChange(of: foundation.interaction.companionDocumentID) { _, _ in
            syncStudyNoteWithFoundationAndDisk()
        }
        .onChange(of: workspace.libraryRevision) { _, _ in
            syncStudyNoteWithFoundationAndDisk()
        }
        .onChange(of: currentPage) { _, newPage in
            if horizontalSizeClass == .compact && isCompactHUDVisible {
                withAnimation(.easeOut(duration: 0.16)) {
                    isCompactHUDVisible = false
                }
            }
            schedulePagePersistence(for: newPage)
        }
        .onChange(of: showsStudyNote) { _, active in
            onStudyModeChange?(active)
        }
        .onChange(of: isCompactHUDVisible) { _, visible in
            onCompactHUDVisibilityChange?(visible)
        }
        .modifier(
            IPadPDFModalCoordinationModifier(
                url: url,
                foundation: foundation,
                showsPDFSearch: $showsPDFSearch,
                showsPDFHighlights: $showsPDFHighlights,
                showsPDFDictation: $showsPDFDictation,
                onActivatePDFPane: activatePDFPane,
                onCancelHighlightsFollowUp: { highlightsFollowUp.cancelPending() },
                onCancelDictationFollowUp: { dictationFollowUp.cancelPending() }
            )
        )
        .onDisappear {
            searchSession.cancel()
            annotations.cancelTasks()
            highlightsFollowUp.cancelPending()
            dictationFollowUp.cancelPending()
            flushPendingPagePersistIfNeeded()
            annotations.flushPendingSave(document, to: loadedDocumentURL ?? url)
            onStudyModeChange?(false)
            onCompactHUDVisibilityChange?(false)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || phase == .inactive {
                flushPendingPagePersistIfNeeded()
                annotations.flushPendingSave(document, to: loadedDocumentURL ?? url)
            }
        }
        .onChange(of: colorScheme) { _, _ in
            darkComfortSessionOverride = nil
        }
        .onChange(of: pdfDarkComfort) { _, _ in
            darkComfortSessionOverride = nil
        }
        .onChange(of: pdfDarkFollowsAppearance) { _, _ in
            darkComfortSessionOverride = nil
        }
        .modifier(
            IPadPDFModalsModifier(
                isChoosingStudyNote: $isChoosingStudyNote,
                availableNotes: availableNotes,
                onChooseStudyNote: chooseStudyNote,
                editingPDFNoteTarget: $editingPDFNoteTarget,
                editingPDFNoteText: $editingPDFNoteText,
                theme: appearance.theme,
                onSaveNoteDraft: { draft in
                    if let doc = document {
                        annotations.saveNoteDraft(draft, text: editingPDFNoteText, in: doc, onSave: savePDFAnnotations)
                    }
                },
                pdfSaveErrorMessage: $annotations.saveErrorMessage,
                studyNoteError: $studyNoteError
            )
        )

    }

    private var outlinePresentationBinding: Binding<Bool> {
        Binding(
            get: { foundation.isInspectorPresented(.outline, forDocumentURL: url) },
            set: { isPresented in
                if isPresented {
                    foundation.setInspector(.outline, forDocumentURL: url)
                } else if foundation.isInspectorPresented(.outline, forDocumentURL: url) {
                    foundation.closeInspector()
                }
            }
        )
    }

    private func toggleInkMode() {
        setOverlayMode(ink: !isPDFInkMode, excerpt: false, toggledInk: true)
    }
    private func toggleRegionExcerptMode() {
        setOverlayMode(ink: false, excerpt: !isRegionExcerptMode, toggledInk: false)
    }

    private func setOverlayMode(ink: Bool, excerpt: Bool, toggledInk: Bool) {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
            isPDFInkMode = ink
            isRegionExcerptMode = excerpt
            if ink || excerpt { annotations.selectedAnnotation = nil }
        }
        if toggledInk {
            annotations.showStatus(ink ? String(localized: "PDF Ink Mode · Draw directly on page") : String(localized: "PDF Ink Mode off"))
        } else {
            annotations.showStatus(excerpt ? String(localized: "Box Excerpt · Drag around a formula or problem") : String(localized: "Box Excerpt off"))
        }
    }

    @ViewBuilder
    private var pdfSurface: some View {
        if let document {
            ZStack(alignment: .bottom) {
                let displayConfig = resolvedPDFDisplayConfiguration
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
                    onSelectAnnotation: { tapped in
                        activatePDFPane()
                        withAnimation(.easeInOut(duration: 0.16)) {
                            annotations.selectedAnnotation = tapped
                        }
                    },
                    onTapCitedRegion: { _ in
                        activatePDFPane()
                        showsPDFHighlights = true
                    },
                    onDidAnnotate: { entry, feedback in
                        activatePDFPane()
                        if let entry {
                            annotations.pushUndo(entry)
                            annotations.highlights = IPadPDFHighlightItem.extract(from: document)
                            savePDFAnnotations(document)
                        }
                        if let feedback {
                            annotations.showStatus(feedback)
                        }
                    },
                    onCaptureRegionExcerpt: { image, pageNumber in
                        handleCapturedRegionExcerpt(image: image, pageNumber: pageNumber)
                    }
                )
                    .colorInvert(if: effectivePDFDarkComfort)
                    .opacity(effectivePDFDarkComfort ? 0.90 : 1.0)
                    .background(appearance.theme.canvas)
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
                            activatePDFPane()
                            if horizontalSizeClass == .compact && !isPDFInkMode && !isRegionExcerptMode {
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
                        theme: appearance.theme,
                        formatCitation: { formattedPDFCitation(excerpt: $0, pageNumber: $1, anchor: $2) },
                        onSave: savePDFAnnotations,
                        onEditNote: { draft, text in
                            editingPDFNoteText = text
                            editingPDFNoteTarget = draft
                        },
                        onQuoteToNote: { sendPDFQuoteToNote(excerpt: $0, pageNumber: $1, anchor: $2) },
                        onCopyExcerpt: { platform.copyText($0) }
                    )

                    if IPadPDFActionPillVisibilityPolicy.shouldShow(
                        isCompact: horizontalSizeClass == .compact,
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
                            hasPageReference: pageReference != nil,
                            copiedReference: copiedReference,
                            draggableCitation: formattedPDFCitation(excerpt: nil, pageNumber: currentPage),
                            isPDFPaneActive: isPDFPaneActive,
                            hasOutlineItems: !pdfOutlineItems.isEmpty,
                            isOutlinePresented: outlinePresentationBinding,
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
                            onShowPageManager: { activatePDFPane(); showsPageManager = true },
                            onShowExport: { activatePDFPane(); showsExportSheet = true },
                            isPDFInkMode: isPDFInkMode,
                            isRegionExcerptMode: isRegionExcerptMode,
                            pdfDarkComfort: effectivePDFDarkComfort,
                            layoutMode: pdfPageLayoutMode,
                            scrollDirection: pdfScrollDirection,
                            onSelectLayoutMode: { mode in
                                activatePDFPane()
                                pdfPageLayoutModeRaw = mode.rawValue
                            },
                            onSelectScrollDirection: { direction in
                                activatePDFPane()
                                pdfScrollDirectionRaw = direction.rawValue
                            },
                            hasStudyNote: studyNoteURL != nil,
                            showsStudyNote: showsStudyNote,
                            isCompact: horizontalSizeClass == .compact,
                            theme: appearance.theme,
                            onPreviousPage: {
                                currentPage = IPadPDFDisplayConfiguration.pageStep(
                                    layoutMode: pdfPageLayoutMode,
                                    isCompact: horizontalSizeClass == .compact,
                                    currentPage: currentPage,
                                    pageCount: document.pageCount,
                                    forward: false
                                )
                            },
                            onNextPage: {
                                currentPage = IPadPDFDisplayConfiguration.pageStep(
                                    layoutMode: pdfPageLayoutMode,
                                    isCompact: horizontalSizeClass == .compact,
                                    currentPage: currentPage,
                                    pageCount: document.pageCount,
                                    forward: true
                                )
                            },
                            onCiteAction: { (showsStudyNote && isMarkdownStudyNote) ? insertCurrentPageReference() : copyPageReference() },
                            onToggleOutline: { foundation.toggleInspector(.outline, forDocumentURL: url) },
                            onPrimaryHighlight: { let p = preferredMarkupPreset; highlightRequest = .add(color: p.color, subtype: p.subtype) },
                            onAddStickyNote: { activatePDFPane(); beginNewStickyNoteAnnotation(in: document) },
                            onUndo: {
                                NotificationCenter.default.post(name: .leafspanPDFInkFlushRequested, object: nil)
                                annotations.undo(in: document, onSave: savePDFAnnotations)
                            },
                            onRedo: {
                                NotificationCenter.default.post(name: .leafspanPDFInkFlushRequested, object: nil)
                                annotations.redo(in: document, onSave: savePDFAnnotations)
                            },
                            onClearSelection: { highlightRequest = .clearSelection; annotations.selectedAnnotation = nil },
                            onShowHighlights: { activatePDFPane(); annotations.highlights = IPadPDFHighlightItem.extract(from: document); showsPDFHighlights = true },
                            onToggleInkMode: toggleInkMode,
                            onToggleRegionExcerpt: toggleRegionExcerptMode,
                            onInsertTaskExcerpt: insertTaskExcerptToStudyNote,
                            onToggleDarkComfort: {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    let next = LeafspanPDFDarkComfortPolicy.toggled(darkComfortPolicyState)
                                    pdfDarkComfort = next.manualEnabled
                                    darkComfortSessionOverride = next.sessionOverride
                                }
                            },
                            onToggleStudyNote: { withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { setStudyNoteVisible(!showsStudyNote) } },
                            onChooseStudyNote: { isChoosingStudyNote = true },
                            onCreateStudyNote: createStudyNote,
                            onCreateHandwrittenStudyNote: createHandwrittenStudyNote,
                            onCreateMindMapFromPDF: createMindMapFromPDF,
                            onInsertPageReference: insertCurrentPageReference,
                            onDictateSummary: { summary in
                                dictationFollowUp.request(
                                    deferUntilDismiss: horizontalSizeClass == .compact,
                                    dismiss: { showsPDFDictation = false },
                                    perform: { insertDictationSummary(summary) }
                                )
                            },
                            onPrimaryInteraction: activatePDFPane,
                            onHighlightsDismiss: { highlightsFollowUp.handleHighlightsDismissed() },
                            onDictationDismiss: { dictationFollowUp.handleDismissed() },
                            searchPopover: {
                                IPadPDFOutlineAndSearchPopovers.search(
                                    query: $searchSession.query, hits: searchSession.hits, theme: appearance.theme,
                                    onSearch: { searchSession.runSearch(in: document, query: $0) },
                                    onClear: { searchSession.reset(); focusedSelection = nil },
                                    onSelectHit: { hit in currentPage = hit.pageNumber; focusedSelection = hit.selection; showsPDFSearch = false }
                                )
                            },
                            outlinePopover: {
                                IPadPDFOutlineAndSearchPopovers.outline(items: pdfOutlineItems, theme: appearance.theme) { page in
                                    foundation.closeInspector(); currentPage = page
                                }
                            },
                            highlightsPopover: { pdfHighlightsPopover(for: document) }
                        )
                    }
                }
                .padding(.horizontal, horizontalSizeClass == .compact ? 12 : 0)
                .padding(.bottom, 18)
            }
            .sheet(isPresented: $showsPageManager) {
                IPadPDFPageManagerSheet(
                    document: document,
                    pdfURL: loadedDocumentURL ?? url,
                    currentPage: $currentPage,
                    bookmarks: $pdfBookmarks,
                    theme: appearance.theme,
                    onDocumentMutated: { newCurrentPage, status in
                        currentPage = min(max(1, newCurrentPage), max(1, document.pageCount))
                        pdfOutlineItems = IPadPDFOutlineItem.extract(from: document)
                        annotations.highlights = IPadPDFHighlightItem.extract(from: document)
                        savePDFAnnotations(document)
                        annotations.showStatus(status)
                    },
                    onExtractedPDF: { extractedURL, count in
                        workspace.refresh()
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
                    }
                )
            }
            .sheet(isPresented: $showsExportSheet) {
                IPadPDFExportSheet(
                    document: document,
                    pdfURL: loadedDocumentURL ?? url,
                    currentPage: currentPage,
                    theme: appearance.theme,
                    onStatus: { message in
                        annotations.showStatus(message)
                    }
                )
            }
            .sheet(isPresented: $showsHighlightReview) {
                IPadPDFHighlightReviewSheet(
                    title: url.deletingPathExtension().lastPathComponent,
                    entries: highlightDigestEntries(),
                    theme: appearance.theme,
                    onJumpToPage: { page in
                        currentPage = min(max(1, page), max(1, document.pageCount))
                    }
                )
            }
            .modifier(
                IPadPDFCitedRegionsSyncModifier(
                    url: url,
                    loadedDocumentURL: loadedDocumentURL,
                    document: document,
                    workspaceRoot: workspaceRoot,
                    pdfReloadToken: pdfReloadToken,
                    libraryRevision: workspace.libraryRevision,
                    markdownDocuments: workspace.markdownDocuments,
                    annotations: annotations
                )
            )
        } else if loadFailed {
            IPadPDFLoadFailureView {
                pdfReloadToken &+= 1
            }
        } else {
            ProgressView().controlSize(.large)
        }
    }

    private var studyNotePreferenceKey: String {
        IPadPDFDocumentHelpers.studyNotePreferenceKey(for: url)
    }

    private var availableNotes: [LeafspanDocument] {
        workspace.markdownDocuments
    }

    private func chooseStudyNote(_ selected: URL) {
        pendingPageReference = nil; studyNoteURL = selected
        UserDefaults.standard.set(selected.standardizedFileURL.path, forKey: studyNotePreferenceKey)
        setStudyNoteVisible(true); studyPane = .companion
    }

    private func setStudyNoteVisible(_ visible: Bool) {
        showsStudyNote = visible; onStudyModeChange?(visible)
        if visible, let studyNoteURL {
            let companion = workspace.document(at: studyNoteURL) ?? LeafspanDocument(
                url: studyNoteURL,
                kind: studyNoteURL.pathExtension.lowercased() == "leafnote" ? .handwritten : .markdown
            )
            foundation.activateCompanion(companion, isPDFStudyNote: true)
        } else if !visible, let studyNoteURL, foundation.interaction.companionDocumentID == studyNoteURL.standardizedFileURL.path {
            foundation.activateCompanion(nil)
        }
        if !visible { studyPane = .primary }
    }

    private func syncStudyNoteWithFoundationAndDisk() {
        let synced = IPadPDFDocumentHelpers.reconcileStudyNoteState(
            pdfURL: url, currentStudyNoteURL: studyNoteURL, showsStudyNote: showsStudyNote,
            companionDocumentID: foundation.interaction.companionDocumentID,
            storedStudyNotePath: UserDefaults.standard.string(forKey: studyNotePreferenceKey)
        )
        if studyNoteURL?.standardizedFileURL != synced.studyNoteURL?.standardizedFileURL { studyNoteURL = synced.studyNoteURL }
        if showsStudyNote != synced.shouldShowStudyNote {
            showsStudyNote = synced.shouldShowStudyNote
            if !synced.shouldShowStudyNote { studyPane = .primary }
        }
    }

    private func openStudyNoteLink(_ link: URL) -> Bool {
        guard let jump = IPadPDFAnchorHelper.resolveStudyNoteJump(
            for: link, pdfURL: url, studyNoteURL: studyNoteURL,
            workspaceRoot: workspaceRoot, workspace: workspace, document: document
        ) else { return false }
        studyPane = .primary
        foundation.activatePrimary(workspace.document(at: url))
        applyJump(page: jump.page, selection: jump.selection, resolution: jump.resolution)
        return true
    }

    private func applyJump(page: Int, selection: PDFSelection?, resolution: IPadPDFJumpResolution) {
        if resolution != .invalidPage(requestedPage: page) { currentPage = page }
        focusedSelection = selection; jumpResolution = resolution; jumpNavigationToken &+= 1
    }

    private var isMarkdownStudyNote: Bool {
        guard let studyNoteURL else { return false }
        return studyNoteURL.pathExtension.lowercased() != "leafnote"
    }

    private func enqueueStudyNoteInsertion(_ text: String) {
        if let existing = pendingPageReference, !existing.isEmpty {
            pendingPageReference = existing + "\n\n" + text
        } else {
            pendingPageReference = text
        }
    }

    private func insertCurrentPageReference() {
        guard studyNoteURL != nil, let pageReference else { copyPageReference(); return }
        setStudyNoteVisible(true); studyPane = .companion
        enqueueStudyNoteInsertion(pageReference)
        if !isMarkdownStudyNote { platform.copyText(pageReference) }
    }

    private func insertDictationSummary(_ formattedSummary: String) {
        let summary = pageReference.map { "\(formattedSummary)\n\($0)" } ?? formattedSummary
        insertOrCopyToStudyNote(
            summary,
            copiedStatus: String(localized: "Copied dictation summary with page link")
        )
    }

    private func handleCapturedRegionExcerpt(image: UIImage, pageNumber: Int) {
        guard let workspaceRoot else { return }
        let pdfURL = url
        Task {
            guard let noteURL = await ensureStudyNoteAsync() else { return }
            do {
                if let md = try await IPadPDFDocumentHelpers.saveRegionExcerptAsync(image: image, pdfURL: pdfURL, page: pageNumber, targetDirectory: noteURL.deletingLastPathComponent(), root: workspaceRoot) {
                    if noteURL.pathExtension.lowercased() == "leafnote" {
                        setStudyNoteVisible(true); studyPane = .companion
                        enqueueStudyNoteInsertion(md); platform.copyText(md)
                        annotations.showStatus(String(localized: "Box excerpt added with page backlink"))
                    } else {
                        setStudyNoteVisible(true)
                        studyPane = .companion
                        enqueueStudyNoteInsertion(md)
                        annotations.showStatus(String(localized: "Box excerpt added with page backlink"))
                    }
                }
            } catch { annotations.showStatus(error.localizedDescription) }
        }
    }

    private func insertTaskExcerptToStudyNote() {
        guard let workspaceRoot,
              let entry = LeafspanPDFStudyHelper.formatTaskExcerptMarkdown(excerptText: annotations.selectedAnnotation?.excerpt, pdfURL: url, page: currentPage, root: workspaceRoot) else { return }
        insertOrCopyToStudyNote(
            entry,
            existingStatus: String(localized: "Added as task with page backlink"),
            createdStatus: String(localized: "Added as task with page backlink"),
            copiedStatus: String(localized: "Copied task with page backlink")
        )
    }

    private func insertOrCopyToStudyNote(
        _ content: String,
        existingStatus: String? = nil,
        createdStatus: String? = nil,
        copiedStatus: String
    ) {
        switch IPadPDFStudyNoteTarget.resolve(currentURL: studyNoteURL) {
        case .handwritten:
            if !showsStudyNote { withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { setStudyNoteVisible(true) } }
            studyPane = .companion; enqueueStudyNoteInsertion(content)
            platform.copyText(content)
            annotations.showStatus(existingStatus ?? copiedStatus)
        case .markdown:
            if !showsStudyNote {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { setStudyNoteVisible(true) }
            }
            studyPane = .companion
            enqueueStudyNoteInsertion(content)
            if let existingStatus { annotations.showStatus(existingStatus) }
        case .needsCreate:
            studyNoteURL = nil
            Task {
                guard await ensureStudyNoteAsync() != nil else {
                    platform.copyText(content)
                    annotations.showStatus(copiedStatus)
                    return
                }
                setStudyNoteVisible(true)
                studyPane = .companion
                enqueueStudyNoteInsertion(content)
                if let createdStatus { annotations.showStatus(createdStatus) }
            }
        }
    }

    @discardableResult
    private func ensureStudyNoteAsync() async -> URL? {
        if let existing = studyNoteURL,
           FileManager.default.fileExists(atPath: existing.path) {
            return existing
        }
        studyNoteURL = nil
        return await openStudyNote(kind: .markdown) {
            try await IPadPDFDocumentHelpers.createStudyNoteAsync(for: url)
        }
    }

    @discardableResult
    private func openStudyNote(
        kind: LeafspanDocumentKind,
        _ create: () async throws -> URL
    ) async -> URL? {
        do {
            let noteURL = try await create()
            if workspace.document(at: noteURL) == nil {
                workspace.registerCreatedDocument(at: noteURL, kind: kind, selectImmediately: false)
            }
            chooseStudyNote(noteURL)
            studyNoteError = nil
            return noteURL
        } catch {
            studyNoteError = error.localizedDescription
            return nil
        }
    }

    private func createStudyNote() {
        Task { _ = await openStudyNote(kind: .markdown) { try await IPadPDFDocumentHelpers.createStudyNoteAsync(for: url) } }
    }

    private func createMindMapFromPDF() {
        guard let document else { return }
        let pdfURL = url, root = workspaceRoot
        Task {
            _ = await openStudyNote(kind: .markdown) {
                try await IPadPDFDocumentHelpers.createMindMapFromPDFAsync(document: document, pdfURL: pdfURL, workspaceRoot: root)
            }
        }
    }

    private func createHandwrittenStudyNote() {
        Task { _ = await openStudyNote(kind: .handwritten) { try await IPadPDFDocumentHelpers.createHandwrittenStudyNote(for: url) } }
    }

    private var pageReference: String? {
        guard let workspaceRoot else { return nil }
        return LeafspanPDFPageReference.markdown(
            for: url,
            page: currentPage,
            root: workspaceRoot
        )
    }

    private func copyPageReference() {
        guard let pageReference else { return }
        platform.copyText(pageReference)
        copiedReference = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copiedReference = false
        }
    }

    private func resetAllModals() {
        highlightsFollowUp.cancelPending()
        dictationFollowUp.cancelPending()
        IPadPDFModalCoordinationPolicy.resetAll(showsHighlights: &showsPDFHighlights, showsSearch: &showsPDFSearch, showsDictation: &showsPDFDictation)
    }

    private func pdfHighlightsPopover(for doc: PDFDocument) -> some View {
        IPadPDFHighlightsPopoverContent(
            document: doc, pdfURL: url, workspaceRoot: workspaceRoot,
            annotations: annotations, highlightsFollowUp: highlightsFollowUp,
            currentPage: $currentPage, showsPDFHighlights: $showsPDFHighlights,
            isCompact: horizontalSizeClass == .compact, theme: appearance.theme,
            onPresentNoteEditor: { editingPDFNoteText = $1; editingPDFNoteTarget = $0 },
            onSave: savePDFAnnotations,
            onQuoteToNote: { sendPDFQuoteToNote(excerpt: $0, pageNumber: $1, anchor: $2) },
            onCopyAll: copyAllHighlightsAsMarkdown,
            onExportDigest: exportHighlightsDigestNote,
            onStartReview: {
                showsPDFHighlights = false
                showsHighlightReview = true
            },
            onSelectCitedRegion: { region in
                guard let jump = IPadPDFAnchorHelper.jumpResolution(for: region, in: doc) else { return }
                applyJump(page: jump.page, selection: jump.selection, resolution: jump.resolution)
            },
            onOpenCitingNote: { region in
                if let studyNoteURL, IPadPDFDocumentHelpers.sameFile(studyNoteURL, region.sourceNote) {
                    setStudyNoteVisible(true); studyPane = .companion
                } else {
                    workspace.selectDocument(at: region.sourceNote)
                }
            }
        )
    }

    private func highlightDigestEntries() -> [LeafspanPDFHighlightDigestEntry] {
        annotations.highlights.map { item in
            let anchor = item.annotation.type == "Text"
                ? nil
                : IPadPDFAnchorHelper.sourceAnchor(for: item.page, bounds: item.annotation.bounds, pageNumber: item.pageNumber)
            let link = IPadPDFDocumentHelpers.formattedCitation(
                url: url,
                workspaceRoot: workspaceRoot,
                excerpt: nil,
                pageNumber: item.pageNumber,
                anchor: anchor
            )
            return LeafspanPDFHighlightDigestEntry(
                id: item.id,
                pageNumber: item.pageNumber,
                kind: LeafspanPDFHighlightKind(annotationType: item.annotation.type),
                excerpt: item.excerpt,
                note: item.noteContents,
                citationLink: link
            )
        }
    }

    private func exportHighlightsDigestNote() {
        let entries = highlightDigestEntries()
        guard !entries.isEmpty else { return }
        let isChinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
        let title = url.deletingPathExtension().lastPathComponent
        let markdown = LeafspanPDFHighlightDigestFormatter.markdown(
            title: title,
            entries: entries,
            includeNotes: true,
            localizedChinese: isChinese
        )
        let digestURL = LeafspanPDFHighlightDigestFormatter.uniqueDigestURL(for: url)
        do {
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(markdown.utf8), to: digestURL)
            workspace.refresh()
            workspace.selectDocument(at: digestURL)
            annotations.showStatus(
                String(
                    format: String(localized: "Exported digest to %@"),
                    digestURL.lastPathComponent
                )
            )
        } catch {
            annotations.showStatus(String(localized: "Unable to export study digest."))
        }
    }

    private func copyAllHighlightsAsMarkdown() {
        let combined = IPadPDFDocumentHelpers.highlightsMarkdown(highlights: annotations.highlights, url: url, workspaceRoot: workspaceRoot)
        if showsStudyNote, isMarkdownStudyNote {
            studyPane = .companion
            enqueueStudyNoteInsertion(combined)
            annotations.showStatus(String(localized: "Inserted highlights into Study Note"))
        } else {
            platform.copyText(combined)
            annotations.showStatus(String(localized: "Copied highlights with page links"))
        }
    }

    private func formattedPDFCitation(excerpt: String?, pageNumber: Int, anchor: LeafspanPDFSourceAnchor? = nil) -> String {
        IPadPDFDocumentHelpers.formattedCitation(url: url, workspaceRoot: workspaceRoot, excerpt: excerpt, pageNumber: pageNumber, anchor: anchor)
    }

    private func sendPDFQuoteToNote(excerpt: String, pageNumber: Int, anchor: LeafspanPDFSourceAnchor? = nil) {
        let block = IPadPDFDocumentHelpers.formatQuoteBlock(excerpt: excerpt, pdfURL: url, pageNumber: pageNumber, workspaceRoot: workspaceRoot, anchor: anchor)
        insertOrCopyToStudyNote(
            block,
            existingStatus: String(localized: "Inserted quote into Study Note"),
            createdStatus: String(localized: "Created Study Note & inserted quote"),
            copiedStatus: String(localized: "Copied quote with page link")
        )
    }

    private func beginNewStickyNoteAnnotation(in doc: PDFDocument) {
        let index = min(max(0, currentPage - 1), max(0, doc.pageCount - 1))
        guard let page = doc.page(at: index) else { return }
        editingPDFNoteText = ""
        editingPDFNoteTarget = IPadPDFNoteDraft(
            page: page,
            existingAnnotation: nil,
            excerpt: nil
        )
    }

    private func schedulePagePersistence(for newPage: Int) {
        pagePersistTask?.cancel()
        pagePersistTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            pagePersistTask = nil
            onPageChange?(newPage)
        }
    }

    private func flushPendingPagePersistIfNeeded() {
        guard let pending = pagePersistTask else { return }
        pending.cancel()
        pagePersistTask = nil
        onPageChange?(currentPage)
    }

    private func savePDFAnnotations(_ doc: PDFDocument) {
        annotations.scheduleSave(doc, to: loadedDocumentURL ?? url)
    }
}
