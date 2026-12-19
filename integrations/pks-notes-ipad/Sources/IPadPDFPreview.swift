import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

struct PDFFilePreview: View {
    let url: URL
    let workspaceRoot: URL?
    var initialPage: Int? = nil
    var onPageChange: ((Int) -> Void)? = nil
    var onStudyModeChange: ((Bool) -> Void)? = nil
    var onCompactHUDVisibilityChange: ((Bool) -> Void)? = nil
    var isActive: Bool = true

    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var document: PDFDocument?
    @State private var studyNoteURL: URL?
    @State private var showsStudyNote = false
    @State private var studyPane: IPadCompanionPane = .primary
    @State private var isChoosingStudyNote = false
    @State private var studyNoteError: String?
    @State private var pendingPageReference: String?
    @State private var currentPage = 1
    @State private var isCompactHUDVisible = false
    @State private var pagePersistTask: Task<Void, Never>?
    @State private var pdfSearchTask: Task<Void, Never>?
    @State private var loadFailed = false
    @State private var pdfReloadToken = 0
    @State private var copiedReference = false
    @State private var pdfOutlineItems: [IPadPDFOutlineItem] = []
    @StateObject private var annotations = IPadPDFAnnotationSession()
    @State private var showsPDFHighlights = false
    @State private var showsPDFSearch = false
    @State private var pdfSearchQuery = ""
    @State private var pdfSearchHits: [IPadPDFSearchHit] = []
    @State private var focusedSelection: PDFSelection?
    @State private var highlightRequest: IPadPDFHighlightRequest?
    @State private var pdfSaveTask: Task<Void, Never>?
    @State private var hasPendingPDFSave = false
    @State private var pdfSaveErrorMessage: String?
    @State private var isPDFInkMode = false
    @State private var isRegionExcerptMode = false
    @State private var pdfInkTool: IPadPDFInkTool = .pen
    @State private var pdfInkColorIndex = 0
    @State private var pdfInkWidthTier = 0
    @State private var editingPDFNoteTarget: IPadPDFNoteDraft?
    @State private var editingPDFNoteText = ""
    @AppStorage("leafspan.ipad.pdfInkPencilOnly") private var pdfInkPencilOnly = true
    @AppStorage("leafspan.ipad.pdfLastMarkupColor") private var pdfLastMarkupColorKey = "yellow"
    @AppStorage("leafspan.ipad.pdfLastMarkupType") private var pdfLastMarkupTypeKey = "highlight"

    init(
        url: URL,
        workspaceRoot: URL?,
        initialPage: Int? = nil,
        onPageChange: ((Int) -> Void)? = nil,
        onStudyModeChange: ((Bool) -> Void)? = nil,
        onCompactHUDVisibilityChange: ((Bool) -> Void)? = nil,
        isActive: Bool = true
    ) {
        self.url = url; self.workspaceRoot = workspaceRoot; self.initialPage = initialPage; self.onPageChange = onPageChange
        self.onStudyModeChange = onStudyModeChange; self.onCompactHUDVisibilityChange = onCompactHUDVisibilityChange; self.isActive = isActive
        let cached = IPadPDFDocumentMemoryCache.shared.cachedDocument(for: url)
        _document = State(initialValue: cached)
        if let initialPage, let cached, cached.pageCount > 0 {
            _currentPage = State(initialValue: min(max(1, initialPage), cached.pageCount))
        } else {
            _currentPage = State(initialValue: max(1, initialPage ?? 1))
        }
    }
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("leafspan.ipad.pdfDarkComfort") private var pdfDarkComfort = false
    @AppStorage("leafspan.ipad.pdfDarkFollowsAppearance") private var pdfDarkFollowsAppearance = false

    private var effectivePDFDarkComfort: Bool {
        pdfDarkComfort || (pdfDarkFollowsAppearance && colorScheme == .dark)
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
        isActive && (!showsStudyNote || studyPane == .primary)
    }

    var body: some View {
        Group {
            if showsStudyNote, let studyNoteURL {
                IPadCompanionHost(
                    activePane: $studyPane,
                    primaryTitle: String(localized: "PDF"),
                    companionTitle: String(localized: "Notes")
                ) {
                    pdfSurface
                } companion: {
                    if studyNoteURL.pathExtension.lowercased() == "leafnote" {
                        IPadHandwrittenNoteView(
                            url: studyNoteURL,
                            isActive: isActive && studyPane == .companion
                        )
                        .id(studyNoteURL)
                    } else {
                        MarkdownFilePreview(
                            url: studyNoteURL,
                            presentation: .studyNote,
                            insertionRequest: $pendingPageReference,
                            onOpenLink: openStudyNoteLink,
                            isActive: isActive && studyPane == .companion,
                            onActivate: {
                                studyPane = .companion
                            }
                        )
                        .id(studyNoteURL)
                    }
                }
            } else {
                pdfSurface
            }
        }
        .task(id: "\(url.standardizedFileURL.path)#\(pdfReloadToken)") {
            let hadCachedDocument = (document != nil)
            if !hadCachedDocument {
                document = nil
                currentPage = max(1, initialPage ?? 1)
            }
            loadFailed = false
            showsStudyNote = false
            studyPane = .primary
            pendingPageReference = nil
            let targetURL = url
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
                pdfOutlineItems = loadedResult.outlines
                annotations.reset(highlights: loadedResult.highlights)
                pdfSearchQuery = ""
                pdfSearchHits = []
                focusedSelection = nil
                if let initialPage {
                    currentPage = min(max(1, initialPage), loaded.pageCount)
                }
            } else {
                pdfOutlineItems = []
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
        .onDisappear {
            pdfSearchTask?.cancel()
            annotations.cancelTasks()
            flushPendingPagePersistIfNeeded()
            flushPendingPDFSaveIfNeeded()
            onStudyModeChange?(false)
            onCompactHUDVisibilityChange?(false)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || phase == .inactive {
                flushPendingPagePersistIfNeeded()
                flushPendingPDFSaveIfNeeded()
            }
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
                pdfSaveErrorMessage: $pdfSaveErrorMessage,
                studyNoteError: $studyNoteError
            )
        )

    }

    @ViewBuilder
    private var pdfSurface: some View {
        if let document {
            ZStack(alignment: .bottom) {
                PDFKitReader(
                    document: document,
                    currentPage: $currentPage,
                    highlightRequest: $highlightRequest,
                    focusedSelection: $focusedSelection,
                    selectedAnnotationBounds: annotations.selectedAnnotation.map { ($0.page, $0.annotation.bounds) },
                    isInkMode: isPDFInkMode,
                    inkTool: pdfInkTool,
                    inkColor: activePDFInkColor,
                    inkLineWidth: activePDFInkWidth,
                    pencilOnly: effectivePDFInkPencilOnly,
                    isRegionExcerptMode: isRegionExcerptMode,
                    onSelectAnnotation: { tapped in
                        withAnimation(.easeInOut(duration: 0.16)) {
                            annotations.selectedAnnotation = tapped
                        }
                    },
                    onDidAnnotate: { entry, feedback in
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
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            if horizontalSizeClass == .compact && !isPDFInkMode && !isRegionExcerptMode {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    isCompactHUDVisible.toggle()
                                }
                            }
                        }
                    )

                VStack(spacing: 10) {
                    if let status = annotations.statusMessage {
                        IPadPDFStatusToast(
                            message: status,
                            canUndo: annotations.canUndo,
                            theme: appearance.theme,
                            onUndo: { annotations.undo(in: document, onSave: savePDFAnnotations) }
                        )
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if isPDFInkMode {
                        pdfInkToolbar(in: document)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if let activeAnn = annotations.selectedAnnotation {
                        pdfSelectedAnnotationBar(activeAnn, in: document)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if horizontalSizeClass != .compact || isCompactHUDVisible || isPDFInkMode || isRegionExcerptMode || annotations.selectedAnnotation != nil || showsPDFSearch || showsPDFHighlights {
                        IPadPDFActionPill(
                        currentPage: currentPage,
                        pageCount: document.pageCount,
                        hasPageReference: pageReference != nil,
                        copiedReference: copiedReference,
                        draggableCitation: formattedPDFCitation(excerpt: nil, pageNumber: currentPage),
                        isPDFPaneActive: isPDFPaneActive,
                        hasOutlineItems: !pdfOutlineItems.isEmpty,
                        isOutlinePresented: Binding(
                            get: { foundation.isInspectorPresented(.outline, forDocumentURL: url) },
                            set: { isPresented in
                                if isPresented {
                                    foundation.setInspector(.outline, forDocumentURL: url)
                                } else if foundation.isInspectorPresented(.outline, forDocumentURL: url) {
                                    foundation.closeInspector()
                                }
                            }
                        ),
                        showsPDFSearch: $showsPDFSearch,
                        showsPDFHighlights: $showsPDFHighlights,
                        highlightRequest: $highlightRequest,
                        pdfLastMarkupTypeKey: $pdfLastMarkupTypeKey,
                        pdfLastMarkupColorKey: $pdfLastMarkupColorKey,
                        hasSelectedAnnotation: annotations.selectedAnnotation != nil,
                        canUndo: annotations.canUndo,
                        canRedo: annotations.canRedo,
                        highlightsCount: annotations.highlights.count,
                        isPDFInkMode: isPDFInkMode,
                        isRegionExcerptMode: isRegionExcerptMode,
                        pdfDarkComfort: pdfDarkComfort,
                        hasStudyNote: studyNoteURL != nil,
                        showsStudyNote: showsStudyNote,
                        isCompact: horizontalSizeClass == .compact,
                        theme: appearance.theme,
                        onPreviousPage: goToPreviousPage,
                        onNextPage: goToNextPage,
                        onCiteAction: {
                            if showsStudyNote, isMarkdownStudyNote {
                                insertCurrentPageReference()
                            } else {
                                copyPageReference()
                            }
                        },
                        onToggleOutline: { foundation.toggleInspector(.outline, forDocumentURL: url) },
                        onPrimaryHighlight: {
                            let preset = preferredMarkupPreset
                            highlightRequest = .add(color: preset.color, subtype: preset.subtype)
                        },
                        onAddStickyNote: { beginNewStickyNoteAnnotation(in: document) },
                        onUndo: { annotations.undo(in: document, onSave: savePDFAnnotations) },
                        onRedo: { annotations.redo(in: document, onSave: savePDFAnnotations) },
                        onClearSelection: {
                            highlightRequest = .clearSelection
                            annotations.selectedAnnotation = nil
                        },
                        onShowHighlights: {
                            annotations.highlights = IPadPDFHighlightItem.extract(from: document)
                            showsPDFHighlights = true
                        },
                        onToggleInkMode: {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                isPDFInkMode.toggle()
                                if isPDFInkMode {
                                    isRegionExcerptMode = false
                                    annotations.selectedAnnotation = nil
                                }
                            }
                            annotations.showStatus(
                                isPDFInkMode
                                    ? String(localized: "PDF Ink Mode · Draw directly on page")
                                    : String(localized: "PDF Ink Mode off")
                            )
                        },
                        onToggleRegionExcerpt: {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                isRegionExcerptMode.toggle()
                                if isRegionExcerptMode {
                                    isPDFInkMode = false
                                    annotations.selectedAnnotation = nil
                                }
                            }
                            annotations.showStatus(
                                isRegionExcerptMode
                                    ? String(localized: "Box Excerpt · Drag around a formula or problem")
                                    : String(localized: "Box Excerpt off")
                            )
                        },
                        onInsertTaskExcerpt: insertTaskExcerptToStudyNote,
                        onToggleDarkComfort: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                pdfDarkComfort.toggle()
                            }
                        },
                        onToggleStudyNote: {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                setStudyNoteVisible(!showsStudyNote)
                            }
                        },
                        onChooseStudyNote: { isChoosingStudyNote = true },
                        onCreateStudyNote: createStudyNote,
                        onCreateHandwrittenStudyNote: createHandwrittenStudyNote,
                        onCreateMindMapFromPDF: createMindMapFromPDF,
                        onInsertPageReference: insertCurrentPageReference,
                        onDictateSummary: insertDictationSummary,
                        searchPopover: { pdfSearchPopover(for: document) },
                        outlinePopover: { pdfOutlinePopover },
                        highlightsPopover: { pdfHighlightsPopover(for: document) }
                        )
                    }
                }
                .padding(.horizontal, horizontalSizeClass == .compact ? 12 : 0)
                .padding(.bottom, 18)
            }
        } else if loadFailed {
            ContentUnavailableView {
                Label(
                    String(localized: "Unable to Open Document"),
                    systemImage: "exclamationmark.triangle"
                )
            } description: {
                EmptyView()
            } actions: {
                Button(String(localized: "Refresh")) {
                    pdfReloadToken &+= 1
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("leafspan.pdf.error.refresh")
            }
        } else {
            ProgressView().controlSize(.large)
        }
    }

    private var studyNotePreferenceKey: String {
        "leafspan.ipad.study-note." + url.standardizedFileURL.path
    }

    private var availableNotes: [LeafspanDocument] {
        workspace.markdownDocuments
    }

    private func chooseStudyNote(_ selected: URL) {
        pendingPageReference = nil
        studyNoteURL = selected
        UserDefaults.standard.set(
            selected.standardizedFileURL.path,
            forKey: studyNotePreferenceKey
        )
        setStudyNoteVisible(true)
        studyPane = .companion
    }

    private func setStudyNoteVisible(_ visible: Bool) {
        showsStudyNote = visible
        if visible,
           let studyNoteURL,
           let companion = workspace.document(at: studyNoteURL) {
            foundation.activateCompanion(companion)
        } else if !visible {
            foundation.activateCompanion(nil)
        }
        if !visible {
            studyPane = .primary
        }
    }

    private func openStudyNoteLink(_ link: URL) -> Bool {
        guard let targetPage = IPadPDFDocumentHelpers.matchingStudyNotePDFPage(
            for: link,
            pdfURL: url,
            studyNoteURL: studyNoteURL,
            workspaceRoot: workspaceRoot,
            workspace: workspace
        ) else { return false }
        let pageCount = document?.pageCount ?? targetPage
        currentPage = min(max(1, targetPage), max(1, pageCount))
        studyPane = .primary
        foundation.activatePrimary(workspace.document(at: url))
        return true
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
        guard isMarkdownStudyNote, let pageReference else {
            copyPageReference()
            return
        }
        setStudyNoteVisible(true)
        studyPane = .companion
        enqueueStudyNoteInsertion(pageReference)
    }

    private func insertDictationSummary(_ formattedSummary: String) {
        let summary = pageReference.map { "\(formattedSummary)\n\($0)" } ?? formattedSummary
        if studyNoteURL != nil && !isMarkdownStudyNote {
            platform.copyText(summary)
            annotations.showStatus(String(localized: "Copied dictation summary with page link"))
            return
        }
        Task {
            guard await ensureStudyNoteAsync() != nil else {
                platform.copyText(summary)
                annotations.showStatus(String(localized: "Copied dictation summary with page link"))
                return
            }
            setStudyNoteVisible(true)
            studyPane = .companion
            enqueueStudyNoteInsertion(summary)
        }
    }

    private func handleCapturedRegionExcerpt(image: UIImage, pageNumber: Int) {
        guard let workspaceRoot else { return }
        let pdfURL = url
        Task {
            guard let noteURL = await ensureStudyNoteAsync() else { return }
            do {
                if let md = try await IPadPDFDocumentHelpers.saveRegionExcerptAsync(image: image, pdfURL: pdfURL, page: pageNumber, targetDirectory: noteURL.deletingLastPathComponent(), root: workspaceRoot) {
                    if noteURL.pathExtension.lowercased() == "leafnote" {
                        platform.copyText(md)
                        annotations.showStatus(String(localized: "Box excerpt saved & link copied"))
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
        if studyNoteURL != nil && !isMarkdownStudyNote {
            platform.copyText(entry)
            annotations.showStatus(String(localized: "Copied task with page backlink"))
            return
        }
        Task {
            guard await ensureStudyNoteAsync() != nil else {
                platform.copyText(entry)
                annotations.showStatus(String(localized: "Copied task with page backlink"))
                return
            }
            setStudyNoteVisible(true)
            studyPane = .companion
            enqueueStudyNoteInsertion(entry)
            annotations.showStatus(String(localized: "Added as task with page backlink"))
        }
    }

    @discardableResult
    private func ensureStudyNoteAsync() async -> URL? {
        if let existing = studyNoteURL { return existing }
        do {
            let note = try await IPadPDFDocumentHelpers.createStudyNoteAsync(for: url)
            workspace.refresh(); chooseStudyNote(note); studyNoteError = nil
            return note
        } catch { studyNoteError = error.localizedDescription; return nil }
    }

    private func createStudyNote() { Task { _ = await ensureStudyNoteAsync() } }

    private func createMindMapFromPDF() {
        guard let document else { return }
        let pdfURL = url; let root = workspaceRoot
        Task {
            do {
                let candidate = try await IPadPDFDocumentHelpers.createMindMapFromPDFAsync(document: document, pdfURL: pdfURL, workspaceRoot: root)
                workspace.refresh(); chooseStudyNote(candidate); studyNoteError = nil
            } catch { studyNoteError = error.localizedDescription }
        }
    }

    private func createHandwrittenStudyNote() {
        Task {
            do {
                let noteURL = try await IPadPDFDocumentHelpers.createHandwrittenStudyNote(for: url)
                workspace.refresh()
                chooseStudyNote(noteURL)
                studyNoteError = nil
            } catch {
                studyNoteError = error.localizedDescription
            }
        }
    }

    private func goToPreviousPage() {
        currentPage = max(1, currentPage - 1)
    }

    private func goToNextPage() {
        guard let document else { return }
        currentPage = min(document.pageCount, currentPage + 1)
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

    private var pdfOutlinePopover: some View {
        IPadPDFOutlineSheet(
            items: pdfOutlineItems,
            theme: appearance.theme,
            onSelectPage: { page in
                foundation.closeInspector()
                currentPage = page
            }
        )
    }

    private func pdfSearchPopover(for doc: PDFDocument) -> some View {
        IPadPDFSearchSheet(
            query: $pdfSearchQuery,
            hits: pdfSearchHits,
            theme: appearance.theme,
            onSearch: { runPDFSearch(in: doc, query: $0) },
            onClear: {
                pdfSearchQuery = ""
                pdfSearchHits = []
                focusedSelection = nil
            },
            onSelectHit: { hit in
                currentPage = hit.pageNumber
                focusedSelection = hit.selection
                showsPDFSearch = false
            }
        )
    }

    private func runPDFSearch(in doc: PDFDocument, query: String) {
        pdfSearchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else {
            pdfSearchHits = []
            return
        }
        pdfSearchTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) { () -> [IPadPDFSearchHit] in
                IPadPDFDocumentHelpers.search(in: doc, query: trimmed)
            }
            let hits = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            pdfSearchHits = hits
        }
    }

    private func pdfHighlightsPopover(for doc: PDFDocument) -> some View {
        IPadPDFHighlightsSheet(
            highlights: annotations.highlights,
            theme: appearance.theme,
            formatCitation: { formattedPDFCitation(excerpt: $0, pageNumber: $1) },
            onSelectHighlight: { item in
                currentPage = item.pageNumber
                annotations.selectedAnnotation = IPadSelectedPDFAnnotation(
                    page: item.page,
                    annotation: item.annotation,
                    excerpt: item.excerpt
                )
                showsPDFHighlights = false
            },
            onEditNote: { item in
                editingPDFNoteText = item.annotation.contents ?? ""
                editingPDFNoteTarget = IPadPDFNoteDraft(
                    page: item.page,
                    existingAnnotation: item.annotation,
                    excerpt: item.excerpt
                )
                showsPDFHighlights = false
            },
            onQuoteToNote: { item in
                sendPDFQuoteToNote(excerpt: item.excerpt, pageNumber: item.pageNumber)
                showsPDFHighlights = false
            },
            onDeleteHighlight: { item in
                annotations.removeAnnotation(page: item.page, annotation: item.annotation, in: doc, onSave: savePDFAnnotations)
            },
            onCopyAll: {
                copyAllHighlightsAsMarkdown()
                showsPDFHighlights = false
            }
        )
    }

    private func copyAllHighlightsAsMarkdown() {
        let combined = IPadPDFDocumentHelpers.highlightsMarkdown(
            highlights: annotations.highlights,
            url: url,
            workspaceRoot: workspaceRoot
        )
        if showsStudyNote, isMarkdownStudyNote {
            studyPane = .companion
            enqueueStudyNoteInsertion(combined)
            annotations.showStatus(String(localized: "Inserted highlights into Study Note"))
        } else {
            platform.copyText(combined)
            annotations.showStatus(String(localized: "Copied highlights with page links"))
        }
    }

    private func formattedPDFCitation(excerpt: String?, pageNumber: Int) -> String {
        IPadPDFDocumentHelpers.formattedCitation(
            url: url,
            workspaceRoot: workspaceRoot,
            excerpt: excerpt,
            pageNumber: pageNumber
        )
    }

    private func sendPDFQuoteToNote(excerpt: String, pageNumber: Int) {
        let block = IPadPDFDocumentHelpers.formatQuoteBlock(excerpt: excerpt, pdfURL: url, pageNumber: pageNumber, workspaceRoot: workspaceRoot)
        if isMarkdownStudyNote {
            if !showsStudyNote { withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { setStudyNoteVisible(true) } }
            studyPane = .companion
            enqueueStudyNoteInsertion(block)
            annotations.showStatus(String(localized: "Inserted quote into Study Note"))
        } else if studyNoteURL == nil {
            Task {
                if await ensureStudyNoteAsync() != nil {
                    enqueueStudyNoteInsertion(block)
                    annotations.showStatus(String(localized: "Created Study Note & inserted quote"))
                } else { platform.copyText(block); annotations.showStatus(String(localized: "Copied quote with page link")) }
            }
        } else { platform.copyText(block); annotations.showStatus(String(localized: "Copied quote with page link")) }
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

    private func pdfInkToolbar(in doc: PDFDocument) -> some View {
        IPadPDFInkToolbar(
            tool: $pdfInkTool, colorIndex: $pdfInkColorIndex, widthTier: $pdfInkWidthTier,
            pencilOnly: Binding(
                get: { effectivePDFInkPencilOnly },
                set: { pdfInkPencilOnly = (UIDevice.current.userInterfaceIdiom == .phone) ? false : $0 }
            ),
            isPDFPaneActive: isPDFPaneActive,
            canUndo: annotations.canUndo, canRedo: annotations.canRedo, theme: appearance.theme,
            onTogglePencilOnly: {
                pdfInkPencilOnly.toggle()
                annotations.showStatus(pdfInkPencilOnly ? String(localized: "Apple Pencil only · Finger scrolls") : String(localized: "Finger drawing enabled"))
            },
            onUndo: { annotations.undo(in: doc, onSave: savePDFAnnotations) },
            onRedo: { annotations.redo(in: doc, onSave: savePDFAnnotations) },
            onClearPageInk: { annotations.clearInk(onPage: currentPage, in: doc, onSave: savePDFAnnotations) },
            onDone: { withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) { isPDFInkMode = false } }
        )
    }

    private func pdfSelectedAnnotationBar(_ active: IPadSelectedPDFAnnotation, in doc: PDFDocument) -> some View {
        let isNote = active.annotation.type == "Text"
        let pageNumber = max(1, doc.index(for: active.page) + 1)
        return IPadPDFSelectedAnnotationBar(
            active: active, pageNumber: pageNumber,
            citationText: formattedPDFCitation(excerpt: active.excerpt, pageNumber: pageNumber),
            theme: appearance.theme,
            onChangeColor: { annotations.changeColor(for: active, to: $0, in: doc, onSave: savePDFAnnotations) },
            onChangeWidth: { annotations.changeWidth(for: active, to: $0, in: doc, onSave: savePDFAnnotations) },
            onEditNote: {
                editingPDFNoteText = active.annotation.contents ?? ""
                editingPDFNoteTarget = IPadPDFNoteDraft(page: active.page, existingAnnotation: active.annotation, excerpt: isNote ? nil : (active.excerpt.isEmpty ? nil : active.excerpt))
            },
            onQuoteToNote: { sendPDFQuoteToNote(excerpt: active.excerpt, pageNumber: pageNumber) },
            onCopyExcerpt: { platform.copyText(active.excerpt); annotations.showStatus(String(localized: "Copied highlight")) },
            onRemove: { annotations.removeAnnotation(page: active.page, annotation: active.annotation, in: doc, onSave: savePDFAnnotations) },
            onDismiss: { withAnimation(.easeInOut(duration: 0.15)) { annotations.selectedAnnotation = nil } }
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

    private func flushPendingPDFSaveIfNeeded() {
        guard hasPendingPDFSave, let doc = document else { return }
        pdfSaveTask?.cancel(); hasPendingPDFSave = false; let targetURL = url
        Task.detached(priority: .utility) {
            if await IPadPDFDocumentHelpers.persistPDFDocument(doc, to: targetURL) { IPadPDFDocumentMemoryCache.shared.invalidate(url: targetURL) }
            else { await MainActor.run { self.hasPendingPDFSave = true; self.pdfSaveErrorMessage = String(localized: "Could not write PDF annotations to disk.") } }
        }
    }

    private func savePDFAnnotations(_ doc: PDFDocument) {
        pdfSaveTask?.cancel(); hasPendingPDFSave = true; let targetURL = url
        pdfSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(300)); guard !Task.isCancelled else { return }; hasPendingPDFSave = false
            if await IPadPDFDocumentHelpers.persistPDFDocument(doc, to: targetURL) {
                IPadPDFDocumentMemoryCache.shared.invalidate(url: targetURL)
                AppReviewPromptPolicy.shared.recordPositiveMilestone()
            } else { hasPendingPDFSave = true; pdfSaveErrorMessage = String(localized: "Could not write PDF annotations to disk.") }
        }
    }
}
