import Foundation

/// Converts Mermaid `flowchart` / `graph` syntax into structured
/// `LeafspanCanvasNode` & `LeafspanCanvasConnector` diagrams and persists
/// them as canonical `.leafnote` packages.
public enum LeafspanMermaidToLeafnoteConverter {
    public enum LayoutDirection: Sendable, Equatable {
        case topDown
        case leftRight
    }

    public struct ParsedFlowchart: Sendable, Equatable {
        public let direction: LayoutDirection
        public let nodes: [LeafspanCanvasNode]
        public let connectors: [LeafspanCanvasConnector]
    }

    private struct RawNode {
        let id: String
        var title: String
        var shape: LeafspanCanvasNodeShape
    }

    private struct RawEdge {
        let fromID: String
        let toID: String
        let label: String?
    }

    private struct ExtractedGraph {
        var direction: LayoutDirection = .topDown
        var nodeOrder: [String] = []
        var nodeMap: [String: RawNode] = [:]
        var edges: [RawEdge] = []

        mutating func upsertNode(_ token: String) -> String? {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let parsed = LeafspanMermaidToLeafnoteConverter.parseNodeToken(trimmed)
            guard !parsed.id.isEmpty else { return nil }
            if var existing = nodeMap[parsed.id] {
                if existing.title == existing.id && parsed.title != parsed.id {
                    existing.title = parsed.title
                    existing.shape = parsed.shape
                    nodeMap[parsed.id] = existing
                }
            } else {
                nodeOrder.append(parsed.id)
                nodeMap[parsed.id] = parsed
            }
            return parsed.id
        }
    }

    /// Parses a Mermaid `flowchart` / `graph` block into positioned canvas nodes and connectors.
    public static func parseFlowchart(
        source: String,
        pageID: LeafspanInkPageID = LeafspanInkPageID(rawValue: "page-1"),
        canvasSize: LeafspanInkCanvasSize = LeafspanInkPaperPreset.infinite.canvasSize(orientation: .landscape)
    ) -> ParsedFlowchart {
        let graph = extractGraph(from: source)
        let depths = computeLayerDepths(nodeOrder: graph.nodeOrder, edges: graph.edges)
        let nodes = layoutCanvasNodes(
            graph: graph,
            depths: depths,
            pageID: pageID,
            canvasSize: canvasSize
        )
        let connectors = graph.edges.enumerated().map { idx, edge in
            LeafspanCanvasConnector(
                id: "mermaid-edge-\(idx + 1)",
                pageID: pageID,
                fromNodeID: "mermaid-\(edge.fromID)",
                toNodeID: "mermaid-\(edge.toID)",
                label: edge.label
            )
        }
        return ParsedFlowchart(direction: graph.direction, nodes: nodes, connectors: connectors)
    }

    /// Creates a non-colliding `.leafnote` package populated with the converted Mermaid flowchart.
    @discardableResult
    public static func createLeafnotePackage(
        fromMermaid source: String,
        baseTitle: String,
        in directory: URL,
        chinese: Bool = false,
        fileManager: FileManager = .default
    ) async throws -> URL {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let canvasSize = LeafspanInkPaperPreset.infinite.canvasSize(orientation: .landscape)
        let parsed = parseFlowchart(source: source, pageID: pageID, canvasSize: canvasSize)

        if parsed.nodes.isEmpty {
            return try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
                baseTitle: baseTitle,
                in: directory,
                chinese: chinese,
                fileManager: fileManager
            )
        }

        let candidate = uniquePackageURL(baseTitle: baseTitle, in: directory, chinese: chinese, fileManager: fileManager)
        let descriptor = LeafspanInkDocumentDescriptor(
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: canvasSize)
                )
            ],
            layers: [
                LeafspanInkLayerDescriptor(
                    id: LeafspanInkLayerID(rawValue: "layer-page-1"),
                    pageID: pageID
                )
            ],
            nodes: parsed.nodes,
            connectors: parsed.connectors
        )

        let store = LeafspanInkPackageStore(rootURL: candidate)
        try await store.saveDocument(descriptor)
        return candidate
    }

    private static func uniquePackageURL(
        baseTitle: String,
        in directory: URL,
        chinese: Bool,
        fileManager: FileManager
    ) -> URL {
        let trimmed = baseTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = chinese ? "流程图画布" : "Flowchart Canvas"
        let sanitized = (trimmed.isEmpty ? fallback : trimmed)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        var candidate = directory.appendingPathComponent("\(sanitized).leafnote", isDirectory: true)
        var suffix = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(sanitized) \(suffix).leafnote", isDirectory: true)
            suffix += 1
        }
        return candidate
    }

    private static func extractGraph(from source: String) -> ExtractedGraph {
        var graph = ExtractedGraph()
        for rawLine in source.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !shouldIgnoreLine(line) else { continue }
            if let dir = parseHeaderDirection(line) {
                graph.direction = dir
                continue
            }
            if let edge = parseEdgeLine(line) {
                if let fromID = graph.upsertNode(edge.lhs), let toID = graph.upsertNode(edge.rhs) {
                    graph.edges.append(RawEdge(fromID: fromID, toID: toID, label: edge.label))
                }
            } else if line.contains("[") || line.contains("{") || line.contains("(") {
                _ = graph.upsertNode(line)
            }
        }
        return graph
    }

    private static func shouldIgnoreLine(_ line: String) -> Bool {
        if line.isEmpty || line.hasPrefix("%%") || line.hasPrefix("```") { return true }
        let lower = line.lowercased()
        return lower == "end"
            || lower.hasPrefix("subgraph ")
            || lower.hasPrefix("classdef ")
            || lower.hasPrefix("style ")
            || lower.hasPrefix("class ")
    }

    private static func parseHeaderDirection(_ line: String) -> LayoutDirection? {
        let lower = line.lowercased()
        guard lower.hasPrefix("flowchart ") || lower.hasPrefix("graph ") else { return nil }
        return (lower.contains(" lr") || lower.contains(" rl")) ? .leftRight : .topDown
    }

    private static func computeLayerDepths(nodeOrder: [String], edges: [RawEdge]) -> [String: Int] {
        var indegree = Dictionary(uniqueKeysWithValues: nodeOrder.map { ($0, 0) })
        var outgoing: [String: [String]] = [:]
        for edge in edges {
            indegree[edge.toID, default: 0] += 1
            outgoing[edge.fromID, default: []].append(edge.toID)
        }
        var depth: [String: Int] = [:]
        var queue = nodeOrder.filter { (indegree[$0] ?? 0) == 0 }
        if queue.isEmpty, let first = nodeOrder.first { queue = [first] }
        for root in queue { depth[root] = 0 }

        var head = 0
        while head < queue.count {
            let current = queue[head]
            head += 1
            let nextDepth = (depth[current] ?? 0) + 1
            for neighbor in outgoing[current] ?? [] where depth[neighbor] == nil {
                depth[neighbor] = nextDepth
                queue.append(neighbor)
            }
        }
        return depth
    }

    private static func layoutCanvasNodes(
        graph: ExtractedGraph,
        depths: [String: Int],
        pageID: LeafspanInkPageID,
        canvasSize: LeafspanInkCanvasSize
    ) -> [LeafspanCanvasNode] {
        var layers: [Int: [String]] = [:]
        for id in graph.nodeOrder {
            layers[depths[id] ?? 0, default: []].append(id)
        }
        let stepX: Double = 248
        let stepY: Double = 132
        var result: [LeafspanCanvasNode] = []
        for layerIdx in layers.keys.sorted() {
            for (slotIdx, id) in (layers[layerIdx] ?? []).enumerated() {
                guard let raw = graph.nodeMap[id] else { continue }
                let isHorizontal = graph.direction == .leftRight
                let x = 120 + Double(isHorizontal ? layerIdx : slotIdx) * stepX
                let y = 120 + Double(isHorizontal ? slotIdx : layerIdx) * stepY
                let w: Double = raw.shape == .diamond ? 168 : 176
                let h: Double = raw.shape == .diamond ? 86 : 64
                result.append(
                    LeafspanCanvasNode(
                        id: "mermaid-\(raw.id)",
                        pageID: pageID,
                        shape: raw.shape,
                        title: raw.title,
                        x: min(x, max(120, canvasSize.width - w - 40)),
                        y: min(y, max(120, canvasSize.height - h - 40)),
                        width: w,
                        height: h
                    )
                )
            }
        }
        return result
    }

    private static func parseEdgeLine(_ line: String) -> (lhs: String, rhs: String, label: String?)? {
        let patterns: [(pattern: String, labelGroup: Int?)] = [
            (#"^(.+?)\s*(?:-->|-.->|==>|--o|--x)\s*\|([^|]+)\|\s*(.+)$"#, 2),
            (#"^(.+?)\s*--\s*([^->][^\n]*?)\s*-->\s*(.+)$"#, 2),
            (#"^(.+?)\s*(?:-->|-.->|==>|--o|--x|---)\s*(.+)$"#, nil)
        ]
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        for item in patterns {
            guard let regex = try? NSRegularExpression(pattern: item.pattern),
                  let match = regex.firstMatch(in: line, range: full) else { continue }
            let lhs = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if let lg = item.labelGroup {
                let label = ns.substring(with: match.range(at: lg)).trimmingCharacters(in: .whitespaces)
                let rhs = ns.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespaces)
                return (lhs, rhs, label.isEmpty ? nil : label)
            }
            let rhs = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            return (lhs, rhs, nil)
        }
        return nil
    }

    private static func parseNodeToken(_ token: String) -> RawNode {
        let patterns: [(String, LeafspanCanvasNodeShape)] = [
            (#"^([A-Za-z0-9_\-]+)\s*\[\((.+?)\)\]$"#, .database),
            (#"^([A-Za-z0-9_\-]+)\s*\(\((.+?)\)\)$"#, .ellipse),
            (#"^([A-Za-z0-9_\-]+)\s*\{\{(.+?)\}\}$"#, .hexagon),
            (#"^([A-Za-z0-9_\-]+)\s*\[\[(.+?)\]\]$"#, .subprocess),
            (#"^([A-Za-z0-9_\-]+)\s*\(\[(.+?)\]\)$"#, .rounded),
            (#"^([A-Za-z0-9_\-]+)\s*\{(.+?)\}$"#, .diamond),
            (#"^([A-Za-z0-9_\-]+)\s*\((.+?)\)$"#, .rounded),
            (#"^([A-Za-z0-9_\-]+)\s*\[(.+?)\]$"#, .rectangle)
        ]
        let ns = token as NSString
        let full = NSRange(location: 0, length: ns.length)
        for (pattern, shape) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: token, range: full) {
                let id = ns.substring(with: match.range(at: 1))
                let rawTitle = ns.substring(with: match.range(at: 2))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                return RawNode(id: id, title: rawTitle.isEmpty ? id : rawTitle, shape: shape)
            }
        }
        let cleanID = token.components(separatedBy: CharacterSet.whitespaces).first ?? token
        return RawNode(id: cleanID, title: cleanID, shape: .rounded)
    }
}
