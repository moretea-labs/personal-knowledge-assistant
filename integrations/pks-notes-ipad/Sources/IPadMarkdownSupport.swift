import LeafspanShared
import SwiftUI
import UIKit

final class IPadMindMapUndoTarget: NSObject, ObservableObject {
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private let fallbackUndoManager = UndoManager()
    var apply: ((LeafspanMindMapEditTransaction) -> Void)?

    func registerUndo(
        for transaction: LeafspanMindMapEditTransaction,
        undoManager: UndoManager?,
        actionName: String
    ) {
        let manager = resolvedManager(undoManager)
        manager.registerUndo(withTarget: self) { target in
            target.perform(
                transaction.reversed,
                undoManager: manager,
                actionName: actionName
            )
        }
        manager.setActionName(actionName)
        syncCapabilities(using: manager)
    }

    func undo(using undoManager: UndoManager?) {
        let manager = resolvedManager(undoManager)
        guard manager.canUndo else { return }
        manager.undo()
        syncCapabilities(using: manager)
    }

    func redo(using undoManager: UndoManager?) {
        let manager = resolvedManager(undoManager)
        guard manager.canRedo else { return }
        manager.redo()
        syncCapabilities(using: manager)
    }

    func reset(undoManager: UndoManager?) {
        undoManager?.removeAllActions(withTarget: self)
        fallbackUndoManager.removeAllActions()
        apply = nil
        canUndo = false
        canRedo = false
    }

    private func syncCapabilities(using manager: UndoManager) {
        canUndo = manager.canUndo
        canRedo = manager.canRedo
    }

    private func resolvedManager(_ undoManager: UndoManager?) -> UndoManager {
        undoManager ?? fallbackUndoManager
    }

    private func perform(
        _ transaction: LeafspanMindMapEditTransaction,
        undoManager: UndoManager,
        actionName: String
    ) {
        apply?(transaction)
        undoManager.registerUndo(withTarget: self) { target in
            target.perform(
                transaction.reversed,
                undoManager: undoManager,
                actionName: actionName
            )
        }
        undoManager.setActionName(actionName)
        syncCapabilities(using: undoManager)
    }
}

enum IPadMarkdownMode: CaseIterable, Equatable {
    case read
    case split
    case edit
    case mindMap

    static func resolvedDefault(sharedMode: LeafspanDocumentPresentationMode?) -> IPadMarkdownMode {
        let engine = LeafspanMarkdownEditorEngineMode.restored(
            from: UserDefaults.standard.string(forKey: LeafspanMarkdownEditorEngineMode.userDefaultsKey)
        )
        if engine == .livePreview {
            return sharedMode == .mindMap ? .mindMap : .edit
        }
        if let sharedMode {
            return IPadMarkdownMode(sharedMode: sharedMode)
        }
        return .read
    }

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

enum IPadMarkdownPresentation {
    case document
    case studyNote
}

struct IPadMarkdownAssetPickerSheet: View {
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

struct IPadStudyNotePicker: View {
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


enum IPadMarkdownSnippetHelper {
    static func embedSnippet(for asset: LeafspanDocument, relativeTo noteURL: URL) -> String {
        if asset.kind == .handwritten {
            return "\n![[\(asset.url.lastPathComponent)]]\n"
        }
        let baseDir = noteURL.deletingLastPathComponent().standardizedFileURL.path
        let assetPath = asset.url.standardizedFileURL.path
        let prefix = baseDir.hasSuffix("/") ? baseDir : baseDir + "/"
        let relPath = assetPath.hasPrefix(prefix)
            ? String(assetPath.dropFirst(prefix.count))
            : asset.url.lastPathComponent
        let encoded = relPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? relPath
        return "\n![\(asset.name)](\(encoded))\n"
    }

    static func insert(
        snippet: String,
        into current: String,
        selectionBox: Any?
    ) -> (updated: String, nextSelectionBox: Any?) {
        if #available(iOS 18.0, *),
           let selection = selectionBox as? TextSelection,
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
            let rawNewOffset = min(updated.count, prefixOffset + adjustedSnippet.count)
            let newOffset = (snippet == "[[]]" && rawNewOffset >= 2) ? (rawNewOffset - 2) : rawNewOffset
            let newIndex = updated.index(updated.startIndex, offsetBy: newOffset)
            return (updated, TextSelection(insertionPoint: newIndex))
        }
        var updated = current
        if snippet.hasPrefix("\n") && (current.isEmpty || current.hasSuffix("\n")) {
            updated += String(snippet.dropFirst())
        } else {
            updated += snippet
        }
        if #available(iOS 18.0, *) {
            let offset = (snippet == "[[]]" && updated.count >= 2) ? (updated.count - 2) : updated.count
            let idx = updated.index(updated.startIndex, offsetBy: offset)
            return (updated, TextSelection(insertionPoint: idx))
        }
        return (updated, selectionBox)
    }

    struct AppendedBlockResult: Equatable {
        let updated: String
        let insertedRange: NSRange
    }

    static func appendingBlockWithRange(_ block: String, to current: String) -> AppendedBlockResult {
        let separator: String
        if current.isEmpty || current.hasSuffix("\n\n") {
            separator = ""
        } else if current.hasSuffix("\n") {
            separator = "\n"
        } else {
            separator = "\n\n"
        }
        let prefixLength = ((current + separator) as NSString).length
        let updated = current + separator + block + "\n"
        let blockLength = (block as NSString).length
        return AppendedBlockResult(
            updated: updated,
            insertedRange: NSRange(location: prefixLength, length: blockLength)
        )
    }

    static func appendingBlock(_ block: String, to current: String) -> String {
        appendingBlockWithRange(block, to: current).updated
    }
}


struct IPadCompactTagToolbarButton: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "tag")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(appearance.theme.ink)
                .frame(width: 32, height: 32)
                .background(Circle().fill(appearance.theme.surface))
                .frame(
                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Manage Tags"))
    }
}

struct IPadMarkdownLoadOverlay: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore
    let isLoading: Bool
    let loadFailed: Bool
    let errorDetail: String?
    let onRefresh: () -> Void

    var body: some View {
        if isLoading {
            ZStack {
                appearance.theme.canvas
                ProgressView().controlSize(.regular)
            }
        } else if loadFailed {
            ZStack {
                appearance.theme.canvas
                ContentUnavailableView {
                    Label(String(localized: "Unable to Open Document"), systemImage: "exclamationmark.triangle")
                } description: {
                    if let errorDetail, !errorDetail.isEmpty {
                        Text(errorDetail)
                    }
                } actions: {
                    Button(String(localized: "Refresh"), action: onRefresh)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

struct IPadMarkdownV14SheetsModifier: ViewModifier {
    let fileURL: URL
    let expectedRoot: URL?
    @Binding var showsTagEditor: Bool
    @Binding var showsProPaywall: Bool
    @Binding var mermaidError: String?
    let onTagsSaved: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @EnvironmentObject private var appLock: IPadAppLockController

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showsProPaywall) {
                IPadProPaywallView(highlightedFeature: .whiteboardStudio)
                    .environmentObject(purchases)
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showsTagEditor) {
                IPadFileTagEditorSheet(
                    fileURL: fileURL,
                    expectedRoot: expectedRoot,
                    suggestedWorkspaceTags: workspace.tagIndex.tags.map(\.name),
                    onSaved: { _ in
                        guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
                            return
                        }
                        onTagsSaved()
                    }
                )
                .environmentObject(appearance)
                .environmentObject(workspace)
                .environmentObject(appLock)
                .presentationDetents([.medium, .large])
            }
            .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
                if showsTagEditor,
                   IPadFileTagEditorProtectionPolicy.hasSwitchedWorkspace(
                       expectedRoot: expectedRoot,
                       currentRoot: workspace.root
                   ) {
                    showsTagEditor = false
                }
            }
            .alert(
                String(localized: "Action Failed"),
                isPresented: Binding(
                    get: { mermaidError != nil },
                    set: { if !$0 { mermaidError = nil } }
                )
            ) {
                Button(String(localized: "OK"), role: .cancel) { mermaidError = nil }
            } message: {
                Text(mermaidError ?? "")
            }
    }
}

enum IPadMermaidCanvasBridge {
    struct ConversionResult: Equatable, Sendable {
        let document: LeafspanDocument
        let embedWikilink: String?
        let createdNew: Bool
    }

    static func convert(
        mermaidSource: String,
        sourceMarkdownURL: URL,
        currentMarkdown: String,
        language: LeafspanStudyLanguage = IPadPDFDocumentHelpers.resolvedDigestLanguage(),
        fileManager: FileManager = .default
    ) async throws -> ConversionResult {
        let folder = sourceMarkdownURL.deletingLastPathComponent()
        if let existingURL = LeafspanMermaidEmbedHelper.existingEmbeddedLeafnote(
            afterMermaid: mermaidSource,
            in: currentMarkdown,
            directory: folder,
            fileManager: fileManager
        ) {
            return ConversionResult(
                document: LeafspanDocument(url: existingURL, kind: .handwritten),
                embedWikilink: nil,
                createdNew: false
            )
        }

        let stem = sourceMarkdownURL.deletingPathExtension().lastPathComponent
        let baseTitle = LeafspanMermaidToLeafnoteConverter.defaultPackageBaseTitle(
            forNoteStem: stem,
            language: language
        )
        let createdURL = try await LeafspanMermaidToLeafnoteConverter.createLeafnotePackage(
            fromMermaid: mermaidSource,
            baseTitle: baseTitle,
            in: folder,
            language: language,
            fileManager: fileManager
        )
        let embed = LeafspanCrossDocumentLinkBuilder.wikilink(for: createdURL)
        return ConversionResult(
            document: LeafspanDocument(url: createdURL, kind: .handwritten),
            embedWikilink: embed,
            createdNew: true
        )
    }

    static func mindMapUndoActionName(_ action: LeafspanMindMapEditAction) -> String {
        switch action {
        case .createMap: return String(localized: "Create Mind Map")
        case .addChild, .addSibling: return String(localized: "Add Mind Map Node")
        case .rename: return String(localized: "Rename Mind Map Node")
        case .move: return String(localized: "Move Mind Map Node")
        case .promote, .demote: return String(localized: "Change Mind Map Level")
        case .deleteNode: return String(localized: "Delete Mind Map Node")
        case .deleteBranch: return String(localized: "Delete Mind Map Branch")
        case .edit: return String(localized: "Edit Mind Map")
        }
    }
}

extension IPadMarkdownSnippetHelper {
    static func nsRange(in text: String, selectionBox: Any?) -> NSRange {
        let ns = text as NSString
        if #available(iOS 18.0, *),
           let selection = selectionBox as? TextSelection,
           case .selection(let range) = selection.indices,
           range.lowerBound >= text.startIndex,
           range.upperBound <= text.endIndex {
            return NSRange(range, in: text)
        }
        return NSRange(location: ns.length, length: 0)
    }

    static func selectionBox(for nsRange: NSRange, in text: String, fallback: Any?) -> Any? {
        if #available(iOS 18.0, *), let swiftRange = Range(nsRange, in: text) {
            return TextSelection(range: swiftRange)
        }
        return fallback
    }

    struct EditOutput {
        let updated: String
        let nextSelectionBox: Any?
    }

    static func applyCommand(
        _ command: MarkdownEditCommand,
        to current: String,
        selectionBox: Any?
    ) -> EditOutput {
        let range = nsRange(in: current, selectionBox: selectionBox)
        let result = MarkdownEditing.apply(command, to: current, selection: range)
        return EditOutput(
            updated: result.text,
            nextSelectionBox: Self.selectionBox(for: result.selection, in: result.text, fallback: selectionBox)
        )
    }

    static func smartPaste(
        _ pasted: String,
        into current: String,
        selectionBox: Any?
    ) -> EditOutput {
        let range = nsRange(in: current, selectionBox: selectionBox)
        let result = MarkdownSmartEditing.smartPaste(pasted, into: current, selection: range)
        return EditOutput(
            updated: result.text,
            nextSelectionBox: Self.selectionBox(for: result.selection, in: result.text, fallback: selectionBox)
        )
    }

    static func indentList(
        in current: String,
        selectionBox: Any?,
        outdent: Bool
    ) -> EditOutput? {
        let range = nsRange(in: current, selectionBox: selectionBox)
        guard let result = MarkdownSmartEditing.indentListLines(in: current, selection: range, outdent: outdent) else {
            return nil
        }
        return EditOutput(
            updated: result.text,
            nextSelectionBox: Self.selectionBox(for: result.selection, in: result.text, fallback: selectionBox)
        )
    }
}

enum IPadMarkdownCompactModalPolicy {
    enum ResetPlacement: Equatable {
        case topBarLeading
        case topBarTrailing
    }

    static func shouldShowDoneButton(isCompact: Bool) -> Bool {
        isCompact
    }

    static func localGraphResetPlacement(isCompact: Bool) -> ResetPlacement {
        isCompact ? .topBarLeading : .topBarTrailing
    }

    static var compactMoreHitTarget: CGFloat {
        LeafspanDesignMetrics.minimumInteractiveTarget
    }
}

struct IPadMarkdownCompactMoreMenu<OutlinePopover: View, GraphPopover: View>: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue

    let theme: IPadActiveTheme
    var loadFailed: Bool = false
    let canShowOutline: Bool
    @Binding var isOutlinePresented: Bool
    @Binding var showsLocalGraph: Bool
    let onToggleOutline: () -> Void
    let onManageTags: () -> Void
    var onFind: (() -> Void)? = nil
    var isFocusMode: Bool = false
    var onToggleFocusMode: (() -> Void)? = nil
    var onOutlineDismiss: (() -> Void)? = nil
    var onLocalGraphDismiss: (() -> Void)? = nil
    @ViewBuilder let outlinePopover: () -> OutlinePopover
    @ViewBuilder let localGraphPopover: () -> GraphPopover

    private var isLive: Bool {
        LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview
    }

    var body: some View {
        Menu {
            if let onFind {
                Button(action: onFind) {
                    Label(String(localized: "Find in Document"), systemImage: "magnifyingglass")
                }
                .accessibilityIdentifier("leafspan.markdown.compactFind")
            }
            if let onToggleFocusMode {
                Button(action: onToggleFocusMode) {
                    Label(
                        isFocusMode ? String(localized: "Exit Focus Mode") : String(localized: "Focus Mode"),
                        systemImage: isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                    )
                }
                .accessibilityIdentifier("leafspan.markdown.compactFocus")
            }
            if canShowOutline {
                Button {
                    showsLocalGraph = false
                    onToggleOutline()
                } label: {
                    Label(String(localized: "Outline"), systemImage: "list.bullet.indent")
                }
            }
            Button(action: onManageTags) {
                Label(String(localized: "Manage Tags"), systemImage: "tag")
            }
            .disabled(loadFailed)
            Button {
                isOutlinePresented = false
                showsLocalGraph.toggle()
            } label: {
                Label(String(localized: "Local Graph"), systemImage: "circle.hexagongrid")
            }
            Divider()
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    editorEngineModeRaw = isLive
                        ? LeafspanMarkdownEditorEngineMode.classicSource.rawValue
                        : LeafspanMarkdownEditorEngineMode.livePreview.rawValue
                }
            } label: {
                Label(
                    isLive
                        ? String(localized: "Switch to Classic Source & Split")
                        : String(localized: "Switch to Live Preview"),
                    systemImage: isLive ? "chevron.left.forwardslash.chevron.right" : "doc.richtext"
                )
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(theme.ink)
                .frame(width: 32, height: 32)
                .background(Circle().fill(theme.surface))
                .frame(
                    minWidth: IPadMarkdownCompactModalPolicy.compactMoreHitTarget,
                    minHeight: IPadMarkdownCompactModalPolicy.compactMoreHitTarget
                )
                .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "More"))
        .accessibilityIdentifier("leafspan.markdown.compactMore")
        .background {
            Color.clear
                .sheet(isPresented: $isOutlinePresented, onDismiss: onOutlineDismiss) {
                    outlinePopover()
                }
        }
        .background {
            Color.clear
                .sheet(isPresented: $showsLocalGraph, onDismiss: onLocalGraphDismiss) {
                    localGraphPopover()
                }
        }
    }
}

struct IPadMarkdownDocumentLocationModifier: ViewModifier {
    let url: URL
    let scenePhase: ScenePhase
    let isDirty: Bool
    let loadFailed: Bool
    @Binding var suppressDisappearSave: Bool
    @Binding var autosaveTask: Task<Void, Never>?
    let onSave: () -> Void
    let onStopLiveVoice: () -> Void
    let onDidRestore: () -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .leafspanDocumentFlushPendingEdits)) { notification in
                guard IPadDocumentLocationChange.matchesFlushNotification(notification, documentURL: url).matches else {
                    return
                }
                autosaveTask?.cancel()
                autosaveTask = nil
                if isDirty && !loadFailed && !suppressDisappearSave {
                    onSave()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .leafspanDocumentLocationDidChange)) { notification in
                guard IPadDocumentLocationChange.match(from: notification, documentURL: url) != nil else {
                    return
                }
                suppressDisappearSave = true
                autosaveTask?.cancel()
                autosaveTask = nil
                onStopLiveVoice()
            }
            .onReceive(NotificationCenter.default.publisher(for: .leafspanDocumentDidRestore)) { notification in
                guard let restoredURL = notification.object as? URL,
                      restoredURL.standardizedFileURL.path == url.standardizedFileURL.path else {
                    return
                }
                onDidRestore()
            }
            .onChange(of: scenePhase) { _, phase in
                if (phase == .background || phase == .inactive),
                   isDirty && !loadFailed && !suppressDisappearSave {
                    autosaveTask?.cancel()
                    onSave()
                }
            }
    }
}
