import AppKit
import LeafspanShared
import SwiftUI

@MainActor
enum LeafnoteCanvasExporter {
    static func pngData(
        page: LeafspanInkPageDescriptor,
        inkImage: NSImage?,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) -> Data? {
        let bounds = exportBounds(page: page, inkImage: inkImage, nodes: nodes, connectors: connectors)
        let view = exportSurface(page: page, bounds: bounds, inkImage: inkImage, nodes: nodes, connectors: connectors)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }

    static func pdfData(
        pages: [(page: LeafspanInkPageDescriptor, inkImage: NSImage?, nodes: [LeafspanCanvasNode], connectors: [LeafspanCanvasConnector])]
    ) -> Data? {
        guard !pages.isEmpty else { return nil }
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        let firstBounds = exportBounds(
            page: pages[0].page,
            inkImage: pages[0].inkImage,
            nodes: pages[0].nodes,
            connectors: pages[0].connectors
        )
        var initialBox = CGRect(origin: .zero, size: firstBounds.size)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &initialBox, nil) else { return nil }

        for entry in pages {
            let bounds = exportBounds(
                page: entry.page,
                inkImage: entry.inkImage,
                nodes: entry.nodes,
                connectors: entry.connectors
            )
            var mediaBox = CGRect(origin: .zero, size: bounds.size)
            let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size) as CFData
            ctx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            let view = exportSurface(
                page: entry.page,
                bounds: bounds,
                inkImage: entry.inkImage,
                nodes: entry.nodes,
                connectors: entry.connectors
            )
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0
            renderer.render { _, draw in
                draw(ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    static func exportBounds(
        page: LeafspanInkPageDescriptor,
        inkImage: NSImage?,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector] = []
    ) -> CGRect {
        let pageW = max(320, page.coordinateSpace.canvasSize.width)
        let pageH = max(320, page.coordinateSpace.canvasSize.height)
        // For huge infinite canvases, crop tightly around the union of vector nodes,
        // connector labels, and non-transparent ink strokes instead of exporting blank margins.
        if pageW >= 3000 {
            var contentRect: CGRect?
            for node in nodes {
                let rect = CGRect(
                    x: CGFloat(node.x - node.width * 0.5),
                    y: CGFloat(node.y - node.height * 0.5),
                    width: CGFloat(node.width),
                    height: CGFloat(node.height)
                )
                contentRect = contentRect.map { $0.union(rect) } ?? rect
            }
            if !connectors.isEmpty, !nodes.isEmpty {
                let nodesByID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { existing, _ in existing })
                for conn in connectors {
                    guard let label = conn.label?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !label.isEmpty,
                          let from = nodesByID[conn.fromNodeID],
                          let to = nodesByID[conn.toNodeID] else { continue }
                    let route = LeafspanDiagramLayoutEngine.routeConnector(
                        fromCenter: CGPoint(x: from.x, y: from.y),
                        fromSize: CGSize(width: from.width, height: from.height),
                        fromShape: from.shape,
                        toCenter: CGPoint(x: to.x, y: to.y),
                        toSize: CGSize(width: to.width, height: to.height),
                        toShape: to.shape,
                        obstacleRects: [],
                        style: conn.style
                    )
                    let labelBounds = CGRect(
                        x: route.labelPoint.x - 90,
                        y: route.labelPoint.y - 20,
                        width: 180,
                        height: 40
                    )
                    contentRect = contentRect.map { $0.union(labelBounds) } ?? labelBounds
                }
            }
            if let inkImage,
               let inkRect = nonTransparentContentRect(in: inkImage, canvasSize: CGSize(width: pageW, height: pageH)) {
                contentRect = contentRect.map { $0.union(inkRect) } ?? inkRect
            }
            if let content = contentRect {
                let padding: CGFloat = 72
                return CGRect(
                    x: content.minX - padding,
                    y: content.minY - padding,
                    width: max(320, content.width + padding * 2),
                    height: max(240, content.height + padding * 2)
                )
            }
        }
        return CGRect(x: 0, y: 0, width: pageW, height: pageH)
    }

    static func nonTransparentContentRect(in image: NSImage, canvasSize: CGSize) -> CGRect? {
        guard canvasSize.width > 0, canvasSize.height > 0,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cgImage.width > 0, cgImage.height > 0 else {
            return nil
        }
        let maxSampleDim = 512
        let scale = min(1.0, Double(maxSampleDim) / Double(max(cgImage.width, cgImage.height)))
        let sampleW = max(1, Int((Double(cgImage.width) * scale).rounded()))
        let sampleH = max(1, Int((Double(cgImage.height) * scale).rounded()))
        var bytes = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: &bytes,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        var minX = sampleW
        var maxX = -1
        var minY = sampleH
        var maxY = -1
        for y in 0..<sampleH {
            let rowOffset = y * sampleW * 4
            for x in 0..<sampleW {
                if bytes[rowOffset + x * 4 + 3] > 8 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let scaleX = canvasSize.width / CGFloat(sampleW)
        let scaleY = canvasSize.height / CGFloat(sampleH)
        return CGRect(
            x: CGFloat(minX) * scaleX,
            y: CGFloat(minY) * scaleY,
            width: CGFloat(maxX - minX + 1) * scaleX,
            height: CGFloat(maxY - minY + 1) * scaleY
        )
    }

    @ViewBuilder
    private static func exportSurface(
        page: LeafspanInkPageDescriptor,
        bounds: CGRect,
        inkImage: NSImage?,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) -> some View {
        let size = bounds.size
        let origin = bounds.origin
        let pageW = max(320, page.coordinateSpace.canvasSize.width)
        let pageH = max(320, page.coordinateSpace.canvasSize.height)
        ZStack(alignment: .topLeading) {
            Color.white
            if let inkImage {
                Image(nsImage: inkImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: pageW, height: pageH)
                    .offset(x: -origin.x, y: -origin.y)
            }
            exportConnectorsCanvas(size: size, origin: origin, nodes: nodes, connectors: connectors)
            ForEach(nodes) { node in
                exportNodeView(node: node, origin: origin)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private static func exportConnectorsCanvas(
        size: CGSize,
        origin: CGPoint,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) -> some View {
        Canvas { context, _ in
            let nodesByID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { existing, _ in existing })
            for conn in connectors {
                guard let from = nodesByID[conn.fromNodeID],
                      let to = nodesByID[conn.toNodeID] else { continue }
                let c1 = CGPoint(x: from.x - origin.x, y: from.y - origin.y)
                let c2 = CGPoint(x: to.x - origin.x, y: to.y - origin.y)
                let s1 = CGSize(width: from.width, height: from.height)
                let s2 = CGSize(width: to.width, height: to.height)
                let obstacles: [CGRect] = nodes.compactMap { other in
                    guard other.id != from.id && other.id != to.id else { return nil }
                    return CGRect(
                        x: (other.x - origin.x) - other.width * 0.5,
                        y: (other.y - origin.y) - other.height * 0.5,
                        width: other.width,
                        height: other.height
                    )
                }
                let route = LeafspanDiagramLayoutEngine.routeConnector(
                    fromCenter: c1,
                    fromSize: s1,
                    fromShape: from.shape,
                    toCenter: c2,
                    toSize: s2,
                    toShape: to.shape,
                    obstacleRects: obstacles,
                    style: conn.style
                )
                let sketch = LeafspanSketchGeometry.routedConnectorSketch(
                    waypoints: route.waypoints,
                    style: conn.style,
                    seed: conn.id,
                    roughness: 1.0,
                    arrowLength: 10
                )
                let strokeStyle: StrokeStyle = conn.style == .dashed
                    ? StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 5])
                    : StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                context.stroke(Path(sketch.curve.cgPath()), with: .color(.accentColor.opacity(0.85)), style: strokeStyle)
                context.stroke(Path(sketch.arrowhead.cgPath()), with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let label = conn.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                    let mid = route.labelPoint
                    let resolved = context.resolve(
                        Text(label)
                            .font(LeafspanSketchFont.swiftUIFont(for: conn.effectiveFontFamily, size: 12, bold: false))
                            .foregroundStyle(Color(white: 0.12))
                    )
                    let textSize = resolved.measure(in: CGSize(width: 180, height: 40))
                    let pillRect = CGRect(
                        x: mid.x - textSize.width / 2 - 7,
                        y: mid.y - textSize.height / 2 - 3,
                        width: textSize.width + 14,
                        height: textSize.height + 6
                    )
                    let pillPath = Path(roundedRect: pillRect, cornerRadius: pillRect.height / 2)
                    context.fill(pillPath, with: .color(.white))
                    context.stroke(pillPath, with: .color(Color(white: 0.12).opacity(0.22)), lineWidth: 0.8)
                    context.draw(resolved, at: mid, anchor: .center)
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private static func exportNodeView(node: LeafspanCanvasNode, origin: CGPoint) -> some View {
        let size = CGSize(width: node.width, height: node.height)
        return ZStack {
            LeafnoteCanvasNodeShapeBody(
                node: node,
                appearance: .export(node: node),
                size: size
            )
            Text(node.title.isEmpty ? "Node" : node.title)
                .font(LeafspanSketchFont.swiftUIFont(for: node.effectiveFontFamily, size: 13, bold: node.shape != .text))
                .foregroundStyle(Color(white: 0.12))
                .multilineTextAlignment(node.shape == .sticky ? .leading : .center)
                .padding(.horizontal, node.shape == .diamond ? 20 : 10)
                .padding(.vertical, 6)
        }
        .frame(width: node.width, height: node.height)
        .position(x: node.x - origin.x, y: node.y - origin.y)
    }
}
