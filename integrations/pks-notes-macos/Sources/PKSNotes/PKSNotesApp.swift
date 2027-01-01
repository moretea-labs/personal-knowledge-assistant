import AppKit
import PDFKit
import LeafspanShared
import SwiftUI
import UniformTypeIdentifiers
import MarkdownUI

private struct LeafspanMindMapCommandFocusKey: FocusedValueKey {
    typealias Value = Bool
}

private extension FocusedValues {
    var leafspanMindMapCommandActive: Bool? {
        get { self[LeafspanMindMapCommandFocusKey.self] }
        set { self[LeafspanMindMapCommandFocusKey.self] = newValue }
    }
}

private struct LeafspanPrimaryNoteCommand: View {
    @FocusedValue(\.leafspanMindMapCommandActive) private var mindMapActive
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey) private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue
    let language: AppLanguage
    let canToggleEditPreview: Bool

    var body: some View {
        let routesToMindMap = mindMapActive == true
        let isLivePreview = LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview
        Button(language.text(routesToMindMap ? "Toggle task completion" : "Toggle Edit / Preview")) {
            NotificationCenter.default.post(name: NotesMenuEvent.toggleEdit, object: nil)
        }
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!routesToMindMap && (!canToggleEditPreview || isLivePreview))
    }
}

/// Mind-map history is separate from the native Markdown editor manager.
/// Route Edit commands to the map only while its canvas owns keyboard focus.
private struct LeafspanUndoRedoCommands: Commands {
    @FocusedObject private var focusedUndoTarget: MindMapUndoTarget?
    let language: AppLanguage

    var body: some Commands {
        // Preserve AppKit's responder-chain routing and menu validation for
        // TextEditor, inline titles and search fields. A window's manager is
        // not necessarily the focused editor's manager.
        if let focusedUndoTarget {
            CommandGroup(replacing: .undoRedo) {
                Button(language.text("Undo")) {
                    focusedUndoTarget.undo()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!focusedUndoTarget.canUndo)

                Button(language.text("Redo")) {
                    focusedUndoTarget.redo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!focusedUndoTarget.canRedo)
            }
        }
    }
}

@main
struct PKSNotesApp: App {
    @NSApplicationDelegateAdaptor(PKSNotesAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @StateObject private var model = NotesModel()
    @StateObject private var purchases = ProPurchases()
    @AppStorage(AppAppearance.defaultsKey) private var appearanceID = AppAppearance.system.rawValue
    @AppStorage(AppLanguage.defaultsKey) private var languageID = AppLanguage.system.rawValue
    @AppStorage("LeafspanShowMarkdownToolbar") private var showMarkdownToolbar = true

    private var appearance: AppAppearance { AppAppearance.restored(appearanceID) }
    private var language: AppLanguage { AppLanguage.restored(languageID) }

    private func post(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: nil)
    }

    var body: some Scene {
        WindowGroup(id: LeafspanMainWindowID.main) {
            NotesWindow()
                .environmentObject(model)
                .environmentObject(purchases)
                .environment(\.notesLanguage, language)
                .environment(\.locale, language.locale)
                .task {
                    LeafspanResourceGovernor.shared.start()
                    try? await Task.sleep(for: .seconds(3))
                    guard LeafspanResourceGovernor.shared.currentBudget().allowsBackgroundPrewarm else { return }
                    _ = await EmbeddedPKSLibraryReconciler.shared.reconcileIfNeeded()
                }
                .onAppear {
                    NSApp.appearance = appearance.nsAppearance
                }
                .onChange(of: appearanceID) { _, newValue in
                    let target = AppAppearance.restored(newValue).nsAppearance
                    DispatchQueue.main.async {
                        if NSApp.appearance != target {
                            NSApp.appearance = target
                        }
                    }
                }
                .task { await purchases.start() }
                .onAppear {
                    appDelegate.notesModel = model
                    appDelegate.openMainWindowAction = {
                        openWindow(id: LeafspanMainWindowID.main)
                    }
                }
                .frame(minWidth: 920, minHeight: 620)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1220, height: 780)

        Settings {
            PKSNotesSettingsView()
                .environmentObject(purchases)
                .environment(\.notesLanguage, language)
                .environment(\.locale, language.locale)
        }

        MenuBarExtra(language.text("Leafspan Quick Capture"), systemImage: "square.and.pencil") {
            VoiceMenuBarExtraContent(language: language)
        }
        .commands {
            LeafspanUndoRedoCommands(language: language)
            WorkspaceFileUndoCommands(undoManager: model.fileOperationUndo, model: model, language: language)

            // Notes, folders and workspace selection are native File-menu operations.
            CommandGroup(replacing: .newItem) {
                Button(language.text("New Note")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.newNote, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)
                Button(language.text("New Folder…")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.newFolder, object: nil)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                Divider()
                Button(language.text("New Mind Map")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.newMindMap, object: nil)
                }
                .keyboardShortcut("n", modifiers: [.command, .option])
                Button(language.text("New Whiteboard")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.newWhiteboard, object: nil)
                }
                .keyboardShortcut("w", modifiers: [.command, .option])
                Button(language.localized(en: "Voice Dictation & Capture", zh: "语音听写 / 闪记", ja: "音声入力・クイックメモ")) { NotificationCenter.default.post(name: NotesMenuEvent.voiceQuickCapture, object: nil) }.keyboardShortcut("v", modifiers: [.command, .option])
                Menu(language.text("Import Mind Map")) {
                    Button(language.text("Import XMind File…")) {
                        NotificationCenter.default.post(name: NotesMenuEvent.importXMind, object: nil)
                    }
                    Button(language.text("Import MindNode Package…")) {
                        NotificationCenter.default.post(name: NotesMenuEvent.importMindNode, object: nil)
                    }
                    Button(language.text("Import OPML from MindNode…")) {
                        NotificationCenter.default.post(name: NotesMenuEvent.importOPML, object: nil)
                    }
                }
            }
            // The selected workspace is the document boundary; Cmd+O adds a workspace.
            CommandGroup(after: .newItem) {
                Divider()
                Button(language.text("Add Workspace…")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.openWorkspace, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
                Button(language.localized(en: "Recently Deleted…", zh: "最近删除…", ja: "最近削除した項目…")) { NotificationCenter.default.post(name: NotesMenuEvent.showRecentlyDeleted, object: nil) }.disabled(model.root == nil)
            }
            CommandGroup(replacing: .help) {
                Button(language.text("Help & Shortcuts")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.showHelpCenter, object: nil)
                }
                .keyboardShortcut("/", modifiers: .command)
                Divider()
                Button(language.text("Create Starter Guide")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.createStarterGuide, object: nil)
                }
            }
            CommandGroup(replacing: .saveItem) {
                Button(
                    (model.activePaneIsSecondary && model.secondaryPaneHasMarkdown)
                        ? language.text("Save Markdown")
                        : language.text(model.isAnonymousDraft ? "Save As…" : "Save Markdown")
                ) {
                    NotificationCenter.default.post(name: NotesMenuEvent.saveDocument, object: nil)
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(
                    !(
                        (model.activePaneIsSecondary && model.secondaryPaneHasMarkdown)
                        || (model.hasActiveMarkdownDocument && model.externalBody == nil)
                    )
                )
                Divider()
                let canExportMarkdown = (model.activePaneIsSecondary && model.secondaryPaneHasMarkdown)
                    || model.hasActiveMarkdownDocument
                let canExportPDF = model.previewPDF != nil || (model.activePaneIsSecondary && model.secondaryPaneHasPDF)
                Button(MarkdownExportCopy.exportCenterMenuTitle(language)) {
                    NotificationCenter.default.post(name: NotesMenuEvent.showMarkdownExportCenter, object: nil)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!(canExportMarkdown || canExportPDF))
                Button(language.text("Export as PDF…")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.exportMarkdownPDF, object: nil)
                }
                .disabled(!canExportMarkdown)
                Button(language.text("Export as HTML…")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.exportMarkdownHTML, object: nil)
                }
                .disabled(!canExportMarkdown)
                Button(MarkdownExportCopy.exportPNGMenuTitle(language)) {
                    NotificationCenter.default.post(name: NotesMenuEvent.exportMarkdownPNG, object: nil)
                }
                .disabled(!canExportMarkdown)
                Button(language.text("Print…")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.printMarkdown, object: nil)
                }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(!(canExportMarkdown || canExportPDF))
            }
            // PKS Notes edits plain Markdown. Remove AppKit rich-text formatting
            // equivalents (notably Cmd+B/Cmd+I) so one shortcut has one authority.
            CommandGroup(replacing: .textFormatting) {}

            // This is an app-wide presentation preference, so keep it in the
            // native View menu instead of the active document's More Actions.
            CommandGroup(after: .toolbar) {
                Toggle(language.text("Markdown Toolbar"), isOn: $showMarkdownToolbar)
            }

            CommandGroup(replacing: .pasteboard) {
                Button(language.text("Cut")) { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                    .keyboardShortcut("x", modifiers: .command)
                Button(language.text("Copy")) { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                    .keyboardShortcut("c", modifiers: .command)
                Button(language.text("Paste")) {
                    MarkdownPasteboardHelper.performMenuPaste()
                }
                .keyboardShortcut("v", modifiers: .command)
                Button(MarkdownPasteboardHelper.pasteAsPlainTextTitle(language: language)) {
                    MarkdownPasteboardHelper.performPlainTextMenuPaste()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])
                // Replacing the pasteboard group also removes the system Select All item.
                // Route to the first responder so search, Quick Open, rename and editor
                // text inputs retain native selection behavior (without changing focus).
                Button(language.text("Select All")) {
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("a", modifiers: .command)
            }
            CommandMenu("Markdown") {
                Group {
                    Button(language.text("Bold")) {
                        if !MarkdownNativeCommand.perform("bold") {
                            NotificationCenter.default.post(name: .pksMindMapBold, object: nil)
                        }
                    }
                    .keyboardShortcut("b", modifiers: .command)
                    Button(language.text("Italic")) {
                        if !MarkdownNativeCommand.perform("italic") {
                            NotificationCenter.default.post(name: .pksMindMapItalic, object: nil)
                        }
                    }
                    .keyboardShortcut("i", modifiers: .command)
                    Button(language.text("Inline Code")) { MarkdownNativeCommand.perform("code") }
                        .keyboardShortcut("e", modifiers: .command)
                    Button(language.text("Code Block")) { MarkdownNativeCommand.perform("codeBlock") }
                    Button(language.text("Link")) { MarkdownNativeCommand.perform("link") }
                        .keyboardShortcut("k", modifiers: .command)
                    Button(language.text("Insert PDF Citation at Cursor")) {
                        NotificationCenter.default.post(name: NotesMenuEvent.insertPDFCitationAtCursor, object: nil)
                    }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(model.previewPDF == nil || model.selected == nil || model.externalBody != nil)
                    Divider()
                    Button(language.text("Heading 1")) { MarkdownNativeCommand.perform("h1") }
                        .keyboardShortcut("1", modifiers: [.command, .shift])
                    Button(language.text("Heading 2")) { MarkdownNativeCommand.perform("h2") }
                        .keyboardShortcut("2", modifiers: [.command, .shift])
                    Button(language.text("Heading 3")) { MarkdownNativeCommand.perform("h3") }
                        .keyboardShortcut("3", modifiers: [.command, .shift])
                    Divider()
                    Button(language.text("Bullet List")) { MarkdownNativeCommand.perform("bullet") }
                        .keyboardShortcut("8", modifiers: [.command, .shift])
                    Button(language.text("Numbered List")) { MarkdownNativeCommand.perform("ordered") }
                        .keyboardShortcut("7", modifiers: [.command, .shift])
                    Button(language.text("Task")) { MarkdownNativeCommand.perform("task") }
                        .keyboardShortcut("9", modifiers: [.command, .shift])
                    Button(language.text("Quote")) { MarkdownNativeCommand.perform("quote") }
                    Button(language.text("Insert Table")) { MarkdownNativeCommand.perform("table") }
                }
                .disabled(
                    !(
                        (model.activePaneIsSecondary && model.secondaryPaneHasMarkdown)
                        || (model.hasActiveMarkdownDocument
                            && model.externalBody == nil
                            && model.previewImage == nil
                            && !model.isTransientExternalDocument)
                    )
                )
            }
            CommandMenu("Navigate") {
                Button(language.text("Command Palette…")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.commandPalette, object: nil)
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                Divider()
                Button(language.text("Quick Open…")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.quickOpen, object: nil)
                }
                .keyboardShortcut("p", modifiers: .command)
                Button(language.text("Global Search…")) {
                    GlobalSearchController.shared.present()
                }
                Divider()
                Button(language.text("Reveal Current File")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.revealCurrentFile, object: nil)
                }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(0xF704)!)), modifiers: .option)
                .disabled(
                    model.isTransientExternalDocument
                        || (model.selected == nil
                            && model.previewPDF == nil
                            && model.previewImage == nil
                            && model.previewSource?.localFileURL == nil)
                )
                Button(language.text("Copy File Name")) {
                    post(NotesMenuEvent.copyFileName)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(model.transientExternalURL == nil
                          && model.selected == nil && model.previewPDF == nil
                          && model.previewImage == nil
                          && model.previewSource?.localFileURL == nil)
                Button(language.text("Copy Absolute Path")) {
                    post(NotesMenuEvent.copyAbsolutePath)
                }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(model.transientExternalURL == nil
                          && model.selected == nil && model.previewPDF == nil
                          && model.previewImage == nil
                          && model.previewSource?.localFileURL == nil)
                Divider()
                Button(language.text("Rename Note")) {
                    post(NotesMenuEvent.renameNote)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.externalBody != nil || (model.selected == nil && !model.isAnonymousDraft))
                LeafspanPrimaryNoteCommand(
                    language: language,
                    canToggleEditPreview: model.hasActiveMarkdownDocument
                        && model.externalBody == nil
                        && model.previewPDF == nil
                        && model.previewImage == nil
                        && !model.isTransientExternalDocument
                )
                Button(language.text("Mind Map")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.toggleMindMap, object: nil)
                }
                .keyboardShortcut("m", modifiers: [.command, .option])
                .disabled(
                    !model.hasActiveMarkdownDocument
                        || model.externalBody != nil
                        || model.previewImage != nil
                        || model.isTransientExternalDocument
                )
                Divider()
                Button(language.text("Switch Active Pane")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.switchActivePane, object: nil)
                }
                .keyboardShortcut(.tab, modifiers: [.command, .option])
                .disabled(!model.hasSecondaryPane)
                Divider()
                Button(language.text("Find in Current File")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.findCurrentFile, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(
                    !(
                        (model.activePaneIsSecondary && (model.secondaryPaneHasMarkdown || model.secondaryPaneHasPDF))
                        || model.previewPDF != nil
                        || model.transientExternalURL?.pathExtension.lowercased() == "pdf"
                        || (model.hasActiveMarkdownDocument
                            && model.externalBody == nil
                            && !model.isTransientExternalDocument)
                    )
                )
                Button(language.text("Search Workspace")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.search, object: nil)
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            }
        }
    }
}

private struct SearchStateInvalidationHost<Content: View>: View {
    @ObservedObject var state: WorkspaceSearchPresentationState
    private let content: () -> Content

    init(
        state: WorkspaceSearchPresentationState,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.state = state
        self.content = content
    }

    var body: some View {
        content()
    }
}

private struct DocumentContentInvalidationHost<Content: View>: View {
    @ObservedObject var state: WorkspaceDocumentContentState
    private let content: () -> Content

    init(
        state: WorkspaceDocumentContentState,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.state = state
        self.content = content
    }

    var body: some View {
        content()
    }
}

struct RelationshipStateInvalidationHost<Content: View>: View {
    @ObservedObject var state: WorkspaceRelationshipPresentationState
    private let content: () -> Content

    init(
        state: WorkspaceRelationshipPresentationState,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.state = state
        self.content = content
    }

    var body: some View {
        content()
    }
}

enum NotesWindowFocusHelper {
    /// Resigns an active AppKit field editor (e.g. sidebar search or document
    /// title TextField) synchronously while leaving regular editor NSTextViews
    /// untouched.
    @MainActor
    @discardableResult
    static func resignActiveFieldEditor(in window: NSWindow?) -> Bool {
        guard let window,
              let fieldEditor = window.firstResponder as? NSTextView,
              fieldEditor.isFieldEditor else {
            return false
        }
        return window.makeFirstResponder(nil)
    }
}

struct NotesWindow: View {
    @EnvironmentObject private var model: NotesModel
    @EnvironmentObject private var purchases: ProPurchases
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openSettings) private var openSettings
    @Environment(\.controlActiveState) private var controlActiveState
    @State private var mode: ReadingMode = DocumentReadingModeStore.defaultMode()
    @State private var workbenchState = DualPaneWorkbenchState()
    @State private var secondaryPane: SecondaryPaneContent?
    @State private var activePane: WorkbenchSlot = .primary
    @State private var isPrimaryPaneHovered = false
    @State private var inspectorPinnedPane: WorkbenchSlot? = nil
    @State private var secondaryOutlineHeadings: [MarkdownOutlineHeading] = []
    @State private var secondaryOutgoingLinkPresentations: [RelationshipLinkPresentation] = []
    @State private var secondaryJumpRequest: SecondaryNoteJumpRequest? = nil
    @State private var secondaryFindRequestSequence: UInt64 = 0
    @StateObject private var secondaryPDFReaderController = PDFReaderController()
    @State private var secondaryPDFNavigation: (url: URL, page: Int?, anchor: PDFSourceAnchor?, sequence: Int)?
    @State private var secondaryPDFNavigationSequence = 0
    @State private var secondaryLeafnoteInsertion: (url: URL, text: String, sequence: Int)?
    @State private var secondaryLeafnoteInsertionSequence = 0
    @State private var multiSelectedSidebarURLs: [URL] = []
    @State private var isPrimaryDropTargeted = false

    private var secondarySession: DocumentSession? {
        secondaryPane?.markdownSession
    }
    @StateObject private var editorPositionTracker = MarkdownEditorPositionTracker()
    @StateObject private var mindMapUndoTarget = MindMapUndoTarget()
    @StateObject private var studyMindMapUndoTarget = MindMapUndoTarget()
    @State private var mindMapUndoManager = UndoManager()
    @State private var splitScrollSynchronizer = SplitScrollSynchronizer()
    @State private var showingMindMap = false
    @State private var showingMindMapSourcePane = false
    @State private var mindMapSelectionLine: Int?
    @State private var pendingMindMapSelectionUTF16Offset: Int?
    @State private var pendingMarkdownReveal: MarkdownEditorRevealRequest?
    @State private var modeBeforeMindMap: ReadingMode = DocumentReadingModeStore.defaultMode()
    @AppStorage("PKSNotesReadingTheme") private var themeID = NotesTheme.leafspan.rawValue
    @AppStorage(CommunityThemeStore.revisionDefaultsKey) private var communityThemeRevision = 0
    @AppStorage("PKSNotesFontAdjustment") private var fontAdjustment = 0.0
    @AppStorage("PKSNotesLineAdjustment") private var lineAdjustment = 0.0
    @AppStorage("PKSNotesWidthAdjustment") private var widthAdjustment = 0.0
    @State private var previewCache: MarkdownPreviewSnapshot?
    @State private var expandedRichBlock: LeafspanExpandedRichBlock?
    @State private var outlineHeadings: [MarkdownOutlineHeading] = []
    @State private var outlineSemanticKey: MarkdownSemanticSnapshot.Key?
    @State private var outgoingLinkPresentations: [RelationshipLinkPresentation] = []
    @State private var visibleTreeRows: [NoteTreePresentation.Row] = []
    @State private var visibleTreeRevision: UInt64 = 0
    @State private var quickOpenEntries: [NoteTreePresentation.QuickOpenEntry] = []
    @State private var quickOpenMatches: [NoteItem] = []
    @State private var showingQuickOpen = false
    @State private var quickOpenTargetPane: WorkbenchSlot? = nil
    @State private var showingCommandPalette = false
    @State private var showingHelpCenter = false
    @State private var showingVersionHistory = false
    @State private var showingRecentlyDeleted = false
    @State private var showingMarkdownExportCenter = false
    @State private var showingPDFMindMapProjection = false
    @State private var pendingPDFMindMapTarget: URL? = nil
    @State private var showingBacklinks = false
    @State private var showingOutline = false
    @State private var liveEditorJumpRequest: LiveMarkdownJumpRequest? = nil
    @State private var liveEditorFindSequence: UInt64 = 0
    @AppStorage("LeafspanAuxiliaryListPresentation") private var auxiliaryListPresentation = "pane"
    @AppStorage("LeafspanShowMarkdownToolbar") private var showMarkdownToolbar = true
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey) private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue

    private var isLivePreviewEngine: Bool {
        LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview
    }
    @State private var showingProUpsell = false
    @State private var proUpsellFeature: LeafspanProFeature?
    @State private var quickOpenQuery = ""
    @State private var quickOpenIndex = 0
    @State private var quickOpenFallbackRescanRequested = false
    @State private var pdfCaptureRequest: PDFCaptureRequest?
    @State private var pdfCaptureCommentary = ""
    @State private var pdfCaptureNewNoteTitle = ""
    @State private var pdfCaptureCreatesNewNote = false
    @State private var studyNoteDropTargeted = false
    @State private var pdfCaptureTask: Task<Void, Never>?
    @State private var pdfOverlaySyncTask: Task<Void, Never>?
    @State private var secondaryPDFOverlaySyncTask: Task<Void, Never>?
    @State private var mindMapImportTask: Task<Void, Never>?
    @State private var loadedPDFDocument: PDFDocument?
    @State private var loadedPDFLoadFailure: PDFDocumentLoadFailure?
    @State private var loadedPDFURL: URL?
    @State private var loadedPDFIsDownloading = false
    @State private var searchRequestedPDFURL: URL?
    @State private var searchRequestedPDFPage: Int?
    @State private var searchRequestedPDFSequence: UInt64 = 0
    @State private var searchPDFPageLookupTask: Task<Void, Never>?
    @State private var compactStudyShowsStudyPane = false
    @StateObject private var pdfReaderController = PDFReaderController()
    @StateObject private var pdfAnnotationStore = PDFAnnotationStore()
    @StateObject private var mindMapPresentationStore = MindMapPresentationStore()
    @State private var showingPDFAnnotations = false
    @StateObject private var pdfStudyState = MacPDFStudyReviewState()
    @AppStorage("leafspan.pdfStudySplitRatio") private var pdfStudySplitRatio: Double = 0.55
    @AppStorage("leafspan.markdownSplitRatio") private var markdownSplitRatio: Double = 0.50
    @AppStorage("leafspan.dualMarkdownSplitRatio") private var dualMarkdownSplitRatio: Double = 0.50
    @AppStorage("leafspan.mindMapSourceSplitRatio") private var mindMapSourceSplitRatio: Double = 0.56
    @State private var mindMapLinkNodeID: Int?
    @State private var linkRepairRequest: (source: URL, target: String, revision: UInt64)?
    @State private var mindMapLinkSectionMode = false
    @State private var mindMapSectionTarget: URL?
    @State private var mindMapSectionHeadings: [MarkdownOutlineHeading] = []
    @State private var loadingMindMapSectionHeadings = false
    @State private var documentFileDropTargeted = false

    private var localQuickOpenPriorityURLs: [URL] {
        var urls: [URL] = []
        if let selected = model.selected { urls.append(selected) }
        urls.append(contentsOf: model.recentNotes)
        urls.append(contentsOf: model.favoriteNotes.prefix(32))
        return urls
    }

    private func localQuickOpenEntries(_ files: [NoteItem]) -> [NoteTreePresentation.QuickOpenEntry] {
        NoteTreePresentation.quickOpenEntries(
            files,
            prioritizedFiles: localQuickOpenPriorityURLs
        )
    }

    private var pdfCapturePreviewText: String? {
        guard let text = pdfCaptureRequest?.selectedText?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    private var theme: NotesTheme {
        _ = communityThemeRevision
        return NotesTheme.restored(themeID)
    }

    private var primaryDraftBinding: Binding<String> {
        Binding(
            get: { model.draft },
            set: { model.draft = $0 }
        )
    }

    private var mindMapToggleBinding: Binding<Bool> {
        Binding(
            get: { showingMindMap },
            set: { requested in
                guard requested else {
                    setMindMapVisible(false)
                    return
                }
                if ProAccess.allows(.mindMap, unlocked: purchases.unlocked) {
                    setMindMapVisible(true)
                } else {
                    presentProPaywall(.mindMap)
                }
            }
        )
    }
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    private enum SidebarCategoryFilter: String, CaseIterable, Identifiable {
        case all
        case markdown
        case pdf
        case leafnote
        case image
        case mindMap

        var id: String { rawValue }

        func label(_ language: AppLanguage) -> String {
            switch self {
            case .all: language.text("All")
            case .markdown: language.text("Notes")
            case .pdf: "PDF"
            case .leafnote: language.text("Handwritten")
            case .image: language.text("Images")
            case .mindMap: language.text("Mind Maps")
            }
        }

        func matches(_ item: NoteItem) -> Bool {
            guard !item.isFolder else { return false }
            switch self {
            case .all: return true
            case .markdown: return item.isMarkdown
            case .pdf: return item.isPDF
            case .leafnote: return item.isLeafnote
            case .image: return item.isImage
            case .mindMap: return item.isMindMapPackage
            }
        }
    }
    @State private var sidebarTab: SidebarTab = .notes
    @AppStorage("pks.sidebar.draftsExpanded") private var draftsExpanded = false
    @State private var showCategoryFilters = false
    @State private var sidebarCategoryFilter: SidebarCategoryFilter = .all
    @State private var sidebarCategoryVisibleLimit = 60
    @State private var pendingEditorFocus: URL?
    @State private var pendingBacklinkNote: URL?
    @State private var pendingBacklinkLine: Int?
    @State private var pendingBacklinkStamp: WorkspaceFileStamp?
    @State private var pendingMindMapOpen: URL?
    @State private var activeAnonymousMindMapID: UUID?
    @State private var renameCandidate: URL?
    @State private var renameValue = ""
    @State private var showingRename = false
    @State private var newFolderParent: URL?
    @State private var newFolderValue = ""
    @State private var showingNewFolder = false
    @State private var showingVaultManager = false
    @State private var showingWorkspaceSwitcher = false
    @State private var draftToDiscard: UUID?
    @State private var documentTitleDraftID: UUID?
    @State private var documentTitleDraft = ""
    @State private var editingDocumentTitle = false
    @State private var copiedDocumentTitle = false
    @State private var copiedDocumentPath = false
    @State private var cancellingDocumentTitleEdit = false
    @State private var isCompactToolbarTitle = false
    @State private var toolbarTitleMaxWidth: CGFloat = 220
    @State private var folderTrashCandidate: URL?
    @State private var confirmingFolderTrash = false
    @State private var expandedFolderPaths: Set<String> = []
    @State private var treeCursorPath: String?
    @StateObject private var treeScrollTracking = TreeScrollTracking()
    @State private var pendingTreeScrollRestorePath: String?
    @State private var fileDropTargetPath: String?
    @State private var keyboardSearchResultID: String?
    @State private var treeRevealRequest: String?
    @FocusState private var searchFieldFocused: Bool
    @FocusState private var treeFocused: Bool
    @FocusState private var quickOpenFocused: Bool
    @FocusState private var pdfCaptureCommentaryFocused: Bool
    @FocusState private var editorFocused: Bool
    @FocusState private var documentTitleFocused: Bool

    private var workspaceCommands: some View {
        workspaceLayout
        .background {
            WorkspaceChromeBackground(theme: theme).ignoresSafeArea()
        }
        .background(WindowCloseGuard(
            model: model,
            secondarySession: secondarySession,
            chromeColor: NSColor(theme.chromeToolbarSurface(for: colorScheme)),
            representedURL: activeDocumentFileURL,
            isDocumentEdited: DualPaneCloseGuard.isWindowDocumentEdited(
                primaryDirty: model.isDirty,
                secondarySession: secondarySession
            ),
            onSwipeBack: {
                guard activePane == .primary, !showingMindMap, model.previewLeafnote == nil, !editorFocused else { return }
                model.navigateBack()
            },
            onSwipeForward: {
                guard activePane == .primary, !showingMindMap, model.previewLeafnote == nil, !editorFocused else { return }
                model.navigateForward()
            }
        ).frame(width: 0, height: 0))
        .userActivity("com.greyson.leafspan.viewDocument", element: activeDocumentFileURL) { url, activity in
            activity.title = url.deletingPathExtension().lastPathComponent
            activity.isEligibleForHandoff = true
            activity.userInfo = [
                "fileName": url.lastPathComponent,
                "path": url.standardizedFileURL.path
            ]
        }
        .focusedSceneValue(\.leafspanMindMapCommandActive, showingMindMap)
        .toolbarBackground(.hidden, for: .windowToolbar)
        .toolbar { workspaceToolbar }
        .sheet(isPresented: $showingProUpsell, onDismiss: { proUpsellFeature = nil }) {
            ProSettingsView(highlightedFeature: proUpsellFeature)
                .environmentObject(purchases)
        }
        .onChange(of: purchases.unlocked) { _, unlocked in
            if !unlocked {
                showingMindMap = false
                showingBacklinks = false
            }
        }
        .onChange(of: documentTitleFocused) { _, focused in
            guard !focused else { return }
            if cancellingDocumentTitleEdit {
                cancellingDocumentTitleEdit = false
            } else {
                commitDocumentTitleEditing()
            }
        }
        .onChange(of: showingMindMap) { _, visible in
            if !visible { showingMindMapSourcePane = false }
            syncSplitScrollEnabled()
        }
        .onChange(of: mode) { _, _ in
            syncSplitScrollEnabled()
        }
        .onChange(of: model.previewPDF) { _, _ in
            syncSplitScrollEnabled()
        }
        .onChange(of: model.root) { _, _ in
            multiSelectedSidebarURLs.removeAll()
            if let session = secondarySession, session.isDirty { _ = DocumentSessionPersistence.flushSync(session) }
            closeSecondaryNote()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.commandPalette)) { _ in
            guard controlActiveState == .key else { return }
            showingCommandPalette = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.voiceQuickCapture)) { _ in
            VoiceQuickCapturePanelPresenter.toggle(model: model, language: language, theme: theme, initialMode: .voice)
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.textQuickCapture)) { _ in
            VoiceQuickCapturePanelPresenter.toggle(model: model, language: language, theme: theme, initialMode: .text)
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.clipboardQuickCapture)) { _ in
            VoiceQuickCapturePanelPresenter.saveClipboardShortNote(model: model, language: language)
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.quickOpen)) { _ in
            guard controlActiveState == .key else { return }
            openQuickPicker()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.newNote)) { _ in
            guard controlActiveState == .key else { return }
            beginNewNote()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.newFolder)) { _ in
            guard controlActiveState == .key else { return }
            beginNewFolderInPreferredLocation()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.newMindMap)) { _ in
            guard controlActiveState == .key else { return }
            beginNewMindMap()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.newWhiteboard)) { _ in
            guard controlActiveState == .key else { return }
            beginNewWhiteboard()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.showHelpCenter)) { _ in
            guard controlActiveState == .key else { return }
            showingHelpCenter = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.createStarterGuide)) { _ in
            guard controlActiveState == .key else { return }
            createStarterGuideInWorkspace()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.importXMind)) { _ in
            guard controlActiveState == .key else { return }
            importXMindIntoWorkspace()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.importMindNode)) { _ in
            guard controlActiveState == .key else { return }
            importMindNodeIntoWorkspace()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.importOPML)) { _ in
            guard controlActiveState == .key else { return }
            importOPMLIntoWorkspace()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.openWorkspace)) { _ in
            guard controlActiveState == .key else { return }
            model.chooseWorkspace()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.renameNote)) { _ in
            guard controlActiveState == .key else { return }
            if secondaryPane != nil && activePane == .secondary {
                if let url = secondaryPane?.fileURL,
                   let root = model.root,
                   WorkspaceFiles.contains(url, in: root) {
                    beginRename(url)
                }
                return
            }
            guard model.externalBody == nil else { return }
            if model.isAnonymousDraft {
                beginDocumentTitleEditing()
            } else if let selected = model.selected {
                beginRename(selected)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.copyFileName)) { _ in
            guard controlActiveState == .key else { return }
            copyCurrentFileName()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.copyAbsolutePath)) { _ in
            guard controlActiveState == .key else { return }
            copyCurrentAbsolutePath()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.revealCurrentFile)) { notification in
            guard controlActiveState == .key else { return }
            revealCurrentFile(notification.object as? URL)
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.findCurrentFile)) { _ in
            guard controlActiveState == .key else { return }
            findInCurrentFile()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.search)) { _ in
            guard controlActiveState == .key else { return }
            focusKnowledgeSearch()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.toggleEdit)) { _ in
            guard controlActiveState == .key else { return }
            if secondaryPane != nil && activePane == .secondary, let session = secondarySession {
                if session.readingMode == .edit {
                    Task { @MainActor in
                        if session.isDirty {
                            guard case .saved = await DocumentSessionPersistence.flush(session) else { return }
                        }
                        session.readingMode = .read
                    }
                } else {
                    session.readingMode = .edit
                }
            } else if showingMindMap {
                setMindMapVisible(false)
                setReadingMode(.edit)
            } else {
                toggleEditPreview()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.toggleMindMap)) { _ in
            guard controlActiveState == .key else { return }
            mindMapToggleBinding.wrappedValue.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.paste)) { _ in
            guard controlActiveState == .key else { return }
            handlePaste()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.insertPDFCitationAtCursor)) { _ in
            guard controlActiveState == .key else { return }
            insertPDFCitationAtCursor()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.saveDocument)) { _ in
            guard controlActiveState == .key else { return }
            Task { @MainActor in
                if secondaryPane != nil && activePane == .secondary, let session = secondarySession {
                    _ = await DocumentSessionPersistence.flush(session)
                } else if model.hasActiveMarkdownDocument && model.externalBody == nil {
                    _ = await model.saveAsync()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.switchActivePane)) { _ in
            guard controlActiveState == .key, secondaryPane != nil else { return }
            activePane = (activePane == .primary) ? .secondary : .primary
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.showMarkdownExportCenter)) { _ in
            guard controlActiveState == .key else { return }
            if activeMarkdownExportPayload() != nil { showingMarkdownExportCenter = true }
            else if model.previewPDF != nil || (activePane == .secondary && model.secondaryPaneHasPDF) { NotificationCenter.default.post(name: NotesMenuEvent.showPDFExportCenter, object: nil) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.exportMarkdownHTML)) { _ in
            guard controlActiveState == .key else { return }
            exportActiveMarkdown(action: .html(isDark: colorScheme == .dark))
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.exportMarkdownPDF)) { _ in
            guard controlActiveState == .key else { return }
            exportActiveMarkdown(action: .pdf(isDark: false))
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.exportMarkdownPNG)) { _ in
            guard controlActiveState == .key else { return }
            exportActiveMarkdown(action: .png(isDark: colorScheme == .dark))
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.printMarkdown)) { _ in
            guard controlActiveState == .key else { return }
            if activeMarkdownExportPayload() != nil { exportActiveMarkdown(action: .print(isDark: false)) }
            else if model.previewPDF != nil || (activePane == .secondary && model.secondaryPaneHasPDF) { NotificationCenter.default.post(name: NotesMenuEvent.printPDF, object: nil) }
        }
        .onChange(of: activePane) { _, _ in
            if showingMarkdownExportCenter { showingMarkdownExportCenter = false }
            syncDualPaneCommandState()
        }
        .onChange(of: secondaryPane?.fileURL?.standardizedFileURL.path) { _, _ in
            if showingMarkdownExportCenter { showingMarkdownExportCenter = false }
            syncDualPaneCommandState()
        }
        .onChange(of: secondaryPane == nil) { _, _ in
            if showingMarkdownExportCenter { showingMarkdownExportCenter = false }
            syncDualPaneCommandState()
        }
        .onAppear {
            syncDualPaneCommandState()
        }
    }

    private func syncDualPaneCommandState() {
        let hasSecondary = secondaryPane != nil
        let isSecondary = hasSecondary && activePane == .secondary
        let secMarkdown = secondaryPane?.markdownSession != nil
        let secPDF: Bool
        if case .pdf = secondaryPane {
            secPDF = true
        } else {
            secPDF = false
        }
        if model.hasSecondaryPane != hasSecondary { model.hasSecondaryPane = hasSecondary }
        if model.activePaneIsSecondary != isSecondary { model.activePaneIsSecondary = isSecondary }
        if model.secondaryPaneHasMarkdown != secMarkdown { model.secondaryPaneHasMarkdown = secMarkdown }
        if model.secondaryPaneHasPDF != secPDF { model.secondaryPaneHasPDF = secPDF }
    }

    private var workspaceDerivedContent: some View {
        workspaceCommands
        .task(id: "\(activePDFFileURL?.standardizedFileURL.path ?? "")#\(model.previewPDFReloadSequence)") {
            guard let requestedURL = activePDFFileURL?.standardizedFileURL else {
                loadedPDFDocument = nil
                loadedPDFLoadFailure = nil
                loadedPDFURL = nil
                loadedPDFIsDownloading = false
                return
            }
            let generation = model.previewPDFReloadSequence
            loadedPDFDocument = nil
            loadedPDFLoadFailure = nil
            loadedPDFURL = nil
            loadedPDFIsDownloading = WorkspaceFiles.isDataless(requestedURL) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: requestedURL)
            let result = await PDFDocumentLoading.load(requestedURL)
            guard !Task.isCancelled,
                  activePDFFileURL?.standardizedFileURL == requestedURL,
                  model.previewPDFReloadSequence == generation else { return }
            loadedPDFIsDownloading = false
            switch result {
            case .success(let document):
                loadedPDFDocument = document
            case .failure(let failure):
                loadedPDFLoadFailure = failure
            }
            loadedPDFURL = requestedURL
        }

    }

    private var workspaceDocumentEvents: some View {
        workspaceDerivedContent
        .onReceive(model.$files) { files in
            visibleTreeRows = NoteTreePresentation.visibleRows(files, expandedPaths: expandedFolderPaths)
            visibleTreeRevision &+= 1
            if showingQuickOpen, !model.globalFileIndexReady {
                // Folding/sorting the local tree is useful only while Quick Open is
                // visible. Directory expansion and file mutations should not pay this
                // derived-work cost in the background.
                quickOpenEntries = localQuickOpenEntries(files)
                rebuildQuickOpenMatches(preserveSelection: quickOpenIndex > 0)
            }
        }
        .onChange(of: model.globalFileIndexRevision) { _, _ in
            guard showingBacklinks, model.globalFileIndexReady else { return }
            refreshInspectedRelationships()
        }
        .onReceive(model.$globalQuickOpenEntries) { entries in
            guard showingQuickOpen else { return }
            if model.globalFileIndexReady {
                quickOpenEntries = entries
            } else {
                // A local filesystem mutation invalidates only the full-vault
                // projection. Keep an open picker useful immediately from the loaded tree.
                quickOpenEntries = localQuickOpenEntries(model.files)
            }
            rebuildQuickOpenMatches(preserveSelection: quickOpenIndex > 0)
        }
        .onChange(of: quickOpenQuery) { _, _ in
            guard showingQuickOpen else { return }
            // A new query is a new result set: start from its best match instead
            // of preserving a lower selection from the previous query.
            rebuildQuickOpenMatches(preserveSelection: false)
            requestGlobalQuickOpenIndexIfNeeded()
        }
        .onChange(of: model.indexingFiles) { _, indexing in
            if !indexing { requestGlobalQuickOpenIndexIfNeeded() }
        }
        .onAppear {
            model.registerActiveWorkspaceIfNeeded()
            if model.hasActiveMarkdownDocument {
                mode = DocumentReadingModeStore.effectiveMode(for: model.documentIdentity)
                if mode != .read {
                    scheduleEditorPositionTracking(expectedIdentity: model.documentIdentity)
                }
            }
            guard let root = model.root else { return }
            let expanded = NoteNavigationStore.expandedFolders(in: root)
            expandedFolderPaths = expanded
            pendingTreeScrollRestorePath = NoteNavigationStore.treeScrollAnchor(in: root)?.path
            if let anchor = pendingTreeScrollRestorePath,
               visibleTreeRows.contains(where: { $0.id == anchor }) {
                treeScrollTracking.restore(anchor)
                pendingTreeScrollRestorePath = nil
            }
            if !expanded.isEmpty { model.loadExpandedFolders(expanded) }
        }
        .onDisappear {
            editorPositionTracker.detach()
            splitScrollSynchronizer.detachAll()
        }
        .onChange(of: editorEngineModeRaw) { _, _ in
            if isLivePreviewEngine {
                if mode != .edit {
                    mode = .edit
                    if model.hasActiveMarkdownDocument { scheduleEditorPositionTracking(expectedIdentity: model.documentIdentity) }
                }
                if secondarySession?.readingMode != .edit { secondarySession?.readingMode = .edit }
            } else if model.hasActiveMarkdownDocument {
                mode = DocumentReadingModeStore.mode(for: model.documentIdentity)
            }
            syncSplitScrollEnabled()
        }
        .onChange(of: expandedFolderPaths) { _, expanded in
            visibleTreeRows = NoteTreePresentation.visibleRows(model.files, expandedPaths: expanded)
            visibleTreeRevision &+= 1
            model.loadExpandedFolders(expanded)
            if let root = model.root {
                NoteNavigationStore.setExpandedFolders(expanded, in: root)
            }
        }
        .onChange(of: model.root) { oldRoot, newRoot in
            if let oldRoot {
                if let path = treeScrollTracking.currentPath {
                    NoteNavigationStore.setTreeScrollAnchor(URL(fileURLWithPath: path), in: oldRoot)
                }
                NoteNavigationStore.setExpandedFolders(expandedFolderPaths, in: oldRoot)
            }
            let restoredAnchor = newRoot.flatMap {
                NoteNavigationStore.treeScrollAnchor(in: $0)?.path
            }
            treeScrollTracking.restore(nil)
            pendingTreeScrollRestorePath = restoredAnchor
            expandedFolderPaths = newRoot.map {
                NoteNavigationStore.expandedFolders(in: $0)
            } ?? []
            treeCursorPath = nil
            treeRevealRequest = nil
            previewCache = nil
            if !expandedFolderPaths.isEmpty {
                model.loadExpandedFolders(expandedFolderPaths)
            }
        }
        .onChange(of: model.root) { _, newRoot in
            if showingVersionHistory { showingVersionHistory = false }
            if showingRecentlyDeleted { showingRecentlyDeleted = false }
            pdfAnnotationStore.load(for: newRoot)
            syncPDFOverlays()
            syncSecondaryPDFOverlays()
        }
        .onChange(of: pdfAnnotationStore.annotationsByPDF) { _, _ in
            syncPDFOverlays()
            syncSecondaryPDFOverlays()
        }
        .onReceive(model.relationshipState.$backlinks) { _ in
            syncPDFOverlays()
            syncSecondaryPDFOverlays()
        }
        .modifier(MacPDFMarkdownSaveSyncModifier(workspaceRoot: model.root) {
            syncPDFOverlays(forceRescan: true, preserveExistingCitedRegions: true)
            syncSecondaryPDFOverlays(forceRescan: true, preserveExistingCitedRegions: true)
            if showingBacklinks && !model.loadingNote { refreshInspectedRelationships() }
        })
        .onChange(of: loadedPDFURL) { _, _ in
            syncPDFOverlays()
        }
        .onChange(of: pdfReaderController.pageCount) { _, _ in
            syncPDFOverlays()
        }
        .onChange(of: secondaryPane?.fileURL?.standardizedFileURL) { _, _ in
            syncSecondaryPDFOverlays()
        }
        .onChange(of: secondaryPDFReaderController.pageCount) { _, _ in
            syncSecondaryPDFOverlays()
        }
        .onChange(of: model.previewPDF) { _, pdf in
            if inspectedPDFURL == nil { showingPDFAnnotations = false }
            if pdf != nil { pdfAnnotationStore.load(for: model.root) }
            if showingBacklinks {
                refreshInspectedRelationships()
            } else if pdf != nil && model.root != nil && !model.isTransientExternalDocument && !inspectedIsSecondary {
                // Always keep linked notes warm for the active PDF so the toolbar
                // and capture sheet immediately surface existing linked notes.
                model.loadRelationships()
            }
            guard pdf != nil else { return }
            showingMindMapSourcePane = false
            showingOutline = false
            outlineHeadings = []
            outlineSemanticKey = nil
            // An explicit PDF page/selection link must reveal the PDF even
            // when the note/map pane was the last compact surface.
            compactStudyShowsStudyPane = showingMindMap && model.previewPDFPage == nil
        }
        .onChange(of: model.previewPDFNavigationSequence) { _, _ in
            if model.previewPDF != nil {
                // A link to the already-open PDF does not change previewPDF,
                // but it must still make the requested source visible.
                compactStudyShowsStudyPane = false
            }
        }
        .onChange(of: model.documentIdentity) { _, _ in
            // A new identity owns a fresh Document Host. Retire undo transactions
            // from the previous Markdown note before the new canvas is mounted.
            mindMapUndoManager.removeAllActions(withTarget: mindMapUndoTarget)
            mindMapUndoManager.removeAllActions(withTarget: studyMindMapUndoTarget)
            mindMapUndoTarget.apply = nil
            studyMindMapUndoTarget.apply = nil
            editorPositionTracker.detach()
        }
        .onChange(of: model.hasActiveMarkdownDocument) { _, active in
            guard !active else { return }
            mindMapUndoManager.removeAllActions(withTarget: mindMapUndoTarget)
            mindMapUndoManager.removeAllActions(withTarget: studyMindMapUndoTarget)
            mindMapUndoTarget.apply = nil
            studyMindMapUndoTarget.apply = nil
        }
        .onChange(of: model.pathMutation) { _, mutation in
            guard let mutation else { return }
            applyWindowPathMutation(mutation)
        }
        .onChange(of: model.pathRemoval) { _, removal in
            guard let removal else { return }
            applyWindowPathRemoval(removal)
        }
        .onChange(of: model.selected) { oldNote, note in selectedNoteChanged(from: oldNote, to: note) }
        .modifier(SearchMatchJumpModifier(model: model, isLivePreviewEngine: isLivePreviewEngine, showingMindMap: showingMindMap, editorFocused: $editorFocused, liveEditorJumpRequest: $liveEditorJumpRequest, pendingMarkdownReveal: $pendingMarkdownReveal, applyPendingReveal: applyPendingMarkdownReveal))
        .modifier(MarkdownAnchorEditorJumpModifier(model: model, isLivePreviewEngine: isLivePreviewEngine, readingMode: mode, showingMindMap: showingMindMap, language: language, liveEditorJumpRequest: $liveEditorJumpRequest))
        .onChange(of: model.anonymousDraftID) { oldID, newID in
            guard let activeID = activeAnonymousMindMapID,
                  oldID == activeID,
                  newID != activeID else { return }
            if newID != nil {
                activeAnonymousMindMapID = nil
                showingMindMap = false
            } else {
                Task { @MainActor in
                    await Task.yield()
                    guard activeAnonymousMindMapID == activeID,
                          model.selected == nil else { return }
                    activeAnonymousMindMapID = nil
                    showingMindMap = false
                }
            }
        }
    }

    var body: some View {
        workspaceDocumentEvents
        .sheet(isPresented: $showingCommandPalette) {
            LeafspanCommandPalette(
                items: commandPaletteItems,
                language: language,
                onActivate: performCommandPalette,
                onDismiss: { showingCommandPalette = false }
            )
        }
        .sheet(isPresented: $showingQuickOpen) {
            quickOpenSheet
        }
        .sheet(isPresented: $showingVersionHistory) {
            if let selected = model.selected, let root = model.root {
                MacVersionHistoryCoordinator.makeSheet(
                    documentURL: selected,
                    workspaceRoot: root,
                    language: language,
                    model: model
                )
            }
        }
        .modifier(MacRecentlyDeletedPresenter(isPresented: $showingRecentlyDeleted, controlActiveState: controlActiveState, model: model, language: language))
        .onChange(of: model.selected) { _, _ in
            if showingVersionHistory { showingVersionHistory = false }
            if showingMarkdownExportCenter { showingMarkdownExportCenter = false }
        }
        .sheet(isPresented: $showingMarkdownExportCenter) {
            if let payload = activeMarkdownExportPayload() {
                MarkdownExportSheet(
                    documentTitle: payload.title,
                    themeName: theme.sharedExportTheme.name,
                    defaultDarkAppearance: colorScheme == .dark,
                    language: language,
                    onExport: { format, isDark in
                        showingMarkdownExportCenter = false
                        exportActiveMarkdown(action: format.action(isDark: isDark))
                    },
                    onPrint: { isDark in
                        showingMarkdownExportCenter = false
                        exportActiveMarkdown(action: .print(isDark: isDark))
                    },
                    onCancel: { showingMarkdownExportCenter = false }
                )
            }
        }
        .sheet(isPresented: $showingPDFMindMapProjection) {
            let targetPDF = pendingPDFMindMapTarget ?? inspectedPDFURL ?? model.previewPDF
            let activeNote: URL? = (model.previewPDF?.standardizedFileURL == targetPDF?.standardizedFileURL
                && LeafspanPDFMindMapProjector.isEligibleMarkdownMindMapTarget(model.selected))
                ? model.selected
                : nil
            PDFMindMapProjectionOptionsSheet(
                language: language,
                pdfTitle: targetPDF?.deletingPathExtension().lastPathComponent ?? "",
                activeStudyNoteTitle: activeNote?.deletingPathExtension().lastPathComponent,
                onProject: { options in
                    showingPDFMindMapProjection = false
                    projectCurrentPDFToMindMap(for: targetPDF, options: options)
                },
                onSyncExisting: activeNote.map { noteURL in
                    { options in
                        showingPDFMindMapProjection = false
                        syncCurrentPDFHighlightsToMindMap(pdf: targetPDF, noteURL: noteURL, options: options)
                    }
                },
                onCancel: { showingPDFMindMapProjection = false }
            )
        }
        .modifier(MacPDFStudyDigestModals(
            state: pdfStudyState,
            pdfAnnotationStore: pdfAnnotationStore,
            workspaceRoot: model.root,
            fallbackPDFURL: inspectedPDFURL ?? model.previewPDF,
            language: language,
            onJumpToPage: { (inspectedIsSecondary ? secondaryPDFReaderController : pdfReaderController).goToPage($0) },
            onWriteDigest: { writePDFStudyDigest(to: $0, markdown: $1, pdf: $2) }
        ))
        .interactiveDismissDisabled(pdfCaptureTask != nil)
        .alert(language.text("Discard Draft?"), isPresented: Binding(
            get: { draftToDiscard != nil }, set: { if !$0 { draftToDiscard = nil } }
        )) {
            Button(language.text("Discard Draft"), role: .destructive) {
                if let id = draftToDiscard { _ = model.discardSavedDraft(id) }
                draftToDiscard = nil
            }
            Button(language.text("Cancel"), role: .cancel) { draftToDiscard = nil }
        } message: {
            Text(language.text("This unsaved draft will be removed. Saved Markdown files are unchanged."))
        }
        .sheet(isPresented: $showingNewFolder) {
            FileNamePrompt(
                title: language.text("New Folder"), symbol: "folder.badge.plus",
                location: newFolderParent?.path ?? language.text("Workspace"),
                fieldLabel: language.text("Folder Name"), actionTitle: language.text("Create"),
                fieldIdentifier: "pks-new-folder-field", name: $newFolderValue,
                onCommit: { createNewFolderFromPrompt(); showingNewFolder = false },
                onCancel: { showingNewFolder = false; newFolderParent = nil; newFolderValue = "" }
            ).environment(\.notesLanguage, language)
        }
        .sheet(isPresented: $showingRename) {
            FileNamePrompt(
                title: language.text("Rename"), symbol: "pencil",
                location: renameCandidate?.path ?? "",
                fieldLabel: language.text("Name"), actionTitle: language.text("Rename"),
                fieldIdentifier: "pks-rename-field", name: $renameValue,
                onCommit: { commitRenamePrompt(); showingRename = false },
                onCancel: { showingRename = false; renameCandidate = nil }
            ).environment(\.notesLanguage, language)
        }
        .alert(language.text("Move Folder to Trash?"), isPresented: $confirmingFolderTrash) {
            Button(language.text("Move to Trash"), role: .destructive) {
                if let folder = folderTrashCandidate { _ = model.moveToTrash(folder) }
                folderTrashCandidate = nil
            }
            .disabled(model.fileOperationInProgress != nil)
            Button(language.text("Cancel"), role: .cancel) { folderTrashCandidate = nil }
        } message: {
            Text(language.text("The folder and all of its contents will move to Recently Deleted, where they stay for 30 days before permanent removal."))
        }
        .modifier(NotesReviewPromptModifier(editorFocused: editorFocused) { launched, active, typing in
            let busy = showingCommandPalette || showingQuickOpen || showingHelpCenter || showingVersionHistory || showingRecentlyDeleted || showingMarkdownExportCenter || showingProUpsell || showingNewFolder || showingRename || showingVaultManager || confirmingFolderTrash || draftToDiscard != nil || pdfCaptureRequest != nil || linkRepairRequest != nil || NSApp.keyWindow?.attachedSheet != nil || NSApp.modalWindow != nil
            return AppReviewPromptPolicy.PresentationReadiness(hasCompletedInitialLaunch: launched, isActiveScene: active, hasLoadedWorkspace: model.root != nil, isLoading: model.loadingNote || model.fileOperationInProgress != nil || loadedPDFIsDownloading, hasError: model.message != nil, isEditingOrTyping: editorFocused || documentTitleFocused || typing, hasPendingMutations: model.isDirty || model.autoSavePending || pdfCaptureTask != nil || mindMapImportTask != nil, isPresentingAnotherFlow: busy)
        })
    }

    private var activeDocumentFileURL: URL? {
        model.transientExternalURL
            ?? model.previewLeafnote
            ?? model.previewImage
            ?? model.previewPDF
            ?? model.selected
            ?? model.previewSource?.localFileURL
    }

    private var focusedDocumentFileURL: URL? {
        if secondaryPane != nil && activePane == .secondary {
            return secondaryPane?.fileURL
        }
        return activeDocumentFileURL
    }

    private var activePDFFileURL: URL? {
        if let transient = model.transientExternalURL,
           transient.pathExtension.lowercased() == "pdf" {
            return transient
        }
        return model.previewPDF
    }

    private var hasActiveDocumentTitle: Bool {
        model.hasActiveMarkdownDocument || model.previewPDF != nil || model.previewImage != nil
            || model.previewLeafnote != nil
            || model.previewSource != nil || model.externalBody != nil
    }

    private var localizedDocumentTitle: String {
        model.isAnonymousDraft && model.displayTitle == "Untitled"
            ? language.text("Untitled")
            : model.displayTitle
    }

    private var toolbarDocumentFileName: String {
        activeDocumentFileURL.map(WorkspaceDisplayTitle.formatted(for:)) ?? localizedDocumentTitle
    }

    private var toolbarProgressIndicator: some View {
        DocumentContentInvalidationHost(state: model.documentContentState) {
            ZStack {
                if model.loadingNote, let requested = model.requestedNote {
                    ProgressView()
                        .controlSize(.small)
                        .help("\(model.loadingNoteFromCloud ? language.localized(en: "Downloading from cloud…", zh: "正在从云端下载…", ja: "クラウドからダウンロード中…") : language.text("Opening note…")) \(requested.deletingPathExtension().lastPathComponent)")
                        .accessibilityLabel(model.loadingNoteFromCloud ? language.localized(en: "Downloading from cloud…", zh: "正在从云端下载…", ja: "クラウドからダウンロード中…") : language.text("Opening note…"))
                        .accessibilityIdentifier("pks-note-open-progress")
                } else if let path = model.fileOperationInProgress {
                    ProgressView()
                        .controlSize(.small)
                        .help("\(language.text("Updating files…")) \(path.lastPathComponent)")
                        .accessibilityLabel(language.text("Updating files…"))
                        .accessibilityIdentifier("pks-path-change-progress")
                } else if model.autoSavePending && model.hasActiveMarkdownDocument {
                    ProgressView()
                        .controlSize(.small)
                        .help(language.text("Saving Markdown automatically…"))
                        .accessibilityIdentifier("pks-autosave-progress")
                } else {
                    WorkspaceCloudStatusBadgeView(url: model.selected, language: language)
                }
            }
        }
        // Reserve the standard toolbar icon slot even when idle so controls stay evenly aligned.
        .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
    }

    private func titlebarAncestorFolders(for fileURL: URL) -> [URL] {
        WorkspaceTitlebarHelper.ancestorFolders(for: fileURL, root: model.root)
    }

    private var documentTitleToolbar: some View {
        let maxSlotWidth: CGFloat? = isCompactToolbarTitle ? nil : toolbarTitleMaxWidth
        let breadcrumbLimit: CGFloat? = isCompactToolbarTitle ? 180 : WorkspaceTitlebarHelper.breadcrumbMaxWidth(availableSlotWidth: toolbarTitleMaxWidth)
        return LeafspanHoverContainer { isTitleHovered in
            HStack(spacing: 6) {
                if model.isAnonymousDraft, model.previewPDF == nil, model.externalBody == nil {
                    if editingDocumentTitle, documentTitleDraftID == model.anonymousDraftID {
                        TextField(language.text("Note Name"), text: $documentTitleDraft)
                            .textFieldStyle(.plain)
                            .frame(maxWidth: .infinity)
                            .focused($documentTitleFocused)
                            .onSubmit { commitDocumentTitleEditing() }
                            .onExitCommand { cancelDocumentTitleEditing() }
                            .accessibilityIdentifier("pks-document-title-field")
                    } else {
                        Text(localizedDocumentTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { beginDocumentTitleEditing() }
                            .accessibilityAction(named: Text(language.text("Rename Note"))) {
                                beginDocumentTitleEditing()
                            }
                            .accessibilityLabel("\(localizedDocumentTitle), \(language.text("Draft"))")
                            .accessibilityIdentifier("pks-document-title-control")
                            .help(language.text("Double-click to rename"))
                    }
                    Text(language.text("Draft"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                        .help(language.text("Not saved as a file yet. Press ⌘S to save."))
                } else if hasActiveDocumentTitle {
                    HStack(spacing: 5) {
                        if !showingMindMap, let path = documentPathPresentation, let crumbMax = breadcrumbLimit,
                           let fileURL = activeDocumentFileURL,
                           let folderName = Optional(fileURL.deletingLastPathComponent().lastPathComponent),
                           !folderName.isEmpty, folderName != "/" {
                            ToolbarFolderBreadcrumbMenu(
                                folderName: folderName,
                                fileURL: fileURL,
                                ancestors: titlebarAncestorFolders(for: fileURL),
                                fullPath: path.fullPath,
                                breadcrumbAccessibilityLabel: path.breadcrumb,
                                maxWidth: crumbMax,
                                language: language,
                                onRevealInFinder: { model.revealInFinder($0) },
                                onCopyAbsolutePath: { copyCurrentAbsolutePath() }
                            )
                        }

                        Text(toolbarDocumentFileName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .truncationMode(.middle)
                            .accessibilityLabel(toolbarDocumentFileName)
                            .accessibilityIdentifier("pks-document-title-control")

                        if !showingMindMap, activeDocumentFileURL != nil {
                            Button {
                                copyCurrentAbsolutePath()
                                copiedDocumentPath = true
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(1200))
                                    copiedDocumentPath = false
                                }
                            } label: {
                                LeafspanIcon(copiedDocumentPath ? .check : .copy, size: 12, strokeWidth: 1.5)
                                    .frame(width: 20, height: 20)
                                    .background(
                                        isTitleHovered
                                            ? Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055)
                                            : .clear,
                                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .frame(width: 20, height: 20)
                            .foregroundStyle(copiedDocumentPath || isTitleHovered ? .primary : .secondary)
                            .opacity(isTitleHovered && !editingDocumentTitle ? 1 : 0)
                            .allowsHitTesting(isTitleHovered && !editingDocumentTitle)
                            .help(language.text("Copy Absolute Path"))
                            .accessibilityRepresentation {
                                Button(language.text("Copy Absolute Path")) {
                                    copyCurrentAbsolutePath()
                                }
                                .accessibilityIdentifier("pks-document-path-copy")
                            }
                        }
                    }
                    .frame(minHeight: 34, alignment: .leading)
                    .help(activeDocumentFileURL?.standardizedFileURL.path ?? toolbarDocumentFileName)
                    .contextMenu {
                        if let fileURL = activeDocumentFileURL {
                            let ancestors = titlebarAncestorFolders(for: fileURL)
                            if !ancestors.isEmpty {
                                Section {
                                    ForEach(ancestors, id: \.path) { folder in
                                        Button(folder.lastPathComponent, systemImage: "folder") {
                                            model.revealInFinder(folder)
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button(language.text("Show in Finder"), systemImage: "folder") {
                                model.revealInFinder(fileURL)
                            }
                            Button(language.text("Copy Absolute Path"), systemImage: "doc.on.doc") {
                                copyCurrentAbsolutePath()
                            }
                            ShareLink(item: fileURL) {
                                Label(language.text("Share…"), systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                    .draggable(activeDocumentFileURL ?? URL(fileURLWithPath: "/")) {
                        Label(toolbarDocumentFileName, systemImage: currentPrimaryIconName)
                    }

                    if model.isTransientExternalDocument {
                        Text(language.text("Temporary"))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                            )
                            .help(language.localized(
                                en: "Open for this session only. It is not added to the Workspace or restored next launch.",
                                zh: "仅本次打开，不会加入工作区或在下次启动恢复。",
                                ja: "今回のセッションのみで開いています。ワークスペースには追加されず、次回起動時には復元されません。"
                            ))

                        Button {
                            model.closeTransientExternalDocument()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help(language.text("Close Temporary File"))
                        .accessibilityLabel(language.text("Close Temporary File"))
                        .accessibilityIdentifier("pks-close-transient-document")
                    }
                } else {
                    Color.clear.frame(maxWidth: .infinity)
                }

                LeafspanHoverContainer { isCopyHovered in
                    Button {
                        copyCurrentFileName()
                        copiedDocumentTitle = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(1200))
                            copiedDocumentTitle = false
                        }
                    } label: {
                        Image(systemName: copiedDocumentTitle ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                            .frame(width: 18, height: 18)
                            .background(
                                isCopyHovered
                                    ? Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055)
                                    : .clear,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(width: 20, height: 20)
                    .foregroundStyle(copiedDocumentTitle || isCopyHovered ? .primary : .secondary)
                }
                .opacity(isTitleHovered && !editingDocumentTitle
                         && activeDocumentFileURL != nil ? 1 : 0)
                .allowsHitTesting(isTitleHovered && !editingDocumentTitle
                                  && activeDocumentFileURL != nil)
                .help(language.text("Copy File Name"))
                .accessibilityRepresentation {
                    Button(language.text("Copy File Name")) {
                        copyCurrentFileName()
                    }
                    .accessibilityIdentifier("pks-document-title-copy")
                }
            }
            .frame(minWidth: 0, maxWidth: maxSlotWidth ?? .infinity, alignment: .leading)
        }
        .accessibilityHidden(!hasActiveDocumentTitle)
    }

    private func copyCurrentFileName() {
        guard let value = focusedDocumentFileURL?.lastPathComponent else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    private func copyCurrentAbsolutePath() {
        guard let url = focusedDocumentFileURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
            WorkspacePathPresentation.canonicalAbsolutePath(for: url),
            forType: .string
        )
    }

    private func beginDocumentTitleEditing() {
        guard !model.loadingNote,
              model.fileOperationInProgress == nil,
              model.isAnonymousDraft,
              let draftID = model.anonymousDraftID else { return }
        documentTitleDraftID = draftID
        documentTitleDraft = model.displayTitle
        editingDocumentTitle = true
        Task { @MainActor in
            await Task.yield()
            documentTitleFocused = true
        }
    }

    private func commitDocumentTitleEditing() {
        guard editingDocumentTitle else { return }
        let draftID = documentTitleDraftID
        let name = documentTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        editingDocumentTitle = false
        documentTitleFocused = false
        documentTitleDraftID = nil
        guard let draftID,
              draftID == model.anonymousDraftID,
              !name.isEmpty,
              name != model.displayTitle else { return }
        _ = model.renameAnonymousDraft(draftID, to: name)
    }

    private func cancelDocumentTitleEditing() {
        guard editingDocumentTitle else { return }
        cancellingDocumentTitleEdit = true
        editingDocumentTitle = false
        documentTitleFocused = false
        documentTitleDraftID = nil
        Task { @MainActor in
            await Task.yield()
            cancellingDocumentTitleEdit = false
        }
    }

    private func toolbarSymbol(
        _ name: String,
        size: CGFloat = NotesGeometry.symbolSize,
        target: CGFloat = NotesGeometry.toolbarTarget
    ) -> some View {
        LeafspanIcon(systemName: name, size: size, strokeWidth: 1.5)
            .frame(width: target, height: target)
            .contentShape(Rectangle())
    }

    private func markdownDerivedWorkDelay(forUTF8Bytes bytes: Int) -> Duration {
        bytes >= 5_000_000 ? .milliseconds(1_200)
            : bytes >= 1_000_000 ? .milliseconds(700)
            : bytes >= 250_000 ? .milliseconds(320)
            : .milliseconds(140)
    }

    private func currentEditorVisibleUTF16Offset() -> Int? {
        guard let textView = markdownTextView(in: NSApp.keyWindow?.contentView) else { return nil }
        return NotesGeometry.visibleUTF16Offset(in: textView)
    }

    private func setReadingMode(_ choice: ReadingMode, identity: String? = nil) {
        let targetIdentity = identity ?? model.documentIdentity
        if mode == .edit,
           choice != .edit,
           targetIdentity == model.documentIdentity,
           let offset = currentEditorVisibleUTF16Offset() {
            let revision = model.draftRevision
            let cachedSection = model.cachedMarkdownSemanticSnapshot(
                expectedIdentity: targetIdentity,
                expectedRevision: revision
            ).flatMap {
                MarkdownOutline.previewSectionID(
                    containingUTF16Offset: offset,
                    lineStartOffsets: $0.lineStartOffsets,
                    sectionStartLines: $0.rawPreviewSectionStartLines
                )
            }
            if let section = cachedSection ?? MarkdownOutline.previewSectionID(
                containingUTF16Offset: offset,
                in: model.draft
            ) {
                model.navigationHistory.readingSections[targetIdentity] = section
            }
        }
        let previousMode = mode
        if choice == .read {
            // The stable Markdown host keeps NSTextView mounted behind Read.
            // Explicitly resign SwiftUI focus before hiding it so keyboard input
            // can never continue editing an invisible document.
            editorFocused = false
            editorPositionTracker.detach()
        }
        mode = choice
        DocumentReadingModeStore.set(choice, for: targetIdentity)
        if choice != .read {
            if previousMode == .read {
                resetNativeEditorUndoBaseline()
            }
            scheduleEditorPositionTracking(expectedIdentity: targetIdentity)
        }
    }

    private func scheduleEditorPositionTracking(expectedIdentity: String) {
        guard !expectedIdentity.isEmpty else { return }
        Task { @MainActor in
            // Stable mode switches keep NSTextView mounted, so the first
            // post-render yield normally resolves immediately. A document
            // identity change intentionally remounts the host; only that path
            // needs the bounded fallback delay.
            await Task.yield()
            if attachEditorPositionTrackingIfReady(expectedIdentity: expectedIdentity) {
                return
            }
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            _ = attachEditorPositionTrackingIfReady(expectedIdentity: expectedIdentity)
        }
    }

    @discardableResult
    private func attachEditorPositionTrackingIfReady(expectedIdentity: String) -> Bool {
        guard mode != .read,
              model.hasActiveMarkdownDocument,
              model.externalBody == nil,
              model.documentIdentity == expectedIdentity,
              !model.loadingNote,
              let textView = markdownTextView(in: NSApp.keyWindow?.contentView) else {
            return false
        }
        NotesGeometry.configureMarkdownEditorTextView(textView)
        if let scrollView = textView.enclosingScrollView {
            LeafspanScrollChrome.apply(to: scrollView)
        }
        editorPositionTracker.attach(to: textView, identity: expectedIdentity)
        syncSplitScrollEnabled()
        splitScrollSynchronizer.attachEditor(textView.enclosingScrollView)
        return true
    }

    private func switchReadingMode(to choice: ReadingMode) {
        guard model.hasActiveMarkdownDocument, model.externalBody == nil else { return }
        if isLivePreviewEngine {
            if showingMindMap {
                if choice == .split { toggleMindMapSourcePane(); return }
                setMindMapVisible(false)
            }
            if mode != .edit { mode = .edit; scheduleEditorPositionTracking(expectedIdentity: model.documentIdentity) }
            return
        }
        // PDF Study already consumes one side of the two-pane workspace. Read/Edit
        // still control the note surface, but Split would require a third pane.
        if model.previewPDF != nil, choice == .split { return }
        if showingMindMap {
            if choice == .split {
                toggleMindMapSourcePane()
                return
            }
            setMindMapVisible(false)
        }

        let previousMode = mode
        let preserveEditorFocus = editorFocused && previousMode != .read && choice != .read
        // Keep the mode mutation outside a window-wide animation transaction. The
        // toolbar/chrome also depends on this state, so animating the write here
        // makes AppKit-backed window surfaces participate in the transition.
        setReadingMode(choice)

        if choice == .edit {
            if model.isAnonymousDraft {
                focusEditorAtEnd()
            } else {
                Task { @MainActor in
                    await Task.yield()
                    editorFocused = true
                }
            }
        } else if preserveEditorFocus {
            Task { @MainActor in
                await Task.yield()
                guard mode == choice, model.hasActiveMarkdownDocument else { return }
                editorFocused = true
            }
        }
    }

    private func toggleEditPreview() {
        guard !isLivePreviewEngine,
              model.hasActiveMarkdownDocument,
              model.previewPDF == nil,
              model.previewImage == nil,
              !model.isTransientExternalDocument,
              model.externalBody == nil else { return }
        switchReadingMode(to: mode == .edit ? .read : .edit)
    }

    private func focusEditorAtEnd() {
        searchFieldFocused = false
        treeFocused = false
        documentTitleFocused = false
        activePane = .primary
        // Release any active sidebar/title AppKit field editor synchronously so
        // menu- or shortcut-driven New Note does not retain focus in the search
        // TextField while SwiftUI reconciles @FocusState.
        _ = NotesWindowFocusHelper.resignActiveFieldEditor(in: NSApp.keyWindow ?? NSApp.mainWindow)
        let expectedDraft = model.draft
        let expectedNote = model.selected?.standardizedFileURL
        let expectedDraftID = model.anonymousDraftID
        Task { @MainActor in
            await Task.yield()
            guard model.selected?.standardizedFileURL == expectedNote,
                  model.anonymousDraftID == expectedDraftID,
                  mode != .read else { return }
            searchFieldFocused = false
            editorFocused = true
            liveEditorJumpRequest = LiveMarkdownJumpRequest(
                utf16Offset: (expectedDraft as NSString).length,
                length: 0,
                claimFocus: true,
                noteURL: expectedNote,
                documentIdentity: model.documentIdentity,
                sequence: (liveEditorJumpRequest?.sequence ?? 0) &+ 1
            )
        }
    }

    private func beginNewFolderInPreferredLocation() {
        if model.root == nil {
            model.chooseWorkspace()
        }
        guard let parent = preferredCreationFolder else { return }
        beginNewFolder(in: parent)
    }

    private func createNewFolderFromPrompt() {
        guard let parent = newFolderParent,
              let created = model.newFolder(named: newFolderValue, in: parent) else { return }
        if parent != model.root?.standardizedFileURL {
            expandedFolderPaths.insert(parent.path)
            model.loadExpandedFolder(parent)
        }
        treeCursorPath = created.path
        newFolderParent = nil
        newFolderValue = ""
    }

    private func commitRenamePrompt() {
        let item = renameCandidate
        let value = renameValue
        renameCandidate = nil
        guard let item else { return }
        Task { @MainActor in
            _ = await model.renameItem(item, to: value)
        }
    }

    private func beginNewFolder(in parent: URL) {
        guard let root = model.root else { return }
        let folder = parent.standardizedFileURL
        guard folder == root.standardizedFileURL || WorkspaceFiles.contains(folder, in: root) else { return }
        newFolderParent = folder
        newFolderValue = ""
        showingNewFolder = true
    }

    private func beginRename(_ item: URL) {
        guard model.canManage(item) else { return }
        renameCandidate = item
        renameValue = item.hasDirectoryPath || (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            ? item.lastPathComponent : item.deletingPathExtension().lastPathComponent
        showingRename = true
    }

    private func requestMoveToTrash(_ item: URL) {
        guard model.canManage(item) else { return }
        let isFolder = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        if isFolder {
            folderTrashCandidate = item
            confirmingFolderTrash = true
        } else {
            _ = model.moveToTrash(item)
        }
    }

    private func focusKnowledgeSearch() {
        columnVisibility = .all
        sidebarTab = .search
        searchFieldFocused = true
    }

    private func clearKnowledgeSearch(keepingFocus: Bool = true) {
        keyboardSearchResultID = nil
        model.query = ""
        model.search()
        searchFieldFocused = keepingFocus
    }

    private func exitKnowledgeSearchField() {
        if !model.query.isEmpty {
            clearKnowledgeSearch(keepingFocus: false)
        } else {
            searchFieldFocused = false
        }
        if sidebarTab == .search {
            sidebarTab = .notes
        }
    }

    private func activeMarkdownExportPayload() -> (markdown: String, sourceURL: URL?, title: String)? {
        if secondaryPane != nil && activePane == .secondary, let session = secondarySession {
            let title = session.fileURL?.deletingPathExtension().lastPathComponent
                ?? MarkdownExportCopy.untitledNote(language)
            return (session.draft, session.fileURL, title)
        } else if model.hasActiveMarkdownDocument {
            let title = model.selected?.deletingPathExtension().lastPathComponent
                ?? MarkdownExportCopy.untitledNote(language)
            return (model.externalBody ?? model.draft, model.selected, title)
        }
        return nil
    }

    private func exportActiveMarkdown(action: MacMarkdownExportAction) {
        guard let payload = activeMarkdownExportPayload() else { return }
        MacMarkdownExportDispatcher.dispatch(
            action: action,
            markdown: payload.markdown,
            title: payload.title,
            sourceURL: payload.sourceURL,
            theme: theme.sharedExportTheme,
            language: language,
            setMessage: { model.message = $0 }
        )
    }

    private func openSearchResult(_ hit: SearchHit) {
        keyboardSearchResultID = nil
        searchFieldFocused = false
        searchPDFPageLookupTask?.cancel()
        searchPDFPageLookupTask = nil
        if let file = hit.localFileURL, file.pathExtension.lowercased() == "pdf" {
            let stdFile = file.standardizedFileURL
            if let snippet = hit.snippet,
               let page = LeafspanPDFSearchNavigator.extractPageNumber(fromSnippet: snippet) {
                searchRequestedPDFURL = stdFile
                searchRequestedPDFPage = page
                searchRequestedPDFSequence &+= 1
            } else {
                let query = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
                searchRequestedPDFURL = stdFile
                searchRequestedPDFPage = nil
                if !query.isEmpty {
                    searchPDFPageLookupTask = Task.detached(priority: .userInitiated) {
                        let resolvedPage = LeafspanPDFSearchNavigator.findFirstMatchingPage(
                            for: query,
                            in: stdFile
                        )
                        guard !Task.isCancelled, let resolvedPage else { return }
                        await MainActor.run {
                            guard !Task.isCancelled,
                                  searchRequestedPDFURL?.standardizedFileURL == stdFile else { return }
                            searchRequestedPDFPage = resolvedPage
                            searchRequestedPDFSequence &+= 1
                        }
                    }
                }
            }
        } else {
            searchRequestedPDFURL = nil
            searchRequestedPDFPage = nil
        }
        model.openResult(hit)
    }

    private func moveSearchResultSelection(by delta: Int) {
        let groups = model.groupedHits
        guard !groups.isEmpty else {
            keyboardSearchResultID = nil
            return
        }

        let current = keyboardSearchResultID.flatMap { id in
            groups.firstIndex(where: { $0.id == id })
        }
        let next: Int
        if let current {
            next = min(max(0, current + delta), groups.count - 1)
        } else {
            next = delta < 0 ? groups.count - 1 : 0
        }

        keyboardSearchResultID = groups[next].id
        if let file = groups[next].primary.localFileURL {
            model.prefetchFile(file)
        }
    }

    @discardableResult
    private func openKeyboardSearchResult() -> Bool {
        guard let id = keyboardSearchResultID,
              let group = model.groupedHits.first(where: { $0.id == id }) else {
            return false
        }
        keyboardSearchResultID = nil
        openSearchResult(group.primary)
        return true
    }

    private func findInCurrentFile() {
        if secondaryPane != nil && activePane == .secondary {
            if secondarySession != nil {
                secondaryFindRequestSequence &+= 1
            } else if case .pdf = secondaryPane {
                secondaryPDFReaderController.showFindPanel()
            }
            return
        }
        // PDF owns its own native PDFKit match navigator unless the user's
        // cursor is actively inside the paired Study Note Markdown editor.
        let editingStudyNote = model.previewPDF != nil
            && model.selected != nil
            && !showingMindMap
            && MarkdownNativeCommand.activeTextView() != nil
        if activePDFFileURL != nil && !editingStudyNote { return }
        guard !model.isTransientExternalDocument,
              model.hasActiveMarkdownDocument,
              model.externalBody == nil else { return }
        if showingMindMap { showingMindMap = false }
        if mode == .read { setReadingMode(.edit) }
        liveEditorFindSequence &+= 1
        if !isLivePreviewEngine {
            editorFocused = true
        }
    }

    private var currentWorkspaceFile: URL? {
        guard let root = model.root,
              let file = activeDocumentFileURL,
              WorkspaceFiles.contains(file, in: root) else { return nil }
        return file
    }

    private var documentPathPresentation: WorkspacePathPresentation? {
        if let file = model.transientExternalURL {
            let parent = file.deletingLastPathComponent().standardizedFileURL
            let sourceName = parent.lastPathComponent.isEmpty ? parent.path : parent.lastPathComponent
            let temporary = language.text("Temporary")
            return WorkspacePathPresentation.make(
                file: file,
                in: parent,
                workspaceName: "\(temporary) · \(sourceName)"
            )
        }
        guard let root = model.root,
              let file = activeDocumentFileURL else { return nil }
        return WorkspacePathPresentation.make(
            file: file,
            in: root,
            workspaceName: NotesGeometry.workspaceTitle(root, language: language)
        )
    }

    /// New items follow the folder the user has focused in the file tree.
    /// Outside the Notes tab, use the current document's parent, then the vault root.
    private var preferredCreationFolder: URL? {
        guard let root = model.root else { return nil }
        if sidebarTab == .notes,
           let cursorPath = treeCursorPath,
           let row = visibleTreeRows.first(where: { $0.id == cursorPath }),
           row.item.isFolder {
            let folder = row.item.url.standardizedFileURL
            if folder == root.standardizedFileURL || WorkspaceFiles.contains(folder, in: root) {
                return folder
            }
        }
        if let file = currentWorkspaceFile {
            let parent = file.deletingLastPathComponent().standardizedFileURL
            if parent == root.standardizedFileURL || WorkspaceFiles.contains(parent, in: root) {
                return parent
            }
        }
        return root.standardizedFileURL
    }

    private func revealCurrentFile(_ requestedFile: URL? = nil) {
        if requestedFile == nil && activePane == .primary && model.isTransientExternalDocument { return }
        let fallbackFile: URL? = {
            if secondaryPane != nil && activePane == .secondary {
                return secondaryPane?.fileURL
            }
            return currentWorkspaceFile
        }()
        guard let file = requestedFile ?? fallbackFile,
              let root = model.root,
              WorkspaceFiles.contains(file, in: root) else { return }
        let target = file.standardizedFileURL
        columnVisibility = .all
        sidebarTab = .notes
        let ancestors = NoteTreePresentation.ancestorPaths(for: target, in: root)
        expandedFolderPaths.formUnion(ancestors)
        model.prioritizeExpandedPath(
            ancestors,
            toward: target.deletingLastPathComponent()
        )
        treeCursorPath = target.path
        treeFocused = true
        Task { @MainActor in
            await Task.yield()
            treeRevealRequest = target.path
        }
    }

    private func importAsEditableMindMap(_ url: URL) {
        guard let root = model.root, WorkspaceFiles.contains(url, in: root) else { return }
        let ext = url.pathExtension.lowercased()
        guard ["mindnode", "xmind"].contains(ext) else { return }
        do {
            let markdown: String
            let images: [MindNodePackage.ImportedImage]
            let pdfs: [MindNodePackage.ImportedPDF]
            if ext == "mindnode" {
                let imported = try MindNodePackage.importDocument(from: url)
                markdown = imported.markdown
                images = imported.images
                pdfs = imported.pdfs
            } else {
                let imported = try XMindPackage.importDocument(from: url)
                markdown = imported.markdown
                images = imported.images
                pdfs = []
            }
            let sourceName = url.deletingPathExtension().lastPathComponent
            guard let created = model.newNote(
                named: sourceName, in: url.deletingLastPathComponent(),
                initialContent: markdown, importedImages: images, importedPDFs: pdfs
            ) else { return }
            pendingMindMapOpen = created
            model.message = language.text("Imported editable content and supported attachments without altering the original map. Unsupported native formatting and connections remain in the source.")
        } catch {
            model.message = error.localizedDescription
        }
    }

    private func beginNewNote(in folder: URL? = nil) {
        if model.root == nil {
            model.chooseWorkspace()
            guard model.root != nil else { return }
        }
        let destination = folder ?? preferredCreationFolder ?? model.root
        guard model.beginAnonymousDraft(in: destination) else { return }
        sidebarTab = .notes
        showingMindMap = false
        activeAnonymousMindMapID = nil
        pendingEditorFocus = nil
        pendingMindMapOpen = nil
        setReadingMode(.edit)
        focusEditorAtEnd()
    }

    private func presentProPaywall(_ feature: LeafspanProFeature? = nil) { proUpsellFeature = feature; showingProUpsell = true }

    private func beginNewWhiteboard(in folder: URL? = nil) {
        guard ProAccess.allows(.whiteboardStudio, unlocked: purchases.unlocked) else { presentProPaywall(.whiteboardStudio); return }
        if model.root == nil {
            model.chooseWorkspace()
            guard model.root != nil else { return }
        }
        let destination = folder ?? preferredCreationFolder ?? model.root
        sidebarTab = .notes
        Task { @MainActor in
            _ = await model.createNewWhiteboard(in: destination)
        }
    }

    private func beginNewMindMap(in folder: URL? = nil) {
        guard ProAccess.allows(.mindMap, unlocked: purchases.unlocked) else { presentProPaywall(.mindMap); return }
        if model.root == nil {
            model.chooseWorkspace()
            guard model.root != nil else { return }
        }
        let destination = folder ?? preferredCreationFolder ?? model.root
        guard model.beginAnonymousDraft(
            in: destination,
            initialContent: MindMapOutline.createMap()
        ) else { return }

        sidebarTab = .notes
        pendingEditorFocus = nil
        pendingMindMapOpen = nil
        activeAnonymousMindMapID = model.anonymousDraftID
        showingMindMapSourcePane = false
        showingBacklinks = false
        showingOutline = false
        mindMapSelectionLine = nil
        pendingMindMapSelectionUTF16Offset = nil
        modeBeforeMindMap = .read
        mode = .read
        showingMindMap = true
    }

    private func mindMapImportDestination() -> URL? {
        guard ProAccess.allows(.mindMap, unlocked: purchases.unlocked) else { presentProPaywall(.mindMap); return nil }
        if model.root == nil {
            model.chooseWorkspace()
            guard model.root != nil else { return nil }
        }
        return preferredCreationFolder ?? model.root
    }

    private func finishMindMapImport(
        markdown: String,
        name: String,
        images: [MindNodePackage.ImportedImage] = [],
        pdfs: [MindNodePackage.ImportedPDF] = [],
        destination pinnedDestination: URL? = nil
    ) async -> Bool {
        guard let destination = pinnedDestination ?? mindMapImportDestination(),
              await model.newImportedNoteAsync(
                named: name,
                in: destination,
                initialContent: markdown,
                importedImages: images,
                importedPDFs: pdfs
              ) != nil else { return false }

        sidebarTab = .notes
        pendingEditorFocus = nil
        pendingMindMapOpen = nil
        activeAnonymousMindMapID = nil
        showingMindMapSourcePane = false
        showingBacklinks = false
        showingOutline = false
        mindMapSelectionLine = nil
        pendingMindMapSelectionUTF16Offset = nil
        compactStudyShowsStudyPane = true
        modeBeforeMindMap = .read
        mode = .read
        showingMindMap = true
        return true
    }

    private func withMindMapImportSourceAccess<T>(
        to url: URL,
        perform operation: () async throws -> T
    ) async throws -> T {
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer { if didStartAccess { url.stopAccessingSecurityScopedResource() } }
        try await MindMapInterchange.hydrateSourceIfNeeded(at: url, language: language) {
            model.message = language.localized(en: "Downloading mind map from iCloud…", zh: "正在从 iCloud 下载脑图…", ja: "iCloud からマインドマップをダウンロード中…")
        }
        return try await operation()
    }

    private func importXMindIntoWorkspace() {
        guard mindMapImportTask == nil,
              let destination = mindMapImportDestination(),
              let expectedRoot = model.root?.standardizedFileURL else { return }
        let panel = NSOpenPanel()
        panel.title = language.text("Import XMind File")
        panel.message = language.text(
            "Import XMind topics, notes, labels, marker IDs, web links, relationship descriptions and embedded PNG, JPEG and TIFF images into an editable Markdown map. Images are copied into the new note; styles, task behavior and connection geometry are not converted. The original .xmind file remains unchanged."
        )
        panel.allowedContentTypes = [UTType(filenameExtension: "xmind") ?? .zip]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let expectedDestination = destination.standardizedFileURL
        let sourceName = url.deletingPathExtension().lastPathComponent
        mindMapImportTask = Task { @MainActor in
            defer { mindMapImportTask = nil }
            do {
                let imported = try await withMindMapImportSourceAccess(to: url) {
                    try await Task.detached(priority: .userInitiated) {
                        try XMindPackage.importDocument(from: url)
                    }.value
                }
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(model.root, expectedRoot) else { return }
                if await finishMindMapImport(
                    markdown: imported.markdown,
                    name: sourceName,
                    images: imported.images,
                    destination: expectedDestination
                ) {
                    model.message = language.text(
                        "XMind topics, notes, labels, marker IDs, web links, relationship descriptions and embedded PNG, JPEG and TIFF images imported. Styles, task behavior and connection geometry remain in the original file."
                    )
                }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(model.root, expectedRoot) else { return }
                model.message = error.localizedDescription
            }
        }
    }

    private func importMindNodeIntoWorkspace() {
        guard mindMapImportTask == nil,
              let destination = mindMapImportDestination(),
              let expectedRoot = model.root?.standardizedFileURL else { return }
        let panel = NSOpenPanel()
        panel.title = language.text("Import MindNode Document")
        panel.message = language.text(
            "Select a MindNode Next package or a MindNode Classic package or single-file document. Node titles, notes and supported PNG images or PDF attachments become editable Markdown; the source stays unchanged."
        )
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let expectedDestination = destination.standardizedFileURL
        let sourceName = url.deletingPathExtension().lastPathComponent
        mindMapImportTask = Task { @MainActor in
            defer { mindMapImportTask = nil }
            do {
                let imported = try await withMindMapImportSourceAccess(to: url) {
                    try await Task.detached(priority: .userInitiated) {
                        try MindNodePackage.importDocument(from: url)
                    }.value
                }
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(model.root, expectedRoot) else { return }
                if await finishMindMapImport(
                    markdown: imported.markdown,
                    name: sourceName,
                    images: imported.images,
                    pdfs: imported.pdfs,
                    destination: expectedDestination
                ) {
                    model.message = language.text(
                        "MindNode topics, notes and supported PDF attachments imported. Images and PDFs are copied into the new note; original layout, styling, tasks and cross-connections remain in the source."
                    )
                }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(model.root, expectedRoot) else { return }
                model.message = error.localizedDescription
            }
        }
    }

    private func importOPMLIntoWorkspace() {
        guard mindMapImportTask == nil,
              let destination = mindMapImportDestination(),
              let expectedRoot = model.root?.standardizedFileURL else { return }
        let panel = NSOpenPanel()
        panel.title = language.text("Import Mind Map from OPML")
        panel.allowedContentTypes = [UTType(filenameExtension: "opml") ?? .xml]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let expectedDestination = destination.standardizedFileURL
        let sourceName = url.deletingPathExtension().lastPathComponent
        mindMapImportTask = Task { @MainActor in
            defer { mindMapImportTask = nil }
            do {
                let markdown = try await withMindMapImportSourceAccess(to: url) {
                    try await Task.detached(priority: .userInitiated) {
                        try MindMapInterchange.importOPML(from: url)
                    }.value
                }
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(model.root, expectedRoot) else { return }
                _ = await finishMindMapImport(
                    markdown: markdown,
                    name: sourceName,
                    destination: expectedDestination
                )
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(model.root, expectedRoot) else { return }
                model.message = error.localizedDescription
            }
        }
    }

    private func rebuildQuickOpenMatches(preserveSelection: Bool = true) {
        let selectedID = preserveSelection && quickOpenMatches.indices.contains(quickOpenIndex)
            ? quickOpenMatches[quickOpenIndex].id
            : nil
        let matches = NoteTreePresentation.quickOpen(quickOpenEntries, query: quickOpenQuery)
        if pdfCaptureRequest != nil || mindMapLinkNodeID != nil || linkRepairRequest != nil {
            quickOpenMatches = matches.filter { item in
                guard !item.isFolder else { return false }
                if linkRepairRequest != nil {
                    return item.isMarkdown || item.isPDF
                }
                guard item.isMarkdown else { return false }
                if mindMapLinkNodeID != nil, let selected = model.selected,
                   item.url.standardizedFileURL == selected.standardizedFileURL {
                    return false
                }
                return true
            }
        } else {
            quickOpenMatches = matches
        }
        if !preserveSelection {
            quickOpenIndex = 0
        } else if let selectedID,
                  let preservedIndex = quickOpenMatches.firstIndex(where: { $0.id == selectedID }) {
            quickOpenIndex = preservedIndex
        } else {
            quickOpenIndex = quickOpenMatches.isEmpty
                ? 0
                : min(quickOpenIndex, quickOpenMatches.count - 1)
        }
        if quickOpenMatches.indices.contains(quickOpenIndex) {
            model.prefetchFile(quickOpenMatches[quickOpenIndex].url)
        }
    }

    private func requestGlobalQuickOpenIndexIfNeeded() {
        guard showingQuickOpen,
              !quickOpenQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !model.indexingFiles else { return }

        if !model.globalFileIndexReady {
            model.prepareGlobalFileIndex()
            return
        }

        // Keep the cached full-vault index fast for normal searches. A zero-result
        // query is the only signal that an external/iCloud mutation may have made
        // the snapshot stale, and each picker session gets at most one fallback scan.
        guard quickOpenMatches.isEmpty, !quickOpenFallbackRescanRequested else { return }
        quickOpenFallbackRescanRequested = true
        model.refreshGlobalFileIndex()
    }

    private var commandPaletteItems: [LeafspanCommandPaletteItem] {
        var items: [LeafspanCommandPaletteItem] = []

        if model.navigationHistory.canGoBack && !model.loadingNote {
            items.append(.init(
                id: .back,
                title: language.text("Back") + (model.navigationHistory.backName.map { " · " + $0 } ?? ""),
                symbol: "chevron.left",
                shortcut: "⌘[",
                keywords: ["back", "history", "previous", "返回", "后退"]
            ))
        }
        if model.navigationHistory.canGoForward && !model.loadingNote {
            items.append(.init(
                id: .forward,
                title: language.text("Forward") + (model.navigationHistory.forwardName.map { " · " + $0 } ?? ""),
                symbol: "chevron.right",
                shortcut: "⌘]",
                keywords: ["forward", "history", "next", "前进"]
            ))
        }

        items.append(contentsOf: [
            .init(
                id: .globalSearch,
                title: language.text("Global Search…"),
                symbol: "magnifyingglass.circle",
                shortcut: nil,
                keywords: ["global search", "all workspaces", "search everywhere", "全局搜索"]
            ),
            .init(
                id: .settings,
                title: language.text("Settings…"),
                symbol: "gearshape",
                shortcut: "⌘,",
                keywords: ["settings", "preferences", "设置", "偏好"]
            ),
            .init(
                id: .addWorkspace,
                title: language.text("Add Workspace…"),
                symbol: "folder.badge.plus",
                shortcut: "⌘O",
                keywords: ["workspace", "add workspace", "open folder", "工作区", "文件夹"]
            ),
            .init(
                id: .toggleMarkdownToolbar,
                title: language.text(showMarkdownToolbar ? "Hide Markdown Toolbar" : "Show Markdown Toolbar"),
                symbol: "textformat",
                shortcut: nil,
                keywords: ["markdown toolbar", "formatting toolbar", "工具栏", "格式"]
            ),
        ])
        if model.selected != nil && model.root != nil { items.append(.init(id: .versionHistory, title: language.text("Version History…"), symbol: "clock.arrow.circlepath", shortcut: nil, keywords: ["version history", "snapshot", "restore", "backup", "版本历史", "快照", "恢复"])) }
        if model.root != nil { items.append(.init(id: .recentlyDeleted, title: language.localized(en: "Recently Deleted…", zh: "最近删除…", ja: "最近削除した項目…"), symbol: "trash", shortcut: nil, keywords: ["recently deleted", "trash", "restore", "recover", "最近删除", "废纸篓", "回收站", "恢复", "ゴミ箱"])) }
        items.append(contentsOf: [
            .init(
                id: .newNote,
                title: language.text("New Note"),
                symbol: "square.and.pencil",
                shortcut: "⌘N",
                keywords: ["new note", "create note", "笔记"]
            ),
            .init(
                id: .newFolder,
                title: language.text("New Folder…"),
                symbol: "folder.badge.plus",
                shortcut: "⇧⌘N",
                keywords: ["new folder", "create folder", "文件夹"]
            ),
            .init(
                id: .newMindMap,
                title: language.text("New Mind Map"),
                symbol: "point.3.connected.trianglepath.dotted",
                shortcut: "⌥⌘N",
                keywords: ["new mind map", "mindmap", "导图"],
                showsProBadge: purchases.shouldShowBadge(for: .mindMap)
            ),
            .init(
                id: .newWhiteboard,
                title: language.text("New Whiteboard"),
                symbol: "pencil.and.scribble",
                shortcut: "⌥⌘W",
                keywords: ["new whiteboard", "flowchart", "leafnote", "白板", "流程图"],
                showsProBadge: purchases.shouldShowBadge(for: .whiteboardStudio)
            )
        ])

        if model.root != nil {
            items.append(.init(
                id: .quickOpen,
                title: language.text("Quick Open…"),
                symbol: "magnifyingglass",
                shortcut: "⌘P",
                keywords: ["quick open", "file", "open", "文件"]
            ))
            items.append(.init(
                id: .searchWorkspace,
                title: language.text("Search Workspace"),
                symbol: "text.magnifyingglass",
                shortcut: "⇧⌘F",
                keywords: ["search workspace", "search notes", "搜索"]
            ))
        }

        let activeMarkdown = model.hasActiveMarkdownDocument
            && model.externalBody == nil
            && !model.isTransientExternalDocument

        if activeMarkdown {
            items.append(.init(
                id: .saveMarkdown,
                title: language.text(model.isAnonymousDraft ? "Save As…" : "Save Markdown"),
                symbol: "square.and.arrow.down",
                shortcut: "⌘S",
                keywords: ["save", "markdown", "保存"]
            ))

            if !isLivePreviewEngine {
                items.append(.init(id: .readMode, title: language.text("Switch to Read"), symbol: "book", shortcut: "⌘3", keywords: ["read", "preview", "阅读"]))
                if model.previewPDF == nil {
                    items.append(.init(id: .splitMode, title: language.text("Switch to Split"), symbol: "rectangle.lefthalf.inset.filled", shortcut: "⌘2", keywords: ["split", "editor preview", "side by side", "分屏", "并排"]))
                }
                items.append(.init(id: .editMode, title: language.text("Switch to Edit"), symbol: "square.and.pencil", shortcut: "⌘1", keywords: ["edit", "markdown", "编辑"]))
            }

            if model.previewImage == nil {
                items.append(.init(
                    id: .mindMap,
                    title: language.text("Mind Map"),
                    symbol: "point.3.connected.trianglepath.dotted",
                    shortcut: "⌥⌘M",
                    keywords: ["mind map", "mindmap", "导图"],
                    showsProBadge: purchases.shouldShowBadge(for: .mindMap)
                ))
            }
        }

        if model.previewPDF != nil || activeMarkdown {
            items.append(.init(
                id: .findCurrentFile,
                title: language.text("Find in Current File"),
                symbol: "magnifyingglass",
                shortcut: "⌘F",
                keywords: ["find", "current file", "查找"]
            ))
            if hasPrimaryInspectorContent {
                items.append(.init(
                    id: .outline,
                    title: language.text(showingMindMap ? "Toggle Node Details" : "Toggle Document Outline"),
                    symbol: showingMindMap ? "info.circle" : "list.bullet.indent",
                    shortcut: "⇧⌘O",
                    keywords: ["outline", "document outline", "node details", "大纲", "节点详情"]
                ))
            }
            items.append(.init(
                id: .relationships,
                title: language.text("Toggle Relationships"),
                symbol: "link",
                shortcut: "⇧⌘L",
                keywords: ["relationships", "backlinks", "links", "关联", "反向链接"],
                showsProBadge: purchases.shouldShowBadge(for: .relationships)
            ))
        }

        if activeMarkdownExportPayload() != nil || model.previewPDF != nil || (activePane == .secondary && model.secondaryPaneHasPDF) {
            items.append(MacMarkdownExportDispatcher.commandPaletteItem(language))
        }

        if model.transientExternalURL != nil
            || model.selected != nil
            || model.previewPDF != nil
            || model.previewImage != nil
            || model.previewLeafnote != nil
            || model.previewSource?.localFileURL != nil {
            items.append(.init(
                id: .revealCurrentFile,
                title: language.text("Reveal Current File"),
                symbol: "scope",
                shortcut: "⌥F1",
                keywords: ["reveal", "finder", "file", "定位"]
            ))
        }

        return items
    }

    private func performCommandPalette(_ command: LeafspanCommandPaletteID) {
        showingCommandPalette = false
        Task { @MainActor in
            await Task.yield()
            switch command {
            case .newNote:
                beginNewNote()
            case .newFolder:
                beginNewFolderInPreferredLocation()
            case .newMindMap:
                beginNewMindMap()
            case .newWhiteboard:
                beginNewWhiteboard()
            case .addWorkspace:
                model.chooseWorkspace()
            case .quickOpen:
                openQuickPicker()
            case .searchWorkspace:
                focusKnowledgeSearch()
            case .findCurrentFile:
                findInCurrentFile()
            case .saveMarkdown:
                _ = await model.saveAsync()
            case .readMode:
                switchReadingMode(to: .read)
            case .splitMode:
                switchReadingMode(to: .split)
            case .editMode:
                switchReadingMode(to: .edit)
            case .mindMap:
                if ProAccess.allows(.mindMap, unlocked: purchases.unlocked) {
                    setMindMapVisible(true)
                } else {
                    presentProPaywall(.mindMap)
                }
            case .outline:
                toggleOutline()
            case .relationships:
                toggleRelationships()
            case .revealCurrentFile:
                revealCurrentFile(nil)
            case .back:
                model.navigateBack()
            case .forward:
                model.navigateForward()
            case .globalSearch:
                GlobalSearchController.shared.present()
            case .settings:
                openSettings()
            case .toggleMarkdownToolbar:
                showMarkdownToolbar.toggle()
            case .versionHistory:
                if model.selected != nil && model.root != nil {
                    showingVersionHistory = true
                }
            case .recentlyDeleted:
                if model.root != nil { showingRecentlyDeleted = true }
            case .exportCenter:
                openActiveExportCenter()
            }
        }
    }

    private func openActiveExportCenter() {
        if activeMarkdownExportPayload() != nil {
            showingMarkdownExportCenter = true
        } else if model.previewPDF != nil || (activePane == .secondary && model.secondaryPaneHasPDF) {
            NotificationCenter.default.post(name: NotesMenuEvent.showPDFExportCenter, object: nil)
        }
    }

    private func prepareQuickOpenPresentation() {
        quickOpenFallbackRescanRequested = false
        quickOpenEntries = model.globalFileIndexReady
            ? model.globalQuickOpenEntries
            : localQuickOpenEntries(model.files)
        // A fresh picker always starts at the best-ranked result. Keeping the
        // previous session's first item by identity can move selection down after
        // the index projection changes, which also auto-scrolls the list downward.
        rebuildQuickOpenMatches(preserveSelection: false)
        // Opening the picker itself must not recurse through a large/iCloud vault.
        // Current/recent/local entries are ready immediately; the complete utility
        // scan begins only after a non-empty query expresses full-library intent.
        showingQuickOpen = true
    }

    private func resetMindMapLinkState() {
        mindMapLinkNodeID = nil
        mindMapLinkSectionMode = false
        mindMapSectionTarget = nil
        mindMapSectionHeadings = []
        loadingMindMapSectionHeadings = false
    }

    private func openQuickPicker() {
        pdfCaptureTask?.cancel()
        pdfCaptureTask = nil
        linkRepairRequest = nil
        pdfCaptureRequest = nil
        pdfCaptureCommentary = ""
        quickOpenTargetPane = nil
        resetMindMapLinkState()
        quickOpenQuery = ""
        quickOpenIndex = 0
        prepareQuickOpenPresentation()
    }

    private func openQuickPickerForPane(_ slot: WorkbenchSlot) {
        openQuickPicker()
        quickOpenTargetPane = slot
    }

    private func openQuickPickerForSecondaryPane() {
        openQuickPickerForPane(.secondary)
    }

    private var currentPrimaryURL: URL? {
        model.previewLeafnote ?? model.previewImage ?? model.previewPDF ?? model.selected
    }

    private var currentPrimaryTitle: String {
        if let leafnote = model.previewLeafnote {
            return leafnote.deletingPathExtension().lastPathComponent
        }
        if let image = model.previewImage {
            return image.lastPathComponent
        }
        if let pdf = model.previewPDF {
            return pdf.lastPathComponent
        }
        if let selected = model.selected, ["md", "markdown"].contains(selected.pathExtension.lowercased()) {
            return selected.deletingPathExtension().lastPathComponent
        }
        return model.title
    }

    private var currentPrimaryIconName: String {
        if model.previewLeafnote != nil { return "pencil.and.scribble" }
        if model.previewImage != nil { return "photo" }
        if model.previewPDF != nil { return "doc.richtext" }
        if showingMindMap { return "point.3.connected.trianglepath.dotted" }
        return "doc.text"
    }

    private var allOpenableWorkspaceItems: [NoteItem] {
        var result: [NoteItem] = []
        func walk(_ items: [NoteItem]) {
            for item in items {
                if let children = item.children {
                    walk(children)
                } else if WorkspaceFiles.opensInsideLeafspan(item.url) {
                    result.append(item)
                }
            }
        }
        walk(model.files)
        return result
    }

    private var isAnySplitActive: Bool {
        if secondaryPane != nil { return true }
        if model.previewPDF != nil && model.selected != nil { return true }
        if showingMindMap && showingMindMapSourcePane { return true }
        if model.hasActiveMarkdownDocument && !showingMindMap && model.previewPDF == nil && mode == .split {
            return true
        }
        return false
    }

    private func openEmptySecondaryPane() {
        if mode == .split {
            switchReadingMode(to: .read)
        }
        if showingMindMapSourcePane {
            showingMindMapSourcePane = false
        }
        secondaryPane = .emptyPicker
        activePane = .secondary
        syncSplitScrollEnabled()
    }

    private func openInSplitPane(_ targetURL: URL) {
        guard WorkspaceFiles.opensInsideLeafspan(targetURL) else {
            model.openFile(targetURL)
            return
        }
        let stdTarget = targetURL.standardizedFileURL
        if currentPrimaryURL == nil {
            activePane = .primary
            model.openFile(stdTarget)
            return
        }
        if currentPrimaryURL?.standardizedFileURL == stdTarget {
            activePane = .primary
            return
        }
        openSecondaryFile(stdTarget)
    }

    private func openTwoFilesSideBySide(_ first: URL, _ second: URL) {
        let firstStd = first.standardizedFileURL
        let secondStd = second.standardizedFileURL
        multiSelectedSidebarURLs.removeAll()
        if mode == .split {
            switchReadingMode(to: .read)
        }
        showingMindMap = false
        showingMindMapSourcePane = false
        model.openFile(firstStd)
        if firstStd != secondStd {
            openSecondaryFile(secondStd)
            activePane = .primary
        } else {
            closeSecondaryNote()
        }
    }

    private func toggleSidebarMultiSelect(_ url: URL) {
        guard WorkspaceFiles.opensInsideLeafspan(url) else { return }
        let std = url.standardizedFileURL
        if multiSelectedSidebarURLs.isEmpty,
           let primary = currentPrimaryURL?.standardizedFileURL,
           primary != std,
           WorkspaceFiles.opensInsideLeafspan(primary) {
            multiSelectedSidebarURLs = [primary, std]
            return
        }
        if let idx = multiSelectedSidebarURLs.firstIndex(where: { $0.standardizedFileURL == std }) {
            multiSelectedSidebarURLs.remove(at: idx)
        } else {
            multiSelectedSidebarURLs.append(std)
        }
    }

    private func openFromSidebar(_ targetURL: URL) {
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.command) {
            toggleSidebarMultiSelect(targetURL)
            return
        }
        if !multiSelectedSidebarURLs.isEmpty {
            multiSelectedSidebarURLs.removeAll()
        }
        if modifiers.contains(.option) {
            openInSplitPane(targetURL)
            return
        }
        if secondaryPane != nil && activePane == .secondary {
            if WorkspaceFiles.opensInsideLeafspan(targetURL) {
                openSecondaryFile(targetURL)
                return
            }
        }
        activePane = .primary
        model.openFile(targetURL)
    }

    private func closeActiveSplit() {
        if secondaryPane != nil {
            guard closeSecondaryNoteIfConfirmed() else { return }
        }
        if model.previewPDF != nil && model.selected != nil {
            model.closeStudyNote()
        }
        if showingMindMap && showingMindMapSourcePane {
            showingMindMapSourcePane = false
        }
        if mode == .split {
            switchReadingMode(to: .read)
        }
        activePane = .primary
    }

    private func toggleUnifiedSplit() {
        if isAnySplitActive {
            closeActiveSplit()
            return
        }
        if model.root != nil {
            openEmptySecondaryPane()
        }
    }

    private var workspaceTemplates: [LeafspanNoteTemplate] {
        guard let root = model.root else { return [] }
        return LeafspanTemplateKit.discoverTemplates(in: root)
    }

    private func createNoteFromTemplateInWorkspace(_ template: LeafspanNoteTemplate) {
        guard let root = model.root else {
            model.chooseWorkspace()
            return
        }
        let targetDir: URL
        if let selected = model.selected {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: selected.path, isDirectory: &isDir), isDir.boolValue {
                targetDir = selected
            } else {
                targetDir = selected.deletingLastPathComponent()
            }
        } else {
            targetDir = root
        }
        do {
            let createdURL = try LeafspanTemplateKit.createNote(
                from: template,
                in: targetDir,
                workspaceRoot: root,
                title: template.name
            )
            model.refresh()
            sidebarTab = .notes
            showingMindMap = false
            setReadingMode(.edit)
            model.openFile(createdURL)
        } catch {
            model.message = error.localizedDescription
        }
    }

    private func seedStarterTemplatesInWorkspace() {
        guard let root = model.root else {
            model.chooseWorkspace()
            return
        }
        do {
            _ = try LeafspanTemplateKit.seedStarterTemplates(in: root, language: language.studyLanguage)
            let folder = LeafspanTemplateKit.templatesDirectory(in: root)
            expandedFolderPaths.insert(folder.standardizedFileURL.path)
            model.refresh()
            model.message = WorkspaceChromeCopy.seededStarterTemplatesMessage(language)
        } catch {
            model.message = error.localizedDescription
        }
    }

    private func createStarterGuideInWorkspace() {
        LeafspanOnboardingKit.createStarterGuideInWorkspace(model: model, language: language) { result in
            expandedFolderPaths.insert(result.folderURL.standardizedFileURL.path)
            sidebarTab = .notes
            showingMindMap = false
            setReadingMode(.read)
        }
    }

    private func beginMindMapLink(nodeID: Int, section: Bool = false) {
        guard model.selected != nil else {
            if model.isAnonymousDraft {
                model.message = language.text("Save the mind map before using note links or source navigation.")
            }
            return
        }
        pdfCaptureTask?.cancel()
        pdfCaptureTask = nil
        linkRepairRequest = nil
        pdfCaptureRequest = nil
        pdfCaptureCommentary = ""
        mindMapLinkNodeID = nodeID
        mindMapLinkSectionMode = section
        mindMapSectionTarget = nil
        mindMapSectionHeadings = []
        loadingMindMapSectionHeadings = false
        quickOpenQuery = ""
        quickOpenIndex = 0
        prepareQuickOpenPresentation()
    }

    private func beginPDFCapture(
        pdf: URL,
        page: Int,
        selectedText: String?,
        anchor: PDFSourceAnchor?
    ) {
        pdfCaptureTask?.cancel()
        pdfCaptureTask = nil
        linkRepairRequest = nil
        resetMindMapLinkState()
        let normalizedSelectedText = selectedText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectionWasUnanchored: Bool
        if let normalizedSelectedText, !normalizedSelectedText.isEmpty {
            selectionWasUnanchored = anchor.map {
                $0.page == page && $0.matches(text: normalizedSelectedText)
            } != true
        } else {
            selectionWasUnanchored = false
        }
        pdfCaptureRequest = PDFCaptureRequest(
            pdf: pdf,
            page: page,
            selectedText: normalizedSelectedText,
            anchor: selectionWasUnanchored ? nil : anchor,
            selectionWasUnanchored: selectionWasUnanchored
        )
        pdfCaptureCommentary = ""
        let pdfBaseName = pdf.deletingPathExtension().lastPathComponent
        pdfCaptureCreatesNewNote = (model.selected == nil || model.externalBody != nil) && model.backlinks.isEmpty
        pdfCaptureNewNoteTitle = language.localized(
            en: "\(pdfBaseName) Notes",
            zh: "\(pdfBaseName) · 笔记",
            ja: "\(pdfBaseName) ノート"
        )
        if model.root != nil && !model.isTransientExternalDocument {
            model.loadRelationships()
        }
        quickOpenQuery = ""
        quickOpenIndex = 0
        prepareQuickOpenPresentation()
    }

    private func beginLinkRepair(_ target: String) {
        guard let source = model.selected, model.externalBody == nil,
              model.previewPDF == nil else {
            if model.isAnonymousDraft {
                model.message = language.text("Save the mind map before using note links or source navigation.")
            }
            return
        }
        pdfCaptureTask?.cancel()
        pdfCaptureTask = nil
        showingBacklinks = false
        resetMindMapLinkState()
        pdfCaptureRequest = nil
        model.message = nil
        linkRepairRequest = (source, target, model.draftRevision)
        // Prior filename only seeds search. The user selects the new authority.
        let path = String(target.split(separator: "#", maxSplits: 1).first ?? "")
        let decoded = path.removingPercentEncoding ?? path
        quickOpenQuery = URL(fileURLWithPath: decoded).deletingPathExtension().lastPathComponent
        quickOpenIndex = 0
        prepareQuickOpenPresentation()
    }

    private func closeQuickPicker() {
        pdfCaptureTask?.cancel()
        pdfCaptureTask = nil
        showingQuickOpen = false
        linkRepairRequest = nil
        quickOpenMatches = []
        quickOpenFallbackRescanRequested = false
        pdfCaptureRequest = nil
        pdfCaptureCommentary = ""
        resetMindMapLinkState()
    }

    private func savePDFCapture(to studyNote: URL) {
        guard pdfCaptureTask == nil, let capture = pdfCaptureRequest else { return }
        let commentary = pdfCaptureCommentary
        pdfCaptureTask = Task { @MainActor in
            let saved = await model.appendPDFReference(
                pdf: capture.pdf,
                page: capture.page,
                commentary: commentary,
                selectedText: capture.selectedText,
                anchor: capture.anchor,
                to: studyNote
            )
            // A cancelled picker or a newer capture must not let this task
            // clear the newer task or navigate after its request was replaced.
            guard pdfCaptureRequest?.id == capture.id else { return }
            pdfCaptureTask = nil
            guard !Task.isCancelled, saved else { return }

            closeQuickPicker()
            showingMindMap = false
            showingMindMapSourcePane = false
            // In narrow windows, show the citation in the note immediately.
            compactStudyShowsStudyPane = true
            pendingMarkdownReveal = MarkdownEditorRevealRequest(
                note: studyNote.standardizedFileURL,
                target: .end,
                keepsMindMapVisible: false
            )
            pendingEditorFocus = studyNote
            model.openStudyNote(studyNote)
            if model.selected == studyNote {
                pendingEditorFocus = nil
                if mode != .read {
                    Task { @MainActor in
                        await Task.yield()
                        applyPendingMarkdownReveal()
                    }
                }
            }
        }
    }

    private func refreshPDFBacklinksIfSaved() {
        // Direct PDF capture saves synchronously; editor changes refresh only
        // after autosave. Never rescan the workspace for each keystroke.
        guard showingBacklinks, model.previewPDF != nil,
              !model.loadingNote, !model.isDirty else { return }
        refreshInspectedRelationships()
    }

    private func openBacklinkLocation(
        _ backlink: NoteBacklink,
        location: NoteBacklinkLocation
    ) {
        let source = backlink.source.standardizedFileURL
        guard WorkspaceFiles.fileStamp(source) == backlink.sourceStamp,
              !(model.selected?.standardizedFileURL == source && model.isDirty) else {
            model.message = language.text("Link target not available in this directory.")
            return
        }

        showingBacklinks = false
        pendingBacklinkNote = source
        pendingBacklinkLine = location.lineIndex
        pendingBacklinkStamp = backlink.sourceStamp
        if model.previewPDF != nil {
            model.openStudyNote(source)
        } else {
            model.openFile(source)
        }

        if model.selected?.standardizedFileURL != source, !model.loadingNote {
            pendingBacklinkNote = nil
            pendingBacklinkLine = nil
            pendingBacklinkStamp = nil
            return
        }

        if model.selected?.standardizedFileURL == source, !model.loadingNote {
            pendingBacklinkNote = nil
            pendingBacklinkLine = nil
            pendingBacklinkStamp = nil
            guard WorkspaceFiles.fileStamp(source) == backlink.sourceStamp else {
                model.message = language.text("Link target not available in this directory.")
                return
            }
            revealMarkdownLineIndex(location.lineIndex)
        }
    }

    private func openQuickMatch(_ item: NoteItem) {
        // The cached full-vault index can outlive an external/iCloud rename.
        // Do not dismiss Quick Open or navigate to a vanished path; refresh
        // its one existing index, at most once per picker session.
        guard FileManager.default.fileExists(atPath: item.url.path) else {
            if !quickOpenFallbackRescanRequested && !model.indexingFiles {
                quickOpenFallbackRescanRequested = true
                model.refreshGlobalFileIndex()
            }
            return
        }
        if let request = linkRepairRequest {
            // Never mutate a different document or a draft that changed while
            // the picker was open. Repair is a source-scoped user action.
            guard model.selected?.standardizedFileURL == request.source.standardizedFileURL,
                  model.draftRevision == request.revision,
                  !model.loadingNote else {
                closeQuickPicker()
                model.message = language.text("Note changed while choosing a replacement. Try again.")
                return
            }
            guard let root = model.root,
                  let canonicalTarget = WorkspaceFiles.canonicalLinkTarget(for: item.url, in: root)
            else {
                model.message = language.text("Link target not available in this directory.")
                return
            }
            let oldPath = String(request.target.split(
                separator: "#",
                maxSplits: 1,
                omittingEmptySubsequences: false
            ).first ?? "")
            let oldFragment = request.target.firstIndex(of: "#").map {
                String(request.target[$0...])
            } ?? ""
            let preservePDFFRagment = item.isPDF
                && URL(fileURLWithPath: oldPath).pathExtension.lowercased() == "pdf"
                && PDFPageReference.page(
                    from: URL(string: request.target) ?? URL(fileURLWithPath: request.target)
                ) != nil
            let newTarget = canonicalTarget + (preservePDFFRagment ? oldFragment : "")
            guard let updated = MindMapOutline.retargetLinks(
                    in: model.draft, from: request.target, to: newTarget
                  ) else {
                model.message = language.text("Link target not available in this directory.")
                return
            }
            model.draft = updated
            closeQuickPicker()
            model.message = nil
            return
        }
        if let nodeID = mindMapLinkNodeID {
            if mindMapLinkSectionMode {
                prepareMindMapSectionTarget(nodeID: nodeID, target: item.url)
            } else {
                connectMindMapNode(nodeID, to: item.url)
            }
            return
        }
        if pdfCaptureRequest != nil {
            savePDFCapture(to: item.url)
            return
        }
        if let targetSlot = quickOpenTargetPane {
            quickOpenTargetPane = nil
            closeQuickPicker()
            switch targetSlot {
            case .primary:
                activePane = .primary
                model.openFile(item.url)
            case .secondary:
                openInSplitPane(item.url)
            }
            return
        }
        closeQuickPicker()
        if secondaryPane != nil && activePane == .secondary && WorkspaceFiles.opensInsideLeafspan(item.url) {
            openSecondaryFile(item.url)
        } else {
            activePane = .primary
            model.openFile(item.url)
        }
    }

    private func connectMindMapNode(_ nodeID: Int, to target: URL, heading: String? = nil) {
        guard let root = model.root,
              let selected = model.selected,
              target.standardizedFileURL != selected.standardizedFileURL
        else {
            model.message = AppLanguage.current.text("Link target not available in this directory.")
            return
        }

        let wikiTarget: String?
        if let heading {
            wikiTarget = WorkspaceFiles.canonicalWikiTarget(for: target, in: root, heading: heading)
        } else {
            wikiTarget = WorkspaceFiles.canonicalWikiTarget(for: target, in: root)
        }
        let noteName = target.deletingPathExtension().lastPathComponent
        let label = heading.map { "\(noteName) · \($0)" } ?? noteName
        guard let wikiTarget,
              let updated = MindMapOutline.appendWikiLink(
                in: model.draft,
                nodeID: nodeID,
                target: wikiTarget,
                label: label
              )
        else {
            model.message = AppLanguage.current.text("Link target not available in this directory.")
            return
        }

        model.draft = updated
        mindMapSelectionLine = nodeID
        closeQuickPicker()
        model.message = nil
    }

    @MainActor
    private func createLinkedNoteFromMindMap(nodeID: Int) async {
        guard let root = model.root,
              let sourceNote = model.selected?.standardizedFileURL,
              sourceNote.pathExtension.lowercased() == "md"
                || sourceNote.pathExtension.lowercased() == "markdown"
        else {
            model.message = language.text(model.isAnonymousDraft
                ? "Save the mind map before using note links or source navigation."
                : "Could not create a linked note from this node.")
            return
        }

        if model.isDirty {
            guard await model.saveAsync(), !model.isDirty,
                  model.selected?.standardizedFileURL == sourceNote else { return }
        }

        guard let node = MindMapOutline.nodes(in: model.draft).first(where: { $0.id == nodeID }) else {
            model.message = language.text("Could not create a linked note from this node.")
            return
        }
        let title = MindMapOutline.presentation(for: node.title).title
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = sourceNote.deletingLastPathComponent()
        guard !title.isEmpty,
              let filename = WorkspaceFiles.nextAvailableNoteName(basedOn: title, in: folder)
        else {
            model.message = language.text("Could not create a linked note from this node.")
            return
        }

        let target = folder.appendingPathComponent(filename).standardizedFileURL
        guard let wikiTarget = WorkspaceFiles.canonicalWikiTarget(for: target, in: root),
              let updated = MindMapOutline.appendWikiLink(
                in: model.draft,
                nodeID: nodeID,
                target: wikiTarget,
                label: title
              )
        else {
            model.message = language.text("Could not create a linked note from this node.")
            return
        }

        let linkedNoteContent = "# \(title)\n\n"
        guard let created = model.newNote(
            named: filename,
            in: folder,
            initialContent: linkedNoteContent,
            activateAfterCreation: false
        ) else { return }

        let sourceBeforeLink = model.draft
        model.draft = updated
        let linkSaved = await model.saveAsync()
        mindMapSelectionLine = nodeID
        guard linkSaved, !model.isDirty,
              model.selected?.standardizedFileURL == sourceNote else {
            let rolledBack = model.rollbackNewNoteIfUnchanged(
                created,
                expectedContent: linkedNoteContent
            )
            model.draft = sourceBeforeLink
            model.message = rolledBack
                ? language.text("Could not save the link, so the new note was not kept.")
                : language.text("Could not save the link. The new note changed before rollback; review both notes.")
            return
        }
        model.message = "\(language.text("Created linked note")): \(created.deletingPathExtension().lastPathComponent)"
    }

    private func prepareMindMapSectionTarget(nodeID: Int, target: URL) {
        guard let root = model.root else { return }
        let expectedTarget = target.standardizedFileURL
        mindMapSectionTarget = expectedTarget
        mindMapSectionHeadings = []
        loadingMindMapSectionHeadings = true
        quickOpenFocused = false

        Task { @MainActor in
            let headings = await Task.detached(priority: .userInitiated) {
                WorkspaceFiles.linkableMarkdownHeadings(at: expectedTarget, in: root)
            }.value
            guard mindMapLinkNodeID == nodeID,
                  mindMapLinkSectionMode,
                  mindMapSectionTarget?.standardizedFileURL == expectedTarget else { return }

            loadingMindMapSectionHeadings = false
            guard let headings else {
                model.message = language.text("Could not read headings from this note.")
                return
            }
            model.message = nil
            mindMapSectionHeadings = headings
        }
    }

    private func backToMindMapLinkTargetPicker() {
        mindMapSectionTarget = nil
        mindMapSectionHeadings = []
        loadingMindMapSectionHeadings = false
        quickOpenQuery = ""
        quickOpenIndex = 0
        rebuildQuickOpenMatches()
        Task { @MainActor in
            await Task.yield()
            quickOpenFocused = true
        }
    }

    private func createNoteFromPDFCapture() {
        guard pdfCaptureTask == nil,
              let capture = pdfCaptureRequest,
              let created = model.createNoteFromPDFCapture(
                pdf: capture.pdf,
                page: capture.page,
                commentary: pdfCaptureCommentary,
                selectedText: capture.selectedText,
                anchor: capture.anchor,
                customTitle: pdfCaptureNewNoteTitle,
                destinationFolder: capture.pdf.deletingLastPathComponent(),
                useReferenceStyle: true
              ) else { return }

        closeQuickPicker()
        showingMindMap = false
        showingMindMapSourcePane = false
        compactStudyShowsStudyPane = true
        pendingMarkdownReveal = MarkdownEditorRevealRequest(
            note: created.standardizedFileURL,
            target: .end,
            keepsMindMapVisible: false
        )
        pendingEditorFocus = created
        setReadingMode(.edit, identity: created.path)
    }

    @ViewBuilder
    private var quickOpenSheet: some View {
        if let target = mindMapSectionTarget, let nodeID = mindMapLinkNodeID {
            mindMapSectionPicker(nodeID: nodeID, target: target)
        } else {
            quickOpenFilePicker
        }
    }

    private var quickOpenFilePicker: some View {
        let matches = quickOpenMatches
        let selectedPreview = pdfCapturePreviewText
        let linkingMindMapNode = mindMapLinkNodeID != nil
        let markdownOnly = pdfCaptureRequest != nil || linkingMindMapNode
        let taskTitle = linkRepairRequest != nil
            ? "Choose replacement file"
            : (linkingMindMapNode
               ? (mindMapLinkSectionMode ? "Link selected node to section" : "Link selected node to note")
               : (pdfCaptureRequest != nil ? "Add PDF page to note" : "Quick Open…"))
        let taskSymbol = linkRepairRequest != nil
            ? "link"
            : (linkingMindMapNode
               ? "link.badge.plus"
               : (pdfCaptureRequest != nil ? "note.text.badge.plus" : "magnifyingglass"))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label(language.text(taskTitle), systemImage: taskSymbol)
                    .font(.headline)
                if let capture = pdfCaptureRequest {
                    Text("· p.\(capture.page)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Text(NotesGeometry.workspaceTitle(model.root, language: language))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, pdfCaptureRequest == nil ? 4 : 0)

            if let capture = pdfCaptureRequest {
                let destinationDir = capture.pdf.deletingLastPathComponent()
                let folderDisplay = NoteTreePresentation.quickOpenFolder(for: capture.pdf, in: model.root)
                let previewTitle = pdfCaptureNewNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "\(capture.pdf.deletingPathExtension().lastPathComponent) · p.\(capture.page)"
                    : pdfCaptureNewNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines)

                RelationshipStateInvalidationHost(state: model.relationshipState) {
                VStack(alignment: .leading, spacing: 12) {
                    // Clean 2-mode capsule switcher: never mix "Search existing" & "Create new" forms at once
                    HStack(spacing: 4) {
                        Button {
                            pdfCaptureCreatesNewNote = false
                        } label: {
                            Text(WorkspaceChromeCopy.pdfCaptureExistingNote(language))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(!pdfCaptureCreatesNewNote ? .primary : .secondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(
                                    !pdfCaptureCreatesNewNote
                                        ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.95))
                                        : Color.clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)

                        Button {
                            pdfCaptureCreatesNewNote = true
                        } label: {
                            Text(WorkspaceChromeCopy.pdfCaptureNewNote(language))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(pdfCaptureCreatesNewNote ? .primary : .secondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(
                                    pdfCaptureCreatesNewNote
                                        ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.95))
                                        : Color.clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(3)
                    .background(
                        Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045),
                        in: Capsule()
                    )

                    if let selectedPreview {
                        HStack(alignment: .top, spacing: 10) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color.accentColor.opacity(0.55))
                                .frame(width: 2.5)
                            Text(selectedPreview)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(
                            Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(language.text("Selected PDF text"))
                    }

                    if capture.selectionWasUnanchored {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(language.text(AppLanguage.pdfPageOnlySelectionWarningKey))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("pks-pdf-capture-selection-warning")
                    }

                    TextField(
                        WorkspaceChromeCopy.pdfCaptureCommentaryPlaceholder(language),
                        text: $pdfCaptureCommentary,
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(2...4)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(
                        Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            .allowsHitTesting(false)
                    }
                    .focused($pdfCaptureCommentaryFocused)
                    .accessibilityLabel(language.text("Your note"))
                    .accessibilityIdentifier("pks-pdf-capture-commentary")
                    .disabled(pdfCaptureTask != nil)

                    if pdfCaptureCreatesNewNote {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(WorkspaceChromeCopy.pdfCaptureNoteNameLabel(language))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                Image(systemName: "square.and.pencil")
                                    .symbolRenderingMode(.monochrome)
                                    .font(.system(size: 12.5, weight: .regular))
                                    .foregroundStyle(.secondary)
                                TextField(
                                    WorkspaceChromeCopy.pdfCaptureNoteNamePlaceholder(language),
                                    text: $pdfCaptureNewNoteTitle
                                )
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .onSubmit { createNoteFromPDFCapture() }
                                .disabled(pdfCaptureTask != nil)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(
                                Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.03),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                                    .allowsHitTesting(false)
                            }

                            HStack(spacing: 4) {
                                Image(systemName: "folder")
                                    .font(.system(size: 10, weight: .regular))
                                Text(WorkspaceChromeCopy.pdfCaptureSavesTo(
                                    folderDisplay: folderDisplay,
                                    previewTitle: previewTitle,
                                    language: language
                                ))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .help(destinationDir.path)

                            HStack {
                                Spacer()
                                Button(WorkspaceChromeCopy.pdfCaptureCancel(language)) {
                                    closeQuickPicker()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .keyboardShortcut(.cancelAction)
                                .disabled(pdfCaptureTask != nil)

                                Button {
                                    createNoteFromPDFCapture()
                                } label: {
                                    HStack(spacing: 5) {
                                        if pdfCaptureTask != nil {
                                            ProgressView().controlSize(.mini)
                                        }
                                        Text(WorkspaceChromeCopy.pdfCaptureCreateAndAdd(language))
                                            .font(.system(size: 12.5, weight: .medium))
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(height: 30)
                                    .background(Color.accentColor, in: Capsule())
                                    .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                                .disabled(pdfCaptureTask != nil)
                                .accessibilityIdentifier("pks-pdf-capture-new-note")
                            }
                            .padding(.top, 4)
                        }
                    } else if (model.selected != nil && model.externalBody == nil) || !model.backlinks.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                Text(WorkspaceChromeCopy.pdfCaptureQuickAddLinked(language))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                if pdfCaptureTask != nil {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .accessibilityLabel(language.text("Saving"))
                                        .accessibilityIdentifier("pks-pdf-capture-saving")
                                }
                            }
                            ScrollView(.horizontal) {
                                HStack(spacing: 8) {
                                    if let studyNote = model.selected, model.externalBody == nil {
                                        Button {
                                            savePDFCapture(to: studyNote)
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: "doc.text")
                                                    .font(.system(size: 11, weight: .regular))
                                                Text(studyNote.deletingPathExtension().lastPathComponent)
                                                    .font(.system(size: 12, weight: .medium))
                                                    .lineLimit(1)
                                            }
                                            .padding(.horizontal, 11)
                                            .frame(height: 28)
                                            .background(Color.accentColor, in: Capsule())
                                            .foregroundStyle(.white)
                                        }
                                        .buttonStyle(.plain)
                                        .help(studyNote.deletingPathExtension().lastPathComponent)
                                        .disabled(pdfCaptureTask != nil)
                                        .accessibilityIdentifier("pks-pdf-capture-current-note")
                                    }

                                    ForEach(model.backlinks.filter {
                                        $0.source.standardizedFileURL != model.selected?.standardizedFileURL
                                    }) { backlink in
                                        Button {
                                            savePDFCapture(to: backlink.source.standardizedFileURL)
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: "link")
                                                    .font(.system(size: 10.5, weight: .regular))
                                                    .foregroundStyle(.secondary)
                                                Text(backlink.title)
                                                    .font(.system(size: 12, weight: .medium))
                                                    .lineLimit(1)
                                            }
                                            .padding(.horizontal, 11)
                                            .frame(height: 28)
                                            .background(.ultraThinMaterial, in: Capsule())
                                            .overlay {
                                                Capsule()
                                                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                                                    .allowsHitTesting(false)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(pdfCaptureTask != nil)
                                    }
                                }
                            }
                            .scrollIndicators(.hidden)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, pdfCaptureCreatesNewNote ? 18 : 6)
                }
            }
            if pdfCaptureRequest == nil || !pdfCaptureCreatesNewNote {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: NotesGeometry.symbolSize, weight: .medium))
                    .frame(width: NotesGeometry.treeIconWidth)
                    .foregroundStyle(.secondary)
                TextField(
                    language.text(markdownOnly ? "Search notes…" : "Search files…"),
                    text: $quickOpenQuery
                )
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($quickOpenFocused)
                    .onSubmit {
                        guard !matches.isEmpty else { return }
                        openQuickMatch(matches[min(quickOpenIndex, matches.count - 1)])
                    }
                    .onKeyPress(.downArrow) {
                        quickOpenIndex = min(quickOpenIndex + 1, max(0, matches.count - 1))
                        if matches.indices.contains(quickOpenIndex) {
                            model.prefetchFile(matches[quickOpenIndex].url)
                        }
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        quickOpenIndex = max(0, quickOpenIndex - 1)
                        if matches.indices.contains(quickOpenIndex) {
                            model.prefetchFile(matches[quickOpenIndex].url)
                        }
                        return .handled
                    }
                    .accessibilityIdentifier("pks-quick-open-input")
                Button {
                    closeQuickPicker()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)
                .help(language.text("Cancel (Esc)"))
                .accessibilityLabel(language.text("Cancel"))
                .disabled(pdfCaptureTask != nil)
                .accessibilityIdentifier("pks-quick-open-cancel")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
            Divider()
                .opacity(0.45)
                .padding(.horizontal, 20)
            if matches.isEmpty {
                VStack(spacing: 10) {
                    if model.indexingFiles {
                        ProgressView()
                            .controlSize(.small)
                        Text(language.text("Scanning files…"))
                    } else {
                        Text(language.text(
                            linkingMindMapNode
                                ? (quickOpenQuery.isEmpty
                                   ? (mindMapLinkSectionMode
                                      ? "Choose a note to link a section."
                                      : "Choose a note to link this node.")
                                   : "No notes match your search.")
                                : (pdfCaptureRequest != nil
                                   ? (quickOpenQuery.isEmpty
                                      ? "Choose a note for this PDF page."
                                      : "No notes match your search.")
                                   : (linkRepairRequest != nil
                                      ? (quickOpenQuery.isEmpty
                                         ? "Choose a replacement Markdown or PDF file."
                                         : "No Markdown or PDF files match your search.")
                                      : (quickOpenQuery.isEmpty
                                         ? "Type a name to find a note in the current workspace."
                                         : "No files match your search.")))
                        ))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(matches.enumerated()), id: \.element.id) { i, item in
                                LeafspanHoverContainer(onHoverChanged: { if $0 { model.prefetchFile(item.url) } }) { isHovered in
                                    Button {
                                        openQuickMatch(item)
                                    } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: item.iconName)
                                                .font(.system(size: NotesGeometry.symbolSize))
                                                .foregroundStyle(.secondary)
                                                .frame(width: NotesGeometry.treeIconWidth)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(item.name)
                                                    .font(.system(
                                                        size: 14,
                                                        weight: i == quickOpenIndex ? .semibold : .regular
                                                    ))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Text(NoteTreePresentation.quickOpenFolder(for: item.url, in: model.root))
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                    .help(NoteTreePresentation.quickOpenFolder(for: item.url, in: model.root))
                                            }
                                            Spacer()
                                            if i == quickOpenIndex {
                                                Image(systemName: "return")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(.tertiary)
                                            }
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(
                                            i == quickOpenIndex
                                                ? theme.linkColor.opacity(0.12)
                                                : (isHovered
                                                   ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                                   : .clear),
                                            in: RoundedRectangle(cornerRadius: 8)
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(pdfCaptureTask != nil)
                                }
                                .id(item.id)
                                .accessibilityIdentifier("pks-quick-open-\(item.id)")
                            }
                        }
                        .padding(.leading, 8)
                        .padding(.trailing, 16)
                        .padding(.vertical, 8)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: quickOpenQuery) { _, _ in
                        guard let firstID = matches.first?.id else { return }
                        // Query changes should reveal the best-ranked result at the
                        // top. Keyboard navigation below still recenters deliberately.
                        proxy.scrollTo(firstID, anchor: .top)
                    }
                    .onChange(of: quickOpenIndex) { _, index in
                        guard matches.indices.contains(index) else { return }
                        let targetID = matches[index].id
                        if index == 0 {
                            proxy.scrollTo(targetID, anchor: .top)
                        } else {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                                proxy.scrollTo(targetID, anchor: .center)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                .frame(height: 0.5)
            HStack(spacing: 12) {
                Text("↑↓ " + language.text("Select"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                Text("↩ " + language.text("Open"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                Text("Esc " + language.text("Cancel"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                if !matches.isEmpty {
                    Text("\(matches.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 28)
            }
        }
        .frame(
            width: 560,
            height: (pdfCaptureRequest != nil && pdfCaptureCreatesNewNote)
                ? (selectedPreview == nil ? 340 : 400)
                : min(
                    620,
                    470
                        + (pdfCaptureRequest == nil ? 0 : (selectedPreview == nil ? 104 : 148))
                        + (linkingMindMapNode ? 44 : 0)
                )
        )
        .background(theme.chromeToolbarSurface(for: colorScheme))
        .onChange(of: quickOpenQuery) { _, _ in
            quickOpenIndex = 0
        }
        .onAppear {
            if pdfCaptureRequest != nil {
                pdfCaptureCommentaryFocused = true
            } else {
                quickOpenFocused = true
            }
        }
    }

    private func mindMapSectionPicker(nodeID: Int, target: URL) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    backToMindMapLinkTargetPicker()
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
                }
                .buttonStyle(.plain)
                .help(language.text("Back"))
                .accessibilityLabel(language.text("Back"))

                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("Link Section"))
                        .font(.subheadline.weight(.semibold))
                    Text(target.deletingPathExtension().lastPathComponent)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    closeQuickPicker()
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)
                .help(language.text("Cancel (Esc)"))
                .accessibilityLabel(language.text("Cancel"))
                .accessibilityIdentifier("pks-mindmap-section-picker-cancel")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().opacity(0.45)

            if loadingMindMapSectionHeadings {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(language.text("Reading headings…"))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if mindMapSectionHeadings.isEmpty {
                VStack(spacing: 12) {
                    Text(language.text("This note has no unique headings to link."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button(language.text("Link Whole Note Instead")) {
                        connectMindMapNode(nodeID, to: target)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(mindMapSectionHeadings) { heading in
                            Button {
                                connectMindMapNode(nodeID, to: target, heading: heading.title)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "number")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.tertiary)
                                        .frame(width: NotesGeometry.treeIconWidth)
                                    Text(heading.title)
                                        .font(.system(size: 14))
                                        .lineLimit(1)
                                    Spacer()
                                    Text("H\(heading.level)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.leading, CGFloat(max(0, heading.level - 1)) * 10)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("pks-mind-map-section-\(heading.id)")
                        }
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 16)
                    .padding(.vertical, 8)
                }
            }
        }
        .frame(
            width: 560,
            height: min(560, max(230, CGFloat(max(1, mindMapSectionHeadings.count)) * 44 + 92))
        )
        .background(theme.chromeToolbarSurface(for: colorScheme))
    }

    private var sidebarCategoryFilterStrip: some View {
        SidebarCategoryFilterStripView(
            categories: SidebarCategoryFilter.allCases,
            selected: sidebarCategoryFilter,
            colorScheme: colorScheme,
            label: { $0.label(language) },
            onSelect: { category in
                sidebarCategoryFilter = category
                sidebarCategoryVisibleLimit = 60
            }
        )
    }

    private func compactDraftTimestamp(_ date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        let minutes = seconds / 60
        let hours = minutes / 60
        let days = hours / 24
        let weeks = days / 7
        let months = max(1, days / 30)
        switch language.resolved {
        case .simplifiedChinese:
            if seconds < 60 { return "刚刚" }
            if minutes < 60 { return "\(minutes) 分钟前" }
            if hours < 24 { return "\(hours) 小时前" }
            if days < 14 { return "\(days) 天前" }
            if weeks < 8 { return "\(weeks) 周前" }
            return "\(months) 个月前"
        case .japanese:
            if seconds < 60 { return "たった今" }
            if minutes < 60 { return "\(minutes) 分前" }
            if hours < 24 { return "\(hours) 時間前" }
            if days < 14 { return "\(days) 日前" }
            if weeks < 8 { return "\(weeks) 週間前" }
            return "\(months) か月前"
        case .system, .english:
            if seconds < 60 { return "Just now" }
            if minutes < 60 { return "\(minutes)m ago" }
            if hours < 24 { return "\(hours)h ago" }
            if days < 14 { return "\(days)d ago" }
            if weeks < 8 { return "\(weeks)w ago" }
            return "\(months)mo ago"
        }
    }

    private func draftIconName(for draft: AnonymousDraftSummary) -> String {
        let lower = draft.title.lowercased()
        if lower.contains("mind map") || draft.title.contains("思维导图") || draft.title.contains("导图") {
            return "point.3.connected.trianglepath.dotted"
        }
        return "doc.text"
    }

    private var filteredCategoryRows: [NoteTreePresentation.Row] {
        var collected: [NoteTreePresentation.Row] = []
        func visit(_ items: [NoteItem]) {
            for item in items {
                if item.isFolder {
                    if let children = item.children { visit(children) }
                } else if sidebarCategoryFilter.matches(item) {
                    collected.append(NoteTreePresentation.Row(item: item, depth: 0))
                }
            }
        }
        visit(model.files)
        return collected
    }

    private func fileTreeRow(_ row: NoteTreePresentation.Row) -> some View {
        let stdURL = row.item.url.standardizedFileURL
        let isPrimaryOpen = currentPrimaryURL?.standardizedFileURL == stdURL
        let isSecondaryOpen = secondaryPane?.fileURL?.standardizedFileURL == stdURL
        let isMultiSelected = multiSelectedSidebarURLs.contains(where: { $0.standardizedFileURL == stdURL })
        let isPrimaryActive = isPrimaryOpen && (secondaryPane == nil || activePane == .primary)
        let isSecondaryActive = isSecondaryOpen && activePane == .secondary
        let isSelected = isPrimaryActive || isSecondaryActive || isMultiSelected
        return LeafspanHoverContainer { isHovered in
            Group {
                if !row.item.isFolder {
                    fileTreeDocumentRow(
                        row,
                        isSelected: isSelected,
                        isPrimaryOpen: isPrimaryOpen,
                        isSecondaryOpen: isSecondaryOpen,
                        isMultiSelected: isMultiSelected,
                        isHovered: isHovered
                    )
                } else {
                    fileTreeFolderRow(row, isSelected: isSelected, isHovered: isHovered)
                }
            }
            .padding(.leading, CGFloat(row.depth) * NotesGeometry.treeIndent)
            .background(
                fileTreeRowBackground(for: row, isSelected: isSelected, isHovered: isHovered),
                in: RoundedRectangle(cornerRadius: NotesGeometry.selectionCorner)
            )
            .overlay {
                if row.item.isFolder && fileDropTargetPath == row.id {
                    RoundedRectangle(cornerRadius: NotesGeometry.selectionCorner)
                        .stroke(theme.linkColor.opacity(0.75), lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .contentShape(Rectangle())
        }
        .pointingHandCursor()
        .contextMenu {
            fileActions(
                row.item.url,
                knownIsFolder: row.item.isFolder,
                knownCanManage: true,
                knownIsCloudOnly: row.item.isCloudOnly
            )
        }
        .help(row.item.url.path)
        .id(row.id)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(row.item.isFolder ? "pks-folder-\(row.item.name)" : row.item.id)
    }

    private func fileTreeFolderRow(_ row: NoteTreePresentation.Row, isSelected: Bool, isHovered: Bool) -> some View {
        HStack(spacing: 0) {
            fileTreeFolderDisclosure(row)
            fileTreeFolderIcon(row, isSelected: isSelected)
            fileTreeFolderLabel(row)
            fileTreeFolderAddButton(row, isHovered: isHovered)
        }
    }

    @ViewBuilder
    private func fileTreeFolderDisclosure(_ row: NoteTreePresentation.Row) -> some View {
        if row.item.hasChildren {
            let isExpanded = expandedFolderPaths.contains(row.item.id)
            Button {
                treeCursorPath = row.id
                treeFocused = true
                toggleFolder(row.item.url)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: NotesGeometry.disclosureWidth,
                           height: NotesGeometry.treeRowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(language.text(isExpanded ? "Collapse folder" : "Expand folder"))
            .accessibilityLabel(language.text(isExpanded ? "Collapse" : "Expand") + " " + row.item.name)
        } else {
            Color.clear
                .frame(width: NotesGeometry.disclosureWidth,
                       height: NotesGeometry.treeRowHeight)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func fileTreeFolderIcon(_ row: NoteTreePresentation.Row, isSelected: Bool) -> some View {
        let stdURL = row.item.url.standardizedFileURL
        if model.fileOperationInProgress?.standardizedFileURL == stdURL {
            ProgressView()
                .controlSize(.mini)
                .frame(width: NotesGeometry.treeIconWidth, height: NotesGeometry.treeRowHeight)
                .accessibilityLabel(language.text("Updating files…"))
        } else if model.loadingNote && model.requestedNote?.standardizedFileURL == stdURL {
            ProgressView()
                .controlSize(.mini)
                .frame(width: NotesGeometry.treeIconWidth, height: NotesGeometry.treeRowHeight)
                .accessibilityLabel(language.text("Opening note…"))
        } else {
            LeafspanIcon(
                systemName: row.item.iconName,
                size: NotesGeometry.treeSymbolSize,
                strokeWidth: 1.35
            )
            .foregroundStyle(isSelected ? Color.primary : Color.secondary.opacity(0.62))
            .frame(width: NotesGeometry.treeIconWidth, height: NotesGeometry.treeRowHeight)
        }
    }

    private func fileTreeFolderLabel(_ row: NoteTreePresentation.Row) -> some View {
        Text(row.item.name)
            .font(.system(size: LeafspanRawTokens.HorizontalRhythm.labelSize, weight: .medium))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lineLimit(1)
            .frame(height: NotesGeometry.treeRowHeight)
            .padding(.leading, NotesGeometry.treeTextGap)
            .contentShape(Rectangle())
            .draggable(row.item.url)
            .dropDestination(for: URL.self) { urls, _ in
                handleFolderDrop(urls, into: row.item.url)
            } isTargeted: { targeted in
                fileDropTargetPath = targeted ? row.id : nil
            }
            .onTapGesture(count: 2) {
                treeCursorPath = row.id
                treeFocused = true
                if row.item.hasChildren {
                    toggleFolder(row.item.url)
                }
            }
            .simultaneousGesture(TapGesture(count: 1).onEnded {
                treeCursorPath = row.id
                treeFocused = true
            })
            .help(row.item.hasChildren ? language.text("Double-click to expand or collapse") : "")
            .accessibilityHint(row.item.hasChildren ? language.text("Activate to expand or collapse") : "")
            .accessibilityAddTraits(row.item.hasChildren ? .isButton : [])
            .accessibilityRemoveTraits(row.item.hasChildren ? [] : .isButton)
            .accessibilityValue(
                row.item.hasChildren
                    ? language.text(expandedFolderPaths.contains(row.item.url.path) ? "Expanded" : "Collapsed")
                    : ""
            )
            .accessibilityAction(.default) {
                if row.item.hasChildren {
                    toggleFolder(row.item.url)
                }
            }
    }

    private func handleFolderDrop(_ urls: [URL], into destination: URL) -> Bool {
        guard model.fileOperationInProgress == nil,
              let source = urls.first?.standardizedFileURL,
              model.canManage(source),
              source != destination else { return false }
        Task { @MainActor in
            let moved = await model.moveItem(source, to: destination)
            if moved != nil {
                expandedFolderPaths.insert(destination.path)
            }
            fileDropTargetPath = nil
        }
        return true
    }

    private func fileTreeFolderAddButton(_ row: NoteTreePresentation.Row, isHovered: Bool) -> some View {
        let isVisible = isHovered || (treeFocused && treeCursorPath == row.id)
        return Button {
            beginNewNote(in: row.item.url)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 4)
        .help(language.text("New Note Here"))
        .accessibilityLabel(language.text("New Note Here"))
        .opacity(isVisible ? 1 : 0)
        .allowsHitTesting(isVisible)
    }

    private func fileTreeRowBackground(for row: NoteTreePresentation.Row, isSelected: Bool, isHovered: Bool) -> Color {
        if isSelected { return Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.065) }
        if fileDropTargetPath == row.id { return theme.linkColor.opacity(0.12) }
        if treeFocused && treeCursorPath == row.id { return Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04) }
        if isHovered { return Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.03) }
        return .clear
    }

    private func fileTreeDocumentRow(
        _ row: NoteTreePresentation.Row,
        isSelected: Bool,
        isPrimaryOpen: Bool,
        isSecondaryOpen: Bool,
        isMultiSelected: Bool,
        isHovered: Bool
    ) -> some View {
        let canSplitOpen = WorkspaceFiles.opensInsideLeafspan(row.item.url)
        return HStack(spacing: 4) {
            Button {
                treeCursorPath = row.id
                treeFocused = true
                openFromSidebar(row.item.url)
            } label: {
                HStack(spacing: 0) {
                    Color.clear.frame(width: 8,
                                      height: NotesGeometry.treeRowHeight)
                    if model.fileOperationInProgress?.standardizedFileURL == row.item.url.standardizedFileURL {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: NotesGeometry.treeIconWidth,
                                   height: NotesGeometry.treeRowHeight)
                            .accessibilityLabel(language.text("Updating files…"))
                    } else if model.loadingNote && model.requestedNote?.standardizedFileURL == row.item.url.standardizedFileURL {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: NotesGeometry.treeIconWidth,
                                   height: NotesGeometry.treeRowHeight)
                            .accessibilityLabel(language.text("Opening note…"))
                    } else if isMultiSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: NotesGeometry.treeIconWidth,
                                   height: NotesGeometry.treeRowHeight)
                    } else {
                        LeafspanIcon(
                            systemName: row.item.iconName,
                            size: NotesGeometry.treeSymbolOpticalSize(row.item.iconName),
                            strokeWidth: 1.4
                        )
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            .frame(width: NotesGeometry.treeIconWidth,
                                   height: NotesGeometry.treeRowHeight)
                    }
                    Text(row.item.isMarkdown ? WorkspaceDisplayTitle.formatted(for: row.item.url) : row.item.name)
                        .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(row.item.isCloudOnly && !isSelected ? Color.secondary : Color.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineLimit(1)
                        .frame(height: NotesGeometry.treeRowHeight)
                        .padding(.leading, NotesGeometry.treeTextGap)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovered && canSplitOpen && !isSecondaryOpen {
                Button {
                    openInSplitPane(row.item.url)
                } label: {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                        )
                }
                .buttonStyle(.plain)
                .help(language.text("Open in Split Pane"))
                .accessibilityLabel(language.text("Open in Split Pane"))
                .padding(.trailing, 4)
            } else if row.item.isCloudOnly && !(model.loadingNote && model.requestedNote?.standardizedFileURL == row.item.url.standardizedFileURL) {
                Image(systemName: "icloud.and.arrow.down")
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(.tertiary)
                    .frame(width: 20, height: 20)
                    .padding(.leading, 6)
                    .padding(.trailing, 4)
                    .allowsHitTesting(false)
                    .help(language.localized(en: "Not downloaded locally yet. Clicking will download from cloud first.", zh: "尚未下载到本地，点击后将先从云端下载。", ja: "まだローカルにダウンロードされていません。クリックするとクラウドからダウンロードします。"))
                    .accessibilityLabel(language.localized(en: "Not downloaded locally yet. Clicking will download from cloud first.", zh: "尚未下载到本地，点击后将先从云端下载。", ja: "まだローカルにダウンロードされていません。クリックするとクラウドからダウンロードします。"))
                    .accessibilityIdentifier("pks-note-cloud-only-\(row.item.name)")
            }
        }
        .draggable(row.item.url)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pks-note-row-\(row.item.name)")
    }

    @ViewBuilder
    private var searchResultRows: some View {
                if !model.hits.isEmpty {
                    Section(language.text("Search results")) {
                        ForEach(model.groupedHits) { group in
                            let hit = group.primary
                            let additionalHits = Array(group.hits.dropFirst())
                            let isSelected = hit.localFileURL?.standardizedFileURL
                                == model.selected?.standardizedFileURL
                            let isKeyboardSelected = searchFieldFocused
                                && keyboardSearchResultID == group.id
                            VStack(alignment: .leading, spacing: 6) {
                            LeafspanHoverContainer { isHovered in
                                HStack(alignment: .top, spacing: 6) {
                                    Button {
                                        openSearchResult(hit)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 5) {
                                            HStack(spacing: 6) {
                                                Image(systemName: hit.localFileURL != nil ? "doc.text" :
                                                      hit.webURL != nil ? "globe" : "doc.richtext")
                                                    .font(.system(size: NotesGeometry.symbolSize))
                                                    .frame(width: NotesGeometry.treeIconWidth)
                                                    .foregroundStyle(.secondary)
                                                highlighted(hit.title, query: model.query)
                                                    .font(.system(size: 12, weight: .medium))
                                                    .lineLimit(2)
                                            }
                                            Text(language.text(hit.sourceLabel) + " · " + hit.sourceLocation)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                            if let heading = hit.headingPath, !heading.isEmpty {
                                                Text(heading)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                            if let snippet = hit.snippet, !snippet.isEmpty {
                                                let cleanedSnippet = LeafspanWorkspaceSearch.sanitizeSnippetMarkdown(
                                                    snippet.replacingOccurrences(of: "\n", with: " ")
                                                )
                                                if !cleanedSnippet.isEmpty {
                                                    highlighted(cleanedSnippet, query: model.query)
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(2)
                                                }
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 5)
                                        .background(
                                            isSelected
                                                ? Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.11)
                                                : (isKeyboardSelected
                                                   ? Color.accentColor.opacity(colorScheme == .dark ? 0.11 : 0.065)
                                                   : (isHovered
                                                      ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                                      : .clear)),
                                            in: RoundedRectangle(cornerRadius: NotesGeometry.selectionCorner)
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(
                                        isSelected || isKeyboardSelected ? .isSelected : []
                                    )
                                    .accessibilityRemoveTraits(
                                        isSelected || isKeyboardSelected ? [] : .isSelected
                                    )
                                    .accessibilityIdentifier("pks-result-\(hit.documentId)")

                                    Menu {
                                        resultActions(hit)
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .font(.system(size: NotesGeometry.symbolSize))
                                            .frame(width: NotesGeometry.toolbarTarget)
                                            .foregroundStyle(.secondary)
                                    }
                                    .menuStyle(.borderlessButton)
                                    .menuIndicator(.hidden)
                                    .frame(width: NotesGeometry.toolbarTarget)
                                    .opacity(isHovered ? 1 : 0)
                                    .allowsHitTesting(isHovered)
                                    .help(language.text("Source actions"))
                                    .accessibilityLabel(language.text("Source actions"))
                                }
                            }
                            .pointingHandCursor()
                            if !additionalHits.isEmpty {
                                DisclosureGroup(
                                    "\(additionalHits.count) " + language.text(
                                        additionalHits.count == 1 ? "more match" : "more matches"
                                    )
                                ) {
                                    ForEach(Array(additionalHits.enumerated()), id: \.offset) { index, match in
                                        Button {
                                            openSearchResult(match)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(match.headingPath?.isEmpty == false
                                                     ? match.headingPath! : language.text("Match") + " \(index + 2)")
                                                    .font(.caption)
                                                    .fontWeight(.medium)
                                                    .lineLimit(1)
                                                if let snippet = match.snippet, !snippet.isEmpty {
                                                    highlighted(snippet.replacingOccurrences(of: "\n", with: " "),
                                                                query: model.query)
                                                        .font(.caption2)
                                                        .lineLimit(2)
                                                }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .buttonStyle(.plain)
                                        .padding(.vertical, 4)
                                        .pointingHandCursor()
                                        .accessibilityIdentifier("pks-match-\(match.id)")
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.leading, 22)
                            }
                            }
                            .contextMenu { resultActions(hit) }
                            .help(hit.uri)
                            .id(group.id)
                        }
                    }
                } else if model.searching {
                    EmptyView()
                } else if model.searchFailed {
                    Text(language.text("Library search unavailable"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(language.text("Enter a name or words from a note."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !model.searchStatus.isEmpty {
                    Text(language.text("No matching files or notes."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
    }

    // The icon rail and file/search surface share one continuous native material;
    // selection is expressed on each control rather than a floating rail container.
    private var workspaceSelector: some View {
        LeafspanHoverContainer { isHovered in
            Button {
                searchFieldFocused = false
                showingWorkspaceSwitcher.toggle()
            } label: {
                HStack(spacing: 7) {
                    LeafspanIcon(
                        systemName: model.root == nil ? "folder.badge.plus" : "folder",
                        size: 15,
                        strokeWidth: 1.45
                    )
                        .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                    Text(NotesGeometry.workspaceTitle(model.root, language: language))
                        .font(.system(size: 15, weight: .semibold))
                        .tracking(-0.25)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.primary)
                    LeafspanIcon(.chevronDown, size: 12, strokeWidth: 1.5)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .popover(isPresented: $showingWorkspaceSwitcher, arrowEdge: .bottom) {
            WorkspaceSwitcher(
                vaults: model.registeredVaults,
                currentPath: model.root?.resolvingSymlinksInPath().path,
                onOpen: { vault in
                    sidebarTab = .notes
                    if vault.path == model.root?.resolvingSymlinksInPath().path {
                        return true
                    }
                    return model.openRegisteredVault(vault)
                },
                onAdd: { sidebarTab = .notes; model.chooseWorkspace() },
                onOpenCloudDrive: { url in sidebarTab = .notes; model.chooseWorkspace(initialDirectory: url) },
                onManage: { showingVaultManager = true },
                onReveal: { if let root = model.root { model.revealInFinder(root) } },
                onRefresh: { model.refresh() }
            )
            .environment(\.notesLanguage, language)
            .presentationBackground(
                colorScheme == .dark
                    ? Color(nsColor: .windowBackgroundColor)
                    : Color.white
            )
        }
        .help("\(language.text("Workspace")): \(NotesGeometry.workspaceTitle(model.root, language: language))")
        .accessibilityLabel("\(language.text("Workspace")): \(NotesGeometry.workspaceTitle(model.root, language: language))")
        .accessibilityIdentifier("pks-workspace-selector")
    }

    private func applyWindowPathRemoval(_ removal: WorkspacePathRemoval) {
        mindMapPresentationStore.removePath(removal.url)
        pdfAnnotationStore.removePath(removal.url, in: model.root)

        if let secondaryURL = secondaryPane?.fileURL, removal.contains(secondaryURL) {
            closeSecondaryNote()
        }
        multiSelectedSidebarURLs.removeAll { removal.contains($0) }
        workbenchState.removePath(removal.url)

        if removal.contains(loadedPDFURL) {
            loadedPDFURL = nil
            loadedPDFDocument = nil
            loadedPDFLoadFailure = nil
            loadedPDFIsDownloading = false
        }
        if let request = pdfCaptureRequest, removal.contains(request.pdf) {
            pdfCaptureTask?.cancel()
            pdfCaptureTask = nil
            pdfCaptureRequest = nil
        }
        if let request = pendingMarkdownReveal, removal.contains(request.note) {
            pendingMarkdownReveal = nil
        }
        if let request = linkRepairRequest, removal.contains(request.source) {
            linkRepairRequest = nil
        }

        if removal.contains(mindMapSectionTarget) { mindMapSectionTarget = nil }
        if removal.contains(pendingEditorFocus) { pendingEditorFocus = nil }
        if removal.contains(pendingBacklinkNote) {
            pendingBacklinkNote = nil
            pendingBacklinkLine = nil
            pendingBacklinkStamp = nil
        }
        if removal.contains(pendingMindMapOpen) { pendingMindMapOpen = nil }
        if removal.contains(renameCandidate) {
            renameCandidate = nil
            showingRename = false
        }
        if removal.contains(newFolderParent) {
            newFolderParent = nil
            showingNewFolder = false
        }
        if removal.contains(folderTrashCandidate) { folderTrashCandidate = nil }

        expandedFolderPaths = Set(expandedFolderPaths.filter { !removal.containsIdentity($0) })
        if let treeCursorPath, removal.containsIdentity(treeCursorPath) {
            self.treeCursorPath = nil
        }
        if let pendingTreeScrollRestorePath, removal.containsIdentity(pendingTreeScrollRestorePath) {
            self.pendingTreeScrollRestorePath = nil
        }
        if let fileDropTargetPath, removal.containsIdentity(fileDropTargetPath) {
            self.fileDropTargetPath = nil
        }
    }

    private func applyWindowPathMutation(_ mutation: WorkspacePathMutation) {
        mindMapPresentationStore.replacePath(mutation.oldURL, with: mutation.newURL)
        pdfAnnotationStore.replacePath(mutation.oldURL, with: mutation.newURL, in: model.root)
        secondaryPane = secondaryPane?.rebased(using: mutation)
        if let nav = secondaryPDFNavigation, let rebasedURL = mutation.rebased(nav.url) {
            secondaryPDFNavigation = (url: rebasedURL, page: nav.page, anchor: nav.anchor, sequence: nav.sequence)
        }
        workbenchState.replacePath(mutation.oldURL, with: mutation.newURL)

        if let current = loadedPDFURL, let rebased = mutation.rebased(current) {
            loadedPDFURL = rebased
        }
        if let request = pdfCaptureRequest, let rebasedPDF = mutation.rebased(request.pdf) {
            pdfCaptureRequest = PDFCaptureRequest(
                pdf: rebasedPDF,
                page: request.page,
                selectedText: request.selectedText,
                anchor: request.anchor,
                selectionWasUnanchored: request.selectionWasUnanchored
            )
        }
        if let request = pendingMarkdownReveal, let rebased = mutation.rebased(request.note) {
            pendingMarkdownReveal = MarkdownEditorRevealRequest(
                note: rebased,
                target: request.target,
                keepsMindMapVisible: request.keepsMindMapVisible
            )
        }
        if let request = linkRepairRequest, let rebased = mutation.rebased(request.source) {
            linkRepairRequest = (source: rebased, target: request.target, revision: request.revision)
        }

        mindMapSectionTarget = mindMapSectionTarget.flatMap { mutation.rebased($0) ?? $0 }
        pendingEditorFocus = pendingEditorFocus.flatMap { mutation.rebased($0) ?? $0 }
        pendingBacklinkNote = pendingBacklinkNote.flatMap { mutation.rebased($0) ?? $0 }
        pendingMindMapOpen = pendingMindMapOpen.flatMap { mutation.rebased($0) ?? $0 }
        renameCandidate = renameCandidate.flatMap { mutation.rebased($0) ?? $0 }
        newFolderParent = newFolderParent.flatMap { mutation.rebased($0) ?? $0 }
        folderTrashCandidate = folderTrashCandidate.flatMap { mutation.rebased($0) ?? $0 }

        expandedFolderPaths = Set(expandedFolderPaths.map(mutation.rebasedIdentity))
        treeCursorPath = treeCursorPath.map(mutation.rebasedIdentity)
        pendingTreeScrollRestorePath = pendingTreeScrollRestorePath.map(mutation.rebasedIdentity)
        fileDropTargetPath = fileDropTargetPath.map(mutation.rebasedIdentity)
    }

    private func selectedNoteChanged(from oldNote: URL?, to note: URL?) {
        if let note,
           let secondaryURL = secondaryPane?.fileURL,
           note.standardizedFileURL == secondaryURL.standardizedFileURL {
            closeSecondaryNote()
        }
        showingMindMapSourcePane = false
        mindMapSelectionLine = nil
        pendingMindMapSelectionUTF16Offset = nil
        let openAsMap = note != nil && note == pendingMindMapOpen
        let promotedDraftID = model.lastPromotedAnonymousDraftID
        let promotedAnonymousMap = oldNote == nil
            && note != nil
            && activeAnonymousMindMapID != nil
            && promotedDraftID == activeAnonymousMindMapID
        if openAsMap {
            showingMindMap = ProAccess.allows(.mindMap, unlocked: purchases.unlocked)
        } else if promotedAnonymousMap {
            showingMindMap = true
            activeAnonymousMindMapID = nil
        } else if note != nil || !model.isAnonymousDraft {
            showingMindMap = false
            activeAnonymousMindMapID = nil
        }
        if openAsMap {
            pendingMindMapOpen = nil
            if let note {
                modeBeforeMindMap = DocumentReadingModeStore.effectiveMode(for: note.path)
            }
            mode = .read
            if model.previewPDF != nil {
                compactStudyShowsStudyPane = true
            }
        }
        if showingBacklinks { showingBacklinks = false }
        if showingOutline { showingOutline = false }
        if !outgoingLinkPresentations.isEmpty { outgoingLinkPresentations = [] }
        if !outlineHeadings.isEmpty { outlineHeadings = [] }
        if outlineSemanticKey != nil { outlineSemanticKey = nil }
        if let note, let root = model.root {
            let ancestors = NoteTreePresentation.ancestorPaths(for: note, in: root)
            if !ancestors.isSubset(of: expandedFolderPaths) {
                expandedFolderPaths.formUnion(ancestors)
            }
            model.prioritizeExpandedPath(
                ancestors,
                toward: note.deletingLastPathComponent()
            )
            if treeCursorPath != note.path {
                treeCursorPath = note.path
            }
        }
        if note == pendingBacklinkNote,
           let line = pendingBacklinkLine,
           let expectedStamp = pendingBacklinkStamp {
            pendingBacklinkNote = nil
            pendingBacklinkLine = nil
            pendingBacklinkStamp = nil
            guard let note,
                  WorkspaceFiles.fileStamp(note) == expectedStamp else {
                model.message = language.text("Link target not available in this workspace.")
                return
            }
            revealMarkdownLineIndex(line)
        } else if note == pendingEditorFocus, note != nil {
            pendingEditorFocus = nil
            setReadingMode(.edit)
            Task { @MainActor in
                await Task.yield()
                editorFocused = true
                applyPendingMarkdownReveal()
            }
        } else if let note, !openAsMap, !promotedAnonymousMap {
            // Reading mode is lightweight per-document UI state. A note that
            // has never opted into Edit/Split still opens in Read by default.
            mode = DocumentReadingModeStore.effectiveMode(for: note.path)
            if mode != .read {
                resetNativeEditorUndoBaseline()
                scheduleEditorPositionTracking(expectedIdentity: note.path)
            }
        }
    }

    @ToolbarContentBuilder
    private var workspaceToolbar: some ToolbarContent {
            ToolbarItem(id: "navigation-history", placement: .navigation) {
                DocumentHistoryControls(
                    history: model.navigationHistory, loading: model.loadingNote,
                    onBack: { model.navigateBack() }, onForward: { model.navigateForward() }
                )
                .buttonStyle(.plain)
            }

            // Omit documentTitleToolbar from .navigation when the detail column is
            // narrow (< 660pt, e.g. 920-960pt windows with sidebar open) so AppKit
            // NSToolbar does not reserve 449pt and push core .primaryAction controls
            // off-screen. The title/path/copy controls remain visible in an inline
            // compact header strip at the top of the detail column.
            if !isCompactToolbarTitle {
                ToolbarItem(id: "document-title", placement: .navigation) {
                    documentTitleToolbar
                        .frame(minWidth: 0, maxWidth: toolbarTitleMaxWidth, alignment: .leading)
                        .clipped()
                        .layoutPriority(-1)
                        .buttonStyle(.plain)
                }
            }

            // Isolate the mode selector as a stable AppKit toolbar item. In default
            // Typora Live Preview mode, hide the 3-mode Edit / Split / Read bar;
            // users can switch back to Classic Source & Split in Settings.
            if !isLivePreviewEngine
                && model.hasActiveMarkdownDocument && model.externalBody == nil
                && model.previewImage == nil
                && !model.isTransientExternalDocument {
                ToolbarItem(id: "reading-mode-picker", placement: .primaryAction) {
                    let pdfStudyActive = model.previewPDF != nil
                    ReadingModePickerView(
                        mode: pdfStudyActive && mode == .split ? .edit : mode,
                        showingMindMap: showingMindMap,
                        showingMindMapSourcePane: showingMindMapSourcePane,
                        allowsSplit: !pdfStudyActive,
                        onSelect: { switchReadingMode(to: $0) }
                    )
                    .accessibilityElement(children: .contain)
                    .frame(
                        width: LeafspanRawTokens.ModePicker.toolbarWidth,
                        height: LeafspanRawTokens.ModePicker.toolbarHeight
                    )
                }
            }

            // The Mind Map toggle changes active state when Read/Edit/Mind Map
            // changes. Keep it in a stable, fixed-size toolbar item as well.
            if model.hasActiveMarkdownDocument && model.externalBody == nil
                && model.previewImage == nil
                && !model.isTransientExternalDocument {
                ToolbarItem(id: "mind-map-toggle", placement: .primaryAction) {
                    LeafspanHoverIconButton(
                        symbol: "point.3.connected.trianglepath.dotted",
                        isActive: showingMindMap,
                        size: NotesGeometry.toolbarTarget,
                        cornerRadius: LeafspanRawTokens.Radius.control,
                        symbolSize: NotesGeometry.symbolSize
                    ) {
                        mindMapToggleBinding.wrappedValue = isLivePreviewEngine ? !showingMindMap : true
                    }
                    .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
                    .help(language.text("Mind Map"))
                    .accessibilityLabel(language.text("Mind Map"))
                    .accessibilityValue(language.text(showingMindMap ? "On" : "Off"))
                    .accessibilityIdentifier("pks-mind-map-toggle")
                }
            }

            // Unified Split-Pane entry across Markdown, Mind Map, PDF, and Whiteboard.
            if model.root != nil && model.externalBody == nil && !model.isTransientExternalDocument {
                ToolbarItem(id: "unified-split-menu", placement: .primaryAction) {
                    let recentSplitCandidates: [URL] = {
                        let primaryPath = currentPrimaryURL?.standardizedFileURL.path
                        let secondaryPath = secondaryPane?.fileURL?.standardizedFileURL.path
                        return model.recentNotes.filter { note in
                            let path = note.standardizedFileURL.path
                            return WorkspaceFiles.opensInsideLeafspan(note)
                                && path != primaryPath
                                && path != secondaryPath
                        }
                    }()
                    LeafspanHoverContainer { isHovered in
                        Menu {
                        Section(language.text("Open File Side by Side")) {
                            Button {
                                openEmptySecondaryPane()
                            } label: {
                                Label(
                                    language.text("Open Right Pane to Pick File"),
                                    systemImage: "rectangle.split.2x1"
                                )
                            }

                            Button {
                                openQuickPickerForSecondaryPane()
                            } label: {
                                Label(
                                    language.text("Open File Side by Side…"),
                                    systemImage: "magnifyingglass"
                                )
                            }

                            if !recentSplitCandidates.isEmpty {
                                ForEach(recentSplitCandidates.prefix(6), id: \.path) { file in
                                    Button {
                                        openInSplitPane(file)
                                    } label: {
                                        let item = NoteItem(url: file, children: nil)
                                        Label(WorkspaceDisplayTitle.formatted(for: file), systemImage: item.iconName)
                                    }
                                }
                            }
                        }

                        if model.hasActiveMarkdownDocument && model.previewPDF == nil && model.previewLeafnote == nil && model.previewImage == nil {
                            Section(language.text("Same Document Split")) {
                                if !isLivePreviewEngine {
                                    Button {
                                        if secondaryPane != nil, !closeSecondaryNoteIfConfirmed() { return }
                                        if showingMindMap { showingMindMap = false }
                                        switchReadingMode(to: mode == .split ? .read : .split)
                                    } label: {
                                        Label(
                                            language.text("Edit + Preview"),
                                            systemImage: (!showingMindMap && mode == .split) ? "checkmark" : "rectangle.lefthalf.inset.filled"
                                        )
                                    }
                                }
                                Button {
                                    if secondaryPane != nil, !closeSecondaryNoteIfConfirmed() { return }
                                    if !showingMindMap {
                                        showingMindMap = true
                                        showingMindMapSourcePane = true
                                    } else {
                                        showingMindMapSourcePane.toggle()
                                    }
                                } label: {
                                    Label(
                                        language.text("Mind Map + Source"),
                                        systemImage: (showingMindMap && showingMindMapSourcePane) ? "checkmark" : "point.3.connected.trianglepath.dotted"
                                    )
                                }
                            }
                        }

                        if isAnySplitActive {
                            Divider()
                            if secondaryPane != nil && !(secondaryPane?.isEmptyPicker ?? true) {
                                Button {
                                    Task { await swapPrimaryAndSecondaryNote() }
                                } label: {
                                    Label(language.text("Swap panes"), systemImage: "arrow.left.arrow.right")
                                }
                            }
                            Button(role: .destructive) {
                                closeActiveSplit()
                            } label: {
                                Label(language.text("Close split pane"), systemImage: "xmark")
                            }
                        }
                        } label: {
                            LeafspanIcon(.columns2, size: NotesGeometry.symbolSize, strokeWidth: 1.5)
                                .modifier(LeafspanChromeIconLabel(
                                    hovered: isHovered,
                                    active: isAnySplitActive,
                                    target: NotesGeometry.toolbarTarget,
                                    cornerRadius: LeafspanRawTokens.Radius.control
                                ))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
                        .help(WorkspaceChromeCopy.splitViewToolbarTooltip(language))
                        .accessibilityLabel(language.text("Split View"))
                        .accessibilityIdentifier("pks-unified-split-menu")
                    }
                }
            }

            if let pdf = model.previewPDF,
               model.selected == nil,
               model.externalBody == nil,
               model.root != nil,
               !model.isTransientExternalDocument {
                ToolbarItemGroup(placement: .primaryAction) {
                    RelationshipStateInvalidationHost(state: model.relationshipState) {
                    if !model.backlinks.isEmpty {
                        Menu {
                            Section(WorkspaceChromeCopy.linkedNotesSection(language)) {
                                ForEach(model.backlinks) { backlink in
                                    Button {
                                        model.openStudyNote(backlink.source.standardizedFileURL)
                                    } label: {
                                        Label(backlink.title, systemImage: "doc.text")
                                    }
                                }
                            }
                            Divider()
                            Button {
                                let page = pdfReaderController.referencePageForCurrentSelection()
                                let selectedText = pdfReaderController.selectedText()
                                let anchor = pdfReaderController.selectedSourceAnchor()
                                beginPDFCapture(pdf: pdf, page: page, selectedText: selectedText, anchor: anchor)
                            } label: {
                                Label(
                                    WorkspaceChromeCopy.newOrLinkAnotherNote(language),
                                    systemImage: "plus"
                                )
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "rectangle.split.2x1")
                                    .symbolRenderingMode(.monochrome)
                                    .font(.system(size: 12, weight: .regular))
                                Text(WorkspaceChromeCopy.studyNotesCount(model.backlinks.count, language: language))
                                    .font(.system(size: 12, weight: .medium))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.tertiary)
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(
                                LeafspanSemanticTokens.controlFill(active: false, hovered: false, for: colorScheme) == .clear
                                    ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045)
                                    : LeafspanSemanticTokens.controlHoverFill(for: colorScheme),
                                in: RoundedRectangle(cornerRadius: LeafspanRawTokens.Radius.control, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: LeafspanRawTokens.Radius.control, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.5)
                                    .allowsHitTesting(false)
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .help(WorkspaceChromeCopy.studyNotesMenuTooltip(language))
                        .accessibilityLabel(language.text("Study Note"))
                        .accessibilityIdentifier("pks-pdf-open-study-note")
                    } else {
                        LeafspanHoverContainer { isHovered in
                            Button {
                                let page = pdfReaderController.referencePageForCurrentSelection()
                                let selectedText = pdfReaderController.selectedText()
                                let anchor = pdfReaderController.selectedSourceAnchor()
                                beginPDFCapture(pdf: pdf, page: page, selectedText: selectedText, anchor: anchor)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "rectangle.split.2x1")
                                        .symbolRenderingMode(.monochrome)
                                        .font(.system(size: 12, weight: .regular))
                                    Text(language.text("Study Note"))
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(
                                    LeafspanSemanticTokens.controlFill(active: false, hovered: isHovered, for: colorScheme),
                                    in: RoundedRectangle(cornerRadius: LeafspanRawTokens.Radius.control, style: .continuous)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: LeafspanRawTokens.Radius.control, style: .continuous)
                                        .strokeBorder(
                                            Color.primary.opacity(isHovered ? 0.14 : (colorScheme == .dark ? 0.10 : 0.07)),
                                            lineWidth: 0.5
                                        )
                                        .allowsHitTesting(false)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .help(language.text("Open or create a study note beside this PDF"))
                        .accessibilityLabel(language.text("Study Note"))
                        .accessibilityIdentifier("pks-pdf-open-study-note")
                    }
                    }
                }
            }

            // The inspector control changes its symbol and label when Mind Map
            // replaces the document outline. Keep that update out of the large
            // toolbar group so its frame remains independently stable.
            if ((model.hasActiveMarkdownDocument
                    && model.previewImage == nil
                    && !model.isTransientExternalDocument)
                || model.previewPDF != nil)
                && model.externalBody == nil {
                ToolbarItem(id: "outline-toggle", placement: .primaryAction) {
                    let primaryInspectorAvailable = hasPrimaryInspectorContent
                    LeafspanHoverIconButton(
                        symbol: showingMindMap ? "info.circle" : "list.bullet.indent",
                        isActive: showingOutline,
                        size: NotesGeometry.toolbarTarget,
                        cornerRadius: LeafspanRawTokens.Radius.control,
                        symbolSize: NotesGeometry.symbolSize
                    ) {
                        toggleOutline()
                    }
                    .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
                    .disabled(!primaryInspectorAvailable)
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .help(language.text(showingMindMap ? "Node Details" : "Document Outline"))
                    .accessibilityLabel(language.text(showingMindMap ? "Node Details" : "Document Outline"))
                    .accessibilityValue(language.text(showingOutline ? "On" : "Off"))
                    .accessibilityAddTraits(showingOutline ? .isSelected : [])
                    .accessibilityRemoveTraits(showingOutline ? [] : .isSelected)
                    .accessibilityIdentifier("pks-outline-menu")
                }
            }

            if ((model.hasActiveMarkdownDocument
                    && model.previewImage == nil
                    && !model.isTransientExternalDocument)
                || model.previewPDF != nil)
                && model.externalBody == nil {
                ToolbarItem(id: "relationships-toggle", placement: .primaryAction) {
                    LeafspanHoverIconButton(
                        symbol: "link",
                        isActive: showingBacklinks,
                        size: NotesGeometry.toolbarTarget,
                        cornerRadius: LeafspanRawTokens.Radius.control,
                        symbolSize: NotesGeometry.symbolSize
                    ) {
                        toggleRelationships()
                    }
                    .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .help(language.text("Links and related notes"))
                    .accessibilityLabel(language.text("Links and related notes"))
                    .accessibilityValue(language.text(showingBacklinks ? "On" : "Off"))
                    .accessibilityAddTraits(showingBacklinks ? .isSelected : [])
                    .accessibilityRemoveTraits(showingBacklinks ? [] : .isSelected)
                    .accessibilityIdentifier("pks-relationships-menu")
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                toolbarProgressIndicator

                LeafspanHoverContainer { isHovered in
                    Menu {
                    if model.isAnonymousDraft && model.externalBody == nil {
                        Button(language.text("Save As…"), systemImage: "square.and.arrow.down") { _ = model.saveAs() }
                        Button(language.text("Discard Draft…"), systemImage: "trash", role: .destructive) {
                            draftToDiscard = model.anonymousDraftID
                        }
                        Divider()
                    }

                    if let file = activeDocumentFileURL {
                        Section {
                            fileActions(
                                file,
                                includesOpenInLeafspanAction: false,
                                knownIsFolder: false
                            )
                        }
                    } else if let link = model.previewSource?.webURL {
                        Section {
                            Button(language.text("Open Source in Browser"), systemImage: "globe") {
                                model.openSourceLink(link)
                            }
                            Button(language.text("Copy Source Link"), systemImage: "link") {
                                model.copySource(link.absoluteString)
                            }
                        }
                    } else {
                        Section {
                            Button(language.text("Add Workspace…"), systemImage: "folder.badge.plus") {
                                model.chooseWorkspace()
                            }
                            Button(language.text("Quick Open…"), systemImage: "magnifyingglass") {
                                openQuickPicker()
                            }
                            Button(language.text("Search Workspace"), systemImage: "magnifyingglass") {
                                focusKnowledgeSearch()
                            }
                        }
                    }

                    if !ProAccess.allows(.mindMap, unlocked: purchases.unlocked) {
                        Section {
                            Button(language.text("Unlock Pro…"), systemImage: "checkmark.seal") {
                                presentProPaywall(nil)
                            }
                        }
                    }
                    } label: {
                        toolbarSymbol("ellipsis.circle")
                            .modifier(LeafspanChromeIconLabel(
                                hovered: isHovered,
                                target: NotesGeometry.toolbarTarget,
                                cornerRadius: LeafspanRawTokens.Radius.control
                            ))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
                    .help(language.text("More Actions"))
                    .accessibilityLabel(language.text("More Actions"))
                    .accessibilityIdentifier("pks-file-actions-menu")
                }
            }
    }

    private func toggleOutline() {
        showingOutline.toggle()
        if showingOutline {
            showingBacklinks = false
            showingPDFAnnotations = false
        }
    }

    private var contentInvalidatedDetail: some View {
        detail
        .task(id: OutlineWarmupKey(
            identity: model.selected?.path ?? "",
            revision: model.draftRevision,
            enabled: model.selected != nil && model.externalBody == nil && model.previewPDF == nil
        )) {
            guard model.externalBody == nil, model.previewPDF == nil,
                  let identity = model.selected?.path else {
                if !outlineHeadings.isEmpty { outlineHeadings = [] }
                outlineSemanticKey = nil
                return
            }
            let input = model.draft
            let revision = model.draftRevision
            // Keep typing responsive. Large notes make a full heading pass
            // measurably expensive, so require a longer idle window before doing
            // this derived outline work.
            let delay = markdownDerivedWorkDelay(forUTF8Bytes: input.utf8.count)
            do { try await Task.sleep(for: delay) }
            catch { return }
            guard let semantic = await model.markdownSemanticSnapshot(
                expectedIdentity: identity,
                expectedRevision: revision
            ) else { return }
            guard !Task.isCancelled, model.selected?.path == identity,
                  model.draftRevision == revision else { return }
            if outlineHeadings != semantic.headings {
                outlineHeadings = semantic.headings
            }
            outlineSemanticKey = semantic.key
        }
        .task(id: RelationshipWarmupKey(
            identity: showingBacklinks && model.previewPDF == nil ? (model.selected?.path ?? "") : "",
            revision: showingBacklinks && model.previewPDF == nil ? model.draftRevision : 0,
            indexRevision: showingBacklinks ? model.globalFileIndexRevision : 0,
            enabled: showingBacklinks && model.previewPDF == nil && model.selected != nil
        )) {
            guard model.previewPDF == nil, model.externalBody == nil,
                  let sourceNote = model.selected else {
                if !outgoingLinkPresentations.isEmpty { outgoingLinkPresentations = [] }
                return
            }
            guard showingBacklinks else { return }
            let identity = sourceNote.path
            let input = model.draft
            let revision = model.draftRevision
            do {
                try await Task.sleep(
                    for: markdownDerivedWorkDelay(forUTF8Bytes: input.utf8.count)
                )
            } catch { return }
            guard !Task.isCancelled else { return }
            guard let semantic = await model.markdownSemanticSnapshot(
                expectedIdentity: identity,
                expectedRevision: revision
            ) else { return }
            guard !Task.isCancelled, showingBacklinks, model.previewPDF == nil,
                  model.selected?.path == identity, model.draftRevision == revision else { return }
            guard let presentations = await model.relationshipLinkPresentations(
                for: semantic.knowledgeLinks,
                from: sourceNote
            ) else { return }
            guard !Task.isCancelled, showingBacklinks, model.previewPDF == nil,
                  model.selected?.path == identity, model.draftRevision == revision else { return }
            if outgoingLinkPresentations != presentations { outgoingLinkPresentations = presentations }
        }
        .task(id: OutlineWarmupKey(
            identity: secondarySession?.fileURL?.path ?? "",
            revision: secondarySession?.revision ?? 0,
            enabled: secondarySession != nil
        )) {
            guard let session = secondarySession else {
                if !secondaryOutlineHeadings.isEmpty { secondaryOutlineHeadings = [] }
                return
            }
            let raw = session.draft
            let revision = session.revision
            let sessionID = session.id
            let headings = await Task.detached(priority: .utility) {
                MarkdownOutline.headings(in: raw)
            }.value
            guard !Task.isCancelled,
                  secondarySession?.id == sessionID,
                  secondarySession?.revision == revision else { return }
            if secondaryOutlineHeadings != headings {
                secondaryOutlineHeadings = headings
            }
        }
        .task(id: RelationshipWarmupKey(
            identity: showingBacklinks ? (secondarySession?.fileURL?.path ?? "") : "",
            revision: showingBacklinks ? (secondarySession?.revision ?? 0) : 0,
            indexRevision: showingBacklinks ? model.globalFileIndexRevision : 0,
            enabled: showingBacklinks && secondarySession != nil
        )) {
            guard let session = secondarySession,
                  let sourceNote = session.fileURL else {
                if !secondaryOutgoingLinkPresentations.isEmpty { secondaryOutgoingLinkPresentations = [] }
                return
            }
            guard showingBacklinks else { return }
            let raw = session.draft
            let revision = session.revision
            let sessionID = session.id
            let links = await Task.detached(priority: .utility) {
                MindMapOutline.knowledgeLinks(in: raw)
            }.value
            guard !Task.isCancelled,
                  showingBacklinks,
                  secondarySession?.id == sessionID,
                  secondarySession?.revision == revision else { return }
            guard let presentations = await model.relationshipLinkPresentations(
                for: links,
                from: sourceNote
            ) else { return }
            guard !Task.isCancelled,
                  showingBacklinks,
                  secondarySession?.id == sessionID,
                  secondarySession?.revision == revision else { return }
            if secondaryOutgoingLinkPresentations != presentations {
                secondaryOutgoingLinkPresentations = presentations
            }
        }
        .task(id: "\(showingBacklinks)|\(effectiveInspectedPane)|\(inspectedDocumentURL?.standardizedFileURL.path ?? "")") {
            guard showingBacklinks else { return }
            refreshInspectedRelationships()
        }
        .onChange(of: effectiveInspectedPane) { _, _ in
            if showingPDFAnnotations && inspectedPDFURL == nil {
                showingPDFAnnotations = false
                if hasPrimaryInspectorContent {
                    showingOutline = true
                } else {
                    showingBacklinks = true
                }
            }
        }
        .onChange(of: model.documentContentState.isDirty) { wasDirty, isDirty in
            guard wasDirty, !isDirty else { return }
            refreshPDFBacklinksIfSaved()
        }
    }

    private var workspaceLayout: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 268, ideal: 312, max: 420)
                .toolbarBackground(.hidden, for: .windowToolbar)
        } detail: {
            GeometryReader { geometry in
                let auxiliaryMinimumMainWidth = currentSurface.auxiliaryMinimumMainWidth
                let effectiveAuxiliaryPresentation = NotesGeometry.effectiveAuxiliaryPresentation(
                    preference: auxiliaryListPresentation,
                    availableWidth: geometry.size.width,
                    minimumMainWidth: auxiliaryMinimumMainWidth
                )
                let inlineAuxiliary = effectiveAuxiliaryPresentation != "sheet"

                VStack(spacing: 0) {
                    if isCompactToolbarTitle && hasActiveDocumentTitle {
                        documentTitleToolbar
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 6)
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("pks-compact-document-header")
                    }

                    HStack(spacing: NotesGeometry.workspacePanelGap) {
                    DocumentContentInvalidationHost(state: model.documentContentState) {
                        contentInvalidatedDetail
                    }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(
                            cornerRadius: NotesGeometry.workspacePanelRadius,
                            style: .continuous
                        ))
                        .background {
                            RoundedRectangle(
                                cornerRadius: NotesGeometry.workspacePanelRadius,
                                style: .continuous
                            )
                            .fill(theme.canvas)
                            .shadow(
                                color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.032),
                                radius: colorScheme == .dark ? 8 : 6,
                                x: 0,
                                y: colorScheme == .dark ? 2 : 1
                            )
                            .allowsHitTesting(false)
                        }
                        .overlay {
                            RoundedRectangle(
                                cornerRadius: NotesGeometry.workspacePanelRadius,
                                style: .continuous
                            )
                            .strokeBorder(
                                colorScheme == .dark
                                    ? Color.white.opacity(0.06)
                                    : Color.black.opacity(0.038),
                                lineWidth: 0.5
                            )
                            .allowsHitTesting(false)
                        }

                    if model.externalBody == nil
                        && inlineAuxiliary && (showingOutline || showingBacklinks || (showingPDFAnnotations && inspectedPDFURL != nil)) {
                        auxiliaryListPanel(presentedAsSheet: false)
                            .frame(width: NotesGeometry.auxiliaryPanelWidth)
                            .background(theme.canvas)
                            .clipShape(RoundedRectangle(
                                cornerRadius: NotesGeometry.workspacePanelRadius,
                                style: .continuous
                            ))
                            .background {
                                RoundedRectangle(
                                    cornerRadius: NotesGeometry.workspacePanelRadius,
                                    style: .continuous
                                )
                                .fill(theme.canvas)
                                .shadow(
                                    color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.032),
                                    radius: colorScheme == .dark ? 8 : 6,
                                    x: 0,
                                    y: colorScheme == .dark ? 2 : 1
                                )
                                .allowsHitTesting(false)
                            }
                            .overlay {
                                RoundedRectangle(
                                    cornerRadius: NotesGeometry.workspacePanelRadius,
                                    style: .continuous
                                )
                                .strokeBorder(
                                    colorScheme == .dark
                                        ? Color.white.opacity(0.06)
                                        : Color.black.opacity(0.038),
                                    lineWidth: 0.5
                                )
                                .allowsHitTesting(false)
                            }
                            .transition(.identity)
                    }
                }
                }
                .modifier(CompactToolbarWidthModifier(
                    width: geometry.size.width,
                    threshold: 660,
                    showsModePicker: !isLivePreviewEngine && model.hasActiveMarkdownDocument && model.externalBody == nil && model.previewImage == nil && !model.isTransientExternalDocument,
                    isCompact: $isCompactToolbarTitle,
                    toolbarTitleMaxWidth: $toolbarTitleMaxWidth
                ))
                .padding(.top, NotesGeometry.workspacePanelInset)
                .padding(.bottom, NotesGeometry.workspacePanelInset)
                .padding(.trailing, NotesGeometry.workspacePanelInset)
                .padding(
                    .leading,
                    columnVisibility == .detailOnly ? NotesGeometry.workspacePanelInset : 4
                )
                .background {
                    WorkspaceChromeBackground(theme: theme)
                    Group {
                        Button("") {
                            toggleUnifiedSplit()
                        }
                        .keyboardShortcut("\\", modifiers: .command)

                        Button("") {
                            guard let secondaryPane, !secondaryPane.isEmptyPicker else { return }
                            Task { await swapPrimaryAndSecondaryNote() }
                        }
                        .keyboardShortcut("\\", modifiers: [.command, .option])
                    }
                    .labelsHidden()
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                }
                .sheet(isPresented: $showingHelpCenter) {
                    LeafspanHelpCenterView(
                        hasWorkspace: model.root != nil,
                        onCreateStarterGuide: { createStarterGuideInWorkspace() },
                        proUnlocked: ProAccess.allows(.mindMap, unlocked: purchases.unlocked),
                        onShowProPaywall: { feature in presentProPaywall(feature) }
                    )
                    .environment(\.notesLanguage, language)
                }
                .sheet(isPresented: Binding(
                    get: {
                        model.externalBody == nil
                            && !inlineAuxiliary
                            && (showingOutline || showingBacklinks || (showingPDFAnnotations && inspectedPDFURL != nil))
                    },
                    set: { if !$0 { showingOutline = false; showingBacklinks = false; showingPDFAnnotations = false } }
                )) {
                    auxiliaryListPanel(presentedAsSheet: true).frame(width: 550, height: 610)
                }
            }
        }
    }

    private var sidebar: some View {
        HStack(spacing: 0) {
            SidebarIconRailView(
                theme: theme,
                selectedTab: $sidebarTab,
                onSelectTab: { tab in
                    if tab != .notes && treeFocused {
                        treeFocused = false
                    }
                    if tab == .search {
                        searchFieldFocused = true
                    } else {
                        keyboardSearchResultID = nil
                        if !model.query.isEmpty {
                            model.query = ""
                            model.search()
                        }
                        if searchFieldFocused {
                            searchFieldFocused = false
                        }
                    }
                },
                onQuickOpen: openQuickPicker,
                onOpenHelp: { showingHelpCenter = true },
                showProButton: !ProAccess.allows(.mindMap, unlocked: purchases.unlocked),
                onOpenPro: { presentProPaywall(nil) }
            )

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    if sidebarTab == .notes {
                        workspaceSelector
                    } else {
                        Text(sidebarTab.localizedTitle(language: language))
                            .font(.system(size: 15, weight: .semibold))
                            .tracking(-0.25)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                    Menu {
                        Button(language.text("New Note"), systemImage: "square.and.pencil") {
                            beginNewNote()
                        }
                        let templates = workspaceTemplates
                        if !templates.isEmpty {
                            Menu(language.localized(en: "New from Template", zh: "从模板新建", ja: "テンプレートから新規作成"), systemImage: "doc.on.doc") {
                                ForEach(templates) { template in
                                    Button(template.name) {
                                        createNoteFromTemplateInWorkspace(template)
                                    }
                                }
                            }
                        }
                        Button(language.text("New Folder…"), systemImage: "folder.badge.plus") {
                            beginNewFolderInPreferredLocation()
                        }
                        Divider()
                        Button(language.text("New Mind Map"), systemImage: "point.3.connected.trianglepath.dotted") {
                            beginNewMindMap()
                        }
                        Button(language.text("New Whiteboard"), systemImage: "pencil.and.scribble") {
                            beginNewWhiteboard()
                        }
                        Menu(language.text("Import Mind Map"), systemImage: "square.and.arrow.down") {
                            Button(language.text("Import XMind File…")) {
                                importXMindIntoWorkspace()
                            }
                            Button(language.text("Import MindNode Package…")) {
                                importMindNodeIntoWorkspace()
                            }
                            Button(language.text("Import OPML from MindNode…")) {
                                importOPMLIntoWorkspace()
                            }
                        }
                    } label: {
                        LeafspanHoverContainer { isHovered in
                            LeafspanIcon(.plus, size: 15, strokeWidth: 1.55)
                                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                                .frame(width: 28, height: 28)
                                .background(
                                    isHovered
                                        ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                                        : .clear,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                                .contentShape(Rectangle())
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    // Reserve the creation target before the flexible workspace title
                    // receives its width. Otherwise long names collapse the + menu.
                    .frame(width: 28, height: 28)
                    .fixedSize()
                    .layoutPriority(2)
                    .help(language.text("Create"))
                    .accessibilityLabel(language.text("Create"))
                    .accessibilityIdentifier("pks-new-item-menu")
                }
                .padding(.horizontal, LeafspanRawTokens.HorizontalRhythm.horizontalInset)
                .frame(height: NotesGeometry.secondaryToolbarHeight)
                .transaction { $0.animation = nil }
                .sheet(isPresented: $showingVaultManager) {
                    VaultManagerView(
                        vaults: model.registeredVaults,
                        currentPath: model.root?.standardizedFileURL.path,
                        onOpen: { model.openRegisteredVault($0) },
                        onForget: { model.forgetRegisteredVault($0) }
                    )
                }

                SearchStateInvalidationHost(state: model.searchState) {
                    HStack(spacing: 8) {
                LeafspanIcon(.search, size: 13.5, strokeWidth: 1.5)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                TextField(
                    language.text("Search notes and files…"),
                    text: Binding(
                        get: { model.query },
                        set: { model.query = $0 }
                    )
                )
                    .font(.system(size: 12))
                    .textFieldStyle(.plain)
                    .focused($searchFieldFocused)
                    .accessibilityIdentifier("pks-search-input")
                    .onSubmit {
                        sidebarTab = .search
                        if !openKeyboardSearchResult() {
                            keyboardSearchResultID = nil
                            model.search()
                        }
                    }
                    .onKeyPress(.downArrow) {
                        guard sidebarTab == .search, !model.groupedHits.isEmpty else {
                            return .ignored
                        }
                        moveSearchResultSelection(by: 1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        guard sidebarTab == .search, !model.groupedHits.isEmpty else {
                            return .ignored
                        }
                        moveSearchResultSelection(by: -1)
                        return .handled
                    }
                    .onChange(of: model.query) { _, _ in keyboardSearchResultID = nil }
                    .modifier(WorkspaceSearchDebounceModifier(query: model.query, sidebarTab: $sidebarTab, model: model))
                    .onExitCommand {
                        exitKnowledgeSearchField()
                    }
                Group {
                    if !model.query.isEmpty {
                        HStack(spacing: 4) {
                            if model.searching { ProgressView().controlSize(.mini) }
                            Button { clearKnowledgeSearch() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.plain).accessibilityLabel(language.text("Clear search")).accessibilityIdentifier("pks-search-clear")
                        }
                    } else if model.searching {
                        ProgressView().controlSize(.mini)
                    } else {
                        HStack(spacing: 4) {
                            Text("⌘⇧F")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                                .background(
                                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                )
                            if sidebarTab == .notes {
                                Button {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        showCategoryFilters.toggle()
                                    }
                                } label: {
                                    LeafspanIcon(.filter, size: 13.5, strokeWidth: 1.4)
                                        .foregroundStyle(
                                            (showCategoryFilters || sidebarCategoryFilter != .all)
                                                ? Color.accentColor
                                                : Color.secondary.opacity(0.75)
                                        )
                                        .frame(width: 20, height: 20)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .pointingHandCursor()
                                .help(language.localized(en: "Filter by type", zh: "按类型筛选", ja: "種類で絞り込み"))
                                .accessibilityIdentifier("pks-sidebar-filter-toggle")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.035),
                        in: RoundedRectangle(cornerRadius: LeafspanRawTokens.Radius.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: LeafspanRawTokens.Radius.control, style: .continuous)
                    .strokeBorder(
                        searchFieldFocused
                            ? theme.brandAccent.opacity(0.65)
                            : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08),
                        lineWidth: searchFieldFocused ? 1.25 : 0.5
                    )
                    .allowsHitTesting(false)
            }
                    .padding(.horizontal, LeafspanRawTokens.HorizontalRhythm.horizontalInset)
                    .padding(.top, LeafspanRawTokens.Spacing.compact)
                    .padding(.bottom, LeafspanRawTokens.Spacing.standard)
                }

            SearchStateInvalidationHost(state: model.searchState) {
                Group {
                    if !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(model.searchStatus)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 4)
                            .help(model.searchStatus)
                    }
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    Group {
                    switch sidebarTab {
                    case .search:
                        VStack(alignment: .leading, spacing: 2) {
                            SearchStateInvalidationHost(state: model.searchState) {
                                searchResultRows
                            }
                        }
                    case .recent:
                        VStack(alignment: .leading, spacing: 2) {
                            savedNoteRows(model.recentNotes, emptyMessage: language.text("No recent notes yet."))
                        }
                    case .favorites:
                        VStack(alignment: .leading, spacing: 2) {
                            savedNoteRows(model.favoriteNotes, emptyMessage: language.text("No favorite notes yet."))
                        }
                    case .shortNotes:
                        SidebarShortNotesView(
                            root: model.root, selectedURL: model.selected, workspaceRevision: model.globalFileIndexRevision, theme: theme,
                            onOpenFile: { searchFieldFocused = false; openFromSidebar($0) },
                            onPrefetchFile: { model.prefetchFile($0) },
                            onTogglePin: { try await WorkspaceShortNoteCoordinator.shared.togglePin(at: $0, model: model, secondarySession: secondarySession) },
                            onPromoteToLongNote: { try await WorkspaceShortNoteCoordinator.shared.promoteToLongNote(at: $0, model: model, secondarySession: secondarySession) },
                            onDeleteShortNote: { await WorkspaceShortNoteCoordinator.shared.deleteShortNote(at: $0, model: model, secondarySession: secondarySession) },
                            onPrepareReadShortNotes: { try await WorkspaceShortNoteCoordinator.shared.prepareForRead(urls: $0, model: model, secondarySession: secondarySession) },
                            currentWorkspaceRoot: { model.root },
                            onWorkspaceMutated: { model.refresh() }, onShowMessage: { model.message = $0 }
                        )
                    case .tags:
                        SidebarTagsBrowserView(
                            root: model.root, selectedURL: model.selected, workspaceRevision: model.globalFileIndexRevision, theme: theme,
                            onOpenFile: { searchFieldFocused = false; openFromSidebar($0) }, currentWorkspaceRoot: { model.root },
                            onPrefetchFile: { model.prefetchFile($0) },
                            onPrepareVaultTagMutation: { await FileTagEditorSessionCoordinator.prepareForVaultTagMutation(urls: $0, model: model, language: language) },
                            onVaultTagMutated: { await FileTagEditorSessionCoordinator.syncAfterVaultTagMutation(report: $0, model: model, language: language) }
                        )
                    case .notes:
                        LazyVStack(alignment: .leading, spacing: 2) {
                    if showCategoryFilters || sidebarCategoryFilter != .all {
                        sidebarCategoryFilterStrip
                            .padding(.top, 2)
                            .padding(.bottom, 4)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if !model.savedDrafts.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Button {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    draftsExpanded.toggle()
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                        .rotationEffect(.degrees(draftsExpanded ? 90 : 0))
                                    Text(language.text("Drafts"))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Text("\(model.savedDrafts.count)")
                                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                        .foregroundStyle(.tertiary)
                                    Spacer(minLength: 4)
                                }
                                .padding(.horizontal, LeafspanRawTokens.HorizontalRhythm.horizontalInset)
                                .padding(.top, LeafspanRawTokens.Spacing.standard)
                                .padding(.bottom, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .pointingHandCursor()
                            .accessibilityIdentifier("pks-sidebar-drafts-toggle")
                            if draftsExpanded {
                            ForEach(model.savedDrafts) { savedDraft in
                                LeafspanHoverContainer { isHovered in
                                    HStack(spacing: 2) {
                                        Button {
                                            searchFieldFocused = false
                                            guard model.openAnonymousDraft(savedDraft.id) else { return }
                                            showingMindMap = false
                                            setReadingMode(.edit)
                                            focusEditorAtEnd()
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: draftIconName(for: savedDraft))
                                                    .font(.system(size: 11.5))
                                                    .foregroundStyle(.secondary)
                                                    .frame(width: 14)
                                                Text(savedDraft.title == "Untitled"
                                                     ? language.text("Untitled")
                                                     : savedDraft.title)
                                                    .lineLimit(1)
                                                Spacer(minLength: 8)
                                                Text(compactDraftTimestamp(savedDraft.modifiedAt))
                                                    .font(.system(size: 10.5))
                                                    .monospacedDigit()
                                                    .foregroundStyle(.tertiary)
                                                    .help(savedDraft.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                                            }
                                            .font(.system(size: LeafspanRawTokens.HorizontalRhythm.labelSize))
                                            .padding(.leading, LeafspanRawTokens.HorizontalRhythm.horizontalInset)
                                            .frame(height: NotesGeometry.treeRowHeight)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .accessibilityIdentifier("pks-saved-draft-" + savedDraft.id.uuidString)

                                        Button {
                                            draftToDiscard = savedDraft.id
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(.secondary)
                                                .frame(width: 26, height: 26)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .opacity(isHovered ? 1 : 0)
                                        .allowsHitTesting(isHovered)
                                        .help(language.text("Discard Draft…"))
                                        .accessibilityLabel(language.text("Discard Draft…"))
                                        .accessibilityIdentifier("pks-discard-draft-" + savedDraft.id.uuidString)
                                    }
                                    .padding(.trailing, 5)
                                    .background(
                                        isHovered
                                            ? Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04)
                                            : .clear,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                                }
                                .pointingHandCursor()
                                .contextMenu {
                                    Button(language.text("Discard Draft…"), systemImage: "trash", role: .destructive) {
                                        draftToDiscard = savedDraft.id
                                    }
                                }
                            }
                            }
                        }
                        .padding(.bottom, 8)
                    }
                        Group {
                            if model.loadingFiles {
                                HStack {
                                    ProgressView().controlSize(.small)
                                    Text(language.text("Loading local Markdown…"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if sidebarCategoryFilter == .all {
                                ForEach(visibleTreeRows) { row in
                                    fileTreeRow(row)
                                }
                            } else {
                                let filtered = filteredCategoryRows
                                if filtered.isEmpty {
                                    Text(language.text("No matching files in this category."))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 12)
                                } else {
                                    let slice = filtered.prefix(sidebarCategoryVisibleLimit)
                                    let prefetchIdx = max(0, slice.count - 8)
                                    ForEach(Array(slice.enumerated()), id: \.element.id) { idx, row in
                                        fileTreeRow(row)
                                            .onAppear {
                                                if idx >= prefetchIdx && sidebarCategoryVisibleLimit < filtered.count {
                                                    sidebarCategoryVisibleLimit = min(filtered.count, sidebarCategoryVisibleLimit + 60)
                                                }
                                            }
                                    }
                                    if sidebarCategoryVisibleLimit < filtered.count {
                                        Button {
                                            sidebarCategoryVisibleLimit = min(filtered.count, sidebarCategoryVisibleLimit + 60)
                                        } label: {
                                            Text("\(language.text("Load More")) (\(slice.count)/\(filtered.count))")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 8)
                                        }
                                        .buttonStyle(.plain)
                                        .pointingHandCursor()
                                        .onAppear {
                                            sidebarCategoryVisibleLimit = min(filtered.count, sidebarCategoryVisibleLimit + 60)
                                        }
                                    }
                                }
                            }
                        }
                        }
                        .scrollTargetLayout()
                    }
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 18)
                    .padding(.bottom, 16)
                }
                .trackTreeScroll(treeScrollTracking, isActive: sidebarTab == .notes)
                .onDisappear {
                    guard let root = model.root, let path = treeScrollTracking.currentPath else { return }
                    NoteNavigationStore.setTreeScrollAnchor(URL(fileURLWithPath: path), in: root)
                }
                .onChange(of: keyboardSearchResultID) { _, id in
                    guard sidebarTab == .search, let id else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
                .onChange(of: treeRevealRequest) { _, path in
                    guard let path else { return }
                    revealTreeRowIfAvailable(path, using: proxy)
                }
                .onChange(of: visibleTreeRevision) { _, _ in
                    if let pending = pendingTreeScrollRestorePath,
                       visibleTreeRows.contains(where: { $0.id == pending }) {
                        treeScrollTracking.restore(pending)
                        pendingTreeScrollRestorePath = nil
                    }
                    guard let path = treeRevealRequest else { return }
                    revealTreeRowIfAvailable(path, using: proxy)
                }
                .onChange(of: treeCursorPath) { _, path in
                    guard let pending = treeRevealRequest, pending != path else { return }
                    treeRevealRequest = nil
                }
                .focusable()
                // The row highlight already conveys keyboard focus. Avoid
                // a second large blue rectangle around the entire file tree.
                .focusEffectDisabled()
                .focused($treeFocused)
                .transaction { $0.animation = nil }
                .onMoveCommand { direction in
                    guard sidebarTab == .notes else { return }
                    let mapped: NoteTreePresentation.Direction
                    switch direction {
                    case .up: mapped = .up
                    case .down: mapped = .down
                    case .left: mapped = .left
                    case .right: mapped = .right
                    default: return
                    }
                    let rows = visibleTreeRows
                    if let next = NoteTreePresentation.navigate(mapped, rows: rows,
                                                               focusedPath: treeCursorPath ?? model.selected?.path,
                                                               expandedPaths: expandedFolderPaths) {
                        treeCursorPath = next.path
                        expandedFolderPaths = next.expanded
                        if let item = rows.first(where: { $0.id == next.path })?.item,
                           item.isMarkdown || item.isPDF {
                            model.prefetchFile(item.url)
                        }
                        // Scroll after folder expansion yields its visible rows.
                        Task { @MainActor in
                            await Task.yield()
                            treeRevealRequest = next.path
                        }
                    }
                }
                .onKeyPress(keys: [.delete]) { key in
                    guard sidebarTab == .notes, treeFocused, key.modifiers.contains(.command),
                          let item = visibleTreeRows.first(where: { $0.id == treeCursorPath })?.item
                    else { return .ignored }
                    requestMoveToTrash(item.url)
                    return .handled
                }
                .onKeyPress(.return) {
                    guard sidebarTab == .notes, treeFocused else { return .ignored }
                    let rows = visibleTreeRows
                    guard let item = rows.first(where: { $0.id == treeCursorPath })?.item else {
                        return .ignored
                    }
                    if item.isFolder { toggleFolder(item.url) }
                    else { model.openFile(item.url) }
                    return .handled
                }
                .onKeyPress(.space) {
                    guard sidebarTab == .notes, treeFocused,
                          let item = visibleTreeRows.first(where: { $0.id == treeCursorPath })?.item,
                          !item.isFolder else { return .ignored }
                    SidebarQuickLookPresenter.shared.toggle(url: item.url)
                    return .handled
                }
            }
            .frame(maxHeight: .infinity)
            .layoutPriority(1)
            if !multiSelectedSidebarURLs.isEmpty {
                sidebarMultiSelectBar
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            WorkspaceChromeBackground(theme: theme).ignoresSafeArea()
        }
    }

    private var sidebarMultiSelectBar: some View {
        let count = multiSelectedSidebarURLs.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(WorkspaceChromeCopy.sidebarSelectedCount(count, language: language))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Button(language.text("Cancel")) {
                    multiSelectedSidebarURLs.removeAll()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            if count >= 2 {
                Button {
                    openTwoFilesSideBySide(multiSelectedSidebarURLs[0], multiSelectedSidebarURLs[1])
                } label: {
                    Label(language.text("Open Side by Side"), systemImage: "rectangle.split.2x1")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else if let primary = currentPrimaryURL?.standardizedFileURL,
                      let single = multiSelectedSidebarURLs.first?.standardizedFileURL,
                      primary != single,
                      WorkspaceFiles.opensInsideLeafspan(primary) {
                Button {
                    openTwoFilesSideBySide(primary, single)
                } label: {
                    Label(language.text("Open with Current File Side by Side"), systemImage: "rectangle.split.2x1")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else {
                Text(language.text("Cmd+Click 1 more file to open side by side"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(theme.chromeToolbarSurface(for: colorScheme))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(NotesGeometry.chromeHairline(for: colorScheme))
                .frame(height: 0.5)
        }
    }

    private func revealTreeRowIfAvailable(_ path: String, using proxy: ScrollViewProxy) {
        guard visibleTreeRows.contains(where: { $0.id == path }) else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            proxy.scrollTo(path, anchor: .center)
        }
        treeRevealRequest = nil
    }

    private func toggleFolder(_ url: URL) {
        if expandedFolderPaths.insert(url.path).inserted {
            model.loadExpandedFolder(url)
        } else {
            expandedFolderPaths.remove(url.path)
            // Keep keyboard focus visible when collapsing a parent folder.
            if let focused = treeCursorPath, focused.hasPrefix(url.path + "/") {
                treeCursorPath = url.path
            }
        }
    }

    private func highlighted(_ value: String, query: String) -> Text {
        MatchHighlighter.pieces(in: value, query: query).reduce(Text("")) { result, piece in
            result + (piece.matched
                      ? Text(piece.text).bold().foregroundColor(.accentColor)
                      : Text(piece.text))
        }
    }

    private var fileActionHandlers: WorkspaceFileActionHandlers {
        WorkspaceFileActionHandlers(
            beginNewNote: { beginNewNote(in: $0) },
            beginNewFolder: { beginNewFolder(in: $0) },
            importAsEditableMindMap: { importAsEditableMindMap($0) },
            openTwoFilesSideBySide: { openTwoFilesSideBySide($0, $1) },
            openInSplitPane: { openInSplitPane($0) },
            openInPrimaryPane: { url in
                activePane = .primary
                model.openFile(url)
            },
            beginRename: { beginRename($0) },
            chooseDestination: { chooseDestination(for: $0, copying: $1) },
            requestMoveToTrash: { requestMoveToTrash($0) }
        )
    }

    private func fileActions(
        _ url: URL,
        includesOpenInLeafspanAction: Bool = true,
        knownIsFolder: Bool? = nil,
        knownCanManage: Bool? = nil,
        knownIsCloudOnly: Bool = false
    ) -> some View {
        WorkspaceFileContextActionsView(
            url: url,
            includesOpenInLeafspanAction: includesOpenInLeafspanAction,
            knownIsFolder: knownIsFolder,
            knownCanManage: knownCanManage,
            knownIsCloudOnly: knownIsCloudOnly,
            model: model,
            language: language,
            multiSelectedSidebarURLs: multiSelectedSidebarURLs,
            hasSecondaryPane: secondaryPane != nil,
            handlers: fileActionHandlers
        )
    }

    private func resultActions(_ hit: SearchHit) -> some View {
        WorkspaceSearchResultContextActionsView(
            hit: hit,
            model: model,
            language: language,
            multiSelectedSidebarURLs: multiSelectedSidebarURLs,
            hasSecondaryPane: secondaryPane != nil,
            handlers: fileActionHandlers
        )
    }

    private func chooseDestination(for item: URL, copying: Bool) {
        guard model.fileOperationInProgress == nil else {
            model.message = language.text("Another file operation is still in progress.")
            return
        }
        guard let root = model.root else { return }
        let panel = NSOpenPanel()
        panel.title = language.text(copying ? "Copy to Folder" : "Move to Folder")
        panel.message = language.text("Choose a destination inside the current workspace.")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = item.deletingLastPathComponent()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        guard WorkspaceFiles.contains(folder, in: root) || LeafspanWorkspacePathUtilities.isSamePath(folder, root) else {
            model.message = language.text("Choose a destination inside the current workspace.")
            return
        }
        Task { @MainActor in
            if copying {
                _ = await model.copyItem(item, to: folder)
            } else {
                _ = await model.moveItem(item, to: folder)
            }
        }
    }

    private func markdownTextView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let textView = view as? NSTextView,
           textView.isEditable, !textView.isFieldEditor {
            return textView
        }
        for subview in view.subviews {
            if let match = markdownTextView(in: subview) { return match }
        }
        return nil
    }

    @MainActor
    private func openDroppedDocumentFiles(_ urls: [URL]) -> Bool {
        guard urls.count == 1, let dropped = urls.first?.standardizedFileURL else {
            model.message = language.localized(
                en: "Drop one file at a time.",
                zh: "一次只能拖入一个文件。",
                ja: "一度にドロップできるファイルは 1 つだけです。"
            )
            return false
        }
        guard !model.loadingNote, model.fileOperationInProgress == nil else {
            model.message = language.localized(
                en: "Finish the current file operation before opening a dropped file.",
                zh: "当前文件操作完成后再打开拖入的文件。",
                ja: "現在のファイル操作が完了してからドロップしたファイルを開いてください。"
            )
            return false
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dropped.path, isDirectory: &isDirectory) else {
            model.message = language.localized(
                en: "The dropped file is no longer available.",
                zh: "拖入的文件已不存在。",
                ja: "ドロップされたファイルはもう存在しません。"
            )
            return false
        }
        guard !isDirectory.boolValue else {
            model.message = language.localized(
                en: "Folders cannot be opened here. Drop a Markdown, PDF, or image file.",
                zh: "这里不能打开文件夹；请拖入 Markdown、PDF 或图片文件。",
                ja: "ここではフォルダを開けません。Markdown、PDF、または画像ファイルをドロップしてください。"
            )
            return false
        }
        guard WorkspaceFiles.opensInsideLeafspan(dropped) else {
            model.message = language.localized(
                en: "This file type opens with its default app; use the file context menu instead.",
                zh: "此文件类型需由默认 App 打开；请使用文件右键菜单。",
                ja: "このファイル形式はデフォルトアプリで開きます。コンテキストメニューを使用してください。"
            )
            return false
        }
        // Outside-Workspace files are session-only overlays. They do not replace
        // or persist the current Workspace document, so an existing draft can stay put.
        model.openTransientFile(dropped)
        return true
    }

    @MainActor
    private func handleMarkdownDrop(_ providers: [NSItemProvider]) -> Bool {
        let dropScreenPoint = NSEvent.mouseLocation
        let typeIdentifier = PDFCitationPasteboard.type.rawValue
        let citationProvider = providers.first {
            $0.hasItemConformingToTypeIdentifier(typeIdentifier)
        }
        let fileProvider = citationProvider == nil
            ? providers.first { $0.canLoadObject(ofClass: NSURL.self) } : nil
        guard citationProvider != nil || fileProvider != nil,
              let note = model.selected,
              model.externalBody == nil,
              !model.loadingNote,
              let window = PDFCitationDropTarget.window(
                at: dropScreenPoint,
                in: NSApp.orderedWindows
              ),
              let textView = PDFCitationDropTarget.editableTextView(
                at: dropScreenPoint,
                in: window
              ),
              let target = PDFCitationDropTarget(
                screenPoint: dropScreenPoint,
                note: note,
                draftRevision: model.draftRevision,
                textView: textView
              ) else { return false }

        // Snapshot editor, note revision and insertion caret before asynchronous
        // provider loading. Never insert into a different note or stale draft.
        if let citationProvider {
            citationProvider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                guard let citation = PDFCitationPasteboard.markdown(from: item) else {
                    Task { @MainActor in
                        model.message = language.text(
                            "Could not read the PDF citation. Try dragging the selection again."
                        )
                    }
                    return
                }
                Task { @MainActor in
                    let canEdit = model.externalBody == nil
                        && !model.loadingNote
                        && !showingMindMap
                        && mode != .read
                    guard canEdit else {
                        model.message = language.text(
                            "Return to the Markdown editor in Edit mode to insert the PDF citation."
                        )
                        return
                    }
                    guard target.insert(
                        citation, currentNote: model.selected,
                        currentDraftRevision: model.draftRevision, canEdit: true
                    ) else {
                        model.message = language.text(
                            "The note or editor changed before the citation was inserted. Drag the PDF selection again."
                        )
                        return
                    }
                }
            }
        } else if let fileProvider {
            fileProvider.loadObject(ofClass: NSURL.self) { item, _ in
                guard let file = item as? URL else {
                    Task { @MainActor in
                        model.message = language.text(
                            "Could not read the dropped file. Try dropping it again."
                        )
                    }
                    return
                }
                Task { @MainActor in
                    guard let root = model.root,
                          let link = WorkspaceFiles.markdownLinkForDrop(for: file, in: root) else {
                        model.message = language.text("Link target not available in this workspace.")
                        return
                    }
                    let canEdit = model.externalBody == nil
                        && !model.loadingNote
                        && !showingMindMap
                        && mode != .read
                    guard canEdit else {
                        model.message = language.text(
                            "Return to the Markdown editor in Edit mode to insert the file link."
                        )
                        return
                    }
                    guard target.insert(
                        link, currentNote: model.selected,
                        currentDraftRevision: model.draftRevision, canEdit: true,
                        asFileLink: true
                    ) else {
                        model.message = language.text(
                            "The note or editor changed before the file link was inserted. Drop the file again."
                        )
                        return
                    }
                }
            }
        }
        return true
    }

    /// A newly mounted/reloaded TextEditor must not inherit undo operations
    /// recorded while its visible string represented another draft/view state.
    private func resetNativeEditorUndoBaseline() {
        // Capture the current document before waiting for SwiftUI to mount NSTextView.
        // A fast first edit or note switch invalidates the pending undo reset.
        guard let note = model.selected, !model.loadingNote else { return }
        let revision = model.draftRevision
        let text = model.draft
        Task { @MainActor in
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, model.selected == note, !model.loadingNote,
                  let textView = markdownTextView(in: NSApp.keyWindow?.contentView) else { return }
            NotesGeometry.configureMarkdownEditorTextView(textView)
            MarkdownNativeCommand.resetUndoBaselineIfUnchanged(
                in: textView, expectedText: text, currentText: model.draft,
                expectedRevision: revision, currentRevision: model.draftRevision
            )
        }
    }

    private func insertPDFCitationAtCursor() {
        guard let root = model.root,
              let textView = MarkdownNativeCommand.activeTextView() else {
            model.message = language.text("Open the study note in Edit mode first.")
            return
        }

        let primaryEditReady = model.selected != nil
            && model.externalBody == nil
            && !model.loadingNote
            && !showingMindMap
            && mode == .edit
            && textView.string == model.draft
        let secondaryEditReady: Bool = {
            guard let session = secondarySession,
                  session.readingMode == .edit,
                  textView.string == session.draft else { return false }
            return true
        }()
        guard primaryEditReady || secondaryEditReady else {
            model.message = language.text("Open the study note in Edit mode first.")
            return
        }

        let candidatePDF: URL? = {
            let primaryPDF = (model.previewPDF != nil && loadedPDFURL?.standardizedFileURL == model.previewPDF?.standardizedFileURL)
                ? model.previewPDF
                : nil
            let secondaryPDF: URL? = {
                if case let .pdf(url) = secondaryPane { return url }
                return nil
            }()
            if secondaryPane != nil && activePane == .secondary {
                return secondaryPDF ?? primaryPDF
            }
            return primaryPDF ?? secondaryPDF
        }()
        guard let pdf = candidatePDF,
              let citation = pdfReaderController.selectedCitationForDrag(pdf: pdf, root: root) else {
            model.message = language.text("Select PDF text and place the note cursor without selecting text.")
            return
        }
        guard PDFCitationDropTarget.insertAtCaret(citation, in: textView) else {
            model.message = language.text("Select PDF text and place the note cursor without selecting text.")
            return
        }
    }

    private func handlePaste() {
        guard case .imageOnly = MarkdownPasteboardHelper.classify() else {
            MarkdownPasteboardHelper.performMenuPaste()
            return
        }
        let secondaryTargetNote: URL? = (secondaryPane != nil && activePane == .secondary && secondarySession?.readingMode == .edit) ? secondarySession?.fileURL : nil
        let canPasteToPrimary = model.selected != nil && model.externalBody == nil
        guard (secondaryTargetNote != nil || canPasteToPrimary),
              let textView = MarkdownNativeCommand.activeTextView() else {
            NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            return
        }
        insertClipboardImage(into: textView, targetNote: secondaryTargetNote)
    }

    private func pasteImageFromClipboard() {
        guard model.selected != nil,
              model.externalBody == nil,
              let textView = markdownTextView(in: NSApp.keyWindow?.contentView) else { return }

        let pasteboard = NSPasteboard.general
        let hasImage = pasteboard.data(forType: .png) != nil
            || pasteboard.data(forType: .tiff) != nil
            || NSImage(pasteboard: pasteboard) != nil
        guard hasImage else {
            model.message = language.text("Copy an image to the clipboard first.")
            return
        }
        insertClipboardImage(into: textView)
    }

    private func chooseImageFile() {
        guard model.selected != nil,
              model.externalBody == nil,
              let window = NSApp.keyWindow,
              let textView = markdownTextView(in: window.contentView),
              !textView.hasMarkedText() else { return }

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = language.text("Insert")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            guard let markdown = await model.importImageAsync(from: url) else {
                model.message = language.text("Could not import the selected image into this notes workspace.")
                return
            }
            guard textView.window != nil, !textView.hasMarkedText() else { return }
            window.makeFirstResponder(textView)
            editorFocused = true
            _ = MarkdownNativeCommand.replaceSelection(markdown, in: textView)
        }
    }

    private func insertClipboardImage(into textView: NSTextView, targetNote: URL? = nil) {
        // Image insertion is also a Markdown mutation; leave active IME composition intact.
        guard !textView.hasMarkedText() else { return }
        Task { @MainActor in
            guard let markdown = await model.importClipboardImageAsync(for: targetNote) else {
                model.message = language.text("Could not save the pasted image inside this notes workspace.")
                return
            }
            guard textView.window != nil, !textView.hasMarkedText() else { return }
            textView.window?.makeFirstResponder(textView)
            editorFocused = true
            _ = MarkdownNativeCommand.replaceSelection(markdown, in: textView)
        }
    }

    private func jumpToOutlineHeading(_ heading: MarkdownOutlineHeading) {
        guard let targetNote = model.selected?.standardizedFileURL else { return }
        let revision = model.draftRevision
        let key = MarkdownSemanticSnapshot.Key(identity: targetNote.path, revision: revision)
        guard outlineSemanticKey == key,
              outlineHeadings.indices.contains(heading.id),
              outlineHeadings[heading.id] == heading else {
            showingOutline = false; outlineHeadings = []; outlineSemanticKey = nil
            return
        }
        let location = heading.utf16Offset
        let expectedSource = model.draft

        if mode == .split { splitScrollSynchronizer.suppressSync(for: 0.32) }
        if mode == .read || mode == .split { model.requestMarkdownHeadingNavigation(heading) }
        guard mode == .edit || mode == .split else { return }

        if isLivePreviewEngine {
            liveEditorJumpRequest = LiveMarkdownJumpRequest(
                utf16Offset: location,
                noteURL: targetNote,
                documentIdentity: model.documentIdentity,
                sequence: (liveEditorJumpRequest?.sequence ?? 0) &+ 1
            )
            return
        }

        let documentWindow = NSApp.keyWindow?.sheetParent ?? NSApp.keyWindow ?? NSApp.mainWindow
        Task { @MainActor in
            editorFocused = true
            try? await Task.sleep(for: .milliseconds(40))
            guard model.selected?.standardizedFileURL == targetNote,
                  model.draftRevision == revision, model.draft == expectedSource,
                  !model.loadingNote, model.externalBody == nil,
                  mode == .edit || mode == .split,
                  let documentWindow, documentWindow.isVisible,
                  let textView = markdownTextView(in: documentWindow.contentView),
                  textView.string == expectedSource else {
                showingOutline = false
                return
            }
            documentWindow.makeFirstResponder(textView)
            let range = NSRange(location: min(max(0, location), (textView.string as NSString).length), length: 0)
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
        }
    }

    @ViewBuilder
    private func savedNoteRows(_ notes: [URL], emptyMessage: String) -> some View {
        if notes.isEmpty {
            Text(emptyMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
        } else {
            ForEach(notes, id: \.path) { note in
                LeafspanHoverContainer(onHoverChanged: { if $0 { model.prefetchFile(note) } }) { isHovered in
                    Button {
                        searchFieldFocused = false
                        openFromSidebar(note)
                    } label: {
                        HStack(spacing: 8) {
                            LeafspanIcon(systemName: model.favoriteNotes.contains(note.standardizedFileURL) ? "star" : "doc.text", size: 14)
                                .foregroundStyle(.secondary)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(WorkspaceDisplayTitle.formatted(for: note))
                                    .font(.system(size: 12.5, weight: model.selected == note ? .semibold : .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(NoteTreePresentation.quickOpenFolder(for: note, in: model.root))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(model.selected == note
                                    ? Color.primary.opacity(colorScheme == .dark ? 0.15 : 0.075)
                                    : (isHovered
                                       ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                       : .clear),
                                    in: RoundedRectangle(cornerRadius: NotesGeometry.selectionCorner))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.selected == note ? .isSelected : [])
                    .accessibilityRemoveTraits(model.selected == note ? [] : .isSelected)
                }
                .pointingHandCursor()
                .contextMenu {
                    fileActions(
                        note,
                        knownIsFolder: false,
                        knownCanManage: true
                    )
                }
                .accessibilityIdentifier("pks-saved-note-\(note.lastPathComponent)")
            }
        }
    }

    private var effectiveInspectedPane: WorkbenchSlot {
        guard secondaryPane != nil else { return .primary }
        return inspectorPinnedPane ?? activePane
    }

    private var inspectedIsSecondary: Bool {
        secondaryPane != nil && effectiveInspectedPane == .secondary
    }

    private var inspectedPDFURL: URL? {
        if inspectedIsSecondary {
            if case .pdf(let url) = secondaryPane { return url }
            return nil
        }
        return model.previewPDF
    }

    private var inspectedIsMarkdown: Bool {
        if inspectedIsSecondary {
            return secondaryPane?.markdownSession != nil
        }
        return model.selected != nil
            && model.previewPDF == nil
            && model.previewImage == nil
            && model.previewLeafnote == nil
            && model.externalBody == nil
    }

    private var inspectedIsEmptyPicker: Bool {
        inspectedIsSecondary && (secondaryPane?.isEmptyPicker ?? false)
    }

    private var inspectedDocumentURL: URL? {
        if inspectedIsSecondary {
            return secondaryPane?.fileURL
        }
        return currentPrimaryURL
    }

    private var inspectedDocumentTitle: String {
        if inspectedIsSecondary {
            return secondaryPane?.displayTitle(language: language) ?? ""
        }
        return model.title
    }

    private var inspectedDocumentIcon: String {
        if inspectedIsSecondary {
            return secondaryPane?.iconName ?? "doc.text"
        }
        if model.previewPDF != nil { return "doc.richtext" }
        if model.previewImage != nil { return "photo" }
        if model.previewLeafnote != nil { return "pencil.and.scribble" }
        return "doc.text"
    }

    private var primaryShowsScrollOutlineRail: Bool {
        secondaryPane == nil || activePane == .primary || isPrimaryPaneHovered
    }

    private var hasPrimaryInspectorContent: Bool {
        if inspectedIsSecondary {
            guard let secondaryPane else { return false }
            switch secondaryPane {
            case .markdown:
                return !secondaryOutlineHeadings.isEmpty
            case .pdf:
                return !secondaryPDFReaderController.outline.isEmpty
            case .image, .leafnote, .emptyPicker:
                return false
            }
        }
        if showingMindMap {
            return mindMapSelectionLine != nil || !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if model.previewPDF != nil {
            return !pdfReaderController.outline.isEmpty
        }
        return !outlineHeadings.isEmpty
    }

    private func refreshInspectedRelationships() {
        let draftText: String? = inspectedIsSecondary
            ? secondarySession?.draft
            : (model.previewPDF == nil ? model.draft : nil)
        model.loadRelationships(for: inspectedDocumentURL, draftText: draftText)
    }

    private func jumpToInspectedOutlineHeading(_ heading: MarkdownOutlineHeading) {
        if inspectedIsSecondary {
            secondaryJumpRequest = SecondaryNoteJumpRequest(heading: heading)
        } else {
            jumpToOutlineHeading(heading)
        }
    }

    private func openURLInPane(_ url: URL, pane: WorkbenchSlot, lineIndex: Int? = nil, fragment: String? = nil) {
        let std = url.standardizedFileURL
        let ext = std.pathExtension.lowercased()
        let pdfTarget = ext == "pdf" ? WorkspaceRelationshipCoordinator.pdfTarget(fromFragment: fragment) : (page: nil, anchor: nil)

        // If already open in the opposite pane, focus it and apply any requested fragment/line.
        if pane == .secondary && currentPrimaryURL?.standardizedFileURL == std {
            activePane = .primary
            if ext == "pdf", pdfTarget.anchor != nil || pdfTarget.page != nil {
                model.openFile(std, pdfPage: pdfTarget.page, pdfAnchor: pdfTarget.anchor)
            } else if let lineIndex {
                revealMarkdownLineIndex(lineIndex)
            } else if let fragment, ext != "pdf", ext != "leafnote" {
                model.requestMarkdownAnchorIfNavigationStarted(fragment, note: std)
            }
            return
        }
        if pane == .primary && secondaryPane?.fileURL?.standardizedFileURL == std {
            activePane = .secondary
            if ext == "pdf", pdfTarget.anchor != nil || pdfTarget.page != nil {
                secondaryPDFNavigationSequence &+= 1
                secondaryPDFNavigation = (url: std, page: pdfTarget.page, anchor: pdfTarget.anchor, sequence: secondaryPDFNavigationSequence)
            } else if let lineIndex {
                secondaryJumpRequest = SecondaryNoteJumpRequest(lineIndex: lineIndex)
            } else if let fragment,
                      let session = secondarySession,
                      let matched = MarkdownOutline.heading(matchingFragment: fragment, in: session.draft) {
                secondaryJumpRequest = SecondaryNoteJumpRequest(heading: matched)
            }
            return
        }

        if pane == .secondary {
            openSecondaryFile(std, fragment: fragment)
            activePane = .secondary
            if let lineIndex {
                secondaryJumpRequest = SecondaryNoteJumpRequest(lineIndex: lineIndex)
            }
        } else {
            activePane = .primary
            if model.previewPDF != nil && ["md", "markdown"].contains(ext) {
                model.openStudyNote(std)
                model.requestMarkdownAnchorIfNavigationStarted(fragment, note: std)
            } else {
                let leafnotePage = ext == "leafnote" ? NotesModel.leafnotePage(fromFragment: fragment) : nil
                model.openFile(std, pdfPage: pdfTarget.page, pdfAnchor: pdfTarget.anchor, leafnotePage: leafnotePage)
                if ext != "pdf", ext != "leafnote" {
                    model.requestMarkdownAnchorIfNavigationStarted(fragment, note: std)
                }
            }
            if let lineIndex, model.selected?.standardizedFileURL == std, !model.loadingNote {
                revealMarkdownLineIndex(lineIndex)
            }
        }
    }

    private func openInspectedOutgoingLink(_ presentation: RelationshipLinkPresentation, inOppositePane: Bool) {
        let link = presentation.link
        if presentation.kind == .unavailable {
            if !inspectedIsSecondary {
                onBeginLinkRepairProxy(link.target)
            }
            return
        }
        if link.target.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#") {
            if inspectedIsSecondary,
               let session = secondarySession,
               let fragment = WorkspaceFiles.knowledgeFragment(in: link.target),
               let matched = MarkdownOutline.heading(matchingFragment: fragment, in: session.draft) {
                secondaryJumpRequest = SecondaryNoteJumpRequest(heading: matched)
                return
            }
        }
        let targetPane: WorkbenchSlot = inOppositePane
            ? (effectiveInspectedPane == .primary ? .secondary : .primary)
            : effectiveInspectedPane

        if let resolved = model.resolveLocalKnowledgeLinkURL(link.target, relativeTo: inspectedDocumentURL) {
            openURLInPane(resolved, pane: targetPane, fragment: WorkspaceFiles.knowledgeFragment(in: link.target))
            return
        }

        _ = model.openKnowledgeLink(
            link.target,
            relativeTo: inspectedDocumentURL,
            onUnresolved: inspectedIsSecondary ? nil : { beginLinkRepair(link.target) }
        )
    }

    private func onBeginLinkRepairProxy(_ target: String) {
        beginLinkRepair(target)
    }

    private func openInspectedBacklinkLocation(
        _ backlink: NoteBacklink,
        location: NoteBacklinkLocation,
        inOppositePane: Bool
    ) {
        let source = backlink.source.standardizedFileURL
        let targetPane: WorkbenchSlot = inOppositePane
            ? (effectiveInspectedPane == .primary ? .secondary : .primary)
            : effectiveInspectedPane

        if targetPane == .primary && !(secondaryPane?.fileURL?.standardizedFileURL == source) {
            openBacklinkLocation(backlink, location: location)
            activePane = .primary
            return
        }
        openURLInPane(source, pane: targetPane, lineIndex: location.lineIndex)
    }

    private func openInspectedRelatedHit(_ hit: SearchHit, inOppositePane: Bool) {
        if let localURL = hit.localFileURL {
            let targetPane: WorkbenchSlot = inOppositePane
                ? (effectiveInspectedPane == .primary ? .secondary : .primary)
                : effectiveInspectedPane
            openURLInPane(localURL, pane: targetPane)
            return
        }
        model.openResult(hit)
    }

    private var currentSurface: WorkspaceSurface {
        WorkspaceSurface.resolve(
            loadingNote: model.loadingNote,
            selected: model.selected,
            secondaryNoteURL: secondarySession?.fileURL,
            secondaryPaneActive: secondaryPane != nil,
            secondaryPaneURL: secondaryPane?.fileURL,
            isAnonymousDraft: model.isAnonymousDraft,
            hasActiveMarkdownDocument: model.hasActiveMarkdownDocument,
            externalBody: model.externalBody,
            transientExternalURL: model.transientExternalURL,
            previewImage: model.previewImage,
            previewLeafnote: model.previewLeafnote,
            previewPDF: model.previewPDF,
            showingMindMap: showingMindMap,
            showingMindMapSourcePane: showingMindMapSourcePane,
            mindMapAllowed: ProAccess.allows(.mindMap, unlocked: purchases.unlocked),
            mode: mode
        )
    }

    private func auxiliaryListPanel(presentedAsSheet: Bool) -> some View {
        let activePDFController = inspectedIsSecondary ? secondaryPDFReaderController : pdfReaderController
        return InspectorPanelView(
            relationshipState: model.relationshipState,
            theme: theme,
            pdfReaderController: activePDFController,
            pdfAnnotationStore: pdfAnnotationStore,
            outlineHeadings: inspectedIsSecondary ? secondaryOutlineHeadings : outlineHeadings,
            outgoingLinkPresentations: inspectedIsSecondary ? secondaryOutgoingLinkPresentations : outgoingLinkPresentations,
            showingMindMap: showingMindMap && !inspectedIsSecondary,
            mindMapSelectionLine: mindMapSelectionLine,
            hasPrimaryInspectorContent: hasPrimaryInspectorContent,
            auxiliaryListPresentation: presentedAsSheet ? "sheet" : "pane",
            showingOutline: $showingOutline,
            showingBacklinks: $showingBacklinks,
            showingPDFAnnotations: $showingPDFAnnotations,
            showingProUpsell: $showingProUpsell,
            onRequestPro: { feature in presentProPaywall(feature) },
            onJumpToOutlineHeading: { jumpToInspectedOutlineHeading($0) },
            onBeginLinkRepair: { beginLinkRepair($0) },
            onOpenBacklinkLocation: { openBacklinkLocation($0, location: $1); if presentedAsSheet { showingBacklinks = false } },
            onBeginMindMapLink: { beginMindMapLink(nodeID: $0, section: $1) },
            onRevealMarkdownLine: { revealMarkdownLine($0); if presentedAsSheet { showingOutline = false; showingBacklinks = false } },
            onJumpToPDFAnnotation: { activePDFController.jumpToAnnotation($0); if presentedAsSheet { showingPDFAnnotations = false } },
            onJumpToCitedRegion: { activePDFController.jumpToCitedRegion($0); if presentedAsSheet { showingPDFAnnotations = false } },
            onOpenCitedRegionSource: { jumpToCitedNoteFromPDF(sourceNote: $0.sourceNote, lineIndex: $0.lineIndex); if presentedAsSheet { showingPDFAnnotations = false } },
            onExportPDFAnnotations: {
                exportCurrentPDFAnnotationsToNote()
            },
            onProjectPDFToMindMap: {
                guard ProAccess.allows(.pdfStudyExport, unlocked: purchases.unlocked) else { presentProPaywall(.pdfStudyExport); return }
                pendingPDFMindMapTarget = inspectedPDFURL ?? model.previewPDF
                showingPDFMindMapProjection = true
            },
            onStartPDFStudyReview: {
                let pdf = inspectedPDFURL ?? model.previewPDF
                let items = pdf.map { pdfAnnotationStore.annotations(for: $0, in: model.root) } ?? []
                pdfStudyState.startReview(pdf: pdf, annotations: items, root: model.root)
            },
            onExportPDFStudyDigest: { triggerPDFStudyDigestExport() },
            inspectedDocumentTitle: inspectedDocumentTitle,
            inspectedDocumentIcon: inspectedDocumentIcon,
            inspectedDocumentURL: inspectedDocumentURL,
            inspectedPDFURL: inspectedPDFURL,
            inspectedIsMarkdown: inspectedIsMarkdown,
            inspectedIsEmptyPicker: inspectedIsEmptyPicker,
            isDualPane: secondaryPane != nil,
            inspectedPane: effectiveInspectedPane,
            isInspectorLocked: inspectorPinnedPane != nil,
            primaryPaneTitle: model.title,
            secondaryPaneTitle: secondaryPane?.displayTitle(language: language) ?? "",
            onSelectInspectedPane: { slot in
                if inspectorPinnedPane != nil {
                    inspectorPinnedPane = slot
                } else if activePane != slot {
                    inspectorPinnedPane = slot
                }
            },
            onToggleInspectorLock: {
                if inspectorPinnedPane != nil {
                    inspectorPinnedPane = nil
                } else {
                    inspectorPinnedPane = effectiveInspectedPane
                }
            },
            onOpenOutgoingLink: { openInspectedOutgoingLink($0, inOppositePane: $1); if presentedAsSheet { showingBacklinks = false } },
            onOpenBacklinkLocationInPane: { openInspectedBacklinkLocation($0, location: $1, inOppositePane: $2); if presentedAsSheet { showingBacklinks = false } },
            onOpenRelatedHit: { openInspectedRelatedHit($0, inOppositePane: $1); if presentedAsSheet { showingBacklinks = false } },
            onRefreshRelationships: {
                refreshInspectedRelationships()
            },
            onLoadMoreCloudBacklinks: {
                model.loadMoreCloudBacklinks(for: inspectedDocumentURL)
            }
        )
    }

    private var detail: some View {
        VStack(spacing: 0) {
            if model.loadingNote && model.selected == nil && !model.isAnonymousDraft
                && model.previewPDF == nil && model.previewImage == nil && model.previewLeafnote == nil
                && model.externalBody == nil {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(model.loadingNoteFromCloud ? language.localized(en: "Downloading from cloud…", zh: "正在从云端下载…", ja: "クラウドからダウンロード中…") : language.text("Opening note…"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.selected == nil && !model.isAnonymousDraft
                && model.previewPDF == nil && model.previewImage == nil && model.previewLeafnote == nil
                && model.externalBody == nil {
                WelcomeDeskView(
                    theme: theme,
                    onChooseWorkspace: { model.chooseWorkspace() },
                    onNewNote: { beginNewNote() },
                    onNewMindMap: { beginNewMindMap() },
                    onVoiceCapture: { VoiceQuickCapturePanelPresenter.toggle(model: model, language: language, theme: theme) },
                    onQuickOpen: { openQuickPicker() },
                    onCreateStarterGuide: { createStarterGuideInWorkspace() },
                    onOpenHelp: { showingHelpCenter = true },
                    onOpenFile: { note in
                        searchFieldFocused = false
                        model.openFile(note)
                    },
                    onOpenDraft: { draftID in
                        searchFieldFocused = false
                        guard model.openAnonymousDraft(draftID) else { return }
                        showingMindMap = false
                        setReadingMode(.edit)
                        focusEditorAtEnd()
                    }
                )
            } else {
                reader
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let message = model.message {
                HStack(spacing: 9) {
                    Image(systemName: "info.circle")
                    Text(message).font(.caption).lineLimit(2)
                    Spacer()
                    if model.isDirty {
                        if model.isAnonymousDraft {
                            Button(language.text("Save As…")) {
                                _ = model.saveAs()
                            }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("pks-save-anonymous-draft")
                        } else {
                            Button(language.text("Save Draft Copy")) { model.saveDraftCopy() }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("pks-recover-draft")
                        }
                    }
                    Button(language.text("Dismiss")) { model.message = nil }
                        .buttonStyle(.borderless)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(theme.chromeToolbarSurface(for: colorScheme))
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                        .frame(height: 0.5)
                }
            }
        }
        .background(theme.canvas)
        .overlay(alignment: .bottom) {
            WorkspaceUndoToastOverlay(undoManager: model.fileOperationUndo, model: model, theme: theme, language: language, reduceMotion: reduceMotion)
        }
        .overlay {
            if let expandedRichBlock {
                LeafspanRichBlockExpandedView(
                    block: expandedRichBlock,
                    theme: theme,
                    isChinese: language.resolved == .simplifiedChinese,
                    onClose: {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                            self.expandedRichBlock = nil
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.canvas)
                .transition(.opacity)
                .zIndex(30)
                .accessibilityIdentifier(expandedRichBlock.accessibilityIdentifier)
            }
        }
        .environment(\.leafspanRichBlockExpand) { block in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                expandedRichBlock = block
            }
        }
        .environment(\.leafspanDiagramExpand) { diagramSource in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                expandedRichBlock = .mermaid(source: diagramSource)
            }
        }
        .onChange(of: model.selected) { _, _ in
            expandedRichBlock = nil
        }
        .dropDestination(for: URL.self) { urls, _ in
            openDroppedDocumentFiles(urls)
        } isTargeted: { targeted in
            documentFileDropTargeted = targeted
        }
        .overlay(alignment: .top) {
            if documentFileDropTargeted {
                Label(
                    model.isDirty
                        ? language.localized(en: "Save the current note first", zh: "请先保存当前笔记", ja: "先に現在のノートを保存してください")
                        : language.localized(en: "Open in Leafspan", zh: "在 Leafspan 中打开", ja: "Leafspan で開く"),
                    systemImage: model.isDirty ? "exclamationmark.circle" : "arrow.down.doc"
                )
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(.regularMaterial, in: Capsule())
                .padding(.top, 10)
                .allowsHitTesting(false)
                .accessibilityIdentifier("pks-document-file-drop-indicator")
            }
        }
        .overlay(alignment: .topTrailing) {
            if let opening = model.openingNoteName, model.selected != nil {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    Text("\(model.loadingNoteFromCloud ? language.localized(en: "Downloading from cloud…", zh: "正在从云端下载…", ja: "クラウドからダウンロード中…") : language.text("Opening note…")) \(opening)")
                        .font(.caption)
                        .lineLimit(1)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(.regularMaterial, in: Capsule())
                .padding(10)
                .allowsHitTesting(false)
                .accessibilityIdentifier("pks-opening-note-indicator")
            }
        }
        .navigationTitle("")
    }

    @ViewBuilder
    private var reader: some View {
        switch currentSurface {
        case .loading, .welcome:
            EmptyView()
        case .transientImage(let url), .image(let url):
            ImageReaderView(url: url, language: language)
        case .leafnote(let url):
            LeafnoteCanvasView(
                url: url,
                targetPage: model.previewLeafnotePage,
                navigationSequence: model.previewLeafnoteNavigationSequence,
                isActive: secondaryPane == nil || activePane == .primary,
                proUnlocked: ProAccess.allows(.whiteboardStudio, unlocked: purchases.unlocked),
                onRequestPro: { presentProPaywall(.whiteboardStudio) },
                onOpenLink: { link in
                    model.openInternalLink(link, relativeTo: url, openResolved: { resolved, fragment in
                        openURLInPane(resolved.standardizedFileURL, pane: .primary, fragment: fragment)
                    })
                }
            )
        case .transientPDF(let url), .pdfOnly(let url):
            pdfReader(url)
        case .transientMarkdown, .externalPreview:
            renderedNote(live: false)
        case .markdown:
            markdownDocumentHost()
        case .dualMarkdown, .dualPane:
            if let trailingContent = secondaryPane {
                LeafspanResizableSplit(
                    minLeadingWidth: 320,
                    minTrailingWidth: 320,
                    defaultRatio: 0.50,
                    coordinateSpaceName: "leafspan-dual-md-split",
                    ratio: $dualMarkdownSplitRatio
                ) {
                    VStack(spacing: 0) {
                        LeafspanSecondaryToolbarBar {
                            Circle()
                                .fill(activePane == .primary ? theme.brandAccent : Color.secondary.opacity(0.28))
                                .frame(width: 6, height: 6)
                                .help(language.text(activePane == .primary ? "Active pane" : "Click to focus this pane"))
                            Button {
                                openQuickPickerForPane(.primary)
                            } label: {
                                LeafspanHoverContainer { hovered in
                                    LeafspanToolbarPillLabel(
                                        title: currentPrimaryTitle,
                                        systemImage: currentPrimaryIconName,
                                        showsChevron: true,
                                        hovered: hovered
                                    )
                                }
                            }
                            .buttonStyle(.plain)
                            .help(language.text("Switch left pane file"))

                            if model.isDirty && model.previewPDF == nil && model.previewLeafnote == nil && model.previewImage == nil {
                                Circle()
                                    .fill(theme.brandAccent)
                                    .frame(width: 6, height: 6)
                                    .help(language.text("Unsaved changes"))
                            }

                            Spacer(minLength: 8)

                            DualPrimaryHeaderActionsView(
                                language: language,
                                mode: mode,
                                showModeToggle: !isLivePreviewEngine && model.hasActiveMarkdownDocument && !showingMindMap && model.previewPDF == nil && model.previewLeafnote == nil && model.previewImage == nil,
                                showCloseLeftPane: !trailingContent.isEmptyPicker,
                                onToggleMode: { setReadingMode(mode == .read ? .edit : .read) },
                                onCloseLeftPane: { Task { await promoteSecondaryNote() } }
                            )
                        }
                        .opacity(activePane == .primary ? 1.0 : 0.72)

                        dualPrimaryBody
                    }
                    .background(theme.canvas)
                    .onHover { hovering in
                        isPrimaryPaneHovered = hovering
                    }
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            activePane = .primary
                        }
                    )
                    .overlay {
                        if isPrimaryDropTargeted {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(theme.brandAccent, lineWidth: 2)
                                .background(theme.brandAccent.opacity(0.06))
                                .allowsHitTesting(false)
                        }
                    }
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let first = urls.first(where: { WorkspaceFiles.opensInsideLeafspan($0) }) else {
                            return false
                        }
                        activePane = .primary
                        model.openFile(first)
                        return true
                    } isTargeted: { targeted in
                        isPrimaryDropTargeted = targeted
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("pks-dual-primary-note-pane")
                } trailing: {
                    SecondaryWorkspacePaneView(
                        content: trailingContent,
                        isActive: activePane == .secondary,
                        pdfReaderController: secondaryPDFReaderController,
                        pdfRequestedPage: secondaryPDFNavigation?.url == trailingContent.fileURL?.standardizedFileURL ? secondaryPDFNavigation?.page : nil,
                        pdfRequestedAnchor: secondaryPDFNavigation?.url == trailingContent.fileURL?.standardizedFileURL ? secondaryPDFNavigation?.anchor : nil,
                        pdfNavigationSequence: secondaryPDFNavigation?.url == trailingContent.fileURL?.standardizedFileURL ? (secondaryPDFNavigation?.sequence ?? 0) : 0,
                        jumpRequest: secondaryJumpRequest,
                        findRequestSequence: secondaryFindRequestSequence,
                        navigationHistory: model.navigationHistory,
                        theme: theme,
                        fontAdjustment: fontAdjustment,
                        lineAdjustment: lineAdjustment,
                        widthAdjustment: widthAdjustment,
                        root: model.root,
                        proUnlocked: ProAccess.allows(.whiteboardStudio, unlocked: purchases.unlocked),
                        onRequestPro: { presentProPaywall(.whiteboardStudio) },
                        primaryURL: currentPrimaryURL,
                        availableFiles: allOpenableWorkspaceItems,
                        recentFiles: model.recentNotes,
                        onActivate: { activePane = .secondary },
                        onSelectFile: { url in openSecondaryFile(url) },
                        onOpenInternalLink: { url, source in
                            openSecondaryInternalLink(url, relativeTo: source)
                        },
                        onHeadingNotFound: {
                            model.message = language.text("Heading not found in linked note.")
                        },
                        onSwitchFile: { openQuickPickerForSecondaryPane() },
                        onSwapWithPrimary: { await swapPrimaryAndSecondaryNote() },
                        onPromoteToPrimary: { Task { await promoteSecondaryNote() } },
                        onClose: { closeSecondaryNote() },
                        leafnoteInsertionRequest: secondaryLeafnoteInsertion?.url == trailingContent.fileURL?.standardizedFileURL
                            ? secondaryLeafnoteInsertion.map { (text: $0.text, sequence: $0.sequence) }
                            : nil,
                        onLeafnoteInsertionConsumed: { seq in
                            if secondaryLeafnoteInsertion?.sequence == seq {
                                secondaryLeafnoteInsertion = nil
                            }
                        }
                    )
                }
                .accessibilityIdentifier("pks-dual-markdown-workspace")
            } else {
                dualPrimaryBody
                    .background(theme.canvas)
                    .accessibilityIdentifier("pks-dual-markdown-workspace")
            }
        case .mindMap(let showSource):
            if showSource {
                LeafspanResizableSplit(
                    minLeadingWidth: 320,
                    minTrailingWidth: 300,
                    defaultRatio: 0.56,
                    coordinateSpaceName: "leafspan-mindmap-split",
                    ratio: $mindMapSourceSplitRatio
                ) {
                    mindMapPane
                } trailing: {
                    mindMapSourcePane
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("pks-mind-map-source-workspace")
            } else {
                mindMapPane
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("pks-mind-map-workspace")
            }
        case .pdfStudy(let url, let note, let studyMindMap):
            // Never squeeze a PDF into a thin third column beside the sidebar.
            // Small windows show one full-width surface; larger windows provide
            // a balanced, user-resizable PDF + note/mindmap workspace.
            GeometryReader { geometry in
                let splitThreshold = NotesGeometry.studySplitThreshold(showingMindMap: studyMindMap)
                let secondaryMinimumWidth: CGFloat = studyMindMap ? 460 : 340
                if geometry.size.width >= splitThreshold {
                    LeafspanResizableSplit(
                        minLeadingWidth: 400,
                        minTrailingWidth: secondaryMinimumWidth,
                        defaultRatio: studyMindMap ? 0.50 : 0.55,
                        coordinateSpaceName: "leafspan-study-split",
                        ratio: $pdfStudySplitRatio
                    ) {
                        pdfReader(url)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("pks-pdf-pane")
                    } trailing: {
                        studyNotePane(note)
                    }
                } else {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            Picker("", selection: $compactStudyShowsStudyPane) {
                                Text("PDF").tag(false)
                                Text(language.text(studyMindMap ? "Mind Map" : "Study Note")).tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 224)
                            .accessibilityIdentifier("pks-study-compact-picker")
                            Spacer(minLength: 0)
                            Text(compactStudyShowsStudyPane
                                 ? note.deletingPathExtension().lastPathComponent
                                 : url.lastPathComponent)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(compactStudyShowsStudyPane ? note.path : url.path)
                            if compactStudyShowsStudyPane {
                                if model.autoSavePending {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .accessibilityLabel(language.text("Save"))
                                }
                                studyNoteHeaderActions
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(height: NotesGeometry.secondaryToolbarHeight)
                        .background(theme.chromeToolbarSurface(for: colorScheme))
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(NotesGeometry.chromeHairline(for: colorScheme))
                                .frame(height: 0.5)
                        }

                        if compactStudyShowsStudyPane {
                            studyNotePane(note, showsHeader: false)
                        } else {
                            pdfReader(url)
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pks-study-workspace")
        }
    }

    /// Stable Read / Edit / Split host. Editor and preview keep the same SwiftUI
    /// identities while AnyLayout changes only their geometry. This preserves
    /// NSTextView/ScrollView state instead of replacing the whole document tree
    /// whenever the reading mode changes.
    private func markdownDocumentHost(
        allowsSplit: Bool = true,
        splitFallback: ReadingMode = .read
    ) -> some View {
        GeometryReader { geometry in
            let totalWidth = geometry.size.width
            let totalHeight = geometry.size.height
            let effectiveMode: ReadingMode = isLivePreviewEngine
                ? .edit
                : ((!allowsSplit && mode == .split) ? splitFallback : mode)
            let split = allowsSplit && effectiveMode == .split
            let effectiveMinLeading = min(CGFloat(270), max(160, totalWidth * 0.45))
            let effectiveMinTrailing = min(CGFloat(270), max(160, totalWidth * 0.45))
            let maxLeading = max(effectiveMinLeading, totalWidth - effectiveMinTrailing)
            let leadingWidth = split
                ? min(max(totalWidth * CGFloat(markdownSplitRatio), effectiveMinLeading), maxLeading)
                : totalWidth
            let trailingWidth = split ? max(0, totalWidth - leadingWidth) : totalWidth
            let documentLayout = split
                ? AnyLayout(HStackLayout(spacing: 0))
                : AnyLayout(ZStackLayout())

            documentLayout {
                editor
                    .frame(width: leadingWidth, height: totalHeight)
                    .opacity(effectiveMode == .read ? 0 : 1)
                    .allowsHitTesting(effectiveMode != .read)
                    .disabled(effectiveMode == .read || model.loadingNote)
                    .accessibilityHidden(effectiveMode == .read)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("pks-markdown-edit-pane")
                    .zIndex(effectiveMode == .read ? 0 : 1)

                if !isLivePreviewEngine {
                    renderedNote(live: split, renderEnabled: effectiveMode != .edit)
                        .frame(width: trailingWidth, height: totalHeight)
                        .background(theme.canvas)
                        .overlay {
                            if split {
                                theme.splitPreviewWash
                                    .allowsHitTesting(false)
                            }
                        }
                        .opacity(effectiveMode == .edit ? 0 : 1)
                        .allowsHitTesting(effectiveMode != .edit)
                        .accessibilityHidden(effectiveMode == .edit)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("pks-markdown-read-pane")
                        .zIndex(effectiveMode == .edit ? 0 : 1)
                }
            }
            .frame(width: totalWidth, height: totalHeight, alignment: .topLeading)
            .overlay(alignment: .leading) {
                if split {
                    LeafspanSplitDividerOverlay(
                        totalWidth: totalWidth,
                        minLeadingWidth: effectiveMinLeading,
                        maxLeadingWidth: maxLeading,
                        defaultRatio: 0.50,
                        coordinateSpaceName: "leafspan-md-split",
                        ratio: $markdownSplitRatio
                    )
                    .offset(x: leadingWidth - 5)
                }
            }
            .coordinateSpace(name: "leafspan-md-split")
        }
        .background(theme.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pks-markdown-document-host")
        // In Live Preview mode, LiveMarkdownTextEditor + LiveMarkdownNSTextViewRepresentable
        // handle document identity switches in-place (clearing IME/Undo/selection and resetting
        // scroll), reusing the mounted NSScrollView/NSTextView for instant switching.
        // Classic mode keeps per-document isolation so TextEditor undo/scroll never bleed.
        .id(isLivePreviewEngine ? "live-preview-host" : model.documentIdentity)
    }

    private func syncSplitScrollEnabled() {
        let isSplitMarkdown = (
            mode == .split
            && !showingMindMap
            && model.previewPDF == nil
            && secondarySession == nil
            && model.externalBody == nil
        )
        splitScrollSynchronizer.isEnabled = isSplitMarkdown
        editorPositionTracker.tracksOutlineActivity = (mode == .edit && !showingMindMap)
    }

    @ViewBuilder
    private var dualPrimaryBody: some View {
        if let leafnote = model.previewLeafnote {
            LeafnoteCanvasView(
                url: leafnote,
                targetPage: model.previewLeafnotePage,
                navigationSequence: model.previewLeafnoteNavigationSequence,
                isActive: secondaryPane == nil || activePane == .primary,
                proUnlocked: ProAccess.allows(.whiteboardStudio, unlocked: purchases.unlocked),
                onRequestPro: { presentProPaywall(.whiteboardStudio) },
                onOpenLink: { link in
                    model.openInternalLink(link, relativeTo: leafnote, openResolved: { resolved, fragment in
                        openURLInPane(resolved.standardizedFileURL, pane: .primary, fragment: fragment)
                    })
                }
            )
        } else if let image = model.previewImage {
            ImageReaderView(url: image, language: language)
        } else if let pdf = model.previewPDF {
            pdfReader(pdf)
        } else if showingMindMap && ProAccess.allows(.mindMap, unlocked: purchases.unlocked) && model.hasActiveMarkdownDocument {
            mindMapPane
        } else {
            markdownDocumentHost(allowsSplit: false)
        }
    }

    @discardableResult
    private func openSecondaryInternalLink(_ url: URL, relativeTo source: URL?) -> Bool {
        let raw = url.relativeString.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("#") {
            guard let session = secondarySession, let fragment = WorkspaceFiles.knowledgeFragment(in: raw),
                  let matched = MarkdownOutline.heading(matchingFragment: fragment, in: session.draft) else {
                model.message = language.text("Heading not found in linked note.")
                return false
            }
            activePane = .secondary; secondaryJumpRequest = SecondaryNoteJumpRequest(heading: matched); model.message = nil
            return true
        }
        let openInPrimary = NSEvent.modifierFlags.contains(.option)
        return model.openInternalLink(url, relativeTo: source, openResolved: { resolved, fragment in
            let std = resolved.standardizedFileURL
            switch SecondaryNoteLinkPolicy.resolveInPlaceSecondaryAnchor(resolvedURL: std, fragment: fragment, openInPrimary: openInPrimary, currentSecondaryURL: secondarySession?.fileURL, currentDraft: secondarySession?.draft ?? "") {
            case .notCurrentSecondary: openURLInPane(std, pane: openInPrimary ? .primary : .secondary, fragment: fragment)
            case .jumpToHeading(let matched): activePane = .secondary; secondaryJumpRequest = SecondaryNoteJumpRequest(heading: matched); model.message = nil
            case .headingNotFound: activePane = .secondary; model.message = language.text("Heading not found in linked note.")
            case .clearMessage: activePane = .secondary; model.message = nil
            }
        })
    }

    private func openSecondaryFile(_ url: URL, fragment: String? = nil) {
        let targetURL = url.standardizedFileURL
        if let primary = currentPrimaryURL,
           primary.standardizedFileURL == targetURL {
            return
        }
        let ext = targetURL.pathExtension.lowercased()
        if ["md", "markdown", "txt"].contains(ext) {
            openSecondaryNote(targetURL, fragment: fragment)
            return
        }
        let existingSession = secondarySession
        Task { @MainActor in
            if let existingSession, existingSession.isDirty {
                switch await DocumentSessionPersistence.flush(existingSession) {
                case .saved:
                    break
                case .unavailable:
                    model.message = language.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
                    return
                case .failed(let error):
                    model.message = "\(language.text("Save failed")): \(error)"
                    return
                }
            }
            if mode == .split {
                switchReadingMode(to: .read)
            }
            if ext == "pdf" {
                let pdfTarget = WorkspaceRelationshipCoordinator.pdfTarget(fromFragment: fragment)
                if pdfTarget.anchor != nil || pdfTarget.page != nil {
                    secondaryPDFNavigationSequence &+= 1
                    secondaryPDFNavigation = (url: targetURL, page: pdfTarget.page, anchor: pdfTarget.anchor, sequence: secondaryPDFNavigationSequence)
                } else if secondaryPDFNavigation?.url != targetURL {
                    secondaryPDFNavigation = nil
                }
                secondaryPane = .pdf(targetURL)
                workbenchState.openSecondary(.pdf(targetURL))
            } else if ext == "leafnote" {
                secondaryPane = .leafnote(targetURL)
                workbenchState.openSecondary(.image(targetURL))
            } else if WorkspaceFiles.isSupportedImage(targetURL) {
                secondaryPane = .image(targetURL)
                workbenchState.openSecondary(.image(targetURL))
            } else {
                return
            }
            activePane = .secondary
            syncSplitScrollEnabled()
        }
    }

    private func openSecondaryNote(_ url: URL, fragment: String? = nil) {
        guard ["md", "markdown", "txt"].contains(url.pathExtension.lowercased()) else { return }
        let targetURL = url.standardizedFileURL
        if let primary = currentPrimaryURL,
           primary.standardizedFileURL == targetURL {
            return
        }
        let existingSession = secondarySession
        Task { @MainActor in
            if let existingSession, existingSession.isDirty {
                switch await DocumentSessionPersistence.flush(existingSession) {
                case .saved:
                    break
                case .unavailable:
                    model.message = language.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
                    return
                case .failed(let error):
                    model.message = "\(language.text("Save failed")): \(error)"
                    return
                }
            }
            guard secondarySession === existingSession else { return }
            switch await DocumentSessionPersistence.openSession(
                at: targetURL,
                readingMode: isLivePreviewEngine ? .edit : .read
            ) {
            case .success(let session):
                guard secondarySession === existingSession else { return }
                if let primary = currentPrimaryURL, primary.standardizedFileURL == targetURL {
                    return
                }
                if mode == .split {
                    switchReadingMode(to: .read)
                }
                secondaryPane = .markdown(session)
                activePane = .secondary
                if model.selected != nil {
                    workbenchState.openPrimary(.markdown(UUID()))
                }
                workbenchState.openSecondary(.markdown(session.id))
                syncSplitScrollEnabled()
                if let fragment, !fragment.isEmpty {
                    if let matched = MarkdownOutline.heading(matchingFragment: fragment, in: session.draft) {
                        secondaryJumpRequest = SecondaryNoteJumpRequest(heading: matched)
                    } else {
                        model.message = language.text("Heading not found in linked note.")
                    }
                }
            case .failure(let error):
                model.message = "\(language.text("Could not open note")): \(error.localizedDescription)"
            }
        }
    }

    @discardableResult
    private func closeSecondaryNoteIfConfirmed() -> Bool {
        guard DualPaneCloseGuard.confirmClosingSecondarySession(secondarySession, language: language) else { return false }
        closeSecondaryNote()
        return true
    }

    private func closeSecondaryNote() {
        secondaryPane = nil
        activePane = .primary
        inspectorPinnedPane = nil
        isPrimaryPaneHovered = false
        secondaryOutlineHeadings = []
        secondaryOutgoingLinkPresentations = []
        secondaryJumpRequest = nil
        secondaryLeafnoteInsertion = nil
        workbenchState.closeSecondary()
        syncSplitScrollEnabled()
    }

    @MainActor
    private func promoteSecondaryNote() async {
        await DualPaneTransitionCoordinator.promoteSecondary(
            model: model,
            currentPrimaryURL: currentPrimaryURL,
            secondaryPane: secondaryPane,
            language: language,
            closeSecondary: closeSecondaryNote
        )
    }

    @MainActor
    private func swapPrimaryAndSecondaryNote() async {
        await DualPaneTransitionCoordinator.swapPrimaryAndSecondary(
            model: model,
            currentPrimaryURL: currentPrimaryURL,
            secondaryPane: secondaryPane,
            primaryReadingMode: mode,
            language: language
        ) { newSecondary, oldPrimaryURL in
            secondaryPDFNavigation = DualPaneTransitionCoordinator.resolvedSecondaryPDFNavigation(
                newSecondary: newSecondary,
                oldPrimaryURL: oldPrimaryURL,
                primaryPDFPage: model.previewPDFPage,
                primaryPDFAnchor: model.previewPDFAnchor,
                existingNavigation: secondaryPDFNavigation
            )
            secondaryPDFNavigationSequence = secondaryPDFNavigation?.sequence ?? secondaryPDFNavigationSequence
            secondaryPane = newSecondary
            workbenchState.swapPanes()
            syncSplitScrollEnabled()
        }
    }

    private var mindMapPane: some View {
        mindMapCanvas(embeddedInStudy: false)
            .background(theme.canvas)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pks-mind-map-pane")
    }

    private var mindMapSourcePane: some View {
        editor
            .background(theme.canvas)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pks-mind-map-source-pane")
    }

    private func mindMapCanvas(embeddedInStudy: Bool) -> some View {
        let sourceIdentity = model.documentIdentity
        return MindMapCanvas(
            source: primaryDraftBinding,
            selectedID: $mindMapSelectionLine,
            initialSelectionUTF16Offset: $pendingMindMapSelectionUTF16Offset,
            revision: model.draftRevision,
            presentationIdentity: sourceIdentity,
            documentURL: model.selected?.standardizedFileURL,
            canvasBackground: theme.canvas,
            presentationStore: mindMapPresentationStore,
            semanticSnapshotProvider: { identity, revision in
                await model.markdownSemanticSnapshot(
                    expectedIdentity: identity,
                    expectedRevision: revision
                )
            },
            validateSource: { expectedRevision, expectedSource in
                model.documentIdentity == sourceIdentity
                    && model.hasActiveMarkdownDocument
                    && model.draftRevision == expectedRevision
                    && model.draft == expectedSource
                    && !model.loadingNote
                    && model.externalBody == nil
            },
            isDocumentCurrent: {
                model.documentIdentity == sourceIdentity
                    && model.hasActiveMarkdownDocument
            },
            hidesNodeDetails: false,
            sourcePaneVisible: showingMindMapSourcePane,
            allowsSourcePaneToggle: !embeddedInStudy,
            showsToolbarPath: !embeddedInStudy,
            toggleSourcePane: toggleMindMapSourcePane,
            onToggleNodeDetails: {
                showingOutline.toggle()
                if showingOutline { showingBacklinks = false }
            },
            pathBreadcrumb: documentPathPresentation?.breadcrumb,
            pathFullPath: documentPathPresentation?.fullPath,
            activeMarkdownTextView: { markdownTextView(in: NSApp.keyWindow?.contentView) },
            openLink: { target in
                _ = model.openKnowledgeLink(
                    target,
                    onUnresolved: { beginLinkRepair(target) }
                )
            },
            linkHealth: { target in
                model.knowledgeLinkHealth(target)
            },
            repairLink: { target in
                beginLinkRepair(target)
            },
            linkForDroppedFile: { file in
                guard let root = model.root else { return nil }
                return WorkspaceFiles.markdownLinkForDrop(for: file, in: root)
            },
            connectNote: { nodeID in beginMindMapLink(nodeID: nodeID) },
            connectSection: { nodeID in beginMindMapLink(nodeID: nodeID, section: true) },
            createLinkedNote: { nodeID in
                Task { @MainActor in
                    await createLinkedNoteFromMindMap(nodeID: nodeID)
                }
            },
            revealSource: { line in
                if model.isAnonymousDraft {
                    model.message = language.text("Save the mind map before using note links or source navigation.")
                } else {
                    revealMarkdownLine(line)
                }
            },
            mindMapUndoTarget: embeddedInStudy ? studyMindMapUndoTarget : mindMapUndoTarget,
            mindMapUndoManager: mindMapUndoManager
        )
        .id(model.documentIdentity)
    }

    private func pdfReader(_ url: URL) -> some View {
        let isExternal = model.transientExternalURL?.standardizedFileURL == url.standardizedFileURL
        let matchesLoaded = loadedPDFURL?.standardizedFileURL == url.standardizedFileURL
        return NativePDFPreview(
            url: url,
            root: isExternal ? nil : model.root,
            document: matchesLoaded ? loadedPDFDocument : nil,
            attemptedURL: loadedPDFURL,
            loadFailure: matchesLoaded ? loadedPDFLoadFailure : nil,
            isDownloading: loadedPDFIsDownloading,
            controller: pdfReaderController,
            requestedPage: resolvePDFRequestedPage(for: url, isExternal: isExternal),
            requestedAnchor: isExternal ? nil : model.previewPDFAnchor,
            navigationSequence: model.previewPDFNavigationSequence &+ searchRequestedPDFSequence,
            onAddPageToNote: { page, selectedText, anchor in
                beginPDFCapture(pdf: url, page: page, selectedText: selectedText, anchor: anchor)
            },
            onQuoteToCurrentNote: makeQuoteToCurrentNoteAction(for: url),
            onAddHighlight: { page, quote, noteText, color, anchor in
                pdfAnnotationStore.add(
                    pdf: url, in: model.root, page: page, quote: quote,
                    note: noteText, color: color, anchor: anchor
                )
                syncPDFOverlays()
            },
            onJumpToCitedNote: jumpToCitedNoteFromPDF,
            theme: theme,
            annotationCount: pdfAnnotationStore.annotations(for: url, in: model.root).count,
            showingAnnotations: showingPDFAnnotations,
            onToggleAnnotations: togglePDFAnnotationsPanel,
            onReload: { model.reloadPreviewPDF() },
            isActive: secondaryPane == nil || activePane == .primary
        )
        .id(model.previewPDFReloadSequence)
    }

    private func resolvePDFRequestedPage(for url: URL, isExternal: Bool) -> Int? {
        if searchRequestedPDFURL?.standardizedFileURL == url.standardizedFileURL,
           let searchPage = searchRequestedPDFPage {
            return searchPage
        }
        return isExternal ? nil : model.previewPDFPage
    }

    private func makeQuoteToCurrentNoteAction(for url: URL) -> ((Int, String?, PDFSourceAnchor?) -> Void)? {
        if case .leafnote(let leafnoteURL) = secondaryPane,
           let root = model.root {
            return { page, selectedText, anchor in
                guard let destination = PDFCitationReferenceComposer.destination(
                    for: url, page: page, root: root, anchor: anchor
                ) else { return }
                let reference = PDFCitationReferenceComposer.appendingReferenceCitation(
                    quote: selectedText, destination: destination, page: page, to: ""
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !reference.isEmpty else { return }
                secondaryLeafnoteInsertionSequence &+= 1
                secondaryLeafnoteInsertion = (url: leafnoteURL.standardizedFileURL, text: reference, sequence: secondaryLeafnoteInsertionSequence)
                activePane = .secondary
            }
        }
        return PDFStudyNoteTarget.resolve(note: model.selected, pdf: url, root: model.root, externalBody: model.externalBody).map { note in
            { page, selectedText, anchor in
                quotePDFSelectionToCurrentNote(pdf: url, note: note, page: page, selectedText: selectedText, anchor: anchor)
            }
        }
    }

    private func quotePDFSelectionToCurrentNote(
        pdf url: URL,
        note: URL,
        page: Int,
        selectedText: String?,
        anchor: PDFSourceAnchor?
    ) {
        guard PDFStudyNoteTarget.resolve(
            note: model.selected, pdf: url, root: model.root, externalBody: model.externalBody
        )?.standardizedFileURL == note.standardizedFileURL else { return }
        let targetsMindMap = showingMindMap
        let existingTargetNode = targetsMindMap ? mindMapSelectionLine : nil
        Task { @MainActor in
            var targetNode = existingTargetNode
            if targetsMindMap, targetNode == nil {
                targetNode = await model.markdownSemanticSnapshot(
                    expectedIdentity: model.documentIdentity,
                    expectedRevision: model.draftRevision
                )?.nodes.first?.id
                guard model.selected?.standardizedFileURL == note.standardizedFileURL else { return }
                if mindMapSelectionLine == nil {
                    mindMapSelectionLine = targetNode
                }
            }
            let saved = await persistPDFQuoteReference(
                pdf: url, note: note, page: page, selectedText: selectedText,
                anchor: anchor, targetNode: targetNode
            )
            guard saved, model.selected?.standardizedFileURL == note.standardizedFileURL else { return }
            revealQuotedNoteIfNeeded(note, targetNode: targetNode)
        }
    }

    @MainActor
    private func persistPDFQuoteReference(
        pdf url: URL,
        note: URL,
        page: Int,
        selectedText: String?,
        anchor: PDFSourceAnchor?,
        targetNode: Int?
    ) async -> Bool {
        if targetNode == nil,
           let root = model.root,
           model.selected?.standardizedFileURL == note.standardizedFileURL,
           let destination = PDFCitationReferenceComposer.destination(
               for: url, page: page, root: root, anchor: anchor
           ) {
            model.draft = PDFCitationReferenceComposer.appendingReferenceCitation(
                quote: selectedText, destination: destination, page: page, to: model.draft
            )
            return true
        }
        return await model.appendPDFReference(
            pdf: url, page: page, selectedText: selectedText,
            anchor: anchor, to: note, mindMapNodeID: targetNode
        )
    }

    @MainActor
    private func revealQuotedNoteIfNeeded(_ note: URL, targetNode: Int?) {
        compactStudyShowsStudyPane = true
        if targetNode != nil {
            // The citation is already visible on the selected map
            // node. Keep the study/map surface rather than switching
            // to the Markdown editor and losing spatial context.
            return
        }
        showingMindMap = false
        compactStudyShowsStudyPane = true
        guard mode != .read else { return }
        pendingMarkdownReveal = MarkdownEditorRevealRequest(
            note: note.standardizedFileURL, target: .end, keepsMindMapVisible: false
        )
        Task { @MainActor in
            await Task.yield()
            applyPendingMarkdownReveal()
        }
    }

    private func jumpToCitedNoteFromPDF(sourceNote: URL, lineIndex: Int) {
        showingMindMap = false
        showingMindMapSourcePane = false
        compactStudyShowsStudyPane = true
        pendingMarkdownReveal = MarkdownEditorRevealRequest(
            note: sourceNote.standardizedFileURL,
            target: .line(lineIndex),
            keepsMindMapVisible: false
        )
        pendingEditorFocus = sourceNote
        model.openStudyNote(sourceNote)
        guard model.selected?.standardizedFileURL == sourceNote.standardizedFileURL else { return }
        pendingEditorFocus = nil
        setReadingMode(.edit, identity: sourceNote.path)
        Task { @MainActor in
            await Task.yield()
            applyPendingMarkdownReveal()
        }
    }

    private func togglePDFAnnotationsPanel() {
        let next = !showingPDFAnnotations
        if next { showingOutline = false; showingBacklinks = false }
        showingPDFAnnotations = next
    }

    @MainActor
    private func syncPDFOverlays(forceRescan: Bool = false, preserveExistingCitedRegions: Bool = false) {
        pdfOverlaySyncTask?.cancel()
        let targetPDF = model.previewPDF?.standardizedFileURL, root = model.root?.standardizedFileURL
        let cached = MacPDFOverlaySyncCoordinator.cachedBacklinksIfMatching(targetPDF: targetPDF, inspectedDocumentURL: inspectedDocumentURL, backlinks: model.backlinks, forceRescan: forceRescan)
        pdfOverlaySyncTask = MacPDFOverlaySyncCoordinator.sync(
            pdf: targetPDF, root: root, controller: pdfReaderController,
            annotationStore: pdfAnnotationStore, cachedBacklinks: cached, workspaceFiles: allOpenableWorkspaceItems,
            preserveExistingCitedRegions: preserveExistingCitedRegions
        ) { model.previewPDF?.standardizedFileURL == targetPDF && LeafspanWorkspacePathUtilities.isSamePath(model.root, root) }
    }

    @MainActor
    private func syncSecondaryPDFOverlays(forceRescan: Bool = false, preserveExistingCitedRegions: Bool = false) {
        secondaryPDFOverlaySyncTask?.cancel()
        let targetPDF: URL? = if case .pdf(let pdf) = secondaryPane { pdf.standardizedFileURL } else { nil }
        let root = model.root?.standardizedFileURL
        let cached = MacPDFOverlaySyncCoordinator.cachedBacklinksIfMatching(targetPDF: targetPDF, inspectedDocumentURL: inspectedDocumentURL, backlinks: model.backlinks, forceRescan: forceRescan)
        secondaryPDFOverlaySyncTask = MacPDFOverlaySyncCoordinator.sync(
            pdf: targetPDF, root: root, controller: secondaryPDFReaderController,
            annotationStore: pdfAnnotationStore, cachedBacklinks: cached, workspaceFiles: allOpenableWorkspaceItems,
            preserveExistingCitedRegions: preserveExistingCitedRegions
        ) { if case .pdf(let current) = secondaryPane { return current.standardizedFileURL == targetPDF && LeafspanWorkspacePathUtilities.isSamePath(model.root, root) }; return false }
    }

    @MainActor
    private func exportCurrentPDFAnnotationsToNote(for targetPDF: URL? = nil) {
        guard ProAccess.allows(.pdfStudyExport, unlocked: purchases.unlocked) else { presentProPaywall(.pdfStudyExport); return }
        guard let pdf = targetPDF ?? inspectedPDFURL ?? model.previewPDF, let root = model.root else { return }
        pdfStudyState.exportAnnotationsNote(
            for: pdf, root: root, annotationStore: pdfAnnotationStore, language: language,
            onFailure: { model.message = $0 },
            onSuccess: { url, sourcePDF in handleExportedPDFStudyNote(url, for: sourcePDF, showMindMap: false) }
        )
    }

    private func triggerPDFStudyDigestExport() {
        let pdf = inspectedPDFURL ?? model.previewPDF
        let items = pdf.map { pdfAnnotationStore.annotations(for: $0, in: model.root) } ?? []
        pdfStudyState.exportDigest(
            pdf: pdf, annotations: items, root: model.root, language: language,
            onCloudUnavailable: { model.message = language.text("PDF is in iCloud Drive and not downloaded yet.") },
            onWrite: { writePDFStudyDigest(to: $0, markdown: $1, pdf: $2) }
        )
    }

    private func writePDFStudyDigest(to destURL: URL, markdown: String, pdf: URL) {
        pdfStudyState.writeDigest(
            to: destURL, markdown: markdown, pdf: pdf, language: language,
            onFailure: { model.message = $0 },
            onSuccess: { url, sourcePDF, msg in handleExportedPDFStudyNote(url, for: sourcePDF, showMindMap: false, message: msg) }
        )
    }

    @MainActor
    private func handleExportedPDFStudyNote(_ candidate: URL, for pdf: URL, showMindMap: Bool, message: String? = nil) {
        Task { await openExportedPDFStudyMarkdown(candidate, for: pdf, showMindMap: showMindMap, message: message) }
    }

    @MainActor
    private func openExportedPDFStudyMarkdown(_ candidate: URL, for pdf: URL, showMindMap: Bool, message: String? = nil) async {
        model.refresh()
        if model.previewPDF?.standardizedFileURL == pdf.standardizedFileURL {
            model.openStudyNote(candidate); showingMindMap = showMindMap; compactStudyShowsStudyPane = true
            if !showMindMap { setReadingMode(.read, identity: candidate.path) }
            try? await Task.sleep(nanoseconds: 150_000_000); syncPDFOverlays(forceRescan: true, preserveExistingCitedRegions: true)
        } else { activePane = .primary; model.openFile(candidate); if showMindMap { showingMindMap = true } }
        if let message { model.message = message }
    }

    private func projectCurrentPDFToMindMap(
        for targetPDF: URL? = nil,
        options: LeafspanPDFMindMapProjectionOptions = .init()
    ) {
        guard ProAccess.allows(.pdfStudyExport, unlocked: purchases.unlocked) else { presentProPaywall(.pdfStudyExport); return }
        guard let pdf = targetPDF ?? inspectedPDFURL ?? model.previewPDF, let root = model.root else { return }
        let pdfStem = pdf.deletingPathExtension().lastPathComponent
        let baseName = WorkspaceChromeCopy.pdfMindMapBaseName(pdfStem: pdfStem, language: language)
        let liveSidecar = pdfAnnotationStore.sidecarRecords(for: pdf, in: root)
        let studyLanguage = language.studyLanguage
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                PDFStudyExportHelper.projectPDFToMindMap(
                    pdfURL: pdf,
                    workspaceRoot: root,
                    baseName: baseName,
                    sidecarRecords: liveSidecar,
                    options: options,
                    language: studyLanguage
                )
            }.value
            guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(model.root, root) else { return }
            guard case .success(let candidate) = result else {
                if case .failure(let failure) = result {
                    model.message = language.text(failure.message)
                }
                return
            }
            await openExportedPDFStudyMarkdown(candidate, for: pdf, showMindMap: true)
        }
    }

    private func syncCurrentPDFHighlightsToMindMap(
        pdf targetPDF: URL?,
        noteURL: URL,
        options: LeafspanPDFMindMapProjectionOptions
    ) {
        guard ProAccess.allows(.pdfStudyExport, unlocked: purchases.unlocked) else { presentProPaywall(.pdfStudyExport); return }
        guard let pdf = targetPDF, let root = model.root else { return }
        guard LeafspanPDFMindMapProjector.isEligibleMarkdownMindMapTarget(noteURL) else { return }
        let annotations = pdfAnnotationStore.sidecarRecords(for: pdf, in: root)
        let isSelectedNote = model.selected?.standardizedFileURL == noteURL.standardizedFileURL
        let syncResult: LeafspanPDFMindMapSyncResult
        if isSelectedNote {
            syncResult = PDFStudyExportHelper.syncPDFAnnotationsToMindMap(
                existingMarkdown: model.draft,
                mindMapURL: noteURL,
                pdfURL: pdf,
                workspaceRoot: root,
                annotations: annotations,
                options: options,
                language: language.studyLanguage
            )
            if syncResult.addedCount > 0 {
                model.draft = syncResult.markdown
                showingMindMap = true
            }
        } else {
            do {
                syncResult = try LeafspanPDFMindMapProjector.syncAnnotationsToFile(
                    mindMapURL: noteURL,
                    pdfURL: pdf,
                    workspaceRoot: root,
                    annotations: annotations,
                    options: options,
                    language: language.studyLanguage,
                    isEvicted: { LeafspanCloudFileInspector.hasEvictedPlaceholder(at: $0) || WorkspaceFiles.isDataless($0) }
                )
                if syncResult.addedCount > 0 {
                    model.openStudyNote(noteURL)
                    showingMindMap = true
                }
            } catch let syncError as LeafspanPDFMindMapSyncError {
                model.message = syncErrorMessage(syncError)
                return
            } catch {
                model.message = error.localizedDescription
                return
            }
        }
        guard syncResult.addedCount > 0 else {
            model.message = language.localized(
                en: "No new PDF highlights to sync.",
                zh: "没有可同步的新 PDF 批注。",
                ja: "同期する新しい PDF ハイライトはありません。"
            )
            return
        }
        model.message = language.localized(
            en: "Synced \(syncResult.addedCount) new highlight(s) to Mind Map.",
            zh: "已增量同步 \(syncResult.addedCount) 条新批注到思维导图。",
            ja: "\(syncResult.addedCount) 件の新しいハイライトをマインドマップに同期しました。"
        )
    }

    private func syncErrorMessage(_ error: LeafspanPDFMindMapSyncError) -> String {
        switch error {
        case .nonMarkdownTarget:
            return language.localized(
                en: "Only Markdown notes can be synced as a Mind Map.",
                zh: "仅 Markdown 笔记可增量同步为思维导图。",
                ja: "マインドマップとして同期できるのは Markdown ノートのみです。"
            )
        case .symbolicLinkNotAllowed:
            return language.localized(
                en: "Symbolic link targets cannot be modified.",
                zh: "不能修改符号链接目标文件。",
                ja: "シンボリックリンク先は変更できません。"
            )
        case .cloudPlaceholderNotDownloaded:
            return language.localized(
                en: "This note is in iCloud Drive and not downloaded yet.",
                zh: "该笔记位于 iCloud 云盘且尚未下载到本地。",
                ja: "このノートは iCloud Drive にあり、まだダウンロードされていません。"
            )
        case .missingTargetFile:
            return language.localized(
                en: "The target study note could not be found.",
                zh: "未找到目标学习笔记。",
                ja: "対象の学習ノートが見つかりませんでした。"
            )
        case .unreadableTargetFile:
            return language.localized(
                en: "Could not read the target study note.",
                zh: "无法读取目标学习笔记。",
                ja: "対象の学習ノートを読み込めませんでした。"
            )
        }
    }

    @ViewBuilder
    private var studyNoteHeaderActions: some View {
        StudyNoteHeaderActionsView(
            language: language,
            mode: mode,
            showModeToggle: !showingMindMap && !isLivePreviewEngine,
            onToggleMode: {
                setReadingMode(mode == .read ? .edit : .read)
                if mode == .edit { Task { @MainActor in editorFocused = true } }
            },
            onOpenNoteOnly: {
                let keepMindMap = showingMindMap
                model.closePDFPreview()
                if !keepMindMap { setReadingMode(.edit); Task { @MainActor in editorFocused = true } }
            },
            onCloseStudyPane: {
                showingMindMap = false
                model.closeStudyNote()
            }
        )
    }

    private func studyNotePane(_ note: URL, showsHeader: Bool = true) -> some View {
        StudyNotePaneContainerView(
            canvasColor: theme.canvas,
            showsHeader: showsHeader,
            isDropTargeted: $studyNoteDropTargeted,
            onDropProviders: { providers in
                handleStudyNotePaneDrop(providers, note: note)
            },
            header: {
                studyNoteHeader(note)
            },
            content: {
                // The note and map are two views of the same canonical Markdown draft.
                // Preserve the normal read/edit mode whenever the map is not visible.
                if showingMindMap {
                    mindMapCanvas(embeddedInStudy: true)
                } else {
                    // PDF Study already consumes one pane for the PDF. Keep the
                    // note surface stable and collapse Split to Edit rather than
                    // creating a third column.
                    markdownDocumentHost(allowsSplit: false, splitFallback: .edit)
                }
            }
        )
    }

    private func studyNoteHeader(_ note: URL) -> some View {
        let folderHint = NoteTreePresentation.quickOpenFolder(for: note, in: model.root)
        return StudyNoteHeaderView(
            note: note,
            folderHint: folderHint,
            language: language,
            theme: theme,
            relationshipState: model.relationshipState,
            backlinks: model.backlinks,
            showsMindMapOption: ProAccess.allows(.mindMap, unlocked: purchases.unlocked),
            showingMindMap: showingMindMap,
            canCreateLinkedNote: model.previewPDF != nil,
            autoSavePending: model.autoSavePending,
            onSetMindMapVisible: { setMindMapVisible($0) },
            onOpenStudyNote: { model.openStudyNote($0) },
            onCreateLinkedNote: {
                guard let pdf = model.previewPDF else { return }
                beginPDFCapture(
                    pdf: pdf,
                    page: pdfReaderController.referencePageForCurrentSelection(),
                    selectedText: pdfReaderController.selectedText(),
                    anchor: pdfReaderController.selectedSourceAnchor()
                )
            },
            onRevealInSidebar: { revealNoteInSidebar(note) },
            actions: { studyNoteHeaderActions }
        )
    }

    private func revealNoteInSidebar(_ note: URL) {
        let canonical = note.standardizedFileURL
        guard let root = model.root?.standardizedFileURL else { return }
        sidebarTab = .notes
        var cursor = canonical.deletingLastPathComponent()
        while cursor.path.hasPrefix(root.path) && cursor.path != root.path {
            expandedFolderPaths.insert(cursor.path)
            cursor = cursor.deletingLastPathComponent()
        }
        treeCursorPath = canonical.path
        treeRevealRequest = canonical.path
    }

    @MainActor
    private func handleStudyNotePaneDrop(_ providers: [NSItemProvider], note: URL) -> Bool {
        let customID = PDFCitationPasteboard.type.rawValue
        let plainID = UTType.utf8PlainText.identifier
        let fallbackPlainID = UTType.plainText.identifier

        let matchedProvider: NSItemProvider?
        let chosenTypeID: String
        if let custom = providers.first(where: { $0.hasItemConformingToTypeIdentifier(customID) }) {
            matchedProvider = custom
            chosenTypeID = customID
        } else if let utf8 = providers.first(where: { $0.hasItemConformingToTypeIdentifier(plainID) }) {
            matchedProvider = utf8
            chosenTypeID = plainID
        } else if let plain = providers.first(where: { $0.hasItemConformingToTypeIdentifier(fallbackPlainID) }) {
            matchedProvider = plain
            chosenTypeID = fallbackPlainID
        } else {
            return false
        }
        guard let provider = matchedProvider else { return false }

        if !showingMindMap && mode != .read && handleMarkdownDrop(providers) {
            return true
        }
        provider.loadItem(forTypeIdentifier: chosenTypeID, options: nil) { item, _ in
            guard let citation = PDFCitationPasteboard.markdown(from: item) else { return }
            Task { @MainActor in
                guard model.selected?.standardizedFileURL == note.standardizedFileURL,
                      model.externalBody == nil,
                      !model.loadingNote else { return }
                let trimmed = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
                let separator = trimmed.isEmpty ? "" : (model.draft.hasSuffix("\n\n") ? "" : (model.draft.hasSuffix("\n") ? "\n" : "\n\n"))
                model.draft += separator + citation + "\n"
                if showingMindMap {
                    setMindMapVisible(false)
                }
                // Stay in Read/Preview mode if user is reading — MarkdownPreviewPane renders
                // the newly dropped quote card immediately without yanking into Edit mode.
                if mode != .read {
                    pendingMarkdownReveal = MarkdownEditorRevealRequest(
                        note: note.standardizedFileURL,
                        target: .end,
                        keepsMindMapVisible: false
                    )
                }
            }
        }
        return true
    }

    private var editor: some View {
        GeometryReader { geometry in
            let horizontalInset: CGFloat = geometry.size.width < 560
                ? 20
                : NotesGeometry.documentInset
            let contentWidth = NotesGeometry.adaptiveDocumentWidth(
                viewportWidth: geometry.size.width,
                preferredWidth: theme.typography.pageWidth + widthAdjustment,
                horizontalInset: horizontalInset
            )
            let editorLayoutInsets = LiveMarkdownEditorLayoutInsets(
                contentWidth: contentWidth,
                horizontalInset: horizontalInset,
                trailingMinimumInset: max(horizontalInset, 28),
                topInset: NotesGeometry.editorContentTopInset(
                    showingFormattingToolbar: showMarkdownToolbar
                ),
                bottomInset: NotesGeometry.documentInset
            )
            VStack(spacing: 0) {
                if showMarkdownToolbar {
                    MarkdownFormattingToolbarView(
                        horizontalInset: horizontalInset,
                        contentWidth: contentWidth,
                        theme: theme,
                        language: language,
                        model: model,
                        loadedPDFURL: loadedPDFURL,
                        onApplyFormatting: applyMarkdownFormatting,
                        onChooseImage: chooseImageFile,
                        onPasteImage: pasteImageFromClipboard,
                        onInsertMarkdownSnippet: { snippet in
                            if let tv = markdownTextView(in: NSApp.keyWindow?.contentView) {
                                _ = MarkdownNativeCommand.replaceSelection(snippet, in: tv)
                            }
                        },
                        onOpenInSplitPane: { openInSplitPane($0) }
                    )
                }
                LeafspanAdaptiveMarkdownEditor(
                    text: primaryDraftBinding, editorFocused: $editorFocused, theme: theme,
                    fontAdjustment: fontAdjustment, lineAdjustment: lineAdjustment,
                    onOpenTags: { if let u = model.selected { FileTagEditorWindowPresenter.present(for: u, model: model, language: language) } },
                    onOpenLink: { link in
                        if model.openInternalLink(link, relativeTo: model.selected, openResolved: { r, fragment in
                            openURLInPane(r.standardizedFileURL, pane: .primary, fragment: fragment)
                        }) { return true }
                        return LeafspanLinkKind.classify(url: link, rawString: link.absoluteString) == .externalWeb ? NSWorkspace.shared.open(link) : false
                    },
                    onConfigureTextView: { tv, sv in
                        NotesGeometry.configureMarkdownEditorTextView(tv)
                        sv.hasHorizontalScroller = false
                        LeafspanScrollChrome.apply(to: sv)
                        if !model.documentIdentity.isEmpty, !model.loadingNote { editorPositionTracker.attach(to: tv, identity: model.documentIdentity) }
                        syncSplitScrollEnabled(); splitScrollSynchronizer.attachEditor(sv)
                    },
                    workspaceRoot: model.root,
                    currentNoteURL: model.selected,
                    documentIdentity: model.documentIdentity,
                    layoutInsets: editorLayoutInsets,
                    jumpRequest: liveEditorJumpRequest,
                    findRequestSequence: liveEditorFindSequence,
                    onFocusDidBegin: { activePane = .primary }
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.canvas)
                    // Only the blank 20pt page gutter toggles back to Preview.
                    // Double-clicking actual NSTextView text must still select a word.
                    .overlay(alignment: .leading) {
                        if !isLivePreviewEngine {
                            Color.clear
                                .frame(width: 20)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { switchReadingMode(to: .read) }
                                .help(language.text("Double-click the margin to preview (⌘Return)"))
                        }
                    }
                    // The old draft remains intact until an off-main file load succeeds.
                    .disabled(model.loadingNote)
                    .onDrop(
                        of: [
                            UTType(exportedAs: PDFCitationPasteboard.type.rawValue, conformingTo: .plainText),
                            .url, .fileURL
                        ],
                        isTargeted: nil
                    ) { providers, _ in
                        handleMarkdownDrop(providers)
                    }
                    .accessibilityIdentifier("pks-markdown-editor")
                    .overlay(alignment: .trailing) {
                        // Split has one rail, on its preview side.
                        if mode == .edit, !model.loadingNote, primaryShowsScrollOutlineRail {
                            let headings = MarkdownOutline.scrollHeadings(from: outlineHeadings)
                            if !headings.isEmpty {
                                MarkdownEditorScrollOutline(
                                    headings: headings,
                                    activity: editorPositionTracker.outlineActivity,
                                    ink: theme.ink,
                                    onSelect: jumpToOutlineHeading
                                )
                            }
                        }
                    }
                    .onAppear {
                        // The stable host may mount the editor while Read is
                        // visible. Defer editor-only work until it is interactive.
                        if mode != .read {
                            resetNativeEditorUndoBaseline()
                            scheduleEditorPositionTracking(expectedIdentity: model.documentIdentity)
                            Task { @MainActor in
                                await Task.yield()
                                applyPendingMarkdownReveal()
                            }
                        }
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.canvas)
        }
        .onChange(of: model.draftRevision) { _, _ in
            guard pendingMarkdownReveal != nil else { return }
            Task { @MainActor in
                await Task.yield()
                applyPendingMarkdownReveal()
            }
        }
    }

    private func applyMarkdownFormatting(_ command: String) {
        guard let textView = markdownTextView(in: NSApp.keyWindow?.contentView) else { return }
        NSApp.keyWindow?.makeFirstResponder(textView)
        editorFocused = true
        _ = MarkdownNativeCommand.perform(command, in: textView)
    }

    private func toggleMindMapSourcePane() {
        showingMindMapSourcePane.toggle()
        // Keep temporary map presentation out of the per-document reading preference.
        mode = showingMindMapSourcePane ? .edit : modeBeforeMindMap
        if showingMindMapSourcePane {
            scheduleEditorPositionTracking(expectedIdentity: model.documentIdentity)
        }
    }

    private func toggleRelationships() {
        guard ProAccess.allows(.relationships, unlocked: purchases.unlocked) else { presentProPaywall(.relationships); return }
        showingBacklinks.toggle()
        if showingBacklinks {
            showingOutline = false
            showingPDFAnnotations = false
        }
    }

    private func setMindMapVisible(_ visible: Bool) {
        guard visible != showingMindMap else { return }
        if visible {
            modeBeforeMindMap = mode
            if model.isAnonymousDraft {
                activeAnonymousMindMapID = model.anonymousDraftID
            }
            showingMindMapSourcePane = false
            if MindMapInitialSelectionResolver.shouldCaptureEditorCaret(from: modeBeforeMindMap),
               let textView = MarkdownNativeCommand.activeTextView()
                    ?? markdownTextView(in: NSApp.keyWindow?.contentView),
               textView.string == model.draft {
                // Capture intent only from a visible editing surface. Read mode
                // keeps NSTextView mounted but hidden; its stale caret must never
                // pull the newly opened map to the last Markdown node.
                pendingMindMapSelectionUTF16Offset = textView.selectedRange().location
            }
            // If there is no visible editor, retain any one-shot navigation
            // intent captured by backlink/source navigation. The Canvas consumes it.
            showingMindMap = true
            if model.previewPDF != nil {
                compactStudyShowsStudyPane = true
            }
        } else {
            // Closing the map from the toolbar is a presentation toggle, not a
            // request to jump into Markdown source. Restore exactly the mode that
            // was visible before entering the map; explicit node/source actions
            // own line navigation and editor reveals.
            let restoredMode = modeBeforeMindMap
            showingMindMap = false
            showingMindMapSourcePane = false
            activeAnonymousMindMapID = nil
            pendingMindMapSelectionUTF16Offset = nil
            pendingMarkdownReveal = nil
            mode = restoredMode
            if restoredMode != .read {
                scheduleEditorPositionTracking(expectedIdentity: model.documentIdentity)
            }
            if model.isAnonymousDraft, restoredMode == .edit {
                focusEditorAtEnd()
            }
        }
    }

    private func revealMarkdownLine(_ line: Int) {
        revealMarkdownLineIndex(
            line,
            keepMindMapVisible: showingMindMap && model.previewPDF == nil,
            preferredMindMapNodeID: line
        )
    }

    private func revealMarkdownLineIndex(
        _ line: Int,
        keepMindMapVisible: Bool = false,
        preferredMindMapNodeID: Int? = nil
    ) {
        guard let note = model.selected,
              let range = MarkdownOutline.lineRange(in: model.draft, lineIndex: line) else {
            model.message = language.text("Link target not available in this directory.")
            return
        }
        if let preferredMindMapNodeID {
            mindMapSelectionLine = preferredMindMapNodeID
            pendingMindMapSelectionUTF16Offset = nil
        } else {
            // Backlink locations are arbitrary Markdown lines. Preserve only the
            // canonical text offset; resolve the nearest node later from the
            // shared semantic snapshot if the user opens Mind Map.
            mindMapSelectionLine = nil
            pendingMindMapSelectionUTF16Offset = range.location
        }
        let needsEditorMount = keepMindMapVisible ? !showingMindMapSourcePane : (showingMindMap || mode != .edit)
        pendingMarkdownReveal = MarkdownEditorRevealRequest(
            note: note.standardizedFileURL,
            target: .line(line),
            keepsMindMapVisible: keepMindMapVisible
        )
        if keepMindMapVisible {
            showingMindMapSourcePane = true
        } else {
            showingMindMap = false
            showingMindMapSourcePane = false
            if model.previewPDF != nil { compactStudyShowsStudyPane = true }
        }
        setReadingMode(.edit)
        Task { @MainActor in
            if isLivePreviewEngine && needsEditorMount {
                try? await Task.sleep(for: .milliseconds(80))
            } else {
                await Task.yield()
            }
            applyPendingMarkdownReveal()
        }
    }

    @MainActor
    private func applyPendingMarkdownReveal() {
        guard let request = pendingMarkdownReveal, !model.loadingNote else { return }
        guard let selectedNote = model.selected,
              selectedNote.standardizedFileURL == request.note.standardizedFileURL else {
            pendingMarkdownReveal = nil; return
        }
        let presentationIsCurrent = request.keepsMindMapVisible
            ? showingMindMap && showingMindMapSourcePane
            : !showingMindMap && mode == .edit
        guard presentationIsCurrent else { pendingMarkdownReveal = nil; return }
        let nodeLine = request.keepsMindMapVisible ? mindMapSelectionLine : nil
        let jump = request.liveJumpRequest(in: model.draft, selectedNote: selectedNote, selectedNodeLine: nodeLine, documentIdentity: model.documentIdentity, nextSequence: (liveEditorJumpRequest?.sequence ?? 0) &+ 1)
        pendingMarkdownReveal = nil
        guard let jump else { return }
        editorFocused = true; liveEditorJumpRequest = jump
    }


    private func renderedNote(
        live: Bool,
        renderEnabled: Bool = true
    ) -> some View {
        MarkdownPreviewPane(source: model.body, revision: model.bodyRevision,
                            live: live,
                            renderEnabled: renderEnabled,
                            identity: model.documentIdentity,
                            theme: theme,
                            fontAdjustment: fontAdjustment,
                            lineAdjustment: lineAdjustment,
                            widthAdjustment: widthAdjustment,
                            onRepairLink: { beginLinkRepair($0) },
                            onDoubleClick: {
                                if mode == .read, model.hasActiveMarkdownDocument, model.externalBody == nil {
                                    switchReadingMode(to: .edit)
                                }
                            },
                            onAttachScrollView: { scrollView in
                                syncSplitScrollEnabled()
                                splitScrollSynchronizer.attachPreview(scrollView)
                            },
                            showsScrollOutlineRail: primaryShowsScrollOutlineRail,
                            cache: $previewCache)
            .modifier(LeafspanFlowchartBridgeModifier(model: model, language: language, onOpenInSplitPane: { openInSplitPane($0) }))
            .id(model.documentIdentity)
    }

}


