import LeafspanShared
import PDFKit
import PencilKit
import SwiftUI
import UIKit

struct LeafspanDocumentDetail: View {
    let document: LeafspanDocument?
    let workspaceRoot: URL?
    var initialPresentationMode: LeafspanDocumentPresentationMode? = nil
    var onPresentationModeChange: ((LeafspanDocumentPresentationMode) -> Void)? = nil
    var initialPDFPage: Int? = nil
    var onPDFPageChange: ((Int) -> Void)? = nil
    var onStudyModeChange: ((Bool) -> Void)? = nil
    var isActive: Bool = true
    var onActivate: (() -> Void)? = nil

    var body: some View {
        Group {
            if let document {
                switch document.kind {
                case .markdown:
                    MarkdownFilePreview(
                        url: document.url,
                        initialPresentationMode: initialPresentationMode,
                        onPresentationModeChange: onPresentationModeChange,
                        isActive: isActive,
                        onActivate: onActivate
                    )
                case .pdf:
                    PDFFilePreview(
                        url: document.url,
                        workspaceRoot: workspaceRoot,
                        initialPage: initialPDFPage,
                        onPageChange: onPDFPageChange,
                        onStudyModeChange: onStudyModeChange,
                        isActive: isActive
                    )
                case .image:
                    LocalImagePreview(url: document.url, isActive: isActive)
                case .mindMap:
                    ExternalMindMapImportView(url: document.url)
                case .handwritten:
                    IPadHandwrittenNoteView(url: document.url, isActive: isActive)
                case .folder, .other:
                    ContentUnavailableView(
                        String(localized: "Select a Document"),
                        systemImage: "doc.text"
                    )
                }
            } else {
                ContentUnavailableView(
                    String(localized: "Select a Document"),
                    systemImage: "doc.text",
                    description: Text(
                        String(localized: "Choose a note, PDF, image, or mind map from the file list.")
                    )
                )
            }
        }
    }
}



private struct PDFFilePreview: View {
    let url: URL
    let workspaceRoot: URL?
    var initialPage: Int? = nil
    var onPageChange: ((Int) -> Void)? = nil
    var onStudyModeChange: ((Bool) -> Void)? = nil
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
    @State private var pagePersistTask: Task<Void, Never>?
    @State private var pdfSearchTask: Task<Void, Never>?
    @State private var loadFailed = false
    @State private var pdfReloadToken = 0
    @State private var copiedReference = false
    @State private var pdfOutlineItems: [IPadPDFOutlineItem] = []
    @State private var pdfHighlights: [IPadPDFHighlightItem] = []
    @State private var showsPDFHighlights = false
    @State private var showsPDFSearch = false
    @State private var pdfSearchQuery = ""
    @State private var pdfSearchHits: [IPadPDFSearchHit] = []
    @State private var focusedSelection: PDFSelection?
    @State private var highlightRequest: IPadPDFHighlightRequest?
    @State private var selectedAnnotation: IPadSelectedPDFAnnotation?
    @State private var pdfUndoStack: [IPadPDFAnnotationUndoEntry] = []
    @State private var pdfRedoStack: [IPadPDFAnnotationUndoEntry] = []
    @State private var pdfStatusMessage: String?
    @State private var pdfStatusTask: Task<Void, Never>?
    @State private var pdfSaveTask: Task<Void, Never>?
    @State private var hasPendingPDFSave = false
    @State private var pdfSaveErrorMessage: String?
    @State private var isPDFInkMode = false
    @State private var pdfInkTool: IPadPDFInkTool = .pen
    @State private var pdfInkColorIndex = 0
    @State private var pdfInkWidthTier = 0
    @State private var editingPDFNoteTarget: IPadPDFNoteDraft?
    @State private var editingPDFNoteText = ""
    @AppStorage("leafspan.ipad.pdfInkPencilOnly") private var pdfInkPencilOnly = false
    @AppStorage("leafspan.ipad.pdfLastMarkupColor") private var pdfLastMarkupColorKey = "yellow"
    @AppStorage("leafspan.ipad.pdfLastMarkupType") private var pdfLastMarkupTypeKey = "highlight"

    init(
        url: URL,
        workspaceRoot: URL?,
        initialPage: Int? = nil,
        onPageChange: ((Int) -> Void)? = nil,
        onStudyModeChange: ((Bool) -> Void)? = nil,
        isActive: Bool = true
    ) {
        self.url = url
        self.workspaceRoot = workspaceRoot
        self.initialPage = initialPage
        self.onPageChange = onPageChange
        self.onStudyModeChange = onStudyModeChange
        self.isActive = isActive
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

    private var activePDFInkColor: UIColor {
        let palette: [UIColor] = [
            UIColor(red: 0.12, green: 0.15, blue: 0.20, alpha: 1.0),
            UIColor.systemBlue,
            UIColor.systemRed,
            UIColor.systemOrange
        ]
        return palette[min(max(0, pdfInkColorIndex), palette.count - 1)]
    }

    private var activePDFInkWidth: CGFloat {
        if pdfInkTool == .marker { return 14 }
        return pdfInkWidthTier == 0 ? 2.5 : 5.0
    }

    private var preferredMarkupPreset: (color: UIColor, subtype: PDFAnnotationSubtype) {
        let subtype: PDFAnnotationSubtype = switch pdfLastMarkupTypeKey {
        case "underline": .underline
        case "strikeOut": .strikeOut
        default: .highlight
        }
        if subtype == .underline {
            return (UIColor.systemBlue.withAlphaComponent(0.85), .underline)
        }
        if subtype == .strikeOut {
            return (UIColor.systemRed.withAlphaComponent(0.82), .strikeOut)
        }
        let color: UIColor = switch pdfLastMarkupColorKey {
        case "green": UIColor.systemGreen.withAlphaComponent(0.38)
        case "blue": UIColor.systemBlue.withAlphaComponent(0.32)
        case "pink": UIColor.systemPink.withAlphaComponent(0.36)
        default: UIColor.systemYellow.withAlphaComponent(0.45)
        }
        return (color, .highlight)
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
            let loadedResult = await Task.detached(priority: .userInitiated) { () -> (PDFDocument?, URL?, [IPadPDFOutlineItem], [IPadPDFHighlightItem]) in
                let adjacent = targetURL.deletingPathExtension().appendingPathExtension("md")
                let resolvedNote: URL?
                if let storedPath, FileManager.default.fileExists(atPath: storedPath) {
                    resolvedNote = URL(fileURLWithPath: storedPath)
                } else if FileManager.default.fileExists(atPath: adjacent.path) {
                    resolvedNote = adjacent
                } else {
                    resolvedNote = nil
                }
                let pdf = IPadPDFDocumentMemoryCache.shared.load(url: targetURL)
                guard let pdf, pdf.pageCount > 0 else {
                    return (nil, resolvedNote, [], [])
                }
                // Bridge macOS sidecar highlights (`.leafspan/pdf-annotations.json`) onto the PDF
                // so Mac annotations are immediately visible and inspectable on iPadOS.
                let sidecarRecords = LeafspanPDFAnnotationInterop.loadSidecarRecords(
                    for: targetURL,
                    in: workspaceRoot
                )
                LeafspanPDFAnnotationInterop.applySidecarRecords(sidecarRecords, to: pdf)
                let outlines = IPadPDFOutlineItem.extract(from: pdf)
                let highlights = IPadPDFHighlightItem.extract(from: pdf)
                return (pdf, resolvedNote, outlines, highlights)
            }.value
            guard !Task.isCancelled else { return }
            studyNoteURL = loadedResult.1
            if let loaded = loadedResult.0, loaded.pageCount > 0 {
                document = loaded
                pdfOutlineItems = loadedResult.2
                pdfHighlights = loadedResult.3
                pdfSearchQuery = ""
                pdfSearchHits = []
                focusedSelection = nil
                selectedAnnotation = nil
                pdfUndoStack = []
                pdfRedoStack = []
                if let initialPage {
                    currentPage = min(max(1, initialPage), loaded.pageCount)
                }
            } else {
                pdfOutlineItems = []
                pdfHighlights = []
                loadFailed = true
            }
        }
        .onChange(of: currentPage) { _, newPage in
            pagePersistTask?.cancel()
            pagePersistTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                pagePersistTask = nil
                onPageChange?(newPage)
            }
        }
        .onChange(of: showsStudyNote) { _, active in
            onStudyModeChange?(active)
        }
        .onDisappear {
            pdfSearchTask?.cancel()
            pdfStatusTask?.cancel()
            flushPendingPagePersistIfNeeded()
            flushPendingPDFSaveIfNeeded()
            onStudyModeChange?(false)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || phase == .inactive {
                flushPendingPagePersistIfNeeded()
                flushPendingPDFSaveIfNeeded()
            }
        }
        .sheet(isPresented: $isChoosingStudyNote) {
            IPadStudyNotePicker(
                notes: availableNotes,
                onSelect: chooseStudyNote
            )
        }
        .sheet(item: $editingPDFNoteTarget) { draft in
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    if let quote = draft.excerpt, !quote.isEmpty {
                        Text(quote)
                            .font(.caption)
                            .foregroundStyle(appearance.theme.secondaryInk)
                            .lineLimit(3)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(appearance.theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    TextEditor(text: $editingPDFNoteText)
                        .font(.body)
                        .foregroundStyle(appearance.theme.ink)
                        .scrollContentBackground(.hidden)
                        .padding(12)
                        .background(appearance.theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(16)
                .background(appearance.theme.canvas)
                .navigationTitle(draft.existingAnnotation == nil ? String(localized: "Add Note") : String(localized: "Edit Note"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "Cancel")) { editingPDFNoteTarget = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Save")) {
                            if let doc = document {
                                savePDFNoteDraft(draft, text: editingPDFNoteText, in: doc)
                            }
                            editingPDFNoteTarget = nil
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .alert(
            String(localized: "Unable to Save Document"),
            isPresented: Binding(
                get: { pdfSaveErrorMessage != nil },
                set: { if !$0 { pdfSaveErrorMessage = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) { pdfSaveErrorMessage = nil }
        } message: {
            Text(pdfSaveErrorMessage ?? "")
        }
        .alert(
            String(localized: "Unable to Create Study Note"),
            isPresented: Binding(
                get: { studyNoteError != nil },
                set: { if !$0 { studyNoteError = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                studyNoteError = nil
            }
        } message: {
            Text(studyNoteError ?? "")
        }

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
                    selectedAnnotationBounds: selectedAnnotation.map { ($0.page, $0.annotation.bounds) },
                    isInkMode: isPDFInkMode,
                    inkTool: pdfInkTool,
                    inkColor: activePDFInkColor,
                    inkLineWidth: activePDFInkWidth,
                    pencilOnly: pdfInkPencilOnly,
                    onSelectAnnotation: { tapped in
                        withAnimation(.easeInOut(duration: 0.16)) {
                            selectedAnnotation = tapped
                        }
                    },
                    onDidAnnotate: { entry, feedback in
                        if let entry {
                            pushPDFUndo(entry)
                            pdfHighlights = IPadPDFHighlightItem.extract(from: document)
                            savePDFAnnotations(document)
                        }
                        if let feedback {
                            showPDFStatus(feedback)
                        }
                    }
                )
                    .colorInvert(if: effectivePDFDarkComfort)
                    .opacity(effectivePDFDarkComfort ? 0.90 : 1.0)
                    .background(appearance.theme.canvas)

                VStack(spacing: 10) {
                    if let status = pdfStatusMessage {
                        HStack(spacing: 10) {
                            Text(status)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(appearance.theme.ink)
                            if !pdfUndoStack.isEmpty {
                                Button {
                                    undoLastPDFAnnotation(in: document)
                                } label: {
                                    Text(String(localized: "Undo"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(appearance.theme.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule(style: .continuous).fill(appearance.theme.surface.opacity(0.96)))
                        .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                        .shadow(color: Color.black.opacity(0.08), radius: 8, y: 3)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if isPDFInkMode {
                        pdfInkToolbar(in: document)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if let activeAnn = selectedAnnotation {
                        pdfSelectedAnnotationBar(activeAnn, in: document)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    IPadFloatingGlassPill(cornerRadius: 20) {
                    ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        Button {
                            goToPreviousPage()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 40, height: 40)
                        }
                        .buttonStyle(.plain)
                        .disabled(currentPage <= 1)
                        .foregroundStyle(currentPage <= 1 ? appearance.theme.mutedInk : appearance.theme.ink)
                        .accessibilityLabel(String(localized: "Previous Page"))

                        Text("\(currentPage) / \(document.pageCount)")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(appearance.theme.ink)
                            .padding(.horizontal, 6)

                        Button {
                            goToNextPage()
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 40, height: 40)
                        }
                        .buttonStyle(.plain)
                        .disabled(currentPage >= document.pageCount)
                        .foregroundStyle(currentPage >= document.pageCount ? appearance.theme.mutedInk : appearance.theme.ink)
                        .accessibilityLabel(String(localized: "Next Page"))

                        if pageReference != nil {
                            Rectangle()
                                .fill(appearance.theme.hairline)
                                .frame(width: 1, height: 18)
                                .padding(.horizontal, 4)

                            Button {
                                if showsStudyNote, studyNoteURL != nil {
                                    insertCurrentPageReference()
                                } else {
                                    copyPageReference()
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: copiedReference ? "checkmark" : (showsStudyNote ? "text.badge.plus" : "quote.opening"))
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(copiedReference ? String(localized: "Copied") : String(localized: "Cite"))
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(copiedReference ? appearance.theme.accent : appearance.theme.ink)
                                .padding(.horizontal, 10)
                                .frame(height: 36)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .draggable(formattedPDFCitation(excerpt: nil, pageNumber: currentPage))
                        }

                        Rectangle()
                            .fill(appearance.theme.hairline)
                            .frame(width: 1, height: 18)
                            .padding(.horizontal, 4)

                        Button {
                            showsPDFSearch.toggle()
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(showsPDFSearch ? appearance.theme.accent : appearance.theme.ink)
                                .frame(width: 38, height: 38)
                        }
                        .buttonStyle(.plain)
                        .conditionalKeyboardShortcut(isPDFPaneActive, "f", modifiers: .command)
                        .accessibilityLabel(String(localized: "Search PDF"))
                        .accessibilityIdentifier("leafspan.pdf.search")
                        .popover(isPresented: $showsPDFSearch) {
                            pdfSearchPopover(for: document)
                        }

                        if !pdfOutlineItems.isEmpty {
                            Button {
                                foundation.toggleInspector(.outline, forDocumentURL: url)
                            } label: {
                                Image(systemName: "list.bullet.indent")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(appearance.theme.ink)
                                    .frame(width: 38, height: 38)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "Outline"))
                            .popover(
                                isPresented: Binding(
                                    get: { foundation.isInspectorPresented(.outline, forDocumentURL: url) },
                                    set: { isPresented in
                                        if isPresented {
                                            foundation.setInspector(.outline, forDocumentURL: url)
                                        } else if foundation.isInspectorPresented(.outline, forDocumentURL: url) {
                                            foundation.closeInspector()
                                        }
                                    }
                                )
                            ) {
                                pdfOutlinePopover
                            }
                        }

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
                                beginNewStickyNoteAnnotation(in: document)
                            } label: {
                                Label(String(localized: "Add Note"), systemImage: "note.text.badge.plus")
                            }
                            Divider()
                            Button(role: .destructive) {
                                highlightRequest = .removeInSelection
                            } label: {
                                Label(String(localized: "Remove Highlight on Selection"), systemImage: "eraser")
                            }
                            if !pdfUndoStack.isEmpty {
                                Button {
                                    undoLastPDFAnnotation(in: document)
                                } label: {
                                    Label(String(localized: "Undo Last Markup"), systemImage: "arrow.uturn.backward")
                                }
                            }
                            if !pdfRedoStack.isEmpty {
                                Button {
                                    redoLastPDFAnnotation(in: document)
                                } label: {
                                    Label(String(localized: "Redo"), systemImage: "arrow.uturn.forward")
                                }
                            }
                            Button {
                                highlightRequest = .clearSelection
                                selectedAnnotation = nil
                            } label: {
                                Label(String(localized: "Clear Selection"), systemImage: "xmark.circle")
                            }
                            Divider()
                            Button {
                                pdfHighlights = IPadPDFHighlightItem.extract(from: document)
                                showsPDFHighlights = true
                            } label: {
                                Label(
                                    pdfHighlights.isEmpty
                                        ? String(localized: "Highlights")
                                        : "\(String(localized: "Highlights")) (\(pdfHighlights.count))",
                                    systemImage: "list.bullet.rectangle"
                                )
                            }
                        } label: {
                            Image(systemName: "highlighter")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(selectedAnnotation != nil ? appearance.theme.accent : appearance.theme.ink)
                                .frame(width: 38, height: 38)
                        } primaryAction: {
                            let preset = preferredMarkupPreset
                            highlightRequest = .add(color: preset.color, subtype: preset.subtype)
                        }
                        .accessibilityLabel(String(localized: "Highlight"))
                        .accessibilityIdentifier("leafspan.pdf.highlight")
                        .popover(isPresented: $showsPDFHighlights) {
                            pdfHighlightsPopover(for: document)
                        }

                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                isPDFInkMode.toggle()
                                if isPDFInkMode {
                                    selectedAnnotation = nil
                                }
                            }
                            showPDFStatus(
                                isPDFInkMode
                                    ? String(localized: "PDF Ink Mode · Draw directly on page")
                                    : String(localized: "PDF Ink Mode off")
                            )
                        } label: {
                            Image(systemName: isPDFInkMode ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(isPDFInkMode ? appearance.theme.accent : appearance.theme.ink)
                                .frame(width: 38, height: 38)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Draw on PDF"))
                        .accessibilityIdentifier("leafspan.pdf.ink")

                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                pdfDarkComfort.toggle()
                            }
                        } label: {
                            Image(systemName: pdfDarkComfort ? "moon.stars.fill" : "moon.stars")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(pdfDarkComfort ? appearance.theme.accent : appearance.theme.ink)
                                .frame(width: 40, height: 40)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "PDF Dark Comfort"))

                        Rectangle()
                            .fill(appearance.theme.hairline)
                            .frame(width: 1, height: 18)
                            .padding(.horizontal, 4)

                        Menu {
                            if studyNoteURL != nil {
                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                        setStudyNoteVisible(!showsStudyNote)
                                    }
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
                                isChoosingStudyNote = true
                            } label: {
                                Label(String(localized: "Choose Study Note"), systemImage: "doc.text")
                            }
                            Button {
                                createStudyNote()
                            } label: {
                                Label(String(localized: "New Study Note"), systemImage: "doc.badge.plus")
                            }
                            Button {
                                createHandwrittenStudyNote()
                            } label: {
                                Label(String(localized: "New Handwritten Study Note"), systemImage: "pencil.and.scribble")
                            }
                            Button {
                                createMindMapFromPDF()
                            } label: {
                                Label(String(localized: "Project to Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
                            }
                            if studyNoteURL != nil, pageReference != nil {
                                Divider()
                                Button {
                                    insertCurrentPageReference()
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
                                .foregroundStyle(showsStudyNote ? appearance.theme.accent : appearance.theme.ink)
                                .frame(width: 40, height: 40)
                        } primaryAction: {
                            if studyNoteURL != nil {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                    setStudyNoteVisible(!showsStudyNote)
                                }
                            } else {
                                isChoosingStudyNote = true
                            }
                        }
                        .accessibilityLabel(String(localized: "Study Notes"))
                        .accessibilityIdentifier("leafspan.pdf.studyNote")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    }
                    .scrollDisabled(horizontalSizeClass != .compact)
                    .fixedSize(horizontal: horizontalSizeClass != .compact, vertical: true)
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
        guard let workspaceRoot,
              let target = LeafspanPDFNavigationTarget(url: link),
              let linkedPDF = resolveWorkspaceLink(link, root: workspaceRoot),
              sameFile(linkedPDF, url)
        else {
            return false
        }

        let pageCount = document?.pageCount ?? target.page
        currentPage = min(max(1, target.page), max(1, pageCount))
        studyPane = .primary
        foundation.activatePrimary(workspace.document(at: url))
        return true
    }

    private func resolveWorkspaceLink(_ link: URL, root: URL) -> URL? {
        let rawPath = link.path.removingPercentEncoding ?? link.path
        let relativePath = rawPath.hasPrefix("/")
            ? String(rawPath.dropFirst())
            : rawPath
        guard !relativePath.isEmpty else { return nil }

        let canonicalRoot = root.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let candidate = canonicalRoot
            .appendingPathComponent(relativePath)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL

        let rootPrefix = canonicalRoot.path.hasSuffix("/")
            ? canonicalRoot.path
            : canonicalRoot.path + "/"
        guard candidate.path.hasPrefix(rootPrefix) else { return nil }
        return candidate
    }

    private func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL.path
        ==
        rhs.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL.path
    }

    private func insertCurrentPageReference() {
        guard studyNoteURL != nil, let pageReference else { return }
        setStudyNoteVisible(true)
        studyPane = .companion
        pendingPageReference = pageReference
    }

    private func createStudyNote() {
        let directory = url.deletingLastPathComponent()
        let title = url.deletingPathExtension().lastPathComponent
        let note = directory.appendingPathComponent(title + " - Notes.md")
        do {
            if !FileManager.default.fileExists(atPath: note.path) {
                let markdown = "# " + title + "\n\n"
                try Data(markdown.utf8).write(to: note, options: .atomic)
            }
            workspace.refresh()
            chooseStudyNote(note)
            studyNoteError = nil
        } catch {
            studyNoteError = error.localizedDescription
        }
    }

    private func createMindMapFromPDF() {
        guard let document else { return }
        let projected = LeafspanPDFMindMapProjector.project(
            document: document,
            pdfURL: url,
            workspaceRoot: workspaceRoot
        )
        let directory = url.deletingLastPathComponent()
        let stem = projected.suggestedFilename.hasSuffix(".md")
            ? String(projected.suggestedFilename.dropLast(3))
            : projected.suggestedFilename
        var candidate = directory.appendingPathComponent("\(stem).md")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(stem) \(suffix).md")
            suffix += 1
        }
        do {
            try Data(projected.markdown.utf8).write(to: candidate, options: .atomic)
            workspace.refresh()
            chooseStudyNote(candidate)
            studyNoteError = nil
        } catch {
            studyNoteError = error.localizedDescription
        }
    }

    private func createHandwrittenStudyNote() {
        let directory = url.deletingLastPathComponent()
        let title = url.deletingPathExtension().lastPathComponent
        let noteURL = directory.appendingPathComponent(title + " - Notes.leafnote")
        Task {
            do {
                if !FileManager.default.fileExists(atPath: noteURL.path) {
                    let pageID = LeafspanInkPageID(rawValue: "page-1")
                    let descriptor = LeafspanInkDocumentDescriptor(
                        canvasMode: .paged,
                        paperPreset: .a4,
                        orientation: .portrait,
                        pages: [
                            LeafspanInkPageDescriptor(
                                id: pageID,
                                coordinateSpace: LeafspanInkCoordinateSpace(
                                    canvasSize: LeafspanInkPaperPreset.a4.canvasSize(orientation: .portrait)
                                )
                            )
                        ],
                        layers: [
                            LeafspanInkLayerDescriptor(
                                id: LeafspanInkLayerID(rawValue: "layer-page-1"),
                                pageID: pageID
                            )
                        ]
                    )
                    let packageStore = LeafspanInkPackageStore(rootURL: noteURL)
                    try await packageStore.saveDocument(descriptor)
                }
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
                let rawMatches = doc.findString(trimmed, withOptions: .caseInsensitive)
                guard !Task.isCancelled else { return [] }
                var collected: [IPadPDFSearchHit] = []
                collected.reserveCapacity(min(rawMatches.count, 100))
                for (idx, sel) in rawMatches.prefix(100).enumerated() {
                    if Task.isCancelled { break }
                    guard let page = sel.pages.first else { continue }
                    let pageIndex = doc.index(for: page)
                    guard pageIndex != NSNotFound else { continue }
                    let lineSel = sel.copy() as? PDFSelection
                    lineSel?.extendForLineBoundaries()
                    let rawText = (lineSel?.string ?? sel.string ?? trimmed)
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    collected.append(IPadPDFSearchHit(
                        id: "\(idx)-\(pageIndex)",
                        pageNumber: pageIndex + 1,
                        excerpt: rawText.isEmpty ? trimmed : rawText,
                        selection: sel
                    ))
                }
                return collected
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
            highlights: pdfHighlights,
            theme: appearance.theme,
            formatCitation: { formattedPDFCitation(excerpt: $0, pageNumber: $1) },
            onSelectHighlight: { item in
                currentPage = item.pageNumber
                selectedAnnotation = IPadSelectedPDFAnnotation(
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
                item.page.removeAnnotation(item.annotation)
                pushPDFUndo(.removed([(item.page, item.annotation)]))
                if selectedAnnotation?.annotation === item.annotation {
                    selectedAnnotation = nil
                }
                pdfHighlights = IPadPDFHighlightItem.extract(from: doc)
                savePDFAnnotations(doc)
                showPDFStatus(String(localized: "Markup removed"))
            },
            onCopyAll: {
                copyAllHighlightsAsMarkdown()
                showsPDFHighlights = false
            }
        )
    }

    private func copyAllHighlightsAsMarkdown() {
        let lines = pdfHighlights.map { item -> String in
            let ref: String
            if let workspaceRoot {
                ref = LeafspanPDFPageReference.markdown(for: url, page: item.pageNumber, root: workspaceRoot) ?? "p.\(item.pageNumber)"
            } else {
                ref = "p.\(item.pageNumber)"
            }
            return "> \(item.excerpt)\n\(ref)"
        }
        let combined = lines.joined(separator: "\n\n")
        if showsStudyNote, let noteURL = studyNoteURL, noteURL.pathExtension.lowercased() != "leafnote" {
            pendingPageReference = combined
            showPDFStatus(String(localized: "Inserted highlights into Study Note"))
        } else {
            platform.copyText(combined)
            showPDFStatus(String(localized: "Copied highlights with page links"))
        }
    }

    private func formattedPDFCitation(excerpt: String?, pageNumber: Int) -> String {
        let ref: String
        if let workspaceRoot {
            ref = LeafspanPDFPageReference.markdown(for: url, page: pageNumber, root: workspaceRoot) ?? "p.\(pageNumber)"
        } else {
            ref = "p.\(pageNumber)"
        }
        let cleaned = excerpt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return cleaned.isEmpty ? ref : "> \(cleaned)\n\(ref)"
    }

    private func sendPDFQuoteToNote(excerpt: String, pageNumber: Int) {
        let ref: String
        if let workspaceRoot {
            ref = LeafspanPDFPageReference.markdown(for: url, page: pageNumber, root: workspaceRoot) ?? "p.\(pageNumber)"
        } else {
            ref = "p.\(pageNumber)"
        }
        let cleaned = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        let block = cleaned.isEmpty ? ref : "> \(cleaned)\n\(ref)"
        if let noteURL = studyNoteURL, noteURL.pathExtension.lowercased() != "leafnote" {
            if !showsStudyNote {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    setStudyNoteVisible(true)
                }
            }
            pendingPageReference = block
            showPDFStatus(String(localized: "Inserted quote into Study Note"))
        } else if studyNoteURL == nil {
            createStudyNote()
            if studyNoteURL != nil {
                pendingPageReference = block
                showPDFStatus(String(localized: "Created Study Note & inserted quote"))
            } else {
                platform.copyText(block)
                showPDFStatus(String(localized: "Copied quote with page link"))
            }
        } else {
            platform.copyText(block)
            showPDFStatus(String(localized: "Copied quote with page link"))
        }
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

    private func savePDFNoteDraft(_ draft: IPadPDFNoteDraft, text: String, in doc: PDFDocument) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = draft.existingAnnotation {
            let oldContents = existing.contents
            let newContents: String? = trimmed.isEmpty ? nil : trimmed
            guard oldContents != newContents else { return }
            existing.contents = newContents
            pushPDFUndo(.contentsChanged(page: draft.page, annotation: existing, oldContents: oldContents, newContents: newContents))
            if selectedAnnotation?.annotation === existing {
                selectedAnnotation = IPadSelectedPDFAnnotation(
                    page: draft.page,
                    annotation: existing,
                    excerpt: selectedAnnotation?.excerpt ?? ""
                )
            }
            pdfHighlights = IPadPDFHighlightItem.extract(from: doc)
            savePDFAnnotations(doc)
            showPDFStatus(String(localized: "Note updated"))
        } else {
            guard !trimmed.isEmpty else { return }
            let mediaBox = draft.page.bounds(for: .cropBox)
            let noteRect = CGRect(x: mediaBox.midX - 14, y: mediaBox.midY - 14, width: 28, height: 28)
            let ann = PDFAnnotation(bounds: noteRect, forType: .text, withProperties: nil)
            ann.color = UIColor.systemYellow
            ann.contents = trimmed
            draft.page.addAnnotation(ann)
            pushPDFUndo(.added([(draft.page, ann)]))
            pdfHighlights = IPadPDFHighlightItem.extract(from: doc)
            savePDFAnnotations(doc)
            showPDFStatus(String(localized: "Note added"))
        }
    }

    private func clearCurrentPageInk(in doc: PDFDocument) {
        let index = min(max(0, currentPage - 1), max(0, doc.pageCount - 1))
        guard let page = doc.page(at: index) else { return }
        let inks = page.annotations.filter { $0.type == "Ink" }
        guard !inks.isEmpty else {
            showPDFStatus(String(localized: "No ink on this page"))
            return
        }
        var removed: [(PDFPage, PDFAnnotation)] = []
        for ann in inks {
            page.removeAnnotation(ann)
            removed.append((page, ann))
        }
        pushPDFUndo(.removed(removed))
        savePDFAnnotations(doc)
        showPDFStatus(String(localized: "Cleared page ink"))
    }

    private func pdfInkToolbar(in doc: PDFDocument) -> some View {
        IPadPDFInkToolbar(
            tool: $pdfInkTool,
            colorIndex: $pdfInkColorIndex,
            widthTier: $pdfInkWidthTier,
            pencilOnly: $pdfInkPencilOnly,
            isPDFPaneActive: isPDFPaneActive,
            canUndo: !pdfUndoStack.isEmpty,
            canRedo: !pdfRedoStack.isEmpty,
            theme: appearance.theme,
            onTogglePencilOnly: {
                pdfInkPencilOnly.toggle()
                showPDFStatus(
                    pdfInkPencilOnly
                        ? String(localized: "Apple Pencil only · Finger scrolls")
                        : String(localized: "Finger drawing enabled")
                )
            },
            onUndo: { undoLastPDFAnnotation(in: doc) },
            onRedo: { redoLastPDFAnnotation(in: doc) },
            onClearPageInk: { clearCurrentPageInk(in: doc) },
            onDone: {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                    isPDFInkMode = false
                }
            }
        )
    }

    private func pdfSelectedAnnotationBar(_ active: IPadSelectedPDFAnnotation, in doc: PDFDocument) -> some View {
        let isInk = active.annotation.type == "Ink"
        let isNote = active.annotation.type == "Text"
        let pageNumber = max(1, doc.index(for: active.page) + 1)
        return IPadPDFSelectedAnnotationBar(
            active: active,
            pageNumber: pageNumber,
            citationText: formattedPDFCitation(excerpt: active.excerpt, pageNumber: pageNumber),
            theme: appearance.theme,
            onChangeColor: { swatchColor in
                let oldColor = active.annotation.color
                let targetColor = (isInk && oldColor.cgColor.alpha < 0.7)
                    ? swatchColor.withAlphaComponent(0.35)
                    : swatchColor
                active.annotation.color = targetColor
                pushPDFUndo(.colorChanged(page: active.page, annotation: active.annotation, oldColor: oldColor, newColor: targetColor))
                pdfHighlights = IPadPDFHighlightItem.extract(from: doc)
                savePDFAnnotations(doc)
                showPDFStatus(String(localized: "Highlight color updated"))
            },
            onChangeWidth: { width in
                let oldW = active.annotation.border?.lineWidth ?? 2.5
                let border = active.annotation.border ?? PDFBorder()
                border.lineWidth = width
                active.annotation.border = border
                pushPDFUndo(.borderWidthChanged(page: active.page, annotation: active.annotation, oldWidth: oldW, newWidth: width))
                savePDFAnnotations(doc)
            },
            onEditNote: {
                editingPDFNoteText = active.annotation.contents ?? ""
                editingPDFNoteTarget = IPadPDFNoteDraft(
                    page: active.page,
                    existingAnnotation: active.annotation,
                    excerpt: isNote ? nil : (active.excerpt.isEmpty ? nil : active.excerpt)
                )
            },
            onQuoteToNote: {
                sendPDFQuoteToNote(excerpt: active.excerpt, pageNumber: pageNumber)
            },
            onCopyExcerpt: {
                platform.copyText(active.excerpt)
                showPDFStatus(String(localized: "Copied highlight"))
            },
            onRemove: {
                active.page.removeAnnotation(active.annotation)
                pushPDFUndo(.removed([(active.page, active.annotation)]))
                withAnimation(.easeInOut(duration: 0.16)) {
                    selectedAnnotation = nil
                }
                pdfHighlights = IPadPDFHighlightItem.extract(from: doc)
                savePDFAnnotations(doc)
                showPDFStatus(String(localized: "Markup removed"))
            },
            onDismiss: {
                withAnimation(.easeInOut(duration: 0.15)) {
                    selectedAnnotation = nil
                }
            }
        )
    }

    private func pushPDFUndo(_ entry: IPadPDFAnnotationUndoEntry) {
        pdfUndoStack.append(entry)
        if pdfUndoStack.count > 40 {
            pdfUndoStack.removeFirst(pdfUndoStack.count - 40)
        }
        pdfRedoStack.removeAll()
    }

    private func applyUndoEntry(_ entry: IPadPDFAnnotationUndoEntry, in doc: PDFDocument) -> IPadPDFAnnotationUndoEntry {
        switch entry {
        case .added(let pairs):
            for (page, ann) in pairs {
                page.removeAnnotation(ann)
                if selectedAnnotation?.annotation === ann {
                    selectedAnnotation = nil
                }
            }
            return .removed(pairs)
        case .removed(let pairs):
            for (page, ann) in pairs {
                page.addAnnotation(ann)
            }
            return .added(pairs)
        case .colorChanged(let page, let ann, let oldColor, let newColor):
            ann.color = oldColor
            return .colorChanged(page: page, annotation: ann, oldColor: newColor, newColor: oldColor)
        case .borderWidthChanged(let page, let ann, let oldWidth, let newWidth):
            let border = ann.border ?? PDFBorder()
            border.lineWidth = oldWidth
            ann.border = border
            return .borderWidthChanged(page: page, annotation: ann, oldWidth: newWidth, newWidth: oldWidth)
        case .contentsChanged(let page, let ann, let oldContents, let newContents):
            ann.contents = oldContents
            return .contentsChanged(page: page, annotation: ann, oldContents: newContents, newContents: oldContents)
        }
    }

    private func undoLastPDFAnnotation(in doc: PDFDocument) {
        guard let last = pdfUndoStack.popLast() else { return }
        let inverse = applyUndoEntry(last, in: doc)
        pdfRedoStack.append(inverse)
        pdfHighlights = IPadPDFHighlightItem.extract(from: doc)
        savePDFAnnotations(doc)
        showPDFStatus(String(localized: "Undone"))
    }

    private func redoLastPDFAnnotation(in doc: PDFDocument) {
        guard let last = pdfRedoStack.popLast() else { return }
        let inverse = applyUndoEntry(last, in: doc)
        pdfUndoStack.append(inverse)
        pdfHighlights = IPadPDFHighlightItem.extract(from: doc)
        savePDFAnnotations(doc)
        showPDFStatus(String(localized: "Redo"))
    }

    private func showPDFStatus(_ message: String) {
        pdfStatusTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            pdfStatusMessage = message
        }
        pdfStatusTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                if pdfStatusMessage == message {
                    pdfStatusMessage = nil
                }
            }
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
        pdfSaveTask?.cancel()
        hasPendingPDFSave = false
        let targetURL = url
        Task.detached(priority: .utility) {
            let ok = await IPadPDFWriteCoordinator.shared.write(doc, to: targetURL)
            if ok {
                IPadPDFDocumentMemoryCache.shared.invalidate(url: targetURL)
                IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
            } else {
                await MainActor.run {
                    self.hasPendingPDFSave = true
                    self.pdfSaveErrorMessage = String(localized: "Could not write PDF annotations to disk.")
                }
            }
        }
    }

    private func savePDFAnnotations(_ doc: PDFDocument) {
        pdfSaveTask?.cancel()
        hasPendingPDFSave = true
        let targetURL = url
        pdfSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            hasPendingPDFSave = false
            let ok = await IPadPDFWriteCoordinator.shared.write(doc, to: targetURL)
            if ok {
                IPadPDFDocumentMemoryCache.shared.invalidate(url: targetURL)
                IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
            } else {
                hasPendingPDFSave = true
                pdfSaveErrorMessage = String(localized: "Could not write PDF annotations to disk.")
            }
        }
    }
}

