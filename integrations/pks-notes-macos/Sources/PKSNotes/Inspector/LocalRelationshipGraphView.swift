import LeafspanShared
import SwiftUI

/// Cross-document link graph rendered at the top of the macOS Inspector Relationships tab (`LINK-01`).
///
/// Powered by `LeafspanWorkspaceIndex` and `LeafspanDocumentLinkGraphBuilder`:
/// - Real document references only (outgoing, incoming, bidirectional; no fake tag/AI edges)
/// - Multi-hop on-demand node expansion (`expandedPaths`)
/// - Workspace search-to-locate (`locateQuery`)
/// - Explicit broken-link diagnostics without creating fake graph nodes
struct LocalRelationshipGraphView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    let centerURL: URL?
    let centerTitle: String
    let root: URL?
    let outgoingLinks: [RelationshipLinkPresentation]
    let backlinks: [NoteBacklink]
    let theme: NotesTheme
    let onOpenPath: (String) -> Void
    let onOpenLinkTarget: (String) -> Void

    @State private var workspaceIndex: LeafspanWorkspaceIndex?
    @State private var expandedPaths: Set<String> = []
    @State private var focusedRelativePath: String?
    @State private var hoveredNodeID: String?
    @State private var showLocateSearch = false
    @State private var locateQuery = ""
    @State private var brokenLinkCreationError: String?

    nonisolated static func resolvedCenterURL(
        inspectedDocumentURL: URL?,
        inspectedPDFURL: URL?,
        selectedURL: URL?
    ) -> URL? {
        inspectedDocumentURL ?? inspectedPDFURL ?? selectedURL
    }

    nonisolated static func canvasPoint(for normalized: CGPoint, in size: CGSize) -> CGPoint {
        LeafspanDocumentLinkGraphLayout.canvasPoint(for: normalized, in: size)
    }

    nonisolated static func shouldShowSection(
        graph: LeafspanDocumentLinkGraph?,
        showLocateSearch: Bool,
        hasFocusedOverride: Bool,
        hasBrokenLinkError: Bool
    ) -> Bool {
        if let graph, !graph.isEmpty {
            return true
        }
        return graph != nil && (showLocateSearch || hasFocusedOverride || hasBrokenLinkError)
    }

    private var isChinese: Bool {
        language.resolved == .simplifiedChinese
    }

    private var activeCenterRelativePath: String? {
        if let focusedRelativePath { return focusedRelativePath }
        guard let root, let centerURL else { return nil }
        return LeafspanDocumentLinkGraphLayout.relativePath(of: centerURL, in: root)
    }

    private var documentGraph: LeafspanDocumentLinkGraph? {
        guard let workspaceIndex,
              let root,
              workspaceIndex.workspaceRootPath == root.standardizedFileURL.path,
              let centerPath = activeCenterRelativePath else {
            return nil
        }
        return LeafspanDocumentLinkGraphBuilder.build(
            from: workspaceIndex,
            centeredAt: centerPath,
            expandedPaths: expandedPaths,
            maxNodes: 28
        )
    }

    private var locateHits: [LeafspanIndexSearchHit] {
        guard showLocateSearch, let workspaceIndex else { return [] }
        let trimmed = locateQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return LeafspanDocumentLinkGraphBuilder.locateNodes(in: workspaceIndex, query: trimmed, limit: 6)
    }

    private var refreshTaskID: String {
        let rootKey = root?.standardizedFileURL.path ?? ""
        let centerKey = centerURL?.standardizedFileURL.path ?? ""
        return "\(rootKey)|\(centerKey)|\(outgoingLinks.count)|\(backlinks.count)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let graph = documentGraph,
               Self.shouldShowSection(
                graph: graph,
                showLocateSearch: showLocateSearch,
                hasFocusedOverride: focusedRelativePath != nil,
                hasBrokenLinkError: brokenLinkCreationError != nil
               ) {
                headerRow(for: graph)
                    .padding(.horizontal, 14)

                if showLocateSearch {
                    locateSearchBar
                        .padding(.horizontal, 10)
                }

                if !graph.nodes.isEmpty {
                    graphCard(graph)
                        .padding(.horizontal, 10)
                } else if focusedRelativePath != nil || showLocateSearch {
                    Text(isChinese ? "当前聚焦文档暂无关联链接" : "No linked documents for this focus")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                }

                if !graph.nodes.isEmpty {
                    legendRow(for: graph)
                        .padding(.horizontal, 14)
                }

                if !graph.brokenLinks.isEmpty {
                    brokenLinksRow(graph.brokenLinks)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 6)
                }

                if let brokenLinkCreationError {
                    HStack(spacing: 6) {
                        Text(brokenLinkCreationError)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.red)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button {
                            self.brokenLinkCreationError = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isChinese ? "关闭错误提示" : "Dismiss error")
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 4)
                }
            }
        }
        .onChange(of: centerURL?.standardizedFileURL.path) { _, _ in
            focusedRelativePath = nil
            expandedPaths.removeAll()
            brokenLinkCreationError = nil
        }
        .task(id: refreshTaskID) {
            guard let root else {
                workspaceIndex = nil
                return
            }
            let targetRoot = root.standardizedFileURL
            let rebuilt = await Task.detached(priority: .utility) {
                LeafspanWorkspaceIndex.rebuild(workspaceRoot: targetRoot)
            }.value
            guard !Task.isCancelled, root.standardizedFileURL == targetRoot else { return }
            workspaceIndex = rebuilt
        }
    }

    private func headerRow(for graph: LeafspanDocumentLinkGraph) -> some View {
        let neighborCount = max(0, graph.nodes.count - 1)
        return HStack(spacing: 6) {
            Text(isChinese ? "文档链图" : "Link Graph")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if !expandedPaths.isEmpty || focusedRelativePath != nil {
                Button(isChinese ? "重置" : "Reset") {
                    expandedPaths.removeAll()
                    focusedRelativePath = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.brandAccent)
            }
            Button {
                showLocateSearch.toggle()
                if !showLocateSearch { locateQuery = "" }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(showLocateSearch ? theme.brandAccent : .secondary)
            }
            .buttonStyle(.plain)
            .help(isChinese ? "搜索定位工作区文档" : "Locate document in workspace")
            .accessibilityLabel(isChinese ? "搜索定位工作区文档" : "Locate document in workspace")
            .accessibilityIdentifier("pks-inspector-graph-locate")

            Text(isChinese ? "\(neighborCount) 个关联" : "\(neighborCount) linked")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    private var locateSearchBar: some View {
        let trimmedLocate = locateQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                TextField(isChinese ? "定位工作区文档…" : "Locate workspace note…", text: $locateQuery)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .accessibilityIdentifier("pks-inspector-graph-locate-input")

                if !locateQuery.isEmpty {
                    Button {
                        locateQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isChinese ? "清除搜索" : "Clear search")
                    .accessibilityIdentifier("pks-inspector-graph-locate-clear")
                }
            }

            if !trimmedLocate.isEmpty && locateHits.isEmpty {
                Text(isChinese ? "未找到匹配的工作区文档" : "No matching workspace documents")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("pks-inspector-graph-locate-empty")
            } else if !locateHits.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(locateHits) { hit in
                        Button {
                            focusedRelativePath = hit.relativePath
                            expandedPaths.removeAll()
                            showLocateSearch = false
                            locateQuery = ""
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: iconName(for: hit.kind))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                Text(hit.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(hit.relativePath)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .background(theme.canvas.opacity(0.92), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
    }

    private func graphCard(_ graph: LeafspanDocumentLinkGraph) -> some View {
        GeometryReader { geo in
            let size = geo.size
            let positionByPath = Dictionary(
                graph.nodes.map { node in
                    (node.relativePath, Self.canvasPoint(for: node.normalizedPosition, in: size))
                },
                uniquingKeysWith: { existing, _ in existing }
            )

            ZStack {
                Canvas { context, _ in
                    for edge in graph.edges {
                        guard let fromPt = positionByPath[edge.fromRelativePath],
                              let toPt = positionByPath[edge.toRelativePath] else { continue }
                        var path = Path()
                        path.move(to: fromPt)
                        path.addLine(to: toPt)
                        let highlighted = hoveredNodeID == edge.fromRelativePath || hoveredNodeID == edge.toRelativePath
                        let strokeColor = edgeColor(for: edge.direction, highlighted: highlighted)
                        context.stroke(
                            path,
                            with: .color(strokeColor),
                            lineWidth: highlighted ? 1.85 : 1.15
                        )
                    }
                }
                .allowsHitTesting(false)

                ForEach(graph.nodes) { node in
                    if let pt = positionByPath[node.relativePath] {
                        nodeButton(node, graph: graph)
                            .position(pt)
                    }
                }
            }
        }
        .frame(height: 205)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.025),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .accessibilityIdentifier("pks-inspector-local-graph")
    }

    private func nodeButton(_ node: LeafspanDocumentLinkNode, graph: LeafspanDocumentLinkGraph) -> some View {
        let isHovered = hoveredNodeID == node.relativePath
        let diameter: CGFloat = node.isCenter ? 11 : (isHovered ? 10 : 8)
        return Button {
            openNode(node, in: graph)
        } label: {
            VStack(spacing: 2) {
                Circle()
                    .fill(nodeColor(for: node))
                    .frame(width: diameter, height: diameter)
                    .overlay {
                        Circle()
                            .strokeBorder(theme.canvas, lineWidth: node.isCenter ? 2 : 1.5)
                    }
                HStack(spacing: 2) {
                    Text(node.title)
                        .font(.system(size: node.isCenter ? 10 : 9.5, weight: (node.isCenter || isHovered) ? .semibold : .regular))
                        .foregroundStyle((node.isCenter || isHovered) ? .primary : .secondary)
                        .lineLimit(1)
                    if node.canExpand {
                        Text("+")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(theme.brandAccent)
                    }
                }
                .frame(maxWidth: node.isCenter ? 100 : 82)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(
                    theme.canvas.opacity((node.isCenter || isHovered) ? 0.96 : 0.82),
                    in: Capsule()
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(isChinese ? "打开文档" : "Open Document") {
                openNode(node, in: graph)
            }
            if node.canExpand {
                Button(isChinese ? "展开关联节点" : "Expand Connections") {
                    expandedPaths.insert(node.relativePath)
                }
            }
            if !node.isCenter {
                Button(isChinese ? "设为图谱中心" : "Focus as Center") {
                    focusedRelativePath = node.relativePath
                    expandedPaths.removeAll()
                }
            }
        }
        .onHover { hovering in
            if hovering {
                hoveredNodeID = node.relativePath
            } else if hoveredNodeID == node.relativePath {
                hoveredNodeID = nil
            }
        }
        .pointingHandCursor()
        .help(tooltip(for: node))
        .accessibilityLabel(node.title)
        .accessibilityIdentifier("pks-graph-node-\(node.title)")
    }

    private func openNode(_ node: LeafspanDocumentLinkNode, in graph: LeafspanDocumentLinkGraph) {
        guard let root else { return }
        if let edge = graph.edges.first(where: {
            ($0.fromRelativePath == graph.centerRelativePath && $0.toRelativePath == node.relativePath)
                || ($0.fromRelativePath == node.relativePath && $0.toRelativePath == graph.centerRelativePath)
        }), let anchor = edge.headingAnchors.first, !anchor.isEmpty {
            onOpenLinkTarget("\(node.relativePath)#\(anchor)")
            return
        }
        let absolutePath = root.standardizedFileURL.appendingPathComponent(node.relativePath).path
        onOpenPath(absolutePath)
    }

    private func legendRow(for graph: LeafspanDocumentLinkGraph) -> some View {
        let directions = Set(graph.nodes.compactMap(\.directionFromCenter))
        return HStack(spacing: 10) {
            if directions.contains(.bidirectional) {
                legendItem(color: theme.brandAccent, label: isChinese ? "双向" : "Mutual")
            }
            if directions.contains(.outgoing) {
                legendItem(color: Color.blue.opacity(0.82), label: isChinese ? "出链" : "Out")
            }
            if directions.contains(.incoming) {
                legendItem(color: Color.green.opacity(0.78), label: isChinese ? "入链" : "In")
            }
            if graph.nodes.contains(where: { $0.hopDistance >= 2 }) {
                legendItem(color: Color.secondary.opacity(0.75), label: isChinese ? "二级" : "2-hop")
            }
            Spacer(minLength: 0)
        }
    }

    private func brokenLinksRow(_ broken: [LeafspanResolvedLink]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                Text(isChinese ? "断链（\(broken.count)）" : "Broken links (\(broken.count))")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            ForEach(broken.prefix(5)) { item in
                if let root, let centerURL,
                   LeafspanBrokenLinkNoteCreator.proposedNoteURL(
                       for: item.link.rawTarget,
                       relativeTo: centerURL,
                       workspaceRoot: root
                   ) != nil {
                    Button {
                        do {
                            let created = try LeafspanBrokenLinkNoteCreator.createMissingNote(
                                for: item.link.rawTarget,
                                relativeTo: centerURL,
                                workspaceRoot: root
                            )
                            brokenLinkCreationError = nil
                            onOpenPath(created.path)
                        } catch {
                            brokenLinkCreationError = error.localizedDescription
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 9.5))
                                .foregroundStyle(theme.brandAccent)
                            Text(item.link.rawTarget)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(isChinese ? "新建并打开「\(item.link.rawTarget)」" : "Create and open \"\(item.link.rawTarget)\"")
                    .accessibilityLabel(isChinese ? "新建并打开「\(item.link.rawTarget)」" : "Create and open \"\(item.link.rawTarget)\"")
                } else {
                    Text(item.link.rawTarget)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityIdentifier("pks-inspector-graph-broken-links")
    }

    private func legendItem(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func iconName(for kind: LeafspanIndexedDocumentKind) -> String {
        switch kind {
        case .markdown: return "doc.text"
        case .leafnote: return "scribble.variable"
        case .pdf: return "doc.richtext"
        case .other: return "doc"
        }
    }

    private func nodeColor(for node: LeafspanDocumentLinkNode) -> Color {
        if node.isCenter { return theme.brandAccent }
        switch node.directionFromCenter {
        case .bidirectional: return theme.brandAccent
        case .outgoing: return Color.blue.opacity(0.82)
        case .incoming: return Color.green.opacity(0.78)
        case nil: return Color.secondary.opacity(0.75)
        }
    }

    private func edgeColor(for direction: LeafspanDocumentLinkDirection, highlighted: Bool) -> Color {
        let alpha: Double = highlighted ? 0.76 : 0.30
        switch direction {
        case .bidirectional: return theme.brandAccent.opacity(alpha)
        case .outgoing: return Color.blue.opacity(alpha)
        case .incoming: return Color.green.opacity(alpha)
        }
    }

    private func tooltip(for node: LeafspanDocumentLinkNode) -> String {
        let role: String
        if node.isCenter {
            role = isChinese ? "当前文档" : "Current document"
        } else {
            switch node.directionFromCenter {
            case .bidirectional: role = isChinese ? "双向链接" : "Mutual link"
            case .outgoing: role = isChinese ? "出链" : "Outgoing link"
            case .incoming: role = isChinese ? "反向链接" : "Backlink"
            case nil: role = isChinese ? "展开节点" : "Expanded node"
            }
        }
        return "\(node.title) · \(role)"
    }
}
