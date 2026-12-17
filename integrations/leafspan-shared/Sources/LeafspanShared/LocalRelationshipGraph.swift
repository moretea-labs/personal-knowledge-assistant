import CoreGraphics
import Foundation

// Relationship role of a node in a document's 1-hop local knowledge graph.
public enum LeafspanGraphRelationKind: String, Equatable, Hashable, Sendable {
    case center
    case outgoing
    case incoming
    case bidirectional
    case sharedTag
}

// A single node in the 1-hop local relationship graph with normalized layout coordinates in [0, 1] x [0, 1].
public struct LeafspanGraphNode: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let relation: LeafspanGraphRelationKind
    public let sharedTags: [String]
    public let targetPath: String?
    public let normalizedPosition: CGPoint

    public init(
        id: String,
        title: String,
        relation: LeafspanGraphRelationKind,
        sharedTags: [String] = [],
        targetPath: String? = nil,
        normalizedPosition: CGPoint
    ) {
        self.id = id
        self.title = title
        self.relation = relation
        self.sharedTags = sharedTags
        self.targetPath = targetPath
        self.normalizedPosition = normalizedPosition
    }
}

// A directed or associative edge connecting the active document with one of its 1-hop neighbors.
public struct LeafspanGraphEdge: Identifiable, Equatable, Sendable {
    public let id: String
    public let fromID: String
    public let toID: String
    public let relation: LeafspanGraphRelationKind

    public init(id: String, fromID: String, toID: String, relation: LeafspanGraphRelationKind) {
        self.id = id
        self.fromID = fromID
        self.toID = toID
        self.relation = relation
    }
}

// Complete 1-hop local graph for the currently inspected document.
public struct LeafspanLocalGraph: Equatable, Sendable {
    public let center: LeafspanGraphNode
    public let neighbors: [LeafspanGraphNode]
    public let edges: [LeafspanGraphEdge]

    public var isEmpty: Bool { neighbors.isEmpty }

    public init(center: LeafspanGraphNode, neighbors: [LeafspanGraphNode], edges: [LeafspanGraphEdge]) {
        self.center = center
        self.neighbors = neighbors
        self.edges = edges
    }
}

// Pure builder and deterministic radial layout engine for 1-hop local document graphs.
public enum LeafspanLocalGraphBuilder {
    public struct NeighborInput: Equatable, Sendable {
        public let id: String
        public let title: String
        public let targetPath: String?

        public init(id: String, title: String, targetPath: String? = nil) {
            self.id = id
            self.title = title
            self.targetPath = targetPath
        }
    }

    public static func build(
        centerID: String,
        centerTitle: String,
        outgoing: [NeighborInput],
        incoming: [NeighborInput],
        tagIndex: LeafspanTagIndex? = nil,
        maxNeighbors: Int = 12
    ) -> LeafspanLocalGraph {
        let cap = max(1, maxNeighbors)
        let centerNode = LeafspanGraphNode(
            id: centerID,
            title: centerTitle,
            relation: .center,
            sharedTags: [],
            targetPath: centerID,
            normalizedPosition: CGPoint(x: 0.5, y: 0.5)
        )

        var map: [String: AccumulatedNeighbor] = [:]
        mergeLinkNeighbors(outgoing, into: &map, centerID: centerID, isOutgoing: true)
        mergeLinkNeighbors(incoming, into: &map, centerID: centerID, isOutgoing: false)
        if let tagIndex {
            mergeSharedTagNeighbors(tagIndex, into: &map, centerID: centerID)
        }

        let selected = selectRankedNeighbors(from: map.values, limit: cap)
        let layout = layoutGraph(selected: selected, centerID: centerID)
        return LeafspanLocalGraph(center: centerNode, neighbors: layout.nodes, edges: layout.edges)
    }

    private struct AccumulatedNeighbor {
        let id: String
        var title: String
        var targetPath: String?
        var hasOutgoing = false
        var hasIncoming = false
        var sharedTags: [String] = []

        var relation: LeafspanGraphRelationKind {
            if hasOutgoing && hasIncoming { return .bidirectional }
            if hasOutgoing { return .outgoing }
            if hasIncoming { return .incoming }
            return .sharedTag
        }

        var priority: Int {
            switch relation {
            case .bidirectional: return 4
            case .outgoing: return 3
            case .incoming: return 2
            case .sharedTag: return 1
            case .center: return 5
            }
        }
    }

    private static func mergeLinkNeighbors(
        _ items: [NeighborInput],
        into map: inout [String: AccumulatedNeighbor],
        centerID: String,
        isOutgoing: Bool
    ) {
        for item in items where item.id != centerID && !item.id.isEmpty {
            var acc = map[item.id] ?? AccumulatedNeighbor(id: item.id, title: item.title, targetPath: item.targetPath)
            if isOutgoing {
                acc.hasOutgoing = true
            } else {
                acc.hasIncoming = true
            }
            if acc.targetPath == nil { acc.targetPath = item.targetPath }
            map[item.id] = acc
        }
    }

    private static func mergeSharedTagNeighbors(
        _ tagIndex: LeafspanTagIndex,
        into map: inout [String: AccumulatedNeighbor],
        centerID: String
    ) {
        guard let centerMeta = tagIndex.metadata(forPath: centerID),
              !centerMeta.allTags.isEmpty else {
            return
        }
        let centerTagSet = Set(centerMeta.allTags.map { $0.lowercased() })
        var displayByLower: [String: String] = [:]
        for tag in centerMeta.allTags {
            displayByLower[tag.lowercased()] = tag
        }

        for (path, meta) in tagIndex.documentsByPath where path != centerID {
            let overlap = meta.allTags
                .map { $0.lowercased() }
                .filter { centerTagSet.contains($0) }
            guard !overlap.isEmpty else { continue }
            let uniqueSorted = Array(Set(overlap)).sorted().map { displayByLower[$0] ?? $0 }
            let url = URL(fileURLWithPath: path)
            let fallbackTitle = url.deletingPathExtension().lastPathComponent
            var acc = map[path] ?? AccumulatedNeighbor(
                id: path,
                title: meta.frontmatter?.title ?? fallbackTitle,
                targetPath: path
            )
            acc.sharedTags = uniqueSorted
            map[path] = acc
        }
    }

    private static func selectRankedNeighbors(
        from candidates: Dictionary<String, AccumulatedNeighbor>.Values,
        limit: Int
    ) -> [AccumulatedNeighbor] {
        let ranked = candidates.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.sharedTags.count != rhs.sharedTags.count { return lhs.sharedTags.count > rhs.sharedTags.count }
            let titleCmp = lhs.title.localizedStandardCompare(rhs.title)
            if titleCmp != .orderedSame { return titleCmp == .orderedAscending }
            return lhs.id < rhs.id
        }
        return Array(ranked.prefix(limit))
    }

    private static func layoutGraph(
        selected: [AccumulatedNeighbor],
        centerID: String
    ) -> (nodes: [LeafspanGraphNode], edges: [LeafspanGraphEdge]) {
        let count = selected.count
        var neighborNodes: [LeafspanGraphNode] = []
        var edges: [LeafspanGraphEdge] = []
        neighborNodes.reserveCapacity(count)
        edges.reserveCapacity(count)

        for (index, item) in selected.enumerated() {
            let node = LeafspanGraphNode(
                id: item.id,
                title: item.title,
                relation: item.relation,
                sharedTags: item.sharedTags,
                targetPath: item.targetPath,
                normalizedPosition: normalizedRadialPosition(index: index, count: count)
            )
            neighborNodes.append(node)
            edges.append(makeEdge(for: item, centerID: centerID))
        }

        return (neighborNodes, edges)
    }

    private static func normalizedRadialPosition(index: Int, count: Int) -> CGPoint {
        let angle = (Double(index) / Double(max(1, count))) * (.pi * 2.0) - (.pi / 2.0)
        let radiusX: Double
        let radiusY: Double
        if count <= 6 {
            radiusX = 0.36
            radiusY = 0.34
        } else {
            let outer = (index % 2 == 0)
            radiusX = outer ? 0.39 : 0.31
            radiusY = outer ? 0.37 : 0.29
        }
        let x = min(0.92, max(0.08, 0.5 + cos(angle) * radiusX))
        let y = min(0.88, max(0.12, 0.5 + sin(angle) * radiusY))
        return CGPoint(x: x, y: y)
    }

    private static func makeEdge(for item: AccumulatedNeighbor, centerID: String) -> LeafspanGraphEdge {
        switch item.relation {
        case .incoming:
            return LeafspanGraphEdge(
                id: "\(item.id)->\(centerID)",
                fromID: item.id,
                toID: centerID,
                relation: .incoming
            )
        default:
            return LeafspanGraphEdge(
                id: "\(centerID)->\(item.id)",
                fromID: centerID,
                toID: item.id,
                relation: item.relation
            )
        }
    }
}
