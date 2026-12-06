import LeafspanShared
import SwiftUI

struct IPadCanvasNodeSwatch: Identifiable {
    let id: String
    let fillHex: String?
    let strokeHex: String?
    let previewColor: Color

    static let palette: [IPadCanvasNodeSwatch] = [
        .init(id: "default", fillHex: nil, strokeHex: nil, previewColor: Color(uiColor: .systemGray3)),
        .init(id: "blue", fillHex: "#EBF3FE", strokeHex: "#2E5C94", previewColor: Color(red: 0.18, green: 0.36, blue: 0.58)),
        .init(id: "emerald", fillHex: "#E8F7EE", strokeHex: "#2E7D63", previewColor: Color(red: 0.18, green: 0.49, blue: 0.39)),
        .init(id: "amber", fillHex: "#FEF4DC", strokeHex: "#B86B22", previewColor: Color(red: 0.72, green: 0.42, blue: 0.13)),
        .init(id: "rose", fillHex: "#FCEAEA", strokeHex: "#C23B4B", previewColor: Color(red: 0.76, green: 0.23, blue: 0.29)),
        .init(id: "violet", fillHex: "#F2ECFE", strokeHex: "#6853A6", previewColor: Color(red: 0.41, green: 0.33, blue: 0.65)),
    ]
}

struct IPadCanvasDiagramOverlay: View {
    let nodes: [LeafspanCanvasNode]
    let connectors: [LeafspanCanvasConnector]
    @ObservedObject var viewport: IPadCanvasViewportState
    private var contentOffset: CGPoint { viewport.contentOffset }
    private var zoomScale: CGFloat { viewport.zoomScale }
    var isReadOnly: Bool = false
    var isInteractive: Bool = true
    @Binding var selectedNodeID: String?
    @Binding var connectingFromNodeID: String?
    let onMoveNode: (String, CGPoint) -> Void
    let onResizeNode: (String, CGSize) -> Void
    let onStyleNode: (String, String?, String?) -> Void
    let onDuplicateNode: (LeafspanCanvasNode) -> Void
    let onSelectNode: (String) -> Void
    let onStartConnect: (String, LeafspanCanvasConnectorStyle) -> Void
    let onEditNode: (LeafspanCanvasNode) -> Void
    let onDeleteNode: (String) -> Void
    let onDeleteConnector: (String) -> Void
    let onDisconnectNode: (String) -> Void
    let onAddConnectedStep: (LeafspanCanvasNode) -> Void
    let onEditConnector: (LeafspanCanvasConnector) -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var dragOffsets: [String: CGSize] = [:]
    @State private var resizeDeltas: [String: CGSize] = [:]
    @State private var activeGuideX: CGFloat?
    @State private var activeGuideY: CGFloat?

    var body: some View {
        GeometryReader { geo in
        ZStack {
            // Edge-snapped vector connector arrows
            Canvas { context, canvasBounds in
                if let guideX = activeGuideX {
                    var vPath = Path()
                    vPath.move(to: CGPoint(x: guideX, y: 0))
                    vPath.addLine(to: CGPoint(x: guideX, y: canvasBounds.height))
                    context.stroke(
                        vPath,
                        with: .color(appearance.theme.accent.opacity(0.65)),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                    )
                }
                if let guideY = activeGuideY {
                    var hPath = Path()
                    hPath.move(to: CGPoint(x: 0, y: guideY))
                    hPath.addLine(to: CGPoint(x: canvasBounds.width, y: guideY))
                    context.stroke(
                        hPath,
                        with: .color(appearance.theme.accent.opacity(0.65)),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                    )
                }
                let nodesByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
                for connector in connectors {
                    guard let from = nodesByID[connector.fromNodeID],
                          let to = nodesByID[connector.toNodeID] else { continue }
                    let c1 = effectiveCenter(for: from)
                    let c2 = effectiveCenter(for: to)
                    let s1 = effectiveSize(for: from)
                    let s2 = effectiveSize(for: to)

                    let start = edgeAnchor(center: c1, size: s1, shape: from.shape, toward: c2)
                    let end = edgeAnchor(center: c2, size: s2, shape: to.shape, toward: c1)

                    let sketch = LeafspanSketchGeometry.connectorStroke(
                        from: start,
                        to: end,
                        style: connector.style,
                        seed: connector.id,
                        roughness: max(0.7, min(1.3, zoomScale))
                    )
                    var path = Path()
                    if let first = sketch.points.first {
                        path.move(to: first.cgPoint)
                        for pt in sketch.points.dropFirst() {
                            path.addLine(to: pt.cgPoint)
                        }
                    }
                    let tipAngle: CGFloat
                    if sketch.points.count >= 2 {
                        let prev = sketch.points[sketch.points.count - 2].cgPoint
                        let last = sketch.points[sketch.points.count - 1].cgPoint
                        tipAngle = atan2(last.y - prev.y, last.x - prev.x)
                    } else {
                        tipAngle = atan2(end.y - start.y, end.x - start.x)
                    }

                    let strokeStyle: StrokeStyle = connector.style == .dashed
                        ? StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 5])
                        : StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)

                    context.stroke(
                        path,
                        with: .color(appearance.theme.accent.opacity(0.85)),
                        style: strokeStyle
                    )

                    let arrowLen: CGFloat = max(8, 10.5 * zoomScale)
                    var head = Path()
                    head.move(to: end)
                    head.addLine(to: CGPoint(
                        x: end.x - arrowLen * cos(tipAngle - .pi / 6),
                        y: end.y - arrowLen * sin(tipAngle - .pi / 6)
                    ))
                    head.move(to: end)
                    head.addLine(to: CGPoint(
                        x: end.x - arrowLen * cos(tipAngle + .pi / 6),
                        y: end.y - arrowLen * sin(tipAngle + .pi / 6)
                    ))
                    context.stroke(
                        head,
                        with: .color(appearance.theme.accent),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round)
                    )
                }
            }
            .allowsHitTesting(false)

            if isInteractive && !isReadOnly && (selectedNodeID != nil || connectingFromNodeID != nil) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedNodeID = nil
                        connectingFromNodeID = nil
                    }
            }

            // Interactive draggable & resizable Excalidraw-style nodes
            ForEach(nodes) { node in
                let isSelected = selectedNodeID == node.id
                let isConnectSource = connectingFromNodeID == node.id
                let screenPos = effectiveCenter(for: node)
                let size = effectiveSize(for: node)

                let placeBarBelow = (screenPos.y - size.height / 2) < 145
                let barHalfW: CGFloat = 165
                let minCenterX = barHalfW + 12
                let maxCenterX = max(minCenterX, geo.size.width - barHalfW - 12)
                let barOffsetX = min(maxCenterX, max(minCenterX, screenPos.x)) - screenPos.x

                nodeView(node, size: size, isSelected: isSelected, isConnectSource: isConnectSource)
                    .overlay(alignment: placeBarBelow ? .bottom : .top) {
                        if isSelected && !isReadOnly {
                            nodeActionBar(for: node)
                                .offset(x: barOffsetX, y: placeBarBelow ? 52 : -52)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if isSelected && !isReadOnly {
                            resizeHandle(for: node)
                        }
                    }
                    .position(x: screenPos.x, y: screenPos.y)
                    .gesture(
                        DragGesture(minimumDistance: 5)
                            .onChanged { value in
                                let snapped = snapDrag(for: node, rawTranslation: value.translation)
                                dragOffsets[node.id] = snapped.screenOffset
                                activeGuideX = snapped.guideX
                                activeGuideY = snapped.guideY
                            }
                            .onEnded { value in
                                let snapped = snapDrag(for: node, rawTranslation: value.translation)
                                dragOffsets[node.id] = nil
                                activeGuideX = nil
                                activeGuideY = nil
                                onMoveNode(node.id, snapped.canvasPoint)
                            }
                    )
                    .onTapGesture(count: 2) {
                        guard isInteractive && !isReadOnly else { return }
                        onEditNode(node)
                    }
                    .onTapGesture {
                        guard isInteractive && !isReadOnly else { return }
                        onSelectNode(node.id)
                    }
                    .allowsHitTesting(isInteractive && !isReadOnly)
                    .zIndex(isSelected ? 10 : 1)
            }

            let nodesByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
            ForEach(connectors) { connector in
                if let from = nodesByID[connector.fromNodeID],
                   let to = nodesByID[connector.toNodeID] {
                    let c1 = effectiveCenter(for: from)
                    let c2 = effectiveCenter(for: to)
                    let s1 = effectiveSize(for: from)
                    let s2 = effectiveSize(for: to)
                    let start = edgeAnchor(center: c1, size: s1, shape: from.shape, toward: c2)
                    let end = edgeAnchor(center: c2, size: s2, shape: to.shape, toward: c1)
                    let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
                    let isAttachedToSelected = (selectedNodeID != nil)
                        && (connector.fromNodeID == selectedNodeID || connector.toNodeID == selectedNodeID)
                    let labelText = connector.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                    if !labelText.isEmpty || (isInteractive && !isReadOnly && isAttachedToSelected) {
                        HStack(spacing: 4) {
                            if !labelText.isEmpty {
                                Text(labelText)
                                    .font(.system(size: max(10, 12 * zoomScale), weight: .medium))
                                    .foregroundStyle(appearance.theme.ink)
                                    .lineLimit(2)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(appearance.theme.canvas)
                                            .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.8))
                                    )
                                    .onTapGesture {
                                        guard isInteractive && !isReadOnly else { return }
                                        onEditConnector(connector)
                                    }
                            } else if isInteractive && !isReadOnly && isAttachedToSelected {
                                Button {
                                    onEditConnector(connector)
                                } label: {
                                    Image(systemName: "tag")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(appearance.theme.accent)
                                        .frame(width: 24, height: 24)
                                        .background(
                                            Circle()
                                                .fill(appearance.theme.canvas)
                                                .overlay(Circle().strokeBorder(appearance.theme.accent.opacity(0.6), lineWidth: 1))
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(String(localized: "Edit Arrow"))
                            }

                            if isInteractive && !isReadOnly && isAttachedToSelected {
                                Button {
                                    onDeleteConnector(connector.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 22, height: 22)
                                        .background(Circle().fill(Color.red.opacity(0.85)))
                                        .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(String(localized: "Delete Arrow"))
                            }
                        }
                        .position(x: mid.x, y: mid.y)
                        .allowsHitTesting(isInteractive && !isReadOnly)
                        .zIndex(isAttachedToSelected ? 20 : 5)
                    }
                }
            }
        }
        }
    }

    private func snapDrag(
        for node: LeafspanCanvasNode,
        rawTranslation: CGSize
    ) -> (screenOffset: CGSize, canvasPoint: CGPoint, guideX: CGFloat?, guideY: CGFloat?) {
        let safeZoom = max(0.2, zoomScale)
        let threshold = 8.0 / safeZoom
        var targetX = CGFloat(node.x) + rawTranslation.width / safeZoom
        var targetY = CGFloat(node.y) + rawTranslation.height / safeZoom
        let halfW = CGFloat(node.width) / 2
        let halfH = CGFloat(node.height) / 2

        var bestDX = threshold
        var snappedCanvasGuideX: CGFloat?
        var bestDY = threshold
        var snappedCanvasGuideY: CGFloat?

        for other in nodes where other.id != node.id {
            let ox = CGFloat(other.x)
            let oy = CGFloat(other.y)
            let oHalfW = CGFloat(other.width) / 2
            let oHalfH = CGFloat(other.height) / 2

            let xPairs: [(CGFloat, CGFloat, CGFloat)] = [
                (targetX, ox, ox),
                (targetX - halfW, ox - oHalfW, ox - oHalfW),
                (targetX + halfW, ox + oHalfW, ox + oHalfW),
            ]
            for (src, dst, guide) in xPairs {
                let delta = abs(src - dst)
                if delta < bestDX {
                    bestDX = delta
                    targetX += (dst - src)
                    snappedCanvasGuideX = guide
                }
            }

            let yPairs: [(CGFloat, CGFloat, CGFloat)] = [
                (targetY, oy, oy),
                (targetY - halfH, oy - oHalfH, oy - oHalfH),
                (targetY + halfH, oy + oHalfH, oy + oHalfH),
            ]
            for (src, dst, guide) in yPairs {
                let delta = abs(src - dst)
                if delta < bestDY {
                    bestDY = delta
                    targetY += (dst - src)
                    snappedCanvasGuideY = guide
                }
            }
        }

        let snappedScreenOffset = CGSize(
            width: (targetX - CGFloat(node.x)) * safeZoom,
            height: (targetY - CGFloat(node.y)) * safeZoom
        )
        let guideScreenX = snappedCanvasGuideX.map { $0 * safeZoom - contentOffset.x }
        let guideScreenY = snappedCanvasGuideY.map { $0 * safeZoom - contentOffset.y }
        return (snappedScreenOffset, CGPoint(x: targetX, y: targetY), guideScreenX, guideScreenY)
    }

    private func effectiveCenter(for node: LeafspanCanvasNode) -> CGPoint {
        let offset = dragOffsets[node.id] ?? .zero
        return CGPoint(
            x: CGFloat(node.x) * zoomScale - contentOffset.x + offset.width,
            y: CGFloat(node.y) * zoomScale - contentOffset.y + offset.height
        )
    }

    private func effectiveSize(for node: LeafspanCanvasNode) -> CGSize {
        let delta = resizeDeltas[node.id] ?? .zero
        let w = max(80 * zoomScale, CGFloat(node.width) * zoomScale + delta.width)
        let h = max(40 * zoomScale, CGFloat(node.height) * zoomScale + delta.height)
        return CGSize(width: w, height: h)
    }

    private func edgeAnchor(
        center: CGPoint,
        size: CGSize,
        shape: LeafspanCanvasNodeShape,
        toward target: CGPoint
    ) -> CGPoint {
        let dx = target.x - center.x
        let dy = target.y - center.y
        let halfW = max(1, size.width / 2) + 4
        let halfH = max(1, size.height / 2) + 4
        if abs(dx) < 0.001 && abs(dy) < 0.001 {
            return center
        }
        let t: CGFloat
        switch shape {
        case .diamond:
            let denom = abs(dx) / halfW + abs(dy) / halfH
            t = denom > 0.0001 ? (1.0 / denom) : 1.0
        case .ellipse:
            let nx = dx / halfW
            let ny = dy / halfH
            let denom = sqrt(nx * nx + ny * ny)
            t = denom > 0.0001 ? (1.0 / denom) : 1.0
        case .rectangle, .rounded, .sticky, .text:
            let tx = abs(dx) > 0.001 ? halfW / abs(dx) : .greatestFiniteMagnitude
            let ty = abs(dy) > 0.001 ? halfH / abs(dy) : .greatestFiniteMagnitude
            t = min(tx, ty)
        }
        return CGPoint(x: center.x + dx * t, y: center.y + dy * t)
    }

    private func colorFromHex(_ hex: String?) -> Color? {
        guard let hex, !hex.isEmpty else { return nil }
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else { return nil }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0
        )
    }

    @ViewBuilder
    private func nodeView(
        _ node: LeafspanCanvasNode,
        size: CGSize,
        isSelected: Bool,
        isConnectSource: Bool
    ) -> some View {
        let customFill = colorFromHex(node.fillColorHex)
        let customStroke = colorFromHex(node.strokeColorHex)
        let borderColor = isConnectSource
            ? Color.orange
            : (isSelected ? appearance.theme.accent : (customStroke ?? appearance.theme.hairline.opacity(1.6)))
        let borderWidth: CGFloat = (isSelected || isConnectSource) ? 2 : 1.2

        ZStack {
            switch node.shape {
            case .rectangle:
                RoundedRectangle(cornerRadius: 10 * zoomScale, style: .continuous)
                    .fill(customFill ?? appearance.theme.canvas)
                    .overlay(
                        IPadSketchOutlineShape(shape: .rectangle, seed: node.id)
                            .stroke(borderColor, style: StrokeStyle(lineWidth: borderWidth, lineCap: .round, lineJoin: .round))
                    )
            case .rounded:
                Capsule(style: .continuous)
                    .fill(customFill ?? appearance.theme.selectionFill)
                    .overlay(
                        IPadSketchOutlineShape(shape: .rounded, seed: node.id)
                            .stroke(borderColor, style: StrokeStyle(lineWidth: borderWidth, lineCap: .round, lineJoin: .round))
                    )
            case .ellipse:
                Ellipse()
                    .fill(customFill ?? appearance.theme.canvas)
                    .overlay(
                        IPadSketchOutlineShape(shape: .ellipse, seed: node.id)
                            .stroke(borderColor, style: StrokeStyle(lineWidth: borderWidth, lineCap: .round, lineJoin: .round))
                    )
            case .diamond:
                IPadDiamondShape()
                    .fill(customFill ?? appearance.theme.surface)
                    .overlay(
                        IPadSketchOutlineShape(shape: .diamond, seed: node.id)
                            .stroke(borderColor, style: StrokeStyle(lineWidth: borderWidth, lineCap: .round, lineJoin: .round))
                    )
            case .text:
                RoundedRectangle(cornerRadius: 8 * zoomScale, style: .continuous)
                    .fill(customFill?.opacity(0.6) ?? Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8 * zoomScale, style: .continuous)
                            .strokeBorder(
                                isSelected ? appearance.theme.accent.opacity(0.8) : Color.clear,
                                style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                            )
                    )
            case .sticky:
                RoundedRectangle(cornerRadius: 12 * zoomScale, style: .continuous)
                    .fill(customFill ?? Color.yellow.opacity(0.18))
                    .overlay(
                        IPadSketchOutlineShape(shape: .sticky, seed: node.id)
                            .stroke(isSelected ? appearance.theme.accent : (customStroke ?? Color.orange.opacity(0.45)), style: StrokeStyle(lineWidth: borderWidth, lineCap: .round, lineJoin: .round))
                    )
            }

            Text(node.title)
                .font(.system(size: max(10.5, 14.0 * zoomScale), weight: node.shape == .text ? .medium : .semibold))
                .foregroundStyle(customFill != nil ? Color(red: 0.14, green: 0.16, blue: 0.20) : appearance.theme.ink)
                .multilineTextAlignment(node.shape == .sticky ? .leading : .center)
                .lineLimit(nil)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, (node.shape == .diamond ? 26 : 14) * zoomScale)
                .padding(.vertical, (node.shape == .diamond ? 14 : 10) * zoomScale)
        }
        .frame(width: size.width, height: size.height)
        .shadow(
            color: node.shape == .text ? .clear : Color.black.opacity(isSelected ? 0.12 : 0.05),
            radius: isSelected ? 10 : 5,
            y: 2
        )
    }

    private func resizeHandle(for node: LeafspanCanvasNode) -> some View {
        ZStack {
            Color.clear
                .frame(width: 44, height: 44)
            Circle()
                .fill(appearance.theme.canvas)
                .frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(appearance.theme.accent, lineWidth: 2))
                .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
        }
        .contentShape(Rectangle())
        .offset(x: 16, y: 16)
        .highPriorityGesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    resizeDeltas[node.id] = value.translation
                }
                .onEnded { value in
                    let safeZoom = max(0.2, zoomScale)
                    let newSize = CGSize(
                        width: max(80, CGFloat(node.width) + value.translation.width / safeZoom),
                        height: max(44, CGFloat(node.height) + value.translation.height / safeZoom)
                    )
                    resizeDeltas[node.id] = nil
                    onResizeNode(node.id, newSize)
                }
        )
    }

    private func nodeActionBar(for node: LeafspanCanvasNode) -> some View {
        IPadFloatingGlassPill(cornerRadius: 14) {
            HStack(spacing: 4) {
                Button { onEditNode(node) } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)

                // Excalidraw pastel color swatches
                HStack(spacing: 5) {
                    ForEach(IPadCanvasNodeSwatch.palette) { swatch in
                        let active = node.fillColorHex == swatch.fillHex
                        Button {
                            onStyleNode(node.id, swatch.fillHex, swatch.strokeHex)
                        } label: {
                            Circle()
                                .fill(swatch.previewColor)
                                .frame(width: 14, height: 14)
                                .overlay(
                                    Circle()
                                        .strokeBorder(appearance.theme.ink, lineWidth: active ? 1.8 : 0)
                                        .padding(-2)
                                )
                                .frame(width: 20, height: 28)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)

                Menu {
                    Button { onAddConnectedStep(node) } label: {
                        Label(String(localized: "Add Connected Step"), systemImage: "arrow.down.right.circle")
                    }
                    Divider()
                    Button { onStartConnect(node.id, .curved) } label: {
                        Label(String(localized: "Curved Arrow"), systemImage: "arrow.up.right")
                    }
                    Button { onStartConnect(node.id, .straight) } label: {
                        Label(String(localized: "Straight Arrow"), systemImage: "arrow.right")
                    }
                    Button { onStartConnect(node.id, .dashed) } label: {
                        Label(String(localized: "Dashed Arrow"), systemImage: "ellipsis")
                    }
                    if connectors.contains(where: { $0.fromNodeID == node.id || $0.toNodeID == node.id }) {
                        Divider()
                        Button(role: .destructive) { onDisconnectNode(node.id) } label: {
                            Label(String(localized: "Disconnect Arrows"), systemImage: "link.badge.minus")
                        }
                    }
                } label: {
                    Image(systemName: "arrow.right.circle")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(connectingFromNodeID == node.id ? Color.orange : appearance.theme.accent)
                        .frame(width: 30, height: 30)
                } primaryAction: {
                    onStartConnect(node.id, .curved)
                }

                Button { onDuplicateNode(node) } label: {
                    Image(systemName: "plus.square.on.square")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(appearance.theme.ink)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)

                Button { onDeleteNode(node.id) } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.red.opacity(0.85))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
        }
    }
}

private struct IPadSketchOutlineShape: Shape {
    let shape: LeafspanCanvasNodeShape
    let seed: String

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let strokes = LeafspanSketchGeometry.shapeStrokes(for: shape, in: rect, seed: seed, roughness: 1.0)
        for stroke in strokes {
            guard let first = stroke.points.first else { continue }
            path.move(to: first.cgPoint)
            for pt in stroke.points.dropFirst() {
                path.addLine(to: pt.cgPoint)
            }
            if stroke.closed {
                path.closeSubpath()
            }
        }
        return path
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
