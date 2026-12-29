import LeafspanShared
import SwiftUI

struct IPadMindMapPreview: View {
    @Binding var markdown: String
    @Binding var selectionRequest: Int?
    let onCommit: (LeafspanMindMapEditTransaction) -> Void
    var onOpenLink: ((URL) -> Bool)? = nil
    var documentTitle: String = "Mind Map"
    var allowsExport: Bool = true
    var isContentProtected: (() -> Bool)? = nil
    var contentProtectionPaths: Set<String> = []
    var isActive: Bool = true
    var canUndo: Bool? = nil
    var canRedo: Bool? = nil
    var onUndo: (() -> Void)? = nil
    var onRedo: (() -> Void)? = nil

    @Environment(\.undoManager) private var undoManager
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @StateObject private var session = IPadMindMapSession()
    @State private var compactDisplayMode: IPadCompactMindMapDisplayMode = .outline
    @State private var renameText = ""
    @State private var showsRenamePrompt = false
    @State private var newMapTitle = ""
    @State private var showsCreateMapPrompt = false
    @State private var isExporting = false
    @State private var exportErrorMessage: String?
    @State private var shareRequest: IPadShareRequest?
    @State private var exportTask: Task<Void, Never>?

    @GestureState private var dragTranslation: CGSize = .zero
    @GestureState private var liveMagnification: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            if session.nodes.isEmpty {
                IPadMindMapEmptyStateView {
                    newMapTitle = String(localized: "New Mind Map")
                    showsCreateMapPrompt = true
                }
            } else if horizontalSizeClass == .compact {
                compactContent
            } else {
                fittedCanvas(viewport: geometry.size)
            }
        }
        .task(id: markdown) {
            let sourceSnapshot = markdown
            let projected = await Task.detached(priority: .userInitiated) {
                LeafspanMindMapProjection.nodes(in: sourceSnapshot)
            }.value
            guard !Task.isCancelled else { return }

            session.applyProjection(
                projected,
                markdown: markdown,
                requestedSelectionID: selectionRequest,
                clearSelectionRequest: { selectionRequest = nil }
            )
        }
        .onChange(of: session.selectedID) { _, _ in
            session.refreshSelectedActions(markdown: markdown)
        }
        .onChange(of: session.searchQuery) { _, newValue in
            session.applySearchQueryChange(newValue) { changes in
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88), changes)
            }
        }
        .alert(String(localized: "Create Mind Map"), isPresented: $showsCreateMapPrompt) {
            TextField(String(localized: "Mind Map Title"), text: $newMapTitle)
            Button(String(localized: "Cancel"), role: .cancel) {}
            Button(String(localized: "Create")) {
                session.createMindMap(title: newMapTitle, markdown: markdown, onCommit: onCommit)
            }
        }
        .alert(String(localized: "Rename Node"), isPresented: $showsRenamePrompt) {
            TextField(String(localized: "Node Title"), text: $renameText)
            Button(String(localized: "Cancel"), role: .cancel) {}
            Button(String(localized: "Rename")) {
                session.renameSelectedNode(to: renameText, markdown: markdown, onCommit: onCommit)
            }
        }
        .confirmationDialog(
            String(localized: "Delete Branch?"),
            isPresented: Binding(
                get: { session.pendingBranchDeletion != nil },
                set: { if !$0 { session.pendingBranchDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Delete Branch"), role: .destructive) {
                session.confirmBranchDeletion(markdown: markdown, onCommit: onCommit)
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                session.pendingBranchDeletion = nil
            }
        } message: {
            Text(String(localized: "This removes the selected node and its Markdown subtree."))
        }
        .alert(
            String(localized: "Mind Map Export Failed"),
            isPresented: Binding(
                get: { exportErrorMessage != nil },
                set: { if !$0 { exportErrorMessage = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                exportErrorMessage = nil
            }
        } message: {
            Text(exportErrorMessage ?? "")
        }
        .sheet(item: $shareRequest) { request in
            IPadActivityView(items: request.items)
        }
        .onChange(of: contentProtectionPaths) { _, _ in
            if isContentProtected?() == true {
                exportTask?.cancel()
                exportTask = nil
                isExporting = false
                shareRequest = nil
            }
        }
        .onDisappear {
            exportTask?.cancel()
            exportTask = nil
            isExporting = false
        }
    }

    private var compactContent: some View {
        VStack(spacing: 0) {
            IPadCompactMindMapHeaderBar(
                displayMode: $compactDisplayMode,
                theme: appearance.theme,
                canUndo: canUndo ?? (undoManager?.canUndo == true),
                canRedo: canRedo ?? (undoManager?.canRedo == true),
                showsExportButton: allowsExport,
                isExporting: isExporting,
                isExportDisabled: session.nodes.isEmpty,
                onUndo: { if let onUndo { onUndo() } else { undoManager?.undo() } },
                onRedo: { if let onRedo { onRedo() } else { undoManager?.redo() } },
                onExport: { format in exportMindMap(format: format) }
            )
            if compactDisplayMode == .outline {
                IPadCompactMindMapOutlineView(
                    nodes: session.nodes,
                    presentationsByID: session.presentationsByID,
                    selectedID: $session.selectedID,
                    collapsed: $session.collapsed,
                    theme: appearance.theme,
                    selectedAvailability: session.selectedAvailability,
                    canDeleteSelectedBranch: session.canDeleteSelectedBranch,
                    onSelectNode: { session.selectNode($0, markdown: markdown) },
                    onToggleCollapse: { session.toggleCollapse($0) },
                    onOpenLink: { openNodeLink($0) },
                    onAddChild: { session.addChildToSelected(markdown: markdown, onCommit: onCommit) },
                    onAddSibling: { session.addSiblingToSelected(markdown: markdown, onCommit: onCommit) },
                    onBeginRename: { beginRenameSelectedNode() },
                    onMoveUp: { session.moveSelected(.up, markdown: markdown, onCommit: onCommit) },
                    onMoveDown: { session.moveSelected(.down, markdown: markdown, onCommit: onCommit) },
                    onPromote: { session.shiftSelected(deeper: false, markdown: markdown, onCommit: onCommit) },
                    onDemote: { session.shiftSelected(deeper: true, markdown: markdown, onCommit: onCommit) },
                    onDeleteLeaf: { session.deleteSelectedLeaf(markdown: markdown, onCommit: onCommit) },
                    onRequestBranchDeletion: { session.requestBranchDeletion(markdown: markdown) }
                )
            } else {
                GeometryReader { canvasGeometry in
                    fittedCanvas(viewport: canvasGeometry.size)
                }
            }
        }
    }

    private func fittedCanvas(viewport: CGSize) -> some View {
        canvas(viewport: viewport)
            .onAppear {
                session.fitIfNeeded(viewport: viewport)
            }
            .onChange(of: session.layout) { _, _ in
                session.fitIfNeeded(viewport: viewport)
            }
            .onChange(of: viewport) { _, size in
                if !session.didFitCurrentLayout {
                    session.fitIfNeeded(viewport: size)
                }
            }
    }

    private func canvas(viewport: CGSize) -> some View {
        let effectiveZoom = session.clampedZoom(session.zoom * liveMagnification)
        let effectiveOffset = CGSize(
            width: session.viewportOffset.width + dragTranslation.width,
            height: session.viewportOffset.height + dragTranslation.height
        )
        let placementsByID = Dictionary(
            session.layout.placements.map { ($0.id, $0) },
            uniquingKeysWith: { existing, _ in existing }
        )
        let parentIDs = LeafspanMindMapProjection.parentIDs(in: session.nodes)
        let nodesByID = Dictionary(
            session.nodes.map { ($0.id, $0) },
            uniquingKeysWith: { existing, _ in existing }
        )
        let branchColorByID = IPadMindMapBranchColorResolver.resolve(
            placements: session.layout.placements,
            placementsByID: placementsByID,
            palette: appearance.theme.mindMapBranchPalette
        )
        let searchSummary = session.searchSummary()

        return ZStack {
            appearance.theme.canvas
                .contentShape(Rectangle())
                .onTapGesture {
                    session.selectedID = nil
                }

            IPadMindMapDotGridCanvas(
                effectiveZoom: effectiveZoom,
                effectiveOffset: effectiveOffset,
                dotColor: appearance.theme.hairline.opacity(0.95)
            )

            IPadMindMapEdgesCanvas(
                placements: session.layout.placements,
                placementsByID: placementsByID,
                branchColorByID: branchColorByID,
                fallbackAccent: appearance.theme.accent,
                viewport: viewport,
                effectiveZoom: effectiveZoom,
                effectiveOffset: effectiveOffset,
                project: { point in
                    session.screenPoint(point, viewport: viewport, zoom: effectiveZoom, offset: effectiveOffset)
                }
            )

            canvasNodesLayer(
                nodesByID: nodesByID,
                parentIDs: parentIDs,
                branchColorByID: branchColorByID,
                searchSummary: searchSummary,
                viewport: viewport,
                effectiveZoom: effectiveZoom,
                effectiveOffset: effectiveOffset
            )

            canvasOverlay(
                viewport: viewport,
                branchColorByID: branchColorByID,
                searchSummary: searchSummary
            )
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if session.selectedID != nil {
                session.selectedID = nil
            }
        }
        .clipped()
        .gesture(
            DragGesture(minimumDistance: 1)
                .updating($dragTranslation) { value, state, _ in
                    state = value.translation
                }
                .onEnded { value in
                    session.viewportOffset.width += value.translation.width
                    session.viewportOffset.height += value.translation.height
                }
        )
        .simultaneousGesture(
            MagnificationGesture()
                .updating($liveMagnification) { value, state, _ in
                    state = value
                }
                .onEnded { value in
                    session.commitMagnification(value, viewport: viewport)
                }
        )
    }

    private func canvasOverlay(
        viewport: CGSize,
        branchColorByID: [Int: Color],
        searchSummary: IPadMindMapSearchSummary
    ) -> some View {
        IPadMindMapCanvasOverlay(
            isActive: isActive,
            theme: appearance.theme,
            canUndo: canUndo ?? (undoManager?.canUndo == true),
            canRedo: canRedo ?? (undoManager?.canRedo == true),
            onUndo: { if let onUndo { onUndo() } else { undoManager?.undo() } },
            onRedo: { if let onRedo { onRedo() } else { undoManager?.redo() } },
            hasCollapsedNodes: !session.collapsed.isEmpty,
            hasSelection: session.selectedID != nil,
            showsSearchBar: session.showsSearchBar,
            showsMinimap: session.showsMinimap,
            showsExportButton: allowsExport && horizontalSizeClass != .compact,
            isExporting: isExporting,
            searchBar: AnyView(
                IPadMindMapSearchBar(
                    query: $session.searchQuery,
                    matchCount: searchSummary.matches.count,
                    activeMatchIndex: session.activeSearchMatchIndex,
                    theme: appearance.theme,
                    onPrevious: {
                        session.stepSearchMatch(forward: false) { changes in
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88), changes)
                        }
                    },
                    onNext: {
                        session.stepSearchMatch(forward: true) { changes in
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88), changes)
                        }
                    },
                    onClose: {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            session.closeSearchBar()
                        }
                    }
                )
            ),
            minimap: AnyView(
                IPadMindMapMinimapView(
                    layout: session.layout,
                    viewport: viewport,
                    offset: session.viewportOffset,
                    zoom: session.zoom,
                    selectedID: session.selectedID,
                    searchMatchIDs: searchSummary.matchSet,
                    activeSearchMatchID: searchSummary.activeMatchID,
                    branchColorByID: branchColorByID,
                    theme: appearance.theme,
                    onNavigateToMapPoint: { session.navigateMinimap(to: $0) }
                )
            ),
            selectedAvailability: session.selectedAvailability,
            canDeleteSelectedBranch: session.canDeleteSelectedBranch,
            onToggleSearch: {
                withAnimation(.easeInOut(duration: 0.16)) {
                    session.toggleSearchBar()
                }
            },
            onToggleMinimap: {
                withAnimation(.easeInOut(duration: 0.16)) {
                    session.showsMinimap.toggle()
                }
            },
            onExpandAll: {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                    session.expandAll()
                }
            },
            onZoomOut: { session.adjustZoom(by: 0.84, viewport: viewport) },
            onFit: { session.fit(viewport: viewport) },
            onZoomIn: { session.adjustZoom(by: 1.18, viewport: viewport) },
            onExport: { format in exportMindMap(format: format) },
            onAddChild: { session.addChildToSelected(markdown: markdown, onCommit: onCommit) },
            onAddSibling: { session.addSiblingToSelected(markdown: markdown, onCommit: onCommit) },
            onBeginRename: { beginRenameSelectedNode() },
            onMoveUp: { session.moveSelected(.up, markdown: markdown, onCommit: onCommit) },
            onMoveDown: { session.moveSelected(.down, markdown: markdown, onCommit: onCommit) },
            onPromote: { session.shiftSelected(deeper: false, markdown: markdown, onCommit: onCommit) },
            onDemote: { session.shiftSelected(deeper: true, markdown: markdown, onCommit: onCommit) },
            onDeleteLeaf: { session.deleteSelectedLeaf(markdown: markdown, onCommit: onCommit) },
            onRequestBranchDeletion: { session.requestBranchDeletion(markdown: markdown) },
            onClearSelection: { session.selectedID = nil }
        )
    }

    @ViewBuilder
    private func canvasNodesLayer(
        nodesByID: [Int: LeafspanMindMapNode],
        parentIDs: Set<Int>,
        branchColorByID: [Int: Color],
        searchSummary: IPadMindMapSearchSummary,
        viewport: CGSize,
        effectiveZoom: CGFloat,
        effectiveOffset: CGSize
    ) -> some View {
        ForEach(session.layout.placements, id: \.id) { placement in
            if let node = nodesByID[placement.id] {
                IPadMindMapNodeCardView(
                    node: node,
                    isParent: parentIDs.contains(node.id),
                    isSelected: session.selectedID == node.id,
                    isDropTarget: session.dropTargetID == node.id,
                    isCollapsed: session.collapsed.contains(node.id),
                    isSearchMatch: searchSummary.matchSet.contains(node.id),
                    isActiveSearchMatch: searchSummary.activeMatchID == node.id,
                    presentation: session.presentation(for: node),
                    branchColor: branchColorByID[node.id] ?? appearance.theme.accent,
                    theme: appearance.theme,
                    onSelect: { session.selectedID = node.id },
                    onToggleCollapse: { session.toggleCollapse(node.id) },
                    onOpenLink: { openNodeLink($0) }
                )
                .frame(width: placement.size.width, height: placement.size.height)
                .draggable(session.dragPayload(for: node.id))
                .dropDestination(for: String.self) { items, location in
                    session.handleNodeDrop(
                        items,
                        onto: node.id,
                        locationY: location.y,
                        targetHeight: placement.size.height,
                        markdown: markdown,
                        onCommit: onCommit
                    )
                } isTargeted: { targeted in
                    if targeted {
                        session.dropTargetID = node.id
                    } else if session.dropTargetID == node.id {
                        session.dropTargetID = nil
                    }
                }
                .scaleEffect(effectiveZoom)
                .position(
                    session.screenPoint(
                        placement.center,
                        viewport: viewport,
                        zoom: effectiveZoom,
                        offset: effectiveOffset
                    )
                )
            }
        }
    }

    private func openNodeLink(_ link: URL) {
        if onOpenLink?(link) == true { return }
        if LeafspanLinkKind.classify(url: link, rawString: link.absoluteString) == .externalWeb {
            openURL(link)
        }
    }

    private func beginRenameSelectedNode() {
        guard let title = session.selectedNodeRenameSeed() else { return }
        renameText = title
        showsRenamePrompt = true
    }

    private func exportMindMap(format: IPadMindMapExportFormat) {
        guard allowsExport, isContentProtected?() != true, !isExporting, !session.nodes.isEmpty else { return }
        exportTask?.cancel()
        exportErrorMessage = nil
        isExporting = true
        let snapshot = IPadMindMapExportSnapshot(
            markdown: markdown,
            title: documentTitle,
            nodes: session.nodes,
            layout: session.layout,
            presentationsByID: session.presentationsByID,
            collapsed: session.collapsed
        )
        let theme = appearance.theme
        exportTask = Task { @MainActor in
            defer {
                isExporting = false
                exportTask = nil
            }
            do {
                let outputURL = try await IPadMindMapExportService.export(
                    format: format,
                    snapshot: snapshot,
                    theme: theme
                )
                guard !Task.isCancelled, isContentProtected?() != true else {
                    try? FileManager.default.removeItem(at: outputURL)
                    return
                }
                shareRequest = IPadShareRequest(items: [outputURL])
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                exportErrorMessage = error.localizedDescription
            }
        }
    }
}

private struct IPadMindMapEmptyStateView: View {
    let onCreateMindMap: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                Text(String(localized: "Mind Map"))
                    .font(.title3.weight(.semibold))
                Text(String(localized: "Add headings or list items to build a mind map."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button(action: onCreateMindMap) {
                Label(String(localized: "Create Mind Map"), systemImage: "plus")
                    .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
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
