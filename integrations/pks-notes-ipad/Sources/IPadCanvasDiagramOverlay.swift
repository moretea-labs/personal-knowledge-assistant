import LeafspanShared
import SwiftUI

struct IPadCanvasDiagramOverlay: View {
    let nodes: [LeafspanCanvasNode]
    let connectors: [LeafspanCanvasConnector]
    let contentOffset: CGPoint
    let zoomScale: CGFloat
    var isReadOnly: Bool = false
    @Binding var selectedNodeID: String?
    @Binding var connectingFromNodeID: String?
    let onMoveNode: (String, CGPoint) -> Void
    let onSelectNode: (String) -> Void
    let onStartConnect: (String) -> Void
    let onEditNode: (LeafspanCanvasNode) -> Void
    let onDeleteNode: (String) -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var dragOffsets: [String: CGSize] = [:]

    var body: some View {
        ZStack {
            // Vector connector arrows
            Canvas { context, _ in
                let nodesByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
                for connector in connectors {
                    guard let from = nodesByID[connector.fromNodeID],
                          let to = nodesByID[connector.toNodeID] else { continue }
                    let p1 = effectiveCenter(for: from)
                    let p2 = effectiveCenter(for: to)

                    var path = Path()
                    path.move(to: p1)
                    let midY = (p1.y + p2.y) / 2
                    path.addCurve(
                        to: p2,
                        control1: CGPoint(x: p1.x, y: midY),
                        control2: CGPoint(x: p2.x, y: midY)
                    )
                    context.stroke(
                        path,
                        with: .color(appearance.theme.accent.opacity(0.8)),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                    )

                    // Arrowhead at target edge midpoint
                    let angle = atan2(p2.y - midY, p2.x - p1.x)
                    let arrowLen: CGFloat = 10 * zoomScale
                    let tip = CGPoint(
                        x: p2.x - cos(angle) * min(CGFloat(to.width), CGFloat(to.height)) * zoomScale * 0.42,
                        y: p2.y - sin(angle) * min(CGFloat(to.width), CGFloat(to.height)) * zoomScale * 0.42
                    )
                    var head = Path()
                    head.move(to: tip)
                    head.addLine(to: CGPoint(
                        x: tip.x - arrowLen * cos(angle - .pi / 6),
                        y: tip.y - arrowLen * sin(angle - .pi / 6)
                    ))
                    head.move(to: tip)
                    head.addLine(to: CGPoint(
                        x: tip.x - arrowLen * cos(angle + .pi / 6),
                        y: tip.y - arrowLen * sin(angle + .pi / 6)
                    ))
                    context.stroke(
                        head,
                        with: .color(appearance.theme.accent),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round)
                    )
                }
            }
            .allowsHitTesting(false)

            // Interactive draggable flowchart nodes
            ForEach(nodes) { node in
                let isSelected = selectedNodeID == node.id
                let isConnectSource = connectingFromNodeID == node.id

                let screenPos = effectiveCenter(for: node)
                nodeView(node, isSelected: isSelected, isConnectSource: isConnectSource)
                    .scaleEffect(zoomScale)
                    .overlay(alignment: .top) {
                        if isSelected && !isReadOnly {
                            nodeActionBar(for: node)
                                .offset(y: -(CGFloat(node.height) * zoomScale * 0.5) - 26)
                        }
                    }
                    .position(x: screenPos.x, y: screenPos.y)
                    .gesture(
                        DragGesture(minimumDistance: 4)
                            .onChanged { value in
                                dragOffsets[node.id] = value.translation
                            }
                            .onEnded { value in
                                let safeZoom = max(0.2, zoomScale)
                                let finalPoint = CGPoint(
                                    x: CGFloat(node.x) + value.translation.width / safeZoom,
                                    y: CGFloat(node.y) + value.translation.height / safeZoom
                                )
                                dragOffsets[node.id] = nil
                                onMoveNode(node.id, finalPoint)
                            }
                    )
                    .onTapGesture {
                        guard !isReadOnly else { return }
                        onSelectNode(node.id)
                    }
                    .allowsHitTesting(!isReadOnly)
            }
        }
    }

    private func effectiveCenter(for node: LeafspanCanvasNode) -> CGPoint {
        let offset = dragOffsets[node.id] ?? .zero
        return CGPoint(
            x: CGFloat(node.x) * zoomScale - contentOffset.x + offset.width,
            y: CGFloat(node.y) * zoomScale - contentOffset.y + offset.height
        )
    }

    @ViewBuilder
    private func nodeView(
        _ node: LeafspanCanvasNode,
        isSelected: Bool,
        isConnectSource: Bool
    ) -> some View {
        let borderColor = isConnectSource
            ? Color.orange
            : (isSelected ? appearance.theme.accent : appearance.theme.hairline.opacity(1.5))
        let borderWidth: CGFloat = (isSelected || isConnectSource) ? 2 : 1

        ZStack {
            switch node.shape {
            case .rectangle:
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(appearance.theme.canvas)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(borderColor, lineWidth: borderWidth)
                    )
            case .rounded:
                Capsule(style: .continuous)
                    .fill(appearance.theme.selectionFill)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(borderColor, lineWidth: borderWidth)
                    )
            case .diamond:
                IPadDiamondShape()
                    .fill(appearance.theme.surface)
                    .overlay(
                        IPadDiamondShape()
                            .stroke(borderColor, lineWidth: borderWidth)
                    )
            case .sticky:
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.yellow.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isSelected ? appearance.theme.accent : Color.orange.opacity(0.35), lineWidth: borderWidth)
                    )
            }

            Text(node.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(appearance.theme.ink)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, node.shape == .diamond ? 24 : 12)
                .padding(.vertical, 8)
        }
        .frame(width: CGFloat(node.width), height: CGFloat(node.height))
        .shadow(color: Color.black.opacity(isSelected ? 0.12 : 0.05), radius: isSelected ? 10 : 5, y: 2)
    }

    private func nodeActionBar(for node: LeafspanCanvasNode) -> some View {
        IPadFloatingGlassPill(cornerRadius: 14) {
            HStack(spacing: 4) {
                Button {
                    onEditNode(node)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .frame(width: 32, height: 30)
                }
                .buttonStyle(.plain)

                Button {
                    onStartConnect(node.id)
                } label: {
                    Image(systemName: "arrow.right.circle")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(connectingFromNodeID == node.id ? Color.orange : appearance.theme.accent)
                        .frame(width: 32, height: 30)
                }
                .buttonStyle(.plain)

                Button {
                    onDeleteNode(node.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.red.opacity(0.85))
                        .frame(width: 32, height: 30)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
        }
    }
}

private struct IPadDiamondShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}
