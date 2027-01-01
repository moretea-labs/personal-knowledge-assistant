import LeafspanShared
import SwiftUI
import UIKit

struct MarkdownFilePreview: View {
    let url: URL
    var presentation: IPadMarkdownPresentation = .document
    var insertionRequest: Binding<String?>? = nil
    var onOpenLink: ((URL) -> Bool)? = nil
    var initialPresentationMode: LeafspanDocumentPresentationMode? = nil
    var onPresentationModeChange: ((LeafspanDocumentPresentationMode) -> Void)? = nil
    var pendingMarkdownAnchor: IPadPendingMarkdownAnchor? = nil
    var onConsumeMarkdownAnchor: ((UInt64) -> Void)? = nil
    var isActive: Bool = true
    var onActivate: (() -> Void)? = nil
    var onCloseStudyNote: (() -> Void)? = nil

    @Environment(\.undoManager) private var undoManager
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.locale) private var locale
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @EnvironmentObject private var appLock: IPadAppLockController
    @StateObject private var mindMapUndoTarget = IPadMindMapUndoTarget()
    @StateObject private var commandTarget = IPadDocumentCommandTarget()
    @StateObject private var liveVoiceEngine = LeafspanVoiceCaptureEngine()
    @State private var liveVoiceStartTask: Task<Void, Never>?
    @State private var markdownUndoHistory = IPadMarkdownUndoHistory()
    @StateObject private var editorUndoBridge = IPadMarkdownEditorUndoBridge()
    @State private var mindMapSelectionRequest: Int?
    @State private var document = LeafspanMarkdownDocumentState()
    @State private var mode: IPadMarkdownMode = .read
    @State private var expandedRichBlock: IPadExpandedRichBlock?
    @State private var autosaveTask: Task<Void, Never>?
    @State private var isLoadingDocument = false
    @State private var loadFailed = false
    @State private var loadErrorDetail: String?
    @State private var reloadToken = 0
    @StateObject private var saveFeedback = IPadSaveFeedbackController()
    @State private var conflictCopyURL: URL?
    @State private var presentedConflictItem: LeafspanCloudConflictItem?
    @State private var loadedURL: URL?
    @State private var lastCompletedReloadVersion = 0
    @State private var scrollToHeadingID: Int?
    @State private var splitActivePane: IPadCompanionPane = .primary
    @State private var cachedHeadings: [LeafspanMarkdownHeading] = []
    @State private var showsLocalGraph = false
    @State private var modalCoordinator = IPadMarkdownCompactModalCoordinator()
    @State private var showsTagEditor = false
    @State private var tagEditorExpectedRoot: URL?
    @State private var showsProPaywall = false
    @State private var mermaidConversionError: String?
    @State private var editorSelectionBox: Any?
    @State private var scrollToInsertionRange: NSRange?
    @State private var findSession = IPadMarkdownFindSession()
    @State private var isFocusMode = false
    @State private var suppressDisappearSave = false
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue

    private var isLivePreviewEngine: Bool {
        LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview
    }

    private var isUsingLivePreviewEditor: Bool {
        IPadMarkdownSplitTransition.usesLivePreviewEditor(
            mode: mode,
            isLivePreviewEngine: isLivePreviewEngine
        )
    }

    private var hidesNavigationBarForFocus: Bool {
        IPadMarkdownFocusModePolicy.hidesNavigationBar(isFocusMode: isFocusMode, presentation: presentation, mode: mode, loadFailed: loadFailed)
    }

    init(
        url: URL,
        presentation: IPadMarkdownPresentation = .document,
        insertionRequest: Binding<String?>? = nil,
        onOpenLink: ((URL) -> Bool)? = nil,
        initialPresentationMode: LeafspanDocumentPresentationMode? = nil,
        onPresentationModeChange: ((LeafspanDocumentPresentationMode) -> Void)? = nil,
        pendingMarkdownAnchor: IPadPendingMarkdownAnchor? = nil,
        onConsumeMarkdownAnchor: ((UInt64) -> Void)? = nil,
        isActive: Bool = true,
        onActivate: (() -> Void)? = nil,
        onCloseStudyNote: (() -> Void)? = nil
    ) {
        self.url = url
        self.presentation = presentation
        self.insertionRequest = insertionRequest
        self.onOpenLink = onOpenLink
        self.initialPresentationMode = initialPresentationMode
        self.onPresentationModeChange = onPresentationModeChange
        self.pendingMarkdownAnchor = pendingMarkdownAnchor
        self.onConsumeMarkdownAnchor = onConsumeMarkdownAnchor
        self.isActive = isActive
        self.onActivate = onActivate
        self.onCloseStudyNote = onCloseStudyNote
        if let cached = IPadMarkdownMemoryCache.shared.cachedFast(for: url) {
            _document = State(initialValue: cached)
            _loadedURL = State(initialValue: url)
        } else {
            _document = State(initialValue: LeafspanMarkdownDocumentState())
            _loadedURL = State(initialValue: nil)
        }
        _mode = State(initialValue: IPadMarkdownMode.resolvedDefault(sharedMode: initialPresentationMode))
    }

    private var headings: [LeafspanMarkdownHeading] {
        cachedHeadings
    }

    var body: some View {
        Group {
            if mode == .mindMap {
                IPadMindMapPreview(
                    markdown: Binding(
                        get: { document.draft },
                        set: { document.updateDraft($0) }
                    ),
                    selectionRequest: $mindMapSelectionRequest,
                    onCommit: commitMindMapTransaction,
                    onOpenLink: { link in
                        if onOpenLink?(link) == true { return true }
                        return openInternalNoteLink(link)
                    },
                    documentTitle: url.deletingPathExtension().lastPathComponent,
                    isContentProtected: { appLock.isNoteContentProtected(url) },
                    contentProtectionPaths: appLock.contentProtectedNotePaths,
                    isActive: isActive,
                    canUndo: mindMapUndoTarget.canUndo,
                    canRedo: mindMapUndoTarget.canRedo,
                    onUndo: { mindMapUndoTarget.undo(using: undoManager) },
                    onRedo: { mindMapUndoTarget.redo(using: undoManager) }
                ).id(url.standardizedFileURL)
            } else if mode == .split {
                IPadCompanionHost(
                    activePane: $splitActivePane,
                    primaryTitle: String(localized: "Edit"),
                    companionTitle: String(localized: "Read"),
                    splitThreshold: 760,
                    onCloseCompanion: {
                        setMode(isLivePreviewEngine ? .edit : .read)
                    }
                ) {
                    editorSurface
                } companion: {
                    readerSurface
                }
            } else if mode == .edit {
                editorSurface
            } else {
                readerSurface
            }
        }
        .background(appearance.theme.canvas)
        .modifier(IPadMarkdownFocusModeOverlayModifier(isFocusMode: $isFocusMode, presentation: presentation, mode: mode, loadFailed: loadFailed, theme: appearance.theme))
        .modifier(IPadExpandedRichBlockOverlayModifier(expandedRichBlock: $expandedRichBlock, mode: mode, noteURL: url))
        .overlay {
            IPadMarkdownLoadOverlay(
                isLoading: isLoadingDocument,
                loadFailed: loadFailed,
                errorDetail: loadErrorDetail,
                onRefresh: { reloadToken &+= 1 }
            )
        }
        .task(id: "\(url.standardizedFileURL.path)#\(reloadToken)") {
            let spinnerTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled && loadedURL != url {
                    isLoadingDocument = true
                }
            }
            defer { spinnerTask.cancel() }
            isLoadingDocument = false
            loadFailed = false
            loadErrorDetail = nil
            if loadedURL != url {
                loadedURL = nil
            }
            mindMapUndoTarget.reset(undoManager: undoManager)
            mindMapSelectionRequest = nil
            configureMindMapUndoTarget()
            if loadedURL == url, !document.draft.isEmpty {
                applyPendingReference()
            }
            do {
                let result = try await IPadMarkdownDocumentLoader.load(from: url, bypassCache: reloadToken != lastCompletedReloadVersion)
                guard !Task.isCancelled else { return }
                let loaded = result.state
                if !result.usedFreshCache { IPadMarkdownMemoryCache.shared.store(loaded, for: url) }
                let contentChanged = loadedURL != url || document.draft != loaded.draft
                if (!result.usedFreshCache || contentChanged) && (loadedURL != url || !document.isDirty || document.draft == loaded.draft) {
                    document = loaded
                    if contentChanged {
                        markdownUndoHistory.reset()
                        editorUndoBridge.reset()
                    }
                }
                lastCompletedReloadVersion = reloadToken
                loadFailed = false
                loadErrorDetail = nil
                saveFeedback.clearError()
                let launchArgs = ProcessInfo.processInfo.arguments
                if let mmIdx = launchArgs.firstIndex(of: "-LEAFSPAN_UITEST_MINDMAP_FILE"),
                   launchArgs.indices.contains(mmIdx + 1),
                   launchArgs[mmIdx + 1] == url.lastPathComponent {
                    mode = .mindMap
                } else if let spIdx = launchArgs.firstIndex(of: "-LEAFSPAN_UITEST_SPLIT_FILE"),
                          launchArgs.indices.contains(spIdx + 1),
                          launchArgs[spIdx + 1] == url.lastPathComponent {
                    mode = .split
                } else {
                    mode = IPadMarkdownMode.resolvedDefault(sharedMode: initialPresentationMode)
                }
                isFocusMode = IPadMarkdownFocusModePolicy.resolvedFocusMode(current: isFocusMode, nextMode: mode)
                onPresentationModeChange?(mode.sharedMode)
                expandedRichBlock = nil
                loadedURL = url
                isLoadingDocument = false
                applyPendingReference()
                applyPendingMarkdownAnchorIfNeeded()
            } catch {
                guard !Task.isCancelled else { return }
                document = LeafspanMarkdownDocumentState()
                loadFailed = true
                isFocusMode = IPadMarkdownFocusModePolicy.resolvedFocusModeOnLoadFailure(current: isFocusMode, loadFailed: true)
                loadErrorDetail = error.localizedDescription
                isLoadingDocument = false
            }
        }
        .onChange(of: insertionRequest?.wrappedValue) { _, _ in
            applyPendingReference()
        }
        .onAppear { applyPendingMarkdownAnchorIfNeeded() }
        .onChange(of: pendingMarkdownAnchor?.token) { _, _ in
            applyPendingMarkdownAnchorIfNeeded()
        }
        .saveErrorBanner(
            message: saveFeedback.errorMessage,
            statusMessage: saveFeedback.statusMessage,
            theme: appearance.theme,
            onRetry: { save() },
            onSaveCopy: { saveRecoveryCopy() },
            onDismiss: { saveFeedback.clearError() }
        )
        .safeAreaInset(edge: .top, spacing: 0) {
            if presentation == .studyNote {
                IPadMarkdownStudyNoteHeaderBar(
                    url: url,
                    mode: mode,
                    isLivePreview: isLivePreviewEngine,
                    isDirty: document.isDirty,
                    loadFailed: loadFailed,
                    theme: appearance.theme,
                    voiceEngine: liveVoiceEngine,
                    onSelectMode: { setMode($0) },
                    onToggleVoice: toggleLiveVoiceRecording,
                    onSave: save,
                    onClose: onCloseStudyNote
                )
            } else if presentation == .document && horizontalSizeClass == .compact && !hidesNavigationBarForFocus {
                IPadMarkdownCompactHeaderBar(
                    url: url,
                    mode: mode,
                    loadFailed: loadFailed,
                    isLivePreview: isLivePreviewEngine,
                    canShowOutline: mode != .mindMap && !headings.isEmpty,
                    isFocusMode: isFocusMode,
                    theme: appearance.theme,
                    voiceEngine: liveVoiceEngine,
                    foundation: foundation,
                    showsLocalGraph: $showsLocalGraph,
                    onSelectMode: { setMode($0) },
                    onToggleVoice: toggleLiveVoiceRecording,
                    onManageTags: { openTagEditor() },
                    onFind: { openFindBar() },
                    onToggleFocusMode: {
                        withAnimation(.easeInOut(duration: 0.2)) { isFocusMode.toggle() }
                    },
                    onOutlineDismiss: {
                        if let followUp = modalCoordinator.consumeOutlineDismissal() {
                            performMarkdownModalFollowUp(followUp)
                        }
                    },
                    onLocalGraphDismiss: {
                        if let followUp = modalCoordinator.consumeLocalGraphDismissal() {
                            performMarkdownModalFollowUp(followUp)
                        }
                    },
                    outlinePopover: { outlinePopover },
                    localGraphPopover: { localGraphPopover }
                )
            }
        }
        .toolbar(hidesNavigationBarForFocus ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            IPadMarkdownToolbarContent(
                url: url,
                isVisible: presentation == .document && horizontalSizeClass != .compact && isActive && !hidesNavigationBarForFocus,
                mode: mode,
                loadFailed: loadFailed,
                isLivePreview: isLivePreviewEngine,
                hasHeadings: !headings.isEmpty,
                isFocusMode: $isFocusMode,
                showsLocalGraph: $showsLocalGraph,
                theme: appearance.theme,
                voiceEngine: liveVoiceEngine,
                foundation: foundation,
                onSelectMode: { setMode($0) },
                onToggleVoice: toggleLiveVoiceRecording,
                onOpenFindBar: { openFindBar() },
                onManageTags: { openTagEditor() },
                outlinePopover: { outlinePopover },
                localGraphPopover: { localGraphPopover }
            )
        }
        .task(id: "\(url.standardizedFileURL.path)#\(document.revision)#\(document.draft.utf8.count)") {
            let source = document.draft
            if source.count <= 4_000 {
                cachedHeadings = LeafspanMarkdownParser.headings(in: source)
            } else {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                let parsed = await Task.detached(priority: .utility) {
                    LeafspanMarkdownParser.headings(in: source)
                }.value
                guard !Task.isCancelled else { return }
                cachedHeadings = parsed
            }
        }
        .onChange(of: document.revision) { _, _ in
            markdownUndoHistory.invalidateIfDiverged(current: document.draft)
            scheduleAutosave()
        }
        .onChange(of: editorEngineModeRaw) { _, _ in
            guard isLivePreviewEngine else { return }
            if mode != .mindMap && mode != .edit { setMode(.edit) }
        }
        .modifier(
            IPadMarkdownV14SheetsModifier(
                fileURL: url,
                expectedRoot: tagEditorExpectedRoot,
                showsTagEditor: $showsTagEditor,
                showsProPaywall: $showsProPaywall,
                mermaidError: $mermaidConversionError,
                onTagsSaved: {
                    workspace.refresh()
                }
            )
        )
        .alert(
            String(localized: "External Change Detected"),
            isPresented: Binding(
                get: { conflictCopyURL != nil },
                set: { if !$0 { conflictCopyURL = nil } }
            )
        ) {
            Button(String(localized: "Compare & Resolve")) {
                if let copyURL = conflictCopyURL {
                    let rel = workspace.root.flatMap { LeafspanWorkspaceIdentity.relativePath(of: copyURL, under: $0) } ?? copyURL.lastPathComponent
                    presentedConflictItem = LeafspanCloudConflictItem(
                        url: copyURL,
                        relativePath: rel,
                        kind: .conflictCopy,
                        unresolvedVersionCount: 0,
                        conflictCopyURLs: [copyURL]
                    )
                }
                conflictCopyURL = nil
            }
            Button(String(localized: "Later"), role: .cancel) {
                conflictCopyURL = nil
            }
        } message: {
            if let conflictCopyURL {
                Text(String(format: String(localized: "This file changed on disk, so your edits were saved as a conflict copy: %@."), conflictCopyURL.lastPathComponent))
            }
        }
        .modifier(
            IPadMarkdownDocumentLocationModifier(
                url: url,
                scenePhase: scenePhase,
                isDirty: document.isDirty,
                loadFailed: loadFailed,
                suppressDisappearSave: $suppressDisappearSave,
                autosaveTask: $autosaveTask,
                onSave: save,
                onStopLiveVoice: stopLiveVoiceCapture,
                onDidRestore: {
                    autosaveTask?.cancel()
                    autosaveTask = nil
                    IPadMarkdownMemoryCache.shared.invalidate(url: url)
                    findSession.resetForDocumentChange()
                    loadedURL = nil
                    document = LeafspanMarkdownDocumentState()
                    reloadToken &+= 1
                }
            )
        )
        .sheet(item: $presentedConflictItem) { item in
            IPadCloudConflictDetailSheet(
                item: item,
                onReplacedOriginal: {
                    IPadMarkdownMemoryCache.shared.invalidate(url: url)
                    reloadToken &+= 1
                }
            )
            .environmentObject(appearance)
            .environmentObject(workspace)
            .environmentObject(appLock)
        }
        .focusedSceneValue(
            \.leafspanDocumentCommands,
            isActive ? documentCommandActions : nil
        )
        .modifier(
            IPadLocalGraphLockGuardModifier(
                noteURL: url,
                showsLocalGraph: $showsLocalGraph,
                modalCoordinator: $modalCoordinator
            )
        )
        .onChange(of: foundation.interaction.inspector) { _, inspector in
            if inspector == .outline {
                modalCoordinator.clearOutlinePending()
            }
        }
        .onDisappear {
            autosaveTask?.cancel()
            stopLiveVoiceCapture()
            modalCoordinator.clearAll()
            if document.isDirty && !loadFailed && !suppressDisappearSave {
                save()
            }
            mindMapUndoTarget.reset(undoManager: undoManager)
            commandTarget.clear()
        }
        .onChange(of: url) { _, _ in
            suppressDisappearSave = false; saveFeedback.resetForDocumentChange()
            stopLiveVoiceCapture(); findSession.resetForDocumentChange()
        }
        .onChange(of: findSession.query) { _, _ in
            if let first = findSession.resetForQueryOrCaseChange(in: document.draft) {
                scrollToInsertionRange = first
            }
        }
        .onChange(of: findSession.caseSensitive) { _, _ in
            if let first = findSession.resetForQueryOrCaseChange(in: document.draft) {
                scrollToInsertionRange = first
            }
        }
        .onChange(of: findSession.wholeWord) { _, _ in
            if let first = findSession.resetForQueryOrCaseChange(in: document.draft) {
                scrollToInsertionRange = first
            }
        }
        .onChange(of: findSession.useRegex) { _, _ in
            if let first = findSession.resetForQueryOrCaseChange(in: document.draft) {
                scrollToInsertionRange = first
            }
        }
    }

    private func stopLiveVoiceCapture() {
        liveVoiceStartTask?.cancel()
        liveVoiceStartTask = nil
        if liveVoiceEngine.isListeningOrPaused || liveVoiceEngine.state == .requestingPermission {
            liveVoiceEngine.stopRecording()
        }
    }

    private func toggleLiveVoiceRecording() {
        onActivate?()
        if liveVoiceEngine.isListeningOrPaused || liveVoiceStartTask != nil {
            stopLiveVoiceCapture()
        } else {
            if mode != .edit && mode != .split { setMode(.edit) }
            let seedText = document.draft
            liveVoiceStartTask?.cancel()
            liveVoiceStartTask = Task {
                await liveVoiceEngine.startRecording(existingText: seedText) { document.updateDraft($0) }
                if Task.isCancelled && liveVoiceEngine.isListeningOrPaused {
                    liveVoiceEngine.stopRecording()
                }
                liveVoiceStartTask = nil
            }
        }
    }

    private func openFindBar() {
        guard !loadFailed else { return }
        onActivate?()
        if mode != .edit && mode != .split {
            setMode(.edit)
        }
        if let range = findSession.open(in: document.draft) {
            scrollToInsertionRange = range
        }
    }

    private func stepFindMatch(delta: Int) {
        guard !loadFailed else { return }
        if !findSession.isPresented {
            openFindBar()
            return
        }
        if let range = findSession.step(delta: delta, in: document.draft) {
            scrollToInsertionRange = range
        }
    }

    private func replaceCurrentFindMatch() {
        guard !loadFailed else { return }
        let before = document.draft
        guard let result = findSession.replaceCurrent(in: before) else { return }
        commitProgrammaticDraftEdit(before: before, after: result.updated)
        if let scrollTo = result.scrollTo {
            scrollToInsertionRange = scrollTo
        }
    }

    private func replaceAllFindMatches() {
        guard !loadFailed else { return }
        let before = document.draft
        guard let updated = findSession.replaceAll(in: before) else { return }
        commitProgrammaticDraftEdit(before: before, after: updated)
    }

    private var editorSurface: some View {
        IPadMarkdownEditorSurface(
            url: url,
            draft: Binding(get: { document.draft }, set: { document.updateDraft($0) }),
            selectionBox: $editorSelectionBox,
            scrollToHeadingID: $scrollToHeadingID,
            scrollToRange: $scrollToInsertionRange,
            findSession: $findSession,
            isFocusMode: $isFocusMode,
            forceClassicSource: mode == .split,
            headings: headings,
            undoBridge: editorUndoBridge,
            liveVoiceEngine: liveVoiceEngine,
            canUndo: editorUndoBridge.canUndo || markdownUndoHistory.canUndo(for: document.draft) || (!isUsingLivePreviewEditor && undoManager?.canUndo == true),
            canRedo: editorUndoBridge.canRedo || markdownUndoHistory.canRedo(for: document.draft) || (!isUsingLivePreviewEditor && undoManager?.canRedo == true),
            onUndo: { IPadMarkdownUndoRouter.executeUndo(document: &document, history: &markdownUndoHistory, editorBridge: editorUndoBridge, allowsSystemUndoManager: !isUsingLivePreviewEditor, undoManager: undoManager) },
            onRedo: { IPadMarkdownUndoRouter.executeRedo(document: &document, history: &markdownUndoHistory, editorBridge: editorUndoBridge, allowsSystemUndoManager: !isUsingLivePreviewEditor, undoManager: undoManager) },
            onStepFindMatch: { stepFindMatch(delta: $0) },
            onReplaceCurrentFindMatch: { replaceCurrentFindMatch() },
            onReplaceAllFindMatches: { replaceAllFindMatches() },
            onCommitProgrammaticEdit: { before, after in
                commitProgrammaticDraftEdit(before: before, after: after)
            },
            onInsertSnippet: { appendMarkdownSnippet($0) },
            onInsertSketch: { insertLinkedSketch(template: $0) },
            onInsertExistingAsset: { chosen, openInSplit in
                insertExistingAsset(chosen, openInSplit: openInSplit)
            },
            onOpenTags: { openTagEditor() },
            onOpenLink: { link in
                if onOpenLink?(link) == true { return true }
                return openInternalNoteLink(link)
            },
            onDropCitation: handleDroppedCitation,
            onDisappearCleanup: stopLiveVoiceCapture
        )
    }

    private func commitProgrammaticDraftEdit(before: String, after: String) {
        guard before != after else { return }
        onActivate?()
        markdownUndoHistory.push(before: before, after: after, prefersDocumentUndo: true)
        document.updateDraft(after)
    }

    private func appendMarkdownSnippet(_ snippet: String) {
        let r = IPadMarkdownSnippetHelper.insert(snippet: snippet, into: document.draft, selectionBox: editorSelectionBox)
        applyMarkdownTransform { _, _ in IPadMarkdownSnippetHelper.EditOutput(updated: r.updated, nextSelectionBox: r.nextSelectionBox) }
    }

    private func applyMarkdownTransform(_ transform: (String, Any?) -> IPadMarkdownSnippetHelper.EditOutput?) {
        onActivate?()
        let current = document.draft
        guard let result = transform(current, editorSelectionBox) else { return }
        let prefersDocumentUndo = !isUsingLivePreviewEditor || editorUndoBridge.isSegmentedMode || !editorUndoBridge.hasAttachedTextView
        markdownUndoHistory.push(before: current, after: result.updated, prefersDocumentUndo: prefersDocumentUndo)
        document.updateDraft(result.updated)
        editorSelectionBox = result.nextSelectionBox
    }

    private var localGraphPopover: some View {
        IPadLocalGraphPopover(
            centerURL: url, centerTitle: url.deletingPathExtension().lastPathComponent,
            markdown: document.draft, workspaceRoot: workspace.root,
            markdownDocuments: workspace.markdownDocuments,
            accentColor: appearance.theme.accent,
            onSelectPath: { requestLocalGraphFollowUp(.selectGraphDocument(path: $0)) },
            onOpenSideBySide: { requestLocalGraphFollowUp(.openGraphSideBySide(path: $0)) },
            onCommitDraftEdit: { before, after in commitProgrammaticDraftEdit(before: before, after: after) },
            onWorkspaceMutated: { workspace.refresh() }
        )
        .environmentObject(appLock)
    }

    private func insertExistingAsset(_ asset: LeafspanDocument, openInSplit: Bool) {
        IPadMarkdownPreviewActionRouter.insertExistingAsset(
            asset, relativeTo: url, openInSplit: openInSplit,
            foundation: foundation, appLock: appLock, appendSnippet: { appendMarkdownSnippet($0) }
        )
    }

    private func insertLinkedSketch(template: LeafspanHandwrittenStarterTemplate = .flowchart) {
        IPadMarkdownPreviewActionRouter.insertLinkedSketch(
            template: template, sourceURL: url, language: LeafspanStudyLanguage.resolve(locale: locale),
            workspace: workspace, foundation: foundation, appLock: appLock, appendSnippet: { appendMarkdownSnippet($0) }
        )
    }

    private func convertMermaidToInteractiveCanvas(_ mermaidSource: String) {
        IPadMarkdownPreviewActionRouter.convertMermaidToInteractiveCanvas(
            mermaidSource, sourceURL: url, currentMarkdown: { document.draft },
            language: LeafspanStudyLanguage.resolve(locale: locale),
            isCompact: horizontalSizeClass == .compact,
            workspace: workspace, foundation: foundation, purchases: purchases, appLock: appLock,
            showProPaywall: { showsProPaywall = true },
            commitEdit: { before, after in commitProgrammaticDraftEdit(before: before, after: after) },
            onError: { mermaidConversionError = $0 }
        )
    }

    private var outlinePopover: some View {
        IPadMarkdownOutlineSheet(
            headings: headings,
            theme: appearance.theme,
            onSelectHeading: { idx in
                requestOutlineFollowUp(.selectOutlineHeading(index: idx))
            }
        )
    }

    private func requestLocalGraphFollowUp(_ followUp: IPadMarkdownModalFollowUp) {
        let plan = modalCoordinator.requestLocalGraphFollowUp(followUp, isCompact: horizontalSizeClass == .compact)
        if plan.shouldDismissModal { showsLocalGraph = false }
        if let immediate = plan.immediateFollowUp { performMarkdownModalFollowUp(immediate) }
    }

    private func requestOutlineFollowUp(_ followUp: IPadMarkdownModalFollowUp) {
        let plan = modalCoordinator.requestOutlineFollowUp(followUp, isCompact: horizontalSizeClass == .compact)
        if plan.shouldDismissModal { foundation.closeInspector() }
        if let immediate = plan.immediateFollowUp { performMarkdownModalFollowUp(immediate) }
    }

    private func performMarkdownModalFollowUp(_ followUp: IPadMarkdownModalFollowUp) {
        IPadMarkdownPreviewActionRouter.handleFollowUp(
            followUp, workspace: workspace, foundation: foundation, appLock: appLock, sourceURL: url,
            mode: mode, isLivePreviewEngine: isLivePreviewEngine,
            setMode: setMode, setScrollToHeadingID: { scrollToHeadingID = $0 }
        )
    }

    private var readerSurface: some View {
        IPadMarkdownReaderSurface(
            markdown: document.draft,
            sourceURL: url,
            scrollToHeadingID: $scrollToHeadingID,
            theme: appearance.theme,
            onToggleTaskOccurrence: { index in
                let before = document.draft
                if let updated = IPadMarkdownBlockParser.toggleTaskOccurrence(index, in: before) {
                    commitProgrammaticDraftEdit(before: before, after: updated)
                }
            },
            onOpenLeafnote: { IPadMarkdownLinkResolver.openLeafnote($0, pageIndex: $1, workspace: workspace, foundation: foundation) },
            onSplitLeafnote: { IPadMarkdownLinkResolver.splitLeafnote($0, pageIndex: $1, foundation: foundation, appLock: appLock) },
            onConvertMermaidToCanvas: { mermaidSource in
                convertMermaidToInteractiveCanvas(mermaidSource)
            },
            onExpand: {
                expandedRichBlock = $0
            },
            onOpenLink: onOpenLink,
            openInternal: openInternalNoteLink,
            onDropCitation: handleDroppedCitation
        )
    }

    private func handleDroppedCitation(_ items: [String]) -> Bool {
        guard loadedURL == url, !loadFailed,
              let merged = IPadMarkdownPreviewActionRouter.droppedCitationMergedText(items) else { return false }
        applyMarkdownTransform { current, _ in
            IPadMarkdownPreviewActionRouter.droppedCitationOutput(
                merged: merged, current: current, fallbackSelection: editorSelectionBox
            )
        }
        onActivate?()
        return true
    }

    private func openInternalNoteLink(_ link: URL) -> Bool {
        IPadMarkdownLinkResolver.openOrScrollToAnchor(
            link: link, sourceURL: url, draft: document.draft, cachedHeadings: cachedHeadings,
            workspace: workspace, foundation: foundation, scrollToHeading: { headingID in
                if mode == .mindMap {
                    setMode(isLivePreviewEngine ? .edit : .read)
                }
                scrollToHeadingID = headingID
            }
        )
    }

    private var documentCommandActions: IPadDocumentCommandActions {
        commandTarget.save = save; commandTarget.toggleEditing = toggleEditingMode
        commandTarget.toggleSplit = toggleSplitMode; commandTarget.toggleMindMap = toggleMindMapMode
        commandTarget.find = openFindBar
        commandTarget.findNext = { stepFindMatch(delta: 1) }
        commandTarget.findPrevious = { stepFindMatch(delta: -1) }
        return IPadDocumentCommandActions(target: commandTarget, canSave: document.isDirty && !loadFailed, isSplitActive: mode == .split, isLivePreview: isLivePreviewEngine)
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func setMode(_ newMode: IPadMarkdownMode) {
        guard !loadFailed else { return }
        let resolved = IPadMarkdownSplitTransition.resolvedMode(requested: newMode, isLivePreviewEngine: isLivePreviewEngine)
        if resolved != .edit && resolved != .split { dismissKeyboard() }
        onActivate?(); expandedRichBlock = nil; mode = resolved
        isFocusMode = IPadMarkdownFocusModePolicy.resolvedFocusMode(current: isFocusMode, nextMode: resolved)
        onPresentationModeChange?(resolved.sharedMode)
    }

    private func toggleEditingMode() {
        guard !isLivePreviewEngine else { if mode == .mindMap || mode == .split { setMode(.edit) }; return }
        setMode(mode == .edit ? .read : .edit)
    }

    private func toggleSplitMode() {
        guard !loadFailed else { return }
        setMode(IPadMarkdownSplitTransition.toggledSplitMode(currentMode: mode, isLivePreviewEngine: isLivePreviewEngine))
    }

    private func toggleMindMapMode() { setMode(mode == .mindMap ? (isLivePreviewEngine ? .edit : .read) : .mindMap) }

    private func configureMindMapUndoTarget() {
        mindMapUndoTarget.apply = { transaction in
            document.updateDraft(transaction.afterSource)
            mindMapSelectionRequest = transaction.afterSelectionID
        }
    }

    private func commitMindMapTransaction(_ transaction: LeafspanMindMapEditTransaction) {
        mindMapUndoTarget.registerUndo(for: transaction, undoManager: undoManager, actionName: IPadMermaidCanvasBridge.mindMapUndoActionName(transaction.action))
        document.updateDraft(transaction.afterSource)
        mindMapSelectionRequest = transaction.afterSelectionID
    }



    private func applyPendingMarkdownAnchorIfNeeded() {
        IPadMarkdownLinkResolver.applyPendingAnchor(
            pendingMarkdownAnchor, loadedURL: loadedURL, documentURL: url,
            loadFailed: loadFailed, draft: document.draft, cachedHeadings: cachedHeadings,
            mode: mode, isLivePreviewEngine: isLivePreviewEngine,
            setMode: setMode, scrollToHeading: { scrollToHeadingID = $0 },
            consumeToken: onConsumeMarkdownAnchor
        )
    }

    private func applyPendingReference() {
        guard loadedURL == url, !loadFailed,
              let insertionRequest,
              let reference = insertionRequest.wrappedValue,
              !reference.isEmpty else { return }

        let before = document.draft
        let appended = IPadMarkdownSnippetHelper.appendingBlockWithRange(reference, to: before)
        commitProgrammaticDraftEdit(before: before, after: appended.updated)
        insertionRequest.wrappedValue = nil
        setMode(.edit)
        if #available(iOS 18.0, *) {
            editorSelectionBox = TextSelection(insertionPoint: appended.updated.endIndex)
        }
        scrollToInsertionRange = appended.insertedRange
    }

    private func scheduleAutosave() {
        autosaveTask?.cancel()
        guard document.isDirty, !loadFailed, !suppressDisappearSave else { return }

        autosaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, document.isDirty, !loadFailed, !suppressDisappearSave else { return }
            save()
        }
    }

    private func openTagEditor() {
        guard !loadFailed,
              !appLock.isLocked,
              !appLock.isNoteContentProtected(url) else {
            return
        }
        if document.isDirty {
            autosaveTask?.cancel()
            save()
        }
        tagEditorExpectedRoot = workspace.root?.standardizedFileURL
        showsTagEditor = true
    }

    private func save() {
        let snapshot = document
        let targetURL = url
        IPadMarkdownSaveCoordinator.shared.enqueueSave(snapshot, for: targetURL) { result in
            guard targetURL.standardizedFileURL == url.standardizedFileURL else { return }
            switch result {
            case .success(let saved):
                if document.revision == snapshot.revision {
                    document = saved
                }
                if let conflictURL = saved.lastConflictCopyURL {
                    conflictCopyURL = conflictURL
                    workspace.refresh()
                }
                saveFeedback.clearError()
                AppReviewPromptPolicy.shared.recordPositiveMilestone()
            case .failure(let error):
                saveFeedback.recordFailure(error.localizedDescription)
            }
        }
    }

    private func saveRecoveryCopy() {
        let targetURL = url
        IPadSaveRecoveryHelper.performMarkdownRecoveryCopy(text: document.draft, targetURL: targetURL, encoding: document.textEncoding, lineEnding: document.lineEnding, isStillCurrent: { url.standardizedFileURL == targetURL.standardizedFileURL }, onSuccess: { msg in saveFeedback.clearError(); workspace.refresh(); saveFeedback.showStatus(msg) }, onError: { saveFeedback.recordFailure($0) })
    }
}


