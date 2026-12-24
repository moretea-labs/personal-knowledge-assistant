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
    var isActive: Bool = true
    var onActivate: (() -> Void)? = nil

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
    @State private var conflictCopyFilename: String?
    @State private var loadedURL: URL?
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
    @State private var isCitationDropTargeted = false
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
        isActive: Bool = true,
        onActivate: (() -> Void)? = nil
    ) {
        self.url = url
        self.presentation = presentation
        self.insertionRequest = insertionRequest
        self.onOpenLink = onOpenLink
        self.initialPresentationMode = initialPresentationMode
        self.onPresentationModeChange = onPresentationModeChange
        self.isActive = isActive
        self.onActivate = onActivate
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
                    splitThreshold: 760
                ) {
                    editorSurface
                } companion: {
                    readerSurface
                }
            } else if mode == .edit {
                editorSurface
            } else if let expandedRichBlock {
                IPadRichBlockExpandedView(
                    block: expandedRichBlock,
                    onClose: {
                        self.expandedRichBlock = nil
                    }
                )
            } else {
                readerSurface
            }
        }
        .background(appearance.theme.canvas)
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
                let targetURL = url
                await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: targetURL)
                guard !Task.isCancelled else { return }
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try LeafspanPerfSignpost.measure(.markdownLoad, label: "IPadMarkdownLoad") {
                        try IPadCoordinatedFileReader.loadMarkdown(from: targetURL)
                    }.value
                }.value
                guard !Task.isCancelled else { return }
                IPadMarkdownMemoryCache.shared.store(loaded, for: targetURL)
                if loadedURL != url || !document.isDirty || document.draft == loaded.draft {
                    document = loaded
                    markdownUndoHistory.reset()
                    editorUndoBridge.reset()
                }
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
                    onSave: save
                )
            } else if presentation == .document && horizontalSizeClass == .compact {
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
        .toolbar {
            if presentation == .document && horizontalSizeClass != .compact && isActive {
                ToolbarItem(placement: .principal) {
                    modeSegmentedPill(compact: horizontalSizeClass == .compact)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    liveVoiceToolbarButton(compact: false)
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
                get: { conflictCopyFilename != nil },
                set: { if !$0 { conflictCopyFilename = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {}
        } message: {
            if let conflictCopyFilename {
                Text(String(format: String(localized: "This file changed on disk, so your edits were saved as a conflict copy: %@."), conflictCopyFilename))
            }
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
            modalCoordinator.clearAll()
            if document.isDirty && !loadFailed {
                save()
            }
            mindMapUndoTarget.reset(undoManager: undoManager)
            commandTarget.clear()
        }
        .onChange(of: scenePhase) { _, phase in
            if (phase == .background || phase == .inactive), document.isDirty && !loadFailed {
                autosaveTask?.cancel()
                save()
            }
        }
    }

    private func toggleLiveVoiceRecording() {
        onActivate?()
        if liveVoiceEngine.isListeningOrPaused || liveVoiceStartTask != nil {
            liveVoiceStartTask?.cancel()
            liveVoiceStartTask = nil
            liveVoiceEngine.stopRecording()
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
            undoBridge: editorUndoBridge,
            onCommitProgrammaticEdit: { before, after in
                commitProgrammaticDraftEdit(before: before, after: after)
            },
            onOpenLeafnote: { IPadMarkdownLinkResolver.openLeafnote($0, pageIndex: $1, workspace: workspace, foundation: foundation) },
            onSplitLeafnote: { IPadMarkdownLinkResolver.splitLeafnote($0, pageIndex: $1, foundation: foundation) }
        )
    }

    private var editorSurface: some View {
        ZStack(alignment: .bottom) {
            markdownTextEditorView
            .font(appearance.bodyFont())
            .foregroundStyle(appearance.theme.ink)
            .lineSpacing(appearance.readingScale.lineSpacing - 1)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, horizontalSizeClass == .compact ? 16 : 24)
            .padding(.top, 16)
            .padding(.bottom, 76)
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
                editorQuickInsertBar
            }
            .padding(.bottom, 16)
            .padding(.horizontal, 16)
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
        let embed = IPadMarkdownSnippetHelper.embedSnippet(for: asset, relativeTo: url)
        appendMarkdownSnippet(embed)
        if openInSplit {
            foundation.activateCompanion(asset)
        }
    }

    private func insertLinkedSketch(template: LeafspanHandwrittenStarterTemplate = .flowchart) {
        let suffix = template == .flowchart ? " Flowchart" : " Sketch"
        let baseTitle = url.deletingPathExtension().lastPathComponent + suffix
        let folder = url.deletingLastPathComponent()
        Task {
            if let created = await workspace.createNewHandwrittenNote(
                title: baseTitle,
                canvasMode: .infinite,
                paperPreset: .infinite,
                orientation: .landscape,
                starterTemplate: template,
                inDirectory: folder,
                selectImmediately: false
            ) {
                let embedLine = "\n![[\(created.url.lastPathComponent)]]\n"
                appendMarkdownSnippet(embedLine)
                foundation.activateCompanion(created)
            }
        }
    }

    private func convertMermaidToInteractiveCanvas(_ mermaidSource: String) {
        guard purchases.allows(.whiteboardStudio) else { showsProPaywall = true; return }
        Task { @MainActor in
            do {
                let doc = try await IPadMermaidCanvasBridge.convert(mermaidSource: mermaidSource, sourceMarkdownURL: url, workspace: workspace, appendSnippet: { appendMarkdownSnippet($0) })
                if horizontalSizeClass == .compact { workspace.selectedDocument = doc } else { foundation.activateCompanion(doc) }
            } catch { mermaidConversionError = error.localizedDescription }
        }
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
        let plan = modalCoordinator.requestLocalGraphFollowUp(
            followUp,
            isCompact: horizontalSizeClass == .compact
        )
        if plan.shouldDismissModal {
            showsLocalGraph = false
        }
        if let immediate = plan.immediateFollowUp {
            performMarkdownModalFollowUp(immediate)
        }
    }

    private func requestOutlineFollowUp(_ followUp: IPadMarkdownModalFollowUp) {
        let plan = modalCoordinator.requestOutlineFollowUp(
            followUp,
            isCompact: horizontalSizeClass == .compact
        )
        if plan.shouldDismissModal {
            foundation.closeInspector()
        }
        if let immediate = plan.immediateFollowUp {
            performMarkdownModalFollowUp(immediate)
        }
    }

    private func performMarkdownModalFollowUp(_ followUp: IPadMarkdownModalFollowUp) {
        switch followUp {
        case .selectGraphDocument(let path):
            workspace.selectDocument(at: URL(fileURLWithPath: path))
        case .openGraphSideBySide(let path):
            if let doc = workspace.document(at: URL(fileURLWithPath: path)) {
                foundation.activateCompanion(doc)
            }
        case .selectOutlineHeading(let idx):
            let targetMode = IPadMarkdownSplitTransition.resolvedModeAfterOutlineSelection(
                currentMode: mode,
                isLivePreviewEngine: isLivePreviewEngine
            )
            if targetMode != mode {
                setMode(targetMode)
            }
            scrollToHeadingID = idx
        }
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
                if onOpenLink?(link) == true {
                    return .handled
                }
                if openInternalNoteLink(link) {
                    return .handled
                }
                return .systemAction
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
        guard loadedURL == url, !loadFailed else { return false }
        let merged = items
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("leafspan-mindmap-node:") }
            .joined(separator: "\n\n")
        guard !merged.isEmpty else { return false }
        applyMarkdownTransform { current, _ in
            let updated = IPadMarkdownSnippetHelper.appendingBlock(merged, to: current)
            let endSelection = IPadMarkdownSnippetHelper.selectionBox(
                for: NSRange(location: (updated as NSString).length, length: 0),
                in: updated,
                fallback: editorSelectionBox
            )
            return IPadMarkdownSnippetHelper.EditOutput(updated: updated, nextSelectionBox: endSelection)
        }
        onActivate?()
        return true
    }

    private func openInternalNoteLink(_ link: URL) -> Bool {
        IPadMarkdownLinkResolver.open(
            link: link,
            sourceURL: url,
            workspace: workspace,
            foundation: foundation
        )
    }

    private var documentCommandActions: IPadDocumentCommandActions {
        commandTarget.save = save
        commandTarget.toggleEditing = toggleEditingMode
        commandTarget.toggleSplit = toggleSplitMode
        commandTarget.toggleMindMap = toggleMindMapMode
        return IPadDocumentCommandActions(
            target: commandTarget,
            canSave: document.isDirty && !loadFailed,
            isSplitActive: mode == .split,
            isLivePreview: isLivePreviewEngine
        )
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func setMode(_ newMode: IPadMarkdownMode) {
        guard !loadFailed else { return }
        let resolved = IPadMarkdownSplitTransition.resolvedMode(
            requested: newMode,
            isLivePreviewEngine: isLivePreviewEngine
        )
        if resolved != .edit && resolved != .split { dismissKeyboard() }
        onActivate?()
        expandedRichBlock = nil
        mode = resolved
        onPresentationModeChange?(resolved.sharedMode)
    }

    private func toggleEditingMode() {
        guard !isLivePreviewEngine else {
            if mode == .mindMap || mode == .split { setMode(.edit) }
            return
        }
        setMode(mode == .edit ? .read : .edit)
    }

    private func toggleSplitMode() {
        guard !loadFailed else { return }
        setMode(
            IPadMarkdownSplitTransition.toggledSplitMode(
                currentMode: mode,
                isLivePreviewEngine: isLivePreviewEngine
            )
        )
    }

    private func toggleMindMapMode() {
        setMode(mode == .mindMap ? (isLivePreviewEngine ? .edit : .read) : .mindMap)
    }

    private func configureMindMapUndoTarget() {
        mindMapUndoTarget.apply = { transaction in
            document.updateDraft(transaction.afterSource)
            mindMapSelectionRequest = transaction.afterSelectionID
        }
    }

    private func commitMindMapTransaction(
        _ transaction: LeafspanMindMapEditTransaction
    ) {
        mindMapUndoTarget.registerUndo(
            for: transaction,
            undoManager: undoManager,
            actionName: IPadMermaidCanvasBridge.mindMapUndoActionName(transaction.action)
        )
        document.updateDraft(transaction.afterSource)
        mindMapSelectionRequest = transaction.afterSelectionID
    }



    private func applyPendingReference() {
        guard loadedURL == url, !loadFailed,
              let insertionRequest,
              let reference = insertionRequest.wrappedValue,
              !reference.isEmpty else { return }

        let before = document.draft
        let updated = IPadMarkdownSnippetHelper.appendingBlock(reference, to: before)
        commitProgrammaticDraftEdit(before: before, after: updated)
        insertionRequest.wrappedValue = nil
        setMode(.edit)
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
                    conflictCopyFilename = conflictURL.lastPathComponent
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


