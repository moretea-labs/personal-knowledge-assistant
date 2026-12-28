import LeafspanShared
import SwiftUI
import UIKit

struct IPadMindMapPreview: View {
    @Binding var markdown: String
    @Binding var selectionRequest: Int?
    let onCommit: (LeafspanMindMapEditTransaction) -> Void
    var isActive: Bool = true
    var canUndo: Bool? = nil
    var canRedo: Bool? = nil
    var onUndo: (() -> Void)? = nil
    var onRedo: (() -> Void)? = nil

    @Environment(\.undoManager) private var undoManager
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var compactDisplayMode: IPadCompactMindMapDisplayMode = .outline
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
    @State private var showsSearchBar = false
    @State private var searchQuery = ""
    @State private var activeSearchMatchIndex: Int?
    @State private var showsMinimap = false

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
            } else if horizontalSizeClass == .compact {
                VStack(spacing: 0) {
                    IPadCompactMindMapHeaderBar(
                        displayMode: $compactDisplayMode,
                        theme: appearance.theme,
                        canUndo: canUndo ?? (undoManager?.canUndo == true),
                        canRedo: canRedo ?? (undoManager?.canRedo == true),
                        onUndo: { if let onUndo { onUndo() } else { undoManager?.undo() } },
                        onRedo: { if let onRedo { onRedo() } else { undoManager?.redo() } }
                    )
                    if compactDisplayMode == .outline {
                        IPadCompactMindMapOutlineView(
                            nodes: nodes,
                            selectedID: $selectedID,
                            collapsed: $collapsed,
                            theme: appearance.theme,
                            selectedAvailability: selectedAvailability,
                            canDeleteSelectedBranch: canDeleteSelectedBranch,
                            onSelectNode: { id in
                                selectedID = id
                                refreshSelectedActions()
                            },
                            onToggleCollapse: { id in
                                if collapsed.contains(id) { collapsed.remove(id) }
                                else { collapsed.insert(id) }
                                rebuildLayout()
                            },
                            onAddChild: { addChildToSelected() },
                            onAddSibling: { addSiblingToSelected() },
                            onBeginRename: { beginRenameSelectedNode() },
                            onMoveUp: { moveSelected(.up) },
                            onMoveDown: { moveSelected(.down) },
                            onPromote: { shiftSelected(deeper: false) },
                            onDemote: { shiftSelected(deeper: true) },
                            onDeleteLeaf: { deleteSelectedLeaf() },
                            onRequestBranchDeletion: { requestBranchDeletion() }
                        )
                    } else {
                        GeometryReader { canvasGeometry in
                            canvas(viewport: canvasGeometry.size)
                                .onAppear {
                                    fitIfNeeded(viewport: canvasGeometry.size)
                                }
                                .onChange(of: layout) { _, _ in
                                    fitIfNeeded(viewport: canvasGeometry.size)
                                }
                                .onChange(of: canvasGeometry.size) { _, size in
                                    if !didFitCurrentLayout {
                                        fitIfNeeded(viewport: size)
                                    }
                                }
                        }
                    }
                }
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
        .onChange(of: searchQuery) { _, newValue in
            let matches = LeafspanMindMapSearch.matchingNodeIDs(in: nodes, query: newValue)
            if matches.isEmpty {
                activeSearchMatchIndex = nil
            } else {
                activeSearchMatchIndex = 0
                focusNode(id: matches[0])
            }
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
        let placementsByID = Dictionary(layout.placements.map { ($0.id, $0) }, uniquingKeysWith: { existing, _ in existing })
        let parentIDs = LeafspanMindMapProjection.parentIDs(in: nodes)
        let nodesByID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { existing, _ in existing })
        let branchColorByID = IPadMindMapBranchColorResolver.resolve(placements: layout.placements, placementsByID: placementsByID, palette: appearance.theme.mindMapBranchPalette)

        return ZStack {
            appearance.theme.canvas
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedID = nil
                }

            IPadMindMapDotGridCanvas(
                effectiveZoom: effectiveZoom,
                effectiveOffset: effectiveOffset,
                dotColor: appearance.theme.hairline.opacity(0.95)
            )

            IPadMindMapEdgesCanvas(
                placements: layout.placements,
                placementsByID: placementsByID,
                branchColorByID: branchColorByID,
                fallbackAccent: appearance.theme.accent,
                viewport: viewport,
                effectiveZoom: effectiveZoom,
                effectiveOffset: effectiveOffset,
                project: { point in
                    screenPoint(point, viewport: viewport, zoom: effectiveZoom, offset: effectiveOffset)
                }
            )

            canvasNodesLayer(
                nodesByID: nodesByID,
                parentIDs: parentIDs,
                branchColorByID: branchColorByID,
                viewport: viewport,
                effectiveZoom: effectiveZoom,
                effectiveOffset: effectiveOffset
            )

            canvasOverlay(viewport: viewport, branchColorByID: branchColorByID)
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


    private func canvasOverlay(viewport: CGSize, branchColorByID: [Int: Color]) -> some View {
        let matches = LeafspanMindMapSearch.matchingNodeIDs(in: nodes, query: searchQuery)
        let matchSet = Set(matches)
        let activeMatchID: Int? = {
            guard let activeSearchMatchIndex, activeSearchMatchIndex >= 0, activeSearchMatchIndex < matches.count else {
                return nil
            }
            return matches[activeSearchMatchIndex]
        }()

        return IPadMindMapCanvasOverlay(
            isActive: isActive,
            theme: appearance.theme,
            canUndo: canUndo ?? (undoManager?.canUndo == true),
            canRedo: canRedo ?? (undoManager?.canRedo == true),
            onUndo: { if let onUndo { onUndo() } else { undoManager?.undo() } },
            onRedo: { if let onRedo { onRedo() } else { undoManager?.redo() } },
            hasCollapsedNodes: !collapsed.isEmpty,
            hasSelection: selectedID != nil,
            showsSearchBar: showsSearchBar,
            showsMinimap: showsMinimap,
            searchBar: AnyView(
                IPadMindMapSearchBar(
                    query: $searchQuery,
                    matchCount: matches.count,
                    activeMatchIndex: activeSearchMatchIndex,
                    theme: appearance.theme,
                    onPrevious: { stepSearchMatch(forward: false) },
                    onNext: { stepSearchMatch(forward: true) },
                    onClose: {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showsSearchBar = false
                            searchQuery = ""
                            activeSearchMatchIndex = nil
                        }
                    }
                )
            ),
            minimap: AnyView(
                IPadMindMapMinimapView(
                    layout: layout,
                    viewport: viewport,
                    offset: viewportOffset,
                    zoom: zoom,
                    selectedID: selectedID,
                    searchMatchIDs: matchSet,
                    activeSearchMatchID: activeMatchID,
                    branchColorByID: branchColorByID,
                    theme: appearance.theme,
                    onNavigateToMapPoint: { nextOffset in
                        viewportOffset = nextOffset
                        didFitCurrentLayout = true
                    }
                )
            ),
            selectedAvailability: selectedAvailability,
            canDeleteSelectedBranch: canDeleteSelectedBranch,
            onToggleSearch: {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showsSearchBar.toggle()
                    if !showsSearchBar {
                        searchQuery = ""
                        activeSearchMatchIndex = nil
                    }
                }
            },
            onToggleMinimap: {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showsMinimap.toggle()
                }
            },
            onExpandAll: {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                    collapsed.removeAll()
                }
            },
            onZoomOut: { adjustZoom(by: 0.84, viewport: viewport) },
            onFit: { fit(viewport: viewport) },
            onZoomIn: { adjustZoom(by: 1.18, viewport: viewport) },
            onAddChild: { addChildToSelected() },
            onAddSibling: { addSiblingToSelected() },
            onBeginRename: { beginRenameSelectedNode() },
            onMoveUp: { moveSelected(.up) },
            onMoveDown: { moveSelected(.down) },
            onPromote: { shiftSelected(deeper: false) },
            onDemote: { shiftSelected(deeper: true) },
            onDeleteLeaf: { deleteSelectedLeaf() },
            onRequestBranchDeletion: { requestBranchDeletion() },
            onClearSelection: { selectedID = nil }
        )
    }

    @ViewBuilder
    private func canvasNodesLayer(
        nodesByID: [Int: LeafspanMindMapNode],
        parentIDs: Set<Int>,
        branchColorByID: [Int: Color],
        viewport: CGSize,
        effectiveZoom: CGFloat,
        effectiveOffset: CGSize
    ) -> some View {
        let matches = LeafspanMindMapSearch.matchingNodeIDs(in: nodes, query: searchQuery)
        let matchSet = Set(matches)
        let activeMatchID: Int? = {
            guard let activeSearchMatchIndex, activeSearchMatchIndex >= 0, activeSearchMatchIndex < matches.count else {
                return nil
            }
            return matches[activeSearchMatchIndex]
        }()

        return ForEach(layout.placements, id: \.id) { placement in
            if let node = nodesByID[placement.id] {
                IPadMindMapNodeCardView(
                    node: node,
                    isParent: parentIDs.contains(node.id),
                    isSelected: selectedID == node.id,
                    isDropTarget: dropTargetID == node.id,
                    isCollapsed: collapsed.contains(node.id),
                    isSearchMatch: matchSet.contains(node.id),
                    isActiveSearchMatch: activeMatchID == node.id,
                    branchColor: branchColorByID[node.id] ?? appearance.theme.accent,
                    theme: appearance.theme,
                    onSelect: { selectedID = node.id },
                    onToggleCollapse: {
                        if !collapsed.insert(node.id).inserted {
                            collapsed.remove(node.id)
                        }
                    }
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
        AppReviewPromptPolicy.shared.recordPositiveMilestone()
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

    private func stepSearchMatch(forward: Bool) {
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
        focusNode(id: matches[nextIndex])
    }

    private func focusNode(id nodeID: Int) {
        let ancestors = LeafspanMindMapSearch.ancestorIDs(of: nodeID, in: nodes)
        let hadCollapsedAncestor = !collapsed.isDisjoint(with: ancestors)
        if hadCollapsedAncestor {
            collapsed.subtract(ancestors)
            rebuildLayout()
        }
        selectedID = nodeID
        didFitCurrentLayout = true
        if let placement = layout.placements.first(where: { $0.id == nodeID }) {
            let targetZoom = max(zoom, 0.9)
            let targetOffset = LeafspanMindMapViewportGeometry.centeredOffset(
                for: placement.center,
                mapSize: layout.size,
                zoom: targetZoom
            )
            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                zoom = clampedZoom(targetZoom)
                viewportOffset = targetOffset
            }
        }
    }

    private func clampedZoom(_ value: CGFloat) -> CGFloat {
        min(2.2, max(0.32, value))
    }
}

extension View {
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
