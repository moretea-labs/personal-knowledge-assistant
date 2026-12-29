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
    private static let maxSafeClearance: CGFloat = 1_000_000

    private static func finitePoint(_ point: CGPoint, fallback: CGPoint = .zero) -> CGPoint {
        CGPoint(
            x: point.x.isFinite ? point.x : fallback.x,
            y: point.y.isFinite ? point.y : fallback.y
        )
    }

    private static func finiteNonNegativeSize(_ size: CGSize) -> CGSize {
        CGSize(
            width: size.width.isFinite ? max(0, size.width) : 0,
            height: size.height.isFinite ? max(0, size.height) : 0
        )
    }

    private static func isFiniteRect(_ rect: CGRect) -> Bool {
        guard !rect.isNull, !rect.isInfinite else { return false }
        let s = rect.standardized
        return s.origin.x.isFinite && s.origin.y.isFinite
            && s.size.width.isFinite && s.size.height.isFinite
    }

    private static func finiteMidpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let midX = a.x * 0.5 + b.x * 0.5
        let midY = a.y * 0.5 + b.y * 0.5
        return CGPoint(
            x: midX.isFinite ? midX : (a.x.isFinite ? a.x : 0),
            y: midY.isFinite ? midY : (a.y.isFinite ? a.y : 0)
        )
    }

    public static func edgeAnchor(
        center: CGPoint,
        size: CGSize,
        shape: LeafspanCanvasNodeShape,
        toward target: CGPoint
    ) -> CGPoint {
        let safeCenter = finitePoint(center)
        let safeTarget = finitePoint(target, fallback: safeCenter)
        let safeSize = finiteNonNegativeSize(size)
        let dx = safeTarget.x - safeCenter.x
        let dy = safeTarget.y - safeCenter.y
        let halfW = max(1, safeSize.width / 2) + 4
        let halfH = max(1, safeSize.height / 2) + 4
        guard dx.isFinite, dy.isFinite, halfW.isFinite, halfH.isFinite else {
            return safeCenter
        }
        if abs(dx) < 0.001 && abs(dy) < 0.001 {
            return safeCenter
        }
        let t: CGFloat
        switch shape {
        case .diamond:
            let denom = abs(dx) / halfW + abs(dy) / halfH
            t = (denom.isFinite && denom > 0.0001) ? (1.0 / denom) : 1.0
        case .ellipse:
            let nx = dx / halfW
            let ny = dy / halfH
            let denom = hypot(nx, ny)
            t = (denom.isFinite && denom > 0.0001) ? (1.0 / denom) : 1.0
        case .rectangle, .rounded, .sticky, .text, .parallelogram, .database, .document, .subprocess, .hexagon:
            let tx = abs(dx) > 0.001 ? halfW / abs(dx) : .greatestFiniteMagnitude
            let ty = abs(dy) > 0.001 ? halfH / abs(dy) : .greatestFiniteMagnitude
            t = min(tx, ty)
        }
        guard t.isFinite else { return safeCenter }
        let rx = safeCenter.x + dx * t
        let ry = safeCenter.y + dy * t
        return CGPoint(
            x: rx.isFinite ? rx : safeCenter.x,
            y: ry.isFinite ? ry : safeCenter.y
        )
    }

    /// Obstacle-aware routed connector output (screen or world space).
    public struct RoutedConnector: Equatable, Sendable {
        public let waypoints: [CGPoint]
        public let labelPoint: CGPoint
        public let detoured: Bool

        public init(waypoints: [CGPoint], labelPoint: CGPoint, detoured: Bool) {
            self.waypoints = waypoints
            self.labelPoint = labelPoint
            self.detoured = detoured
        }
    }

    /// Liang-Barsky exact line segment vs axis-aligned rectangle intersection test.
    public static func segmentIntersectsRect(_ p1: CGPoint, _ p2: CGPoint, rect: CGRect) -> Bool {
        guard p1.x.isFinite, p1.y.isFinite, p2.x.isFinite, p2.y.isFinite, isFiniteRect(rect) else {
            return false
        }
        let targetRect = rect.standardized
        let dx = p2.x - p1.x
        let dy = p2.y - p1.y
        guard dx.isFinite, dy.isFinite else { return false }
        var t0: CGFloat = 0
        var t1: CGFloat = 1

        let checks: [(CGFloat, CGFloat)] = [
            (-dx, p1.x - targetRect.minX),
            (dx, targetRect.maxX - p1.x),
            (-dy, p1.y - targetRect.minY),
            (dy, targetRect.maxY - p1.y),
        ]
        for (p, q) in checks {
            if !q.isFinite { return false }
            if abs(p) < 1e-6 {
                if q < 0 { return false }
            } else {
                let r = q / p
                guard r.isFinite else { return false }
                if p < 0 {
                    if r > t1 { return false }
                    if r > t0 { t0 = r }
                } else {
                    if r < t0 { return false }
                    if r < t1 { t1 = r }
                }
            }
        }
        return t0 <= t1
    }

    /// Routes a connector between two nodes while avoiding intermediate obstacle node bounds.
    /// Produces clean orthogonal elbows or detour channels so straight/elbow/curved lines
    /// and their midpoint labels never cut through blocking elements.
    public static func routeConnector(
        fromCenter: CGPoint,
        fromSize: CGSize,
        fromShape: LeafspanCanvasNodeShape,
        toCenter: CGPoint,
        toSize: CGSize,
        toShape: LeafspanCanvasNodeShape,
        obstacleRects: [CGRect],
        style: LeafspanCanvasConnectorStyle,
        clearance: CGFloat = 14
    ) -> RoutedConnector {
        let safeFrom = finitePoint(fromCenter)
        let safeTo = finitePoint(toCenter, fallback: safeFrom)
        let safeFromSize = finiteNonNegativeSize(fromSize)
        let safeToSize = finiteNonNegativeSize(toSize)
        let safeClearance = clearance.isFinite ? min(max(0, clearance), maxSafeClearance) : 14

        let directStart = edgeAnchor(center: safeFrom, size: safeFromSize, shape: fromShape, toward: safeTo)
        let directEnd = edgeAnchor(center: safeTo, size: safeToSize, shape: toShape, toward: safeFrom)
        let inflatedObstacles = obstacleRects.compactMap { rect -> CGRect? in
            guard isFiniteRect(rect) else { return nil }
            let inflated = rect.standardized.insetBy(dx: -safeClearance, dy: -safeClearance)
            return isFiniteRect(inflated) ? inflated : nil
        }
        let spanY = abs(safeTo.y - safeFrom.y)
        let spanX = abs(safeTo.x - safeFrom.x)
        let preferVertical = (spanY.isFinite && spanX.isFinite) ? (spanY >= spanX * 0.65) : true

        let directPoints = directConnectorWaypoints(
            start: directStart,
            end: directEnd,
            style: style,
            preferVertical: preferVertical
        )

        if let blocked = blockingObstacleUnion(for: directPoints, in: inflatedObstacles) {
            return detourConnector(
                fromCenter: safeFrom,
                fromSize: safeFromSize,
                fromShape: fromShape,
                toCenter: safeTo,
                toSize: safeToSize,
                toShape: toShape,
                blocked: blocked,
                preferVertical: preferVertical,
                clearance: safeClearance
            )
        }

        let labelPt: CGPoint
        if directPoints.count == 4 {
            labelPt = finiteMidpoint(directPoints[1], directPoints[2])
        } else {
            labelPt = finiteMidpoint(directStart, directEnd)
        }
        return RoutedConnector(waypoints: directPoints, labelPoint: labelPt, detoured: false)
    }

    private static func directConnectorWaypoints(
        start: CGPoint,
        end: CGPoint,
        style: LeafspanCanvasConnectorStyle,
        preferVertical: Bool
    ) -> [CGPoint] {
        guard style == .elbow, abs(start.x - end.x) >= 3, abs(start.y - end.y) >= 3 else {
            return [start, end]
        }
        if preferVertical {
            let midY = (start.y + end.y) * 0.5
            return [start, CGPoint(x: start.x, y: midY), CGPoint(x: end.x, y: midY), end]
        }
        let midX = (start.x + end.x) * 0.5
        return [start, CGPoint(x: midX, y: start.y), CGPoint(x: midX, y: end.y), end]
    }

    private static func blockingObstacleUnion(
        for points: [CGPoint],
        in obstacles: [CGRect]
    ) -> CGRect? {
        var blockingUnion: CGRect?
        for rect in obstacles {
            let hits = (0..<(points.count - 1)).contains { idx in
                segmentIntersectsRect(points[idx], points[idx + 1], rect: rect)
            }
            if hits {
                blockingUnion = blockingUnion.map { $0.union(rect) } ?? rect
            }
        }
        return blockingUnion
    }

    private static func detourConnector(
        fromCenter: CGPoint,
        fromSize: CGSize,
        fromShape: LeafspanCanvasNodeShape,
        toCenter: CGPoint,
        toSize: CGSize,
        toShape: LeafspanCanvasNodeShape,
        blocked: CGRect,
        preferVertical: Bool,
        clearance: CGFloat
    ) -> RoutedConnector {
        let gutterPad = max(18, clearance * 1.4)
        if preferVertical {
            let midX = (fromCenter.x + toCenter.x) * 0.5
            let leftGutter = blocked.minX - gutterPad
            let rightGutter = blocked.maxX + gutterPad
            let gutterX = abs(midX - leftGutter) <= abs(rightGutter - midX) ? leftGutter : rightGutter
            let exitStart = edgeAnchor(
                center: fromCenter,
                size: fromSize,
                shape: fromShape,
                toward: CGPoint(x: gutterX, y: fromCenter.y)
            )
            let enterEnd = edgeAnchor(
                center: toCenter,
                size: toSize,
                shape: toShape,
                toward: CGPoint(x: gutterX, y: toCenter.y)
            )
            let waypoints = [
                exitStart,
                CGPoint(x: gutterX, y: exitStart.y),
                CGPoint(x: gutterX, y: enterEnd.y),
                enterEnd,
            ]
            let labelPt = CGPoint(x: gutterX, y: (exitStart.y + enterEnd.y) * 0.5)
            return RoutedConnector(waypoints: waypoints, labelPoint: labelPt, detoured: true)
        }

        let midY = (fromCenter.y + toCenter.y) * 0.5
        let topGutter = blocked.minY - gutterPad
        let bottomGutter = blocked.maxY + gutterPad
        let gutterY = abs(midY - topGutter) <= abs(bottomGutter - midY) ? topGutter : bottomGutter
        let exitStart = edgeAnchor(
            center: fromCenter,
            size: fromSize,
            shape: fromShape,
            toward: CGPoint(x: fromCenter.x, y: gutterY)
        )
        let enterEnd = edgeAnchor(
            center: toCenter,
            size: toSize,
            shape: toShape,
            toward: CGPoint(x: toCenter.x, y: gutterY)
        )
        let waypoints = [
            exitStart,
            CGPoint(x: exitStart.x, y: gutterY),
            CGPoint(x: enterEnd.x, y: gutterY),
            enterEnd,
        ]
        let labelPt = CGPoint(x: (exitStart.x + enterEnd.x) * 0.5, y: gutterY)
        return RoutedConnector(waypoints: waypoints, labelPoint: labelPt, detoured: true)
    }

    public static func autoArrangeVertically(
        in descriptor: inout LeafspanInkDocumentDescriptor,
        pageID: LeafspanInkPageID,
        canvasSize: CGSize,
        isInfinite: Bool
    ) -> Int {
        let pageNodes = descriptor.nodes.filter { $0.pageID == pageID }
        guard pageNodes.count >= 2 else { return 0 }

        let (rowsByLevel, incomingParents) = assignVerticalLevels(
            pageNodes: pageNodes,
            connectors: descriptor.connectors,
            pageID: pageID
        )
        let sortedLevels = rowsByLevel.keys.sorted()

        let hGap = 56.0
        let vGap = 72.0
        let finiteXs = pageNodes.map(\.x).filter(\.isFinite)
        let finiteYs = pageNodes.map(\.y).filter(\.isFinite)
        let safeCanvasWidth = (canvasSize.width.isFinite && canvasSize.width > 0) ? Double(canvasSize.width) : 840.0
        let rawCenterX = isInfinite
            ? (finiteXs.isEmpty ? 420.0 : (finiteXs.reduce(0, +) / Double(finiteXs.count)))
            : safeCanvasWidth / 2
        let centerX = rawCenterX.isFinite ? rawCenterX : (safeCanvasWidth / 2)
        var cursorY = isInfinite ? (finiteYs.min() ?? 240.0) : 140.0

        // Track assigned X per node so downstream rows sort by parent barycenter (minimizing edge crossings)
        var assignedX: [String: Double] = [:]

        for level in sortedLevels {
            guard let rawRow = rowsByLevel[level], !rawRow.isEmpty else { continue }
            let row = sortedVerticalRow(
                rawRow,
                centerX: centerX,
                incomingParents: incomingParents,
                assignedX: assignedX
            )

            let safeWidths = row.map { $0.width.isFinite ? max(0, $0.width) : 164.0 }
            let safeHeights = row.map { $0.height.isFinite ? max(0, $0.height) : 60.0 }
            let totalW = safeWidths.reduce(0, +) + hGap * Double(max(0, row.count - 1))
            let maxH = safeHeights.max() ?? 60.0
            // Shift the whole row start instead of clamping individual nodes so nodes NEVER overlap
            var cursorX = isInfinite ? (centerX - totalW / 2) : max(24.0, centerX - totalW / 2)
            for (rowIndex, node) in row.enumerated() {
                let nodeW = safeWidths[rowIndex]
                let targetX = cursorX + nodeW / 2
                let targetY = cursorY + maxH / 2
                if targetX.isFinite, targetY.isFinite,
                   let idx = descriptor.nodes.firstIndex(where: { $0.id == node.id }) {
                    descriptor.nodes[idx].x = targetX
                    descriptor.nodes[idx].y = targetY
                }
                if targetX.isFinite {
                    assignedX[node.id] = targetX
                }
                cursorX += nodeW + hGap
            }
            cursorY += maxH + vGap
        }
        return pageNodes.count
    }

    private static func assignVerticalLevels(
        pageNodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector],
        pageID: LeafspanInkPageID
    ) -> (rowsByLevel: [Int: [LeafspanCanvasNode]], incomingParents: [String: [String]]) {
        let nodeIDs = Set(pageNodes.map(\.id))
        let pageConns = connectors.filter {
            $0.pageID == pageID && nodeIDs.contains($0.fromNodeID) && nodeIDs.contains($0.toNodeID) && $0.fromNodeID != $0.toNodeID
        }
        var incomingCount: [String: Int] = Dictionary(
            pageNodes.map { ($0.id, 0) },
            uniquingKeysWith: { _, latest in latest }
        )
        var outgoing: [String: [String]] = [:]
        var incomingParents: [String: [String]] = [:]
        for c in pageConns {
            incomingCount[c.toNodeID, default: 0] += 1
            outgoing[c.fromNodeID, default: []].append(c.toNodeID)
            incomingParents[c.toNodeID, default: []].append(c.fromNodeID)
        }

        let sortedInitial = pageNodes.sorted { lhs, rhs in
            let ly = lhs.y.isFinite ? lhs.y : 0
            let ry = rhs.y.isFinite ? rhs.y : 0
            if ly != ry { return ly < ry }
            let lx = lhs.x.isFinite ? lhs.x : 0
            let rx = rhs.x.isFinite ? rhs.x : 0
            if lx != rx { return lx < rx }
            return lhs.id < rhs.id
        }
        var levelOf: [String: Int] = [:]
        var roots = sortedInitial.filter { (incomingCount[$0.id] ?? 0) == 0 }.map(\.id)
        if roots.isEmpty, let first = sortedInitial.first { roots = [first.id] }
        for id in roots { levelOf[id] = 0 }

        // Longest-path topological relaxation (bounded by nodeCount to safely handle cycles)
        let maxIterations = pageNodes.count
        var queue = roots
        var head = 0
        while head < queue.count {
            let cur = queue[head]
            head += 1
            let curLevel = levelOf[cur] ?? 0
            guard curLevel < maxIterations else { continue }
            for child in outgoing[cur] ?? [] {
                let candidate = curLevel + 1
                if candidate > (levelOf[child] ?? -1) {
                    levelOf[child] = candidate
                    queue.append(child)
                }
            }
        }
        var maxLevel = levelOf.values.max() ?? 0
        for node in sortedInitial where levelOf[node.id] == nil {
            maxLevel += 1
            levelOf[node.id] = maxLevel
        }

        var rowsByLevel: [Int: [LeafspanCanvasNode]] = [:]
        for node in pageNodes {
            rowsByLevel[levelOf[node.id] ?? 0, default: []].append(node)
        }
        return (rowsByLevel, incomingParents)
    }

    private static func sortedVerticalRow(
        _ row: [LeafspanCanvasNode],
        centerX: Double,
        incomingParents: [String: [String]],
        assignedX: [String: Double]
    ) -> [LeafspanCanvasNode] {
        row.sorted { lhs, rhs in
            let lhsX = lhs.x.isFinite ? lhs.x : centerX
            let rhsX = rhs.x.isFinite ? rhs.x : centerX
            let lhsParents = (incomingParents[lhs.id] ?? []).compactMap { assignedX[$0] }
            let rhsParents = (incomingParents[rhs.id] ?? []).compactMap { assignedX[$0] }
            let lhsBary = lhsParents.isEmpty ? lhsX : (lhsParents.reduce(0, +) / Double(lhsParents.count))
            let rhsBary = rhsParents.isEmpty ? rhsX : (rhsParents.reduce(0, +) / Double(rhsParents.count))
            if abs(lhsBary - rhsBary) > 0.5 {
                return lhsBary < rhsBary
            }
            if abs(lhsX - rhsX) > 0.5 {
                return lhsX < rhsX
            }
            return lhs.id < rhs.id
        }
    }

    public static func alignCenterX(
        in descriptor: inout LeafspanInkDocumentDescriptor,
        pageID: LeafspanInkPageID
    ) -> Bool {
        let pageNodes = descriptor.nodes.filter { $0.pageID == pageID }
        guard pageNodes.count >= 2 else { return false }
        let finiteXs = pageNodes.map(\.x).filter(\.isFinite)
        guard !finiteXs.isEmpty else { return false }
        let avgX = finiteXs.reduce(0, +) / Double(finiteXs.count)
        guard avgX.isFinite else { return false }
        for idx in descriptor.nodes.indices where descriptor.nodes[idx].pageID == pageID {
            let safeW = descriptor.nodes[idx].width.isFinite ? max(0, descriptor.nodes[idx].width) : 0
            descriptor.nodes[idx].x = max(safeW / 2 + 16, avgX)
        }
        return true
    }

    public static func recenterNodes(
        in descriptor: inout LeafspanInkDocumentDescriptor,
        from oldSize: LeafspanInkCanvasSize,
        to newSize: LeafspanInkCanvasSize,
        clampInsidePaper: Bool
    ) {
        guard oldSize.width.isFinite, oldSize.height.isFinite,
              newSize.width.isFinite, newSize.height.isFinite else { return }
        let dx = (newSize.width - oldSize.width) / 2
        let dy = (newSize.height - oldSize.height) / 2
        guard dx.isFinite, dy.isFinite else { return }
        for idx in descriptor.nodes.indices {
            let rawX = descriptor.nodes[idx].x
            let rawY = descriptor.nodes[idx].y
            guard rawX.isFinite, rawY.isFinite else { continue }
            var nx = rawX + dx
            var ny = rawY + dy
            if clampInsidePaper {
                let safeW = descriptor.nodes[idx].width.isFinite ? max(0, descriptor.nodes[idx].width) : 0
                let safeH = descriptor.nodes[idx].height.isFinite ? max(0, descriptor.nodes[idx].height) : 0
                let halfW = safeW / 2 + 16
                let halfH = safeH / 2 + 16
                nx = min(max(halfW, nx), max(halfW, newSize.width - halfW))
                ny = min(max(halfH, ny), max(halfH, newSize.height - halfH))
            }
            if nx.isFinite, ny.isFinite {
                descriptor.nodes[idx].x = nx
                descriptor.nodes[idx].y = ny
            }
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
            let cleaned = escapeMermaidText(node.title, escapePipes: false)
            let escaped = cleaned.isEmpty ? mID : cleaned
            let decl: String
            switch node.shape {
            case .rounded:
                decl = "    \(mID)([\"\(escaped)\"])"
            case .diamond:
                decl = "    \(mID){\"\(escaped)\"}"
            case .ellipse:
                decl = "    \(mID)((\"\(escaped)\"))"
            case .parallelogram:
                decl = "    \(mID)[/\"\(escaped)\"/]"
            case .database:
                decl = "    \(mID)[(\"\(escaped)\")]"
            case .subprocess:
                decl = "    \(mID)[[\"\(escaped)\"]]"
            case .hexagon:
                decl = "    \(mID){{\"\(escaped)\"}}"
            case .rectangle, .sticky, .text, .document:
                decl = "    \(mID)[\"\(escaped)\"]"
            }
            lines.append(decl)
        }
        for conn in connectors {
            guard let fromID = idMap[conn.fromNodeID], let toID = idMap[conn.toNodeID] else { continue }
            let arrow = conn.style == .dashed ? "-.->" : "-->"
            if let raw = conn.label {
                let safeLabel = escapeMermaidText(raw, escapePipes: true)
                if !safeLabel.isEmpty {
                    lines.append("    \(fromID) \(arrow)|\(safeLabel)| \(toID)")
                    continue
                }
            }
            lines.append("    \(fromID) \(arrow) \(toID)")
        }
        lines.append("```")
        return lines.joined(separator: "\n")
    }

    private static func escapeMermaidText(_ raw: String, escapePipes: Bool) -> String {
        var text = LeafspanLineEnding.normalizeToLF(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\"", with: "'")
        if escapePipes {
            text = text.replacingOccurrences(of: "|", with: "-")
        }
        return text.replacingOccurrences(of: "\n", with: "<br/>")
    }
}

// MARK: - Shared Diagram Mutator (Single Source of Truth for iPad & macOS)

public enum LeafspanDiagramMutator {
    public static func defaultDimensions(for shape: LeafspanCanvasNodeShape) -> (width: Double, height: Double) {
        switch shape {
        case .diamond: return (156, 96)
        case .sticky: return (168, 112)
        case .database: return (156, 82)
        case .document: return (168, 72)
        case .parallelogram, .hexagon, .subprocess: return (176, 62)
        default: return (164, 60)
        }
    }

    public struct NodePresetStyle: Sendable {
        public let fillHex: String?
        public let strokeHex: String?
        public let fillStyle: LeafspanCanvasFillStyle
        public let fontFamily: LeafspanCanvasFontFamily
        public let roughness: Double
        public let connectorStyle: LeafspanCanvasConnectorStyle
    }

    /// Resolves canonical node & connector styling for a whole-diagram theme preset.
    public static func style(
        for preset: LeafspanDiagramThemePreset,
        shape: LeafspanCanvasNodeShape
    ) -> NodePresetStyle {
        switch preset {
        case .sketch:
            sketchStyle(for: shape)
        case .modern:
            modernStyle(for: shape)
        case .blueprint:
            blueprintStyle(for: shape)
        case .colorful:
            colorfulStyle(for: shape)
        }
    }

    private static func sketchStyle(for shape: LeafspanCanvasNodeShape) -> NodePresetStyle {
        let fillHex: String? = switch shape {
        case .sticky: "#FEF08A"
        case .rounded: "#DBEAFE"
        case .diamond: "#FEF3C7"
        case .database: "#E0E7FF"
        case .text: nil
        default: "#F1F5F9"
        }
        let strokeHex: String? = switch shape {
        case .sticky: "#D97706"
        case .rounded: "#2563EB"
        case .diamond: "#B45309"
        case .database: "#4F46E5"
        default: "#334155"
        }
        return NodePresetStyle(
            fillHex: fillHex,
            strokeHex: strokeHex,
            fillStyle: (shape == .sticky || shape == .text) ? .solid : .hachure,
            fontFamily: .handwritten,
            roughness: 1.0,
            connectorStyle: .curved
        )
    }

    private static func modernStyle(for shape: LeafspanCanvasNodeShape) -> NodePresetStyle {
        let fillHex: String? = switch shape {
        case .sticky: "#FEF9C3"
        case .rounded: "#EFF6FF"
        case .text: nil
        default: "#FFFFFF"
        }
        let strokeHex: String? = switch shape {
        case .sticky: "#EAB308"
        case .rounded: "#3B82F6"
        default: "#CBD5E1"
        }
        return NodePresetStyle(
            fillHex: fillHex,
            strokeHex: strokeHex,
            fillStyle: .solid,
            fontFamily: .sans,
            roughness: 0.0,
            connectorStyle: .straight
        )
    }

    private static func blueprintStyle(for shape: LeafspanCanvasNodeShape) -> NodePresetStyle {
        let fillHex: String? = switch shape {
        case .sticky: "#FEF3C7"
        case .rounded, .database: "#DBEAFE"
        case .diamond, .hexagon: "#E0F2FE"
        case .text: nil
        default: "#F0F9FF"
        }
        let strokeHex: String? = switch shape {
        case .sticky: "#D97706"
        default: "#0284C7"
        }
        return NodePresetStyle(
            fillHex: fillHex,
            strokeHex: strokeHex,
            fillStyle: .solid,
            fontFamily: .code,
            roughness: 0.0,
            connectorStyle: .straight
        )
    }

    private static func colorfulStyle(for shape: LeafspanCanvasNodeShape) -> NodePresetStyle {
        let (fillHex, strokeHex): (String?, String?) = switch shape {
        case .rounded: ("#CCFBF1", "#0D9488")
        case .rectangle, .subprocess: ("#DBEAFE", "#2563EB")
        case .diamond, .hexagon: ("#FEF3C7", "#D97706")
        case .database: ("#EDE9FE", "#7C3AED")
        case .parallelogram, .document: ("#FCE7F3", "#DB2777")
        case .ellipse: ("#DCFCE7", "#16A34A")
        case .sticky: ("#FEF08A", "#CA8A04")
        case .text: (nil, nil)
        }
        return NodePresetStyle(
            fillHex: fillHex,
            strokeHex: strokeHex,
            fillStyle: .solid,
            fontFamily: .sans,
            roughness: 0.35,
            connectorStyle: .curved
        )
    }

    /// Applies one connector line style across all existing connectors on `pageID`.
    public static func applyConnectorStyle(
        _ style: LeafspanCanvasConnectorStyle,
        to descriptor: inout LeafspanInkDocumentDescriptor,
        pageID: LeafspanInkPageID
    ) {
        for idx in descriptor.connectors.indices where descriptor.connectors[idx].pageID == pageID {
            descriptor.connectors[idx].style = style
        }
    }

    /// Applies one whole-diagram visual theme preset to every node and connector on `pageID`.
    public static func applyThemePreset(
        _ preset: LeafspanDiagramThemePreset,
        to descriptor: inout LeafspanInkDocumentDescriptor,
        pageID: LeafspanInkPageID
    ) {
        let baseStyle = style(for: preset, shape: .rectangle)
        for idx in descriptor.nodes.indices where descriptor.nodes[idx].pageID == pageID {
            let s = style(for: preset, shape: descriptor.nodes[idx].shape)
            descriptor.nodes[idx].fillColorHex = s.fillHex
            descriptor.nodes[idx].strokeColorHex = s.strokeHex
            descriptor.nodes[idx].fillStyle = s.fillStyle
            descriptor.nodes[idx].fontFamily = s.fontFamily
            descriptor.nodes[idx].roughness = s.roughness
        }
        for idx in descriptor.connectors.indices where descriptor.connectors[idx].pageID == pageID {
            descriptor.connectors[idx].style = baseStyle.connectorStyle
            descriptor.connectors[idx].fontFamily = baseStyle.fontFamily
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

    public enum PageInsertionPosition: String, CaseIterable, Sendable, Identifiable {
        case afterCurrent
        case beforeCurrent
        case end

        public var id: String { rawValue }
    }

    public static func insertPage(
        position: PageInsertionPosition,
        currentIndex: Int,
        paperTemplate: LeafspanInkPaperTemplate? = nil,
        in descriptor: inout LeafspanInkDocumentDescriptor
    ) -> (page: LeafspanInkPageDescriptor, layer: LeafspanInkLayerDescriptor, insertIndex: Int) {
        let nextNumber = descriptor.pages.count + 1
        let pageID = LeafspanInkPageID(rawValue: "page-\(nextNumber)-\(UUID().uuidString.prefix(6))")
        let layerID = LeafspanInkLayerID(rawValue: "layer-\(pageID.rawValue)")
        let pageCanvasSize = descriptor.paperPreset.canvasSize(orientation: descriptor.orientation)
        let resolvedOverride: LeafspanInkPaperTemplate? = (paperTemplate == descriptor.paperTemplate) ? nil : paperTemplate
        let newPage = LeafspanInkPageDescriptor(
            id: pageID,
            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: pageCanvasSize),
            paperTemplate: resolvedOverride
        )
        let newLayer = LeafspanInkLayerDescriptor(id: layerID, pageID: pageID)

        let rawIndex: Int
        switch position {
        case .beforeCurrent:
            rawIndex = currentIndex
        case .afterCurrent:
            rawIndex = currentIndex + 1
        case .end:
            rawIndex = descriptor.pages.count
        }
        let insertIndex = min(max(0, rawIndex), descriptor.pages.count)
        descriptor.pages.insert(newPage, at: insertIndex)
        descriptor.layers.append(newLayer)
        return (newPage, newLayer, insertIndex)
    }

    public static func duplicatePage(
        at index: Int,
        in descriptor: inout LeafspanInkDocumentDescriptor
    ) -> (insertIndex: Int, sourceLayer: LeafspanInkLayerDescriptor?, newLayer: LeafspanInkLayerDescriptor)? {
        guard descriptor.pages.indices.contains(index) else { return nil }
        let sourcePage = descriptor.pages[index]
        let newPageID = LeafspanInkPageID(rawValue: "page-\(descriptor.pages.count + 1)-\(UUID().uuidString.prefix(6))")
        let newLayerID = LeafspanInkLayerID(rawValue: "layer-\(newPageID.rawValue)")
        let newPage = LeafspanInkPageDescriptor(
            id: newPageID,
            coordinateSpace: sourcePage.coordinateSpace,
            paperTemplate: sourcePage.paperTemplate
        )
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
        if let ocrText = descriptor.recognizedTextByPage[sourcePage.id.rawValue] {
            descriptor.recognizedTextByPage[newPageID.rawValue] = ocrText
        }
        if let ocrHash = descriptor.ocrSourceHashesByPage[sourcePage.id.rawValue] {
            descriptor.ocrSourceHashesByPage[newPageID.rawValue] = ocrHash
        }
        return (insertAt, sourceLayer, newLayer)
    }

    public struct PageOCRState: Equatable, Sendable {
        public let recognizedText: String?
        public let ocrSourceHash: String?

        public init(recognizedText: String?, ocrSourceHash: String?) {
            self.recognizedText = recognizedText
            self.ocrSourceHash = ocrSourceHash
        }

        public var isEmpty: Bool {
            let trimmedText = recognizedText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmedText.isEmpty && ocrSourceHash == nil
        }
    }

    @discardableResult
    public static func clearPageOCR(
        forPageID pageID: LeafspanInkPageID,
        in descriptor: inout LeafspanInkDocumentDescriptor
    ) -> PageOCRState {
        let key = pageID.rawValue
        let previous = PageOCRState(
            recognizedText: descriptor.recognizedTextByPage.removeValue(forKey: key),
            ocrSourceHash: descriptor.ocrSourceHashesByPage.removeValue(forKey: key)
        )
        return previous
    }

    public static func restorePageOCR(
        _ state: PageOCRState,
        forPageID pageID: LeafspanInkPageID,
        in descriptor: inout LeafspanInkDocumentDescriptor
    ) {
        let key = pageID.rawValue
        if let text = state.recognizedText,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            descriptor.recognizedTextByPage[key] = text
        } else {
            descriptor.recognizedTextByPage.removeValue(forKey: key)
        }
        if let hash = state.ocrSourceHash, !hash.isEmpty {
            descriptor.ocrSourceHashesByPage[key] = hash
        } else {
            descriptor.ocrSourceHashesByPage.removeValue(forKey: key)
        }
    }

    public static func setRecognizedText(
        _ rawText: String,
        forPageKey pageKey: String,
        in descriptor: inout LeafspanInkDocumentDescriptor
    ) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            descriptor.recognizedTextByPage.removeValue(forKey: pageKey)
        } else {
            descriptor.recognizedTextByPage[pageKey] = trimmed
        }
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
        descriptor.recognizedTextByPage.removeValue(forKey: removedPage.id.rawValue)
        descriptor.ocrSourceHashesByPage.removeValue(forKey: removedPage.id.rawValue)
        return removedLayers
    }
}
