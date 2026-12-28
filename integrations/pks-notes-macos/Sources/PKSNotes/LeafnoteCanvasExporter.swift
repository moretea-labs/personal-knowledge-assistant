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
        let bounds = exportBounds(page: page, inkImage: inkImage, nodes: nodes)
        let view = exportSurface(bounds: bounds, inkImage: inkImage, nodes: nodes, connectors: connectors)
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
        let firstBounds = exportBounds(page: pages[0].page, inkImage: pages[0].inkImage, nodes: pages[0].nodes)
        var initialBox = CGRect(origin: .zero, size: firstBounds.size)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &initialBox, nil) else { return nil }

        for entry in pages {
            let bounds = exportBounds(page: entry.page, inkImage: entry.inkImage, nodes: entry.nodes)
            var mediaBox = CGRect(origin: .zero, size: bounds.size)
            let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size) as CFData
            ctx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            let view = exportSurface(bounds: bounds, inkImage: entry.inkImage, nodes: entry.nodes, connectors: entry.connectors)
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

    private static func exportBounds(
        page: LeafspanInkPageDescriptor,
        inkImage: NSImage?,
        nodes: [LeafspanCanvasNode]
    ) -> CGRect {
        let pageW = max(320, page.coordinateSpace.canvasSize.width)
        let pageH = max(320, page.coordinateSpace.canvasSize.height)
        // For huge infinite canvases with vector nodes and no full-sheet ink, crop tightly around the diagram.
        if pageW >= 3000, inkImage == nil, !nodes.isEmpty {
            let padding: CGFloat = 72
            var minX = CGFloat.greatestFiniteMagnitude
            var maxX = -CGFloat.greatestFiniteMagnitude
            var minY = CGFloat.greatestFiniteMagnitude
            var maxY = -CGFloat.greatestFiniteMagnitude
            for node in nodes {
                minX = min(minX, CGFloat(node.x - node.width * 0.5))
                maxX = max(maxX, CGFloat(node.x + node.width * 0.5))
                minY = min(minY, CGFloat(node.y - node.height * 0.5))
                maxY = max(maxY, CGFloat(node.y + node.height * 0.5))
            }
            return CGRect(
                x: minX - padding,
                y: minY - padding,
                width: max(320, (maxX - minX) + padding * 2),
                height: max(240, (maxY - minY) + padding * 2)
            )
        }
        return CGRect(x: 0, y: 0, width: pageW, height: pageH)
    }

    @ViewBuilder
    private static func exportSurface(
        bounds: CGRect,
        inkImage: NSImage?,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) -> some View {
        let size = bounds.size
        let origin = bounds.origin
        ZStack(alignment: .topLeading) {
            Color.white
            if let inkImage {
                Image(nsImage: inkImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size.width, height: size.height)
            }
            exportConnectorsCanvas(size: size, origin: origin, nodes: nodes, connectors: connectors)
            ForEach(nodes) { node in
                exportNodeView(node: node, origin: origin)
            }
        }
        .frame(width: size.width, height: size.height)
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
