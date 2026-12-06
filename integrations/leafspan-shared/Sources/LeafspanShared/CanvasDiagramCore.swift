import CoreGraphics
import Foundation

// MARK: - Canonical Excalidraw Swatches & Hex RGB

public struct LeafspanDiagramSwatch: Identifiable, Equatable, Sendable {
    public let id: String
    public let fillHex: String?
    public let strokeHex: String?
    public let previewRed: Double
    public let previewGreen: Double
    public let previewBlue: Double

    public init(
        id: String,
        fillHex: String?,
        strokeHex: String?,
        previewRed: Double,
        previewGreen: Double,
        previewBlue: Double
    ) {
        self.id = id
        self.fillHex = fillHex
        self.strokeHex = strokeHex
        self.previewRed = previewRed
        self.previewGreen = previewGreen
        self.previewBlue = previewBlue
    }
}

public enum LeafspanDiagramPalette {
    public static let swatches: [LeafspanDiagramSwatch] = [
        .init(id: "default", fillHex: nil, strokeHex: nil, previewRed: 0.12, previewGreen: 0.12, previewBlue: 0.14),
        .init(id: "blue", fillHex: "#A5D8FF", strokeHex: "#1971C2", previewRed: 0.10, previewGreen: 0.44, previewBlue: 0.76),
        .init(id: "emerald", fillHex: "#B2F2BB", strokeHex: "#2F9E44", previewRed: 0.18, previewGreen: 0.62, previewBlue: 0.27),
        .init(id: "amber", fillHex: "#FFEC99", strokeHex: "#F08C00", previewRed: 0.94, previewGreen: 0.55, previewBlue: 0.00),
        .init(id: "rose", fillHex: "#FFC9C9", strokeHex: "#E03131", previewRed: 0.88, previewGreen: 0.19, previewBlue: 0.19),
        .init(id: "violet", fillHex: "#EEBEFA", strokeHex: "#9C36B5", previewRed: 0.61, previewGreen: 0.21, previewBlue: 0.71),
    ]

    public static func parseHexRGB(_ hex: String?) -> (red: Double, green: Double, blue: Double)? {
        guard let hex, !hex.isEmpty else { return nil }
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6 else { return nil }
        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else { return nil }
        return (
            red: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0
        )
    }
}

// MARK: - Cross-Platform Layout & Geometry Engine

public enum LeafspanDiagramLayoutEngine {
    public static func edgeAnchor(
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

    public static func autoArrangeVertically(
        in descriptor: inout LeafspanInkDocumentDescriptor,
        pageID: LeafspanInkPageID,
        canvasSize: CGSize,
        isInfinite: Bool
    ) -> Int {
        let pageNodes = descriptor.nodes.filter { $0.pageID == pageID }
        guard pageNodes.count >= 2 else { return 0 }

        let pageConns = descriptor.connectors.filter { $0.pageID == pageID }
        var incomingCount: [String: Int] = Dictionary(uniqueKeysWithValues: pageNodes.map { ($0.id, 0) })
        var outgoing: [String: [String]] = [:]
        for c in pageConns {
            if incomingCount[c.toNodeID] != nil && incomingCount[c.fromNodeID] != nil {
                incomingCount[c.toNodeID, default: 0] += 1
                outgoing[c.fromNodeID, default: []].append(c.toNodeID)
            }
        }

        let sortedByY = pageNodes.sorted { $0.y < $1.y }
        var levelOf: [String: Int] = [:]
        var queue = sortedByY.filter { (incomingCount[$0.id] ?? 0) == 0 }.map(\.id)
        if queue.isEmpty, let first = sortedByY.first { queue = [first.id] }
        for id in queue { levelOf[id] = 0 }

        var head = 0
        while head < queue.count {
            let cur = queue[head]
            head += 1
            let nextLevel = (levelOf[cur] ?? 0) + 1
            for child in outgoing[cur] ?? [] {
                if levelOf[child] == nil {
                    levelOf[child] = nextLevel
                    queue.append(child)
                }
            }
        }
        var maxLevel = levelOf.values.max() ?? 0
        for node in sortedByY where levelOf[node.id] == nil {
            maxLevel += 1
            levelOf[node.id] = maxLevel
        }

        var rows: [[LeafspanCanvasNode]] = Array(repeating: [], count: maxLevel + 1)
        for node in pageNodes.sorted(by: { $0.x < $1.x }) {
            rows[levelOf[node.id] ?? 0].append(node)
        }

        let centerX = isInfinite
            ? (pageNodes.map(\.x).reduce(0, +) / Double(pageNodes.count))
            : Double(canvasSize.width) / 2
        var cursorY = isInfinite ? max(180.0, (pageNodes.map(\.y).min() ?? 240.0)) : 160.0
        let hGap = 44.0
        let vGap = 64.0

        for row in rows where !row.isEmpty {
            let totalW = row.map(\.width).reduce(0, +) + hGap * Double(max(0, row.count - 1))
            let maxH = row.map(\.height).max() ?? 60.0
            var x = centerX - totalW / 2
            for node in row {
                let targetX = max(node.width / 2 + 16, x + node.width / 2)
                let targetY = cursorY + maxH / 2
                if let idx = descriptor.nodes.firstIndex(where: { $0.id == node.id }) {
                    descriptor.nodes[idx].x = targetX
                    descriptor.nodes[idx].y = targetY
                }
                x += node.width + hGap
            }
            cursorY += maxH + vGap
        }
        return pageNodes.count
    }

    public static func alignCenterX(
        in descriptor: inout LeafspanInkDocumentDescriptor,
        pageID: LeafspanInkPageID
    ) -> Bool {
        let pageNodes = descriptor.nodes.filter { $0.pageID == pageID }
        guard pageNodes.count >= 2 else { return false }
        let avgX = pageNodes.map(\.x).reduce(0, +) / Double(pageNodes.count)
        for idx in descriptor.nodes.indices where descriptor.nodes[idx].pageID == pageID {
            descriptor.nodes[idx].x = max(descriptor.nodes[idx].width / 2 + 16, avgX)
        }
        return true
    }

    public static func recenterNodes(
        in descriptor: inout LeafspanInkDocumentDescriptor,
        from oldSize: LeafspanInkCanvasSize,
        to newSize: LeafspanInkCanvasSize,
        clampInsidePaper: Bool
    ) {
        let dx = (newSize.width - oldSize.width) / 2
        let dy = (newSize.height - oldSize.height) / 2
        for idx in descriptor.nodes.indices {
            var nx = descriptor.nodes[idx].x + dx
            var ny = descriptor.nodes[idx].y + dy
            if clampInsidePaper {
                let halfW = descriptor.nodes[idx].width / 2 + 16
                let halfH = descriptor.nodes[idx].height / 2 + 16
                nx = min(max(halfW, nx), max(halfW, newSize.width - halfW))
                ny = min(max(halfH, ny), max(halfH, newSize.height - halfH))
            }
            descriptor.nodes[idx].x = nx
            descriptor.nodes[idx].y = ny
        }
    }
}

// MARK: - Mermaid Exporter

public enum LeafspanDiagramExporter {
    public static func mermaid(
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) -> String {
        guard !nodes.isEmpty else { return "" }
        var idMap: [String: String] = [:]
        var lines: [String] = ["```mermaid", "flowchart TD"]
        for (idx, node) in nodes.enumerated() {
            let mID = "N\(idx + 1)"
            idMap[node.id] = mID
            let escaped = node.title
                .replacingOccurrences(of: "\"", with: "'")
                .replacingOccurrences(of: "\n", with: "<br/>")
            let decl: String
            switch node.shape {
            case .rounded:
                decl = "    \(mID)([\"\(escaped)\"])"
            case .diamond:
                decl = "    \(mID){\"\(escaped)\"}"
            case .ellipse:
                decl = "    \(mID)((\"\(escaped)\"))"
            case .rectangle, .sticky, .text:
                decl = "    \(mID)[\"\(escaped)\"]"
            }
            lines.append(decl)
        }
        for conn in connectors {
            guard let fromID = idMap[conn.fromNodeID], let toID = idMap[conn.toNodeID] else { continue }
            let arrow = conn.style == .dashed ? "-.->" : "-->"
            if let raw = conn.label?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                let safeLabel = raw.replacingOccurrences(of: "|", with: "-")
                lines.append("    \(fromID) \(arrow)|\(safeLabel)| \(toID)")
            } else {
                lines.append("    \(fromID) \(arrow) \(toID)")
            }
        }
        lines.append("```")
        return lines.joined(separator: "\n")
    }
}

// MARK: - Shared Diagram Mutator (Single Source of Truth for iPad & macOS)

public enum LeafspanDiagramMutator {
    public static func defaultDimensions(for shape: LeafspanCanvasNodeShape) -> (width: Double, height: Double) {
        switch shape {
        case .diamond: return (150, 96)
        case .sticky: return (164, 110)
        default: return (164, 60)
        }
    }

    @discardableResult
    public static func addNode(
        to descriptor: inout LeafspanInkDocumentDescriptor,
        pageID: LeafspanInkPageID,
        shape: LeafspanCanvasNodeShape,
        title: String,
        x: Double,
        y: Double
    ) -> LeafspanCanvasNode {
        let dims = defaultDimensions(for: shape)
        let node = LeafspanCanvasNode(
            pageID: pageID,
            shape: shape,
            title: title,
            x: x,
            y: y,
            width: dims.width,
            height: dims.height,
            fillStyle: (shape == .sticky || shape == .text) ? .solid : .hachure,
            fontFamily: .handwritten,
            roughness: 1.0
        )
        descriptor.nodes.append(node)
        return node
    }

    @discardableResult
    public static func duplicateNode(
        _ source: LeafspanCanvasNode,
        in descriptor: inout LeafspanInkDocumentDescriptor,
        offsetX: Double = 36,
        offsetY: Double = 36
    ) -> LeafspanCanvasNode {
        let clone = LeafspanCanvasNode(
            pageID: source.pageID,
            shape: source.shape,
            title: source.title,
            x: source.x + offsetX,
            y: source.y + offsetY,
            width: source.width,
            height: source.height,
            fillColorHex: source.fillColorHex,
            strokeColorHex: source.strokeColorHex,
            fillStyle: source.fillStyle,
            fontFamily: source.fontFamily,
            roughness: source.roughness
        )
        descriptor.nodes.append(clone)
        return clone
    }

    @discardableResult
    public static func addConnectedStep(
        from source: LeafspanCanvasNode,
        in descriptor: inout LeafspanInkDocumentDescriptor,
        nextTitle: String,
        connectorStyle: LeafspanCanvasConnectorStyle = .curved,
        canvasSize: CGSize,
        isInfinite: Bool
    ) -> (node: LeafspanCanvasNode, connector: LeafspanCanvasConnector) {
        let nextWidth: Double = 164
        let nextHeight: Double = 60
        let maxY = isInfinite ? 3300.0 : max(140.0, Double(canvasSize.height) - 60.0)
        var targetX = source.x
        var targetY = source.y + source.height / 2 + nextHeight / 2 + 56
        if targetY > maxY {
            targetY = source.y
            targetX = source.x + source.width / 2 + nextWidth / 2 + 64
        }
        let nextNode = LeafspanCanvasNode(
            pageID: source.pageID,
            shape: .rectangle,
            title: nextTitle,
            x: targetX,
            y: targetY,
            width: nextWidth,
            height: nextHeight,
            fillColorHex: source.fillColorHex,
            strokeColorHex: source.strokeColorHex,
            fillStyle: source.fillStyle,
            fontFamily: source.fontFamily,
            roughness: source.roughness
        )
        let connector = LeafspanCanvasConnector(
            pageID: source.pageID,
            fromNodeID: source.id,
            toNodeID: nextNode.id,
            style: connectorStyle,
            fontFamily: source.effectiveFontFamily
        )
        descriptor.nodes.append(nextNode)
        descriptor.connectors.append(connector)
        return (nextNode, connector)
    }

    @discardableResult
    public static func connectNodes(
        in descriptor: inout LeafspanInkDocumentDescriptor,
        pageID: LeafspanInkPageID,
        from fromID: String,
        to toID: String,
        style: LeafspanCanvasConnectorStyle = .curved
    ) -> LeafspanCanvasConnector? {
        guard fromID != toID else { return nil }
        let exists = descriptor.connectors.contains {
            $0.pageID == pageID && $0.fromNodeID == fromID && $0.toNodeID == toID
        }
        guard !exists else { return nil }
        let conn = LeafspanCanvasConnector(pageID: pageID, fromNodeID: fromID, toNodeID: toID, style: style)
        descriptor.connectors.append(conn)
        return conn
    }

    public static func deleteNode(
        _ nodeID: String,
        in descriptor: inout LeafspanInkDocumentDescriptor
    ) {
        descriptor.nodes.removeAll { $0.id == nodeID }
        descriptor.connectors.removeAll { $0.fromNodeID == nodeID || $0.toNodeID == nodeID }
    }

    public static func disconnectNode(
        _ nodeID: String,
        in descriptor: inout LeafspanInkDocumentDescriptor
    ) {
        descriptor.connectors.removeAll { $0.fromNodeID == nodeID || $0.toNodeID == nodeID }
    }

    public static func reverseConnector(
        _ connectorID: String,
        in descriptor: inout LeafspanInkDocumentDescriptor
    ) {
        guard let idx = descriptor.connectors.firstIndex(where: { $0.id == connectorID }) else { return }
        let origFrom = descriptor.connectors[idx].fromNodeID
        descriptor.connectors[idx].fromNodeID = descriptor.connectors[idx].toNodeID
        descriptor.connectors[idx].toNodeID = origFrom
    }

    public static func duplicatePage(
        at index: Int,
        in descriptor: inout LeafspanInkDocumentDescriptor
    ) -> (insertIndex: Int, sourceLayer: LeafspanInkLayerDescriptor?, newLayer: LeafspanInkLayerDescriptor)? {
        guard descriptor.pages.indices.contains(index) else { return nil }
        let sourcePage = descriptor.pages[index]
        let newPageID = LeafspanInkPageID(rawValue: "page-\(descriptor.pages.count + 1)-\(UUID().uuidString.prefix(6))")
        let newLayerID = LeafspanInkLayerID(rawValue: "layer-\(newPageID.rawValue)")
        let newPage = LeafspanInkPageDescriptor(id: newPageID, coordinateSpace: sourcePage.coordinateSpace)
        let newLayer = LeafspanInkLayerDescriptor(id: newLayerID, pageID: newPageID)
        let sourceLayer = descriptor.layers.first { $0.pageID == sourcePage.id }

        let insertAt = index + 1
        descriptor.pages.insert(newPage, at: insertAt)
        descriptor.layers.append(newLayer)

        var idMap: [String: String] = [:]
        for node in descriptor.nodes where node.pageID == sourcePage.id {
            let cloned = LeafspanCanvasNode(
                pageID: newPageID,
                shape: node.shape,
                title: node.title,
                x: node.x,
                y: node.y,
                width: node.width,
                height: node.height,
                fillColorHex: node.fillColorHex,
                strokeColorHex: node.strokeColorHex,
                fillStyle: node.fillStyle,
                fontFamily: node.fontFamily,
                roughness: node.roughness
            )
            idMap[node.id] = cloned.id
            descriptor.nodes.append(cloned)
        }
        for conn in descriptor.connectors where conn.pageID == sourcePage.id {
            if let fromID = idMap[conn.fromNodeID], let toID = idMap[conn.toNodeID] {
                descriptor.connectors.append(
                    LeafspanCanvasConnector(
                        pageID: newPageID,
                        fromNodeID: fromID,
                        toNodeID: toID,
                        label: conn.label,
                        style: conn.style,
                        fontFamily: conn.fontFamily
                    )
                )
            }
        }
        return (insertAt, sourceLayer, newLayer)
    }

    public static func deletePage(
        at index: Int,
        in descriptor: inout LeafspanInkDocumentDescriptor
    ) -> [LeafspanInkLayerDescriptor] {
        guard descriptor.pages.count > 1, descriptor.pages.indices.contains(index) else { return [] }
        let removedPage = descriptor.pages.remove(at: index)
        let removedLayers = descriptor.layers.filter { $0.pageID == removedPage.id }
        descriptor.layers.removeAll { $0.pageID == removedPage.id }
        descriptor.nodes.removeAll { $0.pageID == removedPage.id }
        descriptor.connectors.removeAll { $0.pageID == removedPage.id }
        return removedLayers
    }
}
