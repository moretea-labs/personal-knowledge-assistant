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
    @State private var mindMapSelectionRequest: Int?
    @State private var document = LeafspanMarkdownDocumentState()
    @State private var mode: IPadMarkdownMode = .read
    @State private var expandedRichBlock: IPadExpandedRichBlock?
    @State private var autosaveTask: Task<Void, Never>?
    @State private var saveInFlightTask: Task<Void, Never>?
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
    @State private var showsLocalGraph = false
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
        if let cached = IPadMarkdownMemoryCache.shared.cached(for: url) {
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
                    isActive: isActive
                )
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
            undoManager?.removeAllActions(withTarget: mindMapUndoTarget)
            mindMapSelectionRequest = nil
            configureMindMapUndoTarget()
            if loadedURL == url, !document.draft.isEmpty {
                applyPendingReference()
            }
            do {
                let targetURL = url
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try IPadCoordinatedFileReader.loadMarkdown(from: targetURL)
                }.value
                guard !Task.isCancelled else { return }
                IPadMarkdownMemoryCache.shared.store(loaded, for: targetURL)
                if loadedURL != url || !document.isDirty {
                    document = loaded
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
                HStack(spacing: 10) {
                    Image(systemName: "doc.text")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.accent)
                    Text(url.deletingPathExtension().lastPathComponent)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(1)
                    IPadCloudStatusBadge(url: url)
                    Spacer(minLength: 4)
                    modeSegmentedPill(compact: true)
                    liveVoiceToolbarButton(compact: true)
                    if document.isDirty {
                        Button {
                            save()
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(appearance.theme.accent)
                                .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Save"))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(appearance.theme.sidebarCanvas)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(appearance.theme.hairline)
                        .frame(height: 0.5)
                }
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
                        onManageTags: { showsTagEditor = true },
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
            if presentation == .document && horizontalSizeClass != .compact {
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
                        showsTagEditor = true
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
        .task(id: document.draft) {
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
            scheduleAutosave()
        }
        .onChange(of: editorEngineModeRaw) { _, _ in
            if isLivePreviewEngine && mode != .mindMap && mode != .edit {
                setMode(.edit)
            }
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
                Text("This file changed on disk, so your edits were saved as a conflict copy: \(conflictCopyFilename).")
            }
        }
        .focusedSceneValue(
            \.leafspanDocumentCommands,
            isActive ? documentCommandActions : nil
        )
        .onDisappear {
            autosaveTask?.cancel()
            if document.isDirty && !loadFailed {
                save()
            }
            undoManager?.removeAllActions(withTarget: mindMapUndoTarget)
            mindMapUndoTarget.apply = nil
            commandTarget.clear()
        }
        .onChange(of: scenePhase) { _, phase in
            if (phase == .background || phase == .inactive), document.isDirty && !loadFailed {
                autosaveTask?.cancel()
                save()
            }
        }
    }

    private func liveVoiceToolbarButton(compact: Bool) -> some View {
        IPadLiveVoiceToolbarButton(engine: liveVoiceEngine, theme: appearance.theme, compact: compact) {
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
            onOpenTags: { showsTagEditor = true },
            onOpenLink: onOpenLink,
            workspaceRoot: workspace.root,
            currentNoteURL: url,
            wikiLinkCandidates: workspace.wikiLinkCandidates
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
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    IPadMarkdownKeyboardAccessory(
                        theme: appearance.theme,
                        canUndo: markdownUndoHistory.canUndo || undoManager?.canUndo == true,
                        canRedo: markdownUndoHistory.canRedo || undoManager?.canRedo == true,
                        onUndo: { performMarkdownUndo() },
                        onRedo: { performMarkdownRedo() },
                        onApplyCommand: { cmd in applyMarkdownTransform { IPadMarkdownSnippetHelper.applyCommand(cmd, to: $0, selectionBox: $1) } },
                        onSmartPaste: {
                            guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
                            applyMarkdownTransform { IPadMarkdownSnippetHelper.smartPaste(text, into: $0, selectionBox: $1) }
                        },
                        onIndent: { outdent in applyMarkdownTransform { IPadMarkdownSnippetHelper.indentList(in: $0, selectionBox: $1, outdent: outdent) } },
                        onInsertSnippet: { appendMarkdownSnippet($0) },
                        onInsertSketch: { insertLinkedSketch() },
                        onShowAssetPicker: { showsAssetPicker = true }
                    )
                    Spacer()
                    Button {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                    }
                    .accessibilityLabel(String(localized: "Hide Keyboard"))
                }
            }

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
        .onDisappear {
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
            canUndo: markdownUndoHistory.canUndo || undoManager?.canUndo == true,
            canRedo: markdownUndoHistory.canRedo || undoManager?.canRedo == true,
            onUndo: { performMarkdownUndo() },
            onRedo: { performMarkdownRedo() },
            onInsertSnippet: { appendMarkdownSnippet($0) },
            onInsertSketch: { insertLinkedSketch(template: $0) },
            onShowAssetPicker: { showsAssetPicker = true }
        )
    }

    private func pushMarkdownUndoSnapshot(_ text: String) { markdownUndoHistory.push(text) }

    private func performMarkdownUndo() {
        if let prev = markdownUndoHistory.popUndo(current: document.draft) { document.updateDraft(prev) } else { undoManager?.undo() }
    }

    private func performMarkdownRedo() {
        if let next = markdownUndoHistory.popRedo(current: document.draft) { document.updateDraft(next) } else { undoManager?.redo() }
    }

    private func appendMarkdownSnippet(_ snippet: String) {
        let r = IPadMarkdownSnippetHelper.insert(snippet: snippet, into: document.draft, selectionBox: editorSelectionBox)
        applyMarkdownTransform { _, _ in IPadMarkdownSnippetHelper.EditOutput(updated: r.updated, nextSelectionBox: r.nextSelectionBox) }
    }

    private func applyMarkdownTransform(_ transform: (String, Any?) -> IPadMarkdownSnippetHelper.EditOutput?) {
        let current = document.draft
        guard let result = transform(current, editorSelectionBox) else { return }
        pushMarkdownUndoSnapshot(current)
        document.updateDraft(result.updated)
        editorSelectionBox = result.nextSelectionBox
    }

    private var localGraphPopover: some View {
        IPadLocalGraphPopover(
            centerURL: url, centerTitle: url.deletingPathExtension().lastPathComponent,
            markdown: document.draft, workspaceRoot: workspace.root,
            markdownDocuments: workspace.markdownDocuments, tagIndex: workspace.tagIndex,
            accentColor: appearance.theme.accent,
            onSelectPath: { showsLocalGraph = false; workspace.selectDocument(at: URL(fileURLWithPath: $0)) },
            onOpenSideBySide: { showsLocalGraph = false; if let doc = workspace.document(at: URL(fileURLWithPath: $0)) { foundation.activateCompanion(doc) } }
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
                foundation.closeInspector()
                if !isLivePreviewEngine && mode != .read {
                    setMode(.read)
                } else if isLivePreviewEngine && mode == .mindMap {
                    setMode(.edit)
                }
                scrollToHeadingID = idx
            }
        )
    }

    private var readerSurface: some View {
        IPadEditorialMarkdownReader(
            markdown: document.draft,
            sourceURL: url,
            scrollToHeadingID: $scrollToHeadingID,
            onToggleTaskOccurrence: { index in
                if let updated = IPadMarkdownBlockParser.toggleTaskOccurrence(index, in: document.draft) {
                    document.updateDraft(updated)
                }
            },
            onOpenLeafnote: { targetDoc in
                workspace.selectedDocument = targetDoc
            },
            onSplitLeafnote: { targetDoc in
                foundation.activateCompanion(targetDoc)
            },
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
        let prefix = document.draft.isEmpty ? "" : (document.draft.hasSuffix("\n\n") ? "" : (document.draft.hasSuffix("\n") ? "\n" : "\n\n"))
        appendMarkdownSnippet(prefix + merged + "\n")
        onActivate?()
        return true
    }

    private func openInternalNoteLink(_ link: URL) -> Bool {
        guard let match = IPadMarkdownLinkResolver.resolve(
            link: link,
            sourceURL: url,
            workspace: workspace
        ) else {
            return false
        }
        if match.kind == .pdf, let nav = LeafspanPDFNavigationTarget(url: link) {
            foundation.updateSession(document: match) { session in
                session.viewport.page = max(1, nav.page)
            }
        } else if match.kind == .handwritten,
                  let page = IPadMarkdownLinkResolver.leafnotePageNumber(from: link) {
            foundation.updateSession(document: match) { session in
                session.viewport.page = page
            }
        }
        workspace.selectedDocument = match
        return true
    }

    private var documentCommandActions: IPadDocumentCommandActions {
        commandTarget.save = save
        commandTarget.toggleEditing = toggleEditingMode
        commandTarget.toggleSplit = toggleSplitMode
        commandTarget.toggleMindMap = toggleMindMapMode
        return IPadDocumentCommandActions(
            target: commandTarget,
            canSave: document.isDirty && !loadFailed
        )
    }

    private func setMode(_ newMode: IPadMarkdownMode) {
        guard !loadFailed else { return }
        let resolved: IPadMarkdownMode = (isLivePreviewEngine && newMode != .mindMap) ? .edit : newMode
        onActivate?()
        expandedRichBlock = nil
        mode = resolved
        onPresentationModeChange?(resolved.sharedMode)
    }

    private func toggleEditingMode() {
        guard !isLivePreviewEngine else {
            if mode == .mindMap { setMode(.edit) }
            return
        }
        setMode(mode == .edit ? .read : .edit)
    }

    private func toggleSplitMode() {
        guard !isLivePreviewEngine else { return }
        setMode(mode == .split ? .read : .split)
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

        let separator: String
        if document.draft.isEmpty {
            separator = ""
        } else if document.draft.hasSuffix("\n\n") {
            separator = ""
        } else if document.draft.hasSuffix("\n") {
            separator = "\n"
        } else {
            separator = "\n\n"
        }
        document.updateDraft(document.draft + separator + reference + "\n")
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

    private func save() {
        let snapshot = document
        let targetURL = url
        let previousSave = saveInFlightTask
        saveInFlightTask = Task { @MainActor in
            await previousSave?.value
            do {
                let saved = try await Task.detached(priority: .utility) {
                    try LeafspanMarkdownFileIO.save(snapshot)
                }.value
                IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
                IPadMarkdownMemoryCache.shared.invalidate(url: targetURL)
                IPadMarkdownMemoryCache.shared.store(saved, for: targetURL)
                if document.revision == snapshot.revision {
                    document = saved
                }
                if let conflictURL = saved.lastConflictCopyURL {
                    conflictCopyFilename = conflictURL.lastPathComponent
                    workspace.refresh()
                }
                saveFailed = false
            } catch {
                saveFailed = true
            }
        }
    }
}


