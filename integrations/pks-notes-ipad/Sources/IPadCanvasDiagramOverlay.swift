import LeafspanShared
import SwiftUI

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
    let onCycleFillStyle: (String) -> Void
    let onCycleFontFamily: (String) -> Void
    let onDuplicateNode: (LeafspanCanvasNode) -> Void
    let onSelectNode: (String) -> Void
    let onStartConnect: (String, LeafspanCanvasConnectorStyle) -> Void
    let onEditNode: (LeafspanCanvasNode) -> Void
    let onDeleteNode: (String) -> Void
    let onDeleteConnector: (String) -> Void
    let onDisconnectNode: (String) -> Void
    let onAddConnectedStep: (LeafspanCanvasNode) -> Void
    let onEditConnector: (LeafspanCanvasConnector) -> Void
    var onQuickAddAtPoint: ((CGPoint) -> Void)? = nil
    var onOpenLink: ((URL) -> Bool)? = nil

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var dragOffsets: [String: CGSize] = [:]
    @State private var resizeDeltas: [String: CGSize] = [:]
    @State private var activeGuideX: CGFloat?
    @State private var activeGuideY: CGFloat?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Edge-snapped Excalidraw hand-drawn connector curves & arrowheads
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

                    let nodesByID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { existing, _ in existing })
                    let inkStrokeColor = appearance.theme.ink.opacity(0.86)
                    let lineWidth = max(1.4, min(2.8, 2.0 * zoomScale))

                    for connector in connectors {
                        guard let from = nodesByID[connector.fromNodeID],
                              let to = nodesByID[connector.toNodeID] else { continue }
                        let c1 = effectiveCenter(for: from)
                        let c2 = effectiveCenter(for: to)
                        let s1 = effectiveSize(for: from)
                        let s2 = effectiveSize(for: to)

                        let start = LeafspanDiagramLayoutEngine.edgeAnchor(center: c1, size: s1, shape: from.shape, toward: c2)
                        let end = LeafspanDiagramLayoutEngine.edgeAnchor(center: c2, size: s2, shape: to.shape, toward: c1)

                        let sketch = LeafspanSketchGeometry.connectorSketch(
                            from: start,
                            to: end,
                            style: connector.style,
                            seed: connector.id,
                            roughness: max(0.7, min(1.3, zoomScale)),
                            arrowLength: max(8.5, 11.5 * zoomScale)
                        )

                        let strokeStyle: StrokeStyle = connector.style == .dashed
                            ? StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: [7, 5])
                            : StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)

                        context.stroke(
                            Path(sketch.curve.cgPath()),
                            with: .color(inkStrokeColor),
                            style: strokeStyle
                        )

                        context.stroke(
                            Path(sketch.arrowhead.cgPath()),
                            with: .color(appearance.theme.ink),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .allowsHitTesting(false)

                if isInteractive && !isReadOnly {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { location in
                            guard let onQuickAddAtPoint else { return }
                            let safeZoom = max(0.2, zoomScale)
                            let canvasPt = CGPoint(
                                x: (location.x + contentOffset.x) / safeZoom,
                                y: (location.y + contentOffset.y) / safeZoom
                            )
                            onQuickAddAtPoint(canvasPt)
                        }
                        .onTapGesture {
                            if selectedNodeID != nil || connectingFromNodeID != nil {
                                selectedNodeID = nil
                                connectingFromNodeID = nil
                            }
                        }
                }

                // Interactive draggable & resizable Excalidraw-style nodes
                ForEach(nodes) { node in
                    let isSelected = selectedNodeID == node.id
                    let isConnectSource = connectingFromNodeID == node.id
                    let screenPos = effectiveCenter(for: node)
                    let size = effectiveSize(for: node)

                    let placeBarBelow = (screenPos.y - size.height / 2) < 145
                    let barHalfW: CGFloat = min(215, max(120, (geo.size.width - 24) / 2))
                    let minCenterX = barHalfW + 12
                    let maxCenterX = max(minCenterX, geo.size.width - barHalfW - 12)
                    let barOffsetX = min(maxCenterX, max(minCenterX, screenPos.x)) - screenPos.x

                    nodeView(node, size: size, isSelected: isSelected, isConnectSource: isConnectSource)
                        .overlay(alignment: placeBarBelow ? .bottom : .top) {
                            if isSelected && !isReadOnly {
                                nodeActionBar(for: node, maxWidth: geo.size.width)
                                    .offset(x: barOffsetX, y: placeBarBelow ? 54 : -54)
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

                let nodesByID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { existing, _ in existing })
                ForEach(connectors) { connector in
                    if let from = nodesByID[connector.fromNodeID],
                       let to = nodesByID[connector.toNodeID] {
                        let c1 = effectiveCenter(for: from)
                        let c2 = effectiveCenter(for: to)
                        let s1 = effectiveSize(for: from)
                        let s2 = effectiveSize(for: to)
                        let start = LeafspanDiagramLayoutEngine.edgeAnchor(center: c1, size: s1, shape: from.shape, toward: c2)
                        let end = LeafspanDiagramLayoutEngine.edgeAnchor(center: c2, size: s2, shape: to.shape, toward: c1)
                        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
                        let isAttachedToSelected = (selectedNodeID != nil)
                            && (connector.fromNodeID == selectedNodeID || connector.toNodeID == selectedNodeID)
                        let labelText = connector.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                        ZStack {
                            // Generous direct tap target on every connector even when unlabeled
                            if isInteractive && !isReadOnly && labelText.isEmpty && !isAttachedToSelected {
                                Circle()
                                    .fill(Color.clear)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Circle())
                                    .onTapGesture {
                                        onEditConnector(connector)
                                    }
                            }

                            if !labelText.isEmpty || (isInteractive && !isReadOnly && isAttachedToSelected) {
                                HStack(spacing: 4) {
                                    if !labelText.isEmpty {
                                        Text(labelText)
                                            .font(
                                                LeafspanSketchFont.swiftUIFont(
                                                    for: connector.effectiveFontFamily,
                                                    size: max(10.5, 13 * zoomScale),
                                                    bold: false
                                                )
                                            )
                                            .foregroundStyle(appearance.theme.ink)
                                            .lineLimit(2)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .fill(appearance.theme.canvas.opacity(0.95))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                            .strokeBorder(appearance.theme.hairline, lineWidth: 0.8)
                                                    )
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
                                                .frame(
                                                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                                                )
                                                .contentShape(Rectangle())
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
                                                .frame(
                                                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                                                )
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(String(localized: "Delete Arrow"))
                                    }
                                }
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

    @ViewBuilder
    private func nodeView(
        _ node: LeafspanCanvasNode,
        size: CGSize,
        isSelected: Bool,
        isConnectSource: Bool
    ) -> some View {
        let customFill = LeafspanDiagramPalette.color(fromHex: node.fillColorHex)
        let customStroke = LeafspanDiagramPalette.color(fromHex: node.strokeColorHex)
        let baseStroke = isConnectSource
            ? Color.orange
            : (isSelected ? appearance.theme.accent : (customStroke ?? appearance.theme.ink.opacity(0.84)))
        let borderWidth: CGFloat = (isSelected || isConnectSource) ? 2.1 : 1.6
        let fillStyle = node.effectiveFillStyle
        let roughness = CGFloat(node.effectiveRoughness)

        ZStack {
            if node.shape == .text {
                RoundedRectangle(cornerRadius: 8 * zoomScale, style: .continuous)
                    .fill(customFill?.opacity(0.45) ?? Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8 * zoomScale, style: .continuous)
                            .strokeBorder(
                                isSelected ? appearance.theme.accent.opacity(0.8) : Color.clear,
                                style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                            )
                    )
            } else {
                // Paper wash base
                baseShapeFill(node.shape, fillStyle: fillStyle, customFill: customFill)

                // Excalidraw hachure / cross-hatch fill layer
                if fillStyle == .hachure || fillStyle == .crossHatch {
                    hachureOverlayLayer(node: node, fillStyle: fillStyle, customFill: customFill, roughness: roughness)
                }

                // Outline strokes (including specialized cylinder/document/subprocess geometry)
                outlineOverlayLayer(
                    node: node,
                    size: size,
                    fillStyle: fillStyle,
                    customFill: customFill,
                    customStroke: customStroke,
                    baseStroke: baseStroke,
                    borderWidth: borderWidth,
                    isSelected: isSelected,
                    isConnectSource: isConnectSource,
                    roughness: roughness
                )
                if node.shape == .subprocess {
                    HStack {
                        Rectangle().fill(baseStroke.opacity(0.75)).frame(width: max(1.1, borderWidth * 0.8))
                        Spacer()
                        Rectangle().fill(baseStroke.opacity(0.75)).frame(width: max(1.1, borderWidth * 0.8))
                    }
                    .padding(.horizontal, max(10, 12 * zoomScale))
                    .padding(.vertical, 1)
                    .allowsHitTesting(false)
                }
            }

            Text(node.title)
                .font(
                    LeafspanSketchFont.swiftUIFont(
                        for: node.effectiveFontFamily,
                        size: max(11.0, 15.0 * zoomScale),
                        bold: node.shape != .text
                    )
                )
                .foregroundStyle(
                    fillStyle == .solid && customFill != nil
                        ? Color(red: 0.12, green: 0.14, blue: 0.18)
                        : appearance.theme.ink
                )
                .multilineTextAlignment(node.shape == .sticky ? .leading : .center)
                .lineLimit(nil)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, horizontalTextPadding(for: node.shape) * zoomScale)
                .padding(.top, (node.shape == .database ? 16 : (node.shape == .diamond ? 14 : 10)) * zoomScale)
                .padding(.bottom, (node.shape == .diamond ? 14 : 10) * zoomScale)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .background(
                    Group {
                        if fillStyle != .solid && node.shape != .text {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(appearance.theme.canvas.opacity(0.78))
                        }
                    }
                )
        }
        .frame(width: size.width, height: size.height)
        .shadow(
            color: node.shape == .text ? .clear : Color.black.opacity(isSelected ? 0.12 : 0.04),
            radius: isSelected ? 10 : 4,
            y: 2
        )
    }

    private func horizontalTextPadding(for shape: LeafspanCanvasNodeShape) -> CGFloat {
        switch shape {
        case .diamond: return 26
        case .parallelogram, .hexagon, .subprocess: return 20
        default: return 14
        }
    }

    @ViewBuilder
    private func hachureOverlayLayer(
        node: LeafspanCanvasNode,
        fillStyle: LeafspanCanvasFillStyle,
        customFill: Color?,
        roughness: CGFloat
    ) -> some View {
        let hachure = LeafspanSketchHachureShape(
            shape: node.shape,
            seed: node.id,
            crossHatch: fillStyle == .crossHatch,
            roughness: roughness
        )
        .stroke(
            (customFill ?? defaultAccentWash(for: node.shape)).opacity(0.68),
            style: StrokeStyle(lineWidth: max(1.0, 1.35 * zoomScale), lineCap: .round)
        )
        if node.shape == .database {
            hachure.clipShape(LeafspanDatabaseShape())
        } else if node.shape == .document {
            hachure.clipShape(LeafspanDocumentShape())
        } else {
            hachure
        }
    }

    @ViewBuilder
    private func outlineOverlayLayer(
        node: LeafspanCanvasNode,
        size: CGSize,
        fillStyle: LeafspanCanvasFillStyle,
        customFill: Color?,
        customStroke: Color?,
        baseStroke: Color,
        borderWidth: CGFloat,
        isSelected: Bool,
        isConnectSource: Bool,
        roughness: CGFloat
    ) -> some View {
        let resolvedStroke: Color = (node.shape == .sticky && customStroke == nil && !isSelected && !isConnectSource)
            ? Color.orange.opacity(0.6)
            : baseStroke
        if node.shape == .database {
            let w = size.width
            let h = size.height
            let ry = min(11 * zoomScale, h * 0.16)
            let capFill = (customFill ?? defaultAccentWash(for: .database)).opacity(fillStyle == .solid ? 0.9 : 0.45)
            Ellipse()
                .fill(capFill)
                .frame(width: max(4, w - 1), height: max(4, ry * 2.1))
                .position(x: w * 0.5, y: ry)
                .allowsHitTesting(false)
            LeafspanDatabaseShape()
                .stroke(resolvedStroke, style: StrokeStyle(lineWidth: borderWidth, lineCap: .round, lineJoin: .round))
                .allowsHitTesting(false)
            if roughness > 0.05 {
                LeafspanDatabaseShape()
                    .stroke(resolvedStroke.opacity(0.55), style: StrokeStyle(lineWidth: max(1.0, borderWidth * 0.78), lineCap: .round, lineJoin: .round))
                    .offset(x: 0.7, y: 0.5)
                    .allowsHitTesting(false)
            }
            Path { p in
                p.move(to: CGPoint(x: 0.5, y: ry))
                p.addCurve(
                    to: CGPoint(x: max(1, w - 0.5), y: ry),
                    control1: CGPoint(x: 0.5, y: ry * 2.15),
                    control2: CGPoint(x: max(1, w - 0.5), y: ry * 2.15)
                )
            }
            .stroke(resolvedStroke.opacity(0.8), style: StrokeStyle(lineWidth: max(1.0, borderWidth * 0.85), lineCap: .round))
            .frame(width: w, height: h)
            .allowsHitTesting(false)
        } else if node.shape == .document {
            LeafspanDocumentShape()
                .stroke(resolvedStroke, style: StrokeStyle(lineWidth: borderWidth, lineCap: .round, lineJoin: .round))
                .allowsHitTesting(false)
            if roughness > 0.05 {
                LeafspanDocumentShape()
                    .stroke(resolvedStroke.opacity(0.55), style: StrokeStyle(lineWidth: max(1.0, borderWidth * 0.78), lineCap: .round, lineJoin: .round))
                    .offset(x: 0.7, y: 0.5)
                    .allowsHitTesting(false)
            }
        } else {
            LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 0, roughness: roughness)
                .stroke(resolvedStroke, style: StrokeStyle(lineWidth: borderWidth, lineCap: .round, lineJoin: .round))
            LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 1, roughness: roughness)
                .stroke(
                    (node.shape == .sticky && customStroke == nil && !isSelected && !isConnectSource
                        ? Color.orange.opacity(0.42)
                        : baseStroke.opacity(0.62)),
                    style: StrokeStyle(lineWidth: max(1.0, borderWidth * 0.78), lineCap: .round, lineJoin: .round)
                )
        }
    }

    private func defaultAccentWash(for shape: LeafspanCanvasNodeShape) -> Color {
        switch shape {
        case .sticky:
            return Color(red: 1.0, green: 0.92, blue: 0.56)
        case .rounded:
            return appearance.theme.accent.opacity(0.32)
        default:
            return appearance.theme.accent.opacity(0.24)
        }
    }

    @ViewBuilder
    private func baseShapeFill(
        _ shape: LeafspanCanvasNodeShape,
        fillStyle: LeafspanCanvasFillStyle,
        customFill: Color?
    ) -> some View {
        let color: Color = {
            if fillStyle == .solid {
                if let customFill { return customFill }
                if shape == .sticky { return Color(red: 1.0, green: 0.95, blue: 0.68) }
                if shape == .rounded { return appearance.theme.selectionFill }
                return appearance.theme.canvas
            } else {
                // Soft paper backing under hachure lines so text stays crisp
                if let customFill { return customFill.opacity(0.22) }
                return appearance.theme.canvas.opacity(0.92)
            }
        }()

        switch shape {
        case .rectangle:
            RoundedRectangle(cornerRadius: 8 * zoomScale, style: .continuous).fill(color)
        case .rounded:
            Capsule(style: .continuous).fill(color)
        case .ellipse:
            Ellipse().fill(color)
        case .diamond:
            LeafspanDiamondShape().fill(color)
        case .sticky:
            RoundedRectangle(cornerRadius: 10 * zoomScale, style: .continuous).fill(color)
        case .parallelogram:
            LeafspanParallelogramShape().fill(color)
        case .hexagon:
            LeafspanHexagonShape().fill(color)
        case .database:
            LeafspanDatabaseShape().fill(color)
        case .document:
            LeafspanDocumentShape().fill(color)
        case .subprocess:
            RoundedRectangle(cornerRadius: 8 * zoomScale, style: .continuous).fill(color)
        case .text:
            Color.clear
        }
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
                        height: max(40, CGFloat(node.height) + value.translation.height / safeZoom)
                    )
                    resizeDeltas[node.id] = nil
                    onResizeNode(node.id, newSize)
                }
        )
    }

    private func fillStyleSymbol(_ style: LeafspanCanvasFillStyle) -> String {
        switch style {
        case .hachure: "line.diagonal"
        case .crossHatch: "square.grid.3x3.topleft.filled"
        case .solid: "square.fill"
        }
    }

    private func fontFamilyBadge(_ family: LeafspanCanvasFontFamily) -> String {
        switch family {
        case .handwritten: "手写"
        case .sans: "Aa"
        case .code: "</>"
        }
    }

    private static func swatchLabel(for id: String) -> String {
        switch id {
        case "default": return String(localized: "Default")
        case "blue": return String(localized: "Blue")
        case "emerald": return String(localized: "Green")
        case "amber": return String(localized: "Orange")
        case "rose": return String(localized: "Pink")
        case "violet": return String(localized: "Violet")
        default: return id
        }
    }

    private func nodeSwatchRow(for node: LeafspanCanvasNode) -> some View {
        HStack(spacing: 0) {
            ForEach(LeafspanDiagramPalette.swatches) { swatch in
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
                        .frame(
                            minWidth: 32,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.swatchLabel(for: swatch.id))
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityRemoveTraits(active ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.diagram.node.swatch.\(swatch.id)")
            }
        }
        .padding(.horizontal, 2)
    }

    private func nodeConnectMenu(for node: LeafspanCanvasNode) -> some View {
        Menu {
            Button { onAddConnectedStep(node) } label: {
                Label(String(localized: "Add Connected Step"), systemImage: "arrow.down.right.circle")
            }
            .accessibilityIdentifier("leafspan.diagram.node.addConnectedStep")
            Divider()
            Button { onStartConnect(node.id, .curved) } label: {
                Label(String(localized: "Curved Arrow"), systemImage: "arrow.up.right")
            }
            .accessibilityIdentifier("leafspan.diagram.node.connectCurved")
            Button { onStartConnect(node.id, .straight) } label: {
                Label(String(localized: "Straight Arrow"), systemImage: "arrow.right")
            }
            .accessibilityIdentifier("leafspan.diagram.node.connectStraight")
            Button { onStartConnect(node.id, .dashed) } label: {
                Label(String(localized: "Dashed Arrow"), systemImage: "ellipsis")
            }
            .accessibilityIdentifier("leafspan.diagram.node.connectDashed")
            if connectors.contains(where: { $0.fromNodeID == node.id || $0.toNodeID == node.id }) {
                Divider()
                Button(role: .destructive) { onDisconnectNode(node.id) } label: {
                    Label(String(localized: "Disconnect Arrows"), systemImage: "link.badge.minus")
                }
                .accessibilityIdentifier("leafspan.diagram.node.disconnect")
            }
        } label: {
            Image(systemName: "arrow.right.circle")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(connectingFromNodeID == node.id ? Color.orange : appearance.theme.accent)
                .frame(minWidth: 34, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                .contentShape(Rectangle())
        } primaryAction: {
            onStartConnect(node.id, .curved)
        }
    }

    private func nodeActionBar(for node: LeafspanCanvasNode, maxWidth: CGFloat) -> some View {
        let isCompact = horizontalSizeClass == .compact
        return IPadFloatingGlassPill(cornerRadius: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    if let onOpenLink,
                       let pdfLink = IPadHandwrittenOCRGeometry.extractFirstPDFReference(from: node.title) {
                        Button {
                            _ = onOpenLink(pdfLink.url)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.up.left.square")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("p.\(pdfLink.page)")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(appearance.theme.accent)
                            .padding(.horizontal, 6)
                            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Jump to PDF"))
                        .accessibilityIdentifier("leafspan.diagram.node.openPDFLink")
                    }

                    Button { onEditNode(node) } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(appearance.theme.ink)
                            .frame(minWidth: 34, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Edit Shape"))
                    .accessibilityIdentifier("leafspan.diagram.node.edit")

                    // Excalidraw pastel + ink swatches
                    nodeSwatchRow(for: node)

                    if node.shape != .text {
                        Button {
                            onCycleFillStyle(node.id)
                        } label: {
                            Image(systemName: fillStyleSymbol(node.effectiveFillStyle))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(appearance.theme.accent)
                                .frame(minWidth: 34, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Fill Style"))
                        .accessibilityIdentifier("leafspan.diagram.node.fillStyle")
                    }

                    Button {
                        onCycleFontFamily(node.id)
                    } label: {
                        Text(fontFamilyBadge(node.effectiveFontFamily))
                            .font(.system(size: 11, weight: .bold, design: node.effectiveFontFamily == .code ? .monospaced : .rounded))
                            .foregroundStyle(appearance.theme.ink)
                            .padding(.horizontal, 6)
                            .frame(height: 26)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(appearance.theme.surface))
                            .frame(minWidth: 34, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Font Style"))
                    .accessibilityIdentifier("leafspan.diagram.node.fontStyle")

                    nodeConnectMenu(for: node)

                    Button { onDuplicateNode(node) } label: {
                        Image(systemName: "plus.square.on.square")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(appearance.theme.ink)
                            .frame(minWidth: 34, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Duplicate"))
                    .accessibilityIdentifier("leafspan.diagram.node.duplicate")

                    Button { onDeleteNode(node.id) } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.red.opacity(0.85))
                            .frame(minWidth: 34, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Delete"))
                    .accessibilityIdentifier("leafspan.diagram.node.delete")
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 0)
            }
            .scrollDisabled(!isCompact)
            .frame(maxWidth: isCompact ? max(220, maxWidth - 24) : nil)
            .fixedSize(horizontal: !isCompact, vertical: true)
        }
    }
}
