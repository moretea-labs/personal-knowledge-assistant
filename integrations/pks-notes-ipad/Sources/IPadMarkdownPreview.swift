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
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var purchases: LeafspanProPurchases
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
    @State private var saveFailed = false
    @State private var conflictCopyURL: URL?
    @State private var presentedConflictItem: LeafspanCloudConflictItem?
    @State private var loadedURL: URL?
    @State private var lastCompletedReloadVersion = 0
    @State private var scrollToHeadingID: Int?
    @State private var splitActivePane: IPadCompanionPane = .primary
    @State private var cachedHeadings: [LeafspanMarkdownHeading] = []
    @State private var showsAssetPicker = false
    @State private var isKeyboardVisible = false
    @State private var showsLocalGraph = false
    @State private var modalCoordinator = IPadMarkdownCompactModalCoordinator()
    @State private var showsTagEditor = false
    @State private var showsProPaywall = false
    @State private var mermaidConversionError: String?
    @State private var editorSelectionBox: Any?
    @State private var scrollToInsertionRange: NSRange?
    @State private var isCitationDropTargeted = false
    @State private var showingFindBar = false
    @State private var findQuery = ""
    @State private var findReplacement = ""
    @State private var findCaseSensitive = false
    @State private var showsFindReplaceRow = false
    @State private var findMatchIndex = 0
    @State private var findFocusSequence: UInt64 = 0
    @State private var isFocusMode = false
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
                saveFailed = false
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
            } else if presentation == .document && horizontalSizeClass == .compact && !isFocusMode {
                HStack(spacing: 8) {
                    modeSegmentedPill(compact: true)
                    Spacer(minLength: 4)
                    liveVoiceToolbarButton(compact: true)
                    IPadMarkdownCompactMoreMenu(
                        theme: appearance.theme,
                        canShowOutline: mode != .mindMap && !headings.isEmpty,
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
                        showsLocalGraph: $showsLocalGraph,
                        onToggleOutline: { foundation.toggleInspector(.outline, forDocumentURL: url) },
                        onManageTags: { openTagEditor() },
                        onFind: mode != .mindMap ? { openFindBar() } : nil,
                        isFocusMode: isFocusMode,
                        onToggleFocusMode: mode != .mindMap ? {
                            withAnimation(.easeInOut(duration: 0.2)) { isFocusMode.toggle() }
                        } : nil,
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
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(appearance.theme.sidebarCanvas)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(appearance.theme.hairline)
                        .frame(height: 0.5)
                }
            }
        }
        .toolbar(isFocusMode && presentation == .document ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if presentation == .document && horizontalSizeClass != .compact && isActive && !isFocusMode {
                ToolbarItem(placement: .principal) {
                    modeSegmentedPill(compact: horizontalSizeClass == .compact)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    liveVoiceToolbarButton(compact: false)
                }

                if mode != .mindMap {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            openFindBar()
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .accessibilityLabel(String(localized: "Find in Document"))
                        .accessibilityIdentifier("leafspan.markdown.find")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isFocusMode.toggle()
                            }
                        } label: {
                            Image(systemName: isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        }
                        .accessibilityLabel(String(localized: "Focus Mode"))
                        .accessibilityIdentifier("leafspan.markdown.focus")
                    }
                }

                if mode != .mindMap, !headings.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            foundation.toggleInspector(.outline, forDocumentURL: url)
                        } label: {
                            Image(systemName: "list.bullet.indent")
                        }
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
                            outlinePopover
                        }
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        openTagEditor()
                    } label: {
                        Image(systemName: "tag")
                    }
                    .accessibilityLabel(String(localized: "Manage Tags"))
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsLocalGraph.toggle()
                    } label: {
                        Image(systemName: "circle.hexagongrid")
                    }
                    .accessibilityLabel(String(localized: "Local Graph"))
                    .accessibilityIdentifier("leafspan.markdown.localGraph")
                    .popover(isPresented: $showsLocalGraph) {
                        localGraphPopover
                    }
                }
            }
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
                showsTagEditor: $showsTagEditor,
                showsProPaywall: $showsProPaywall,
                mermaidError: $mermaidConversionError,
                onTagsSaved: {
                    IPadMarkdownMemoryCache.shared.invalidate(url: url)
                    reloadToken &+= 1
                    workspace.refresh()
                }
            )
        )
        .alert(
            String(localized: "Unable to Save Document"),
            isPresented: $saveFailed
        ) {
            Button(String(localized: "OK"), role: .cancel) {}
        }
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
        }
        .focusedSceneValue(
            \.leafspanDocumentCommands,
            isActive ? documentCommandActions : nil
        )
        .onChange(of: showsLocalGraph) { _, isPresented in
            if isPresented {
                modalCoordinator.clearLocalGraphPending()
            }
        }
        .onChange(of: foundation.interaction.inspector) { _, inspector in
            if inspector == .outline {
                modalCoordinator.clearOutlinePending()
            }
        }
        .onDisappear {
            autosaveTask?.cancel()
            stopLiveVoiceCapture()
            modalCoordinator.clearAll()
            if document.isDirty && !loadFailed {
                save()
            }
            mindMapUndoTarget.reset(undoManager: undoManager)
            commandTarget.clear()
        }
        .onChange(of: url) { _, _ in
            stopLiveVoiceCapture()
            findMatchIndex = 0
        }
        .onChange(of: findQuery) { _, _ in
            findMatchIndex = 0
            if showingFindBar, let first = activeFindMatches.first {
                scrollToInsertionRange = first
            }
        }
        .onChange(of: findCaseSensitive) { _, _ in
            findMatchIndex = 0
            if showingFindBar, let first = activeFindMatches.first {
                scrollToInsertionRange = first
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if (phase == .background || phase == .inactive), document.isDirty && !loadFailed {
                autosaveTask?.cancel()
                save()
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

    private func liveVoiceToolbarButton(compact: Bool) -> some View {
        IPadLiveVoiceToolbarButton(engine: liveVoiceEngine, theme: appearance.theme, compact: compact, onTap: toggleLiveVoiceRecording)
    }

    private var liveVoiceStreamingBar: some View {
        IPadLiveVoiceStreamingBar(engine: liveVoiceEngine, theme: appearance.theme, onTogglePause: { liveVoiceEngine.togglePause(currentText: document.draft) { document.updateDraft($0) } }, onDone: { liveVoiceEngine.stopRecording() })
    }

    private func modeSegmentedPill(compact: Bool) -> some View {
        IPadMarkdownModePill(
            mode: mode,
            compact: compact,
            disabled: loadFailed,
            isLivePreview: isLivePreviewEngine,
            theme: appearance.theme,
            onSelectMode: { setMode($0) }
        )
    }

    private var markdownTextEditorView: some View {
        IPadAdaptiveMarkdownTextEditor(
            text: Binding(get: { document.draft }, set: { document.updateDraft($0) }),
            selectionBox: $editorSelectionBox,
            appearance: appearance,
            onOpenTags: { openTagEditor() },
            onOpenLink: { link in
                if onOpenLink?(link) == true { return true }
                return openInternalNoteLink(link)
            },
            forceClassicSource: mode == .split,
            workspaceRoot: workspace.root,
            currentNoteURL: url,
            wikiLinkCandidates: workspace.wikiLinkCandidates,
            headings: headings,
            scrollToHeadingID: $scrollToHeadingID,
            scrollToRange: $scrollToInsertionRange,
            undoBridge: editorUndoBridge,
            onCommitProgrammaticEdit: { before, after in
                commitProgrammaticDraftEdit(before: before, after: after)
            },
            isFocusMode: isFocusMode,
            onOpenLeafnote: { IPadMarkdownLinkResolver.openLeafnote($0, pageIndex: $1, workspace: workspace, foundation: foundation) },
            onSplitLeafnote: { IPadMarkdownLinkResolver.splitLeafnote($0, pageIndex: $1, foundation: foundation) }
        )
    }

    private var activeFindMatches: [NSRange] {
        guard showingFindBar else { return [] }
        return IPadEditorFindReplaceEngine.matches(
            for: findQuery,
            in: document.draft,
            caseSensitive: findCaseSensitive
        )
    }

    private func openFindBar() {
        guard !loadFailed else { return }
        onActivate?()
        if mode != .edit && mode != .split {
            setMode(.edit)
        }
        showingFindBar = true
        findFocusSequence &+= 1
        let matches = IPadEditorFindReplaceEngine.matches(
            for: findQuery,
            in: document.draft,
            caseSensitive: findCaseSensitive
        )
        if !matches.isEmpty {
            findMatchIndex = IPadEditorFindReplaceEngine.clampedIndex(findMatchIndex, count: matches.count)
            scrollToInsertionRange = matches[findMatchIndex]
        }
    }

    private func stepFindMatch(delta: Int) {
        guard !loadFailed else { return }
        if !showingFindBar {
            openFindBar()
            return
        }
        let matches = activeFindMatches
        guard !matches.isEmpty else { return }
        let next = IPadEditorFindReplaceEngine.steppedIndex(
            current: findMatchIndex,
            delta: delta,
            count: matches.count
        )
        findMatchIndex = next
        scrollToInsertionRange = matches[next]
    }

    private func replaceCurrentFindMatch() {
        guard !loadFailed else { return }
        let before = document.draft
        guard let result = IPadEditorFindReplaceEngine.replacingMatch(
            at: findMatchIndex,
            in: before,
            query: findQuery,
            replacement: findReplacement,
            caseSensitive: findCaseSensitive
        ) else { return }
        commitProgrammaticDraftEdit(before: before, after: result.updated)
        findMatchIndex = result.nextIndex
        if !result.matches.isEmpty {
            scrollToInsertionRange = result.matches[result.nextIndex]
        }
    }

    private func replaceAllFindMatches() {
        guard !loadFailed else { return }
        let before = document.draft
        guard let result = IPadEditorFindReplaceEngine.replacingAll(
            in: before,
            query: findQuery,
            replacement: findReplacement,
            caseSensitive: findCaseSensitive
        ) else { return }
        commitProgrammaticDraftEdit(before: before, after: result.updated)
        findMatchIndex = 0
    }

    private var editorSurface: some View {
        let findMatches = activeFindMatches
        return VStack(spacing: 0) {
            if showingFindBar {
                IPadEditorFindBar(
                    query: $findQuery,
                    replacement: $findReplacement,
                    caseSensitive: $findCaseSensitive,
                    showsReplace: $showsFindReplaceRow,
                    matchCount: findMatches.count,
                    currentIndex: findMatchIndex,
                    theme: appearance.theme,
                    focusTrigger: findFocusSequence,
                    onPrevious: { stepFindMatch(delta: -1) },
                    onNext: { stepFindMatch(delta: 1) },
                    onReplaceCurrent: { replaceCurrentFindMatch() },
                    onReplaceAll: { replaceAllFindMatches() },
                    onDismiss: {
                        showingFindBar = false
                    }
                )
            }
            ZStack(alignment: .bottom) {
                markdownTextEditorView
                    .font(appearance.bodyFont())
                    .foregroundStyle(appearance.theme.ink)
                    .lineSpacing(appearance.readingScale.lineSpacing - 1)
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(appearance.theme.canvas)
                    .accessibilityLabel(String(localized: "Markdown Editor"))

                VStack(spacing: 8) {
                    if case .error(let voiceError) = liveVoiceEngine.state, !voiceError.isEmpty {
                        Text(voiceError)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule(style: .continuous).fill(appearance.theme.surface))
                            .overlay(Capsule(style: .continuous).strokeBorder(Color.red.opacity(0.3), lineWidth: 0.75))
                    }
                    if liveVoiceEngine.isListeningOrPaused {
                        liveVoiceStreamingBar
                    }
                    if !isFocusMode {
                        editorQuickInsertBar
                    }
                }
                .padding(.bottom, 16)
                .padding(.horizontal, 16)

                if isFocusMode {
                    VStack {
                        HStack {
                            Spacer()
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    isFocusMode = false
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(String(localized: "Exit Focus Mode"))
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .foregroundStyle(appearance.theme.ink.opacity(0.85))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(appearance.theme.surface.opacity(0.92)))
                                .overlay(Capsule().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("leafspan.markdown.focus.exit")
                        }
                        .padding(.top, 12)
                        .padding(.trailing, 16)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
        .onDisappear {
            isKeyboardVisible = false
            liveVoiceStartTask?.cancel()
            liveVoiceStartTask = nil
            if liveVoiceEngine.isListeningOrPaused || liveVoiceEngine.state == .requestingPermission {
                liveVoiceEngine.stopRecording()
            }
        }
        .overlay {
            if isCitationDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(appearance.theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            handleDroppedCitation(items)
        } isTargeted: { targeted in
            isCitationDropTargeted = targeted
        }
        .sheet(isPresented: $showsAssetPicker) {
            IPadMarkdownAssetPickerSheet(
                documents: workspace.flattenedOpenableDocuments.filter { $0.kind == .handwritten || $0.kind == .image },
                onSelect: { chosen, openInSplit in
                    insertExistingAsset(chosen, openInSplit: openInSplit)
                }
            )
            .presentationDetents([.medium, .large])
        }
    }

    private var editorQuickInsertBar: some View {
        IPadMarkdownQuickInsertBar(
            theme: appearance.theme,
            canUndo: editorUndoBridge.canUndo || markdownUndoHistory.canUndo(for: document.draft) || (!isUsingLivePreviewEditor && undoManager?.canUndo == true),
            canRedo: editorUndoBridge.canRedo || markdownUndoHistory.canRedo(for: document.draft) || (!isUsingLivePreviewEditor && undoManager?.canRedo == true),
            onUndo: { IPadMarkdownUndoRouter.executeUndo(document: &document, history: &markdownUndoHistory, editorBridge: editorUndoBridge, allowsSystemUndoManager: !isUsingLivePreviewEditor, undoManager: undoManager) },
            onRedo: { IPadMarkdownUndoRouter.executeRedo(document: &document, history: &markdownUndoHistory, editorBridge: editorUndoBridge, allowsSystemUndoManager: !isUsingLivePreviewEditor, undoManager: undoManager) },
            onInsertSnippet: { appendMarkdownSnippet($0) },
            onInsertSketch: { insertLinkedSketch(template: $0) },
            onShowAssetPicker: { showsAssetPicker = true },
            onDismissKeyboard: isKeyboardVisible ? { dismissKeyboard() } : nil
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
            markdownDocuments: workspace.markdownDocuments, tagIndex: workspace.tagIndex,
            accentColor: appearance.theme.accent,
            onSelectPath: { requestLocalGraphFollowUp(.selectGraphDocument(path: $0)) },
            onOpenSideBySide: { requestLocalGraphFollowUp(.openGraphSideBySide(path: $0)) }
        )
    }

    private func insertExistingAsset(_ asset: LeafspanDocument, openInSplit: Bool) {
        IPadMarkdownPreviewActionRouter.insertExistingAsset(
            asset, relativeTo: url, openInSplit: openInSplit,
            foundation: foundation, appendSnippet: { appendMarkdownSnippet($0) }
        )
    }

    private func insertLinkedSketch(template: LeafspanHandwrittenStarterTemplate = .flowchart) {
        IPadMarkdownPreviewActionRouter.insertLinkedSketch(
            template: template, sourceURL: url, workspace: workspace,
            foundation: foundation, appendSnippet: { appendMarkdownSnippet($0) }
        )
    }

    private func convertMermaidToInteractiveCanvas(_ mermaidSource: String) {
        IPadMarkdownPreviewActionRouter.convertMermaidToInteractiveCanvas(
            mermaidSource, sourceURL: url, isCompact: horizontalSizeClass == .compact,
            workspace: workspace, foundation: foundation, purchases: purchases,
            showProPaywall: { showsProPaywall = true },
            appendSnippet: { appendMarkdownSnippet($0) },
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
            followUp, workspace: workspace, foundation: foundation,
            mode: mode, isLivePreviewEngine: isLivePreviewEngine,
            setMode: setMode, setScrollToHeadingID: { scrollToHeadingID = $0 }
        )
    }

    private var readerSurface: some View {
        IPadEditorialMarkdownReader(
            markdown: document.draft,
            sourceURL: url,
            scrollToHeadingID: $scrollToHeadingID,
            onToggleTaskOccurrence: { index in
                let before = document.draft
                if let updated = IPadMarkdownBlockParser.toggleTaskOccurrence(index, in: before) {
                    commitProgrammaticDraftEdit(before: before, after: updated)
                }
            },
            onOpenLeafnote: { IPadMarkdownLinkResolver.openLeafnote($0, pageIndex: $1, workspace: workspace, foundation: foundation) },
            onSplitLeafnote: { IPadMarkdownLinkResolver.splitLeafnote($0, pageIndex: $1, foundation: foundation) },
            onConvertMermaidToCanvas: { mermaidSource in
                convertMermaidToInteractiveCanvas(mermaidSource)
            },
            onExpand: {
                expandedRichBlock = $0
            }
        )
        .environment(
            \.openURL,
            OpenURLAction { link in
                IPadMarkdownLinkResolver.openURLActionResult(
                    for: link,
                    onOpenLink: onOpenLink,
                    openInternal: openInternalNoteLink
                )
            }
        )
        .overlay {
            if isCitationDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(appearance.theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            handleDroppedCitation(items)
        } isTargeted: { targeted in
            isCitationDropTargeted = targeted
        }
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
            workspace: workspace, foundation: foundation, scrollToHeading: { scrollToHeadingID = $0 }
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
        guard document.isDirty, !loadFailed else { return }

        autosaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, document.isDirty, !loadFailed else { return }
            save()
        }
    }

    private func openTagEditor() {
        if document.isDirty && !loadFailed {
            autosaveTask?.cancel()
            save()
        }
        showsTagEditor = true
    }

    private func save() {
        let snapshot = document
        let targetURL = url
        IPadMarkdownSaveCoordinator.shared.enqueueSave(snapshot, for: targetURL) { result in
            switch result {
            case .success(let saved):
                if document.revision == snapshot.revision {
                    document = saved
                }
                if let conflictURL = saved.lastConflictCopyURL {
                    conflictCopyURL = conflictURL
                    workspace.refresh()
                }
                saveFailed = false
                AppReviewPromptPolicy.shared.recordPositiveMilestone()
            case .failure:
                saveFailed = true
            }
        }
    }
}


