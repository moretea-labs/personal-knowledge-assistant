import AppKit
import LeafspanShared
import SwiftUI

/// Visual styling tokens for rendering a `LeafspanCanvasNode` either on the interactive
/// canvas or inside `LeafnoteCanvasExporter`.
struct LeafnoteCanvasNodeAppearance {
    let washFill: Color
    let outlineStroke: Color
    let hachureColor: Color
    let lineWidth: CGFloat
    let zoomScale: CGFloat
    let isSelected: Bool
    let isDropTarget: Bool

    static func live(
        node: LeafspanCanvasNode,
        zoomScale: CGFloat,
        isSelected: Bool,
        isSource: Bool,
        isDropTarget: Bool,
        isHovered: Bool
    ) -> LeafnoteCanvasNodeAppearance {
        let fill = LeafspanDiagramPalette.color(fromHex: node.fillColorHex)
        let stroke = LeafspanDiagramPalette.color(fromHex: node.strokeColorHex)
        let border: Color = if isDropTarget {
            .green
        } else if isSource {
            .orange
        } else if isSelected {
            .accentColor
        } else if isHovered {
            Color.accentColor.opacity(0.65)
        } else {
            stroke ?? Color.primary.opacity(0.24)
        }
        let defaultWash: Color = switch node.shape {
        case .sticky:
            Color.yellow.opacity(0.24)
        case .rounded:
            Color.accentColor.opacity(0.10)
        default:
            Color(nsColor: .windowBackgroundColor)
        }
        let outlineStroke = (node.shape == .sticky && stroke == nil && !isSelected && !isSource && !isDropTarget)
            ? Color.orange.opacity(0.55)
            : border
        return LeafnoteCanvasNodeAppearance(
            washFill: fill ?? defaultWash,
            outlineStroke: outlineStroke,
            hachureColor: (fill ?? Color.accentColor.opacity(0.25)).opacity(0.68),
            lineWidth: (isSelected || isDropTarget) ? 2.1 : 1.45,
            zoomScale: zoomScale,
            isSelected: isSelected,
            isDropTarget: isDropTarget
        )
    }

    static func export(node: LeafspanCanvasNode) -> LeafnoteCanvasNodeAppearance {
        let fill = LeafspanDiagramPalette.color(fromHex: node.fillColorHex)
        let stroke = LeafspanDiagramPalette.color(fromHex: node.strokeColorHex)
        let defaultWash = node.shape == .sticky
            ? Color(red: 1.0, green: 0.96, blue: 0.72)
            : Color(red: 0.97, green: 0.97, blue: 0.98)
        let defaultStroke = node.shape == .sticky ? Color.orange.opacity(0.65) : Color(white: 0.22)
        return LeafnoteCanvasNodeAppearance(
            washFill: fill ?? defaultWash,
            outlineStroke: stroke ?? defaultStroke,
            hachureColor: (fill ?? Color.accentColor.opacity(0.25)).opacity(0.68),
            lineWidth: 1.6,
            zoomScale: 1.0,
            isSelected: false,
            isDropTarget: false
        )
    }
}

/// Shared shape fill, hachure, and outline renderer for a whiteboard/diagram node.
struct LeafnoteCanvasNodeShapeBody: View {
    let node: LeafspanCanvasNode
    let appearance: LeafnoteCanvasNodeAppearance
    let size: CGSize

    var body: some View {
        let fillStyle = node.effectiveFillStyle
        let roughness = CGFloat(node.effectiveRoughness)
        let fillOpacity: Double = fillStyle == .solid ? 1.0 : 0.45

        if node.shape == .text {
            textNodeBackground
        } else {
            ZStack {
                filledShapeLayer(fillColor: appearance.washFill.opacity(fillOpacity))
                if fillStyle == .hachure || fillStyle == .crossHatch {
                    hachureLayer(fillStyle: fillStyle, roughness: roughness)
                }
                outlineLayer(fillStyle: fillStyle, roughness: roughness)
                if node.shape == .subprocess {
                    subprocessBarsLayer
                }
            }
        }
    }

    private var textNodeBackground: some View {
        let fill = LeafspanDiagramPalette.color(fromHex: node.fillColorHex)
        let borderColor: Color = appearance.isSelected
            ? .accentColor
            : (appearance.isDropTarget ? .green : .clear)
        return RoundedRectangle(cornerRadius: 6 * appearance.zoomScale)
            .fill(fill?.opacity(0.55) ?? .clear)
            .overlay(
                RoundedRectangle(cornerRadius: 6 * appearance.zoomScale)
                    .strokeBorder(borderColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
    }

    @ViewBuilder
    private func filledShapeLayer(fillColor: Color) -> some View {
        switch node.shape {
        case .rectangle, .sticky, .subprocess:
            RoundedRectangle(cornerRadius: 10 * appearance.zoomScale, style: .continuous).fill(fillColor)
        case .rounded:
            Capsule().fill(fillColor)
        case .ellipse:
            Ellipse().fill(fillColor)
        case .diamond:
            LeafspanDiamondShape().fill(fillColor)
        case .parallelogram:
            LeafspanParallelogramShape().fill(fillColor)
        case .hexagon:
            LeafspanHexagonShape().fill(fillColor)
        case .database:
            LeafspanDatabaseShape().fill(fillColor)
        case .document:
            LeafspanDocumentShape().fill(fillColor)
        case .text:
            Color.clear
        }
    }

    @ViewBuilder
    private func hachureLayer(fillStyle: LeafspanCanvasFillStyle, roughness: CGFloat) -> some View {
        let hachure = LeafspanSketchHachureShape(
            shape: node.shape,
            seed: node.id,
            crossHatch: fillStyle == .crossHatch,
            roughness: roughness
        )
        .stroke(
            appearance.hachureColor,
            style: StrokeStyle(lineWidth: max(1.0, 1.3 * appearance.zoomScale), lineCap: .round)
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
    private func outlineLayer(fillStyle: LeafspanCanvasFillStyle, roughness: CGFloat) -> some View {
        if node.shape == .database {
            databaseOutlineLayer(fillStyle: fillStyle, roughness: roughness)
        } else if node.shape == .document {
            documentOutlineLayer(roughness: roughness)
        } else if roughness <= 0.05 {
            smoothOutlineLayer
        } else {
            let lw = appearance.lineWidth
            LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 0, roughness: roughness)
                .stroke(appearance.outlineStroke, style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
            LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 1, roughness: roughness)
                .stroke(appearance.outlineStroke.opacity(0.6), style: StrokeStyle(lineWidth: max(0.9, lw * 0.78), lineCap: .round, lineJoin: .round))
        }
    }

    @ViewBuilder
    private func databaseOutlineLayer(fillStyle: LeafspanCanvasFillStyle, roughness: CGFloat) -> some View {
        let w = size.width
        let h = size.height
        let ry = min(11 * appearance.zoomScale, h * 0.16)
        let lw = appearance.lineWidth
        let stroke = appearance.outlineStroke

        Ellipse()
            .fill(appearance.washFill.opacity(fillStyle == .solid ? 0.92 : 0.6))
            .frame(width: max(4, w - 1), height: max(4, ry * 2.1))
            .position(x: w * 0.5, y: ry)
            .allowsHitTesting(false)
        LeafspanDatabaseShape()
            .stroke(stroke, style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
            .allowsHitTesting(false)
        if roughness > 0.05 {
            LeafspanDatabaseShape()
                .stroke(stroke.opacity(0.55), style: StrokeStyle(lineWidth: max(0.9, lw * 0.78), lineCap: .round, lineJoin: .round))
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
        .stroke(stroke.opacity(0.8), style: StrokeStyle(lineWidth: max(1.0, lw * 0.85), lineCap: .round))
        .frame(width: w, height: h)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func documentOutlineLayer(roughness: CGFloat) -> some View {
        let lw = appearance.lineWidth
        LeafspanDocumentShape()
            .stroke(appearance.outlineStroke, style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
            .allowsHitTesting(false)
        if roughness > 0.05 {
            LeafspanDocumentShape()
                .stroke(appearance.outlineStroke.opacity(0.55), style: StrokeStyle(lineWidth: max(0.9, lw * 0.78), lineCap: .round, lineJoin: .round))
                .offset(x: 0.7, y: 0.5)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var smoothOutlineLayer: some View {
        let lw = appearance.lineWidth
        let stroke = appearance.outlineStroke
        switch node.shape {
        case .rectangle, .sticky, .subprocess:
            RoundedRectangle(cornerRadius: 10 * appearance.zoomScale, style: .continuous)
                .stroke(stroke, lineWidth: lw)
        case .rounded:
            Capsule().stroke(stroke, lineWidth: lw)
        case .ellipse:
            Ellipse().stroke(stroke, lineWidth: lw)
        case .diamond:
            LeafspanDiamondShape().stroke(stroke, lineWidth: lw)
        case .parallelogram:
            LeafspanParallelogramShape().stroke(stroke, lineWidth: lw)
        case .hexagon:
            LeafspanHexagonShape().stroke(stroke, lineWidth: lw)
        default:
            EmptyView()
        }
    }

    private var subprocessBarsLayer: some View {
        let lw = appearance.lineWidth
        return HStack {
            Rectangle().fill(appearance.outlineStroke.opacity(0.75)).frame(width: max(1.1, lw * 0.8))
            Spacer()
            Rectangle().fill(appearance.outlineStroke.opacity(0.75)).frame(width: max(1.1, lw * 0.8))
        }
        .padding(.horizontal, max(10, 12 * appearance.zoomScale))
        .padding(.vertical, 1)
    }
}

/// Edge drag-to-connect handles and bottom-right resize handle for a single selected node.
struct LeafnoteCanvasNodeHandlesOverlay: View {
    let language: AppLanguage
    let screenSize: CGSize
    let onConnectChanged: (DragGesture.Value) -> Void
    let onConnectEnded: (LeafnoteConnectorHandleSide, DragGesture.Value) -> Void
    let onResizeChanged: (DragGesture.Value) -> Void
    let onResizeEnded: (DragGesture.Value) -> Void

    var body: some View {
        ZStack {
            ForEach(LeafnoteConnectorHandleSide.allCases, id: \.self) { side in
                edgeConnectHandle(for: side)
            }
            resizeHandle
        }
    }

    private func edgeConnectHandle(for side: LeafnoteConnectorHandleSide) -> some View {
        let unit = side.unitOffset()
        return Circle()
            .fill(Color(nsColor: .windowBackgroundColor))
            .frame(width: 9, height: 9)
            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 1.8))
            .padding(6)
            .contentShape(Circle())
            .offset(x: unit.x * (screenSize.width + 16), y: unit.y * (screenSize.height + 16))
            .help(language.text("Drag to connect to another shape, or click to add next step"))
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("leafnote-canvas"))
                    .onChanged(onConnectChanged)
                    .onEnded { val in onConnectEnded(side, val) }
            )
    }

    private var resizeHandle: some View {
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(Color(nsColor: .windowBackgroundColor))
            .frame(width: 9, height: 9)
            .overlay(
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 1.6)
            )
            .padding(6)
            .contentShape(Rectangle())
            .offset(x: screenSize.width * 0.5, y: screenSize.height * 0.5)
            .help(language.text("Drag to resize shape"))
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("leafnote-canvas"))
                    .onChanged(onResizeChanged)
                    .onEnded(onResizeEnded)
            )
    }
}
