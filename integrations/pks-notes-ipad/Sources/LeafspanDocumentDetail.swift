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

private final class IPadMindMapUndoTarget: NSObject, ObservableObject {
    var apply: ((LeafspanMindMapEditTransaction) -> Void)?

    func registerUndo(
        for transaction: LeafspanMindMapEditTransaction,
        undoManager: UndoManager?,
        actionName: String
    ) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            target.perform(
                transaction.reversed,
                undoManager: undoManager,
                actionName: actionName
            )
        }
        undoManager.setActionName(actionName)
    }

    private func perform(
        _ transaction: LeafspanMindMapEditTransaction,
        undoManager: UndoManager,
        actionName: String
    ) {
        apply?(transaction)
        registerUndo(
            for: transaction,
            undoManager: undoManager,
            actionName: actionName
        )
    }
}

private enum IPadMarkdownMode: CaseIterable, Equatable {
    case read
    case split
    case edit
    case mindMap

    init(sharedMode: LeafspanDocumentPresentationMode?) {
        switch sharedMode {
        case .edit:
            self = .edit
        case .mindMap:
            self = .mindMap
        default:
            self = .read
        }
    }

    var sharedMode: LeafspanDocumentPresentationMode {
        switch self {
        case .read:
            .read
        case .split, .edit:
            .edit
        case .mindMap:
            .mindMap
        }
    }

    var title: String {
        switch self {
        case .read:
            String(localized: "Read")
        case .split:
            String(localized: "Split")
        case .edit:
            String(localized: "Edit")
        case .mindMap:
            String(localized: "Mind Map")
        }
    }

    var symbolName: String {
        switch self {
        case .read:
            "book"
        case .split:
            "rectangle.split.2x1"
        case .edit:
            "square.and.pencil"
        case .mindMap:
            "point.3.connected.trianglepath.dotted"
        }
    }
}

private enum IPadMarkdownPresentation {
    case document
    case studyNote
}

private final class IPadMarkdownMemoryCache: @unchecked Sendable {
    static let shared = IPadMarkdownMemoryCache()

    private final class Box {
        let state: LeafspanMarkdownDocumentState
        init(_ state: LeafspanMarkdownDocumentState) { self.state = state }
    }

    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 16
        c.totalCostLimit = 8 * 1024 * 1024
        return c
    }()
    private let lock = NSLock()
    private var keysByPath: [String: Set<NSString>] = [:]
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.evictAll()
        }
    }

    private func cacheKey(for url: URL) -> NSString {
        let path = url.standardizedFileURL.path
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let mtimeMs = Int64(((values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000).rounded())
        let size = values?.fileSize ?? 0
        return "\(path)#\(mtimeMs)#\(size)" as NSString
    }

    func cached(for url: URL) -> LeafspanMarkdownDocumentState? {
        cache.object(forKey: cacheKey(for: url))?.state
    }

    func store(_ state: LeafspanMarkdownDocumentState, for url: URL) {
        let path = url.standardizedFileURL.path
        let key = cacheKey(for: url)
        let cost = max(1, state.draft.utf8.count)
        cache.setObject(Box(state), forKey: key, cost: cost)
        lock.lock()
        keysByPath[path, default: []].insert(key)
        lock.unlock()
    }

    func invalidate(url: URL) {
        let path = url.standardizedFileURL.path
        lock.lock()
        let keys = keysByPath.removeValue(forKey: path) ?? []
        lock.unlock()
        for key in keys {
            cache.removeObject(forKey: key)
        }
    }

    func evictAll() {
        cache.removeAllObjects()
        lock.lock()
        keysByPath.removeAll()
        lock.unlock()
    }
}

private struct MarkdownFilePreview: View {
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
    @StateObject private var mindMapUndoTarget = IPadMindMapUndoTarget()
    @StateObject private var commandTarget = IPadDocumentCommandTarget()
    @State private var markdownUndoStack: [String] = []
    @State private var markdownRedoStack: [String] = []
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
    @State private var editorSelectionBox: Any?
    @State private var isCitationDropTargeted = false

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
        _mode = State(initialValue: IPadMarkdownMode(sharedMode: initialPresentationMode))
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
            if isLoadingDocument {
                ZStack {
                    appearance.theme.canvas
                    ProgressView()
                        .controlSize(.regular)
                }
            } else if loadFailed {
                ZStack {
                    appearance.theme.canvas
                    ContentUnavailableView {
                        Label(
                            String(localized: "Unable to Open Document"),
                            systemImage: "exclamationmark.triangle"
                        )
                    } description: {
                        if let loadErrorDetail, !loadErrorDetail.isEmpty {
                            Text(loadErrorDetail)
                        }
                    } actions: {
                        Button(String(localized: "Refresh")) {
                            reloadToken &+= 1
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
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
                    mode = IPadMarkdownMode(
                        sharedMode: initialPresentationMode
                    )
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
                    Spacer(minLength: 4)
                    modeSegmentedPill(compact: true)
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
                    if mode != .mindMap, !headings.isEmpty {
                        Button {
                            foundation.toggleInspector(.outline, forDocumentURL: url)
                        } label: {
                            Image(systemName: "list.bullet.indent")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(appearance.theme.ink)
                                .frame(width: 32, height: 32)
                                .background(Circle().fill(appearance.theme.surface))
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
                            outlinePopover
                        }
                    }

                    Button {
                        showsLocalGraph.toggle()
                    } label: {
                        Image(systemName: "circle.hexagongrid")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(appearance.theme.ink)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(appearance.theme.surface))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Local Graph"))
                    .accessibilityIdentifier("leafspan.markdown.localGraph")
                    .popover(isPresented: $showsLocalGraph) {
                        IPadLocalGraphPopover(
                            centerURL: url,
                            centerTitle: url.deletingPathExtension().lastPathComponent,
                            markdown: document.draft,
                            workspaceRoot: workspace.root,
                            markdownDocuments: workspace.markdownDocuments,
                            tagIndex: workspace.tagIndex,
                            accentColor: appearance.theme.accent,
                            onSelectPath: { path in
                                showsLocalGraph = false
                                workspace.selectDocument(at: URL(fileURLWithPath: path))
                            }
                        )
                    }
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
                        showsLocalGraph.toggle()
                    } label: {
                        Image(systemName: "circle.hexagongrid")
                    }
                    .accessibilityLabel(String(localized: "Local Graph"))
                    .accessibilityIdentifier("leafspan.markdown.localGraph")
                    .popover(isPresented: $showsLocalGraph) {
                        IPadLocalGraphPopover(
                            centerURL: url,
                            centerTitle: url.deletingPathExtension().lastPathComponent,
                            markdown: document.draft,
                            workspaceRoot: workspace.root,
                            markdownDocuments: workspace.markdownDocuments,
                            tagIndex: workspace.tagIndex,
                            accentColor: appearance.theme.accent,
                            onSelectPath: { path in
                                showsLocalGraph = false
                                workspace.selectDocument(at: URL(fileURLWithPath: path))
                            }
                        )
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

    private func modeSegmentedPill(compact: Bool) -> some View {
        let modes: [IPadMarkdownMode] = [.read, .edit, .mindMap]
        return HStack(spacing: 2) {
            ForEach(modes, id: \.self) { candidate in
                let isSelected = candidate == mode
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                        setMode(candidate)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: candidate.symbolName)
                            .font(.system(size: compact ? 12 : 12.5, weight: .semibold))
                        if !compact || isSelected {
                            Text(candidate.title)
                                .font(.system(size: compact ? 12 : 13, weight: isSelected ? .semibold : .medium))
                        }
                    }
                    .foregroundStyle(isSelected ? appearance.theme.ink : appearance.theme.secondaryInk)
                    .padding(.horizontal, compact ? 10 : 12)
                    .padding(.vertical, compact ? 5 : 6)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(appearance.theme.canvas)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(appearance.theme.hairline, lineWidth: 0.5)
                                )
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(candidate.title)
                .accessibilityIdentifier("leafspan.markdown.mode.\(String(describing: candidate))")
            }
        }
        .padding(3)
        .background(
            Capsule(style: .continuous)
                .fill(appearance.theme.surface)
        )
        .disabled(loadFailed)
    }

    @ViewBuilder
    private var markdownTextEditorView: some View {
        let draftBinding = Binding(
            get: { document.draft },
            set: { document.updateDraft($0) }
        )
        if #available(iOS 18.0, *) {
            let selectionBinding = Binding<TextSelection?>(
                get: { editorSelectionBox as? TextSelection },
                set: { newValue in
                    guard (editorSelectionBox as? TextSelection) != newValue else { return }
                    editorSelectionBox = newValue
                }
            )
            TextEditor(text: draftBinding, selection: selectionBinding)
        } else {
            TextEditor(text: draftBinding)
        }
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
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 76)
            .background(appearance.theme.canvas)
            .accessibilityLabel(String(localized: "Markdown Editor"))
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Button { performMarkdownUndo() } label: { Image(systemName: "arrow.uturn.backward") }
                                .disabled(markdownUndoStack.isEmpty && undoManager?.canUndo != true)
                            Button { performMarkdownRedo() } label: { Image(systemName: "arrow.uturn.forward") }
                                .disabled(markdownRedoStack.isEmpty && undoManager?.canRedo != true)
                            Divider().frame(height: 16)
                            Button("H2") { appendMarkdownSnippet("\n## ") }
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                            Button { appendMarkdownSnippet("**text**") } label: { Image(systemName: "bold") }
                            Button { appendMarkdownSnippet("*text*") } label: { Image(systemName: "italic") }
                            Button { appendMarkdownSnippet("\n- [ ] ") } label: { Image(systemName: "checklist") }
                            Button { appendMarkdownSnippet("\n> ") } label: { Image(systemName: "text.quote") }
                            Button { appendMarkdownSnippet("`code`") } label: { Image(systemName: "chevron.left.forwardslash.chevron.right") }
                            Button { appendMarkdownSnippet("[[]]") } label: { Image(systemName: "link.badge.plus") }
                            Button { insertLinkedSketch() } label: { Image(systemName: "pencil.and.scribble") }
                            Button { showsAssetPicker = true } label: { Image(systemName: "photo.on.rectangle.angled") }
                                .accessibilityLabel(String(localized: "Insert Existing Sketch / Image"))
                        }
                        .foregroundStyle(appearance.theme.ink)
                    }
                    Spacer()
                    Button {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                    }
                    .accessibilityLabel(String(localized: "Hide Keyboard"))
                }
            }

            editorQuickInsertBar
                .padding(.bottom, 16)
                .padding(.horizontal, 16)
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
        }
    }

    private var editorQuickInsertBar: some View {
        IPadFloatingGlassPill(cornerRadius: 16) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Button {
                        performMarkdownUndo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle((!markdownUndoStack.isEmpty || undoManager?.canUndo == true) ? appearance.theme.ink : appearance.theme.mutedInk)
                            .frame(minWidth: 36, minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(markdownUndoStack.isEmpty && undoManager?.canUndo != true)
                    .accessibilityLabel(String(localized: "Undo"))

                    Button {
                        performMarkdownRedo()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle((!markdownRedoStack.isEmpty || undoManager?.canRedo == true) ? appearance.theme.ink : appearance.theme.mutedInk)
                            .frame(minWidth: 36, minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(markdownRedoStack.isEmpty && undoManager?.canRedo != true)
                    .accessibilityLabel(String(localized: "Redo"))

                    Rectangle()
                        .fill(appearance.theme.hairline)
                        .frame(width: 1, height: 18)
                        .padding(.horizontal, 2)

                    quickInsertButton(label: "H1", snippet: "\n# ")
                    quickInsertButton(label: "H2", snippet: "\n## ")
                    quickInsertButton(symbol: "bold", snippet: "**text**", accessibility: String(localized: "Bold"))
                    quickInsertButton(symbol: "italic", snippet: "*text*", accessibility: String(localized: "Italic"))
                    quickInsertButton(symbol: "text.quote", snippet: "\n> ", accessibility: String(localized: "Quote"))
                    quickInsertButton(symbol: "chevron.left.forwardslash.chevron.right", snippet: "\n```\n\n```\n", accessibility: String(localized: "Code Block"))
                    quickInsertButton(symbol: "checklist", snippet: "\n- [ ] ", accessibility: String(localized: "Checklist"))
                    quickInsertButton(symbol: "link", snippet: "[title](url)", accessibility: String(localized: "Link"))
                    quickInsertButton(symbol: "link.badge.plus", snippet: "[[]]", accessibility: String(localized: "Wiki Link"))
                    Menu {
                        Button {
                            insertLinkedSketch(template: .flowchart)
                        } label: {
                            Label(String(localized: "Flowchart"), systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        Button {
                            insertLinkedSketch(template: .blank)
                        } label: {
                            Label(String(localized: "Blank"), systemImage: "pencil.and.scribble")
                        }
                        Divider()
                        Button {
                            showsAssetPicker = true
                        } label: {
                            Label(String(localized: "Insert Existing Sketch / Image…"), systemImage: "photo.on.rectangle.angled")
                        }
                    } label: {
                        Image(systemName: "pencil.and.scribble")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(appearance.theme.accent)
                            .frame(minWidth: 40, minHeight: 38)
                            .contentShape(Rectangle())
                    } primaryAction: {
                        insertLinkedSketch(template: .flowchart)
                    }
                    .accessibilityLabel(String(localized: "Insert Sketch"))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .frame(maxWidth: 460)
        }
    }

    private func quickInsertButton(label: String, snippet: String) -> some View {
        Button {
            appendMarkdownSnippet(snippet)
        } label: {
            Text(label)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(appearance.theme.ink)
                .frame(minWidth: 40, minHeight: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func quickInsertButton(symbol: String, snippet: String, accessibility: String) -> some View {
        Button {
            appendMarkdownSnippet(snippet)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(appearance.theme.ink)
                .frame(minWidth: 40, minHeight: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibility)
    }

    private func pushMarkdownUndoSnapshot(_ text: String) {
        if markdownUndoStack.last != text {
            markdownUndoStack.append(text)
            if markdownUndoStack.count > 40 {
                markdownUndoStack.removeFirst(markdownUndoStack.count - 40)
            }
        }
        markdownRedoStack.removeAll()
    }

    private func performMarkdownUndo() {
        if let prev = markdownUndoStack.popLast() {
            markdownRedoStack.append(document.draft)
            document.updateDraft(prev)
        } else {
            undoManager?.undo()
        }
    }

    private func performMarkdownRedo() {
        if let next = markdownRedoStack.popLast() {
            markdownUndoStack.append(document.draft)
            document.updateDraft(next)
        } else {
            undoManager?.redo()
        }
    }

    private func appendMarkdownSnippet(_ snippet: String) {
        let current = document.draft
        pushMarkdownUndoSnapshot(current)
        if #available(iOS 18.0, *),
           let selection = editorSelectionBox as? TextSelection,
           case .selection(let range) = selection.indices,
           range.lowerBound >= current.startIndex,
           range.upperBound <= current.endIndex {
            var updated = current
            var adjustedSnippet = snippet
            if adjustedSnippet.hasPrefix("\n") {
                if range.lowerBound == current.startIndex {
                    adjustedSnippet = String(adjustedSnippet.dropFirst())
                } else if current[current.index(before: range.lowerBound)] == "\n" {
                    adjustedSnippet = String(adjustedSnippet.dropFirst())
                }
            }
            let prefixOffset = current.distance(from: current.startIndex, to: range.lowerBound)
            updated.replaceSubrange(range, with: adjustedSnippet)
            document.updateDraft(updated)
            let newOffset = min(updated.count, prefixOffset + adjustedSnippet.count)
            let newIndex = updated.index(updated.startIndex, offsetBy: newOffset)
            editorSelectionBox = TextSelection(insertionPoint: newIndex)
            return
        }
        if snippet.hasPrefix("\n") && (current.isEmpty || current.hasSuffix("\n")) {
            document.updateDraft(current + String(snippet.dropFirst()))
        } else {
            document.updateDraft(current + snippet)
        }
    }

    private func insertExistingAsset(_ asset: LeafspanDocument, openInSplit: Bool) {
        if asset.kind == .handwritten {
            let embed = "\n![[\(asset.url.lastPathComponent)]]\n"
            appendMarkdownSnippet(embed)
            if openInSplit {
                foundation.activateCompanion(asset)
            }
        } else {
            let baseDir = url.deletingLastPathComponent().standardizedFileURL.path
            let assetPath = asset.url.standardizedFileURL.path
            let relPath: String
            let prefix = baseDir.hasSuffix("/") ? baseDir : baseDir + "/"
            if assetPath.hasPrefix(prefix) {
                relPath = String(assetPath.dropFirst(prefix.count))
            } else {
                relPath = asset.url.lastPathComponent
            }
            let encoded = relPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? relPath
            let embed = "\n![\(asset.name)](\(encoded))\n"
            appendMarkdownSnippet(embed)
            if openInSplit {
                foundation.activateCompanion(asset)
            }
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

    private var outlinePopover: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(headings.enumerated()), id: \.element.id) { idx, heading in
                        Button {
                            foundation.closeInspector()
                            if mode != .read {
                                setMode(.read)
                            }
                            scrollToHeadingID = idx
                        } label: {
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(heading.level == 1 ? appearance.theme.accent : appearance.theme.mutedInk.opacity(0.45))
                                    .frame(width: 3, height: heading.level == 1 ? 16 : 12)

                                Text(heading.title)
                                    .font(heading.level == 1 ? .subheadline.weight(.semibold) : .subheadline)
                                    .foregroundStyle(appearance.theme.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                Spacer(minLength: 0)
                            }
                            .padding(.leading, CGFloat(max(0, heading.level - 1)) * 14)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Outline"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .adaptivePopoverFrame(width: 300, height: 380)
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
        if link.scheme == "leafspan-wikilink" {
            let hostPart = link.host?.removingPercentEncoding ?? ""
            let pathPart = link.path.removingPercentEncoding ?? ""
            let combined: String
            if !hostPart.isEmpty && !pathPart.isEmpty {
                combined = hostPart + pathPart
            } else {
                combined = !hostPart.isEmpty ? hostPart : pathPart
            }
            let targetName = combined.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            guard !targetName.isEmpty else { return false }
            let matchedByRelativePath: LeafspanDocument? = {
                guard targetName.contains("/") else { return nil }
                let normalizedTarget = targetName.lowercased()
                return workspace.flattenedOpenableDocuments.first { doc in
                    let stdPath = doc.url.standardizedFileURL.path.lowercased()
                    return stdPath.hasSuffix("/" + normalizedTarget)
                        || stdPath.hasSuffix("/" + normalizedTarget + ".md")
                        || stdPath.hasSuffix("/" + normalizedTarget + ".markdown")
                        || stdPath.hasSuffix("/" + normalizedTarget + ".pdf")
                        || stdPath.hasSuffix("/" + normalizedTarget + ".leafnote")
                }
            }()
            if let match = matchedByRelativePath ?? workspace.flattenedOpenableDocuments.first(where: {
                $0.name.localizedCaseInsensitiveCompare(targetName) == .orderedSame
                    || $0.url.lastPathComponent.localizedCaseInsensitiveCompare(targetName) == .orderedSame
            }) {
                if match.kind == .pdf, let nav = LeafspanPDFNavigationTarget(url: link) {
                    foundation.updateSession(document: match) { session in
                        session.viewport.page = max(1, nav.page)
                    }
                } else if match.kind == .handwritten, let page = leafnotePageNumber(from: link) {
                    foundation.updateSession(document: match) { session in
                        session.viewport.page = page
                    }
                }
                workspace.selectedDocument = match
                return true
            }
            return false
        }
        if link.isFileURL || link.scheme == nil {
            let cleanPath = link.path
            let candidate = url.deletingLastPathComponent().appendingPathComponent(cleanPath).standardizedFileURL
            let rootResolved: URL? = workspace.root.flatMap { root in
                let rel = cleanPath.hasPrefix("/") ? String(cleanPath.dropFirst()) : cleanPath
                return root.appendingPathComponent(rel).standardizedFileURL
            }
            let matchedDoc = workspace.document(at: candidate) ?? rootResolved.flatMap { workspace.document(at: $0) }
            if let match = matchedDoc {
                if match.kind == .pdf, let nav = LeafspanPDFNavigationTarget(url: link) {
                    foundation.updateSession(document: match) { session in
                        session.viewport.page = max(1, nav.page)
                    }
                } else if match.kind == .handwritten, let page = leafnotePageNumber(from: link) {
                    foundation.updateSession(document: match) { session in
                        session.viewport.page = page
                    }
                }
                workspace.selectedDocument = match
                return true
            }
        }
        return false
    }

    private func leafnotePageNumber(from link: URL) -> Int? {
        guard let fragment = link.fragment?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !fragment.isEmpty else {
            return nil
        }
        let digits: Substring
        if fragment.hasPrefix("page-") {
            digits = fragment.dropFirst("page-".count)
        } else if fragment.hasPrefix("page=") {
            digits = fragment.dropFirst("page=".count)
        } else {
            return nil
        }
        guard let page = Int(digits), page > 0 else { return nil }
        return page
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
        onActivate?()
        expandedRichBlock = nil
        mode = newMode
        onPresentationModeChange?(newMode.sharedMode)
    }

    private func toggleEditingMode() {
        setMode(mode == .edit ? .read : .edit)
    }

    private func toggleSplitMode() {
        setMode(mode == .split ? .read : .split)
    }

    private func toggleMindMapMode() {
        setMode(mode == .mindMap ? .read : .mindMap)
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
            actionName: mindMapUndoActionName(transaction.action)
        )
        document.updateDraft(transaction.afterSource)
        mindMapSelectionRequest = transaction.afterSelectionID
    }

    private func mindMapUndoActionName(
        _ action: LeafspanMindMapEditAction
    ) -> String {
        switch action {
        case .createMap:
            return String(localized: "Create Mind Map")
        case .addChild, .addSibling:
            return String(localized: "Add Mind Map Node")
        case .rename:
            return String(localized: "Rename Mind Map Node")
        case .move:
            return String(localized: "Move Mind Map Node")
        case .promote, .demote:
            return String(localized: "Change Mind Map Level")
        case .deleteNode:
            return String(localized: "Delete Mind Map Node")
        case .deleteBranch:
            return String(localized: "Delete Mind Map Branch")
        case .edit:
            return String(localized: "Edit Mind Map")
        }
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

private struct ExternalMindMapImportView: View {
    private enum SourceFormat {
        case opml
        case xmind
        case mindNode
        case unsupported
    }

    let url: URL

    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @State private var markdown = ""
    @State private var selectionRequest: Int?
    @State private var isLoaded = false
    @State private var loadError: String?
    @State private var importError: String?

    private var sourceFormat: SourceFormat {
        switch url.pathExtension.lowercased() {
        case "opml":
            .opml
        case "xmind":
            .xmind
        case "mindnode":
            .mindNode
        default:
            .unsupported
        }
    }

    private var isImportable: Bool {
        sourceFormat != .unsupported
    }

    var body: some View {
        Group {
            if isImportable {
                if let loadError {
                    ContentUnavailableView(
                        String(localized: "Unable to Import Mind Map"),
                        systemImage: "exclamationmark.triangle",
                        description: Text(loadError)
                    )
                } else if isLoaded {
                    IPadMindMapPreview(
                        markdown: $markdown,
                        selectionRequest: $selectionRequest,
                        onCommit: { transaction in
                            markdown = transaction.afterSource
                            selectionRequest = transaction.afterSelectionID
                        }
                    )
                } else {
                    ProgressView()
                        .controlSize(.large)
                }
            } else {
                ContentUnavailableView(
                    String(localized: "Mind Map Import"),
                    systemImage: "point.3.connected.trianglepath.dotted",
                    description: Text(
                        String(localized: "This mind map format is not yet available for direct import on iPad. Open it in Leafspan on Mac to convert it to editable Markdown.")
                    )
                )
            }
        }
        .task(id: url) {
            guard isImportable else { return }
            isLoaded = false
            loadError = nil
            selectionRequest = nil

            do {
                let targetURL = url
                let format = sourceFormat
                let parsedMarkdown = try await Task.detached(priority: .userInitiated) { () -> String in
                    switch format {
                    case .opml:
                        let data = try Data(contentsOf: targetURL)
                        return try LeafspanOPMLMindMapImport.markdown(from: data)
                    case .xmind:
                        return try LeafspanXMindImport.markdown(from: targetURL)
                    case .mindNode:
                        return try LeafspanMindNodeImport.markdown(from: targetURL)
                    case .unsupported:
                        return ""
                    }
                }.value
                guard !Task.isCancelled else { return }
                markdown = parsedMarkdown
                isLoaded = true
            } catch {
                markdown = ""
                loadError = error.localizedDescription
            }
        }
        .toolbar {
            if isImportable, isLoaded, loadError == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        importAsMarkdown()
                    } label: {
                        Label(
                            String(localized: "Import as Markdown"),
                            systemImage: "square.and.arrow.down"
                        )
                    }
                }
            }
        }
        .alert(
            String(localized: "Unable to Import Mind Map"),
            isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                importError = nil
            }
        } message: {
            Text(importError ?? "")
        }
    }

    private func importAsMarkdown() {
        do {
            let destination = availableMarkdownDestination()
            try Data(markdown.utf8).write(to: destination, options: .atomic)
            workspace.registerCreatedDocument(at: destination, kind: .markdown, selectImmediately: true)
            guard workspace.selectedDocument?.url.standardizedFileURL.path
                    == destination.standardizedFileURL.path else {
                throw CocoaError(.fileReadUnknown)
            }
            importError = nil
        } catch {
            importError = error.localizedDescription
        }
    }

    private func availableMarkdownDestination() -> URL {
        let directory = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent

        let direct = directory
            .appendingPathComponent(stem)
            .appendingPathExtension("md")
        guard FileManager.default.fileExists(atPath: direct.path) else {
            return direct
        }

        let imported = directory
            .appendingPathComponent(stem + " Imported")
            .appendingPathExtension("md")
        guard FileManager.default.fileExists(atPath: imported.path) else {
            return imported
        }

        var suffix = 2
        while true {
            let candidate = directory
                .appendingPathComponent(stem + " Imported " + String(suffix))
                .appendingPathExtension("md")
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            suffix += 1
        }
    }
}

private struct LocalImagePreview: View {
    let url: URL
    var isActive: Bool = true

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var loadedImage: UIImage?
    @State private var didFail = false
    @State private var imageReloadToken = 0
    @State private var isSavingAnnotation = false
    @State private var confirmsDiscardAnnotation = false
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinchScale: CGFloat = 1
    @GestureState private var dragDelta: CGSize = .zero

    @State private var isAnnotating = false
    @State private var drawing = PKDrawing()
    @State private var drawingHistory: [PKDrawing] = []
    @State private var inkToolKind = 0 // 0: pen, 1: marker, 2: eraser
    @State private var inkColorIndex = 0
    @State private var inkWidthTier = 0
    @State private var canvasSize: CGSize = .zero
    @State private var statusMessage: String?

    private var effectiveScale: CGFloat {
        isAnnotating ? 1 : min(max(scale * pinchScale, 1), 4.5)
    }

    private var activeTool: PKTool {
        let palette: [UIColor] = [
            .systemRed,
            .systemYellow,
            .systemBlue,
            UIColor(red: 0.12, green: 0.15, blue: 0.20, alpha: 1.0)
        ]
        let color = palette[min(max(0, inkColorIndex), palette.count - 1)]
        switch inkToolKind {
        case 1:
            return PKInkingTool(.marker, color: color.withAlphaComponent(0.38), width: 16)
        case 2:
            return PKEraserTool(.vector)
        default:
            return PKInkingTool(.pen, color: color, width: inkWidthTier == 0 ? 3.5 : 7.0)
        }
    }

    var body: some View {
        ZStack {
            appearance.theme.canvas
                .ignoresSafeArea()

            if let image = loadedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        if isAnnotating {
                            GeometryReader { geo in
                                IPadImageInkCanvas(
                                    drawing: $drawing,
                                    tool: activeTool,
                                    onStrokeCommitted: { previous in
                                        drawingHistory.append(previous)
                                        if drawingHistory.count > 25 {
                                            drawingHistory.removeFirst(drawingHistory.count - 25)
                                        }
                                    }
                                )
                                .onAppear { canvasSize = geo.size }
                                .onChange(of: geo.size) { _, newSize in canvasSize = newSize }
                            }
                        }
                    }
                    .scaleEffect(effectiveScale)
                    .offset(
                        x: effectiveScale > 1.02 ? offset.width + dragDelta.width : 0,
                        y: effectiveScale > 1.02 ? offset.height + dragDelta.height : 0
                    )
                    .padding(20)
                    .gesture(
                        MagnificationGesture()
                            .updating($pinchScale) { value, state, _ in
                                if !isAnnotating { state = value }
                            }
                            .onEnded { value in
                                guard !isAnnotating else { return }
                                scale = min(max(scale * value, 1), 4.5)
                                if scale <= 1.02 {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                        scale = 1
                                        offset = .zero
                                    }
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .updating($dragDelta) { value, state, _ in
                                if !isAnnotating && scale > 1.02 {
                                    state = value.translation
                                }
                            }
                            .onEnded { value in
                                guard !isAnnotating, scale > 1.02 else { return }
                                offset.width += value.translation.width
                                offset.height += value.translation.height
                            }
                    )
                    .onTapGesture(count: 2) {
                        guard !isAnnotating else { return }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            if scale > 1.1 {
                                scale = 1
                                offset = .zero
                            } else {
                                scale = 2.2
                            }
                        }
                    }
            } else if didFail {
                ContentUnavailableView {
                    Label(
                        String(localized: "Unable to Open Document"),
                        systemImage: "exclamationmark.triangle"
                    )
                } description: {
                    EmptyView()
                } actions: {
                    Button(String(localized: "Refresh")) {
                        imageReloadToken &+= 1
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView()
                    .controlSize(.regular)
            }

            if loadedImage != nil {
                VStack(spacing: 10) {
                    Spacer()

                    if let statusMessage {
                        IPadFloatingGlassPill(cornerRadius: 16) {
                            Text(statusMessage)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(appearance.theme.ink)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if isAnnotating {
                        imageInkToolbar
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else {
                        IPadFloatingGlassPill(cornerRadius: 20) {
                            HStack(spacing: 6) {
                                Button {
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                        scale = 1
                                        offset = .zero
                                        drawing = PKDrawing()
                                        drawingHistory.removeAll()
                                        isAnnotating = true
                                    }
                                } label: {
                                    Label(String(localized: "Annotate"), systemImage: "pencil.tip.crop.circle")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(appearance.theme.ink)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                }
                                .buttonStyle(.plain)

                                if effectiveScale > 1.05 {
                                    Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)
                                    Button {
                                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                            scale = 1
                                            offset = .zero
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Text("\(Int(round(effectiveScale * 100)))%")
                                                .font(.caption.weight(.semibold).monospacedDigit())
                                            Image(systemName: "arrow.counterclockwise")
                                                .font(.caption2.weight(.semibold))
                                        }
                                        .foregroundStyle(appearance.theme.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 7)
                                    }
                                    .buttonStyle(.plain)
                                    .conditionalKeyboardShortcut(isActive, "0", modifiers: .command)
                                }

                                Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)

                                Button {
                                    if let img = loadedImage {
                                        UIPasteboard.general.image = img
                                        showToast(String(localized: "Copied image"))
                                    }
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(appearance.theme.ink)
                                        .frame(width: 34, height: 34)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(String(localized: "Copy Image"))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                        }
                    }
                }
                .padding(.bottom, 20)
                .padding(.horizontal, 16)
            }
        }
        .clipped()
        .confirmationDialog(
            String(localized: "Discard Annotations?"),
            isPresented: $confirmsDiscardAnnotation,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Discard"), role: .destructive) {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                    drawing = PKDrawing()
                    drawingHistory.removeAll()
                    isAnnotating = false
                }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
        .task(id: "\(url.standardizedFileURL.path)#\(imageReloadToken)") {
            loadedImage = nil
            didFail = false
            scale = 1
            offset = .zero
            isAnnotating = false
            drawing = PKDrawing()
            drawingHistory.removeAll()
            let targetURL = url
            let decoded = await Task.detached(priority: .userInitiated) {
                IPadCoordinatedFileReader.loadDownsampledImage(from: targetURL)
            }.value
            guard !Task.isCancelled else { return }
            if let decoded {
                loadedImage = decoded
            } else {
                didFail = true
            }
        }
    }

    private var imageInkToolbar: some View {
        let swatches: [(idx: Int, preview: Color)] = [
            (0, .red),
            (1, .yellow),
            (2, .blue),
            (3, Color(red: 0.12, green: 0.15, blue: 0.20)),
        ]
        return IPadFloatingGlassPill(cornerRadius: 20) {
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    toolButton(index: 0, icon: "pencil.tip", label: String(localized: "Pen"))
                    toolButton(index: 1, icon: "highlighter", label: String(localized: "Marker"))
                    toolButton(index: 2, icon: "eraser", label: String(localized: "Eraser"))
                }

                if inkToolKind != 2 {
                    Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)
                    HStack(spacing: 7) {
                        ForEach(swatches, id: \.idx) { swatch in
                            Button {
                                inkColorIndex = swatch.idx
                            } label: {
                                Circle()
                                    .fill(swatch.preview)
                                    .frame(width: 20, height: 20)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(appearance.theme.accent, lineWidth: inkColorIndex == swatch.idx ? 2.2 : 0)
                                            .padding(-2.5)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if inkToolKind == 0 {
                    Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)
                    HStack(spacing: 3) {
                        ForEach(0..<2, id: \.self) { tier in
                            Button {
                                inkWidthTier = tier
                            } label: {
                                Circle()
                                    .fill(inkWidthTier == tier ? appearance.theme.accent : appearance.theme.secondaryInk)
                                    .frame(width: tier == 0 ? 6 : 10, height: tier == 0 ? 6 : 10)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)

                Button {
                    if let prev = drawingHistory.popLast() {
                        drawing = prev
                    } else if !drawing.strokes.isEmpty {
                        drawing = PKDrawing()
                    }
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(drawing.strokes.isEmpty && drawingHistory.isEmpty ? appearance.theme.mutedInk : appearance.theme.ink)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .disabled(drawing.strokes.isEmpty && drawingHistory.isEmpty)
                .conditionalKeyboardShortcut(isActive, "z", modifiers: .command)
                .accessibilityLabel(String(localized: "Undo"))

                Button {
                    if drawing.strokes.isEmpty {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                            drawingHistory.removeAll()
                            isAnnotating = false
                        }
                    } else {
                        confirmsDiscardAnnotation = true
                    }
                } label: {
                    Text(String(localized: "Cancel"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .disabled(isSavingAnnotation)
                .keyboardShortcut(.cancelAction)

                Button {
                    saveAnnotatedImage()
                } label: {
                    Text(String(localized: "Save"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule(style: .continuous).fill(appearance.theme.accent))
                }
                .buttonStyle(.plain)
                .disabled(drawing.strokes.isEmpty || isSavingAnnotation)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private func toolButton(index: Int, icon: String, label: String) -> some View {
        Button {
            inkToolKind = index
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(inkToolKind == index ? appearance.theme.accent : appearance.theme.secondaryInk)
                .frame(width: 30, height: 30)
                .background(Circle().fill(inkToolKind == index ? appearance.theme.selectionFill : Color.clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func saveAnnotatedImage() {
        guard !isSavingAnnotation else { return }
        let targetURL = url
        let currentDrawing = drawing
        let overlaySize = canvasSize
        let fallbackImage = loadedImage
        guard !currentDrawing.strokes.isEmpty, overlaySize.width > 1, overlaySize.height > 1 else {
            isAnnotating = false
            return
        }
        isSavingAnnotation = true
        Task.detached(priority: .userInitiated) {
            let baseImage = (try? IPadCoordinatedFileReader.readData(from: targetURL)).flatMap { UIImage(data: $0) } ?? fallbackImage
            guard let baseImage else {
                await MainActor.run {
                    isSavingAnnotation = false
                    showToast(String(localized: "Failed to save annotated image"))
                }
                return
            }
            let targetSize = baseImage.size
            let format = UIGraphicsImageRendererFormat()
            format.scale = baseImage.scale
            let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
            let rendered = renderer.image { _ in
                baseImage.draw(in: CGRect(origin: .zero, size: targetSize))
                let scaleFactor = max(targetSize.width / overlaySize.width, targetSize.height / overlaySize.height)
                let inkImage = currentDrawing.image(
                    from: CGRect(origin: .zero, size: overlaySize),
                    scale: max(1.0, scaleFactor * baseImage.scale)
                )
                inkImage.draw(in: CGRect(origin: .zero, size: targetSize))
            }
            let ext = targetURL.pathExtension.lowercased()
            let data: Data? = (ext == "jpg" || ext == "jpeg")
                ? rendered.jpegData(compressionQuality: 0.92)
                : rendered.pngData()
            guard let data else {
                await MainActor.run {
                    isSavingAnnotation = false
                    showToast(String(localized: "Failed to save annotated image"))
                }
                return
            }
            do {
                let scoped = targetURL.startAccessingSecurityScopedResource()
                defer {
                    if scoped {
                        targetURL.stopAccessingSecurityScopedResource()
                    }
                }
                var coordinationError: NSError?
                var writeError: Error?
                let coordinator = NSFileCoordinator(filePresenter: nil)
                coordinator.coordinate(
                    writingItemAt: targetURL,
                    options: .forReplacing,
                    error: &coordinationError
                ) { coordinatedURL in
                    do {
                        try data.write(to: coordinatedURL, options: .atomic)
                    } catch {
                        writeError = error
                    }
                }
                if let writeError {
                    throw writeError
                }
                if let coordinationError {
                    throw coordinationError
                }
                await MainActor.run {
                    isSavingAnnotation = false
                    IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
                    loadedImage = rendered
                    drawing = PKDrawing()
                    drawingHistory.removeAll()
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                        isAnnotating = false
                    }
                    showToast(String(localized: "Saved annotated image"))
                }
            } catch {
                await MainActor.run {
                    isSavingAnnotation = false
                    showToast(error.localizedDescription)
                }
            }
        }
    }

    private func showToast(_ message: String) {
        withAnimation(.easeInOut(duration: 0.18)) {
            statusMessage = message
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.0))
            if statusMessage == message {
                withAnimation(.easeInOut(duration: 0.2)) {
                    statusMessage = nil
                }
            }
        }
    }
}

private struct IPadImageInkCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    let tool: PKTool
    let onStrokeCommitted: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(drawing: $drawing, onStrokeCommitted: onStrokeCommitted)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.drawingPolicy = .anyInput
        canvas.tool = tool
        canvas.drawing = drawing
        canvas.delegate = context.coordinator
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.drawing = $drawing
        context.coordinator.onStrokeCommitted = onStrokeCommitted
        canvas.tool = tool
        if canvas.drawing != drawing {
            context.coordinator.isSyncing = true
            canvas.drawing = drawing
            context.coordinator.isSyncing = false
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var drawing: Binding<PKDrawing>
        var onStrokeCommitted: (PKDrawing) -> Void
        var isSyncing = false
        private var lastKnownDrawing = PKDrawing()

        init(drawing: Binding<PKDrawing>, onStrokeCommitted: @escaping (PKDrawing) -> Void) {
            self.drawing = drawing
            self.onStrokeCommitted = onStrokeCommitted
            self.lastKnownDrawing = drawing.wrappedValue
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isSyncing else { return }
            let previous = lastKnownDrawing
            let updated = canvasView.drawing
            lastKnownDrawing = updated
            DispatchQueue.main.async {
                self.onStrokeCommitted(previous)
                self.drawing.wrappedValue = updated
            }
        }
    }
}

private struct IPadMarkdownAssetPickerSheet: View {
    let documents: [LeafspanDocument]
    let onSelect: (LeafspanDocument, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var search = ""
    @State private var filter = 0 // 0: All, 1: Sketches, 2: Images
    @State private var visibleLimit = 30

    private var filtered: [LeafspanDocument] {
        let byKind: [LeafspanDocument]
        switch filter {
        case 1: byKind = documents.filter { $0.kind == .handwritten }
        case 2: byKind = documents.filter { $0.kind == .image }
        default: byKind = documents
        }
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return byKind }
        return byKind.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    filterChip(title: String(localized: "All"), index: 0)
                    filterChip(title: String(localized: "Handwritten"), index: 1)
                    filterChip(title: String(localized: "Images"), index: 2)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if filtered.isEmpty {
                    ContentUnavailableView(
                        String(localized: "No Sketches or Images"),
                        systemImage: "photo.on.rectangle.angled"
                    )
                } else {
                    List {
                        ForEach(Array(filtered.prefix(visibleLimit))) { item in
                            HStack(spacing: 10) {
                                Button {
                                    onSelect(item, item.kind == .handwritten)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.kind.iPadSymbolName)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(item.kind.iPadTint(theme: appearance.theme))
                                            .frame(width: 28, height: 28)
                                            .background(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .fill(item.kind.iPadTint(theme: appearance.theme).opacity(0.12))
                                            )
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(appearance.theme.ink)
                                                .lineLimit(1)
                                            Text(item.url.lastPathComponent)
                                                .font(.caption2)
                                                .foregroundStyle(appearance.theme.mutedInk)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    onSelect(item, false)
                                    dismiss()
                                } label: {
                                    Text(String(localized: "Insert"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(appearance.theme.accent)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(appearance.theme.selectionFill))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if filtered.count > visibleLimit {
                            Button {
                                visibleLimit += 30
                            } label: {
                                Text(String(format: String(localized: "Load More (%d remaining)"), filtered.count - visibleLimit))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(appearance.theme.accent)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(String(localized: "Insert Existing Sketch / Image"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: String(localized: "Filter sketches or images"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
            }
        }
    }

    private func filterChip(title: String, index: Int) -> some View {
        Button {
            filter = index
            visibleLimit = 30
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(filter == index ? appearance.theme.accent : appearance.theme.secondaryInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(filter == index ? appearance.theme.selectionFill : appearance.theme.surface)
                )
        }
        .buttonStyle(.plain)
    }
}

private struct IPadStudyNotePicker: View {
    let notes: [LeafspanDocument]
    let onSelect: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var filteredNotes: [LeafspanDocument] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return notes }
        return notes.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.url.path.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List(filteredNotes) { note in
                Button {
                    onSelect(note.url)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(note.name)
                            .foregroundStyle(.primary)
                        Text(note.url.deletingLastPathComponent().lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .navigationTitle(String(localized: "Choose Study Note"))
            .searchable(text: $search)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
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
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(pdfOutlineItems) { item in
                        Button {
                            foundation.closeInspector()
                            currentPage = item.pageNumber
                        } label: {
                            HStack(spacing: 8) {
                                Text(item.title)
                                    .font(item.level == 0 ? .subheadline.weight(.semibold) : .subheadline)
                                    .foregroundStyle(appearance.theme.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Text("\(item.pageNumber)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(appearance.theme.mutedInk)
                            }
                            .padding(.leading, CGFloat(min(item.level, 3)) * 14)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Outline"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .adaptivePopoverFrame(width: 320, height: 420)
    }

    private func pdfSearchPopover(for doc: PDFDocument) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(appearance.theme.mutedInk)
                    TextField(String(localized: "Search in PDF…"), text: $pdfSearchQuery)
                        .textFieldStyle(.plain)
                        .submitLabel(.search)
                        .onSubmit {
                            runPDFSearch(in: doc, query: pdfSearchQuery)
                        }
                    if !pdfSearchQuery.isEmpty {
                        Button {
                            pdfSearchQuery = ""
                            pdfSearchHits = []
                            focusedSelection = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(appearance.theme.mutedInk)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(appearance.theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(12)

                Divider()

                if pdfSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Spacer()
                    Text(String(localized: "Type keywords to search this PDF"))
                        .font(.subheadline)
                        .foregroundStyle(appearance.theme.mutedInk)
                    Spacer()
                } else if pdfSearchHits.isEmpty {
                    Spacer()
                    Text(String(localized: "No matches found"))
                        .font(.subheadline)
                        .foregroundStyle(appearance.theme.mutedInk)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(pdfSearchHits) { hit in
                                Button {
                                    currentPage = hit.pageNumber
                                    focusedSelection = hit.selection
                                    showsPDFSearch = false
                                } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Text(hit.excerpt)
                                            .font(.subheadline)
                                            .foregroundStyle(appearance.theme.ink)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 8)
                                        Text("p.\(hit.pageNumber)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(appearance.theme.accent)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(appearance.theme.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(12)
                    }
                }
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Search PDF"))
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: pdfSearchQuery) { _, newValue in
                runPDFSearch(in: doc, query: newValue)
            }
        }
        .adaptivePopoverFrame(width: 340, height: 420)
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
        NavigationStack {
            Group {
                if pdfHighlights.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "highlighter")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(appearance.theme.mutedInk)
                        Text(String(localized: "No highlights yet"))
                            .font(.subheadline)
                            .foregroundStyle(appearance.theme.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(pdfHighlights) { item in
                                HStack(alignment: .top, spacing: 10) {
                                    Button {
                                        currentPage = item.pageNumber
                                        selectedAnnotation = IPadSelectedPDFAnnotation(
                                            page: item.page,
                                            annotation: item.annotation,
                                            excerpt: item.excerpt
                                        )
                                        showsPDFHighlights = false
                                    } label: {
                                        HStack(alignment: .top, spacing: 8) {
                                            Image(systemName: item.typeSymbolName)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(Color(uiColor: item.color).opacity(0.95))
                                                .frame(width: 18, height: 18)
                                                .padding(.top, 2)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(item.excerpt)
                                                    .font(.subheadline)
                                                    .foregroundStyle(appearance.theme.ink)
                                                    .lineLimit(3)
                                                    .multilineTextAlignment(.leading)
                                                if let note = item.noteContents, !note.isEmpty {
                                                    Text(note)
                                                        .font(.caption)
                                                        .foregroundStyle(appearance.theme.accent)
                                                        .lineLimit(2)
                                                        .multilineTextAlignment(.leading)
                                                }
                                                Text("p.\(item.pageNumber)")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(appearance.theme.mutedInk)
                                            }
                                            Spacer(minLength: 4)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        editingPDFNoteText = item.annotation.contents ?? ""
                                        editingPDFNoteTarget = IPadPDFNoteDraft(
                                            page: item.page,
                                            existingAnnotation: item.annotation,
                                            excerpt: item.excerpt
                                        )
                                        showsPDFHighlights = false
                                    } label: {
                                        Image(systemName: "note.text")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(appearance.theme.secondaryInk)
                                            .frame(width: 28, height: 30)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(String(localized: "Edit Note"))

                                    Button {
                                        sendPDFQuoteToNote(excerpt: item.excerpt, pageNumber: item.pageNumber)
                                        showsPDFHighlights = false
                                    } label: {
                                        Image(systemName: "quote.bubble")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(appearance.theme.accent)
                                            .frame(width: 28, height: 30)
                                    }
                                    .buttonStyle(.plain)
                                    .draggable(formattedPDFCitation(excerpt: item.excerpt, pageNumber: item.pageNumber))
                                    .accessibilityLabel(String(localized: "Quote to Note"))

                                    Button(role: .destructive) {
                                        item.page.removeAnnotation(item.annotation)
                                        pushPDFUndo(.removed([(item.page, item.annotation)]))
                                        if selectedAnnotation?.annotation === item.annotation {
                                            selectedAnnotation = nil
                                        }
                                        pdfHighlights = IPadPDFHighlightItem.extract(from: doc)
                                        savePDFAnnotations(doc)
                                        showPDFStatus(String(localized: "Markup removed"))
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundStyle(.red.opacity(0.8))
                                            .frame(width: 28, height: 30)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(String(localized: "Delete"))
                                }
                                .padding(10)
                                .background(appearance.theme.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                        .padding(12)
                    }
                }
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Highlights"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !pdfHighlights.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(String(localized: "Copy All")) {
                            copyAllHighlightsAsMarkdown()
                            showsPDFHighlights = false
                        }
                        .font(.subheadline.weight(.medium))
                    }
                }
            }
        }
        .adaptivePopoverFrame(width: 340, height: 420)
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
        let swatches: [(idx: Int, preview: Color)] = [
            (0, Color(red: 0.12, green: 0.15, blue: 0.20)),
            (1, .blue),
            (2, .red),
            (3, .orange),
        ]
        return ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Button {
                    pdfInkTool = .pen
                } label: {
                    Image(systemName: "pencil.tip")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(pdfInkTool == .pen ? appearance.theme.accent : appearance.theme.secondaryInk)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(pdfInkTool == .pen ? appearance.theme.selectionFill : Color.clear))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Pen"))

                Button {
                    pdfInkTool = .marker
                } label: {
                    Image(systemName: "highlighter")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(pdfInkTool == .marker ? appearance.theme.accent : appearance.theme.secondaryInk)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(pdfInkTool == .marker ? appearance.theme.selectionFill : Color.clear))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Marker"))

                Button {
                    pdfInkTool = .eraser
                } label: {
                    Image(systemName: "eraser")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(pdfInkTool == .eraser ? appearance.theme.accent : appearance.theme.secondaryInk)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(pdfInkTool == .eraser ? appearance.theme.selectionFill : Color.clear))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Eraser"))
            }

            if pdfInkTool != .eraser {
                Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)

                HStack(spacing: 7) {
                    ForEach(swatches, id: \.idx) { swatch in
                        Button {
                            pdfInkColorIndex = swatch.idx
                        } label: {
                            Circle()
                                .fill(swatch.preview)
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .strokeBorder(appearance.theme.accent, lineWidth: pdfInkColorIndex == swatch.idx ? 2.2 : 0)
                                        .padding(-2.5)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if pdfInkTool == .pen {
                Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)
                HStack(spacing: 4) {
                    ForEach(0..<2, id: \.self) { tier in
                        Button {
                            pdfInkWidthTier = tier
                        } label: {
                            Circle()
                                .fill(pdfInkWidthTier == tier ? appearance.theme.accent : appearance.theme.secondaryInk)
                                .frame(width: tier == 0 ? 6 : 10, height: tier == 0 ? 6 : 10)
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)

            Button {
                pdfInkPencilOnly.toggle()
                showPDFStatus(
                    pdfInkPencilOnly
                        ? String(localized: "Apple Pencil only · Finger scrolls")
                        : String(localized: "Finger drawing enabled")
                )
            } label: {
                Image(systemName: pdfInkPencilOnly ? "applepencil" : "hand.draw")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(pdfInkPencilOnly ? appearance.theme.accent : appearance.theme.secondaryInk)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(pdfInkPencilOnly ? appearance.theme.selectionFill : Color.clear))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Draw with Finger"))

            Button {
                undoLastPDFAnnotation(in: doc)
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(pdfUndoStack.isEmpty ? appearance.theme.mutedInk : appearance.theme.ink)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(pdfUndoStack.isEmpty)
            .conditionalKeyboardShortcut(isPDFPaneActive, "z", modifiers: .command)
            .accessibilityLabel(String(localized: "Undo"))

            Button {
                redoLastPDFAnnotation(in: doc)
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(pdfRedoStack.isEmpty ? appearance.theme.mutedInk : appearance.theme.ink)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(pdfRedoStack.isEmpty)
            .conditionalKeyboardShortcut(isPDFPaneActive, "z", modifiers: [.command, .shift])
            .accessibilityLabel(String(localized: "Redo"))

            Button {
                clearCurrentPageInk(in: doc)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.red.opacity(0.85))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Clear Page Ink"))

            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                    isPDFInkMode = false
                }
            } label: {
                Text(String(localized: "Done"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appearance.theme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(appearance.theme.selectionFill))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        }
        .scrollDisabled(horizontalSizeClass != .compact)
        .fixedSize(horizontal: horizontalSizeClass != .compact, vertical: true)
        .background(Capsule(style: .continuous).fill(appearance.theme.surface.opacity(0.96)))
        .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.10), radius: 10, y: 4)
        .padding(.horizontal, horizontalSizeClass == .compact ? 12 : 0)
    }

    private func pdfSelectedAnnotationBar(_ active: IPadSelectedPDFAnnotation, in doc: PDFDocument) -> some View {
        let isInk = active.annotation.type == "Ink"
        let isNote = active.annotation.type == "Text"
        let markupSwatches: [(id: String, uiColor: UIColor, preview: Color)] = [
            ("yellow", UIColor.systemYellow.withAlphaComponent(0.45), .yellow),
            ("green", UIColor.systemGreen.withAlphaComponent(0.38), .green),
            ("blue", UIColor.systemBlue.withAlphaComponent(0.32), .blue),
            ("pink", UIColor.systemPink.withAlphaComponent(0.36), .pink),
        ]
        let inkSwatches: [(id: String, uiColor: UIColor, preview: Color)] = [
            ("ink", UIColor(red: 0.12, green: 0.15, blue: 0.20, alpha: 1.0), Color(red: 0.12, green: 0.15, blue: 0.20)),
            ("blue", .systemBlue, .blue),
            ("red", .systemRed, .red),
            ("orange", .systemOrange, .orange),
        ]
        let activeSwatches = isInk ? inkSwatches : markupSwatches

        return HStack(spacing: 8) {
            HStack(spacing: 7) {
                ForEach(activeSwatches, id: \.id) { swatch in
                    Button {
                        let oldColor = active.annotation.color
                        let targetColor = (isInk && oldColor.cgColor.alpha < 0.7)
                            ? swatch.uiColor.withAlphaComponent(0.35)
                            : swatch.uiColor
                        active.annotation.color = targetColor
                        pushPDFUndo(.colorChanged(page: active.page, annotation: active.annotation, oldColor: oldColor, newColor: targetColor))
                        pdfHighlights = IPadPDFHighlightItem.extract(from: doc)
                        savePDFAnnotations(doc)
                        showPDFStatus(String(localized: "Highlight color updated"))
                    } label: {
                        Circle()
                            .fill(swatch.preview.opacity(isInk ? 0.95 : 0.75))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(appearance.theme.ink.opacity(0.25), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            if isInk {
                Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)
                ForEach([2.0, 4.5, 9.0], id: \.self) { width in
                    Button {
                        let oldW = active.annotation.border?.lineWidth ?? 2.5
                        let border = active.annotation.border ?? PDFBorder()
                        border.lineWidth = width
                        active.annotation.border = border
                        pushPDFUndo(.borderWidthChanged(page: active.page, annotation: active.annotation, oldWidth: oldW, newWidth: width))
                        savePDFAnnotations(doc)
                    } label: {
                        Circle()
                            .fill(abs((active.annotation.border?.lineWidth ?? 2.5) - width) < 0.8 ? appearance.theme.accent : appearance.theme.secondaryInk)
                            .frame(width: width < 3 ? 6 : (width < 6 ? 9 : 12), height: width < 3 ? 6 : (width < 6 ? 9 : 12))
                            .frame(width: 24, height: 26)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !isInk {
                Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)

                Button {
                    editingPDFNoteText = active.annotation.contents ?? ""
                    editingPDFNoteTarget = IPadPDFNoteDraft(
                        page: active.page,
                        existingAnnotation: active.annotation,
                        excerpt: isNote ? nil : (active.excerpt.isEmpty ? nil : active.excerpt)
                    )
                } label: {
                    Label(String(localized: "Note"), systemImage: "note.text")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Capsule(style: .continuous).fill(appearance.theme.canvas))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Edit Note"))
            }

            if !active.excerpt.isEmpty && !isNote {
                Button {
                    let pageNumber = max(1, doc.index(for: active.page) + 1)
                    sendPDFQuoteToNote(excerpt: active.excerpt, pageNumber: pageNumber)
                } label: {
                    Label(String(localized: "Quote"), systemImage: "quote.bubble")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Capsule(style: .continuous).fill(appearance.theme.selectionFill))
                }
                .buttonStyle(.plain)
                .draggable(formattedPDFCitation(excerpt: active.excerpt, pageNumber: max(1, doc.index(for: active.page) + 1)))
                .accessibilityLabel(String(localized: "Quote to Note"))

                Button {
                    platform.copyText(active.excerpt)
                    showPDFStatus(String(localized: "Copied highlight"))
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Copy"))
            }

            Button(role: .destructive) {
                active.page.removeAnnotation(active.annotation)
                pushPDFUndo(.removed([(active.page, active.annotation)]))
                withAnimation(.easeInOut(duration: 0.16)) {
                    selectedAnnotation = nil
                }
                pdfHighlights = IPadPDFHighlightItem.extract(from: doc)
                savePDFAnnotations(doc)
                showPDFStatus(String(localized: "Markup removed"))
            } label: {
                Label(String(localized: "Remove"), systemImage: "trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(Color.red.opacity(0.11)))
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    selectedAnnotation = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(appearance.theme.mutedInk)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule(style: .continuous).fill(appearance.theme.surface.opacity(0.96)))
        .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.10), radius: 10, y: 4)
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

private actor IPadPDFWriteCoordinator {
    static let shared = IPadPDFWriteCoordinator()

    func write(_ doc: PDFDocument, to targetURL: URL) -> Bool {
        let fm = FileManager.default
        let dir = targetURL.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(targetURL.lastPathComponent).\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tempURL) }

        guard doc.write(to: tempURL) else {
            return false
        }

        let scoped = targetURL.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                targetURL.stopAccessingSecurityScopedResource()
            }
        }

        var coordinationError: NSError?
        var replaced = false
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: targetURL,
            options: .forReplacing,
            error: &coordinationError
        ) { coordinatedURL in
            do {
                _ = try fm.replaceItemAt(coordinatedURL, withItemAt: tempURL)
                replaced = true
            } catch {
                replaced = false
            }
        }
        if replaced && coordinationError == nil {
            return true
        }
        if (try? fm.replaceItemAt(targetURL, withItemAt: tempURL)) != nil {
            return true
        }
        return false
    }
}

private final class IPadPDFDocumentMemoryCache: @unchecked Sendable {
    static let shared = IPadPDFDocumentMemoryCache()

    private let cache: NSCache<NSString, PDFDocument> = {
        let c = NSCache<NSString, PDFDocument>()
        c.countLimit = 4
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()
    private let lock = NSLock()
    private var keysByPath: [String: Set<NSString>] = [:]
    private var generationByPath: [String: UInt64] = [:]
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.evictAll()
        }
    }

    func evictAll() {
        cache.removeAllObjects()
        lock.lock()
        keysByPath.removeAll()
        lock.unlock()
    }

    func cachedDocument(for url: URL) -> PDFDocument? {
        let path = url.standardizedFileURL.path
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let mtimeMs = Int64((mtime * 1000).rounded())
        let fileSize = values?.fileSize ?? 0
        lock.lock()
        let generation = generationByPath[path] ?? 0
        lock.unlock()
        let key = "\(path)#\(mtimeMs)#\(fileSize)#g\(generation)" as NSString
        return cache.object(forKey: key)
    }

    func load(url: URL) -> PDFDocument? {
        let path = url.standardizedFileURL.path
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let mtimeMs = Int64((mtime * 1000).rounded())
        let fileSize = values?.fileSize ?? 0
        lock.lock()
        let generation = generationByPath[path] ?? 0
        lock.unlock()
        let key = "\(path)#\(mtimeMs)#\(fileSize)#g\(generation)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let loaded = IPadCoordinatedFileReader.loadPDF(from: url), loaded.pageCount > 0 else {
            return nil
        }
        let estimatedCost = max(1, values?.fileSize ?? (loaded.pageCount * 64 * 1024))
        cache.setObject(loaded, forKey: key, cost: estimatedCost)
        lock.lock()
        keysByPath[path, default: []].insert(key)
        lock.unlock()
        return loaded
    }

    func invalidate(url: URL) {
        let path = url.standardizedFileURL.path
        lock.lock()
        generationByPath[path, default: 0] &+= 1
        let keys = keysByPath.removeValue(forKey: path) ?? []
        lock.unlock()
        for key in keys {
            cache.removeObject(forKey: key)
        }
    }
}

private enum IPadPDFInkTool: Hashable {
    case pen
    case marker
    case eraser
}

private struct IPadPDFNoteDraft: Identifiable {
    let id = UUID()
    let page: PDFPage
    let existingAnnotation: PDFAnnotation?
    let excerpt: String?
}

private struct IPadPDFHighlightRequest: Equatable {
    enum Action {
        case add(color: UIColor, subtype: PDFAnnotationSubtype)
        case removeInSelection
        case clearSelection
    }

    let id = UUID()
    let action: Action

    static func add(color: UIColor, subtype: PDFAnnotationSubtype) -> IPadPDFHighlightRequest {
        IPadPDFHighlightRequest(action: .add(color: color, subtype: subtype))
    }

    static var removeInSelection: IPadPDFHighlightRequest {
        IPadPDFHighlightRequest(action: .removeInSelection)
    }

    static var clearSelection: IPadPDFHighlightRequest {
        IPadPDFHighlightRequest(action: .clearSelection)
    }

    static func == (lhs: IPadPDFHighlightRequest, rhs: IPadPDFHighlightRequest) -> Bool {
        lhs.id == rhs.id
    }
}

private struct IPadSelectedPDFAnnotation: Identifiable {
    let id = UUID()
    let page: PDFPage
    let annotation: PDFAnnotation
    let excerpt: String
}

private enum IPadPDFAnnotationUndoEntry {
    case added([(PDFPage, PDFAnnotation)])
    case removed([(PDFPage, PDFAnnotation)])
    case colorChanged(page: PDFPage, annotation: PDFAnnotation, oldColor: UIColor, newColor: UIColor)
    case borderWidthChanged(page: PDFPage, annotation: PDFAnnotation, oldWidth: CGFloat, newWidth: CGFloat)
    case contentsChanged(page: PDFPage, annotation: PDFAnnotation, oldContents: String?, newContents: String?)
}

private struct IPadPDFOutlineItem: Identifiable {
    let id: String
    let title: String
    let level: Int
    let pageNumber: Int

    static func extract(from document: PDFDocument) -> [IPadPDFOutlineItem] {
        guard let root = document.outlineRoot else { return [] }
        var items: [IPadPDFOutlineItem] = []
        func visit(_ outline: PDFOutline, level: Int) {
            for idx in 0..<outline.numberOfChildren {
                guard let child = outline.child(at: idx) else { continue }
                if let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !label.isEmpty,
                   let page = child.destination?.page {
                    let pageIndex = document.index(for: page)
                    if pageIndex != NSNotFound {
                        items.append(IPadPDFOutlineItem(
                            id: "\(items.count)-\(pageIndex)",
                            title: label,
                            level: level,
                            pageNumber: pageIndex + 1
                        ))
                    }
                }
                if child.numberOfChildren > 0 && items.count < 300 {
                    visit(child, level: level + 1)
                }
            }
        }
        visit(root, level: 0)
        return items
    }
}

private struct IPadPDFSearchHit: Identifiable {
    let id: String
    let pageNumber: Int
    let excerpt: String
    let selection: PDFSelection
}

private struct IPadPDFHighlightItem: Identifiable {
    let id: String
    let pageNumber: Int
    let excerpt: String
    let noteContents: String?
    let typeSymbolName: String
    let color: UIColor
    let page: PDFPage
    let annotation: PDFAnnotation

    static func extract(from document: PDFDocument) -> [IPadPDFHighlightItem] {
        var items: [IPadPDFHighlightItem] = []
        for idx in 0..<document.pageCount {
            guard let page = document.page(at: idx) else { continue }
            for (aIdx, ann) in page.annotations.enumerated() {
                guard ann.type == "Highlight" || ann.type == "Underline" || ann.type == "StrikeOut" || ann.type == "Text" else { continue }
                let noteText = ann.contents?.trimmingCharacters(in: .whitespacesAndNewlines)
                let symbol: String
                switch ann.type {
                case "Underline": symbol = "underline"
                case "StrikeOut": symbol = "strikethrough"
                case "Text": symbol = "note.text"
                default: symbol = "highlighter"
                }
                let excerpt: String
                if ann.type == "Text" {
                    excerpt = (noteText?.isEmpty == false) ? noteText! : String(localized: "Note")
                } else {
                    let rawText = page.selection(for: ann.bounds)?.string?
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    excerpt = rawText.isEmpty ? String(localized: "Highlighted passage") : rawText
                }
                items.append(IPadPDFHighlightItem(
                    id: "\(idx)-\(aIdx)-\(ObjectIdentifier(ann).hashValue)",
                    pageNumber: idx + 1,
                    excerpt: excerpt,
                    noteContents: ann.type == "Text" ? nil : noteText,
                    typeSymbolName: symbol,
                    color: ann.color,
                    page: page,
                    annotation: ann
                ))
            }
        }
        return items
    }
}

private final class IPadPDFInkCanvasView: PKCanvasView {
    var pencilOnlyMode = false

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if pencilOnlyMode,
           let touches = event?.allTouches,
           !touches.isEmpty,
           touches.allSatisfy({ $0.type != .pencil }) {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}

private struct PDFKitReader: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int
    @Binding var highlightRequest: IPadPDFHighlightRequest?
    @Binding var focusedSelection: PDFSelection?
    var selectedAnnotationBounds: (PDFPage, CGRect)? = nil
    var isInkMode: Bool = false
    var inkTool: IPadPDFInkTool = .pen
    var inkColor: UIColor = .label
    var inkLineWidth: CGFloat = 2.5
    var pencilOnly: Bool = false
    var onSelectAnnotation: ((IPadSelectedPDFAnnotation?) -> Void)? = nil
    var onDidAnnotate: ((IPadPDFAnnotationUndoEntry?, String?) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(
            currentPage: $currentPage,
            onSelectAnnotation: onSelectAnnotation,
            onDidAnnotate: onDidAnnotate
        )
    }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.currentPage = $currentPage
        context.coordinator.onSelectAnnotation = onSelectAnnotation
        context.coordinator.onDidAnnotate = onDidAnnotate
        context.coordinator.updateInkOverlay(
            enabled: isInkMode,
            tool: inkTool,
            color: inkColor,
            lineWidth: inkLineWidth,
            pencilOnly: pencilOnly
        )
        context.coordinator.updateSelectionHighlight(selectedAnnotationBounds)

        if view.document !== document {
            view.document = document
        }

        let targetIndex = min(
            max(0, currentPage - 1),
            max(0, document.pageCount - 1)
        )
        if let selection = focusedSelection {
            view.go(to: selection)
            view.setCurrentSelection(selection, animate: true)
            DispatchQueue.main.async {
                focusedSelection = nil
            }
        } else if let targetPage = document.page(at: targetIndex),
                  view.currentPage !== targetPage {
            view.go(to: targetPage)
        }

        if let request = highlightRequest {
            switch request.action {
            case .clearSelection:
                view.clearSelection()
                DispatchQueue.main.async {
                    highlightRequest = nil
                }
            case .add(let color, let subtype):
                if let selection = view.currentSelection {
                    let lineSelections = selection.selectionsByLine()
                    var created: [(PDFPage, PDFAnnotation)] = []
                    for line in lineSelections {
                        for page in line.pages {
                            let bounds = line.bounds(for: page)
                            guard bounds.width > 1, bounds.height > 1 else { continue }
                            let annotation = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
                            annotation.color = color
                            page.addAnnotation(annotation)
                            created.append((page, annotation))
                        }
                    }
                    view.clearSelection()
                    DispatchQueue.main.async {
                        highlightRequest = nil
                        if !created.isEmpty {
                            let label: String
                            switch subtype {
                            case .underline: label = String(localized: "Underlined")
                            case .strikeOut: label = String(localized: "Strikethrough added")
                            default: label = String(localized: "Highlighted")
                            }
                            onDidAnnotate?(.added(created), label)
                        }
                    }
                } else {
                    DispatchQueue.main.async {
                        highlightRequest = nil
                        onDidAnnotate?(nil, String(localized: "Select text first to highlight"))
                    }
                }
            case .removeInSelection:
                if let selection = view.currentSelection {
                    let lineSelections = selection.selectionsByLine()
                    var removed: [(PDFPage, PDFAnnotation)] = []
                    var seen = Set<ObjectIdentifier>()
                    for line in lineSelections {
                        for page in line.pages {
                            let selRect = line.bounds(for: page).insetBy(dx: -2, dy: -2)
                            for ann in page.annotations {
                                guard ann.type == "Highlight" || ann.type == "Underline" || ann.type == "StrikeOut" else { continue }
                                if ann.bounds.intersects(selRect), seen.insert(ObjectIdentifier(ann)).inserted {
                                    page.removeAnnotation(ann)
                                    removed.append((page, ann))
                                }
                            }
                        }
                    }
                    view.clearSelection()
                    DispatchQueue.main.async {
                        highlightRequest = nil
                        if !removed.isEmpty {
                            onDidAnnotate?(.removed(removed), String(localized: "Markup removed"))
                        } else {
                            onDidAnnotate?(nil, String(localized: "No highlight found in selection"))
                        }
                    }
                } else {
                    DispatchQueue.main.async {
                        highlightRequest = nil
                        onDidAnnotate?(nil, String(localized: "Select highlighted text or tap a highlight directly"))
                    }
                }
            }
        }

        context.coordinator.publishPage(from: view)
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, PKCanvasViewDelegate {
        var currentPage: Binding<Int>
        var onSelectAnnotation: ((IPadSelectedPDFAnnotation?) -> Void)?
        var onDidAnnotate: ((IPadPDFAnnotationUndoEntry?, String?) -> Void)?
        private weak var view: PDFView?
        private var token: NSObjectProtocol?
        private var tapRecognizer: UITapGestureRecognizer?
        private var inkOverlay: IPadPDFInkCanvasView?
        private var selectionBoxLayer: CAShapeLayer?
        private var isInkModeEnabled = false
        private var inkTool: IPadPDFInkTool = .pen
        private var inkColor: UIColor = .label
        private var inkLineWidth: CGFloat = 2.5
        private var isCommittingInk = false

        init(
            currentPage: Binding<Int>,
            onSelectAnnotation: ((IPadSelectedPDFAnnotation?) -> Void)?,
            onDidAnnotate: ((IPadPDFAnnotationUndoEntry?, String?) -> Void)?
        ) {
            self.currentPage = currentPage
            self.onSelectAnnotation = onSelectAnnotation
            self.onDidAnnotate = onDidAnnotate
        }

        func attach(to view: PDFView) {
            self.view = view
            token = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: view,
                queue: .main
            ) { [weak self, weak view] _ in
                guard let self, let view else { return }
                self.publishPage(from: view)
            }
            let tap = UITapGestureRecognizer(target: self, action: #selector(handlePDFTap(_:)))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            view.addGestureRecognizer(tap)
            self.tapRecognizer = tap

            let canvas = IPadPDFInkCanvasView(frame: view.bounds)
            canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            canvas.backgroundColor = .clear
            canvas.isOpaque = false
            canvas.isScrollEnabled = false
            canvas.drawingPolicy = .anyInput
            canvas.delegate = self
            canvas.isHidden = true
            canvas.isUserInteractionEnabled = false
            view.addSubview(canvas)
            self.inkOverlay = canvas

            let selLayer = CAShapeLayer()
            selLayer.fillColor = UIColor.systemBlue.withAlphaComponent(0.08).cgColor
            selLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.8).cgColor
            selLayer.lineWidth = 1.5
            selLayer.lineDashPattern = [4, 3]
            selLayer.isHidden = true
            view.layer.addSublayer(selLayer)
            self.selectionBoxLayer = selLayer
        }

        func updateSelectionHighlight(_ target: (PDFPage, CGRect)?) {
            guard let layer = selectionBoxLayer, let pdfView = view else { return }
            guard !isInkModeEnabled, let (page, pageRect) = target else {
                layer.isHidden = true
                return
            }
            let viewRect = pdfView.convert(pageRect, from: page).insetBy(dx: -3, dy: -3)
            layer.path = UIBezierPath(roundedRect: viewRect, cornerRadius: 4).cgPath
            layer.isHidden = false
        }

        func updateInkOverlay(
            enabled: Bool,
            tool: IPadPDFInkTool,
            color: UIColor,
            lineWidth: CGFloat,
            pencilOnly: Bool
        ) {
            isInkModeEnabled = enabled
            inkTool = tool
            inkColor = color
            inkLineWidth = lineWidth
            guard let canvas = inkOverlay else { return }
            canvas.isHidden = !enabled
            canvas.isUserInteractionEnabled = enabled
            canvas.pencilOnlyMode = pencilOnly
            canvas.drawingPolicy = pencilOnly ? .pencilOnly : .anyInput
            if enabled {
                switch tool {
                case .pen:
                    canvas.tool = PKInkingTool(.pen, color: color, width: lineWidth)
                case .marker:
                    canvas.tool = PKInkingTool(.marker, color: color.withAlphaComponent(0.35), width: lineWidth)
                case .eraser:
                    canvas.tool = PKInkingTool(.pen, color: UIColor.systemRed.withAlphaComponent(0.35), width: 14)
                }
                view?.bringSubviewToFront(canvas)
            }
        }

        func detach() {
            if let token {
                NotificationCenter.default.removeObserver(token)
            }
            if let tapRecognizer, let view {
                view.removeGestureRecognizer(tapRecognizer)
            }
            selectionBoxLayer?.removeFromSuperlayer()
            selectionBoxLayer = nil
            inkOverlay?.delegate = nil
            inkOverlay?.removeFromSuperview()
            inkOverlay = nil
            tapRecognizer = nil
            token = nil
            view = nil
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isCommittingInk,
                  isInkModeEnabled,
                  let pdfView = view,
                  !canvasView.drawing.strokes.isEmpty else { return }
            isCommittingInk = true
            defer { isCommittingInk = false }

            if inkTool == .eraser {
                var removed: [(PDFPage, PDFAnnotation)] = []
                var seen = Set<ObjectIdentifier>()
                for stroke in canvasView.drawing.strokes {
                    let canvasPoints = stroke.path.interpolatedPoints(by: .distance(6.0)).map(\.location)
                    for pt in canvasPoints {
                        let inPDF = canvasView.convert(pt, to: pdfView)
                        guard let page = pdfView.page(for: inPDF, nearest: false) else { continue }
                        let pagePt = pdfView.convert(inPDF, to: page)
                        let hitRect = CGRect(x: pagePt.x - 12, y: pagePt.y - 12, width: 24, height: 24)
                        for ann in page.annotations where ann.type == "Ink" {
                            guard ann.bounds.intersects(hitRect),
                                  seen.insert(ObjectIdentifier(ann)).inserted else { continue }
                            if Self.inkAnnotation(ann, hitsPoint: pagePt, tolerance: 14) {
                                page.removeAnnotation(ann)
                                removed.append((page, ann))
                            }
                        }
                    }
                }
                canvasView.drawing = PKDrawing()
                if !removed.isEmpty {
                    let batch = removed
                    DispatchQueue.main.async { [weak self] in
                        self?.onDidAnnotate?(.removed(batch), String(localized: "Ink erased"))
                    }
                }
                return
            }

            let scale = max(pdfView.scaleFactor, 0.25)
            let pageLineWidth = max(1.0, inkLineWidth / scale)
            var created: [(PDFPage, PDFAnnotation)] = []

            for stroke in canvasView.drawing.strokes {
                var canvasPoints = stroke.path.interpolatedPoints(by: .distance(2.5)).map(\.location)
                if canvasPoints.isEmpty { continue }
                if canvasPoints.count == 1, let only = canvasPoints.first {
                    canvasPoints.append(CGPoint(x: only.x + 0.5, y: only.y + 0.5))
                }
                let mid = canvasPoints[canvasPoints.count / 2]
                let midInPDF = canvasView.convert(mid, to: pdfView)
                guard let page = pdfView.page(for: midInPDF, nearest: true) else { continue }

                let pagePoints = canvasPoints.map { pt in
                    pdfView.convert(canvasView.convert(pt, to: pdfView), to: page)
                }
                guard let first = pagePoints.first else { continue }
                var minX = first.x, maxX = first.x
                var minY = first.y, maxY = first.y
                for pt in pagePoints {
                    if pt.x < minX { minX = pt.x }
                    if pt.x > maxX { maxX = pt.x }
                    if pt.y < minY { minY = pt.y }
                    if pt.y > maxY { maxY = pt.y }
                }
                let pad = max(6.0, pageLineWidth * 2.0)
                let bounds = CGRect(
                    x: minX - pad,
                    y: minY - pad,
                    width: max(1.0, maxX - minX) + pad * 2.0,
                    height: max(1.0, maxY - minY) + pad * 2.0
                )

                // Smooth quadratic midpoint Bezier curve for natural Apple Pencil feel
                let localPoints = pagePoints.map { CGPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY) }
                let bezier = UIBezierPath()
                bezier.move(to: localPoints[0])
                if localPoints.count == 2 {
                    bezier.addLine(to: localPoints[1])
                } else if localPoints.count > 2 {
                    for i in 1..<(localPoints.count - 1) {
                        let midPt = CGPoint(
                            x: (localPoints[i].x + localPoints[i + 1].x) / 2,
                            y: (localPoints[i].y + localPoints[i + 1].y) / 2
                        )
                        bezier.addQuadCurve(to: midPt, controlPoint: localPoints[i])
                    }
                    if let last = localPoints.last {
                        bezier.addLine(to: last)
                    }
                }

                let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
                let border = PDFBorder()
                border.lineWidth = pageLineWidth
                annotation.border = border
                annotation.color = (inkTool == .marker) ? inkColor.withAlphaComponent(0.35) : inkColor
                annotation.add(bezier)
                page.addAnnotation(annotation)
                created.append((page, annotation))
            }

            canvasView.drawing = PKDrawing()
            if !created.isEmpty {
                let batch = created
                DispatchQueue.main.async { [weak self] in
                    self?.onDidAnnotate?(.added(batch), nil)
                }
            }
        }

        private static func inkAnnotation(_ ann: PDFAnnotation, hitsPoint pt: CGPoint, tolerance: CGFloat) -> Bool {
            guard let paths = ann.paths, !paths.isEmpty else {
                return ann.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(pt)
            }
            let localPt = CGPoint(x: pt.x - ann.bounds.minX, y: pt.y - ann.bounds.minY)
            for path in paths {
                let stroked = path.cgPath.copy(
                    strokingWithWidth: max(tolerance * 2, (ann.border?.lineWidth ?? 2) + tolerance),
                    lineCap: .round,
                    lineJoin: .round,
                    miterLimit: 2
                )
                if stroked.contains(localPt) || stroked.contains(pt) {
                    return true
                }
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc private func handlePDFTap(_ recognizer: UITapGestureRecognizer) {
            guard !isInkModeEnabled, recognizer.state == .ended, let view else { return }
            let location = recognizer.location(in: view)
            guard let page = view.page(for: location, nearest: false) else {
                onSelectAnnotation?(nil)
                return
            }
            let pagePoint = view.convert(location, to: page)
            let isSelectableType: (PDFAnnotation) -> Bool = { ann in
                ann.type == "Highlight" || ann.type == "Underline" || ann.type == "StrikeOut" || ann.type == "Ink" || ann.type == "Text"
            }
            var matched: PDFAnnotation?
            if let direct = page.annotation(at: pagePoint), isSelectableType(direct) {
                matched = direct
            } else {
                let hitBox = CGRect(x: pagePoint.x - 6, y: pagePoint.y - 6, width: 12, height: 12)
                matched = page.annotations.first { ann in
                    isSelectableType(ann) && ann.bounds.intersects(hitBox)
                }
            }
            if let ann = matched {
                let excerpt: String
                if ann.type == "Text" {
                    excerpt = ann.contents ?? ""
                } else {
                    excerpt = page.selection(for: ann.bounds)?.string?
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                }
                onSelectAnnotation?(IPadSelectedPDFAnnotation(page: page, annotation: ann, excerpt: excerpt))
            } else {
                onSelectAnnotation?(nil)
            }
        }

        func publishPage(from view: PDFView) {
            guard let document = view.document,
                  let page = view.currentPage else {
                return
            }
            let value = document.index(for: page) + 1
            if currentPage.wrappedValue != value {
                let binding = currentPage
                DispatchQueue.main.async {
                    if binding.wrappedValue != value {
                        binding.wrappedValue = value
                    }
                }
            }
        }
    }
}


private struct IPadMindMapPreview: View {
    @Binding var markdown: String
    @Binding var selectionRequest: Int?
    let onCommit: (LeafspanMindMapEditTransaction) -> Void
    var isActive: Bool = true

    @Environment(\.undoManager) private var undoManager
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var nodes: [LeafspanMindMapNode] = []
    @State private var layout = LeafspanMindMapLayoutGeometry(
        placements: [],
        size: CGSize(width: 560, height: 320)
    )
    @State private var collapsed: Set<Int> = []
    @State private var selectedID: Int?
    @State private var zoom: CGFloat = 1
    @State private var viewportOffset: CGSize = .zero
    @State private var didFitCurrentLayout = false
    @State private var renameText = ""
    @State private var showsRenamePrompt = false
    @State private var newMapTitle = ""
    @State private var showsCreateMapPrompt = false
    @State private var pendingBranchDeletion: String?
    @State private var selectedAvailability = LeafspanMindMapActionAvailability(
        canMoveUp: false,
        canMoveDown: false,
        canPromote: false,
        canDemote: false,
        canDeleteLeaf: false
    )
    @State private var canDeleteSelectedBranch = false
    @State private var dropTargetID: Int?
    @State private var dragSessionID = UUID().uuidString

    @GestureState private var dragTranslation: CGSize = .zero
    @GestureState private var liveMagnification: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            if nodes.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 34, weight: .regular))
                        .foregroundStyle(.secondary)

                    VStack(spacing: 6) {
                        Text(String(localized: "Mind Map"))
                            .font(.title3.weight(.semibold))
                        Text(
                            String(localized: "Add headings or list items to build a mind map.")
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    }

                    Button {
                        newMapTitle = String(localized: "New Mind Map")
                        showsCreateMapPrompt = true
                    } label: {
                        Label(
                            String(localized: "Create Mind Map"),
                            systemImage: "plus"
                        )
                        .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
            } else {
                canvas(viewport: geometry.size)
                    .onAppear {
                        fitIfNeeded(viewport: geometry.size)
                    }
                    .onChange(of: layout) { _, _ in
                        fitIfNeeded(viewport: geometry.size)
                    }
                    .onChange(of: geometry.size) { _, size in
                        if !didFitCurrentLayout {
                            fitIfNeeded(viewport: size)
                        }
                    }
            }
        }
        .task(id: markdown) {
            let oldNodes = nodes
            let oldSelectedID = selectedID
            let oldCollapsed = collapsed
            let sourceSnapshot = markdown
            let projected = await Task.detached(priority: .userInitiated) {
                LeafspanMindMapProjection.nodes(in: sourceSnapshot)
            }.value
            guard !Task.isCancelled else { return }

            let projectedIDs = Set(projected.map(\.id))
            if oldNodes.isEmpty {
                collapsed = oldCollapsed.intersection(projectedIDs)
                selectedID = oldSelectedID.flatMap {
                    projectedIDs.contains($0) ? $0 : nil
                }
            } else {
                let mapping = LeafspanMindMapProjection.lineIndexMap(
                    from: oldNodes,
                    to: projected
                )
                collapsed = Set(oldCollapsed.compactMap {
                    mapping[$0] ?? (projectedIDs.contains($0) ? $0 : nil)
                })
                selectedID = oldSelectedID.flatMap {
                    mapping[$0] ?? (projectedIDs.contains($0) ? $0 : nil)
                }
            }
            if let requestedID = selectionRequest {
                selectedID = projectedIDs.contains(requestedID)
                    ? requestedID
                    : projected.first?.id
                selectionRequest = nil
            }
            nodes = projected
            refreshSelectedActions()
            rebuildLayout()
        }
        .onChange(of: collapsed) { _, _ in
            rebuildLayout()
        }
        .onChange(of: selectedID) { _, _ in
            refreshSelectedActions()
        }
        .alert(
            String(localized: "Create Mind Map"),
            isPresented: $showsCreateMapPrompt
        ) {
            TextField(String(localized: "Mind Map Title"), text: $newMapTitle)
            Button(String(localized: "Cancel"), role: .cancel) {}
            Button(String(localized: "Create")) {
                createMindMap()
            }
        }
        .alert(
            String(localized: "Rename Node"),
            isPresented: $showsRenamePrompt
        ) {
            TextField(String(localized: "Node Title"), text: $renameText)
            Button(String(localized: "Cancel"), role: .cancel) {}
            Button(String(localized: "Rename")) {
                renameSelectedNode()
            }
        }
        .confirmationDialog(
            String(localized: "Delete Branch?"),
            isPresented: Binding(
                get: { pendingBranchDeletion != nil },
                set: { if !$0 { pendingBranchDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Delete Branch"), role: .destructive) {
                confirmBranchDeletion()
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                pendingBranchDeletion = nil
            }
        } message: {
            Text(String(localized: "This removes the selected node and its Markdown subtree."))
        }
    }

    private func canvas(viewport: CGSize) -> some View {
        let effectiveZoom = clampedZoom(zoom * liveMagnification)
        let effectiveOffset = CGSize(
            width: viewportOffset.width + dragTranslation.width,
            height: viewportOffset.height + dragTranslation.height
        )
        let placementsByID = Dictionary(
            uniqueKeysWithValues: layout.placements.map { ($0.id, $0) }
        )
        let parentIDs = LeafspanMindMapProjection.parentIDs(in: nodes)
        let nodesByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        let branchColorByID = computeBranchColors(placements: layout.placements, placementsByID: placementsByID)

        return ZStack {
            appearance.theme.canvas
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedID = nil
                }

            Canvas { context, size in
                let spacing = max(18, 28 * effectiveZoom)
                let startX = effectiveOffset.width.truncatingRemainder(dividingBy: spacing)
                let startY = effectiveOffset.height.truncatingRemainder(dividingBy: spacing)
                let dotColor = appearance.theme.hairline.opacity(0.95)
                var y = startY - spacing
                while y < size.height + spacing {
                    var x = startX - spacing
                    while x < size.width + spacing {
                        context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(dotColor))
                        x += spacing
                    }
                    y += spacing
                }
            }
            .allowsHitTesting(false)

            Canvas { context, _ in
                for placement in layout.placements {
                    guard let parentID = placement.parentID,
                          let parent = placementsByID[parentID] else {
                        continue
                    }
                    let start = screenPoint(
                        CGPoint(
                            x: parent.center.x + parent.size.width / 2,
                            y: parent.center.y
                        ),
                        viewport: viewport,
                        zoom: effectiveZoom,
                        offset: effectiveOffset
                    )
                    let end = screenPoint(
                        CGPoint(
                            x: placement.center.x - placement.size.width / 2,
                            y: placement.center.y
                        ),
                        viewport: viewport,
                        zoom: effectiveZoom,
                        offset: effectiveOffset
                    )
                    let bend = max(28, (end.x - start.x) * 0.45)
                    var path = Path()
                    path.move(to: start)
                    path.addCurve(
                        to: end,
                        control1: CGPoint(x: start.x + bend, y: start.y),
                        control2: CGPoint(x: end.x - bend, y: end.y)
                    )
                    let lineColor = (branchColorByID[placement.id] ?? appearance.theme.accent).opacity(0.55)
                    context.stroke(
                        path,
                        with: .color(lineColor),
                        style: StrokeStyle(lineWidth: max(1.4, 1.8 * effectiveZoom), lineCap: .round)
                    )
                }
            }
            .allowsHitTesting(false)

            ForEach(layout.placements, id: \.id) { placement in
                if let node = nodesByID[placement.id] {
                    nodeCard(
                        node,
                        isParent: parentIDs.contains(node.id),
                        branchColor: branchColorByID[node.id] ?? appearance.theme.accent
                    )
                    .frame(
                        width: placement.size.width,
                        height: placement.size.height
                    )
                    .draggable(dragPayload(for: node.id))
                    .dropDestination(for: String.self) { items, location in
                        handleNodeDrop(
                            items,
                            onto: node.id,
                            locationY: location.y,
                            targetHeight: placement.size.height
                        )
                    } isTargeted: { targeted in
                        if targeted {
                            dropTargetID = node.id
                        } else if dropTargetID == node.id {
                            dropTargetID = nil
                        }
                    }
                    .scaleEffect(effectiveZoom)
                    .position(
                        screenPoint(
                            placement.center,
                            viewport: viewport,
                            zoom: effectiveZoom,
                            offset: effectiveOffset
                        )
                    )
                }
            }

            VStack {
                HStack {
                    if (undoManager?.canUndo == true) || (undoManager?.canRedo == true) || !collapsed.isEmpty {
                        HStack(spacing: 0) {
                            if undoManager?.canUndo == true || undoManager?.canRedo == true {
                                Button {
                                    undoManager?.undo()
                                } label: {
                                    Image(systemName: "arrow.uturn.backward")
                                        .frame(
                                            width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                            height: LeafspanDesignMetrics.minimumInteractiveTarget
                                        )
                                }
                                .buttonStyle(.plain)
                                .disabled(undoManager?.canUndo != true)
                                .foregroundStyle(undoManager?.canUndo == true ? appearance.theme.ink : appearance.theme.mutedInk)
                                .conditionalKeyboardShortcut(isActive, "z", modifiers: .command)
                                .accessibilityLabel(String(localized: "Undo"))

                                Button {
                                    undoManager?.redo()
                                } label: {
                                    Image(systemName: "arrow.uturn.forward")
                                        .frame(
                                            width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                            height: LeafspanDesignMetrics.minimumInteractiveTarget
                                        )
                                }
                                .buttonStyle(.plain)
                                .disabled(undoManager?.canRedo != true)
                                .foregroundStyle(undoManager?.canRedo == true ? appearance.theme.ink : appearance.theme.mutedInk)
                                .conditionalKeyboardShortcut(isActive, "z", modifiers: [.command, .shift])
                                .accessibilityLabel(String(localized: "Redo"))
                            }

                            if !collapsed.isEmpty {
                                Button {
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                        collapsed.removeAll()
                                    }
                                } label: {
                                    Image(systemName: "arrow.up.left.and.down.right.magnifyingglass")
                                        .frame(
                                            width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                            height: LeafspanDesignMetrics.minimumInteractiveTarget
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(String(localized: "Expand All"))
                            }
                        }
                        .background(
                            .ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                        )
                    }

                    Spacer()

                    HStack(spacing: 0) {
                        Button {
                            adjustZoom(by: 0.84, viewport: viewport)
                        } label: {
                            Image(systemName: "minus.magnifyingglass")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Zoom Out"))

                        Button {
                            fit(viewport: viewport)
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Fit Mind Map"))

                        Button {
                            adjustZoom(by: 1.18, viewport: viewport)
                        } label: {
                            Image(systemName: "plus.magnifyingglass")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Zoom In"))
                    }
                    .background(
                        .ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                    )
                }

                Spacer()

                if selectedID != nil {
                    HStack(spacing: 0) {
                        Button {
                            addChildToSelected()
                        } label: {
                            Image(systemName: "arrow.turn.down.right")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Child"))

                        Button {
                            addSiblingToSelected()
                        } label: {
                            Image(systemName: "plus")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Sibling"))

                        Button {
                            beginRenameSelectedNode()
                        } label: {
                            Image(systemName: "pencil")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Rename"))

                        Menu {
                            Button {
                                moveSelected(.up)
                            } label: {
                                Label(String(localized: "Move Up"), systemImage: "arrow.up")
                            }
                            .disabled(!selectedAvailability.canMoveUp)

                            Button {
                                moveSelected(.down)
                            } label: {
                                Label(String(localized: "Move Down"), systemImage: "arrow.down")
                            }
                            .disabled(!selectedAvailability.canMoveDown)

                            Divider()

                            Button {
                                shiftSelected(deeper: false)
                            } label: {
                                Label(String(localized: "Promote"), systemImage: "arrow.left")
                            }
                            .disabled(!selectedAvailability.canPromote)

                            Button {
                                shiftSelected(deeper: true)
                            } label: {
                                Label(String(localized: "Demote"), systemImage: "arrow.right")
                            }
                            .disabled(!selectedAvailability.canDemote)

                            Divider()

                            Button(role: .destructive) {
                                deleteSelectedLeaf()
                            } label: {
                                Label(String(localized: "Delete Node"), systemImage: "trash")
                            }
                            .disabled(!selectedAvailability.canDeleteLeaf)

                            Button(role: .destructive) {
                                requestBranchDeletion()
                            } label: {
                                Label(String(localized: "Delete Branch"), systemImage: "trash.slash")
                            }
                            .disabled(!canDeleteSelectedBranch)
                        } label: {
                            Image(systemName: "ellipsis")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)

                        Rectangle()
                            .fill(appearance.theme.hairline)
                            .frame(width: 1, height: 18)

                        Button {
                            selectedID = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(appearance.theme.mutedInk)
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Clear Selection"))
                    }
                    .font(.subheadline)
                    .background(
                        .ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                    )
                }
            }
            .padding(12)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if selectedID != nil {
                selectedID = nil
            }
        }
        .clipped()
        .gesture(
            DragGesture(minimumDistance: 1)
                .updating($dragTranslation) { value, state, _ in
                    state = value.translation
                }
                .onEnded { value in
                    viewportOffset.width += value.translation.width
                    viewportOffset.height += value.translation.height
                }
        )
        .simultaneousGesture(
            MagnificationGesture()
                .updating($liveMagnification) { value, state, _ in
                    state = value
                }
                .onEnded { value in
                    let nextZoom = clampedZoom(zoom * value)
                    viewportOffset =
                        LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
                            viewportOffset,
                            from: zoom,
                            to: nextZoom,
                            anchor: CGPoint(
                                x: viewport.width / 2,
                                y: viewport.height / 2
                            ),
                            viewport: viewport
                        )
                    zoom = nextZoom
                }
        )
    }

    private func computeBranchColors(
        placements: [LeafspanMindMapPlacementGeometry],
        placementsByID: [Int: LeafspanMindMapPlacementGeometry]
    ) -> [Int: Color] {
        let palette = appearance.theme.mindMapBranchPalette
        guard !palette.isEmpty else { return [:] }
        var branchIndexByID: [Int: Int] = [:]
        var nextBranchIndex = 0

        for placement in placements {
            if placement.parentID == nil {
                branchIndexByID[placement.id] = 0
            } else if let parentID = placement.parentID, placementsByID[parentID]?.parentID == nil {
                branchIndexByID[placement.id] = nextBranchIndex % palette.count
                nextBranchIndex += 1
            }
        }

        func resolveIndex(for id: Int) -> Int {
            if let existing = branchIndexByID[id] { return existing }
            if let parentID = placementsByID[id]?.parentID {
                let resolved = resolveIndex(for: parentID)
                branchIndexByID[id] = resolved
                return resolved
            }
            return 0
        }

        var result: [Int: Color] = [:]
        for placement in placements {
            result[placement.id] = palette[resolveIndex(for: placement.id) % palette.count]
        }
        return result
    }

    private func nodeCard(
        _ node: LeafspanMindMapNode,
        isParent: Bool,
        branchColor: Color
    ) -> some View {
        let isRoot = node.depth == 0
        let isSelected = selectedID == node.id
        let isDropTarget = dropTargetID == node.id

        return HStack(spacing: 8) {
            if !isRoot {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(branchColor.opacity(0.85))
                    .frame(width: 3.5)
                    .padding(.vertical, 8)
            }

            Button {
                selectedID = node.id
            } label: {
                Text(node.title)
                    .font(isRoot ? .headline.weight(.semibold) : .subheadline.weight(.medium))
                    .foregroundStyle(isRoot ? Color.white : appearance.theme.ink)
                    .multilineTextAlignment(.leading)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isParent {
                Button {
                    if !collapsed.insert(node.id).inserted {
                        collapsed.remove(node.id)
                    }
                } label: {
                    Image(
                        systemName: collapsed.contains(node.id)
                            ? "chevron.right"
                            : "chevron.down"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isRoot ? Color.white.opacity(0.85) : appearance.theme.secondaryInk)
                    .frame(width: 28, height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    collapsed.contains(node.id)
                        ? String(localized: "Expand Branch")
                        : String(localized: "Collapse Branch")
                )
            }
        }
        .padding(.leading, isRoot ? 16 : 10)
        .padding(.trailing, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    isRoot
                        ? appearance.theme.accent
                        : (isDropTarget
                            ? appearance.theme.accent.opacity(0.18)
                            : (isSelected
                                ? appearance.theme.selectionFill
                                : appearance.theme.surface))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? appearance.theme.accent
                        : (isDropTarget ? appearance.theme.accent : appearance.theme.hairline),
                    lineWidth: isSelected || isDropTarget ? 2 : 0.75
                )
        )
    }

    private func dragPayload(for nodeID: Int) -> String {
        "leafspan-mindmap-node:\(dragSessionID):\(nodeID)"
    }

    private func draggedNodeID(
        from items: [String],
        targetID: Int
    ) -> Int? {
        let prefix = "leafspan-mindmap-node:\(dragSessionID):"
        guard let payload = items.first(where: { $0.hasPrefix(prefix) }),
              let nodeID = Int(payload.dropFirst(prefix.count)),
              nodeID != targetID,
              nodes.contains(where: { $0.id == nodeID }) else {
            return nil
        }
        return nodeID
    }

    private func handleNodeDrop(
        _ items: [String],
        onto targetID: Int,
        locationY: CGFloat,
        targetHeight: CGFloat
    ) -> Bool {
        defer { dropTargetID = nil }
        guard let draggedID = draggedNodeID(
            from: items,
            targetID: targetID
        ) else {
            // External text / PDF citation drop -> attach as a new child node under targetID
            let externalLines = items
                .filter { !$0.hasPrefix("leafspan-mindmap-node:") }
                .flatMap { $0.components(separatedBy: .newlines) }
                .map { line -> String in
                    var trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.hasPrefix("> ") {
                        trimmed = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    return trimmed
                }
                .filter { !$0.isEmpty }
            let joined = externalLines.joined(separator: " ")
            guard !joined.isEmpty,
                  let added = LeafspanMindMapEditing.addChildWithOutcome(
                      in: markdown,
                      parentID: targetID,
                      title: joined
                  ) else {
                return false
            }
            collapsed.remove(targetID)
            commitEditedMarkdown(
                added.source,
                preferredNodeID: added.nodeID,
                action: .addChild
            )
            return true
        }

        let sourceIsList = LeafspanMindMapEditing.isListNode(
            in: markdown,
            nodeID: draggedID
        )
        let targetIsList = LeafspanMindMapEditing.isListNode(
            in: markdown,
            nodeID: targetID
        )
        let placement = LeafspanMindMapDropPlacementResolver.placement(
            sourceIsList: sourceIsList,
            targetIsList: targetIsList,
            locationY: Double(locationY),
            targetHeight: Double(targetHeight)
        )

        guard let outcome = LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
            in: markdown,
            nodeID: draggedID,
            relativeTo: targetID,
            placement: placement
        ) else {
            return false
        }

        if placement == .child {
            collapsed.remove(targetID)
        }
        commitEditedMarkdown(
            outcome.source,
            preferredNodeID: outcome.movedNodeID,
            action: .move
        )
        return true
    }

    private func refreshSelectedActions() {
        guard let selectedID else {
            selectedAvailability = .init(
                canMoveUp: false,
                canMoveDown: false,
                canPromote: false,
                canDemote: false,
                canDeleteLeaf: false
            )
            canDeleteSelectedBranch = false
            return
        }
        selectedAvailability = LeafspanMindMapEditing.actionAvailability(
            in: markdown,
            nodeID: selectedID
        )
        canDeleteSelectedBranch = LeafspanMindMapEditing.deleteNodeSubtree(
            in: markdown,
            nodeID: selectedID
        ) != nil
    }

    private func createMindMap() {
        let title = newMapTitle.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !title.isEmpty else { return }

        let source = LeafspanMindMapEditing.createMap(
            in: markdown,
            title: title
        )
        let rootID = LeafspanMindMapProjection.nodes(in: source).first?.id
        commitEditedMarkdown(
            source,
            preferredNodeID: rootID,
            action: .createMap
        )
    }

    private func addChildToSelected() {
        guard let selectedID,
              let outcome = LeafspanMindMapEditing.addChildWithOutcome(
                in: markdown,
                parentID: selectedID
              ) else {
            return
        }
        commitEditedMarkdown(
            outcome.source,
            preferredNodeID: outcome.nodeID,
            action: .addChild
        )
    }

    private func addSiblingToSelected() {
        guard let selectedID,
              let outcome = LeafspanMindMapEditing.addSiblingWithOutcome(
                in: markdown,
                nodeID: selectedID
              ) else {
            return
        }
        commitEditedMarkdown(
            outcome.source,
            preferredNodeID: outcome.nodeID,
            action: .addSibling
        )
    }

    private func beginRenameSelectedNode() {
        guard let selectedID,
              let node = nodes.first(where: { $0.id == selectedID }) else {
            return
        }
        renameText = node.title
        showsRenamePrompt = true
    }

    private func renameSelectedNode() {
        guard let selectedID,
              let source = LeafspanMindMapEditing.rename(
                in: markdown,
                nodeID: selectedID,
                to: renameText
              ) else {
            return
        }
        commitEditedMarkdown(
            source,
            selectionOriginID: selectedID,
            action: .rename
        )
    }

    private func moveSelected(
        _ direction: LeafspanMindMapSiblingMoveDirection
    ) {
        guard let selectedID,
              let outcome = LeafspanMindMapEditing.moveNodeToAdjacentSibling(
                in: markdown,
                nodeID: selectedID,
                direction: direction
              ) else {
            return
        }
        commitEditedMarkdown(
            outcome.source,
            preferredNodeID: outcome.movedNodeID,
            action: .move
        )
    }

    private func shiftSelected(deeper: Bool) {
        guard let selectedID,
              let source = LeafspanMindMapEditing.shiftNodeSubtree(
                in: markdown,
                nodeID: selectedID,
                deeper: deeper
              ) else {
            return
        }
        commitEditedMarkdown(
            source,
            selectionOriginID: selectedID,
            action: deeper ? .demote : .promote
        )
    }

    private func deleteSelectedLeaf() {
        guard let selectedID,
              let source = LeafspanMindMapEditing.deleteLeaf(
                in: markdown,
                nodeID: selectedID
              ) else {
            return
        }
        let parentID = LeafspanMindMapProjection.parentByID(
            in: nodes
        )[selectedID]
        commitEditedMarkdown(
            source,
            selectionOriginID: parentID,
            action: .deleteNode
        )
    }

    private func requestBranchDeletion() {
        guard let selectedID else { return }
        pendingBranchDeletion = LeafspanMindMapEditing.deleteNodeSubtree(
            in: markdown,
            nodeID: selectedID
        )
    }

    private func confirmBranchDeletion() {
        guard let selectedID,
              let source = pendingBranchDeletion else {
            pendingBranchDeletion = nil
            return
        }
        let parentID = LeafspanMindMapProjection.parentByID(
            in: nodes
        )[selectedID]
        pendingBranchDeletion = nil
        commitEditedMarkdown(
            source,
            selectionOriginID: parentID,
            action: .deleteBranch
        )
    }

    private func commitEditedMarkdown(
        _ source: String,
        preferredNodeID: Int? = nil,
        selectionOriginID: Int? = nil,
        action: LeafspanMindMapEditAction
    ) {
        let beforeSource = markdown
        let beforeSelectionID = selectedID
        let oldNodes = nodes
        let oldCollapsed = collapsed
        let oldSelection = selectionOriginID ?? selectedID
        let projected = LeafspanMindMapProjection.nodes(in: source)
        let projectedIDs = Set(projected.map(\.id))
        let mapping = LeafspanMindMapProjection.lineIndexMap(
            from: oldNodes,
            to: projected
        )

        let afterSelectionID: Int?
        if let preferredNodeID,
           projectedIDs.contains(preferredNodeID) {
            afterSelectionID = preferredNodeID
        } else if let oldSelection {
            afterSelectionID = mapping[oldSelection]
                ?? (projectedIDs.contains(oldSelection) ? oldSelection : nil)
                ?? projected.first?.id
        } else {
            afterSelectionID = projected.first?.id
        }

        guard let transaction = LeafspanMindMapEditTransaction(
            beforeSource: beforeSource,
            afterSource: source,
            beforeSelectionID: beforeSelectionID,
            afterSelectionID: afterSelectionID,
            action: action
        ) else {
            return
        }

        onCommit(transaction)
        nodes = projected
        collapsed = Set(oldCollapsed.compactMap {
            mapping[$0] ?? (projectedIDs.contains($0) ? $0 : nil)
        })
        selectedID = afterSelectionID
        refreshSelectedActions()
        rebuildLayout()
    }

    private func rebuildLayout() {
        let visible = LeafspanMindMapProjection.visibleNodes(
            in: nodes,
            collapsed: collapsed
        )
        var sizes: [Int: CGSize] = [:]
        sizes.reserveCapacity(visible.count)
        for node in visible {
            let width: CGFloat = node.depth == 0 ? 220 : 236
            let font = node.depth == 0
                ? UIFont.preferredFont(forTextStyle: .headline)
                : UIFont.preferredFont(forTextStyle: .body)
            let bounds = (node.title as NSString).boundingRect(
                with: CGSize(width: width - 68, height: 1_000),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font],
                context: nil
            )
            let baseHeight: CGFloat = node.depth == 0 ? 58 : 54
            sizes[node.id] = CGSize(
                width: width,
                height: max(baseHeight, ceil(bounds.height + 24))
            )
        }

        layout = LeafspanMindMapTreeLayout.layout(
            nodes: visible,
            nodeSizes: sizes,
            margin: 36,
            columnStride: 290,
            siblingGap: 22,
            rootGap: 36
        )
        didFitCurrentLayout = false
    }

    private func fitIfNeeded(viewport: CGSize) {
        guard !didFitCurrentLayout else { return }
        fit(viewport: viewport)
        didFitCurrentLayout = true
    }

    private func adjustZoom(by factor: CGFloat, viewport: CGSize) {
        let nextZoom = clampedZoom(zoom * factor)
        guard nextZoom != zoom else { return }

        viewportOffset = LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
            viewportOffset,
            from: zoom,
            to: nextZoom,
            anchor: CGPoint(
                x: viewport.width / 2,
                y: viewport.height / 2
            ),
            viewport: viewport
        )
        zoom = nextZoom
        didFitCurrentLayout = true
    }

    private func fit(viewport: CGSize) {
        guard let fitted =
            LeafspanMindMapViewportGeometry.fittingViewport(
                placements: layout.placements,
                mapSize: layout.size,
                viewport: viewport
            ) else {
            zoom = 1
            viewportOffset = .zero
            return
        }
        zoom = clampedZoom(fitted.zoom)
        viewportOffset = fitted.offset
    }

    private func screenPoint(
        _ point: CGPoint,
        viewport: CGSize,
        zoom: CGFloat,
        offset: CGSize
    ) -> CGPoint {
        CGPoint(
            x: viewport.width / 2 + offset.width
                + (point.x - layout.size.width / 2) * zoom,
            y: viewport.height / 2 + offset.height
                + (point.y - layout.size.height / 2) * zoom
        )
    }

    private func clampedZoom(_ value: CGFloat) -> CGFloat {
        min(2.2, max(0.32, value))
    }
}


private extension View {
    @ViewBuilder
    func colorInvert(if condition: Bool) -> some View {
        if condition {
            self.colorInvert()
        } else {
            self
        }
    }

    @ViewBuilder
    func conditionalKeyboardShortcut(
        _ enabled: Bool,
        _ key: KeyEquivalent,
        modifiers: EventModifiers = .command
    ) -> some View {
        if enabled {
            self.keyboardShortcut(key, modifiers: modifiers)
        } else {
            self
        }
    }
}


private struct IPadLocalGraphPopover: View {
    let centerURL: URL
    let centerTitle: String
    let markdown: String
    let workspaceRoot: URL?
    let markdownDocuments: [LeafspanDocument]
    let tagIndex: LeafspanTagIndex
    let accentColor: Color
    let onSelectPath: (String) -> Void

    @State private var incomingInputs: [LeafspanLocalGraphBuilder.NeighborInput] = []

    private var centerPath: String {
        centerURL.standardizedFileURL.path
    }

    private var outgoingInputs: [LeafspanLocalGraphBuilder.NeighborInput] {
        var result: [LeafspanLocalGraphBuilder.NeighborInput] = []
        var seen = Set<String>()

        let docsByLowerName: [String: LeafspanDocument] = Dictionary(
            markdownDocuments.map { ($0.url.lastPathComponent.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let docsByLowerStem: [String: LeafspanDocument] = Dictionary(
            markdownDocuments.map { ($0.url.deletingPathExtension().lastPathComponent.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        func addResolved(_ targetRaw: String) {
            let clean = targetRaw
                .split(separator: "#", maxSplits: 1)
                .first
                .map(String.init)?
                .removingPercentEncoding?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !clean.isEmpty,
                  !clean.hasPrefix("http://"),
                  !clean.hasPrefix("https://"),
                  !clean.hasPrefix("mailto:") else { return }

            let relativeCandidate = centerURL.deletingLastPathComponent()
                .appendingPathComponent(clean)
                .standardizedFileURL
            if FileManager.default.fileExists(atPath: relativeCandidate.path) {
                let p = relativeCandidate.path
                if p != centerPath, seen.insert(p).inserted {
                    result.append(.init(id: p, title: relativeCandidate.deletingPathExtension().lastPathComponent, targetPath: p))
                }
                return
            }

            let filename = URL(fileURLWithPath: clean).lastPathComponent.lowercased()
            let stem = URL(fileURLWithPath: clean).deletingPathExtension().lastPathComponent.lowercased()
            if let doc = docsByLowerName[filename] ?? docsByLowerStem[stem] {
                let p = doc.url.standardizedFileURL.path
                if p != centerPath, seen.insert(p).inserted {
                    result.append(.init(id: p, title: doc.name, targetPath: p))
                }
            }
        }

        let ns = markdown as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        if let mdRegex = try? NSRegularExpression(pattern: #"\[[^\]]+\]\(([^)\n]+)\)"#) {
            for match in mdRegex.matches(in: markdown, range: fullRange) where match.numberOfRanges > 1 {
                addResolved(ns.substring(with: match.range(at: 1)))
            }
        }
        if let wikiRegex = try? NSRegularExpression(pattern: #"\[\[([^\]\n|]+)(?:\|[^\]\n]+)?\]\]"#) {
            for match in wikiRegex.matches(in: markdown, range: fullRange) where match.numberOfRanges > 1 {
                addResolved(ns.substring(with: match.range(at: 1)))
            }
        }
        return result
    }

    private var graph: LeafspanLocalGraph {
        LeafspanLocalGraphBuilder.build(
            centerID: centerPath,
            centerTitle: centerTitle,
            outgoing: outgoingInputs,
            incoming: incomingInputs,
            tagIndex: tagIndex,
            maxNeighbors: 10
        )
    }

    var body: some View {
        let current = graph
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if current.isEmpty {
                        ContentUnavailableView {
                            Label(String(localized: "Local Graph"), systemImage: "circle.hexagongrid")
                        } description: {
                            Text(String(localized: "Link to other notes or share #tags to see local connections here."))
                        }
                        .padding(.vertical, 24)
                    } else {
                        graphCanvas(current)
                            .frame(height: 210)
                            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(.horizontal, 14)

                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(current.neighbors) { node in
                                Button {
                                    if let path = node.targetPath {
                                        onSelectPath(path)
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Circle()
                                            .fill(nodeColor(for: node.relation))
                                            .frame(width: 8, height: 8)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(node.title)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text(relationSubtitle(for: node))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                }
                .padding(.vertical, 12)
            }
            .navigationTitle(String(localized: "Local Graph"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .adaptivePopoverFrame(width: 340, height: 420)
        .task(id: centerPath) {
            let targetName = centerURL.lastPathComponent.lowercased()
            let targetStem = centerURL.deletingPathExtension().lastPathComponent.lowercased()
            let docs = markdownDocuments.map { ($0.url.standardizedFileURL, $0.name) }
            let found = await Task.detached(priority: .utility) { () -> [LeafspanLocalGraphBuilder.NeighborInput] in
                var backlinks: [LeafspanLocalGraphBuilder.NeighborInput] = []
                for (docURL, name) in docs {
                    let path = docURL.path
                    guard path != centerPath else { continue }
                    guard let data = try? Data(contentsOf: docURL, options: [.mappedIfSafe]),
                          data.count <= 256 * 1024,
                          let text = String(data: data, encoding: .utf8) else { continue }
                    let lower = text.lowercased()
                    if lower.contains(targetName) || lower.contains("[[" + targetStem) {
                        backlinks.append(.init(id: path, title: name, targetPath: path))
                    }
                }
                return backlinks
            }.value
            guard !Task.isCancelled else { return }
            incomingInputs = found
        }
    }

    private func graphCanvas(_ graph: LeafspanLocalGraph) -> some View {
        GeometryReader { geo in
            let size = geo.size
            let cPt = CGPoint(
                x: graph.center.normalizedPosition.x * size.width,
                y: graph.center.normalizedPosition.y * size.height
            )
            ZStack {
                Canvas { context, canvasSize in
                    let centerPt = CGPoint(
                        x: graph.center.normalizedPosition.x * canvasSize.width,
                        y: graph.center.normalizedPosition.y * canvasSize.height
                    )
                    for node in graph.neighbors {
                        let nPt = CGPoint(
                            x: node.normalizedPosition.x * canvasSize.width,
                            y: node.normalizedPosition.y * canvasSize.height
                        )
                        var path = Path()
                        path.move(to: centerPt)
                        path.addLine(to: nPt)
                        let color = nodeColor(for: node.relation).opacity(0.35)
                        if node.relation == .sharedTag {
                            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.0, dash: [3, 3]))
                        } else {
                            context.stroke(path, with: .color(color), lineWidth: 1.25)
                        }
                    }
                }
                .allowsHitTesting(false)

                ForEach(graph.neighbors) { node in
                    let pt = CGPoint(
                        x: node.normalizedPosition.x * size.width,
                        y: node.normalizedPosition.y * size.height
                    )
                    Button {
                        if let path = node.targetPath {
                            onSelectPath(path)
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Circle()
                                .fill(nodeColor(for: node.relation))
                                .frame(width: 9, height: 9)
                            Text(node.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: 74)
                        }
                    }
                    .buttonStyle(.plain)
                    .position(pt)
                }

                VStack(spacing: 2) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 11, height: 11)
                    Text(graph.center.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .frame(maxWidth: 96)
                }
                .position(cPt)
                .allowsHitTesting(false)
            }
        }
    }

    private func nodeColor(for relation: LeafspanGraphRelationKind) -> Color {
        switch relation {
        case .center, .bidirectional: return accentColor
        case .outgoing: return .blue
        case .incoming: return .green
        case .sharedTag: return .orange
        }
    }

    private func relationSubtitle(for node: LeafspanGraphNode) -> String {
        switch node.relation {
        case .center: return ""
        case .bidirectional: return String(localized: "Mutual Link")
        case .outgoing: return String(localized: "Outgoing Link")
        case .incoming: return String(localized: "Backlink")
        case .sharedTag:
            let tags = node.sharedTags.prefix(3).map { "#\($0)" }.joined(separator: " ")
            return tags.isEmpty ? String(localized: "Shared Tag") : tags
        }
    }
}
