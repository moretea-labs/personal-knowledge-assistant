import LeafspanShared
import PDFKit
import PencilKit
import SwiftUI
import UIKit

enum IPadHandwrittenHaptics {
    @MainActor static func selectionChanged() {
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
    }

    @MainActor static func pageTurn() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
    }

    @MainActor static func undoRedo() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
    }

    @MainActor static func destructiveConfirm() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.warning)
    }
}

struct IPadHandwrittenSqueezeRadialOverlay: View {
    @ObservedObject var inkState: IPadInkHostState
    let canUndo: Bool
    let onSelectTool: (LeafspanInkToolKind) -> Void
    let onUndo: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore

    private struct RadialItem {
        let id: String
        let symbol: String
        let label: String
        let selected: Bool
        let action: () -> Void
    }

    private var radialItems: [RadialItem] {
        [
            RadialItem(id: "pen", symbol: "pencil.tip", label: String(localized: "Pen"), selected: inkState.tool.kind == .pen) {
                onSelectTool(.pen)
            },
            RadialItem(id: "highlighter", symbol: "highlighter", label: String(localized: "Highlighter"), selected: inkState.tool.kind == .highlighter) {
                onSelectTool(.highlighter)
            },
            RadialItem(id: "eraser", symbol: "eraser", label: String(localized: "Eraser"), selected: inkState.tool.kind == .eraser) {
                onSelectTool(.eraser)
            },
            RadialItem(id: "lasso", symbol: "lasso", label: String(localized: "Lasso"), selected: inkState.tool.kind == .lasso) {
                onSelectTool(.lasso)
            },
            RadialItem(id: "undo", symbol: "arrow.uturn.backward", label: String(localized: "Undo"), selected: false) {
                if canUndo {
                    onUndo()
                }
            },
        ]
    }

    var body: some View {
        GeometryReader { geo in
            let radius: CGFloat = 66
            let diameter: CGFloat = 44
            let padding: CGFloat = radius + diameter / 2 + 12
            let raw = inkState.pencilSqueezeLocation ?? CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let centerX = min(max(raw.x, padding), max(padding, geo.size.width - padding))
            let centerY = min(max(raw.y, padding), max(padding, geo.size.height - padding))
            let items = radialItems

            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        inkState.dismissPencilSqueezeRadial()
                    }

                ZStack {
                    Circle()
                        .fill(appearance.theme.canvas.opacity(0.92))
                        .frame(width: (radius + diameter / 2 + 8) * 2, height: (radius + diameter / 2 + 8) * 2)
                        .overlay(
                            Circle()
                                .strokeBorder(appearance.theme.hairline, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.14), radius: 16, y: 6)

                    Button {
                        inkState.dismissPencilSqueezeRadial()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(appearance.theme.secondaryInk)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(appearance.theme.surface))
                            .frame(
                                minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Close"))

                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let angle = (-CGFloat.pi / 2) + (CGFloat(index) * (2 * .pi / CGFloat(items.count)))
                        Button {
                            IPadHandwrittenHaptics.selectionChanged()
                            item.action()
                            inkState.dismissPencilSqueezeRadial()
                        } label: {
                            Image(systemName: item.symbol)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(item.selected ? appearance.theme.accent : appearance.theme.ink)
                                .frame(width: diameter, height: diameter)
                                .background(
                                    Circle()
                                        .fill(item.selected ? appearance.theme.selectionFill : appearance.theme.surface)
                                )
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            item.selected ? appearance.theme.accent : appearance.theme.hairline,
                                            lineWidth: item.selected ? 1.5 : 0.75
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.label)
                        .accessibilityIdentifier("leafspan.handwritten.radial.\(item.id)")
                        .offset(x: cos(angle) * radius, y: sin(angle) * radius)
                    }
                }
                .position(x: centerX, y: centerY)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(String(localized: "Quick Tools"))
                .accessibilityIdentifier("leafspan.handwritten.radialPalette")
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }
}

final class IPadPageThumbMemoryCache: @unchecked Sendable {
    static let shared = IPadPageThumbMemoryCache()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        c.totalCostLimit = 32 * 1024 * 1024
        return c
    }()
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
    }

    func object(forKey key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    func setObject(_ img: UIImage, forKey key: String) {
        let pixelCost = Int(img.size.width * img.scale * img.size.height * img.scale * 4)
        cache.setObject(img, forKey: key as NSString, cost: max(1, pixelCost))
    }
}

struct IPadHandwrittenPageThumb: View {
    let documentPath: String
    let store: LeafspanInkPackageStore
    let page: LeafspanInkPageDescriptor
    let layer: LeafspanInkLayerDescriptor?
    let livePayload: Data?
    let nodes: [LeafspanCanvasNode]
    let connectors: [LeafspanCanvasConnector]
    let isCurrent: Bool

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var image: UIImage?

    private var cacheKey: String {
        let payloadLen = livePayload?.count ?? -1
        var hasher = Hasher()
        for n in nodes {
            hasher.combine(n.id)
            hasher.combine(n.title)
            hasher.combine(n.shape.rawValue)
            hasher.combine(n.x.isFinite ? n.x.rounded() : 0)
            hasher.combine(n.y.isFinite ? n.y.rounded() : 0)
            hasher.combine(n.width.isFinite ? n.width.rounded() : 0)
            hasher.combine(n.height.isFinite ? n.height.rounded() : 0)
            hasher.combine(n.fillColorHex)
            hasher.combine(n.effectiveFillStyle.rawValue)
            hasher.combine(n.effectiveFontFamily.rawValue)
        }
        for c in connectors {
            hasher.combine(c.id)
            hasher.combine(c.fromNodeID)
            hasher.combine(c.toNodeID)
            hasher.combine(c.label)
            hasher.combine(c.style.rawValue)
        }
        return "\(documentPath)|\(page.id.rawValue)|\(payloadLen)|\(hasher.finalize())"
    }

    var body: some View {
        let activeImage = image ?? IPadPageThumbMemoryCache.shared.object(forKey: cacheKey)
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white)

            if let activeImage {
                Image(uiImage: activeImage)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            } else {
                Image(systemName: "doc")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(appearance.theme.mutedInk.opacity(0.6))
            }
        }
        .aspectRatio(
            max(0.55, min(1.8, CGFloat(page.coordinateSpace.canvasSize.width / max(1, page.coordinateSpace.canvasSize.height)))),
            contentMode: .fit
        )
        .frame(maxWidth: .infinity)
        .frame(height: 156)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isCurrent ? appearance.theme.accent : appearance.theme.hairline, lineWidth: isCurrent ? 2.2 : 0.8)
        )
        .shadow(color: .black.opacity(isCurrent ? 0.1 : 0.04), radius: isCurrent ? 6 : 3, y: 2)
        .task(id: cacheKey) {
            await loadThumbnailIfNeeded()
        }
    }

    private func loadThumbnailIfNeeded() async {
        if let cached = IPadPageThumbMemoryCache.shared.object(forKey: cacheKey) {
            image = cached
            return
        }
        let payload: Data
        if let livePayload {
            payload = livePayload
        } else if let layer {
            payload = (try? await store.loadPayload(for: layer)) ?? Data()
        } else {
            payload = Data()
        }
        guard !Task.isCancelled else { return }
        let rendered = await Self.renderThumbnail(
            payload: payload,
            page: page,
            nodes: nodes,
            connectors: connectors
        )
        if !Task.isCancelled, let rendered {
            IPadPageThumbMemoryCache.shared.setObject(rendered, forKey: cacheKey)
            image = rendered
        }
    }

    private static func renderThumbnail(
        payload: Data,
        page: LeafspanInkPageDescriptor,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) async -> UIImage? {
        await Task.detached(priority: .utility) {
            let drawing = !payload.isEmpty ? (try? PKDrawing(data: payload)) : nil
            let hasInk = drawing.map { !$0.bounds.isEmpty } ?? false
            guard hasInk || !nodes.isEmpty else { return nil }
            let canvasW = max(320, CGFloat(page.coordinateSpace.canvasSize.width))
            let canvasH = max(320, CGFloat(page.coordinateSpace.canvasSize.height))
            let targetW: CGFloat = 180
            let scale = targetW / canvasW
            let targetSize = CGSize(width: targetW, height: max(110, min(260, canvasH * scale)))

            let renderer = UIGraphicsImageRenderer(size: targetSize)
            return renderer.image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: targetSize))
                if let drawing, hasInk {
                    let inkThumb = drawing.image(
                        from: CGRect(origin: .zero, size: CGSize(width: canvasW, height: canvasH)),
                        scale: max(0.5, scale * 2.0)
                    )
                    inkThumb.draw(in: CGRect(origin: .zero, size: targetSize))
                }
                if !nodes.isEmpty {
                    LeafspanSketchCGContextRenderer.drawDiagram(
                        nodes: nodes,
                        connectors: connectors,
                        in: ctx.cgContext,
                        scale: scale,
                        originOffset: .zero,
                        compactThumbnail: true
                    )
                }
            }
        }.value
    }
}

struct IPadZoomResetBadge: View {
    @ObservedObject var viewport: IPadCanvasViewportState
    let alwaysShow: Bool
    let onReset: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        let isZoomed = abs(viewport.zoomScale - 1.0) > 0.03
        if alwaysShow || isZoomed {
            HStack(spacing: 4) {
                Rectangle()
                    .fill(appearance.theme.hairline)
                    .frame(width: 1, height: 20)
                    .padding(.horizontal, 3)

                Button(action: onReset) {
                    Text("\(Int(round(viewport.zoomScale * 100)))%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isZoomed ? appearance.theme.accent : appearance.theme.secondaryInk)
                        .padding(.horizontal, 8)
                        .handwrittenDockTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Reset Zoom"))
                .accessibilityIdentifier("leafspan.handwritten.zoomReset")
            }
        }
    }
}

struct IPadInfiniteCanvasMinimap: View {
    @ObservedObject var viewport: IPadCanvasViewportState
    let canvasSize: CGSize
    let nodes: [LeafspanCanvasNode]
    let onJumpTo: (CGPoint) -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        let mapW: CGFloat = 124
        let mapH: CGFloat = 92
        let canvasW = max(1, canvasSize.width)
        let canvasH = max(1, canvasSize.height)
        let safeZoom = max(0.2, viewport.zoomScale)
        let visX = max(0, viewport.contentOffset.x / safeZoom)
        let visY = max(0, viewport.contentOffset.y / safeZoom)
        let visW = min(canvasW, viewport.viewportSize.width / safeZoom)
        let visH = min(canvasH, viewport.viewportSize.height / safeZoom)

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(appearance.theme.canvas.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(appearance.theme.hairline, lineWidth: 1)
                )

            Canvas { ctx, size in
                let sx = size.width / canvasW
                let sy = size.height / canvasH
                for node in nodes {
                    let rect = CGRect(
                        x: (CGFloat(node.x) - CGFloat(node.width) / 2) * sx,
                        y: (CGFloat(node.y) - CGFloat(node.height) / 2) * sy,
                        width: max(4, CGFloat(node.width) * sx),
                        height: max(3, CGFloat(node.height) * sy)
                    )
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(appearance.theme.accent.opacity(0.45)))
                }
                let vpRect = CGRect(
                    x: max(1, min(size.width - 8, visX * sx)),
                    y: max(1, min(size.height - 8, visY * sy)),
                    width: max(8, min(size.width - 2, visW * sx)),
                    height: max(6, min(size.height - 2, visH * sy))
                )
                ctx.fill(Path(roundedRect: vpRect, cornerRadius: 2), with: .color(appearance.theme.accent.opacity(0.14)))
                ctx.stroke(Path(roundedRect: vpRect, cornerRadius: 2), with: .color(appearance.theme.accent), lineWidth: 1.2)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(width: mapW, height: mapH)
        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onEnded { value in
                    let nx = max(0, min(1, value.location.x / mapW))
                    let ny = max(0, min(1, value.location.y / mapH))
                    onJumpTo(CGPoint(x: nx * canvasW, y: ny * canvasH))
                }
        )
        .accessibilityLabel(String(localized: "Canvas Minimap"))
    }
}

struct IPadHandwrittenPaperLayer: View {
    @ObservedObject var viewport: IPadCanvasViewportState
    let canvasSize: CGSize
    let isInfiniteCanvas: Bool
    let paperTemplate: LeafspanInkPaperTemplate
    let paperColorStyle: LeafspanInkPaperColorStyle
    let customTemplatePDFPage: PDFPage?

    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        Canvas { context, size in
            let zoom = viewport.zoomScale
            let offset = viewport.contentOffset
            let patternColor = paperColorStyle.patternColor(for: appearance.theme)

            if isInfiniteCanvas {
                let clampedZoom = max(0.35, min(3.5, zoom))
                drawPaperPattern(
                    in: &context,
                    rect: CGRect(origin: .zero, size: size),
                    zoom: clampedZoom,
                    phaseOffset: offset,
                    isInfinite: true,
                    template: paperTemplate,
                    color: patternColor
                )
            } else {
                let pageRect = CGRect(
                    x: -offset.x,
                    y: -offset.y,
                    width: canvasSize.width * zoom,
                    height: canvasSize.height * zoom
                )
                let sheetPath = Path(roundedRect: pageRect, cornerRadius: 8 * zoom)
                context.drawLayer { layer in
                    layer.addFilter(.shadow(color: Color.black.opacity(0.08), radius: 14, y: 4))
                    layer.fill(sheetPath, with: .color(paperColorStyle.canvasColor(for: appearance.theme)))
                }
                context.stroke(sheetPath, with: .color(appearance.theme.hairline.opacity(1.2)), lineWidth: 1)
                context.clip(to: sheetPath)
                if let pdfPage = customTemplatePDFPage, let cgPage = pdfPage.pageRef {
                    let mediaBox = cgPage.getBoxRect(.mediaBox)
                    if mediaBox.width > 0, mediaBox.height > 0, pageRect.width > 0, pageRect.height > 0 {
                        let fitScale = min(pageRect.width / mediaBox.width, pageRect.height / mediaBox.height)
                        let drawWidth = mediaBox.width * fitScale
                        let drawHeight = mediaBox.height * fitScale
                        let drawX = pageRect.minX + (pageRect.width - drawWidth) * 0.5
                        let drawY = pageRect.minY + (pageRect.height - drawHeight) * 0.5
                        context.withCGContext { cg in
                            cg.saveGState()
                            cg.translateBy(x: drawX, y: drawY + drawHeight)
                            cg.scaleBy(x: fitScale, y: -fitScale)
                            cg.translateBy(x: -mediaBox.minX, y: -mediaBox.minY)
                            cg.drawPDFPage(cgPage)
                            cg.restoreGState()
                        }
                    }
                } else {
                    drawPaperPattern(
                        in: &context,
                        rect: pageRect,
                        zoom: zoom,
                        phaseOffset: .zero,
                        isInfinite: false,
                        template: paperTemplate,
                        color: patternColor
                    )
                }
            }
        }
    }

    private func drawPaperPattern(
        in context: inout GraphicsContext,
        rect: CGRect,
        zoom: CGFloat,
        phaseOffset: CGPoint,
        isInfinite: Bool,
        template: LeafspanInkPaperTemplate,
        color: Color
    ) {
        func phase(_ value: CGFloat, step: CGFloat) -> CGFloat {
            let rem = (-value).truncatingRemainder(dividingBy: step)
            return rem < 0 ? rem + step : rem
        }

        switch template {
        case .blank:
            break
        case .dotGrid:
            let step = max(16, 28 * zoom)
            let dotR = max(0.85, min(1.8, 1.0 * zoom))
            let startX = isInfinite ? phase(phaseOffset.x, step: step) : rect.minX + step
            let startY = isInfinite ? phase(phaseOffset.y, step: step) : rect.minY + step
            var dots = Path()
            var y = startY
            while y < rect.maxY {
                var x = startX
                while x < rect.maxX {
                    dots.addEllipse(in: CGRect(x: x - dotR, y: y - dotR, width: dotR * 2, height: dotR * 2))
                    x += step
                }
                y += step
            }
            context.fill(dots, with: .color(color))
        case .lined:
            let step = max(16, 34 * zoom)
            let insetX: CGFloat = isInfinite ? 0 : 20 * zoom
            let startY = isInfinite ? phase(phaseOffset.y, step: step) : rect.minY + step * 1.6
            let endY = isInfinite ? rect.maxY : rect.maxY - step * 0.5
            var lines = Path()
            var y = startY
            while y < endY {
                lines.move(to: CGPoint(x: rect.minX + insetX, y: y))
                lines.addLine(to: CGPoint(x: rect.maxX - insetX, y: y))
                y += step
            }
            context.stroke(lines, with: .color(color), lineWidth: 0.75)
        case .grid:
            let step = max(16, 28 * zoom)
            let startX = isInfinite ? phase(phaseOffset.x, step: step) : rect.minX + step
            let startY = isInfinite ? phase(phaseOffset.y, step: step) : rect.minY + step
            var grid = Path()
            var x = startX
            while x < rect.maxX {
                grid.move(to: CGPoint(x: x, y: rect.minY))
                grid.addLine(to: CGPoint(x: x, y: rect.maxY))
                x += step
            }
            var y = startY
            while y < rect.maxY {
                grid.move(to: CGPoint(x: rect.minX, y: y))
                grid.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            context.stroke(grid, with: .color(color.opacity(0.75)), lineWidth: 0.6)
        case .cornell:
            let step = max(16, 32 * zoom)
            let headerY = isInfinite ? rect.minY + max(48, 72 * zoom) : rect.minY + rect.height * 0.10
            let summaryY = isInfinite ? rect.maxY - max(64, 110 * zoom) : rect.maxY - rect.height * 0.16
            let cueX = isInfinite ? rect.minX + max(120, 200 * zoom) : rect.minX + rect.width * 0.28
            let insetX: CGFloat = isInfinite ? 0 : 20 * zoom

            var ruled = Path()
            var y = headerY + step
            while y < summaryY - step * 0.3 {
                ruled.move(to: CGPoint(x: rect.minX + insetX, y: y))
                ruled.addLine(to: CGPoint(x: rect.maxX - insetX, y: y))
                y += step
            }
            context.stroke(ruled, with: .color(color.opacity(0.8)), lineWidth: 0.7)

            var structure = Path()
            structure.move(to: CGPoint(x: rect.minX + insetX, y: headerY))
            structure.addLine(to: CGPoint(x: rect.maxX - insetX, y: headerY))
            structure.move(to: CGPoint(x: rect.minX + insetX, y: summaryY))
            structure.addLine(to: CGPoint(x: rect.maxX - insetX, y: summaryY))
            structure.move(to: CGPoint(x: cueX, y: headerY))
            structure.addLine(to: CGPoint(x: cueX, y: summaryY))
            context.stroke(structure, with: .color(color.opacity(1.25)), lineWidth: 1.15)
        }
    }
}

struct HandwrittenConditionalShortcut: ViewModifier {
    let enabled: Bool
    let key: KeyEquivalent
    let modifiers: EventModifiers

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.keyboardShortcut(key, modifiers: modifiers)
        } else {
            content
        }
    }
}
