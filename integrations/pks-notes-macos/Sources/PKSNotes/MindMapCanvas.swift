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
        case fit, zoomIn, zoomOut, clearSelection
    }

    static func command(for key: KeyEquivalent, modifiers: EventModifiers) -> Command? {
        if modifiers.contains(.option) {
            guard !modifiers.contains(.control),
                  !modifiers.contains(.command),
                  !modifiers.contains(.shift) else { return nil }
            switch key {
            case .upArrow: return .moveUp
            case .downArrow: return .moveDown
            case .leftArrow: return .promote
            case .rightArrow: return .demote
            default: return nil
            }
        }
        guard !modifiers.contains(.control) else { return nil }
        if modifiers.contains(.command) {
            // Cmd+B / Cmd+I / Cmd+Return are owned by the app menu so they
            // work without relying on canvas first-responder focus. The menu
            // routes them back here only while a Mind Map is actually mounted.
            if key == .delete, !modifiers.contains(.shift) { return .deleteBranch }
            if key == "0", !modifiers.contains(.shift) { return .fit }
            if key == "-", !modifiers.contains(.shift) { return .zoomOut }
            if key == "=" || key == "+" { return .zoomIn }
            return nil
        }
        // macOS consumes Shift+Tab as backward focus traversal before a
        // SwiftUI canvas onKeyPress, so do not advertise an unreachable shortcut.
        if key == .tab, !modifiers.contains(.shift) { return .addChild }
        guard !modifiers.contains(.shift) else { return nil }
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

private enum MindMapSelectionAfter {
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
        return Self.branchPalette[index % Self.branchPalette.count]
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
            return String(title.prefix(3)) + " " + toggle(task.title, marker: marker)
        }
        // Applying italic to an already bold title adds italic; a single
        // asterisk must not strip half of the existing double-asterisk pair.
        if marker == "*", title.hasPrefix("**"), title.hasSuffix("**"),
           !title.hasPrefix("***"), !title.hasSuffix("***") {
            return marker + title + marker
        }
        if title.hasPrefix(marker), title.hasSuffix(marker),
           title.count > marker.count * 2 {
            return String(title.dropFirst(marker.count).dropLast(marker.count))
        }
        return marker + title + marker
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
        let scale = min(pngScale, budgetScale)
        guard scale.isFinite, scale >= minimumPNGScale else { return nil }
        return scale
    }

    static func allowsPNG(size: CGSize, scale: CGFloat = pngScale) -> Bool {
        guard size.width > 0, size.height > 0, scale > 0,
              size.width.isFinite, size.height.isFinite, scale.isFinite else {
            return false
        }
        return size.width * size.height * scale * scale <= maxRasterPixels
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

private struct MindMapNodeDropTargetModifier: ViewModifier {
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
struct MindMapCanvas: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(MindMapVisualStyle.defaultsKey) private var mapStyleID = MindMapVisualStyle.classic.rawValue
    @AppStorage(MindMapLayoutDensity.defaultsKey) private var layoutDensityID = MindMapLayoutDensity.standard.rawValue
    @Binding var source: String
    @Binding var selectedID: Int?
    @Binding var initialSelectionUTF16Offset: Int?
    let revision: UInt64
    let presentationIdentity: String
    let documentURL: URL?
    let canvasBackground: Color
    let presentationStore: MindMapPresentationStore
    let semanticSnapshotProvider: (String, UInt64) async -> MarkdownSemanticSnapshot?
    let validateSource: (UInt64, String) -> Bool
    let isDocumentCurrent: () -> Bool
    let hidesNodeDetails: Bool
    let sourcePaneVisible: Bool
    let allowsSourcePaneToggle: Bool
    let showsToolbarPath: Bool
    let toggleSourcePane: () -> Void
    let onToggleNodeDetails: (() -> Void)?
    let pathBreadcrumb: String?
    let pathFullPath: String?
    let activeMarkdownTextView: () -> NSTextView?
    let openLink: (String) -> Void
    let linkForDroppedFile: (URL) -> String?
    let connectNote: (Int) -> Void
    let connectSection: (Int) -> Void
    let createLinkedNote: (Int) -> Void
    let revealSource: (Int) -> Void
    let mindMapUndoTarget: MindMapUndoTarget
    let mindMapUndoManager: UndoManager
    @State private var renameTitle = ""
    @State private var editingNodeID: Int?
    @State private var pendingCreationUndoSource: String?
    @State private var pendingCreationUndoSelectionID: Int?
    @State private var pendingCreationUndoAction: LeafspanMindMapEditAction?
    @State private var editingCreatedNodeID: Int?
    // Exact transient draft guard: never remove a node from another note if
    // navigation replaces the model's draft while an inline edit is pending.
    @State private var createdNodeDraftSnapshot: String?
    @State private var interchangeError: String?
    @State private var showingShortcuts = false
    @State private var copiedToolbarPath = false
    @State private var branchDeleteCandidate: MindMapBranchDeleteCandidate?
    @State private var collapsed: Set<Int> = []
    @State private var zoom: CGFloat = 1.0
    @State private var viewportOffset: CGSize = .zero
    @State private var viewportSize: CGSize = .zero
    @State private var gestureBaseOffset: CGSize?
    @GestureState private var canvasDrag: CGSize = .zero
    @State private var dragRebaseTranslation: CGSize = .zero
    @State private var wheelPan: CGSize = .zero
    @State private var wheelPanCommitGeneration = 0
    @State private var wheelPanCommitTask: Task<Void, Never>?
    @State private var showingNodeDetails = false
    @State private var didInitializeViewport = false
    @State private var mapContentVersion = 0
    @State private var dragSessionID = UUID()
    @State private var gestureBaseZoom: CGFloat?
    @State private var livePinchScale: CGFloat = 1.0
    @State private var livePinchAnchor: UnitPoint = .center
    @State private var cachedViewportVisibleNodeIDs: Set<Int> = []
    @State private var overviewRenderingActive = false
    @State private var nodes: [MindMapNode] = []
    @State private var lineStartOffsets: [Int] = [0]
    @State private var nodePresentations: [Int: MindMapNodePresentation] = [:]
    @State private var nodeParentIDs: Set<Int> = []
    @State private var visible: [MindMapNode] = []
    @State private var mapLayout = MindMapSpatialLayout.layout([])
    @State private var layoutGeneration = 0
    @State private var isLayoutRebuilding = false
    @State private var projectionReady = false
    @State private var projectedRevision: UInt64?
    @State private var projectedDocumentURL: URL?
    @State private var projectionMutationPending = false
    @State private var selectionTargetsPendingProjection = false
    @State private var pendingNodeCreationCommands: [MindMapPendingNodeCreation] = []
    @State private var expectedRebase: MindMapExpectedRebase?
    // The node whose inline field actually held focus; a focus loss commits
    // only that edit, never one that was started in the same update.
    @State private var focusedTitleEditorNodeID: Int?
    @State private var shouldCommitInlineEditForPendingNodeCreation = false
    @State private var isExportingMap = false
    @State private var exportStatusMessage: String?
    @State private var exportTask: Task<Void, Never>?
    @State private var exportStatusDismissTask: Task<Void, Never>?
    @State private var restoredPresentationIdentity: String?
    @State private var restoredPresentationRevision: UInt64?
    @State private var restoredViewport = false
    @State private var suppressNextCollapsedReveal = false
    @State private var canMoveUp = false
    @State private var canMoveDown = false
    @State private var canPromote = false
    @State private var canDemote = false
    @State private var canDeleteLeaf = false
    @FocusState private var canvasFocused: Bool
    @FocusState private var titleEditorFocused: Bool

    private var mapStyle: MindMapVisualStyle {
        MindMapVisualStyle(rawValue: mapStyleID) ?? .classic
    }

    private var branchDeleteCandidateIsCurrent: Bool {
        guard let candidate = branchDeleteCandidate,
              projectionIsCurrent,
              candidate.matches(
                  source: source,
                  revision: revision,
                  nodeExists: nodes.contains(where: { $0.id == candidate.nodeID })
              ) else { return false }
        return validateSource(candidate.revision, candidate.source)
    }

    private var layoutDensity: MindMapLayoutDensity {
        MindMapLayoutDensity(rawValue: layoutDensityID) ?? .standard
    }

    private var projectionBelongsToSelectedDocument: Bool {
        !MindMapDocumentProjectionState.hasChanged(
            from: projectedDocumentURL,
            to: documentURL
        )
    }

    private var projectionIsCurrent: Bool {
        projectionReady
            && !projectionMutationPending
            && projectedRevision == revision
            && projectionBelongsToSelectedDocument
    }

    /// The canvas owns a dedicated manager, separate from the native Markdown
    /// editor manager, so editor baseline resets cannot erase map history.
    private var activeUndoManager: UndoManager? {
        mindMapUndoManager
    }

    private var focusedMindMapUndoTarget: MindMapUndoTarget? {
        // Scene-level commands remain routed to the map while the Edit menu is
        // open, but only while the canvas owns keyboard focus. Inline titles and
        // the sibling Markdown editor keep their native text undo stack.
        guard canvasFocused, editingNodeID == nil else { return nil }
        return mindMapUndoTarget
    }

    private func replaceSource(
        with updated: String,
        action: LeafspanMindMapEditAction = .edit,
        selectionAfter: MindMapSelectionAfter = .preserve,
        registerUndo: Bool = true,
        expecting expectation: MindMapExpectedRebase? = nil
    ) {
        guard updated != source else { return }

        let beforeSource = source
        let beforeSelectionID = selectedID
        let projected = MindMapOutline.nodes(in: updated)
        let projectedIDs = Set(projected.map(\.id))
        let afterSelectionID: Int?
        switch selectionAfter {
        case .preserve:
            if let beforeSelectionID {
                let mapping = MindMapOutline.lineIndexMap(from: nodes, to: projected)
                afterSelectionID = mapping[beforeSelectionID]
                    ?? (projectedIDs.contains(beforeSelectionID) ? beforeSelectionID : projected.first?.id)
            } else {
                afterSelectionID = projected.first?.id
            }
        case .set(let requestedID):
            if let requestedID, projectedIDs.contains(requestedID) {
                afterSelectionID = requestedID
            } else {
                afterSelectionID = requestedID == nil ? nil : projected.first?.id
            }
        }

        if registerUndo {
            registerMindMapUndo(
                beforeSource: beforeSource,
                afterSource: updated,
                beforeSelectionID: beforeSelectionID,
                afterSelectionID: afterSelectionID,
                action: action
            )
        }
        selectionTargetsPendingProjection = false
        projectionMutationPending = true
        // Any other write supersedes an earlier exact expectation.
        expectedRebase = expectation
        source = updated
    }

    private func configureMindMapUndoTarget() {
        mindMapUndoTarget.observeUndoManager(mindMapUndoManager)
        let sourceBinding = $source
        let selectionBinding = $selectedID
        let mutationPendingBinding = $projectionMutationPending
        let selectionTargetsPendingProjectionBinding = $selectionTargetsPendingProjection
        let isDocumentCurrent = self.isDocumentCurrent
        mindMapUndoTarget.apply = { transaction in
            guard isDocumentCurrent(),
                  sourceBinding.wrappedValue == transaction.beforeSource else { return false }
            mutationPendingBinding.wrappedValue = true
            selectionTargetsPendingProjectionBinding.wrappedValue = true
            sourceBinding.wrappedValue = transaction.afterSource
            selectionBinding.wrappedValue = transaction.afterSelectionID
            return true
        }
    }

    private func registerMindMapUndo(
        beforeSource: String,
        afterSource: String,
        beforeSelectionID: Int?,
        afterSelectionID: Int?,
        action: LeafspanMindMapEditAction
    ) {
        guard let transaction = LeafspanMindMapEditTransaction(
            beforeSource: beforeSource,
            afterSource: afterSource,
            beforeSelectionID: beforeSelectionID,
            afterSelectionID: afterSelectionID,
            action: action
        ) else { return }
        mindMapUndoTarget.registerUndo(
            for: transaction,
            undoManager: activeUndoManager,
            actionName: mindMapUndoActionName(action)
        )
    }

    private func mindMapUndoActionName(_ action: LeafspanMindMapEditAction) -> String {
        switch action {
        case .createMap:
            return language.text("Create Mind Map")
        case .addChild, .addSibling:
            return language.text("Add Mind Map Node")
        case .rename:
            return language.text("Rename Mind Map Node")
        case .move:
            return language.text("Move Mind Map Node")
        case .promote, .demote:
            return language.text("Change Mind Map Level")
        case .deleteNode:
            return language.text("Delete Mind Map Node")
        case .deleteBranch:
            return language.text("Delete Mind Map Branch")
        case .edit:
            return language.text("Edit Mind Map")
        }
    }

    /// The expensive node and connector tree does not change when the user pans
    /// or magnifies the viewport. Keep it out of those per-frame view updates.
    private struct ProjectionTaskKey: Hashable {
        let documentURL: URL?
        let revision: UInt64
    }

    private struct MapContentKey: Equatable {
        let revision: UInt64
        let layoutVersion: Int
        let selectedID: Int?
        let editingNodeID: Int?
        let renameTitle: String
        let styleID: String
        let densityID: String
        let scheme: ColorScheme
        let language: AppLanguage
        let projectionIsCurrent: Bool
        let visibleNodeIDs: Set<Int>
    }

    private struct MapNodeCardsSnapshot: View, Equatable {
        let owner: MindMapCanvas
        let layout: MindMapLayoutSnapshot
        let key: MapContentKey

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }

        var body: some View {
            owner.nodeCards(layout, visibleNodeIDs: key.visibleNodeIDs)
        }
    }

    /// Connector geometry is stable while the canvas is translated. Reuse the
    /// rendered Canvas until the visible edge set or map geometry actually changes.
    private struct MapConnectorSnapshot: View, Equatable {
        let size: CGSize
        let connectors: [MindMapConnector]
        let style: MindMapVisualStyle
        let layoutVersion: Int

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.size == rhs.size
                && lhs.connectors == rhs.connectors
                && lhs.style == rhs.style
                && lhs.layoutVersion == rhs.layoutVersion
        }

        var body: some View {
            Canvas { context, _ in
                for connector in connectors {
                    var path = Path()
                    path.move(to: connector.start)
                    if connector.angular {
                        path.addLine(to: connector.control1)
                        path.addLine(to: connector.control2)
                        path.addLine(to: connector.end)
                    } else {
                        path.addCurve(
                            to: connector.end,
                            control1: connector.control1,
                            control2: connector.control2
                        )
                    }
                    let color = style.usesBranchColors
                        ? style.branchColor(connector.branch).opacity(style.connectorOpacity)
                        : Color.secondary.opacity(style.connectorOpacity)
                    context.stroke(
                        path,
                        with: .color(color),
                        style: StrokeStyle(
                            lineWidth: connector.lineWidth,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                }
            }
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Screen-space connector paths are expensive on dense maps. Build one
    /// overscanned surface from the committed viewport, then translate that
    /// already-rendered surface during a live pan instead of rebuilding paths
    /// for every pointer/trackpad delta.
    private struct BufferedConnectorViewportSurface: View, Equatable {
        let layout: MindMapLayoutSnapshot
        let size: CGSize
        let style: MindMapVisualStyle
        let viewportOffset: CGSize
        let zoom: CGFloat
        let layoutVersion: Int

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.size == rhs.size
                && lhs.style == rhs.style
                && lhs.viewportOffset == rhs.viewportOffset
                && lhs.zoom == rhs.zoom
                && lhs.layoutVersion == rhs.layoutVersion
        }

        var body: some View {
            let viewport = MindMapViewportGeometry.visibleRect(
                mapSize: layout.size,
                viewport: size,
                offset: viewportOffset,
                zoom: zoom,
                overscan: 0
            )
            MindMapViewportConnectorSnapshot(
                size: size,
                connectors: layout.visibleConnectors(in: viewport),
                style: style,
                mapSize: layout.size,
                viewportOffset: viewportOffset,
                zoom: zoom,
                layoutVersion: layoutVersion
            )
            .equatable()
        }
    }

    private struct BufferedOverviewNodeViewportSurface: View, Equatable {
        let layout: MindMapLayoutSnapshot
        let size: CGSize
        let pinnedNodeIDs: Set<Int>
        let style: MindMapVisualStyle
        let colorScheme: ColorScheme
        let viewportOffset: CGSize
        let zoom: CGFloat
        let selectedID: Int?
        let accessibilityLabel: String
        let accessibilityValue: String
        let accessibilityHint: String
        let onActivate: () -> Void
        let layoutVersion: Int

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.size == rhs.size
                && lhs.pinnedNodeIDs == rhs.pinnedNodeIDs
                && lhs.style == rhs.style
                && lhs.colorScheme == rhs.colorScheme
                && lhs.viewportOffset == rhs.viewportOffset
                && lhs.zoom == rhs.zoom
                && lhs.selectedID == rhs.selectedID
                && lhs.accessibilityLabel == rhs.accessibilityLabel
                && lhs.accessibilityValue == rhs.accessibilityValue
                && lhs.accessibilityHint == rhs.accessibilityHint
                && lhs.layoutVersion == rhs.layoutVersion
        }

        var body: some View {
            let viewport = MindMapViewportGeometry.visibleRect(
                mapSize: layout.size,
                viewport: size,
                offset: viewportOffset,
                zoom: zoom,
                overscan: 0
            )
            let visibleIDs = layout.visiblePlacementIDs(
                in: viewport,
                pinnedIDs: pinnedNodeIDs
            )
            MindMapViewportNodeSnapshot(
                size: size,
                placements: layout.visiblePlacements(for: visibleIDs),
                branchByID: layout.branchByID,
                style: style,
                colorScheme: colorScheme,
                mapSize: layout.size,
                viewportOffset: viewportOffset,
                zoom: zoom,
                selectedID: selectedID,
                totalNodeCount: layout.placements.count,
                accessibilityLabel: accessibilityLabel,
                accessibilityValue: accessibilityValue,
                accessibilityHint: accessibilityHint,
                onActivate: onActivate,
                layoutVersion: layoutVersion
            )
            .equatable()
        }
    }

    private static let livePanRenderMargin: CGFloat = 560
    private static let livePanRebaseThreshold: CGFloat = 420
    private static let maximumPendingNodeCreationCommands = 32
    private static let overviewExitZoomMargin: CGFloat = 0.04

    private var transientPan: CGSize {
        CGSize(
            width: canvasDrag.width - dragRebaseTranslation.width + wheelPan.width,
            height: canvasDrag.height - dragRebaseTranslation.height + wheelPan.height
        )
    }

    /// Resolve pinch gestures into the same committed map transform used by
    /// node hit-testing, viewport culling and connector rendering. Keeping the
    /// transform in one coordinate space prevents nodes and edges from lagging
    /// behind the live gesture until MagnifyGesture ends.
    private var liveViewportZoom: CGFloat {
        guard let baseZoom = gestureBaseZoom else { return zoom }
        return clampedZoom(baseZoom * livePinchScale)
    }

    private var livePinchOffset: CGSize {
        guard let baseZoom = gestureBaseZoom else { return viewportOffset }
        return MindMapViewportGeometry.offsetPreservingAnchor(
            gestureBaseOffset ?? viewportOffset,
            from: max(0.0001, baseZoom),
            to: liveViewportZoom,
            anchor: CGPoint(
                x: livePinchAnchor.x * viewportSize.width,
                y: livePinchAnchor.y * viewportSize.height
            ),
            viewport: viewportSize
        )
    }

    private var livePinchTranslationScale: CGFloat {
        guard let baseZoom = gestureBaseZoom else { return 1 }
        return liveViewportZoom / max(0.0001, baseZoom)
    }

    /// Convert pan deltas through the active pinch scale before committing
    /// them to the viewport transform. Live rendering, drag rebasing, gesture
    /// completion and wheel-pan commits must all use the same coordinate space.
    private func scaledPanDelta(_ delta: CGSize) -> CGSize {
        let scale = gestureBaseZoom == nil ? 1 : livePinchTranslationScale
        return CGSize(
            width: delta.width * scale,
            height: delta.height * scale
        )
    }

    private var scaledTransientPan: CGSize {
        scaledPanDelta(transientPan)
    }

    private var liveViewportOffset: CGSize {
        CGSize(
            width: livePinchOffset.width + scaledTransientPan.width,
            height: livePinchOffset.height + scaledTransientPan.height
        )
    }

    private struct ViewportCullKey: Equatable {
        let layoutVersion: Int
        let viewportSize: CGSize
        let viewportOffset: CGSize
        let zoom: CGFloat
    }

    private var viewportCullKey: ViewportCullKey {
        let offset = livePinchOffset
        let offsetStep: CGFloat = 24
        let zoomStep: CGFloat = 0.02
        return .init(
            layoutVersion: mapContentVersion,
            viewportSize: viewportSize,
            viewportOffset: CGSize(
                width: (offset.width / offsetStep).rounded() * offsetStep,
                height: (offset.height / offsetStep).rounded() * offsetStep
            ),
            zoom: (liveViewportZoom / zoomStep).rounded() * zoomStep
        )
    }

    private func computeViewportVisibleNodeIDs() -> Set<Int> {
        MindMapViewportGeometry.visibleNodeIDs(
            in: mapLayout,
            viewport: viewportSize,
            offset: livePinchOffset,
            zoom: liveViewportZoom,
            overscan: Self.livePanRenderMargin
        )
    }

    /// Selection should not recenter a node that is already comfortably visible.
    /// This avoids the canvas jumping on every rename/add/layout refresh while
    /// still bringing keyboard navigation and newly-created offscreen nodes into view.
    private func shouldRevealNode(_ placement: MindMapPlacement) -> Bool {
        guard let visibleRect = MindMapViewportGeometry.visibleRect(
            mapSize: mapLayout.size,
            viewport: viewportSize,
            offset: liveViewportOffset,
            zoom: liveViewportZoom,
            overscan: 0
        ) else { return true }
        let screenInset = min(24, min(viewportSize.width, viewportSize.height) * 0.08)
        let mapInset = screenInset / max(0.0001, liveViewportZoom)
        return !visibleRect.insetBy(dx: mapInset, dy: mapInset).contains(placement.center)
    }

    /// Cache node culling by the effective pinch transform. Pan/wheel deltas stay
    /// outside the key and move a 560pt overscanned surface (420pt rebase threshold),
    /// keeping 120Hz pan frames O(1). Pinch keys advance in 24pt/2% steps; overscan
    /// absorbs the in-between motion while newly exposed nodes appear before they
    /// reach the viewport.
    private var viewportVisibleNodeIDs: Set<Int> {
        if !cachedViewportVisibleNodeIDs.isEmpty || mapLayout.placements.isEmpty {
            return cachedViewportVisibleNodeIDs
        }
        return computeViewportVisibleNodeIDs()
    }

    private var pinnedNodeIDs: Set<Int> {
        Set([selectedID, editingNodeID].compactMap { $0 })
    }

    private var usesOverviewNodeRendering: Bool {
        overviewRenderingActive
    }

    /// Keep the detailed-node/overview switch from oscillating when a pinch
    /// hovers around the rendering thresholds. Enter at the existing policy
    /// limits; leave only after zoom and visible-node count have both recovered.
    private func refreshOverviewRenderingPolicy() {
        // The inline title field exists only on an interactive node card.
        guard editingNodeID == nil else {
            overviewRenderingActive = false
            return
        }
        let visibleCount = viewportVisibleNodeIDs.count
        if overviewRenderingActive {
            let exitZoom = MindMapViewportRenderingPolicy.minimumInteractiveNodeZoom
                + Self.overviewExitZoomMargin
            let exitCount = MindMapViewportRenderingPolicy.maximumInteractiveNodeCount - 8
            if liveViewportZoom >= exitZoom && visibleCount <= exitCount {
                overviewRenderingActive = false
            }
        } else if MindMapViewportRenderingPolicy.usesOverviewNodeRendering(
            zoom: liveViewportZoom,
            visibleNodeCount: visibleCount
        ) {
            overviewRenderingActive = true
        }
    }

    private var visibleNodeIDs: Set<Int> {
        MindMapViewportRenderingPolicy.interactiveNodeIDs(
            visibleNodeIDs: viewportVisibleNodeIDs,
            pinnedIDs: pinnedNodeIDs,
            zoom: liveViewportZoom
        )
    }

    private var mapContentKey: MapContentKey {
        .init(
            revision: revision,
            layoutVersion: mapContentVersion,
            selectedID: selectedID,
            editingNodeID: editingNodeID,
            renameTitle: renameTitle,
            styleID: mapStyleID,
            densityID: layoutDensityID,
            scheme: colorScheme,
            language: language,
            projectionIsCurrent: projectionIsCurrent,
            visibleNodeIDs: visibleNodeIDs
        )
    }

    private struct ActionAvailabilityKey: Hashable {
        let revision: UInt64
        let selectedID: Int?
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            GeometryReader { viewport in
                ZStack {
                    Color.primary.opacity(mapStyle.canvasBackgroundOpacity)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 2)
                                .updating($canvasDrag) { value, state, _ in
                                    state = value.translation
                                }
                                .onChanged { value in
                                    if wheelPan != .zero {
                                        commitWheelPan()
                                    }
                                    rebaseLiveDragIfNeeded(value.translation)
                                }
                                .onEnded { value in
                                    let delta = CGSize(
                                        width: value.translation.width - dragRebaseTranslation.width,
                                        height: value.translation.height - dragRebaseTranslation.height
                                    )
                                    let committedDelta = scaledPanDelta(delta)
                                    viewportOffset.width += committedDelta.width
                                    viewportOffset.height += committedDelta.height
                                    if gestureBaseZoom != nil {
                                        gestureBaseOffset?.width += committedDelta.width
                                        gestureBaseOffset?.height += committedDelta.height
                                    }
                                    dragRebaseTranslation = .zero
                                }
                        )
                        .onTapGesture {
                            // Finish an inline edit before clearing the selection;
                            // an invalid title keeps the editor and its anchor.
                            if editingNodeID != nil {
                                finishRename(save: true)
                                guard editingNodeID == nil else { return }
                            }
                            selectedID = nil
                            requestCanvasFocus()
                        }

                    if !projectionReady || !projectionBelongsToSelectedDocument {
                        VStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(language.text("Preparing mind map…"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if nodes.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: "point.3.connected.trianglepath.dotted")
                                .font(.system(size: 36, weight: .ultraLight))
                                .foregroundStyle(.secondary)
                            Text(language.text("Start with a central topic"))
                                .font(.headline)
                            Text(language.text("The mind map is saved in the same Markdown note."))
                                .foregroundStyle(.secondary)
                            Button(language.text("Create Mind Map")) {
                                replaceSource(
                                    with: MindMapOutline.createMap(),
                                    action: .createMap,
                                    selectionAfter: .set(0)
                                )
                                startEditingNode(0, title: "New Mind Map")
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("pks-mind-map-create")
                        }
                    } else {
                        ZStack(alignment: .topLeading) {
                            connectorViewportCanvas(mapLayout, viewport: viewport.size)
                            if usesOverviewNodeRendering {
                                overviewNodeViewportCanvas(mapLayout, viewport: viewport.size)
                                    .contentShape(Rectangle())
                                    .onTapGesture(coordinateSpace: .local) { location in
                                        focusNodeAtOverviewPoint(
                                            location, layout: mapLayout, viewport: viewport.size
                                        )
                                    }
                                    .allowsHitTesting(projectionIsCurrent)
                                    .accessibilityHidden(!projectionIsCurrent)
                            } else {
                                interactiveCanvas(mapLayout)
                                    .allowsHitTesting(projectionIsCurrent)
                                    .accessibilityHidden(!projectionIsCurrent)
                                    .scaleEffect(liveViewportZoom)
                                    .position(
                                        x: viewport.size.width / 2 + liveViewportOffset.width,
                                        y: viewport.size.height / 2 + liveViewportOffset.height
                                    )
                            }
                        }
                        .frame(width: viewport.size.width, height: viewport.size.height)
                    }
                }
                .frame(width: viewport.size.width, height: viewport.size.height)
                .clipped()
                .background {
                    MindMapWheelCapture { delta in
                        handleWheelPan(delta)
                    }
                }
                .accessibilityIdentifier("pks-mind-map-canvas")
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            if gestureBaseZoom == nil {
                                if wheelPan != .zero {
                                    commitWheelPan()
                                }
                                gestureBaseZoom = zoom
                                gestureBaseOffset = viewportOffset
                            }
                            let baseZoom = max(0.0001, gestureBaseZoom ?? zoom)
                            let targetZoom = clampedZoom(baseZoom * value.magnification)
                            livePinchAnchor = value.startAnchor
                            livePinchScale = targetZoom / baseZoom
                        }
                        .onEnded { value in
                            let baseZoom = max(0.0001, gestureBaseZoom ?? zoom)
                            livePinchAnchor = value.startAnchor
                            livePinchScale = clampedZoom(baseZoom * value.magnification) / baseZoom
                            commitLivePinch()
                        }
                )
                .onAppear {
                    viewportSize = viewport.size
                    if projectionReady && !didInitializeViewport {
                        didInitializeViewport = focusOnRoot(viewport: viewport.size)
                    }
                    cachedViewportVisibleNodeIDs = computeViewportVisibleNodeIDs()
                    refreshOverviewRenderingPolicy()
                }
                .onChange(of: viewportCullKey) { _, _ in
                    cachedViewportVisibleNodeIDs = computeViewportVisibleNodeIDs()
                    refreshOverviewRenderingPolicy()
                }
                .onChange(of: viewport.size) { oldSize, size in
                    commitLivePinch()
                    // Refit only while the map is still at its untouched opening overview.
                    // A manual pan, zoom or selection keeps its current content position.
                    let shouldRefocus: Bool
                    if let root = mapLayout.placements.first(where: { $0.parentID == nil }) {
                        shouldRefocus = MindMapViewportGeometry.isAtInitialRootViewport(
                            root: root,
                            visiblePlacements: [root],
                            mapSize: mapLayout.size,
                            viewport: oldSize,
                            zoom: zoom,
                            offset: viewportOffset
                        )
                    } else {
                        shouldRefocus = false
                    }
                    viewportSize = size
                    if shouldRefocus, projectionIsCurrent {
                        _ = focusOnRoot(viewport: size)
                    }
                }
                .onChange(of: projectionReady) { _, ready in
                    if ready && !didInitializeViewport {
                        didInitializeViewport = focusOnRoot(viewport: viewport.size)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .pksMindMapFit)) { notification in
                    if let targetIdentity = notification.object as? String {
                        guard targetIdentity == presentationIdentity else { return }
                    } else {
                        guard canvasFocused, isDocumentCurrent() else { return }
                    }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        _ = fitToContent(viewport: viewport.size)
                    }
                }
                .onChange(of: selectedID) { _, selected in
                    guard let selected,
                          let position = mapLayout.placements.first(where: { $0.id == selected }) else { return }
                    syncMarkdownCaretFromMap(selected)
                    guard shouldRevealNode(position) else { return }
                    commitLivePinch()
                    commitWheelPan()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        viewportOffset = MindMapViewportGeometry.centeredOffset(
                            for: position.center, mapSize: mapLayout.size, zoom: zoom
                        )
                    }
                }
                .onChange(of: mapContentVersion) { _, _ in
                    guard let selected = editingNodeID ?? selectedID,
                          let position = mapLayout.placements.first(where: { $0.id == selected }),
                          shouldRevealNode(position) else { return }
                    commitLivePinch()
                    commitWheelPan()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        viewportOffset = MindMapViewportGeometry.centeredOffset(
                            for: position.center, mapSize: mapLayout.size, zoom: zoom
                        )
                    }
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            exportStatusOverlay
        }
        .confirmationDialog(
            language.text("Delete selected branch?"),
            isPresented: Binding(
                get: { branchDeleteCandidate != nil },
                set: { if !$0 { branchDeleteCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(language.text("Delete Branch"), role: .destructive) {
                if branchDeleteCandidateIsCurrent,
                   let candidate = branchDeleteCandidate,
                   let updated = MindMapOutline.deleteNodeSubtree(
                       in: source, nodeID: candidate.nodeID
                   ) {
                    replaceSource(
                        with: updated,
                        action: .deleteBranch,
                        selectionAfter: .set(nil)
                    )
                    selectedID = nil
                } else if branchDeleteCandidate != nil {
                    interchangeError = language.text(
                        "The note changed before the branch was deleted. Select the branch again."
                    )
                }
                branchDeleteCandidate = nil
                restoreCanvasFocusAfterMenu()
            }
            .disabled(!branchDeleteCandidateIsCurrent)
            Button(language.text("Cancel"), role: .cancel) {
                branchDeleteCandidate = nil
                restoreCanvasFocusAfterMenu()
            }
        } message: {
            Text(language.text("The selected section, its child nodes and attached Markdown content will be removed from this note."))
        }
        .alert(language.text("Mind Map"), isPresented: Binding(
            get: { interchangeError != nil },
            set: { if !$0 { interchangeError = nil } }
        )) {
            Button(language.text("OK"), role: .cancel) { interchangeError = nil }
        } message: {
            Text(interchangeError ?? "")
        }
        .focusable()
        .focusEffectDisabled()
        .focused($canvasFocused)
        // Inline node titles use the native text editor undo stack. Expose the
        // map manager only outside an active rename so Cmd+Z edits the title first.
        .focusedSceneObject(focusedMindMapUndoTarget)
        .onAppear {
            configureMindMapUndoTarget()
            restorePresentationIfNeeded()
        }
        .onDisappear {
            exportTask?.cancel()
            exportStatusDismissTask?.cancel()
            isExportingMap = false
            exportStatusMessage = nil
            discardPendingCreationIfUnchanged()
            pendingNodeCreationCommands.removeAll()
            shouldCommitInlineEditForPendingNodeCreation = false
            gestureBaseZoom = nil
            gestureBaseOffset = nil
            livePinchScale = 1.0
            livePinchAnchor = .center
            persistPresentation()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSTextView.didChangeSelectionNotification
        )) { notification in
            syncSelectedNodeFromMarkdownEditor(notification.object as? NSTextView)
        }
        .task(id: ProjectionTaskKey(
            documentURL: documentURL,
            revision: revision
        )) {
            let identityBeforeRestore = restoredPresentationIdentity
            restorePresentationIfNeeded()
            // True when this task restored a different note's presentation.
            let restoredIdentityForProjection = identityBeforeRestore != restoredPresentationIdentity
            let documentURL = documentURL
            let documentChanged = MindMapDocumentProjectionState.hasChanged(
                from: projectedDocumentURL, to: documentURL
            )
            if documentChanged {
                pendingNodeCreationCommands.removeAll()
                shouldCommitInlineEditForPendingNodeCreation = false
                pendingCreationUndoSource = nil
                pendingCreationUndoSelectionID = nil
                pendingCreationUndoAction = nil
            }
            let input = source
            let sourceRevision = revision
            let previousNodes = documentChanged ? [] : nodes
            let createdSourceSnapshot = documentChanged ? nil : createdNodeDraftSnapshot
            if documentChanged || nodes.isEmpty { projectionReady = false }

            guard let semantic = await semanticSnapshotProvider(
                presentationIdentity,
                sourceRevision
            ) else { return }
            let semanticNodes = semantic.nodes
            let mapper = Task.detached(priority: .userInitiated) {
                () -> (lineIndexMap: [Int: Int], createdNodeLineIndexMap: [Int: Int])? in
                let lineIndexMap = MindMapOutline.lineIndexMap(
                    from: previousNodes,
                    to: semanticNodes
                )
                guard !Task.isCancelled else { return nil }
                let createdNodeLineIndexMap = createdSourceSnapshot.map {
                    MindMapOutline.lineIndexMap(
                        from: MindMapOutline.nodes(in: $0),
                        to: semanticNodes
                    )
                } ?? [:]
                guard !Task.isCancelled else { return nil }
                return (lineIndexMap, createdNodeLineIndexMap)
            }
            let maps = await withTaskCancellationHandler {
                await mapper.value
            } onCancel: {
                mapper.cancel()
            }
            let projection = maps.map {
                (
                    nodes: semantic.nodes,
                    lineStartOffsets: semantic.lineStartOffsets,
                    presentations: semantic.nodePresentations,
                    parentIDs: semantic.parentNodeIDs,
                    lineIndexMap: $0.lineIndexMap,
                    createdNodeLineIndexMap: $0.createdNodeLineIndexMap
                )
            }
            guard let projection, !Task.isCancelled,
                  revision == sourceRevision,
                  self.documentURL == documentURL,
                  validateSource(sourceRevision, input) else { return }

            let oldNodeIDs = Set(previousNodes.map(\.id))
            let newNodeIDs = Set(projection.nodes.map(\.id))
            let isInitialProjection = projectedRevision == nil || documentChanged
            func rebaseNodeID(_ id: Int?) -> Int? {
                guard !documentChanged, let id else { return nil }
                if oldNodeIDs.contains(id) { return projection.lineIndexMap[id] }
                return newNodeIDs.contains(id) ? id : nil
            }

            // A snapshot restored for a newly selected note applies as-is; it
            // must not be rebased (and emptied) against the previous note.
            let restoringCollapsedSnapshot = (
                projectedRevision == nil || (documentChanged && restoredIdentityForProjection)
            ) && restoredPresentationRevision == sourceRevision
            let rebasedCollapsed = restoringCollapsedSnapshot
                ? collapsed
                : MindMapDocumentProjectionState.rebasedCollapsedNodeIDs(
                    collapsed,
                    from: projectedDocumentURL,
                    to: documentURL,
                    lineIndexMap: projection.lineIndexMap
                )
            // A local edit that knows its resulting node ID wins over the
            // title diff, which drops mappings once titles are duplicated.
            let expectation = documentChanged ? nil : expectedRebase
            let rebasedCreatedNodeID = documentChanged
                ? nil : editingCreatedNodeID.flatMap { createdID in
                    MindMapExpectedRebase.resolve(
                        createdID,
                        expected: expectation,
                        projectedSource: input,
                        projectedNodeIDs: newNodeIDs,
                        fallback: projection.createdNodeLineIndexMap[createdID]
                    )
                }
            let isEditingCreatedNode = !documentChanged && editingCreatedNodeID != nil
            let rebasedSelectedID: Int?
            if isInitialProjection {
                rebasedSelectedID = MindMapInitialSelectionResolver.resolve(
                    preferredUTF16Offset: initialSelectionUTF16Offset,
                    existingNodeID: selectedID,
                    lineStartOffsets: projection.lineStartOffsets,
                    nodes: projection.nodes
                )
            } else if isEditingCreatedNode && selectedID == editingCreatedNodeID {
                rebasedSelectedID = rebasedCreatedNodeID
            } else {
                let fallbackSelectionID = MindMapSelectionProjectionState.resolve(
                    selectedID: selectedID,
                    oldNodeIDs: oldNodeIDs,
                    newNodeIDs: newNodeIDs,
                    lineIndexMap: projection.lineIndexMap,
                    selectionTargetsNewSource: selectionTargetsPendingProjection
                )
                rebasedSelectedID = MindMapExpectedRebase.resolve(
                    selectedID,
                    expected: expectation,
                    projectedSource: input,
                    projectedNodeIDs: newNodeIDs,
                    fallback: fallbackSelectionID
                )
            }
            let rebasedEditingNodeID = documentChanged ? nil : MindMapExpectedRebase.resolve(
                editingNodeID,
                expected: expectation,
                projectedSource: input,
                projectedNodeIDs: newNodeIDs,
                fallback: isEditingCreatedNode && editingNodeID == editingCreatedNodeID
                    ? rebasedCreatedNodeID : rebaseNodeID(editingNodeID)
            )
            let currentDeleteCandidate = documentChanged ? nil : branchDeleteCandidate.flatMap { candidate in
                candidate.matches(
                    source: input,
                    revision: sourceRevision,
                    nodeExists: projection.nodes.contains(where: { $0.id == candidate.nodeID })
                ) ? candidate : nil
            }
            let collapsedChanged = rebasedCollapsed != collapsed

            nodes = projection.nodes
            lineStartOffsets = projection.lineStartOffsets
            nodePresentations = projection.presentations
            nodeParentIDs = projection.parentIDs
            projectedRevision = sourceRevision
            projectedDocumentURL = documentURL
            selectedID = rebasedSelectedID
            selectionTargetsPendingProjection = false
            if initialSelectionUTF16Offset != nil {
                initialSelectionUTF16Offset = nil
            }
            editingNodeID = rebasedEditingNodeID
            editingCreatedNodeID = rebasedCreatedNodeID
            branchDeleteCandidate = currentDeleteCandidate
            if documentChanged || expectedRebase?.source == input {
                expectedRebase = nil
            }
            if editingNodeID == nil && editingCreatedNodeID == nil {
                renameTitle = ""
            }
            if editingCreatedNodeID == nil {
                createdNodeDraftSnapshot = nil
            }

            if documentChanged {
                showingNodeDetails = false
                interchangeError = nil
                if restoredViewport {
                    didInitializeViewport = true
                } else {
                    zoom = 1
                    viewportOffset = .zero
                    didInitializeViewport = false
                }
                gestureBaseOffset = nil
                gestureBaseZoom = nil
                livePinchScale = 1.0
                dragRebaseTranslation = .zero
                wheelPan = .zero
                wheelPanCommitGeneration &+= 1
                dragSessionID = UUID()
            }
            if collapsedChanged {
                // This task rebuilds the layout below and only then reports the
                // projection current. Keep onChange(of: collapsed) from starting a
                // second, unawaited rebuild (and from centring on a stale node ID).
                suppressNextCollapsedReveal = true
                collapsed = rebasedCollapsed
            }
            // Keyboard navigation and Delete read `visible`; never report the
            // projection current while it still holds the previous line IDs.
            await rebuildVisibleLayout()
            guard !Task.isCancelled else { return }
            if documentChanged && !restoredViewport {
                didInitializeViewport = focusOnRoot(viewport: viewportSize)
            }
            restoredPresentationRevision = sourceRevision
            projectionMutationPending = false
            projectionReady = true
            syncSelectedNodeFromMarkdownEditor(
                NSApp.keyWindow?.firstResponder as? NSTextView
            )
            drainPendingNodeCreationCommands()
        }
        .onChange(of: collapsed) { oldValue, newValue in
            if suppressNextCollapsedReveal {
                suppressNextCollapsedReveal = false
                return
            }
            let changedIDs = oldValue.symmetricDifference(newValue)
            let focusNodeID: Int?
            if changedIDs.count == 1,
               let changedID = changedIDs.first,
               oldValue.contains(changedID),
               !newValue.contains(changedID) {
                focusNodeID = changedID
            } else {
                focusNodeID = nil
            }

            isLayoutRebuilding = true
            Task { @MainActor in
                await rebuildVisibleLayout(animated: true)
                // Expanding a branch changes the vertical geometry of the whole
                // subtree. Keep the branch that was just opened in view so its
                // newly revealed descendants are reachable immediately.
                guard let focusNodeID,
                      let position = mapLayout.placements.first(where: { $0.id == focusNodeID })
                else { return }
                commitLivePinch()
                commitWheelPan()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    viewportOffset = MindMapViewportGeometry.centeredOffset(
                        for: position.center,
                        mapSize: mapLayout.size,
                        zoom: zoom
                    )
                }
            }
        }
        .onChange(of: mapStyleID) { _, _ in
            isLayoutRebuilding = true
            Task { @MainActor in await rebuildVisibleLayout() }
        }
        .onChange(of: layoutDensityID) { _, _ in
            isLayoutRebuilding = true
            Task { @MainActor in await rebuildVisibleLayout() }
        }
        .task(id: ActionAvailabilityKey(revision: revision, selectedID: selectedID)) {
            canMoveUp = false
            canMoveDown = false
            canPromote = false
            canDemote = false
            canDeleteLeaf = false
            guard let selectedID else { return }
            let input = source
            let sourceRevision = revision
            let availability = await Task.detached(priority: .utility) {
                MindMapOutline.actionAvailability(in: input, nodeID: selectedID)
            }.value
            guard !Task.isCancelled, revision == sourceRevision, self.selectedID == selectedID else { return }
            canMoveUp = availability.canMoveUp
            canMoveDown = availability.canMoveDown
            canPromote = availability.canPromote
            canDemote = availability.canDemote
            canDeleteLeaf = availability.canDeleteLeaf
        }
        .onAppear {
            Task { @MainActor in
                await Task.yield()
                if editingNodeID == nil {
                    canvasFocused = true
                }
            }
        }
        .onChange(of: hidesNodeDetails) { _, sourceVisible in
            if sourceVisible {
                showingNodeDetails = false
                canvasFocused = false
            } else {
                requestCanvasFocus()
            }
        }
        .onChange(of: editingNodeID) { _, _ in
            // Overview rendering is suspended while an inline editor is open.
            refreshOverviewRenderingPolicy()
        }
        .onChange(of: titleEditorFocused) { _, isFocused in
            if isFocused {
                focusedTitleEditorNodeID = editingNodeID
            } else {
                commitExistingRenameAfterFocusLoss()
            }
        }
        .onChange(of: presentationIdentity) { oldIdentity, _ in
            // Switching notes in place never triggers onDisappear. Save the
            // outgoing note's viewport and collapsed branches while this state
            // still describes it, before the projection task restores the next.
            guard restoredPresentationIdentity == oldIdentity,
                  let projectedRevision else { return }
            persistPresentation(identity: oldIdentity, revision: projectedRevision)
        }
        .onChange(of: selectedID) { _, selected in
            if selected == nil { showingNodeDetails = false }
        }
        .onDisappear {
            // A draft placeholder may already have autosaved before the user
            // leaves the canvas. Cancel an unfinished Add Child/Sibling here,
            // but only while the original note draft is still exact.
            discardPendingCreationIfUnchanged()
        }
        .onKeyPress(phases: [.down, .repeat]) { press in
            if editingNodeID != nil {
                // The inline field owns Escape while it has focus. If focus fell
                // back to the canvas (or the field is not mounted yet), Escape
                // must still cancel instead of leaving every shortcut disabled.
                guard press.key == .escape else { return .ignored }
                finishRename(save: false)
                return .handled
            }
            guard let command = MindMapKeyboard.command(for: press.key, modifiers: press.modifiers)
            else { return .ignored }

            // Structural creation is a deliberate one-shot action. SwiftUI's
            // default key handler also delivers OS auto-repeat; consuming but
            // ignoring repeat phases prevents a held Tab/Return from creating
            // several placeholder nodes while preserving repeat for navigation
            // and zoom shortcuts.
            if press.phase.contains(.repeat) {
                switch command {
                case .addChild, .addSibling:
                    return .handled
                default:
                    break
                }
            }
            return performShortcut(command) ? .handled : .ignored
        }

        .onReceive(NotificationCenter.default.publisher(for: .pksMindMapBold)) { _ in
            guard editingNodeID == nil, canvasFocused, isDocumentCurrent() else { return }
            _ = performShortcut(.boldTitle)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pksMindMapItalic)) { _ in
            guard editingNodeID == nil, canvasFocused, isDocumentCurrent() else { return }
            _ = performShortcut(.italicTitle)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pksMindMapToggleTask)) { _ in
            guard editingNodeID == nil, canvasFocused, isDocumentCurrent() else { return }
            _ = performShortcut(.toggleTask)
        }
        .onChange(of: showingShortcuts) { _, visible in
            if !visible { requestCanvasFocus() }
        }
        .onChange(of: branchDeleteCandidate) { _, candidate in
            if candidate == nil { requestCanvasFocus() }
        }
        // Status is an overlay so export feedback never changes canvas geometry.
        .overlay(alignment: .bottomTrailing) {
            exportStatusOverlay
        }
    }

    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            fullToolbar
            compactToolbar
        }
        .symbolRenderingMode(.monochrome)
        .font(.system(size: NotesGeometry.symbolSize, weight: .medium))
        .buttonStyle(.borderless)
        .controlSize(.small)
        .popover(isPresented: $showingNodeDetails, arrowEdge: .bottom) {
            if let selectedID, let node = nodes.first(where: { $0.id == selectedID }) {
                nodeDetails(node)
                    .frame(width: 320, height: 420)
            } else {
                EmptyView()
            }
        }
    }

    private var fullToolbar: some View {
        HStack(spacing: 8) {
            if showsToolbarPath {
                toolbarPath(maxWidth: 320)
            }
            if !projectionIsCurrent {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(language.text("Preparing mind map…"))
            }
            Spacer(minLength: 8)
            if allowsSourcePaneToggle {
                sourcePaneToggleButton
                Divider().frame(height: 18)
            }
            Button {
                _ = performShortcut(.addChild)
            } label: {
                Image(systemName: "plus")
                .frame(width: 30, height: 30)
            }
            .disabled(nodes.isEmpty || !projectionReady || !projectionBelongsToSelectedDocument)
            .help("\(language.text("Add Child")) · Tab")
            .accessibilityLabel(language.text("Add Child"))
            .accessibilityIdentifier("pks-mind-map-add-child")

            Button {
                _ = performShortcut(.addSibling)
            } label: {
                Image(systemName: "plus.square.on.square")
                .frame(width: 30, height: 30)
            }
            .disabled(nodes.isEmpty || !projectionReady || !projectionBelongsToSelectedDocument)
            .help("\(language.text("Add Sibling")) · Return")
            .accessibilityLabel(language.text("Add Sibling"))
            .accessibilityIdentifier("pks-mind-map-add-sibling")

            Button {
                beginRename()
            } label: {
                Image(systemName: "pencil")
                .frame(width: 30, height: 30)
            }
            .disabled(selectedID == nil || editingNodeID != nil || !projectionIsCurrent)
            .help("\(language.text("Rename node")) · E")
            .accessibilityLabel(language.text("Rename node"))
            .accessibilityIdentifier("pks-mind-map-rename")

            Menu {
                if onToggleNodeDetails != nil || !hidesNodeDetails {
                    Button {
                        if let onToggleNodeDetails {
                            onToggleNodeDetails()
                        } else {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                showingNodeDetails.toggle()
                            }
                        }
                        restoreCanvasFocusAfterMenu()
                    } label: {
                        Label(
                            language.text("Node Details"),
                            systemImage: showingNodeDetails ? "sidebar.right" : "info.circle"
                        )
                    }
                    .disabled(selectedID == nil)
                    .accessibilityIdentifier("pks-mind-map-node-details")
                    Divider()
                }

                Menu(language.text("Link"), systemImage: "link.badge.plus") {
                    Button(language.text("Link Note"), systemImage: "doc.text") {
                        if let selectedID { connectNote(selectedID) }
                    }
                    .accessibilityIdentifier("pks-mind-map-toolbar-link-note")
                    Button(language.text("Link Section"), systemImage: "text.badge.plus") {
                        if let selectedID { connectSection(selectedID) }
                    }
                    .accessibilityIdentifier("pks-mind-map-toolbar-link-section")
                    Divider()
                    Button(language.text("Create Linked Note"), systemImage: "doc.badge.plus") {
                        if let selectedID { createLinkedNote(selectedID) }
                        restoreCanvasFocusAfterMenu()
                    }
                    .accessibilityIdentifier("pks-mind-map-toolbar-create-linked-note")
                }
                .disabled(selectedID == nil)
                .accessibilityIdentifier("pks-mind-map-link")

                Button(language.text("Show in Markdown"), systemImage: "text.cursor") {
                    if let selectedID { revealSource(selectedID) }
                }
                .disabled(selectedID == nil)
                .accessibilityIdentifier("pks-mind-map-reveal-markdown")
                Divider()

                Button(language.text("Move Up"), systemImage: "arrow.up") {
                    _ = performShortcut(.moveUp)
                    restoreCanvasFocusAfterMenu()
                }
                .disabled(editingNodeID != nil || selectedID == nil || !canMoveUp)
                .accessibilityIdentifier("pks-mind-map-move-up")
                Button(language.text("Move Down"), systemImage: "arrow.down") {
                    _ = performShortcut(.moveDown)
                    restoreCanvasFocusAfterMenu()
                }
                .disabled(editingNodeID != nil || selectedID == nil || !canMoveDown)
                .accessibilityIdentifier("pks-mind-map-move-down")
                Divider()
                Button(language.text("Promote node"), systemImage: "arrow.left") {
                    _ = performShortcut(.promote)
                    restoreCanvasFocusAfterMenu()
                }
                .disabled(editingNodeID != nil || selectedID == nil || !canPromote)
                Button(language.text("Make child of previous sibling"), systemImage: "arrow.right") {
                    shiftSelected(deeper: true)
                    restoreCanvasFocusAfterMenu()
                }
                .disabled(editingNodeID != nil || selectedID == nil || !canDemote)
                Divider()
                Button(language.text("Bold node title"), systemImage: "bold") {
                    if let selectedID { toggleTitleEmphasis(nodeID: selectedID, marker: "**") }
                    restoreCanvasFocusAfterMenu()
                }
                .disabled(selectedID == nil)
                .accessibilityIdentifier("pks-mind-map-node-bold")
                Button(language.text("Italic node title"), systemImage: "italic") {
                    if let selectedID { toggleTitleEmphasis(nodeID: selectedID, marker: "*") }
                    restoreCanvasFocusAfterMenu()
                }
                .disabled(selectedID == nil)
                .accessibilityIdentifier("pks-mind-map-node-italic")
                Divider()
                Button(language.text("Delete Leaf"), systemImage: "trash") {
                    _ = performShortcut(.deleteLeaf)
                    restoreCanvasFocusAfterMenu()
                }
                .disabled(selectedID == nil || !canDeleteLeaf)
                Button(language.text("Delete Branch"), systemImage: "trash.slash", role: .destructive) {
                    _ = performShortcut(.deleteBranch)
                }
                .disabled(selectedID.flatMap { MindMapOutline.deleteNodeSubtree(in: source, nodeID: $0) } == nil)
            } label: {
                Image(systemName: "ellipsis.circle")
                .frame(width: 30, height: 30)
            }
            .help(language.text("Node Actions"))
            .accessibilityLabel(language.text("Node Actions"))
            .disabled(!projectionIsCurrent)
            .accessibilityIdentifier("pks-mind-map-node-actions")

            Divider().frame(height: 18)
            zoomControls
            Divider().frame(height: 18)
            viewportMenu(accessibilityIdentifier: "pks-mind-map-zoom-level")

            exportMenu
        }
        .padding(.horizontal, 14)
        .frame(height: NotesGeometry.secondaryToolbarHeight)
    }

    private var compactToolbar: some View {
        HStack(spacing: 6) {
            if showsToolbarPath {
                toolbarPath(maxWidth: 170)
            }
            if !projectionIsCurrent {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(language.text("Preparing mind map…"))
            }
            Spacer(minLength: 0)
            compactNodeActionsMenu
            zoomControls
            viewportMenu(accessibilityIdentifier: "pks-mind-map-compact-zoom-level")
            if allowsSourcePaneToggle {
                sourcePaneToggleButton
            }
            exportMenu
        }
        .padding(.horizontal, 14)
        .frame(height: NotesGeometry.secondaryToolbarHeight)
    }

    private var sourcePaneToggleButton: some View {
        Button {
            toggleSourcePane()
            restoreCanvasFocusAfterMenu()
        } label: {
            Image(systemName: "rectangle.split.2x1")
                .frame(width: 30, height: 30)
        }
        .help(language.text(sourcePaneVisible ? "Hide Markdown" : "Show Markdown Beside Map"))
        .accessibilityLabel(language.text(sourcePaneVisible ? "Hide Markdown" : "Show Markdown Beside Map"))
        .disabled(!projectionIsCurrent)
        .accessibilityIdentifier("pks-mind-map-split-toggle")
    }

    private var zoomControls: some View {
        HStack(spacing: 2) {
            Button {
                _ = performShortcut(.zoomOut)
                restoreCanvasFocusAfterMenu()
            } label: {
                Image(systemName: "minus.magnifyingglass")
                    .frame(width: 26, height: 28)
            }
            .help("\(language.text("Zoom out")) · ⌘-")
            .accessibilityLabel(language.text("Zoom out"))
            .accessibilityIdentifier("pks-mind-map-zoom-out")

            Text("\(Int((liveViewportZoom * 100).rounded()))%")
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 38)
                .accessibilityLabel(language.text("Zoom level"))
                .accessibilityValue("\(Int((liveViewportZoom * 100).rounded()))%")
                .accessibilityIdentifier("pks-mind-map-zoom-value")

            Button {
                _ = performShortcut(.zoomIn)
                restoreCanvasFocusAfterMenu()
            } label: {
                Image(systemName: "plus.magnifyingglass")
                    .frame(width: 26, height: 28)
            }
            .help("\(language.text("Zoom in")) · ⌘+")
            .accessibilityLabel(language.text("Zoom in"))
            .accessibilityIdentifier("pks-mind-map-zoom-in")
        }
        .disabled(!projectionIsCurrent)
    }

    private func viewportMenu(accessibilityIdentifier: String) -> some View {
        Menu {
            Menu(language.text("Zoom level")) {
                ForEach([25, 50, 75, 100, 125, 150, 200], id: \.self) { percent in
                    Button("\(percent)%") {
                        zoomAboutCenter(to: CGFloat(percent) / 100)
                        restoreCanvasFocusAfterMenu()
                    }
                }
            }
            Divider()
            Button(language.text("Center Selected Node"), systemImage: "scope") {
                centerSelectedNode()
                restoreCanvasFocusAfterMenu()
            }
            .disabled(selectedID == nil)
            Button(language.text("Fit map to window"), systemImage: "arrow.down.right.and.arrow.up.left") {
                _ = performShortcut(.fit)
                restoreCanvasFocusAfterMenu()
            }
            Divider()
            Menu {
                ForEach(MindMapVisualStyle.allCases) { style in
                    Button {
                        mapStyleID = style.rawValue
                        restoreCanvasFocusAfterMenu()
                    } label: {
                        Label(language.text(style.label), systemImage: style.symbol)
                        if mapStyle == style {
                            Image(systemName: "checkmark")
                        }
                    }
                    .accessibilityIdentifier("pks-mind-map-style-\(style.rawValue)")
                    .accessibilityAddTraits(MindMapSelectionAccessibility.selectionTraits(isSelected: mapStyle == style))
                }
                Divider()
                Text(language.text("Layout Density"))
                ForEach(MindMapLayoutDensity.allCases) { density in
                    Button {
                        layoutDensityID = density.rawValue
                        restoreCanvasFocusAfterMenu()
                    } label: {
                        Label(language.text(density.label), systemImage: density.symbol)
                        if layoutDensity == density {
                            Image(systemName: "checkmark")
                        }
                    }
                    .accessibilityIdentifier("pks-mind-map-density-\(density.rawValue)")
                    .accessibilityAddTraits(MindMapSelectionAccessibility.selectionTraits(isSelected: layoutDensity == density))
                }
                Divider()
                Text(language.text("Appearance applies to all mind maps."))
            } label: {
                Label(language.text("Appearance"), systemImage: "paintpalette")
            }
            .accessibilityIdentifier("pks-mind-map-style")
            Divider()
            Button(language.text("Mind Map Shortcuts"), systemImage: "keyboard") {
                showingShortcuts.toggle()
            }
            .accessibilityIdentifier("pks-mind-map-shortcuts")
        } label: {
            Image(systemName: "viewfinder")
                .frame(width: 30, height: 30)
        }
        .menuIndicator(.hidden)
        .help("\(language.text("View Options")) · \(Int((liveViewportZoom * 100).rounded()))%")
        .accessibilityLabel(language.text("View Options"))
        .accessibilityValue("\(Int((liveViewportZoom * 100).rounded()))%")
        .disabled(!projectionIsCurrent)
        .accessibilityIdentifier(accessibilityIdentifier)
        .popover(isPresented: $showingShortcuts, arrowEdge: .bottom) {
            shortcutHelp
        }
    }

    private var compactNodeActionsMenu: some View {
        Menu {
            Button(language.text("Add Child"), systemImage: "plus") {
                _ = performShortcut(.addChild)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(nodes.isEmpty || !projectionReady || !projectionBelongsToSelectedDocument)
            Button(language.text("Add Sibling"), systemImage: "plus.square.on.square") {
                _ = performShortcut(.addSibling)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(nodes.isEmpty || !projectionReady || !projectionBelongsToSelectedDocument)
            Button(language.text("Rename node"), systemImage: "pencil") {
                beginRename()
            }
            .disabled(selectedID == nil || editingNodeID != nil)
            if onToggleNodeDetails != nil || !hidesNodeDetails {
                Button(language.text("Node Details"), systemImage: "info.circle") {
                    if let onToggleNodeDetails {
                        onToggleNodeDetails()
                    } else {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            showingNodeDetails.toggle()
                        }
                    }
                    restoreCanvasFocusAfterMenu()
                }
                .disabled(selectedID == nil)
            }
            Divider()
            Button(language.text("Link Note"), systemImage: "doc.text") {
                if let selectedID { connectNote(selectedID) }
            }
            .disabled(selectedID == nil)
            Button(language.text("Link Section"), systemImage: "text.badge.plus") {
                if let selectedID { connectSection(selectedID) }
            }
            .disabled(selectedID == nil)
            Button(language.text("Create Linked Note"), systemImage: "doc.badge.plus") {
                if let selectedID { createLinkedNote(selectedID) }
                restoreCanvasFocusAfterMenu()
            }
            .disabled(selectedID == nil)
            Button(language.text("Show in Markdown"), systemImage: "text.cursor") {
                if let selectedID { revealSource(selectedID) }
            }
            .disabled(selectedID == nil)
            Divider()
            Button(language.text("Move Up"), systemImage: "arrow.up") {
                _ = performShortcut(.moveUp)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(editingNodeID != nil || selectedID == nil || !canMoveUp)
            Button(language.text("Move Down"), systemImage: "arrow.down") {
                _ = performShortcut(.moveDown)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(editingNodeID != nil || selectedID == nil || !canMoveDown)
            Button(language.text("Promote node"), systemImage: "arrow.left") {
                _ = performShortcut(.promote)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(editingNodeID != nil || selectedID == nil || !canPromote)
            Button(language.text("Make child of previous sibling"), systemImage: "arrow.right") {
                shiftSelected(deeper: true)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(editingNodeID != nil || selectedID == nil || !canDemote)
            Divider()
            Button(language.text("Bold node title"), systemImage: "bold") {
                if let selectedID { toggleTitleEmphasis(nodeID: selectedID, marker: "**") }
                restoreCanvasFocusAfterMenu()
            }
            .disabled(selectedID == nil)
            Button(language.text("Italic node title"), systemImage: "italic") {
                if let selectedID { toggleTitleEmphasis(nodeID: selectedID, marker: "*") }
                restoreCanvasFocusAfterMenu()
            }
            .disabled(selectedID == nil)
            Divider()
            Button(language.text("Delete Leaf"), systemImage: "trash") {
                _ = performShortcut(.deleteLeaf)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(selectedID == nil || !canDeleteLeaf)
            Button(language.text("Delete Branch"), systemImage: "trash.slash", role: .destructive) {
                _ = performShortcut(.deleteBranch)
            }
            .disabled(selectedID.flatMap { MindMapOutline.deleteNodeSubtree(in: source, nodeID: $0) } == nil)
        } label: {
            Image(systemName: "square.and.pencil")
                .frame(width: 30, height: 30)
        }
        .menuIndicator(.hidden)
        .help(language.text("Node Actions"))
        .accessibilityLabel(language.text("Node Actions"))
        .disabled(!projectionIsCurrent)
        .accessibilityIdentifier("pks-mind-map-compact-node-actions")
    }

    @ViewBuilder
    private func toolbarPath(maxWidth: CGFloat) -> some View {
        if let pathBreadcrumb, !pathBreadcrumb.isEmpty {
            LeafspanHoverContainer { isHovered in
                HStack(spacing: 3) {
                    Text(pathBreadcrumb)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let pathFullPath, !pathFullPath.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(pathFullPath, forType: .string)
                            copiedToolbarPath = true
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(1200))
                                copiedToolbarPath = false
                            }
                        } label: {
                            Image(systemName: copiedToolbarPath ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10.5, weight: .medium))
                                .frame(width: 18, height: 18)
                                .background(
                                    isHovered
                                        ? Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055)
                                        : .clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(width: 20, height: 20)
                        .foregroundStyle(copiedToolbarPath || isHovered ? .primary : .secondary)
                        .opacity(isHovered ? 1 : 0)
                        .allowsHitTesting(isHovered)
                        .help(language.text("Copy Absolute Path"))
                        .accessibilityLabel(language.text("Copy Absolute Path"))
                        .accessibilityIdentifier("pks-mind-map-path-copy")
                    }
                }
                .frame(maxWidth: maxWidth, alignment: .leading)
                .contentShape(Rectangle())
            }
            .help(pathFullPath ?? pathBreadcrumb)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(pathBreadcrumb)
            .disabled(!projectionIsCurrent)
            .accessibilityIdentifier("pks-mind-map-path")
        } else {
            Text(language.text("Mind Map"))
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .accessibilityIdentifier("pks-mind-map-path")
        }
    }

    private var exportMenu: some View {
        Menu {
            Button(language.text("Export MindNode Using Template…")) { exportMindNode() }
                .disabled(nodes.isEmpty)
            Button(language.text("Export OPML for MindNode…")) { exportOPML() }
                .disabled(nodes.isEmpty)
            Divider()
            Button(language.text("Export PNG Image…")) { exportPNG() }
                .disabled(nodes.isEmpty)
            Button(language.text("Export PDF…")) { exportPDF() }
                .disabled(nodes.isEmpty)
        } label: {
            Image(systemName: "square.and.arrow.up")
                .frame(width: 30, height: 30)
        }
        .menuIndicator(.hidden)
        .help(language.text("Export Mind Map"))
        .accessibilityLabel(language.text("Export Mind Map"))
        .disabled(nodes.isEmpty || !projectionIsCurrent || isLayoutRebuilding || isExportingMap)
        .accessibilityIdentifier("pks-mind-map-export")
    }

    private func nodeDetails(_ node: MindMapNode) -> some View {
        let presentation = nodePresentations[node.id]
            ?? MindMapOutline.presentation(for: node.title)
        let notes = presentation.body
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(language.text("Node Details")).font(.headline)
                Spacer()
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        showingNodeDetails = false
                    }
                    requestCanvasFocus()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .help(language.text("Close"))
                .accessibilityLabel(language.text("Close"))
                .accessibilityIdentifier("pks-mind-map-details-close")
            }
            Text(MindMapTitleEmphasis.display(presentation.title))
                .font(.title3.weight(.medium))
                .textSelection(.enabled)
            Text("\(language.text("Level")) \(node.depth + 1)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if !notes.isEmpty {
                        Text(language.text("Notes"))
                            .font(.subheadline.weight(.semibold))
                        Text(notes)
                            .font(.callout)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !presentation.links.isEmpty {
                        Text(language.text("Linked Sources"))
                            .font(.subheadline.weight(.semibold))
                        ForEach(Array(presentation.links.enumerated()), id: \.offset) { _, link in
                            Button {
                                openLink(link.target)
                            } label: {
                                Label(link.label, systemImage: "link")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .lineLimit(2)
                            }
                            .buttonStyle(.link)
                            .help(link.target)
                        }
                    }
                    if notes.isEmpty && presentation.links.isEmpty {
                        Text(language.text("No attached notes or links"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                revealSource(node.id)
            } label: {
                Label(language.text("Edit in Markdown"), systemImage: "square.and.pencil")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pks-mind-map-details-edit-source")
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("pks-mind-map-details")
    }

    private var shortcutHelp: some View {
        let rows: [(String, String)] = [
            ("↑ / ↓", "Select previous / next node"),
            ("← / →", "Parent / child; collapse / expand"),
            ("⌥ ↑ / ⌥ ↓", "Move node up / down"),
            ("⌥ ←", "Promote node"),
            ("⌥ →", "Make child of previous sibling"),
            ("Tab", "Add Child"),
            ("Return", "Add Sibling"),
            ("E", "Rename node"),
            ("⌘ B / ⌘ I", "Bold / Italic node title"),
            ("⌘ Return", "Toggle task completion"),
            ("Space", "Collapse / expand branch"),
            ("Delete", "Delete Leaf"),
            ("⌘ Delete", "Delete Branch"),
            ("⌘ + / ⌘ −", "Zoom in / out"),
            ("⌘ 0", "Fit map to window"),
            ("Esc", "Clear selection")
        ]
        return VStack(alignment: .leading, spacing: 11) {
            Text(language.text("Mind Map Shortcuts"))
                .font(.headline)
            ForEach(rows.indices, id: \.self) { index in
                HStack(spacing: 14) {
                    Text(rows[index].0)
                        .font(.system(.caption, design: .monospaced, weight: .medium))
                        .frame(width: 112, alignment: .leading)
                    Text(language.text(rows[index].1))
                        .font(.subheadline)
                    Spacer(minLength: 0)
                }
            }
            Text(language.text("Shortcuts work when the map is focused, not while editing a node title."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
        .padding(18)
        .frame(width: 410, alignment: .leading)
    }

    @MainActor
    private func handlePDFCitationDrop(_ providers: [NSItemProvider], onto nodeID: Int) -> Bool {
        guard projectionIsCurrent, editingNodeID == nil,
              let provider = providers.first(where: {
                  $0.hasItemConformingToTypeIdentifier(PDFCitationPasteboard.type.rawValue)
              }) else { return false }

        let expectedSource = source
        let expectedRevision = revision
        let expectedSession = dragSessionID
        provider.loadItem(forTypeIdentifier: PDFCitationPasteboard.type.rawValue, options: nil) { item, _ in
            guard let citation = PDFCitationPasteboard.markdown(from: item) else {
                Task { @MainActor in
                    guard dragSessionID == expectedSession else { return }
                    interchangeError = language.text(
                        "Could not read the PDF citation. Try dragging the selection again."
                    )
                }
                return
            }

            Task { @MainActor in
                guard dragSessionID == expectedSession else { return }
                guard validateSource(expectedRevision, expectedSource),
                      projectionIsCurrent, editingNodeID == nil else {
                    interchangeError = language.text(
                        "The note or editor changed before the citation was inserted. Drag the PDF selection again."
                    )
                    return
                }
                guard let updated = PDFCitationDropTarget.citationForNodeInsertion(
                    citation, in: source, nodeID: nodeID
                ) else {
                    interchangeError = language.text(
                        "Could not read the PDF citation. Try dragging the selection again."
                    )
                    return
                }
                replaceSource(with: updated, selectionAfter: .set(nodeID))
                selectedID = nodeID
                requestCanvasFocus()
            }
        }
        return true
    }

    @MainActor
    private func handleWorkspaceFileDrop(_ providers: [NSItemProvider], onto nodeID: Int) -> Bool {
        guard projectionIsCurrent, editingNodeID == nil,
              let provider = providers.first(where: {
                  $0.canLoadObject(ofClass: NSURL.self)
              }) else { return false }

        let expectedSource = source
        let expectedRevision = revision
        let expectedSession = dragSessionID
        provider.loadObject(ofClass: NSURL.self) { item, _ in
            guard let file = item as? URL else {
                Task { @MainActor in
                    guard dragSessionID == expectedSession else { return }
                    interchangeError = language.text(
                        "Could not read the dropped file. Try dropping it again."
                    )
                }
                return
            }

            Task { @MainActor in
                guard dragSessionID == expectedSession else { return }
                guard validateSource(expectedRevision, expectedSource),
                      projectionIsCurrent, editingNodeID == nil else {
                    interchangeError = language.text(
                        "The note or editor changed before the file link was inserted. Drop the file again."
                    )
                    return
                }
                guard let link = linkForDroppedFile(file),
                      let updated = MindMapOutline.appendMarkdownLinkToNodeBody(
                        link, in: source, nodeID: nodeID
                      ) else {
                    interchangeError = language.text(
                        "Link target not available in this workspace."
                    )
                    return
                }
                interchangeError = nil
                replaceSource(with: updated, selectionAfter: .set(nodeID))
                selectedID = nodeID
                requestCanvasFocus()
            }
        }
        return true
    }

    private func selectNode(_ nodeID: Int) {
        guard projectionIsCurrent, editingNodeID != nodeID else { return }
        if editingNodeID != nil {
            finishRename(save: true)
            guard editingNodeID == nil else { return }
        }
        selectedID = nodeID
        canvasFocused = true
    }

    private func requestCanvasFocus() {
        Task { @MainActor in
            await Task.yield()
            if editingNodeID == nil { canvasFocused = true }
        }
    }

    // SwiftUI Menu restores first responder to its label after the action
    // closure returns. Force one focus-state transition after dismissal so
    // the next map shortcut is not silently consumed by toolbar focus.
    private func restoreCanvasFocusAfterMenu() {
        Task { @MainActor in
            canvasFocused = false
            try? await Task.sleep(for: .milliseconds(80))
            if editingNodeID == nil, branchDeleteCandidate == nil {
                canvasFocused = true
            }
        }
    }

    private func enqueuePendingNodeCreationCommand(
        _ command: MindMapKeyboard.Command,
        allowsRootFallback: Bool
    ) -> Bool {
        guard pendingNodeCreationCommands.count < Self.maximumPendingNodeCreationCommands else {
            interchangeError = language.text(
                "The mind map is still updating. Wait for the pending changes before adding more nodes."
            )
            return false
        }
        pendingNodeCreationCommands.append(
            MindMapPendingNodeCreation(command: command, allowsRootFallback: allowsRootFallback)
        )
        return true
    }

    /// Commit an open inline edit before an action retargets the selection.
    /// Returns false while the edit is still active (invalid title or stale projection).
    private func commitInlineEditBeforeRetargeting() -> Bool {
        guard editingNodeID != nil else { return true }
        finishRename(save: true)
        return editingNodeID == nil
    }

    @discardableResult
    private func performShortcut(
        _ command: MindMapKeyboard.Command,
        allowsRootFallback: Bool = true
    ) -> Bool {
        if editingNodeID != nil {
            switch command {
            case .addChild, .addSibling:
                guard projectionReady, projectionBelongsToSelectedDocument else { return false }
                // If a previous Tab/Return is already waiting for the current
                // title to become valid, another keypress retries that save
                // instead of duplicating the queued create command.
                if shouldCommitInlineEditForPendingNodeCreation {
                    guard projectionIsCurrent else { return true }
                    finishRename(save: true)
                    guard editingNodeID == nil else {
                        pendingNodeCreationCommands.removeAll()
                        shouldCommitInlineEditForPendingNodeCreation = false
                        return false
                    }
                    return true
                }
                // The edited node is the anchor for "save and continue"; the
                // queued command must never fall back to the root.
                guard enqueuePendingNodeCreationCommand(command, allowsRootFallback: false) else {
                    return false
                }
                // Tab/Return in the inline editor means save this node and
                // continue with the requested child/sibling. If projection
                // work is still pending, defer the save until it is current.
                shouldCommitInlineEditForPendingNodeCreation = true
                if projectionIsCurrent {
                    finishRename(save: true)
                    guard editingNodeID == nil else {
                        pendingNodeCreationCommands.removeLast()
                        shouldCommitInlineEditForPendingNodeCreation = !pendingNodeCreationCommands.isEmpty
                        return false
                    }
                }
                return true
            case .zoomIn:
                zoomAboutCenter(to: clampedZoom(liveViewportZoom * 1.15))
                requestCanvasFocus()
                return true
            case .zoomOut:
                zoomAboutCenter(to: clampedZoom(liveViewportZoom / 1.15))
                requestCanvasFocus()
                return true
            case .fit:
                NotificationCenter.default.post(name: .pksMindMapFit, object: presentationIdentity)
                return true
            default:
                return false
            }
        }

        guard projectionIsCurrent else {
            guard projectionReady, projectionBelongsToSelectedDocument else { return false }
            switch command {
            case .addChild, .addSibling:
                return enqueuePendingNodeCreationCommand(
                    command,
                    allowsRootFallback: allowsRootFallback && selectedID == nil
                )
            default:
                return false
            }
        }
        switch command {
        case .previous, .next:
            guard !visible.isEmpty else { return false }
            selectedID = MindMapKeyboard.selection(from: selectedID, in: visible, moving: command)
        case .parentOrCollapse:
            guard let selectedID,
                  let index = visible.firstIndex(where: { $0.id == selectedID }) else {
                self.selectedID = visible.first?.id
                return !visible.isEmpty
            }
            if index + 1 < visible.count, visible[index + 1].depth > visible[index].depth {
                collapsed.insert(selectedID)
            } else if let parent = MindMapKeyboard.selection(
                from: selectedID, in: visible, moving: .parentOrCollapse
            ) {
                self.selectedID = parent
            } else { return false }
        case .childOrExpand:
            guard let selectedID else {
                self.selectedID = visible.first?.id
                return !visible.isEmpty
            }
            if collapsed.remove(selectedID) != nil {
                // The layout refresh makes the child available on the next press.
            } else if let child = MindMapKeyboard.selection(
                from: selectedID, in: visible, moving: .childOrExpand
            ) {
                self.selectedID = child
            } else { return false }
        case .moveUp:
            guard moveSelectedSibling(.up) else { return false }
        case .moveDown:
            guard moveSelectedSibling(.down) else { return false }
        case .addChild:
            guard editingNodeID == nil, !nodes.isEmpty else { return false }
            guard addChild(allowsRootFallback: allowsRootFallback) else { return false }
        case .addSibling:
            guard editingNodeID == nil, !nodes.isEmpty else { return false }
            guard addSibling(allowsRootFallback: allowsRootFallback) else { return false }
        case .boldTitle, .italicTitle:
            guard let selectedID,
                  toggleTitleEmphasis(
                    nodeID: selectedID,
                    marker: command == .boldTitle ? "**" : "*"
                  ) else { return false }
        case .toggleTask:
            guard let selectedID,
                  let updated = MindMapTaskNode.toggle(in: source, nodeID: selectedID)
            else { return false }
            replaceSource(
                with: updated,
                expecting: MindMapExpectedRebase(
                    source: updated, pendingNodeID: selectedID, nodeID: selectedID
                )
            )
        case .promote:
            guard let updated = shiftedSource(deeper: false) else { return false }
            replaceSource(with: updated, action: .promote)
        case .demote:
            guard let updated = shiftedSource(deeper: true) else { return false }
            replaceSource(with: updated, action: .demote)
        case .rename:
            guard selectedID != nil else { return false }
            beginRename()
        case .toggleBranch:
            guard let selectedID,
                  let index = nodes.firstIndex(where: { $0.id == selectedID }),
                  index + 1 < nodes.count,
                  nodes[index + 1].depth > nodes[index].depth else { return false }
            if !collapsed.insert(selectedID).inserted { collapsed.remove(selectedID) }
        case .deleteLeaf:
            guard let selectedID, let updated = MindMapOutline.deleteLeaf(in: source, nodeID: selectedID)
            else { return false }
            replaceSource(
                with: updated,
                action: .deleteNode,
                selectionAfter: .set(nil)
            )
            self.selectedID = nil
        case .deleteBranch:
            guard let selectedID, MindMapOutline.deleteNodeSubtree(in: source, nodeID: selectedID) != nil
            else { return false }
            branchDeleteCandidate = MindMapBranchDeleteCandidate(
                nodeID: selectedID, source: source, revision: revision
            )
        case .fit:
            NotificationCenter.default.post(name: .pksMindMapFit, object: presentationIdentity)
        case .zoomIn: zoomAboutCenter(to: clampedZoom(liveViewportZoom * 1.15))
        case .zoomOut: zoomAboutCenter(to: clampedZoom(liveViewportZoom / 1.15))
        case .clearSelection: selectedID = nil
        }
        if editingNodeID == nil, command != .deleteBranch { requestCanvasFocus() }
        return true
    }

    private func drainPendingNodeCreationCommands() {
        guard projectionIsCurrent,
              !pendingNodeCreationCommands.isEmpty else { return }
        if editingNodeID != nil {
            guard shouldCommitInlineEditForPendingNodeCreation else { return }
            let previousRenameTitle = renameTitle
            finishRename(save: true)
            if editingNodeID != nil, renameTitle == previousRenameTitle, !pendingNodeCreationCommands.isEmpty {
                // Save failed (e.g. blank or multi-line title). Clear the queue so
                // stale pending creation commands do not fire later once the user
                // edits or cancels the inline title.
                pendingNodeCreationCommands.removeAll()
                shouldCommitInlineEditForPendingNodeCreation = false
            }
            return
        }
        let pending = pendingNodeCreationCommands.removeFirst()
        guard performShortcut(
            pending.command,
            allowsRootFallback: pending.allowsRootFallback
        ) else {
            // A rejected command must not leave the remaining queue stranded
            // without another projection change to wake the drain task.
            pendingNodeCreationCommands.removeAll()
            shouldCommitInlineEditForPendingNodeCreation = false
            if interchangeError == nil {
                interchangeError = language.text(
                    "A pending node could not be added because the map changed. Try the operation again."
                )
            }
            return
        }
        // When a queued command immediately created a new node synchronously
        // while projectionIsCurrent is still true, let the first command open
        // inline editing instead of draining a second create command on top of
        // the newly created node before the user names it.
        if editingNodeID != nil, !pendingNodeCreationCommands.isEmpty {
            pendingNodeCreationCommands.removeAll()
            shouldCommitInlineEditForPendingNodeCreation = false
        }
    }

    /// Node cards retain their map-sized coordinate space and native hit testing.
    /// Live connectors are rendered separately in viewport coordinates below.
    @ViewBuilder
    private func interactiveCanvas(_ layout: MindMapLayoutSnapshot) -> some View {
        ZStack(alignment: .topLeading) {
            MapNodeCardsSnapshot(owner: self, layout: layout, key: mapContentKey)
                .equatable()
            mapCenterAnchor(layout)
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .allowsHitTesting(!isLayoutRebuilding)
    }

    /// Draw a bounded overscanned connector surface. Pan deltas translate cached
    /// paths; the live pinch transform updates viewport bounds and paths so newly
    /// exposed connectors remain visible throughout zoom-out.
    private func connectorViewportCanvas(
        _ layout: MindMapLayoutSnapshot,
        viewport: CGSize
    ) -> some View {
        let margin = Self.livePanRenderMargin
        let renderSize = CGSize(
            width: viewport.width + margin * 2,
            height: viewport.height + margin * 2
        )
        return ZStack(alignment: .topLeading) {
            BufferedConnectorViewportSurface(
                layout: layout,
                size: renderSize,
                style: mapStyle,
                viewportOffset: livePinchOffset,
                zoom: liveViewportZoom,
                layoutVersion: mapContentVersion
            )
            .equatable()
            .offset(
                x: scaledTransientPan.width - margin,
                y: scaledTransientPan.height - margin
            )
        }
        .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
    }

    /// Large-map overview glyphs share the bounded connector viewport transform.
    /// Pan deltas move the cached Canvas; pinch updates redraw only the visible
    /// glyphs so newly exposed branches appear during the gesture.
    private func overviewNodeViewportCanvas(
        _ layout: MindMapLayoutSnapshot,
        viewport: CGSize
    ) -> some View {
        let margin = Self.livePanRenderMargin
        let renderSize = CGSize(
            width: viewport.width + margin * 2,
            height: viewport.height + margin * 2
        )
        return ZStack(alignment: .topLeading) {
            BufferedOverviewNodeViewportSurface(
                layout: layout,
                size: renderSize,
                pinnedNodeIDs: pinnedNodeIDs,
                style: mapStyle,
                colorScheme: colorScheme,
                viewportOffset: livePinchOffset,
                zoom: liveViewportZoom,
                selectedID: selectedID,
                accessibilityLabel: language.text("Mind Map overview"),
                accessibilityValue: "\(layout.placements.count) \(language.text("nodes"))",
                accessibilityHint: language.text("Activate to focus the node nearest the map center."),
                onActivate: {
                    focusNodeAtOverviewPoint(
                        CGPoint(x: viewport.width / 2, y: viewport.height / 2),
                        layout: layout,
                        viewport: viewport,
                        requireHitRadius: false
                    )
                },
                layoutVersion: mapContentVersion
            )
            .equatable()
            .offset(
                x: scaledTransientPan.width - margin,
                y: scaledTransientPan.height - margin
            )
        }
        .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
    }

    @ViewBuilder
    private func spatialCanvas(
        _ layout: MindMapLayoutSnapshot,
        exporting: Bool = false,
        visibleNodeIDs: Set<Int>? = nil
    ) -> some View {
        ZStack(alignment: .topLeading) {
            connectorCanvas(layout, exporting: exporting)
            nodeCards(layout, visibleNodeIDs: visibleNodeIDs, exporting: exporting)
            mapCenterAnchor(layout)
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    }

    /// Full-map connector Canvas retained for PNG/PDF export, where the
    /// complete map coordinate surface is intentional. Interactive rendering
    /// uses connectorViewportCanvas above to keep its backing surface bounded.
    private func connectorCanvas(
        _ layout: MindMapLayoutSnapshot,
        exporting: Bool = false
    ) -> some View {
        let connectorViewport = !exporting
            ? MindMapViewportGeometry.visibleRect(
                mapSize: layout.size,
                viewport: viewportSize,
                offset: liveViewportOffset,
                zoom: liveViewportZoom,
                overscan: Self.livePanRenderMargin
            )
            : nil
        let visibleConnectors = layout.visibleConnectors(in: connectorViewport)
        return MapConnectorSnapshot(
            size: layout.size,
            connectors: visibleConnectors,
            style: mapStyle,
            layoutVersion: mapContentVersion
        )
        .equatable()
    }

    @ViewBuilder
    private func nodeCards(
        _ layout: MindMapLayoutSnapshot,
        visibleNodeIDs: Set<Int>? = nil,
        exporting: Bool = false
    ) -> some View {
        let renderedPlacements = layout.visiblePlacements(for: visibleNodeIDs)
        // Branch colors come from the layout snapshot; disclosure ownership comes from the complete
        // Markdown projection so collapsed descendants never erase their own expand affordance.
        let branchByID = layout.branchByID
        let parentIDs = nodeParentIDs
        // Keep node positions in the exact same fixed-size coordinate space
        // as connectorCanvas. A bare ForEach can be measured independently by
        // the equatable card snapshot and shift card origins away from paths.
        ZStack(alignment: .topLeading) {
            ForEach(renderedPlacements) { placement in
                nodeCard(placement.node, hasChildren: parentIDs.contains(placement.id),
                         branch: branchByID[placement.id] ?? 0,
                         dropHeight: placement.size.height, exporting: exporting)
                    .frame(width: placement.size.width, height: placement.size.height)
                    .position(placement.center)
                    .id(placement.id)
                    .transition(.identity)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    }

    private func mapCenterAnchor(_ layout: MindMapLayoutSnapshot) -> some View {
        Color.clear
            .frame(width: 1, height: 1)
            .position(x: layout.size.width / 2, y: layout.size.height / 2)
            .id("pks-mind-map-center")
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func nodeCard(_ node: MindMapNode, hasChildren: Bool,
                          branch: Int, dropHeight: CGFloat,
                          exporting: Bool = false) -> some View {
        let presentation = nodePresentations[node.id] ?? MindMapOutline.presentation(for: node.title)
        let task = MindMapTaskNode.parse(presentation.title)
        let visibleTitle = task?.title ?? presentation.title
        let accent = mapStyle.branchColor(branch)
        let scheme: ColorScheme = colorScheme
        let highlighted = !exporting && selectedID == node.id
        let cardRadius = mapStyle.cardRadius
        HStack(spacing: MindMapNodeCardMetrics.horizontalSpacing) {
            if mapStyle.usesBranchColors && node.depth > 0 {
                Capsule()
                    .fill(accent)
                    .frame(width: MindMapNodeCardMetrics.branchAccentWidth, height: 24)
                    .accessibilityHidden(true)
            }
            if let task {
                if exporting {
                    Image(systemName: task.checked ? "checkmark.square.fill" : "square")
                        .foregroundStyle(task.checked ? accent : Color.secondary)
                        .font(.system(size: 14))
                        .frame(width: MindMapNodeCardMetrics.taskAccessoryWidth, height: 24)
                        .accessibilityHidden(true)
                } else {
                    Button {
                        if let updated = MindMapTaskNode.toggle(in: source, nodeID: node.id) {
                            replaceSource(
                                with: updated,
                                selectionAfter: .set(node.id),
                                expecting: MindMapExpectedRebase(
                                    source: updated, pendingNodeID: node.id, nodeID: node.id
                                )
                            )
                            selectedID = node.id
                            requestCanvasFocus()
                        }
                    } label: {
                        Image(systemName: task.checked ? "checkmark.square.fill" : "square")
                            .foregroundStyle(task.checked ? accent : Color.secondary)
                            .font(.system(size: 14))
                            .frame(minWidth: MindMapNodeCardMetrics.taskAccessoryWidth, minHeight: 24)
                    }
                    .buttonStyle(.plain)
                    .help(language.text(task.checked ? "Mark task incomplete" : "Mark task complete"))
                    .accessibilityLabel(language.text(task.checked ? "Mark task incomplete" : "Mark task complete"))
                    .accessibilityValue(MindMapTaskAccessibility.accessibilityValue(isCompleted: task.checked, language: language))
                    .accessibilityIdentifier("pks-mind-map-task-\(node.id)")
                }
            }
            if hasChildren {
                if exporting {
                    Image(systemName: collapsed.contains(node.id) ? "chevron.right" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: MindMapNodeCardMetrics.disclosureAccessoryWidth, height: 24)
                        .accessibilityHidden(true)
                } else {
                    let disclosureTitle = language.text(
                        collapsed.contains(node.id) ? "Expand Branch" : "Collapse Branch"
                    )
                    Button {
                        selectedID = node.id
                        if !collapsed.insert(node.id).inserted { collapsed.remove(node.id) }
                        requestCanvasFocus()
                    } label: {
                        Image(systemName: collapsed.contains(node.id) ? "chevron.right" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: MindMapNodeCardMetrics.disclosureAccessoryWidth, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help(disclosureTitle)
                    .accessibilityIdentifier("pks-mind-map-disclosure-\(node.id)")
                    .accessibilityLabel(disclosureTitle)
                    .accessibilityValue(
                        MindMapDisclosureAccessibility.accessibilityValue(
                            isExpanded: !collapsed.contains(node.id), language: language
                        )
                    )
                }
            } else {
                Color.clear.frame(width: MindMapNodeCardMetrics.disclosureAccessoryWidth, height: 24)
            }

            if !exporting && editingNodeID == node.id {
                TextField(language.text("Node title"), text: $renameTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: node.depth == 0 ? 16 : 14,
                                  weight: .medium, design: mapStyle.fontDesign))
                    .focused($titleEditorFocused)
                    .onKeyPress(.tab, phases: .down) { _ in
                        _ = performShortcut(.addChild)
                        return .handled
                    }
                    .onSubmit { _ = performShortcut(.addSibling) }
                    .onExitCommand { finishRename(save: false) }
                    .onKeyPress(.escape) {
                        finishRename(save: false)
                        return .handled
                    }
                    .accessibilityIdentifier("pks-mind-map-inline-title")
                    .onAppear {
                        Task { @MainActor in
                            await Task.yield()
                            titleEditorFocused = true
                        }
                    }
                Button {
                    finishRename(save: true)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .help(language.text("Save"))
                .accessibilityLabel(language.text("Save"))
                .accessibilityIdentifier("pks-mind-map-inline-save")
                Button {
                    finishRename(save: false)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(language.text("Cancel"))
                .accessibilityLabel(language.text("Cancel"))
                .accessibilityIdentifier("pks-mind-map-inline-cancel")
            } else {
                Text(MindMapTitleEmphasis.display(visibleTitle))
                    .font(.system(size: node.depth == 0 ? 16 : 14,
                                  weight: node.depth == 0 ? .semibold : .medium,
                                  design: mapStyle.fontDesign))
                    .fixedSize(horizontal: false, vertical: true)
                    .help(visibleTitle)
                    .accessibilityIdentifier("pks-mind-map-node-\(node.id)")
                    .accessibilityValue(
                        MindMapNodeAccessibility.accessibilityValue(
                            level: node.depth + 1,
                            isSelected: highlighted,
                            language: language
                        )
                    )
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAddTraits(MindMapSelectionAccessibility.selectionTraits(isSelected: highlighted))
                    .accessibilityAction {
                        selectNode(node.id)
                    }
            }
            Spacer(minLength: 0)

            if presentation.links.count == 1, let link = presentation.links.first {
                if exporting {
                    Image(systemName: "link")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                } else {
                    Button {
                        openLink(link.target)
                    } label: {
                        Image(systemName: "link")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("\(language.text("Open linked source")) · \(link.label)")
                    .accessibilityLabel("\(language.text("Open linked source")) \(link.label)")
                    .accessibilityIdentifier("pks-mind-map-node-link-\(node.id)")
                }
            } else if presentation.links.count > 1 {
                if exporting {
                    HStack(spacing: 3) {
                        Image(systemName: "link")
                        Text("\(presentation.links.count)")
                            .font(.caption2.monospacedDigit())
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .frame(height: 22)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                    .accessibilityHidden(true)
                } else {
                    Menu {
                        ForEach(Array(presentation.links.enumerated()), id: \.offset) { _, link in
                            Button {
                                openLink(link.target)
                            } label: {
                                Label(link.label, systemImage: "link")
                            }
                            .help(link.target)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "link")
                            Text("\(presentation.links.count)")
                                .font(.caption2.monospacedDigit())
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .frame(height: 22)
                        .background(Color.primary.opacity(0.055), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .help(language.text("Open linked source"))
                    .accessibilityLabel("\(language.text("Open linked source")) \(presentation.links.count)")
                    .accessibilityIdentifier("pks-mind-map-node-link-\(node.id)")
                }
            }
        }
        .padding(.horizontal, MindMapNodeCardMetrics.horizontalPadding)
        .padding(.vertical, MindMapNodeCardMetrics.verticalPadding)
        .background(
            RoundedRectangle(cornerRadius: cardRadius)
                .fill(
                    highlighted ? accent.opacity(scheme == .dark ? 0.32 : 0.22)
                                : mapStyle.fill(depth: node.depth, branch: branch, scheme: scheme)
                )
                .shadow(
                    color: .black.opacity(mapStyle.nodeShadowOpacity(depth: node.depth)),
                    radius: mapStyle.nodeShadowRadius,
                    y: mapStyle.nodeShadowYOffset
                )
        )
        .overlay {
            RoundedRectangle(cornerRadius: cardRadius)
                .strokeBorder(
                    highlighted
                        ? accent.opacity(0.85)
                        : mapStyle.outline(depth: node.depth, branch: branch),
                    style: StrokeStyle(
                        lineWidth: highlighted ? 1.8 : mapStyle.unselectedOutlineWidth
                    )
                )
                .allowsHitTesting(false)
        }
        .contentShape(RoundedRectangle(cornerRadius: cardRadius))
        .modifier(
            MindMapNodeDropTargetModifier(
                exporting: exporting || editingNodeID != nil || !projectionIsCurrent,
                dragPayload: MindMapNodeDragPayload(
                    canvasSessionID: dragSessionID,
                    revision: projectedRevision ?? revision,
                    nodeID: node.id
                ),
                accent: accent,
                cornerRadius: cardRadius,
                onNodeDrop: { items, location in
                    // A node move is a Markdown write: never let it race an
                    // inline title edit or a stale projection.
                    guard projectionIsCurrent, editingNodeID == nil else { return false }
                    // Only the committed drop performs Markdown work. Merely
                    // crossing candidate nodes updates local presentation state.
                    let ids = Set(nodes.map(\.id))
                    guard let payload = items.first,
                          let draggedID = payload.resolve(
                            in: ids,
                            target: node.id,
                            canvasSessionID: dragSessionID,
                            revision: revision
                          ) else {
                        return false
                    }
                    guard draggedID != node.id else { return true }

                    let sourceIsList = MindMapOutline.isListNode(
                        in: source,
                        nodeID: draggedID
                    )
                    let targetIsList = MindMapOutline.isListNode(
                        in: source,
                        nodeID: node.id
                    )
                    let placement = LeafspanMindMapDropPlacementResolver.placement(
                        sourceIsList: sourceIsList,
                        targetIsList: targetIsList,
                        locationY: Double(location.y),
                        targetHeight: Double(dropHeight)
                    )

                    guard let outcome = MindMapOutline.moveNodeSubtreeWithOutcome(
                        in: source,
                        nodeID: draggedID,
                        relativeTo: node.id,
                        placement: placement
                    ) else {
                        interchangeError = language.text(
                            "This move is not valid here. Choose a different destination or edit the Markdown directly."
                        )
                        return false
                    }
                    if placement == .child { collapsed.remove(node.id) }
                    // The writer reports the moved node's new line index; the
                    // projection of exactly this source selects it directly.
                    replaceSource(
                        with: outcome.source,
                        action: .move,
                        selectionAfter: .set(outcome.movedNodeID),
                        expecting: MindMapExpectedRebase(
                            source: outcome.source,
                            pendingNodeID: draggedID,
                            nodeID: outcome.movedNodeID
                        )
                    )
                    // Keep the original projected ID until the revision task
                    // rebases it to the moved node's new line index.
                    selectedID = draggedID
                    requestCanvasFocus()
                    return true
                },
                onExternalDrop: { providers in
                    if handlePDFCitationDrop(providers, onto: node.id) { return true }
                    return handleWorkspaceFileDrop(providers, onto: node.id)
                }
            )
        )
        .contextMenu {
            let availability = MindMapOutline.actionAvailability(in: source, nodeID: node.id)
            Button(language.text("Add Child"), systemImage: "plus") {
                // This targets the clicked node, so finish any open edit first
                // instead of letting "save and continue" anchor on the edited node.
                guard commitInlineEditBeforeRetargeting() else { return }
                selectedID = node.id
                _ = performShortcut(.addChild)
            }
            .disabled(!projectionReady || !projectionBelongsToSelectedDocument)
            .accessibilityIdentifier("pks-mind-map-context-add-child")
            Button(language.text("Add Sibling"), systemImage: "plus.square.on.square") {
                guard commitInlineEditBeforeRetargeting() else { return }
                selectedID = node.id
                _ = performShortcut(.addSibling)
            }
            .disabled(!projectionReady || !projectionBelongsToSelectedDocument)
            .accessibilityIdentifier("pks-mind-map-context-add-sibling")
            Divider()
            Button(language.text("Rename node"), systemImage: "pencil") {
                // Same guarded flow as double-click: a failed save keeps the
                // current editor (and any pending placeholder rollback) intact.
                guard editingNodeID != node.id else { return }
                guard commitInlineEditBeforeRetargeting() else { return }
                selectedID = node.id
                beginRename()
            }
            Button(language.text("Move Up"), systemImage: "arrow.up") {
                selectedID = node.id
                _ = performShortcut(.moveUp)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(editingNodeID != nil || !availability.canMoveUp)
            .accessibilityIdentifier("pks-mind-map-context-move-up")
            Button(language.text("Move Down"), systemImage: "arrow.down") {
                selectedID = node.id
                _ = performShortcut(.moveDown)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(editingNodeID != nil || !availability.canMoveDown)
            .accessibilityIdentifier("pks-mind-map-context-move-down")
            Divider()
            Button(language.text("Promote node"), systemImage: "arrow.left") {
                selectedID = node.id
                _ = performShortcut(.promote)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(editingNodeID != nil || !availability.canPromote)
            .accessibilityIdentifier("pks-mind-map-context-promote")
            Button(language.text("Make child of previous sibling"), systemImage: "arrow.right") {
                selectedID = node.id
                shiftSelected(deeper: true)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(editingNodeID != nil || !availability.canDemote)
            .accessibilityIdentifier("pks-mind-map-context-demote")
            Button(language.text("Toggle branch"),
                   systemImage: collapsed.contains(node.id) ? "chevron.right" : "chevron.down") {
                selectedID = node.id
                _ = performShortcut(.toggleBranch)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(editingNodeID != nil || !hasChildren)
            .accessibilityIdentifier("pks-mind-map-context-toggle-branch")
            Divider()
            if let task = MindMapTaskNode.parse(node.title) {
                Button(language.text("Toggle task completion"),
                       systemImage: task.checked ? "checkmark.circle.fill" : "circle") {
                    selectedID = node.id
                    _ = performShortcut(.toggleTask)
                    restoreCanvasFocusAfterMenu()
                }
                .disabled(editingNodeID != nil)
                .accessibilityIdentifier("pks-mind-map-context-toggle-task")
            }
            Divider()
            Button(language.text("Bold node title"), systemImage: "bold") {
                toggleTitleEmphasis(nodeID: node.id, marker: "**")
            }
            Button(language.text("Italic node title"), systemImage: "italic") {
                toggleTitleEmphasis(nodeID: node.id, marker: "*")
            }
            Divider()
            Button(language.text("Link Note"), systemImage: "doc.text") {
                selectedID = node.id
                connectNote(node.id)
            }
            .accessibilityIdentifier("pks-mind-map-context-link-note")
            Button(language.text("Link Section"), systemImage: "text.badge.plus") {
                selectedID = node.id
                connectSection(node.id)
            }
            .accessibilityIdentifier("pks-mind-map-context-link-section")
            Button(language.text("Create Linked Note"), systemImage: "doc.badge.plus") {
                selectedID = node.id
                createLinkedNote(node.id)
                restoreCanvasFocusAfterMenu()
            }
            .accessibilityIdentifier("pks-mind-map-context-create-linked-note")
            Button(language.text("Show in Markdown"), systemImage: "text.cursor") {
                selectedID = node.id
                revealSource(node.id)
            }
            .disabled(editingNodeID != nil)
            Divider()
            Button(language.text("Delete Leaf"), systemImage: "trash") {
                selectedID = node.id
                _ = performShortcut(.deleteLeaf)
                restoreCanvasFocusAfterMenu()
            }
            .disabled(editingNodeID != nil || !availability.canDeleteLeaf)
            .accessibilityIdentifier("pks-mind-map-context-delete-leaf")
            Button(language.text("Delete Branch"), systemImage: "trash.slash", role: .destructive) {
                selectedID = node.id
                branchDeleteCandidate = MindMapBranchDeleteCandidate(
                    nodeID: node.id, source: source, revision: revision
                )
            }
            .disabled(editingNodeID != nil ||
                      MindMapOutline.deleteNodeSubtree(in: source, nodeID: node.id) == nil)
            .accessibilityIdentifier("pks-mind-map-context-delete-branch")
        }
        // The double-tap must be declared first; otherwise the single tap
        // recognizes the first click and the rename gesture never fires.
        .onTapGesture(count: 2) {
            guard editingNodeID != node.id else { return }
            if editingNodeID != nil {
                finishRename(save: true)
                guard editingNodeID == nil else { return }
            }
            selectedID = node.id
            beginRename()
        }
        .onTapGesture {
            selectNode(node.id)
        }
    }

    @discardableResult
    private func toggleTitleEmphasis(nodeID: Int, marker: String) -> Bool {
        guard projectionIsCurrent,
              editingNodeID == nil,
              let node = nodes.first(where: { $0.id == nodeID }),
              let updated = MindMapOutline.rename(
                in: source, nodeID: nodeID,
                to: MindMapTitleEmphasis.toggle(node.title, marker: marker),
                cachedNodes: nodes, cachedLineStartOffsets: lineStartOffsets
              ) else { return false }
        replaceSource(
            with: updated,
            selectionAfter: .set(nodeID),
            expecting: MindMapExpectedRebase(source: updated, pendingNodeID: nodeID, nodeID: nodeID)
        )
        selectedID = nodeID
        requestCanvasFocus()
        return true
    }

    @discardableResult
    private func addChild(allowsRootFallback: Bool = true) -> Bool {
        guard projectionIsCurrent,
              let id = MindMapNodeCreationAnchor.resolve(
                selectedID: selectedID,
                nodeIDs: Set(nodes.map(\.id)),
                rootID: nodes.first?.id,
                allowsRootFallback: allowsRootFallback
              ) else { return false }
        guard let outcome = MindMapOutline.addChildWithOutcome(
            in: source, parentID: id, cachedNodes: nodes,
            cachedLineStartOffsets: lineStartOffsets
        ) else {
            interchangeError = language.text(
                "Cannot add a node here without changing attached Markdown. Use the editor."
            )
            return false
        }
        // Open the parent and every collapsed ancestor so the new card (and its
        // inline editor) exists. The projection task rebuilds the layout.
        let expanded = MindMapEditingReveal.collapsedIDsToExpand(
            revealing: id, includingNode: true, in: nodes, collapsed: collapsed
        )
        if !expanded.isEmpty {
            collapsed.subtract(expanded)
            suppressNextCollapsedReveal = true
        }
        pendingCreationUndoSource = source
        pendingCreationUndoSelectionID = selectedID
        pendingCreationUndoAction = .addChild
        startEditingNode(
            outcome.nodeID, title: "New idea", pendingCreationSource: outcome.source,
            revealing: id
        )
        replaceSource(
            with: outcome.source,
            selectionAfter: .set(outcome.nodeID),
            registerUndo: false,
            expecting: MindMapExpectedRebase(
                source: outcome.source, pendingNodeID: outcome.nodeID, nodeID: outcome.nodeID
            )
        )
        return true
    }

    @discardableResult
    private func addSibling(allowsRootFallback: Bool = true) -> Bool {
        guard projectionIsCurrent,
              let id = MindMapNodeCreationAnchor.resolve(
                selectedID: selectedID,
                nodeIDs: Set(nodes.map(\.id)),
                rootID: nodes.first?.id,
                allowsRootFallback: allowsRootFallback
              ) else { return false }
        guard let outcome = MindMapOutline.addSiblingWithOutcome(
            in: source, nodeID: id, cachedNodes: nodes,
            cachedLineStartOffsets: lineStartOffsets
        ) else {
            interchangeError = language.text(
                "Cannot add a node here without changing attached Markdown. Use the editor."
            )
            return false
        }
        // A sibling is hidden when any ancestor of its anchor is collapsed.
        let expanded = MindMapEditingReveal.collapsedIDsToExpand(
            revealing: id, includingNode: false, in: nodes, collapsed: collapsed
        )
        if !expanded.isEmpty {
            collapsed.subtract(expanded)
            suppressNextCollapsedReveal = true
        }
        pendingCreationUndoSource = source
        pendingCreationUndoSelectionID = selectedID
        pendingCreationUndoAction = .addSibling
        startEditingNode(
            outcome.nodeID, title: "New idea", pendingCreationSource: outcome.source,
            revealing: id
        )
        replaceSource(
            with: outcome.source,
            selectionAfter: .set(outcome.nodeID),
            registerUndo: false,
            expecting: MindMapExpectedRebase(
                source: outcome.source, pendingNodeID: outcome.nodeID, nodeID: outcome.nodeID
            )
        )
        return true
    }

    private func deleteSelectedLeaf() {
        guard let id = selectedID,
              let updated = MindMapOutline.deleteLeaf(in: source, nodeID: id) else { return }
        replaceSource(
            with: updated,
            action: .deleteNode,
            selectionAfter: .set(nil)
        )
        selectedID = nil
    }

    private func exportMindNode() {
        let sourcePanel = NSOpenPanel()
        sourcePanel.title = language.text("Choose a MindNode Template")
        sourcePanel.message = language.text("A real MindNode document is needed to preserve native package structure. Verified package versions 7 and 9 are supported; the template remains unchanged.")
        sourcePanel.canChooseDirectories = true
        sourcePanel.canChooseFiles = true
        sourcePanel.allowsMultipleSelection = false
        guard sourcePanel.runModal() == .OK, let template = sourcePanel.url else { return }

        do {
            try withSecurityScopedAccess(to: template) {
                let savePanel = NSSavePanel()
                savePanel.title = language.text("Export Native MindNode")
                savePanel.directoryURL = template.deletingLastPathComponent()
                savePanel.nameFieldStringValue = "Mind Map.mindnode"
                savePanel.allowedContentTypes = [UTType(filenameExtension: "mindnode", conformingTo: .package) ?? .package]
                guard savePanel.runModal() == .OK, let destination = savePanel.url else { return }
                try withSecurityScopedAccess(to: destination) {
                    try MindNodePackage.exportOutline(source, usingTemplate: template, to: destination)
                }
                interchangeError = language.text("New MindNode package exported. The original template and Markdown were not changed.")
            }
        } catch {
            interchangeError = error.localizedDescription
        }
    }

    private func exportOPML() {
        do {
            let data = try MindMapInterchange.exportOPML(source)
            let panel = NSSavePanel()
            panel.title = language.text("Export for MindNode (OPML)")
            panel.allowedContentTypes = [UTType(filenameExtension: "opml") ?? .xml]
            panel.nameFieldStringValue = "Mind Map.opml"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try withSecurityScopedAccess(to: url) {
                try data.write(to: url, options: .atomic)
            }
        } catch {
            interchangeError = error.localizedDescription
        }
    }

    /// One canonical static view tree feeds PNG and PDF so the two export
    /// formats cannot drift in node styling, connector geometry, or canvas fill.
    private func exportCanvasContent(_ layout: MindMapLayoutSnapshot) -> some View {
        spatialCanvas(layout, exporting: true)
            .background {
                canvasBackground.overlay(
                    Color.primary.opacity(mapStyle.canvasBackgroundOpacity)
                )
            }
            .environment(\.colorScheme, colorScheme)
            .frame(width: layout.size.width, height: layout.size.height)
    }

    /// Export the current visible map, not a cropped viewport screenshot.
    /// Reuse the spatial layout, preserve collapsed branches, and adapt PNG
    /// resolution to a bounded raster budget without modifying the source.
    private func exportPNG() {
        guard !nodes.isEmpty, projectionIsCurrent, !isLayoutRebuilding, !isExportingMap else { return }
        let layout = mapLayout
        let size = layout.size
        guard let renderScale = MindMapExportBudget.recommendedPNGScale(size: size) else {
            interchangeError = language.text("This map is too large for a single PNG. Try PDF.")
            return
        }

        let panel = NSSavePanel()
        panel.title = language.text("Export Mind Map")
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Mind Map.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        exportStatusDismissTask?.cancel()
        isExportingMap = true
        exportStatusMessage = language.text("Rendering PNG…")
        exportTask = Task { @MainActor in
            // Give SwiftUI one committed frame to display progress before
            // synchronous rasterization starts.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else {
                isExportingMap = false
                exportStatusMessage = nil
                return
            }

            let content = exportCanvasContent(layout)
            let renderer = ImageRenderer(content: content)
            renderer.scale = renderScale
            renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
            renderer.isOpaque = true

            guard let image = renderer.cgImage else {
                isExportingMap = false
                exportStatusMessage = nil
                interchangeError = language.text("Cannot render this mind map as an image.")
                return
            }
            guard !Task.isCancelled else {
                isExportingMap = false
                exportStatusMessage = nil
                return
            }

            exportStatusMessage = language.text("Encoding PNG…")
            let pngData = await Task.detached(priority: .userInitiated) {
                Self.encodePNG(image)
            }.value
            guard let pngData else {
                isExportingMap = false
                exportStatusMessage = nil
                interchangeError = language.text("Cannot render this mind map as an image.")
                return
            }
            guard !Task.isCancelled else {
                isExportingMap = false
                exportStatusMessage = nil
                return
            }

            exportStatusMessage = language.text("Saving PNG…")
            do {
                try await Task.detached(priority: .utility) {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer {
                        if accessed {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    try pngData.write(to: url, options: .atomic)
                }.value
                isExportingMap = false
                exportStatusMessage = language.text("PNG exported")
                exportStatusDismissTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    exportStatusMessage = nil
                }
            } catch {
                isExportingMap = false
                exportStatusMessage = nil
                interchangeError = error.localizedDescription
            }
        }
    }

    private func exportPDF() {
        guard !nodes.isEmpty, projectionIsCurrent, !isLayoutRebuilding, !isExportingMap else { return }
        let layout = mapLayout
        let size = layout.size
        let panel = NSSavePanel()
        panel.title = language.text("Export Mind Map")
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Mind Map.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        exportStatusDismissTask?.cancel()
        isExportingMap = true
        exportStatusMessage = language.text("Rendering PDF…")
        exportTask = Task { @MainActor in
            // Let SwiftUI commit the progress indicator before rendering.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else {
                isExportingMap = false
                exportStatusMessage = nil
                return
            }

            let renderer = ImageRenderer(content: exportCanvasContent(layout))
            renderer.scale = 1
            renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
            renderer.isOpaque = true

            // Draw the same SwiftUI render commands used by PNG directly into a
            // PDF CGContext. NSHostingView.dataWithPDF omits Canvas and shape
            // layers for this off-screen view, leaving only text in the PDF.
            let output = NSMutableData()
            guard let consumer = CGDataConsumer(data: output as CFMutableData) else {
                isExportingMap = false
                exportStatusMessage = nil
                interchangeError = language.text("Cannot render this mind map as a PDF.")
                return
            }
            var mediaBox = CGRect(origin: .zero, size: size)
            guard let pdfContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
                isExportingMap = false
                exportStatusMessage = nil
                interchangeError = language.text("Cannot render this mind map as a PDF.")
                return
            }
            pdfContext.beginPDFPage(nil)
            renderer.render(rasterizationScale: 1) { _, draw in
                draw(pdfContext)
            }
            pdfContext.endPDFPage()
            pdfContext.closePDF()

            let data = output as Data
            guard !data.isEmpty else {
                isExportingMap = false
                exportStatusMessage = nil
                interchangeError = language.text("Cannot render this mind map as a PDF.")
                return
            }
            guard !Task.isCancelled else {
                isExportingMap = false
                exportStatusMessage = nil
                return
            }

            exportStatusMessage = language.text("Saving PDF…")
            do {
                try await Task.detached(priority: .utility) {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer {
                        if accessed {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    try data.write(to: url, options: .atomic)
                }.value
                isExportingMap = false
                exportStatusMessage = language.text("PDF exported")
                exportStatusDismissTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    exportStatusMessage = nil
                }
            } catch {
                isExportingMap = false
                exportStatusMessage = nil
                interchangeError = error.localizedDescription
            }
        }
    }

    private nonisolated static func encodePNG(_ image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    @ViewBuilder
    private var exportStatusOverlay: some View {
        if let message = exportStatusMessage {
            HStack(spacing: 8) {
                if isExportingMap {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                Text(message)
                    .font(.caption)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .padding(14)
            .accessibilityIdentifier("pks-mind-map-export-status")
        }
    }

    private func withSecurityScopedAccess<T>(
        to url: URL,
        perform operation: () throws -> T
    ) rethrows -> T {
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try operation()
    }

    private func clampedZoom(_ value: CGFloat) -> CGFloat {
        min(2.50, max(0.0001, value))
    }

    /// Commit the live pinch transform and any pan delta accumulated during
    /// that gesture exactly once. Rebasing the active drag prevents its later
    /// onEnded callback from applying the same movement a second time.
    private func commitLivePinch() {
        guard let baseZoom = gestureBaseZoom else { return }
        let finalZoom = liveViewportZoom
        let finalOffset = MindMapViewportGeometry.offsetPreservingAnchor(
            gestureBaseOffset ?? viewportOffset,
            from: max(0.0001, baseZoom),
            to: finalZoom,
            anchor: CGPoint(
                x: livePinchAnchor.x * viewportSize.width,
                y: livePinchAnchor.y * viewportSize.height
            ),
            viewport: viewportSize
        )
        let pan = scaledTransientPan
        viewportOffset = CGSize(
            width: finalOffset.width + pan.width,
            height: finalOffset.height + pan.height
        )
        zoom = finalZoom
        dragRebaseTranslation = canvasDrag
        wheelPanCommitTask?.cancel()
        wheelPanCommitTask = nil
        wheelPan = .zero
        wheelPanCommitGeneration &+= 1
        gestureBaseZoom = nil
        gestureBaseOffset = nil
        livePinchScale = 1.0
        livePinchAnchor = .center
    }

    private func zoomAboutCenter(to nextZoom: CGFloat) {
        commitLivePinch()
        commitWheelPan()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            viewportOffset = MindMapViewportGeometry.offsetPreservingAnchor(
                viewportOffset,
                from: zoom,
                to: nextZoom,
                anchor: CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2),
                viewport: viewportSize
            )
            zoom = nextZoom
        }
    }

    private func centerSelectedNode() {
        guard let selectedID,
              let position = mapLayout.placements.first(where: { $0.id == selectedID }) else { return }
        commitLivePinch()
        commitWheelPan()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            viewportOffset = MindMapViewportGeometry.centeredOffset(
                for: position.center, mapSize: mapLayout.size, zoom: zoom
            )
        }
    }

    @MainActor

private struct MindMapLayoutCacheKey: Hashable, Sendable {
    let nodesDigest: UInt64
    let nodeCount: Int
    let collapsedDigest: UInt64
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
        self.density = density
        self.style = style
    }
}

private struct MindMapLayoutCacheEntry: Sendable {
    let visible: [MindMapNode]
    let layout: MindMapLayoutSnapshot
}

private final class SharedMindMapLayoutCache: @unchecked Sendable {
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

    private func rebuildVisibleLayout(animated: Bool = false) async {
        let inputNodes = nodes
        let inputPresentations = nodePresentations
        let collapsedIDs = collapsed
        let density = layoutDensity
        let style = mapStyle
        layoutGeneration &+= 1
        let generation = layoutGeneration

        let cacheKey = MindMapLayoutCacheKey(
            nodes: inputNodes,
            collapsed: collapsedIDs,
            density: density,
            style: style
        )
        if inputPresentations.isEmpty,
           let cached = SharedMindMapLayoutCache.shared.value(for: cacheKey) {
            visible = cached.visible
            mapLayout = cached.layout
            mapContentVersion &+= 1
            isLayoutRebuilding = false
            return
        }

        isLayoutRebuilding = true

        let worker = Task.detached(priority: .userInitiated) {
            let filtered = LeafspanMindMapProjection.visibleNodes(
                in: inputNodes,
                collapsed: collapsedIDs
            )
            let layout = MindMapSpatialLayout.layout(
                filtered,
                density: density,
                style: style,
                presentations: inputPresentations
            )
            if inputPresentations.isEmpty {
                SharedMindMapLayoutCache.shared.store(
                    MindMapLayoutCacheEntry(visible: filtered, layout: layout),
                    for: cacheKey
                )
            }
            return (filtered, layout)
        }
        let (filtered, layout) = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, generation == layoutGeneration else { return }

        if animated {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                visible = filtered
                mapLayout = layout
                mapContentVersion &+= 1
                isLayoutRebuilding = false
            }
        } else {
            visible = filtered
            mapLayout = layout
            mapContentVersion &+= 1
            isLayoutRebuilding = false
        }
    }

    private func rebaseLiveDragIfNeeded(_ translation: CGSize) {
        let delta = CGSize(
            width: translation.width - dragRebaseTranslation.width,
            height: translation.height - dragRebaseTranslation.height
        )
        guard max(abs(delta.width), abs(delta.height)) >= Self.livePanRebaseThreshold else {
            return
        }

        let scaledDelta = scaledPanDelta(delta)
        viewportOffset.width += scaledDelta.width
        viewportOffset.height += scaledDelta.height
        if gestureBaseZoom != nil {
            gestureBaseOffset?.width += scaledDelta.width
            gestureBaseOffset?.height += scaledDelta.height
        }
        dragRebaseTranslation = translation
    }

    private func handleWheelPan(_ delta: CGSize) {
        guard delta.width.isFinite, delta.height.isFinite, delta != .zero else { return }
        wheelPan.width += delta.width
        wheelPan.height += delta.height

        if max(abs(wheelPan.width), abs(wheelPan.height)) >= Self.livePanRebaseThreshold {
            commitWheelPan()
            return
        }

        wheelPanCommitGeneration &+= 1
        let generation = wheelPanCommitGeneration
        wheelPanCommitTask?.cancel()
        wheelPanCommitTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(140)) }
            catch { return }
            guard !Task.isCancelled, generation == wheelPanCommitGeneration else { return }
            wheelPanCommitTask = nil
            commitWheelPan()
        }
    }

    private func restorePresentationIfNeeded() {
        guard restoredPresentationIdentity != presentationIdentity else { return }
        let previousCollapsed = collapsed
        defer {
            // The projection task rebuilds the layout for the restored note.
            // Do not re-lay out (or recentre) the previous note's nodes with
            // the next note's collapsed set from onChange(of: collapsed).
            if collapsed != previousCollapsed { suppressNextCollapsedReveal = true }
        }
        restoredPresentationIdentity = presentationIdentity
        restoredPresentationRevision = nil
        restoredViewport = false
        didInitializeViewport = false
        collapsed = []

        guard let snapshot = presentationStore.snapshot(for: presentationIdentity) else { return }
        zoom = snapshot.zoom
        viewportOffset = snapshot.viewportOffset
        restoredViewport = true
        didInitializeViewport = true
        if snapshot.revision == revision {
            collapsed = snapshot.collapsedNodeIDs
            restoredPresentationRevision = snapshot.revision
        }
    }

    private func persistPresentation() {
        persistPresentation(identity: presentationIdentity, revision: revision)
    }

    private func persistPresentation(identity: String, revision: UInt64) {
        guard !identity.isEmpty else { return }
        commitLivePinch()
        commitWheelPan()
        presentationStore.save(
            identity: identity,
            revision: revision,
            zoom: zoom,
            viewportOffset: viewportOffset,
            collapsedNodeIDs: collapsed
        )
    }

    private func commitWheelPan() {
        wheelPanCommitTask?.cancel()
        wheelPanCommitTask = nil
        guard wheelPan != .zero else { return }
        let committedPan = scaledPanDelta(wheelPan)
        viewportOffset.width += committedPan.width
        viewportOffset.height += committedPan.height
        if gestureBaseZoom != nil {
            gestureBaseOffset?.width += committedPan.width
            gestureBaseOffset?.height += committedPan.height
        }
        wheelPan = .zero
        wheelPanCommitGeneration &+= 1
    }

    /// Keep every node expanded on open and anchor the initial viewport on the root.
    /// Off-screen descendants remain in the full Markdown-backed layout and are reachable by pan/zoom.
    private func focusOnRoot(viewport: CGSize) -> Bool {
        guard let visibleRoot = mapLayout.placements.first(where: { $0.parentID == nil }),
              viewport.width > 0, viewport.height > 0 else { return false }
        commitLivePinch()
        commitWheelPan()
        // Prefer a root + first-level overview when it remains readable. A
        // very wide first level (for example, dozens of branches) would force
        // every card below the readable zoom floor, so keep the root at 1× in
        // that case and let pan/zoom reveal descendants progressively.
        let firstLevelPlacements = mapLayout.placements.filter {
            $0.parentID == visibleRoot.id
        }
        let branchOverview = MindMapViewportGeometry.initialRootViewport(
            root: visibleRoot,
            visiblePlacements: firstLevelPlacements,
            mapSize: mapLayout.size,
            viewport: viewport
        )
        let initial = branchOverview.zoom >= MindMapViewportGeometry.minimumInitialZoom
            ? branchOverview
            : MindMapViewportGeometry.initialRootViewport(
                root: visibleRoot,
                visiblePlacements: [],
                mapSize: mapLayout.size,
                viewport: viewport
            )
        zoom = initial.zoom
        viewportOffset = initial.offset
        return true
    }

    private func fitToContent(viewport: CGSize) -> Bool {
        commitLivePinch()
        commitWheelPan()
        guard let fitted = MindMapViewportGeometry.fittingViewport(
            placements: mapLayout.placements,
            mapSize: mapLayout.size,
            viewport: viewport
        ) else { return false }
        zoom = fitted.zoom
        viewportOffset = fitted.offset
        return true
    }

    private func focusNodeAtOverviewPoint(
        _ screenPoint: CGPoint,
        layout: MindMapLayoutSnapshot,
        viewport: CGSize,
        requireHitRadius: Bool = true
    ) {
        let offset = liveViewportOffset
        guard let mapPoint = MindMapViewportGeometry.mapPoint(
            fromScreenPoint: screenPoint,
            mapSize: layout.size,
            viewport: viewport,
            offset: offset,
            zoom: liveViewportZoom
        ) else { return }

        let nearest = layout.placements.min { lhs, rhs in
            let leftX = lhs.center.x - mapPoint.x
            let leftY = lhs.center.y - mapPoint.y
            let rightX = rhs.center.x - mapPoint.x
            let rightY = rhs.center.y - mapPoint.y
            return leftX * leftX + leftY * leftY < rightX * rightX + rightY * rightY
        }
        guard let nearest else { return }

        if requireHitRadius {
            let deltaX = nearest.center.x - mapPoint.x
            let deltaY = nearest.center.y - mapPoint.y
            let hitRadius = max(nearest.size.width, nearest.size.height) * 0.9
            guard deltaX * deltaX + deltaY * deltaY <= hitRadius * hitRadius else { return }
        }
        // Never move the selection away from an open inline edit.
        if editingNodeID != nil {
            finishRename(save: true)
            guard editingNodeID == nil else { return }
        }

        let nextZoom = min(1.25, max(0.72, liveViewportZoom * 1.8))
        commitLivePinch()
        commitWheelPan()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            selectedID = nearest.id
            zoom = nextZoom
            viewportOffset = MindMapViewportGeometry.centeredOffset(
                for: nearest.center, mapSize: layout.size, zoom: nextZoom
            )
        }
        requestCanvasFocus()
    }

    private func beginRename() {
        // Starting a second edit would drop the first one's placeholder rollback.
        guard projectionIsCurrent, editingNodeID == nil,
              let node = nodes.first(where: { $0.id == selectedID }) else { return }
        // A node selected from the Markdown editor may sit in a collapsed branch.
        let expanded = MindMapEditingReveal.collapsedIDsToExpand(
            revealing: node.id, includingNode: false, in: nodes, collapsed: collapsed
        )
        if !expanded.isEmpty {
            collapsed.subtract(expanded)
        }
        startEditingNode(node.id, title: MindMapTaskNode.titleForEditing(
            MindMapOutline.titleForInlineEditing(node.title)
        ))
    }

    private func startEditingNode(
        _ id: Int, title: String, pendingCreationSource: String? = nil,
        revealing anchorID: Int? = nil
    ) {
        selectedID = id
        renameTitle = title
        editingNodeID = id
        editingCreatedNodeID = pendingCreationSource == nil ? nil : id
        createdNodeDraftSnapshot = pendingCreationSource
        focusedTitleEditorNodeID = nil
        canvasFocused = false
        titleEditorFocused = false
        prepareInteractiveEditing(revealing: anchorID ?? id)
        // If the field cannot mount promptly (its card may wait for the next
        // projection/layout), keep focus on the canvas so Escape can cancel.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard editingNodeID == id, !titleEditorFocused else { return }
            canvasFocused = true
        }
    }

    /// Overview rendering draws no node cards, so an inline title field could
    /// never mount there. Leave overview and, below the interactive zoom floor,
    /// zoom in around the edit anchor (an ID in the current projection).
    private func prepareInteractiveEditing(revealing anchorID: Int) {
        overviewRenderingActive = false
        guard liveViewportZoom < MindMapViewportRenderingPolicy.minimumInteractiveNodeZoom else {
            return
        }
        commitLivePinch()
        commitWheelPan()
        let nextZoom = clampedZoom(
            MindMapViewportRenderingPolicy.minimumInteractiveNodeZoom + Self.overviewExitZoomMargin
        )
        guard let placement = mapLayout.placements.first(where: { $0.id == anchorID }) else {
            zoomAboutCenter(to: nextZoom)
            return
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            zoom = nextZoom
            viewportOffset = MindMapViewportGeometry.centeredOffset(
                for: placement.center, mapSize: mapLayout.size, zoom: nextZoom
            )
        }
    }

    private func syncMarkdownCaretFromMap(_ nodeID: Int) {
        guard hidesNodeDetails, projectionIsCurrent,
              let textView = activeMarkdownTextView(),
              textView.isEditable, !textView.isFieldEditor,
              textView.string == source else { return }
        let selection = textView.selectedRange()
        guard selection.location != NSNotFound,
              MindMapOutline.nodeID(
                atUTF16Offset: selection.location,
                lineStartOffsets: lineStartOffsets,
                nodes: nodes
              ) != nodeID,
              let caret = MindMapOutline.caretRange(
                atNodeID: nodeID, lineStartOffsets: lineStartOffsets
              ) else { return }
        // Keep keyboard focus on the map; update only the editor's insertion point.
        textView.setSelectedRange(caret)
        textView.scrollRangeToVisible(caret)
    }

    private func syncSelectedNodeFromMarkdownEditor(_ textView: NSTextView?) {
        // The selection is the anchor of an open inline edit; leave it alone.
        guard editingNodeID == nil, hidesNodeDetails, projectionIsCurrent,
              let textView, textView.isEditable, !textView.isFieldEditor,
              let window = textView.window,
              window === NSApp.keyWindow,
              window.firstResponder === textView,
              textView.string == source else { return }
        let selection = textView.selectedRange()
        guard selection.location != NSNotFound,
              let nodeID = MindMapOutline.nodeID(
                atUTF16Offset: selection.location,
                lineStartOffsets: lineStartOffsets,
                nodes: nodes
              ),
              selectedID != nodeID else { return }
        selectedID = nodeID
    }

    private func finishRename(save: Bool, restoresCanvasFocus: Bool = true) {
        guard let id = editingNodeID else { return }
        if save {
            guard projectionIsCurrent else { return }
            let trimmedTitle = renameTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTitle.isEmpty, !renameTitle.contains("\n"), !renameTitle.contains("\r") else {
                interchangeError = language.text("Enter a nonempty, single-line node title.")
                return
            }
            // Invalid titles stay in the inline editor instead of silently
            // committing the placeholder/original text.
            guard let node = nodes.first(where: { $0.id == id }),
                  let markdownTitle = MindMapTaskNode.replacingTitle(
                    renameTitle, in: MindMapOutline.titleForInlineEditing(node.title)
                  ),
                  let updated = MindMapOutline.renameInlineTitle(
                    in: source, nodeID: id, to: markdownTitle,
                    cachedNodes: nodes, cachedLineStartOffsets: lineStartOffsets
                  ) else {
                interchangeError = language.text("Enter a nonempty, single-line node title.")
                return
            }
            interchangeError = nil
            // The edited node stays the anchor for save-and-continue
            // (Tab/Return), whatever else moved the selection meanwhile.
            selectedID = id
            // A rename keeps the line index; record it so a duplicated title
            // cannot lose the selection when the projection is rebased.
            if editingCreatedNodeID == id,
               let beforeSource = pendingCreationUndoSource {
                registerMindMapUndo(
                    beforeSource: beforeSource,
                    afterSource: updated,
                    beforeSelectionID: pendingCreationUndoSelectionID,
                    afterSelectionID: id,
                    action: pendingCreationUndoAction ?? .addChild
                )
                replaceSource(
                    with: updated,
                    selectionAfter: .set(id),
                    registerUndo: false,
                    expecting: MindMapExpectedRebase(source: updated, pendingNodeID: id, nodeID: id)
                )
            } else {
                replaceSource(
                    with: updated,
                    action: .rename,
                    selectionAfter: .set(id),
                    expecting: MindMapExpectedRebase(source: updated, pendingNodeID: id, nodeID: id)
                )
            }
        } else {
            // Escape cancels the active edit and any create commands queued
            // against that edit; never replay them against a fallback selection.
            pendingNodeCreationCommands.removeAll()
            shouldCommitInlineEditForPendingNodeCreation = false
            discardPendingCreationIfUnchanged()
        }
        editingNodeID = nil
        editingCreatedNodeID = nil
        createdNodeDraftSnapshot = nil
        pendingCreationUndoSource = nil
        pendingCreationUndoSelectionID = nil
        pendingCreationUndoAction = nil
        shouldCommitInlineEditForPendingNodeCreation = false
        titleEditorFocused = false
        canvasFocused = false
        Task { @MainActor in
            await Task.yield()
            if restoresCanvasFocus { canvasFocused = true }
            drainPendingNodeCreationCommands()
        }
    }

    /// Leaving the inline field (sidebar, Markdown editor, another control)
    /// commits a rename of an existing node, as a standard text field does,
    /// so an in-place document switch cannot silently drop it. A new
    /// placeholder keeps its explicit Return/Escape flow, and focus is not
    /// pulled back to the canvas.
    private func commitExistingRenameAfterFocusLoss() {
        guard let id = editingNodeID,
              focusedTitleEditorNodeID == id,
              editingCreatedNodeID == nil,
              projectionIsCurrent,
              validateSource(revision, source) else { return }
        focusedTitleEditorNodeID = nil
        let trimmedTitle = renameTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty,
              !renameTitle.contains("\n"),
              !renameTitle.contains("\r") else { return }
        finishRename(save: true, restoresCanvasFocus: false)
    }

    private func discardPendingCreationIfUnchanged() {
        // The old canvas can disappear after NotesModel has switched identities.
        // Never roll its placeholder back into the new document, even if the
        // new note happens to contain identical Markdown.
        guard isDocumentCurrent() else {
            editingCreatedNodeID = nil
            createdNodeDraftSnapshot = nil
            pendingCreationUndoSource = nil
            pendingCreationUndoSelectionID = nil
            pendingCreationUndoAction = nil
            return
        }
        guard let id = editingCreatedNodeID,
              let snapshot = createdNodeDraftSnapshot,
              let restored = MindMapPendingCreation.rollback(
                in: source, expected: snapshot, nodeID: id
              ) else {
            pendingCreationUndoSource = nil
            pendingCreationUndoSelectionID = nil
            pendingCreationUndoAction = nil
            return
        }
        let parentFallbackID = LeafspanMindMapProjection.parentByID(in: nodes)[id]
        replaceSource(with: restored, registerUndo: false)
        if let parentFallbackID, nodes.contains(where: { $0.id == parentFallbackID }) {
            selectedID = parentFallbackID
        } else if let currentSelectedID = selectedID,
                  currentSelectedID != id,
                  nodes.contains(where: { $0.id == currentSelectedID }) {
            selectedID = currentSelectedID
        } else {
            selectedID = nodes.first?.id
        }
        editingCreatedNodeID = nil
        createdNodeDraftSnapshot = nil
        pendingCreationUndoSource = nil
        pendingCreationUndoSelectionID = nil
        pendingCreationUndoAction = nil
    }

    private func moveSelectedSibling(_ direction: MindMapSiblingMoveDirection) -> Bool {
        guard projectionIsCurrent, editingNodeID == nil, let selectedID,
              let outcome = MindMapOutline.moveNodeToAdjacentSibling(
                in: source, nodeID: selectedID, direction: direction
              ) else { return false }
        // Keep the old projection's ID until the revision task maps it to the
        // moved line; the reported line index wins over the title diff.
        replaceSource(
            with: outcome.source,
            action: .move,
            selectionAfter: .set(outcome.movedNodeID),
            expecting: MindMapExpectedRebase(
                source: outcome.source,
                pendingNodeID: selectedID,
                nodeID: outcome.movedNodeID
            )
        )
        return true
    }

    private func shiftedSource(deeper: Bool) -> String? {
        guard let selectedID else { return nil }
        return MindMapOutline.shiftNodeSubtree(in: source, nodeID: selectedID, deeper: deeper)
    }

    private func shiftSelected(deeper: Bool) {
        // A write during an inline create would break its exact-draft rollback.
        guard projectionIsCurrent, editingNodeID == nil,
              let updated = shiftedSource(deeper: deeper) else { return }
        replaceSource(with: updated, action: deeper ? .demote : .promote)
    }
}

extension Notification.Name {
    static let pksMindMapFit = Notification.Name("PKSNotesMindMapFit")
    static let pksMindMapBold = Notification.Name("PKSNotesMindMapBold")
    static let pksMindMapItalic = Notification.Name("PKSNotesMindMapItalic")
    static let pksMindMapToggleTask = Notification.Name("PKSNotesMindMapToggleTask")
}
