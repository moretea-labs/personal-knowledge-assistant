import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers
import LeafspanShared


// Canvas commands share one dispatcher. The inline editor forwards Tab/Return
// to the create queue; other keystrokes retain native text-editing behavior.
enum MindMapKeyboard {
    enum Command: Equatable {
        case previous, next, parentOrCollapse, childOrExpand
        case moveUp, moveDown, addChild, addSibling, promote, demote, rename, toggleBranch
        case deleteLeaf, deleteBranch, boldTitle, italicTitle, toggleTask
        case fit, centerRoot, tidyLayout, zoomIn, zoomOut, clearSelection
    }

    static func command(for key: KeyEquivalent, modifiers: EventModifiers) -> Command? {
        if modifiers.contains(.option) {
            return optionCommand(for: key, modifiers: modifiers)
        }
        guard !modifiers.contains(.control) else { return nil }
        if modifiers.contains(.command) {
            return commandModifierCommand(for: key, modifiers: modifiers)
        }
        if key == .tab {
            // macOS consumes Shift+Tab as backward focus traversal before a
            // SwiftUI canvas onKeyPress, so do not advertise an unreachable shortcut.
            return modifiers.contains(.shift) ? nil : .addChild
        }
        if modifiers.contains(.shift) {
            return shiftCommand(for: key)
        }
        return plainCommand(for: key)
    }

    private static func optionCommand(for key: KeyEquivalent, modifiers: EventModifiers) -> Command? {
        guard modifiers == .option else { return nil }
        switch key {
        case .upArrow: return .moveUp
        case .downArrow: return .moveDown
        case .leftArrow: return .promote
        case .rightArrow: return .demote
        default: return nil
        }
    }

    private static func commandModifierCommand(for key: KeyEquivalent, modifiers: EventModifiers) -> Command? {
        // Cmd+B / Cmd+I / Cmd+Return are owned by the app menu so they
        // work without relying on canvas first-responder focus. The menu
        // routes them back here only while a Mind Map is actually mounted.
        let hasShift = modifiers.contains(.shift)
        switch key {
        case .delete where !hasShift: return .deleteBranch
        case "0" where !hasShift: return .fit
        case "-" where !hasShift: return .zoomOut
        case "=", "+": return .zoomIn
        default: return nil
        }
    }

    private static func shiftCommand(for key: KeyEquivalent) -> Command? {
        switch key {
        case "1", "!": return .fit
        case "0", ")": return .centerRoot
        default: return nil
        }
    }

    private static func plainCommand(for key: KeyEquivalent) -> Command? {
        switch key {
        case .upArrow: return .previous
        case .downArrow: return .next
        case .leftArrow: return .parentOrCollapse
        case .rightArrow: return .childOrExpand
        case .return: return .addSibling
        case .delete: return .deleteLeaf
        case .space: return .toggleBranch
        case .escape: return .clearSelection
        case "e": return .rename
        default: return nil
        }
    }

    // Visible outline is already the current keyboard traversal order.
    // Parent/child resolution uses Markdown depth, not a second tree authority.
    static func selection(
        from selectedID: Int?,
        in visible: [MindMapNode],
        moving direction: Command
    ) -> Int? {
        guard !visible.isEmpty else { return nil }
        guard let selectedID, let index = visible.firstIndex(where: { $0.id == selectedID }) else {
            return direction == .previous ? visible.last?.id : visible.first?.id
        }
        switch direction {
        case .previous: return visible[max(0, index - 1)].id
        case .next: return visible[min(visible.count - 1, index + 1)].id
        case .parentOrCollapse:
            return visible[..<index].last(where: { $0.depth < visible[index].depth })?.id
        case .childOrExpand:
            let following = visible.index(after: index)
            guard following < visible.endIndex,
                  visible[following].depth > visible[index].depth else { return nil }
            return visible[following].id
        default: return nil
        }
    }
}

/// Undo an uncommitted list-node insertion only in the exact draft where
/// the temporary placeholder was created. Also used on canvas disappearance.
enum MindMapPendingCreation {
    static func rollback(in source: String, expected: String, nodeID: Int) -> String? {
        guard source == expected,
              MindMapOutline.nodes(in: source).contains(where: {
                  $0.id == nodeID && $0.title == "New idea"
              }) else { return nil }
        return MindMapOutline.deleteLeaf(in: source, nodeID: nodeID)
    }
}

final class MindMapUndoTarget: NSObject, ObservableObject {
    var apply: ((LeafspanMindMapEditTransaction) -> Bool)?
    @Published private var historyRevision: UInt64 = 0
    private weak var observedUndoManager: UndoManager?
    private var historyObservers: [NSObjectProtocol] = []

    var canUndo: Bool { observedUndoManager?.canUndo ?? false }
    var canRedo: Bool { observedUndoManager?.canRedo ?? false }

    func undo() { observedUndoManager?.undo() }
    func redo() { observedUndoManager?.redo() }

    func observeUndoManager(_ manager: UndoManager?) {
        guard observedUndoManager !== manager else { return }
        historyObservers.forEach(NotificationCenter.default.removeObserver)
        historyObservers.removeAll()
        observedUndoManager = manager
        if let manager {
            for name in [Notification.Name.NSUndoManagerDidUndoChange,
                         Notification.Name.NSUndoManagerDidRedoChange,
                         Notification.Name.NSUndoManagerDidCloseUndoGroup] {
                historyObservers.append(NotificationCenter.default.addObserver(
                    forName: name, object: manager, queue: .main
                ) { [weak self] _ in
                    self?.historyRevision &+= 1
                })
            }
        }
        historyRevision &+= 1
    }

    deinit {
        historyObservers.forEach(NotificationCenter.default.removeObserver)
    }

    func registerUndo(
        for transaction: LeafspanMindMapEditTransaction,
        undoManager: UndoManager?,
        actionName: String
    ) {
        guard let undoManager else { return }
        observeUndoManager(undoManager)
        undoManager.registerUndo(withTarget: self) { [weak undoManager] target in
            guard let undoManager else { return }
            target.perform(
                transaction.reversed,
                undoManager: undoManager,
                actionName: actionName
            )
        }
        undoManager.setActionName(actionName)
        historyRevision &+= 1
    }

    private func perform(
        _ transaction: LeafspanMindMapEditTransaction,
        undoManager: UndoManager,
        actionName: String
    ) {
        // Do not overwrite Markdown edits made after this transaction. A stale
        // undo entry is discarded rather than applying against a different draft.
        guard apply?(transaction) == true else { return }
        registerUndo(
            for: transaction,
            undoManager: undoManager,
            actionName: actionName
        )
    }
}

enum MindMapSelectionAfter {
    case preserve
    case set(Int?)
}

/// Visual-only preference: node hierarchy/links still come from Markdown.
enum MindMapVisualStyle: String, CaseIterable, Identifiable, Equatable, Sendable {
    case classic, colorful, minimal
    static let defaultsKey = "PKSNotesMindMapStyle"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .classic: "Classic"
        case .colorful: "Colorful"
        case .minimal: "Minimal"
        }
    }
    var symbol: String {
        switch self {
        case .classic: "square.on.square"
        case .colorful: "paintpalette"
        case .minimal: "line.diagonal"
        }
    }
    /// Stable branch accents follow the original Markdown order, even when
    /// a subtree is collapsed; there is no second stored hierarchy.
    static func branchIndices(_ nodes: [MindMapNode]) -> [Int: Int] {
        LeafspanMindMapProjection.branchIndices(nodes)
    }

    var usesBranchColors: Bool { self == .colorful }
    var angularConnectors: Bool { self == .minimal }
    var connectorWidth: CGFloat {
        switch self {
        case .classic: 1.25
        case .colorful: 2.0
        case .minimal: 1.2
        }
    }
    var connectorOpacity: Double {
        switch self {
        case .classic: 0.30
        case .colorful: 0.50
        case .minimal: 0.34
        }
    }
    var cardRadius: CGFloat { self == .minimal ? 6 : (self == .colorful ? 15 : 18) }
    var nodeShadowRadius: CGFloat { self == .colorful ? 2 : 0 }
    var nodeShadowYOffset: CGFloat { self == .colorful ? 1 : 0 }

    func nodeShadowOpacity(depth: Int) -> Double {
        guard self == .colorful else { return 0 }
        return depth == 0 ? 0.018 : 0.008
    }

    var unselectedOutlineWidth: CGFloat {
        self == .classic ? 0.8 : (self == .minimal ? 0.8 : 0.85)
    }

    /// Keep the work surface distinct from the system control fill used by node cards.
    /// The restrained change is intentionally limited to the Classic default style.
    var canvasBackgroundOpacity: Double {
        switch self {
        case .classic: 0.035
        case .colorful: 0.012
        case .minimal: 0.005
        }
    }

    // Reuse the palette across nodes and connectors; large maps must not
    // allocate six SwiftUI Color values on every node render.
    private static let branchPalette: [Color] = [
        Color(red: 0.25, green: 0.49, blue: 0.91),
        Color(red: 0.12, green: 0.65, blue: 0.54),
        Color(red: 0.64, green: 0.41, blue: 0.87),
        Color(red: 0.89, green: 0.53, blue: 0.22),
        Color(red: 0.88, green: 0.39, blue: 0.57),
        Color(red: 0.26, green: 0.64, blue: 0.80)
    ]

    func branchColor(_ index: Int) -> Color {
        guard usesBranchColors else { return .accentColor }
        let count = Self.branchPalette.count
        let normalized = ((index % count) + count) % count
        return Self.branchPalette[normalized]
    }

    func fill(depth: Int, branch: Int, scheme: ColorScheme) -> Color {
        switch self {
        case .classic:
            return depth == 0
                ? .accentColor.opacity(scheme == .dark ? 0.16 : 0.10)
                : Color(nsColor: .controlBackgroundColor)
        case .colorful:
            return branchColor(branch).opacity(depth == 0
                ? (scheme == .dark ? 0.28 : 0.19)
                : (scheme == .dark ? 0.23 : 0.13))
        case .minimal:
            return depth == 0
                ? Color.primary.opacity(scheme == .dark ? 0.11 : 0.065)
                : (scheme == .dark ? Color(red: 0.14, green: 0.14, blue: 0.15) : .white)
        }
    }

    func outlineOpacity(depth: Int) -> Double {
        switch self {
        case .classic: 0.10
        case .colorful: depth == 0 ? 0.68 : 0.44
        case .minimal: depth == 0 ? 0.14 : 0.09
        }
    }

    func outline(depth: Int, branch: Int) -> Color {
        switch self {
        case .classic, .minimal: Color.primary.opacity(outlineOpacity(depth: depth))
        case .colorful: branchColor(branch).opacity(outlineOpacity(depth: depth))
        }
    }

    var fontDesign: Font.Design {
        switch self {
        case .classic: .default
        case .colorful: .rounded
        case .minimal: .serif
        }
    }

    /// Use the same system font design for AppKit text measurement as SwiftUI
    /// uses when drawing the node title. Otherwise rounded/serif presets can
    /// wrap differently from the geometry that positioned neighboring cards.
    func measurementFont(ofSize size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let design: NSFontDescriptor.SystemDesign
        switch self {
        case .classic: return base
        case .colorful: design = .rounded
        case .minimal: design = .serif
        }
        guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
        return NSFont(descriptor: descriptor, size: size) ?? base
    }
}

/// Node emphasis uses standard Markdown markup, not additional style metadata.
/// The canvas formats titles for display while inline editing still shows source.
enum MindMapTitleEmphasis {
    static func toggle(_ title: String, marker: String) -> String {
        guard marker == "**" || marker == "*", !title.isEmpty else { return title }
        // Task markers must remain at the beginning of the list item. Styling
        // wraps only its label, or the checkbox ceases to be valid Markdown.
        if let task = MindMapTaskNode.parse(title) {
            guard !task.title.isEmpty else { return title }
            return String(title.prefix(3)) + " " + togglePlainTitle(task.title, marker: marker)
        }
        return togglePlainTitle(title, marker: marker)
    }

    private static func togglePlainTitle(_ title: String, marker: String) -> String {
        // Applying italic to an already bold title adds italic; a single
        // asterisk must not strip half of the existing double-asterisk pair.
        if marker == "*", title.hasPrefix("**"), title.hasSuffix("**"),
           !title.hasPrefix("***"), !title.hasSuffix("***") {
            return marker + title + marker
        }
        if isSingleOuterSpan(title, marker: marker) {
            return String(title.dropFirst(marker.count).dropLast(marker.count))
        }
        return marker + title + marker
    }

    private static func isSingleOuterSpan(_ title: String, marker: String) -> Bool {
        guard title.hasPrefix(marker), title.hasSuffix(marker),
              title.count > marker.count * 2 else { return false }
        let inner = title.dropFirst(marker.count).dropLast(marker.count)
        if marker == "**" {
            return !inner.contains("**")
        }
        // "***text***" carries bold "**" directly inside the italic "*" pair.
        if title.hasPrefix("***"), title.hasSuffix("***"), title.count > 6 {
            let core = title.dropFirst(3).dropLast(3)
            return !core.contains("*")
        }
        return !inner.contains("*")
    }

    static func display(_ title: String) -> AttributedString {
        guard title.contains("*") || title.contains("_") ||
              title.contains("~") || title.utf8.contains(96) ||
              title.contains("\\") || title.contains("&") else {
            return AttributedString(title)
        }
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        return (try? AttributedString(markdown: title, options: options))
            ?? AttributedString(title)
    }
}

enum MindMapExportBudget {
    static let pngScale: CGFloat = 2
    static let minimumPNGScale: CGFloat = 0.75
    static let maxRasterPixels: CGFloat = 20_000_000

    /// Keep normal exports at 2×, but automatically reduce scale for large maps
    /// instead of failing after the user has already opened the export flow.
    static func recommendedPNGScale(size: CGSize) -> CGFloat? {
        guard size.width > 0, size.height > 0,
              size.width.isFinite, size.height.isFinite else {
            return nil
        }
        let area = size.width * size.height
        guard area.isFinite, area > 0 else { return nil }
        let budgetScale = sqrt(maxRasterPixels / area)
        var scale = min(pngScale, budgetScale)
        guard scale.isFinite else { return nil }
        while scale >= minimumPNGScale, !allowsPNG(size: size, scale: scale) {
            scale = scale.nextDown
        }
        guard scale.isFinite, scale >= minimumPNGScale else { return nil }
        return scale
    }

    static func allowsPNG(size: CGSize, scale: CGFloat = pngScale) -> Bool {
        guard size.width > 0, size.height > 0, scale > 0,
              size.width.isFinite, size.height.isFinite, scale.isFinite else {
            return false
        }
        let area = size.width * size.height
        guard area.isFinite, area > 0 else { return false }
        let pixels = area * scale * scale
        return pixels.isFinite && pixels <= maxRasterPixels
    }
}

struct MindMapBranchDeleteCandidate: Equatable {
    let nodeID: Int
    let source: String
    let revision: UInt64

    func matches(source: String, revision: UInt64, nodeExists: Bool) -> Bool {
        self.source == source && self.revision == revision && nodeExists
    }
}

struct MindMapNodeDragPayload: Codable, Transferable, Equatable, Sendable {
    let canvasSessionID: UUID
    let revision: UInt64
    let nodeID: Int

    func resolve(
        in ids: Set<Int>,
        target: Int,
        canvasSessionID: UUID,
        revision: UInt64
    ) -> Int? {
        guard self.canvasSessionID == canvasSessionID,
              self.revision == revision,
              ids.contains(nodeID),
              ids.contains(target) else { return nil }
        return nodeID
    }
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

struct MindMapNodeDropTargetModifier: ViewModifier {
    let exporting: Bool
    let dragPayload: MindMapNodeDragPayload
    let accent: Color
    let cornerRadius: CGFloat
    let onNodeDrop: ([MindMapNodeDragPayload], CGPoint) -> Bool
    let onExternalDrop: ([NSItemProvider]) -> Bool

    @State private var nodeDragTargeted = false
    @State private var externalDropTargeted = false

    private var highlighted: Bool {
        nodeDragTargeted || externalDropTargeted
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if exporting {
            // Export is a static rendering surface. Attaching drag/drop
            // providers to an off-screen ImageRenderer/NSHostingView causes
            // AppKit interaction affordances to leak into the exported pixels.
            content
        } else {
            content
                .draggable(dragPayload)
                .overlay {
                    if highlighted {
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(
                                accent,
                                style: StrokeStyle(lineWidth: 2.2, dash: [5, 3])
                            )
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .dropDestination(for: MindMapNodeDragPayload.self) { items, location in
                    defer { nodeDragTargeted = false }
                    return onNodeDrop(items, location)
                } isTargeted: { targeted in
                    nodeDragTargeted = targeted
                }
                .onDrop(
                    of: [
                        UTType(exportedAs: PDFCitationPasteboard.type.rawValue, conformingTo: .plainText),
                        .url,
                        .fileURL
                    ],
                    isTargeted: $externalDropTargeted
                ) { providers in
                    defer { externalDropTargeted = false }
                    return onExternalDrop(providers)
                }
        }
    }
}

enum MindMapSelectionAccessibility {
    static func selectionTraits(isSelected: Bool) -> AccessibilityTraits {
        isSelected ? .isSelected : []
    }

    static func removedSelectionTraits(isSelected: Bool) -> AccessibilityTraits {
        isSelected ? [] : .isSelected
    }
}

enum MindMapDisclosureAccessibility {
    static func accessibilityValue(isExpanded: Bool, language: AppLanguage) -> String {
        language.text(isExpanded ? "Expanded" : "Collapsed")
    }
}

enum MindMapNodeAccessibility {
    static func accessibilityValue(
        level: Int,
        isSelected: Bool,
        language: AppLanguage
    ) -> String {
        let levelDescription = "\(language.text("Level")) \(max(1, level))"
        guard isSelected else { return levelDescription }
        return "\(language.text("Selected")) · \(levelDescription)"
    }
}

enum MindMapTaskAccessibility {
    static func accessibilityValue(isCompleted: Bool, language: AppLanguage) -> String {
        language.text(isCompleted ? "Completed" : "Not completed")
    }
}

enum MindMapInitialSelectionResolver {
    /// A mounted but hidden Markdown editor can retain its old end-of-document
    /// caret while the user is in Read mode. Only visible editing surfaces own
    /// a meaningful caret for initial map selection.
    static func shouldCaptureEditorCaret(from mode: ReadingMode) -> Bool {
        mode != .read
    }

    static func resolve(
        preferredUTF16Offset: Int?,
        existingNodeID: Int?,
        lineStartOffsets: [Int],
        nodes: [MindMapNode]
    ) -> Int? {
        if let preferredUTF16Offset,
           let resolved = MindMapOutline.nodeID(
            atUTF16Offset: preferredUTF16Offset,
            lineStartOffsets: lineStartOffsets,
            nodes: nodes
           ) {
            return resolved
        }
        if let existingNodeID,
           nodes.contains(where: { $0.id == existingNodeID }) {
            return existingNodeID
        }
        return nodes.first?.id
    }
}

enum MindMapDocumentProjectionState {
    static func hasChanged(from previous: URL?, to current: URL?) -> Bool {
        guard let previous, let current else { return previous != current }
        return previous.standardizedFileURL != current.standardizedFileURL
    }

    static func rebasedCollapsedNodeIDs(
        _ collapsed: Set<Int>,
        from previousDocument: URL?,
        to currentDocument: URL?,
        lineIndexMap: [Int: Int]
    ) -> Set<Int> {
        guard !hasChanged(from: previousDocument, to: currentDocument) else { return [] }
        return Set(collapsed.compactMap { lineIndexMap[$0] })
    }
}

/// A local Markdown write whose resulting node ID is known exactly (rename,
/// emphasis/task toggle, move, inline create). Title-diff rebasing cannot tell
/// duplicated titles apart, so the projection of exactly this source keeps the
/// known ID instead of the heuristic result.
struct MindMapExpectedRebase: Equatable {
    /// The exact Markdown produced by the local edit.
    let source: String
    /// The ID the edit left in selection/editing state before projection.
    let pendingNodeID: Int
    /// The node's ID (line index) in source.
    let nodeID: Int

    static func resolve(
        _ id: Int?,
        expected: MindMapExpectedRebase?,
        projectedSource: String,
        projectedNodeIDs: Set<Int>,
        fallback: Int?
    ) -> Int? {
        guard let id, let expected,
              id == expected.pendingNodeID,
              projectedSource == expected.source,
              projectedNodeIDs.contains(expected.nodeID) else { return fallback }
        return expected.nodeID
    }
}

/// One queued Tab/Return create command.
struct MindMapPendingNodeCreation: Equatable {
    let command: MindMapKeyboard.Command
    /// Only a command issued with nothing selected may target the root.
    let allowsRootFallback: Bool
}

enum MindMapNodeCreationAnchor {
    /// Interactive commands keep the root fallback when nothing is selected.
    /// Replayed queued commands were issued against a specific node; when it
    /// no longer resolves they are dropped instead of moving to the root.
    static func resolve(
        selectedID: Int?,
        nodeIDs: Set<Int>,
        rootID: Int?,
        allowsRootFallback: Bool
    ) -> Int? {
        guard allowsRootFallback else {
            guard let selectedID, nodeIDs.contains(selectedID) else { return nil }
            return selectedID
        }
        return selectedID ?? rootID
    }
}

enum MindMapEditingReveal {
    /// Collapsed branches that must open so the inline editor's card exists.
    static func collapsedIDsToExpand(
        revealing nodeID: Int,
        includingNode: Bool,
        in nodes: [MindMapNode],
        collapsed: Set<Int>
    ) -> Set<Int> {
        guard !collapsed.isEmpty else { return [] }
        var result = Set<Int>()
        if includingNode, collapsed.contains(nodeID) { result.insert(nodeID) }
        let parents = LeafspanMindMapProjection.parentByID(in: nodes)
        var visited = Set<Int>()
        var current = parents[nodeID]
        while let ancestor = current, visited.insert(ancestor).inserted {
            if collapsed.contains(ancestor) { result.insert(ancestor) }
            current = parents[ancestor]
        }
        return result
    }
}

/// Resolves selection against the correct source revision. Undo/redo transactions
/// already carry IDs from their destination Markdown; treating those IDs as old
/// projection IDs can select a different node when an insertion reuses a line index.
enum MindMapSelectionProjectionState {
    static func resolve(
        selectedID: Int?,
        oldNodeIDs: Set<Int>,
        newNodeIDs: Set<Int>,
        lineIndexMap: [Int: Int],
        selectionTargetsNewSource: Bool
    ) -> Int? {
        guard let selectedID else { return nil }
        if selectionTargetsNewSource {
            return newNodeIDs.contains(selectedID) ? selectedID : nil
        }
        if oldNodeIDs.contains(selectedID) {
            return lineIndexMap[selectedID]
        }
        return newNodeIDs.contains(selectedID) ? selectedID : nil
    }
}

/// An editable Markdown-backed mind-map canvas. Markdown remains the only document authority.

struct MindMapLayoutCacheKey: Hashable, Sendable {
    let nodesDigest: UInt64
    let nodeCount: Int
    let collapsedDigest: UInt64
    let collapsedCount: Int
    let density: MindMapLayoutDensity
    let style: MindMapVisualStyle

    init(
        nodes: [MindMapNode],
        collapsed: Set<Int>,
        density: MindMapLayoutDensity,
        style: MindMapVisualStyle
    ) {
        var nHash: UInt64 = 14695981039346656037
        for node in nodes {
            nHash ^= UInt64(bitPattern: Int64(node.id))
            nHash &*= 1099511628211
            nHash ^= UInt64(bitPattern: Int64(node.depth))
            nHash &*= 1099511628211
            nHash ^= UInt64(bitPattern: Int64(node.title.utf8.count))
            nHash &*= 1099511628211
            for byte in node.title.utf8 {
                nHash ^= UInt64(byte)
                nHash &*= 1099511628211
            }
        }
        var cHash: UInt64 = 14695981039346656037
        for id in collapsed.sorted() {
            cHash ^= UInt64(bitPattern: Int64(id))
            cHash &*= 1099511628211
        }
        self.nodesDigest = nHash
        self.nodeCount = nodes.count
        self.collapsedDigest = cHash
        self.collapsedCount = collapsed.count
        self.density = density
        self.style = style
    }
}

struct MindMapLayoutCacheEntry: Sendable {
    let visible: [MindMapNode]
    let layout: MindMapLayoutSnapshot
}

final class SharedMindMapLayoutCache: @unchecked Sendable {
    static let shared = SharedMindMapLayoutCache()
    private let lru = LeafspanCostLRU<MindMapLayoutCacheKey, MindMapLayoutCacheEntry>(
        maxCostBytes: 12 * 1024 * 1024,
        maxCount: 24
    )

    private init() {
        LeafspanResourceGovernor.shared.registerCache(id: "macos_mindmap_layout") { [weak self] scale in
            self?.lru.trim(toFraction: scale)
        }
    }

    func value(for key: MindMapLayoutCacheKey) -> MindMapLayoutCacheEntry? {
        lru.value(forKey: key)
    }

    func store(_ entry: MindMapLayoutCacheEntry, for key: MindMapLayoutCacheKey) {
        let cost = max(512, entry.visible.count * 384)
        lru.insert(entry, forKey: key, costBytes: cost)
    }
}
