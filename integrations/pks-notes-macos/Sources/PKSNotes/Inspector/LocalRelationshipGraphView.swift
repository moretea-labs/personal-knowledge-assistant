import LeafspanShared
import SwiftUI

// Compact 1-hop local relationship graph rendered at the top of the macOS Inspector Relationships tab.
// Displays outgoing links, incoming backlinks, mutual links, and shared #tag neighbors with click-to-open.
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

    @State private var tagIndex: LeafspanTagIndex?
    @State private var hoveredNodeID: String?

    private var isChinese: Bool {
        language.resolved == .simplifiedChinese
    }

    private var centerID: String {
        centerURL?.standardizedFileURL.path ?? centerTitle
    }

    private var outgoingInputs: [LeafspanLocalGraphBuilder.NeighborInput] {
        var inputs: [LeafspanLocalGraphBuilder.NeighborInput] = []
        for presentation in outgoingLinks {
            switch presentation.kind {
            case .leafspanNote, .leafspanPDF, .workspaceFile:
                let rawTarget = presentation.link.target
                let label = MindMapOutline.displayMarkdownLinkLabel(presentation.link.label)
                if let centerURL,
                   let root,
                   let parsedURL = URL(string: rawTarget) ?? URL(string: rawTarget.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? rawTarget),
                   let resolved = WorkspaceFiles.resolve(parsedURL, from: centerURL, in: root) {
                    let stdPath = resolved.standardizedFileURL.path
                    inputs.append(.init(
                        id: stdPath,
                        title: label.isEmpty ? resolved.deletingPathExtension().lastPathComponent : label,
                        targetPath: stdPath
                    ))
                } else {
                    inputs.append(.init(
                        id: "link:" + rawTarget,
                        title: label.isEmpty ? rawTarget : label,
                        targetPath: nil
                    ))
                }
            case .currentDocument, .web, .unavailable:
                continue
            }
        }
        return inputs
    }

    private var incomingInputs: [LeafspanLocalGraphBuilder.NeighborInput] {
        backlinks.map { backlink in
            let stdPath = backlink.source.standardizedFileURL.path
            return LeafspanLocalGraphBuilder.NeighborInput(
                id: stdPath,
                title: backlink.title,
                targetPath: stdPath
            )
        }
    }

    private var graph: LeafspanLocalGraph {
        LeafspanLocalGraphBuilder.build(
            centerID: centerID,
            centerTitle: centerTitle,
            outgoing: outgoingInputs,
            incoming: incomingInputs,
            tagIndex: tagIndex,
            maxNeighbors: 10
        )
    }

    var body: some View {
        let current = graph
        VStack(alignment: .leading, spacing: 6) {
            if !current.isEmpty {
                HStack(spacing: 6) {
                    Text(isChinese ? "本地关系图谱" : "Local Graph")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(isChinese ? "\(current.neighbors.count) 个关联" : "\(current.neighbors.count) linked")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14)

                graphCard(current)
                    .padding(.horizontal, 10)

                legendRow(for: current)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }
        }
        .task(id: root?.standardizedFileURL.path) {
            guard let root else {
                tagIndex = nil
                return
            }
            let built = await Task.detached(priority: .utility) {
                LeafspanTagIndex.build(root: root)
            }.value
            guard !Task.isCancelled else { return }
            tagIndex = built
        }
    }

    private func graphCard(_ graph: LeafspanLocalGraph) -> some View {
        GeometryReader { geo in
            let size = geo.size
            let centerPoint = CGPoint(
                x: graph.center.normalizedPosition.x * size.width,
                y: graph.center.normalizedPosition.y * size.height
            )

            ZStack {
                Canvas { context, canvasSize in
                    let cPt = CGPoint(
                        x: graph.center.normalizedPosition.x * canvasSize.width,
                        y: graph.center.normalizedPosition.y * canvasSize.height
                    )
                    for node in graph.neighbors {
                        let nPt = CGPoint(
                            x: node.normalizedPosition.x * canvasSize.width,
                            y: node.normalizedPosition.y * canvasSize.height
                        )
                        var path = Path()
                        path.move(to: cPt)
                        path.addLine(to: nPt)

                        let highlighted = hoveredNodeID == node.id
                        let strokeColor = edgeColor(for: node.relation, highlighted: highlighted)
                        if node.relation == .sharedTag {
                            context.stroke(
                                path,
                                with: .color(strokeColor),
                                style: StrokeStyle(lineWidth: highlighted ? 1.5 : 1.0, dash: [3, 3])
                            )
                        } else {
                            context.stroke(
                                path,
                                with: .color(strokeColor),
                                lineWidth: highlighted ? 1.75 : 1.15
                            )
                        }
                    }
                }
                .allowsHitTesting(false)

                ForEach(graph.neighbors) { node in
                    let pt = CGPoint(
                        x: node.normalizedPosition.x * size.width,
                        y: node.normalizedPosition.y * size.height
                    )
                    neighborButton(node)
                        .position(pt)
                }

                // Center node
                VStack(spacing: 2) {
                    Circle()
                        .fill(theme.brandAccent)
                        .frame(width: 11, height: 11)
                        .overlay {
                            Circle()
                                .strokeBorder(theme.canvas, lineWidth: 2)
                        }
                    Text(graph.center.title)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .frame(maxWidth: 96)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(theme.canvas.opacity(0.92), in: Capsule())
                }
                .position(centerPoint)
                .allowsHitTesting(false)
            }
        }
        .frame(height: 190)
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

    private func neighborButton(_ node: LeafspanGraphNode) -> some View {
        let isHovered = hoveredNodeID == node.id
        return Button {
            if let path = node.targetPath {
                onOpenPath(path)
            } else if node.id.hasPrefix("link:") {
                onOpenLinkTarget(String(node.id.dropFirst(5)))
            }
        } label: {
            VStack(spacing: 2) {
                Circle()
                    .fill(nodeColor(for: node.relation))
                    .frame(width: isHovered ? 10 : 8, height: isHovered ? 10 : 8)
                    .overlay {
                        Circle()
                            .strokeBorder(theme.canvas, lineWidth: 1.5)
                    }
                Text(node.title)
                    .font(.system(size: 9.5, weight: isHovered ? .semibold : .regular))
                    .foregroundStyle(isHovered ? .primary : .secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 78)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(
                        theme.canvas.opacity(isHovered ? 0.96 : 0.82),
                        in: Capsule()
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredNodeID = node.id
            } else if hoveredNodeID == node.id {
                hoveredNodeID = nil
            }
        }
        .pointingHandCursor()
        .help(tooltip(for: node))
        .accessibilityLabel(node.title)
        .accessibilityIdentifier("pks-graph-node-\(node.title)")
    }

    private func legendRow(for graph: LeafspanLocalGraph) -> some View {
        let present = Set(graph.neighbors.map(\.relation))
        return HStack(spacing: 10) {
            if present.contains(.bidirectional) {
                legendItem(color: nodeColor(for: .bidirectional), label: isChinese ? "双向" : "Mutual")
            }
            if present.contains(.outgoing) {
                legendItem(color: nodeColor(for: .outgoing), label: isChinese ? "出链" : "Out")
            }
            if present.contains(.incoming) {
                legendItem(color: nodeColor(for: .incoming), label: isChinese ? "入链" : "In")
            }
            if present.contains(.sharedTag) {
                legendItem(color: nodeColor(for: .sharedTag), label: isChinese ? "同标签" : "Tag")
            }
            Spacer(minLength: 0)
        }
    }

    private func legendItem(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    private func nodeColor(for relation: LeafspanGraphRelationKind) -> Color {
        switch relation {
        case .center:
            return theme.brandAccent
        case .bidirectional:
            return theme.brandAccent
        case .outgoing:
            return Color.blue.opacity(0.82)
        case .incoming:
            return Color.green.opacity(0.78)
        case .sharedTag:
            return Color.orange.opacity(0.78)
        }
    }

    private func edgeColor(for relation: LeafspanGraphRelationKind, highlighted: Bool) -> Color {
        let alpha: Double = highlighted ? 0.72 : 0.28
        switch relation {
        case .center, .bidirectional:
            return theme.brandAccent.opacity(alpha)
        case .outgoing:
            return Color.blue.opacity(alpha)
        case .incoming:
            return Color.green.opacity(alpha)
        case .sharedTag:
            return Color.orange.opacity(alpha)
        }
    }

    private func tooltip(for node: LeafspanGraphNode) -> String {
        let relationText: String
        switch node.relation {
        case .center:
            relationText = isChinese ? "当前文档" : "Current note"
        case .bidirectional:
            relationText = isChinese ? "双向链接" : "Mutual link"
        case .outgoing:
            relationText = isChinese ? "出链" : "Outgoing link"
        case .incoming:
            relationText = isChinese ? "反向链接" : "Backlink"
        case .sharedTag:
            let tags = node.sharedTags.prefix(3).map { "#\($0)" }.joined(separator: " ")
            relationText = isChinese ? "共享标签 \(tags)" : "Shared tags \(tags)"
        }
        return "\(node.title) · \(relationText)"
    }
}
