import LeafspanShared
import SwiftUI
import UIKit

struct IPadMindMapSearchSummary: Equatable {
    let matches: [Int]
    let matchSet: Set<Int>
    let activeMatchID: Int?
}

@MainActor
final class IPadMindMapSession: ObservableObject {
    @Published var nodes: [LeafspanMindMapNode] = []
    @Published var layout = LeafspanMindMapLayoutGeometry(
        placements: [],
        size: CGSize(width: 560, height: 320)
    )
    @Published var collapsed: Set<Int> = []
    @Published var selectedID: Int?
    @Published var zoom: CGFloat = 1
    @Published var viewportOffset: CGSize = .zero
    @Published var didFitCurrentLayout = false
    @Published var selectedAvailability = LeafspanMindMapActionAvailability(
        canMoveUp: false,
        canMoveDown: false,
        canPromote: false,
        canDemote: false,
        canDeleteLeaf: false
    )
    @Published var canDeleteSelectedBranch = false
    @Published var dropTargetID: Int?
    @Published var showsSearchBar = false
    @Published var searchQuery = ""
    @Published var activeSearchMatchIndex: Int?
    @Published var showsMinimap = false
    @Published var pendingBranchDeletion: String?
    @Published private(set) var presentationsByID: [Int: LeafspanMindMapNodePresentation] = [:]

    let dragSessionID: String

    init(dragSessionID: String = UUID().uuidString) {
        self.dragSessionID = dragSessionID
    }

    // MARK: - Projection & Selection

    func applyProjection(
        _ projected: [LeafspanMindMapNode],
        markdown: String,
        requestedSelectionID: Int?,
        clearSelectionRequest: () -> Void
    ) {
        let oldNodes = nodes
        let oldSelectedID = selectedID
        let oldCollapsed = collapsed
        let projectedIDs = Set(projected.map(\.id))

        if oldNodes.isEmpty {
            collapsed = oldCollapsed.intersection(projectedIDs)
            selectedID = oldSelectedID.flatMap { projectedIDs.contains($0) ? $0 : nil }
        } else {
            let mapping = LeafspanMindMapProjection.lineIndexMap(from: oldNodes, to: projected)
            collapsed = Set(oldCollapsed.compactMap {
                mapping[$0] ?? (projectedIDs.contains($0) ? $0 : nil)
            })
            selectedID = oldSelectedID.flatMap {
                mapping[$0] ?? (projectedIDs.contains($0) ? $0 : nil)
            }
        }

        if let requestedID = requestedSelectionID {
            selectedID = projectedIDs.contains(requestedID) ? requestedID : projected.first?.id
            clearSelectionRequest()
        }

        nodes = projected
        rebuildPresentations(for: projected)
        reconcileSearchState()
        refreshSelectedActions(markdown: markdown)
        rebuildLayout(autoFit: true)
    }

    func selectNode(_ id: Int?, markdown: String) {
        selectedID = id
        refreshSelectedActions(markdown: markdown)
    }

    func toggleCollapse(_ id: Int) {
        if !collapsed.insert(id).inserted {
            collapsed.remove(id)
        }
        rebuildLayout(autoFit: true)
    }

    func expandAll() {
        collapsed.removeAll()
        rebuildLayout(autoFit: true)
    }

    func refreshSelectedActions(markdown: String) {
        guard let selectedID else {
            selectedAvailability = LeafspanMindMapActionAvailability(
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

    // MARK: - Search & Focus

    func searchSummary() -> IPadMindMapSearchSummary {
        let matches = LeafspanMindMapSearch.matchingNodeIDs(in: nodes, query: searchQuery)
        let activeMatchID: Int?
        if let activeSearchMatchIndex,
           activeSearchMatchIndex >= 0,
           activeSearchMatchIndex < matches.count {
            activeMatchID = matches[activeSearchMatchIndex]
        } else {
            activeMatchID = nil
        }
        return IPadMindMapSearchSummary(
            matches: matches,
            matchSet: Set(matches),
            activeMatchID: activeMatchID
        )
    }

    func toggleSearchBar() {
        showsSearchBar.toggle()
        if !showsSearchBar {
            searchQuery = ""
            activeSearchMatchIndex = nil
        }
    }

    func closeSearchBar() {
        showsSearchBar = false
        searchQuery = ""
        activeSearchMatchIndex = nil
    }

    func applySearchQueryChange(
        _ newQuery: String,
        animateFocus: (@escaping () -> Void) -> Void = { $0() }
    ) {
        let matches = LeafspanMindMapSearch.matchingNodeIDs(in: nodes, query: newQuery)
        if matches.isEmpty {
            activeSearchMatchIndex = nil
            return
        }
        activeSearchMatchIndex = 0
        focusNode(id: matches[0], animate: animateFocus)
    }

    func stepSearchMatch(
        forward: Bool,
        animateFocus: (@escaping () -> Void) -> Void = { $0() }
    ) {
        let matches = LeafspanMindMapSearch.matchingNodeIDs(in: nodes, query: searchQuery)
        guard let nextIndex = LeafspanMindMapSearch.nextMatchIndex(
            current: activeSearchMatchIndex,
            count: matches.count,
            forward: forward
        ) else {
            activeSearchMatchIndex = nil
            return
        }
        activeSearchMatchIndex = nextIndex
        focusNode(id: matches[nextIndex], animate: animateFocus)
    }

    func focusNode(
        id nodeID: Int,
        animate: (@escaping () -> Void) -> Void = { $0() }
    ) {
        let ancestors = LeafspanMindMapSearch.ancestorIDs(of: nodeID, in: nodes)
        if !collapsed.isDisjoint(with: ancestors) {
            collapsed.subtract(ancestors)
            // Keep `didFitCurrentLayout = true` so expanding collapsed ancestors during
            // search focus is not immediately overwritten by `fitIfNeeded`.
            rebuildLayout(autoFit: false)
        }
        selectedID = nodeID
        didFitCurrentLayout = true
        guard let placement = layout.placements.first(where: { $0.id == nodeID }) else {
            return
        }
        let targetZoom = max(zoom, 0.9)
        let targetOffset = LeafspanMindMapViewportGeometry.centeredOffset(
            for: placement.center,
            mapSize: layout.size,
            zoom: targetZoom
        )
        animate {
            self.zoom = self.clampedZoom(targetZoom)
            self.viewportOffset = targetOffset
        }
    }

    private func reconcileSearchState() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            activeSearchMatchIndex = nil
            return
        }
        let matches = LeafspanMindMapSearch.matchingNodeIDs(in: nodes, query: searchQuery)
        if matches.isEmpty {
            activeSearchMatchIndex = nil
        } else if let idx = activeSearchMatchIndex {
            activeSearchMatchIndex = min(max(0, idx), matches.count - 1)
        } else {
            activeSearchMatchIndex = 0
        }
    }

    // MARK: - Drag & Drop

    func dragPayload(for nodeID: Int) -> String {
        "leafspan-mindmap-node:\(dragSessionID):\(nodeID)"
    }

    func draggedNodeID(from items: [String], targetID: Int) -> Int? {
        let prefix = "leafspan-mindmap-node:\(dragSessionID):"
        guard let payload = items.first(where: { $0.hasPrefix(prefix) }),
              let nodeID = Int(payload.dropFirst(prefix.count)),
              nodeID != targetID,
              nodes.contains(where: { $0.id == nodeID }) else {
            return nil
        }
        return nodeID
    }

    func handleNodeDrop(
        _ items: [String],
        onto targetID: Int,
        locationY: CGFloat,
        targetHeight: CGFloat,
        markdown: String,
        onCommit: (LeafspanMindMapEditTransaction) -> Void
    ) -> Bool {
        defer { dropTargetID = nil }
        guard let draggedID = draggedNodeID(from: items, targetID: targetID) else {
            return handleExternalTextDrop(items, onto: targetID, markdown: markdown, onCommit: onCommit)
        }

        let placement = LeafspanMindMapDropPlacementResolver.placement(
            sourceIsList: LeafspanMindMapEditing.isListNode(in: markdown, nodeID: draggedID),
            targetIsList: LeafspanMindMapEditing.isListNode(in: markdown, nodeID: targetID),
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
            existingMarkdown: markdown,
            preferredNodeID: outcome.movedNodeID,
            action: .move,
            onCommit: onCommit
        )
        return true
    }

    private func handleExternalTextDrop(
        _ items: [String],
        onto targetID: Int,
        markdown: String,
        onCommit: (LeafspanMindMapEditTransaction) -> Void
    ) -> Bool {
        let joined = items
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
            .joined(separator: " ")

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
            existingMarkdown: markdown,
            preferredNodeID: added.nodeID,
            action: .addChild,
            onCommit: onCommit
        )
        return true
    }

    // MARK: - Editing Actions

    func selectedNodeTitle() -> String? {
        guard let selectedID else { return nil }
        return nodes.first(where: { $0.id == selectedID })?.title
    }

    func selectedNodeRenameSeed() -> String? {
        guard let raw = selectedNodeTitle() else { return nil }
        return LeafspanMindMapNodePresentation.renamePrefill(for: raw)
    }

    func presentation(for node: LeafspanMindMapNode) -> LeafspanMindMapNodePresentation {
        presentationsByID[node.id] ?? LeafspanMindMapNodePresentation.parse(node.title)
    }

    private func rebuildPresentations(for nodes: [LeafspanMindMapNode]) {
        var result: [Int: LeafspanMindMapNodePresentation] = [:]
        result.reserveCapacity(nodes.count)
        for node in nodes {
            result[node.id] = LeafspanMindMapNodePresentation.parse(node.title)
        }
        presentationsByID = result
    }

    func createMindMap(
        title rawTitle: String,
        markdown: String,
        onCommit: (LeafspanMindMapEditTransaction) -> Void
    ) {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let source = LeafspanMindMapEditing.createMap(in: markdown, title: title)
        let rootID = LeafspanMindMapProjection.nodes(in: source).first?.id
        commitEditedMarkdown(
            source,
            existingMarkdown: markdown,
            preferredNodeID: rootID,
            action: .createMap,
            onCommit: onCommit
        )
    }

    func addChildToSelected(markdown: String, onCommit: (LeafspanMindMapEditTransaction) -> Void) {
        guard let selectedID,
              let outcome = LeafspanMindMapEditing.addChildWithOutcome(in: markdown, parentID: selectedID) else {
            return
        }
        commitEditedMarkdown(
            outcome.source,
            existingMarkdown: markdown,
            preferredNodeID: outcome.nodeID,
            action: .addChild,
            onCommit: onCommit
        )
    }

    func addSiblingToSelected(markdown: String, onCommit: (LeafspanMindMapEditTransaction) -> Void) {
        guard let selectedID,
              let outcome = LeafspanMindMapEditing.addSiblingWithOutcome(in: markdown, nodeID: selectedID) else {
            return
        }
        commitEditedMarkdown(
            outcome.source,
            existingMarkdown: markdown,
            preferredNodeID: outcome.nodeID,
            action: .addSibling,
            onCommit: onCommit
        )
    }

    func renameSelectedNode(
        to title: String,
        markdown: String,
        onCommit: (LeafspanMindMapEditTransaction) -> Void
    ) {
        guard let selectedID else { return }
        let effectiveTitle: String
        if let existingRaw = nodes.first(where: { $0.id == selectedID })?.title {
            effectiveTitle = LeafspanMindMapNodePresentation.applyingRename(
                to: title,
                existingRawTitle: existingRaw
            )
        } else {
            effectiveTitle = title
        }
        guard let source = LeafspanMindMapEditing.rename(in: markdown, nodeID: selectedID, to: effectiveTitle) else {
            return
        }
        commitEditedMarkdown(
            source,
            existingMarkdown: markdown,
            selectionOriginID: selectedID,
            action: .rename,
            onCommit: onCommit
        )
    }

    func moveSelected(
        _ direction: LeafspanMindMapSiblingMoveDirection,
        markdown: String,
        onCommit: (LeafspanMindMapEditTransaction) -> Void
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
            existingMarkdown: markdown,
            preferredNodeID: outcome.movedNodeID,
            action: .move,
            onCommit: onCommit
        )
    }

    func shiftSelected(
        deeper: Bool,
        markdown: String,
        onCommit: (LeafspanMindMapEditTransaction) -> Void
    ) {
        guard let selectedID,
              let source = LeafspanMindMapEditing.shiftNodeSubtree(in: markdown, nodeID: selectedID, deeper: deeper) else {
            return
        }
        commitEditedMarkdown(
            source,
            existingMarkdown: markdown,
            selectionOriginID: selectedID,
            action: deeper ? .demote : .promote,
            onCommit: onCommit
        )
    }

    func deleteSelectedLeaf(markdown: String, onCommit: (LeafspanMindMapEditTransaction) -> Void) {
        guard let selectedID,
              let source = LeafspanMindMapEditing.deleteLeaf(in: markdown, nodeID: selectedID) else {
            return
        }
        let parentID = LeafspanMindMapProjection.parentByID(in: nodes)[selectedID]
        commitEditedMarkdown(
            source,
            existingMarkdown: markdown,
            selectionOriginID: parentID,
            action: .deleteNode,
            onCommit: onCommit
        )
    }

    func requestBranchDeletion(markdown: String) {
        guard let selectedID else { return }
        pendingBranchDeletion = LeafspanMindMapEditing.deleteNodeSubtree(in: markdown, nodeID: selectedID)
    }

    func confirmBranchDeletion(markdown: String, onCommit: (LeafspanMindMapEditTransaction) -> Void) {
        guard let selectedID, let source = pendingBranchDeletion else {
            pendingBranchDeletion = nil
            return
        }
        let parentID = LeafspanMindMapProjection.parentByID(in: nodes)[selectedID]
        pendingBranchDeletion = nil
        commitEditedMarkdown(
            source,
            existingMarkdown: markdown,
            selectionOriginID: parentID,
            action: .deleteBranch,
            onCommit: onCommit
        )
    }

    private func commitEditedMarkdown(
        _ source: String,
        existingMarkdown: String,
        preferredNodeID: Int? = nil,
        selectionOriginID: Int? = nil,
        action: LeafspanMindMapEditAction,
        onCommit: (LeafspanMindMapEditTransaction) -> Void
    ) {
        let oldNodes = nodes
        let oldCollapsed = collapsed
        let oldSelection = selectionOriginID ?? selectedID
        let projected = LeafspanMindMapProjection.nodes(in: source)
        let projectedIDs = Set(projected.map(\.id))
        let mapping = LeafspanMindMapProjection.lineIndexMap(from: oldNodes, to: projected)

        let afterSelectionID: Int?
        if let preferredNodeID, projectedIDs.contains(preferredNodeID) {
            afterSelectionID = preferredNodeID
        } else if let oldSelection {
            afterSelectionID = mapping[oldSelection]
                ?? (projectedIDs.contains(oldSelection) ? oldSelection : nil)
                ?? projected.first?.id
        } else {
            afterSelectionID = projected.first?.id
        }

        guard let transaction = LeafspanMindMapEditTransaction(
            beforeSource: existingMarkdown,
            afterSource: source,
            beforeSelectionID: selectedID,
            afterSelectionID: afterSelectionID,
            action: action
        ) else {
            return
        }

        onCommit(transaction)
        AppReviewPromptPolicy.shared.recordPositiveMilestone()
        nodes = projected
        rebuildPresentations(for: projected)
        collapsed = Set(oldCollapsed.compactMap {
            mapping[$0] ?? (projectedIDs.contains($0) ? $0 : nil)
        })
        selectedID = afterSelectionID
        reconcileSearchState()
        refreshSelectedActions(markdown: source)
        rebuildLayout(autoFit: true)
    }

    // MARK: - Layout & Viewport

    func rebuildLayout(autoFit: Bool = true) {
        let visible = LeafspanMindMapProjection.visibleNodes(in: nodes, collapsed: collapsed)
        var sizes: [Int: CGSize] = [:]
        sizes.reserveCapacity(visible.count)
        for node in visible {
            let presentation = self.presentation(for: node)
            let width: CGFloat = node.depth == 0 ? 220 : 236
            let trailingReserve: CGFloat = presentation.links.isEmpty ? 68 : 98
            let font = node.depth == 0
                ? UIFont.preferredFont(forTextStyle: .headline)
                : UIFont.preferredFont(forTextStyle: .body)
            let bounds = (presentation.title as NSString).boundingRect(
                with: CGSize(width: width - trailingReserve, height: 1_000),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font],
                context: nil
            )
            let baseHeight: CGFloat = node.depth == 0 ? 58 : 54
            sizes[node.id] = CGSize(width: width, height: max(baseHeight, ceil(bounds.height + 24)))
        }

        layout = LeafspanMindMapTreeLayout.layout(
            nodes: visible,
            nodeSizes: sizes,
            margin: 36,
            columnStride: 290,
            siblingGap: 22,
            rootGap: 36
        )
        if autoFit {
            didFitCurrentLayout = false
        }
    }

    func fitIfNeeded(viewport: CGSize) {
        guard !didFitCurrentLayout else { return }
        fit(viewport: viewport)
        didFitCurrentLayout = true
    }

    func adjustZoom(by factor: CGFloat, viewport: CGSize) {
        let nextZoom = clampedZoom(zoom * factor)
        guard nextZoom != zoom else { return }
        viewportOffset = LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
            viewportOffset,
            from: zoom,
            to: nextZoom,
            anchor: CGPoint(x: viewport.width / 2, y: viewport.height / 2),
            viewport: viewport
        )
        zoom = nextZoom
        didFitCurrentLayout = true
    }

    func commitMagnification(_ scale: CGFloat, viewport: CGSize) {
        let nextZoom = clampedZoom(zoom * scale)
        viewportOffset = LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
            viewportOffset,
            from: zoom,
            to: nextZoom,
            anchor: CGPoint(x: viewport.width / 2, y: viewport.height / 2),
            viewport: viewport
        )
        zoom = nextZoom
    }

    func fit(viewport: CGSize) {
        guard let fitted = LeafspanMindMapViewportGeometry.fittingViewport(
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

    func navigateMinimap(to nextOffset: CGSize) {
        viewportOffset = nextOffset
        didFitCurrentLayout = true
    }

    func screenPoint(_ point: CGPoint, viewport: CGSize, zoom: CGFloat, offset: CGSize) -> CGPoint {
        CGPoint(
            x: viewport.width / 2 + offset.width + (point.x - layout.size.width / 2) * zoom,
            y: viewport.height / 2 + offset.height + (point.y - layout.size.height / 2) * zoom
        )
    }

    func clampedZoom(_ value: CGFloat) -> CGFloat {
        min(2.2, max(0.32, value))
    }
}
