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
    @EnvironmentObject private var appLock: IPadAppLockController
    @EnvironmentObject private var purchases: LeafspanProPurchases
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
    @State private var loadFailureState: IPadPDFLoadFailureState? = nil
    @State private var suppressDisappearSave = false
    @State private var pdfReloadToken = 0
    @State private var copiedReference = false
    @State private var pdfOutlineItems: [IPadPDFOutlineItem] = []
    @State private var pdfBookmarks: [LeafspanPDFBookmark] = []
    @State private var showsPageManager = false
    @State private var showsExportSheet = false
    @State private var showsMindMapProjectionSheet = false
    @State private var showsHighlightReview = false
    @State private var showingProPaywall = false
    @State private var highlightReviewSession: LeafspanPDFHighlightReviewSession?
    @State private var pendingDigestConflict: IPadPendingDigestConflict?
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
            suppressDisappearSave = false
            let targetURL = url.standardizedFileURL
            if let previousURL = loadedDocumentURL,
               previousURL.standardizedFileURL.path != targetURL.path {
                flushPendingPagePersistIfNeeded()
                annotations.flushPendingSave(document, to: previousURL)
                document = nil
                loadedDocumentURL = nil
                resetAllModals()
                highlightReviewSession = nil
                pendingDigestConflict = nil
                currentPage = max(1, initialPage ?? 1)
            }
            let hadCachedDocument = (document != nil && loadedDocumentURL?.standardizedFileURL.path == targetURL.path)
            if !hadCachedDocument {
                document = nil
                loadedDocumentURL = nil
                resetAllModals()
                highlightReviewSession = nil
                pendingDigestConflict = nil
                currentPage = max(1, initialPage ?? 1)
                focusedSelection = nil
                jumpResolution = nil
                jumpNavigationToken = 0
                appliedNavigationToken = 0
            }
            loadFailureState = nil
            showsStudyNote = false
            studyPane = .primary
            pendingPageReference = nil
            let prefKey = studyNotePreferenceKey
            let storedPath = UserDefaults.standard.string(forKey: prefKey)
            await IPadPDFPendingFlushCoordinator.shared.waitForPendingFlushes(at: targetURL)
            guard !Task.isCancelled else { return }
            let loadedResult = await Task.detached(priority: .userInitiated) {
                IPadPDFLoadHelper.loadDocumentAndMetadata(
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
                loadFailureState = loadedResult.failureState ?? .generic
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
        .modifier(
            IPadPDFProtectionAndAppearanceSyncModifier(
                appLock: appLock,
                workspace: workspace,
                isStudyNoteProtected: isStudyNoteProtected,
                isPDFProtectionActive: isPDFProtectionActive,
                colorScheme: colorScheme,
                pdfDarkComfort: pdfDarkComfort,
                pdfDarkFollowsAppearance: pdfDarkFollowsAppearance,
                onClearPendingPageReference: { pendingPageReference = nil },
                onDismissProtectedTransientState: dismissProtectedTransientState,
                onResetDarkComfortOverride: { darkComfortSessionOverride = nil }
            )
        )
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
            onStudyModeChange?(false)
            onCompactHUDVisibilityChange?(false)
        }
        .modifier(IPadPDFMindMapProjectionModifier(isPresented: $showsMindMapProjectionSheet, pdfURL: url, studyNoteURL: studyNoteURL, document: document, workspaceRoot: workspaceRoot, appLock: appLock, studyNoteError: $studyNoteError, onOpenCreated: { performCreateMindMapFromPDF(options: $0) }, onSynced: { syncedURL in foundation.updateSession(document: workspace.document(at: syncedURL) ?? LeafspanDocument(url: syncedURL, kind: .markdown)) { $0.presentationMode = .mindMap }; chooseStudyNote(syncedURL) }, onShowStatus: { annotations.showStatus($0) }))
        .modifier(
            IPadPDFDocumentLocationModifier(
                url: url, scenePhase: scenePhase, loadedDocumentURL: $loadedDocumentURL,
                suppressDisappearSave: $suppressDisappearSave, pagePersistTask: $pagePersistTask,
                document: document, annotations: annotations, onFlushPagePersist: flushPendingPagePersistIfNeeded
            ) { restoredURL in
                IPadPDFDocumentMemoryCache.shared.invalidate(url: restoredURL)
                IPadShelfThumbnailCache.shared.invalidate(url: restoredURL)
                annotations.reset(highlights: [])
                document = nil
                loadedDocumentURL = nil
                pdfReloadToken &+= 1
            }
        )
        .modifier(
            IPadPDFModalsModifier(
                isChoosingStudyNote: $isChoosingStudyNote,
                showingProPaywall: $showingProPaywall,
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
                onRetryPDFSave: { if let doc = document { savePDFAnnotations(doc) } },
                onSavePDFCopy: { if let doc = document { let targetURL = loadedDocumentURL ?? url; IPadSaveRecoveryHelper.performPDFRecoveryCopy(document: doc, targetURL: targetURL, isStillCurrent: { (loadedDocumentURL ?? url).standardizedFileURL == targetURL.standardizedFileURL }, onSuccess: { msg in annotations.saveErrorMessage = nil; workspace.refresh(); annotations.showStatus(msg) }, onError: { annotations.saveErrorMessage = $0 }) } },
                studyNoteError: $studyNoteError,
                pendingDigestConflict: $pendingDigestConflict,
                onWriteDigestToURL: writeDigestMarkdown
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
        guard IPadPDFStudyProGatePolicy.allows(.toggleRegionExcerpt(currentlyActive: isRegionExcerptMode), unlocked: purchases.allows(.pdfStudyExport)) else { showingProPaywall = true; return }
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

    private var pdfSurface: some View {
        IPadPDFReaderSurfaceView(
            url: url,
            workspaceRoot: workspaceRoot,
            document: document,
            loadedDocumentURL: loadedDocumentURL,
            loadFailed: loadFailureState != nil,
            loadFailedIsCloudEvicted: loadFailureState == .cloudEvicted,
            pendingNavigation: pendingNavigation,
            onConsumeNavigation: onConsumeNavigation,
            pdfReloadToken: pdfReloadToken,
            pdfOutlineItems: pdfOutlineItems,
            studyNoteURL: studyNoteURL,
            showsStudyNote: showsStudyNote,
            hasPageReference: pageReference != nil,
            copiedReference: copiedReference,
            draggableCitation: formattedPDFCitation(excerpt: nil, pageNumber: currentPage),
            isPDFPaneActive: isPDFPaneActive,
            effectivePDFDarkComfort: effectivePDFDarkComfort,
            effectivePDFInkPencilOnly: effectivePDFInkPencilOnly,
            activePDFInkColor: activePDFInkColor,
            activePDFInkWidth: activePDFInkWidth,
            preferredMarkupPreset: preferredMarkupPreset,
            displayConfig: resolvedPDFDisplayConfiguration,
            layoutMode: pdfPageLayoutMode,
            scrollDirection: pdfScrollDirection,
            isCompact: horizontalSizeClass == .compact,
            theme: appearance.theme,
            markdownDocuments: workspace.markdownDocuments,
            annotations: annotations,
            searchSession: searchSession,
            highlightsFollowUp: highlightsFollowUp,
            dictationFollowUp: dictationFollowUp,
            workspace: workspace,
            foundation: foundation,
            platform: platform,
            currentPage: $currentPage,
            isCompactHUDVisible: $isCompactHUDVisible,
            highlightRequest: $highlightRequest,
            focusedSelection: $focusedSelection,
            jumpResolution: $jumpResolution,
            jumpNavigationToken: $jumpNavigationToken,
            appliedNavigationToken: $appliedNavigationToken,
            isPDFInkMode: $isPDFInkMode,
            isRegionExcerptMode: $isRegionExcerptMode,
            pdfInkTool: $pdfInkTool,
            pdfInkColorIndex: $pdfInkColorIndex,
            pdfInkWidthTier: $pdfInkWidthTier,
            pdfInkPencilOnly: $pdfInkPencilOnly,
            pdfLastMarkupTypeKey: $pdfLastMarkupTypeKey,
            pdfLastMarkupColorKey: $pdfLastMarkupColorKey,
            showsPDFSearch: $showsPDFSearch,
            showsPDFHighlights: $showsPDFHighlights,
            showsPDFDictation: $showsPDFDictation,
            showsPageManager: $showsPageManager,
            showsExportSheet: $showsExportSheet,
            showsHighlightReview: $showsHighlightReview,
            highlightReviewSession: $highlightReviewSession,
            pdfBookmarks: $pdfBookmarks,
            editingPDFNoteTarget: $editingPDFNoteTarget,
            editingPDFNoteText: $editingPDFNoteText,
            isOutlinePresented: outlinePresentationBinding,
            highlightDigestEntries: highlightDigestEntries,
            onActivatePDFPane: activatePDFPane,
            onRetryLoad: { pdfReloadToken &+= 1 },
            onSelectLayoutMode: { mode in
                activatePDFPane()
                pdfPageLayoutModeRaw = mode.rawValue
            },
            onSelectScrollDirection: { direction in
                activatePDFPane()
                pdfScrollDirectionRaw = direction.rawValue
            },
            onSaveAnnotations: savePDFAnnotations,
            onCaptureRegionExcerpt: handleCapturedRegionExcerpt,
            onCiteAction: { (showsStudyNote && isMarkdownStudyNote && !isStudyNoteProtected) ? insertCurrentPageReference() : copyPageReference() },
            onAddStickyNote: beginNewStickyNoteAnnotation,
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
            onChooseStudyNote: { guard !isPDFProtectionActive else { return }; isChoosingStudyNote = true },
            onCreateStudyNote: createStudyNote,
            onCreateHandwrittenStudyNote: createHandwrittenStudyNote,
            onCreateMindMapFromPDF: { guard !isPDFProtectionActive else { return }; guard IPadPDFStudyProGatePolicy.allows(.projectToMindMap, unlocked: purchases.allows(.pdfStudyExport)) else { showingProPaywall = true; return }; showsMindMapProjectionSheet = true },
            onInsertPageReference: insertCurrentPageReference,
            onDictateSummary: { summary in
                dictationFollowUp.request(
                    deferUntilDismiss: horizontalSizeClass == .compact,
                    dismiss: { showsPDFDictation = false },
                    perform: { insertDictationSummary(summary) }
                )
            },
            onQuoteToNote: { sendPDFQuoteToNote(excerpt: $0, pageNumber: $1, anchor: $2) },
            formatCitation: { formattedPDFCitation(excerpt: $0, pageNumber: $1, anchor: $2) },
            highlightsPopover: { pdfHighlightsPopover(for: $0) },
            onOutlineRefresh: { pdfOutlineItems = $0 }
        )
    }

    private var studyNotePreferenceKey: String {
        IPadPDFDocumentHelpers.studyNotePreferenceKey(for: url)
    }

    private var availableNotes: [LeafspanDocument] {
        IPadLockedNotePrivacyPolicy.filterDocuments(workspace.markdownDocuments, protectedPaths: appLock.contentProtectedNotePaths)
    }

    private func chooseStudyNote(_ selected: URL) {
        guard IPadLockedNotePrivacyPolicy.canChooseStudyNote(
            pdfURL: url, studyNoteURL: selected,
            isAppLocked: appLock.isLocked, protectedPaths: appLock.contentProtectedNotePaths
        ) else { return }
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

    private var isStudyNoteProtected: Bool {
        IPadLockedNotePrivacyPolicy.isProtectedStudyNote(
            studyNoteURL,
            protectedPaths: appLock.contentProtectedNotePaths
        )
    }

    private func enqueueStudyNoteInsertion(_ text: String) {
        if let existing = pendingPageReference, !existing.isEmpty {
            pendingPageReference = existing + "\n\n" + text
        } else {
            pendingPageReference = text
        }
    }

    private func insertCurrentPageReference() {
        guard !isPDFProtectionActive else { return }
        guard let noteURL = studyNoteURL, let pageReference else { copyPageReference(); return }
        let expectedRoot = workspace.root?.standardizedFileURL
        IPadPDFStudyNoteActionSupport.performWithUnlockedNote(at: noteURL, appLock: appLock, sourcePDFURL: url) {
            guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot), !isPDFProtectionActive, !appLock.isNoteContentProtected(noteURL) else { return }
            setStudyNoteVisible(true); studyPane = .companion; enqueueStudyNoteInsertion(pageReference)
            if !isMarkdownStudyNote { platform.copyText(pageReference) }
        }
    }

    private func insertDictationSummary(_ formattedSummary: String) {
        let summary = pageReference.map { "\(formattedSummary)\n\($0)" } ?? formattedSummary
        insertOrCopyToStudyNote(summary, copiedStatus: String(localized: "Copied dictation summary with page link"))
    }

    private func handleCapturedRegionExcerpt(image: UIImage, pageNumber: Int) {
        guard let workspaceRoot else { return }
        let expectedRoot = workspace.root?.standardizedFileURL
        IPadPDFStudyNoteActionSupport.performRegionExcerptCapture(
            image: image, pageNumber: pageNumber, pdfURL: url, workspaceRoot: workspaceRoot,
            studyNoteURL: studyNoteURL, appLock: appLock,
            isSameWorkspace: { LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) },
            ensureStudyNote: { await ensureStudyNoteAsync() },
            onInserted: { md, noteURL in
                setStudyNoteVisible(true); studyPane = .companion; enqueueStudyNoteInsertion(md)
                if case .handwritten = IPadPDFStudyNoteTarget.resolve(currentURL: noteURL) { platform.copyText(md) }
                annotations.showStatus(String(localized: "Box excerpt added with page backlink"))
            },
            onError: { annotations.showStatus($0) }
        )
    }

    private func insertTaskExcerptToStudyNote() {
        guard let workspaceRoot,
              let entry = LeafspanPDFStudyHelper.formatTaskExcerptMarkdown(excerptText: annotations.selectedAnnotation?.excerpt, pdfURL: url, page: currentPage, root: workspaceRoot) else { return }
        let addedStatus = String(localized: "Added as task with page backlink")
        insertOrCopyToStudyNote(entry, existingStatus: addedStatus, createdStatus: addedStatus, copiedStatus: String(localized: "Copied task with page backlink"))
    }

    private func insertOrCopyToStudyNote(_ content: String, existingStatus: String? = nil, createdStatus: String? = nil, copiedStatus: String) {
        guard !isPDFProtectionActive else { return }
        let expectedRoot = workspace.root?.standardizedFileURL
        let target = IPadPDFStudyNoteTarget.resolve(currentURL: studyNoteURL)
        switch target {
        case .handwritten(let noteURL), .markdown(let noteURL):
            IPadPDFStudyNoteActionSupport.performWithUnlockedNote(at: noteURL, appLock: appLock, sourcePDFURL: url) {
                guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot), !isPDFProtectionActive, !appLock.isNoteContentProtected(noteURL) else { return }
                if !showsStudyNote { withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { setStudyNoteVisible(true) } }
                studyPane = .companion; enqueueStudyNoteInsertion(content)
                if case .handwritten = target { platform.copyText(content); annotations.showStatus(existingStatus ?? copiedStatus) } else if let existingStatus { annotations.showStatus(existingStatus) }
            }
        case .needsCreate:
            studyNoteURL = nil
            IPadPDFStudyNoteActionSupport.performCreatedStudyNoteInsertion(
                appLock: appLock, sourcePDFURL: url,
                isSameWorkspace: { LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) },
                ensureStudyNote: { await ensureStudyNoteAsync() },
                onInsert: { noteURL in
                    guard !isPDFProtectionActive else { return }
                    setStudyNoteVisible(true); studyPane = .companion; enqueueStudyNoteInsertion(content)
                    if case .handwritten = IPadPDFStudyNoteTarget.resolve(currentURL: noteURL) { platform.copyText(content); annotations.showStatus(existingStatus ?? copiedStatus) } else if let createdStatus { annotations.showStatus(createdStatus) }
                },
                onFallbackCopy: { guard !isPDFProtectionActive else { return }; platform.copyText(content); annotations.showStatus(copiedStatus) }
            )
        }
    }

    @discardableResult
    private func ensureStudyNoteAsync() async -> URL? {
        if let existing = studyNoteURL,
           FileManager.default.fileExists(atPath: existing.path) {
            return existing
        }
        studyNoteURL = nil
        return await openStudyNote(kind: .markdown, existingTargetURL: IPadPDFStudyNoteActionSupport.defaultMarkdownStudyNoteURL(for: url)) {
            try await IPadPDFDocumentHelpers.createStudyNoteAsync(for: url)
        }
    }

    @discardableResult
    private func openStudyNote(kind: LeafspanDocumentKind, initialMode: LeafspanDocumentPresentationMode? = nil, existingTargetURL: URL? = nil, _ create: () async throws -> URL) async -> URL? {
        await IPadPDFStudyNoteActionSupport.performCreateOrOpenStudyNote(
            pdfURL: url, kind: kind, initialMode: initialMode, existingTargetURL: existingTargetURL,
            workspace: workspace, foundation: foundation, appLock: appLock,
            onChooseStudyNote: { chooseStudyNote($0); studyNoteError = nil },
            onError: { studyNoteError = $0 },
            create: create
        )
    }

    private func createStudyNote() {
        Task { _ = await openStudyNote(kind: .markdown, existingTargetURL: IPadPDFStudyNoteActionSupport.defaultMarkdownStudyNoteURL(for: url)) { try await IPadPDFDocumentHelpers.createStudyNoteAsync(for: url) } }
    }

    private func performCreateMindMapFromPDF(options: LeafspanPDFMindMapProjectionOptions) { let doc = document, pdfURL = url, root = workspaceRoot, lang = IPadPDFDocumentHelpers.resolvedDigestLanguage(); Task { _ = await openStudyNote(kind: .markdown, initialMode: .mindMap) { try await IPadPDFDocumentHelpers.createMindMapFromPDFAsync(document: doc, pdfURL: pdfURL, workspaceRoot: root, options: options, language: lang) } } }

    private func createHandwrittenStudyNote() {
        Task { _ = await openStudyNote(kind: .handwritten, existingTargetURL: IPadPDFStudyNoteActionSupport.defaultHandwrittenStudyNoteURL(for: url)) { try await IPadPDFDocumentHelpers.createHandwrittenStudyNote(for: url) } }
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
        guard !isPDFProtectionActive, let pageReference else { return }
        platform.copyText(pageReference)
        copiedReference = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copiedReference = false
        }
    }

    private var isPDFProtectionActive: Bool {
        IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
            loadedDocumentURL ?? url,
            isAppLocked: appLock.isLocked,
            protectedPaths: appLock.contentProtectedNotePaths
        )
    }

    private func dismissProtectedTransientState() {
        resetAllModals()
        showsMindMapProjectionSheet = false
        pendingDigestConflict = nil
    }

    private func resetAllModals() {
        highlightsFollowUp.cancelPending()
        dictationFollowUp.cancelPending()
        IPadPDFTransientUIResetPolicy.resetAll(
            showsHighlights: &showsPDFHighlights,
            showsSearch: &showsPDFSearch,
            showsDictation: &showsPDFDictation,
            showsPageManager: &showsPageManager,
            showsExportSheet: &showsExportSheet,
            showsHighlightReview: &showsHighlightReview,
            isChoosingStudyNote: &isChoosingStudyNote,
            isPDFInkMode: &isPDFInkMode,
            isRegionExcerptMode: &isRegionExcerptMode,
            editingPDFNoteTarget: &editingPDFNoteTarget,
            editingPDFNoteText: &editingPDFNoteText,
            studyNoteError: &studyNoteError,
            highlightRequest: &highlightRequest
        )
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
                guard IPadPDFStudyProGatePolicy.allows(.startHighlightReview, unlocked: purchases.allows(.pdfStudyExport)) else { showingProPaywall = true; return }
                showsPDFHighlights = false
                highlightReviewSession = IPadPDFDocumentHelpers.reconciledReviewSession(highlightReviewSession, entries: highlightDigestEntries())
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
        IPadPDFDocumentHelpers.highlightDigestEntries(
            highlights: annotations.highlights,
            url: url,
            workspaceRoot: workspaceRoot
        )
    }

    private func exportHighlightsDigestNote() {
        guard IPadPDFStudyProGatePolicy.allows(.exportHighlightsDigest, unlocked: purchases.allows(.pdfStudyExport)) else { showingProPaywall = true; return }
        IPadPDFStudyNoteActionSupport.requestDigestExport(pdfURL: url, workspaceRoot: workspaceRoot, annotations: annotations, appLock: appLock, workspace: workspace, onConflict: { pendingDigestConflict = $0 })
    }

    private func writeDigestMarkdown(to digestURL: URL, markdown: String) {
        IPadPDFStudyNoteActionSupport.exportDigestMarkdown(
            markdown,
            to: digestURL,
            sourcePDFURL: url,
            appLock: appLock,
            workspace: workspace,
            annotations: annotations
        )
    }

    private func copyAllHighlightsAsMarkdown() {
        let combined = IPadPDFDocumentHelpers.highlightsMarkdown(highlights: annotations.highlights, url: url, workspaceRoot: workspaceRoot)
        if showsStudyNote, isMarkdownStudyNote, !isStudyNoteProtected {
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
        editingPDFNoteTarget = IPadPDFNoteDraft(page: page, existingAnnotation: nil, excerpt: nil)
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
