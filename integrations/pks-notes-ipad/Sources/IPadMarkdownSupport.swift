import LeafspanShared
import SwiftUI
import UIKit

final class IPadMindMapUndoTarget: NSObject, ObservableObject {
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

final class IPadMarkdownMemoryCache: @unchecked Sendable {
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
    private var latestByPath: [String: Box] = [:]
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

    /// Zero-I/O cache lookup keyed solely by normalized path for SwiftUI `init()`.
    /// Disk freshness is reconciled asynchronously by `.task(id:)`.
    func cachedFast(for url: URL) -> LeafspanMarkdownDocumentState? {
        let path = url.standardizedFileURL.path
        lock.lock()
        let box = latestByPath[path]
        lock.unlock()
        return box?.state
    }

    func cached(for url: URL) -> LeafspanMarkdownDocumentState? {
        cache.object(forKey: cacheKey(for: url))?.state
    }

    func store(_ state: LeafspanMarkdownDocumentState, for url: URL) {
        let path = url.standardizedFileURL.path
        let key = cacheKey(for: url)
        let box = Box(state)
        let cost = max(1, state.draft.utf8.count)
        cache.setObject(box, forKey: key, cost: cost)
        lock.lock()
        keysByPath[path, default: []].insert(key)
        if latestByPath.count >= 16, latestByPath[path] == nil {
            latestByPath.removeAll(keepingCapacity: true)
        }
        latestByPath[path] = box
        lock.unlock()
    }

    func invalidate(url: URL) {
        let path = url.standardizedFileURL.path
        lock.lock()
        let keys = keysByPath.removeValue(forKey: path) ?? []
        latestByPath.removeValue(forKey: path)
        lock.unlock()
        for key in keys {
            cache.removeObject(forKey: key)
        }
    }

    func evictAll() {
        cache.removeAllObjects()
        lock.lock()
        keysByPath.removeAll()
        latestByPath.removeAll()
        lock.unlock()
    }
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

    static func appendingBlock(_ block: String, to current: String) -> String {
        let separator: String
        if current.isEmpty || current.hasSuffix("\n\n") {
            separator = ""
        } else if current.hasSuffix("\n") {
            separator = "\n"
        } else {
            separator = "\n\n"
        }
        return current + separator + block + "\n"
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
    @Binding var showsTagEditor: Bool
    @Binding var showsProPaywall: Bool
    @Binding var mermaidError: String?
    let onTagsSaved: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var purchases: LeafspanProPurchases

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showsProPaywall) {
                IPadProPaywallView()
                    .environmentObject(purchases)
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showsTagEditor) {
                IPadFileTagEditorSheet(
                    fileURL: fileURL,
                    suggestedWorkspaceTags: workspace.tagIndex.tags.map(\.name),
                    onSaved: { _ in onTagsSaved() }
                )
                .environmentObject(appearance)
                .presentationDetents([.medium, .large])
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
    @MainActor
    static func convert(
        mermaidSource: String,
        sourceMarkdownURL: URL,
        workspace: IPadWorkspaceCoordinator,
        appendSnippet: (String) -> Void
    ) async throws -> LeafspanDocument {
        let baseTitle = sourceMarkdownURL.deletingPathExtension().lastPathComponent
        let folder = sourceMarkdownURL.deletingLastPathComponent()
        let isChinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
        let createdURL = try await LeafspanMermaidToLeafnoteConverter.createLeafnotePackage(
            fromMermaid: mermaidSource,
            baseTitle: baseTitle,
            in: folder,
            chinese: isChinese
        )
        appendSnippet("\n![[\(createdURL.lastPathComponent)]]\n")
        workspace.refresh()
        return LeafspanDocument(url: createdURL, kind: .handwritten)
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

/// Consistency-guarded snapshot undo history for programmatic Markdown transforms
/// (quick-insert snippets, dropped citations) when no `UITextView` undo manager owns the edit.
struct IPadMarkdownUndoHistory: Equatable {
    struct Entry: Equatable {
        let before: String
        let after: String
    }

    private(set) var undoStack: [Entry] = []
    private(set) var redoStack: [Entry] = []

    func canUndo(for current: String) -> Bool {
        undoStack.last?.after == current
    }

    func canRedo(for current: String) -> Bool {
        redoStack.last?.before == current
    }

    mutating func push(before: String, after: String) {
        guard before != after else { return }
        if undoStack.last?.after != before {
            undoStack.removeAll()
        }
        undoStack.append(Entry(before: before, after: after))
        if undoStack.count > 40 {
            undoStack.removeFirst(undoStack.count - 40)
        }
        redoStack.removeAll()
    }

    mutating func invalidateIfDiverged(current: String) {
        if let topUndo = undoStack.last, topUndo.after != current {
            undoStack.removeAll()
        }
        if let topRedo = redoStack.last, topRedo.before != current {
            redoStack.removeAll()
        }
    }

    mutating func popUndo(current: String) -> String? {
        guard let entry = undoStack.last, entry.after == current else {
            undoStack.removeAll()
            return nil
        }
        undoStack.removeLast()
        redoStack.append(entry)
        return entry.before
    }

    mutating func popRedo(current: String) -> String? {
        guard let entry = redoStack.last, entry.before == current else {
            redoStack.removeAll()
            return nil
        }
        redoStack.removeLast()
        undoStack.append(entry)
        return entry.after
    }

    mutating func reset() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}

/// Bridges the active `UITextView.undoManager` into SwiftUI toolbar controls
/// without triggering state publication during view update passes.
@MainActor
final class IPadMarkdownEditorUndoBridge: ObservableObject {
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private weak var activeTextView: UITextView?
    private weak var observedUndoManager: UndoManager?
    private var observers: [NSObjectProtocol] = []

    deinit {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func attach(to textView: UITextView) {
        if activeTextView !== textView {
            activeTextView = textView
        }
        rebindUndoManager(textView.undoManager)
        refresh()
    }

    func scheduleAttach(to textView: UITextView) {
        if activeTextView !== textView {
            activeTextView = textView
        }
        rebindUndoManager(textView.undoManager)
        scheduleRefresh()
    }

    func scheduleDetach(ifMatching textView: UITextView) {
        guard activeTextView === textView else { return }
        activeTextView = nil
        rebindUndoManager(nil)
        scheduleRefresh()
    }

    func scheduleRefresh(for textView: UITextView? = nil) {
        if let textView {
            guard activeTextView == nil || activeTextView === textView || textView.isFirstResponder else {
                return
            }
            if activeTextView !== textView {
                activeTextView = textView
            }
            rebindUndoManager(textView.undoManager)
        }
        Task { @MainActor [weak self] in
            self?.refresh()
        }
    }

    func refresh() {
        let um = activeTextView?.undoManager
        let nextUndo = um?.canUndo ?? false
        let nextRedo = um?.canRedo ?? false
        if canUndo != nextUndo { canUndo = nextUndo }
        if canRedo != nextRedo { canRedo = nextRedo }
    }

    func reset() {
        activeTextView?.undoManager?.removeAllActions()
        refresh()
    }

    @discardableResult
    func undo() -> Bool {
        guard let um = activeTextView?.undoManager, um.canUndo else { return false }
        um.undo()
        refresh()
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard let um = activeTextView?.undoManager, um.canRedo else { return false }
        um.redo()
        refresh()
        return true
    }

    private func rebindUndoManager(_ undoManager: UndoManager?) {
        guard observedUndoManager !== undoManager else { return }
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
        observers.removeAll()
        observedUndoManager = undoManager
        guard let undoManager else { return }
        let names: [Notification.Name] = [
            .NSUndoManagerDidUndoChange,
            .NSUndoManagerDidRedoChange,
            .NSUndoManagerDidCloseUndoGroup,
            .NSUndoManagerCheckpoint
        ]
        for name in names {
            let token = NotificationCenter.default.addObserver(
                forName: name,
                object: undoManager,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
            observers.append(token)
        }
    }
}

struct IPadMarkdownCompactMoreMenu<OutlinePopover: View, GraphPopover: View>: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue

    let theme: IPadActiveTheme
    let canShowOutline: Bool
    @Binding var isOutlinePresented: Bool
    @Binding var showsLocalGraph: Bool
    let onToggleOutline: () -> Void
    let onManageTags: () -> Void
    @ViewBuilder let outlinePopover: () -> OutlinePopover
    @ViewBuilder let localGraphPopover: () -> GraphPopover

    private var isLive: Bool {
        LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview
    }

    var body: some View {
        Menu {
            if canShowOutline {
                Button(action: onToggleOutline) {
                    Label(String(localized: "Outline"), systemImage: "list.bullet.indent")
                }
            }
            Button(action: onManageTags) {
                Label(String(localized: "Manage Tags"), systemImage: "tag")
            }
            Button {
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
        }
        .accessibilityLabel(String(localized: "More"))
        .accessibilityIdentifier("leafspan.markdown.compactMore")
        .popover(isPresented: $isOutlinePresented) {
            outlinePopover()
        }
        .popover(isPresented: $showsLocalGraph) {
            localGraphPopover()
        }
    }
}
