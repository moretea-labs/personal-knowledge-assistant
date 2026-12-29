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
        let style: LeafspanCanvasConnectorStyle
        let bidirectional: Bool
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

    private struct ParsedChainEdge {
        let lhs: String
        let rhs: String
        let label: String?
        let style: LeafspanCanvasConnectorStyle
        let bidirectional: Bool
    }

    private static let classShorthandRegex = try? NSRegularExpression(pattern: #":::[A-Za-z0-9_\-]+$"#)
    private static let brTagRegex = try? NSRegularExpression(pattern: #"<br\s*/?>"#, options: [.caseInsensitive])
    private static let nodeTokenPatterns: [(regex: NSRegularExpression, shape: LeafspanCanvasNodeShape)] = {
        let specs: [(String, LeafspanCanvasNodeShape)] = [
            (#"^([A-Za-z0-9_\-]+)\s*\[\((.+?)\)\]$"#, .database),
            (#"^([A-Za-z0-9_\-]+)\s*\(\(\((.+?)\)\)\)$"#, .ellipse),
            (#"^([A-Za-z0-9_\-]+)\s*\(\((.+?)\)\)$"#, .ellipse),
            (#"^([A-Za-z0-9_\-]+)\s*\{\{(.+?)\}\}$"#, .hexagon),
            (#"^([A-Za-z0-9_\-]+)\s*\[\[(.+?)\]\]$"#, .subprocess),
            (#"^([A-Za-z0-9_\-]+)\s*\(\[(.+?)\]\)$"#, .rounded),
            (#"^([A-Za-z0-9_\-]+)\s*\[/(.+?)/\]$"#, .parallelogram),
            (#"^([A-Za-z0-9_\-]+)\s*\[\\(.+?)\\\]$"#, .parallelogram),
            (#"^([A-Za-z0-9_\-]+)\s*\[/(.+?)\\\]$"#, .parallelogram),
            (#"^([A-Za-z0-9_\-]+)\s*\[\\(.+?)/\]$"#, .parallelogram),
            (#"^([A-Za-z0-9_\-]+)\s*\{(.+?)\}$"#, .diamond),
            (#"^([A-Za-z0-9_\-]+)\s*\((.+?)\)$"#, .rounded),
            (#"^([A-Za-z0-9_\-]+)\s*\[(.+?)\]$"#, .rectangle)
        ]
        return specs.compactMap { pattern, shape in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return (regex, shape)
        }
    }()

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
        var connectors: [LeafspanCanvasConnector] = []
        for edge in graph.edges {
            let nextIndex = connectors.count + 1
            connectors.append(
                LeafspanCanvasConnector(
                    id: "mermaid-edge-\(nextIndex)",
                    pageID: pageID,
                    fromNodeID: "mermaid-\(edge.fromID)",
                    toNodeID: "mermaid-\(edge.toID)",
                    label: edge.label,
                    style: edge.style
                )
            )
            if edge.bidirectional && edge.fromID != edge.toID {
                let reverseIndex = connectors.count + 1
                connectors.append(
                    LeafspanCanvasConnector(
                        id: "mermaid-edge-\(reverseIndex)",
                        pageID: pageID,
                        fromNodeID: "mermaid-\(edge.toID)",
                        toNodeID: "mermaid-\(edge.fromID)",
                        label: nil,
                        style: edge.style
                    )
                )
            }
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
        try await createLeafnotePackage(
            fromMermaid: source,
            baseTitle: baseTitle,
            in: directory,
            language: chinese ? .simplifiedChinese : .english,
            fileManager: fileManager
        )
    }

    /// Creates a non-colliding `.leafnote` package populated with the converted Mermaid flowchart,
    /// using trilingual EN/ZH/JA fallback titles and starter nodes when the block has no flowchart nodes.
    @discardableResult
    public static func createLeafnotePackage(
        fromMermaid source: String,
        baseTitle: String,
        in directory: URL,
        language: LeafspanStudyLanguage,
        fileManager: FileManager = .default
    ) async throws -> URL {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let canvasSize = LeafspanInkPaperPreset.infinite.canvasSize(orientation: .landscape)
        let parsed = parseFlowchart(source: source, pageID: pageID, canvasSize: canvasSize)

        if parsed.nodes.isEmpty {
            return try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
                baseTitle: baseTitle,
                in: directory,
                language: language,
                fileManager: fileManager
            )
        }

        let safeDirectory = try LeafspanCrossDocumentLinkBuilder.validateWritableDirectory(
            directory,
            fileManager: fileManager
        )
        let fallback = fallbackCanvasTitle(language: language)
        let candidate = LeafspanCrossDocumentLinkBuilder.uniqueLeafnotePackageURL(
            baseTitle: baseTitle,
            fallbackTitle: fallback,
            in: safeDirectory,
            fileManager: fileManager
        )
        let descriptor = LeafspanCrossDocumentLinkBuilder.makeInfiniteLeafnoteDescriptor(
            pageID: pageID,
            canvasSize: canvasSize,
            nodes: parsed.nodes,
            connectors: parsed.connectors
        )

        let store = LeafspanInkPackageStore(rootURL: candidate)
        try await store.createDocument(descriptor)
        return candidate
    }

    /// Returns a localized default package base title for a Mermaid-derived `.leafnote` whiteboard.
    public static func defaultPackageBaseTitle(
        forNoteStem stem: String?,
        language: LeafspanStudyLanguage
    ) -> String {
        let trimmed = stem?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            return fallbackCanvasTitle(language: language)
        }
        switch language {
        case .english: return "\(trimmed) Flowchart"
        case .simplifiedChinese: return "\(trimmed) 流程图"
        case .japanese: return "\(trimmed) フローチャート"
        }
    }

    private static func fallbackCanvasTitle(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Flowchart Canvas"
        case .simplifiedChinese: return "流程图画布"
        case .japanese: return "フローチャートキャンバス"
        }
    }

    private static func extractGraph(from source: String) -> ExtractedGraph {
        var graph = ExtractedGraph()
        let cleanedSource = source.hasPrefix("\u{FEFF}") ? String(source.dropFirst()) : source
        for rawLine in LeafspanPreviewCodeFence.splitLinesNormalized(cleanedSource) {
            let trimmedLine = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLine.isEmpty,
                  !trimmedLine.hasPrefix("%%"),
                  !trimmedLine.hasPrefix("```") else { continue }

            for statement in splitTopLevel(trimmedLine, delimiter: ";") {
                let line = statement.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !shouldIgnoreLine(line) else { continue }
                if let dir = parseHeaderDirection(line) {
                    graph.direction = dir
                    continue
                }
                let chainEdges = parseEdgeChain(line)
                if !chainEdges.isEmpty {
                    for edge in chainEdges {
                        let lhsNodes = splitTopLevel(edge.lhs, delimiter: "&")
                        let rhsNodes = splitTopLevel(edge.rhs, delimiter: "&")
                        for lhsToken in lhsNodes {
                            guard let fromID = graph.upsertNode(lhsToken) else { continue }
                            for rhsToken in rhsNodes {
                                guard let toID = graph.upsertNode(rhsToken) else { continue }
                                graph.edges.append(RawEdge(
                                    fromID: fromID,
                                    toID: toID,
                                    label: edge.label,
                                    style: edge.style,
                                    bidirectional: edge.bidirectional
                                ))
                            }
                        }
                    }
                } else {
                    for token in splitTopLevel(line, delimiter: "&") {
                        if token.contains("[") || token.contains("{") || token.contains("(") {
                            _ = graph.upsertNode(token)
                        }
                    }
                }
            }
        }
        return graph
    }

    private static func shouldIgnoreLine(_ line: String) -> Bool {
        if line.isEmpty || line.hasPrefix("%%") || line.hasPrefix("```") { return true }
        let lower = line.lowercased()
        let firstToken = lower.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? lower
        switch firstToken {
        case "end", "subgraph", "classdef", "style", "class", "direction", "linkstyle", "click":
            return true
        default:
            return lower.hasPrefix("acctitle:") || lower.hasPrefix("accdescr:")
        }
    }

    private static func parseHeaderDirection(_ line: String) -> LayoutDirection? {
        let tokens = line.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let head = tokens.first, head == "flowchart" || head == "graph" else { return nil }
        guard tokens.count >= 2 else { return .topDown }
        return (tokens[1] == "lr" || tokens[1] == "rl") ? .leftRight : .topDown
    }

    private static func computeLayerDepths(nodeOrder: [String], edges: [RawEdge]) -> [String: Int] {
        var indegree = Dictionary(nodeOrder.map { ($0, 0) }, uniquingKeysWith: { existing, _ in existing })
        var outgoing: [String: [String]] = [:]
        for edge in edges where edge.fromID != edge.toID {
            indegree[edge.toID, default: 0] += 1
            outgoing[edge.fromID, default: []].append(edge.toID)
        }

        var depth: [String: Int] = [:]
        var queue = nodeOrder.filter { (indegree[$0] ?? 0) == 0 }
        for root in queue { depth[root] = 0 }

        func drainQueue() {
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
        }

        drainQueue()
        for id in nodeOrder where depth[id] == nil {
            depth[id] = 0
            queue.append(id)
            drainQueue()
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

    private static func splitTopLevel(_ text: String, delimiter: Character) -> [String] {
        let chars = Array(text)
        var parts: [String] = []
        var start = 0
        var squareDepth = 0
        var roundDepth = 0
        var curlyDepth = 0
        var quote: Character?
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if let q = quote {
                if ch == "\\" && i + 1 < chars.count {
                    i += 2
                    continue
                }
                if ch == q { quote = nil }
                i += 1
                continue
            }
            switch ch {
            case "\"", "'":
                quote = ch
            case "[":
                squareDepth += 1
            case "]":
                squareDepth = max(0, squareDepth - 1)
            case "(":
                roundDepth += 1
            case ")":
                roundDepth = max(0, roundDepth - 1)
            case "{":
                curlyDepth += 1
            case "}":
                curlyDepth = max(0, curlyDepth - 1)
            case delimiter where squareDepth == 0 && roundDepth == 0 && curlyDepth == 0:
                let part = String(chars[start..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !part.isEmpty { parts.append(part) }
                start = i + 1
            default:
                break
            }
            i += 1
        }
        let tail = String(chars[start..<chars.count]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { parts.append(tail) }
        return parts
    }

    private struct EdgeOperatorMatch {
        let nextIndex: Int
        let label: String?
        let style: LeafspanCanvasConnectorStyle
        let bidirectional: Bool
    }

    private static func parseEdgeChain(_ line: String) -> [ParsedChainEdge] {
        let chars = Array(line)
        var segments: [String] = []
        var operators: [(label: String?, style: LeafspanCanvasConnectorStyle, bidirectional: Bool)] = []

        var segmentStart = 0
        var squareDepth = 0
        var roundDepth = 0
        var curlyDepth = 0
        var quote: Character?
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if let q = quote {
                if ch == "\\" && i + 1 < chars.count {
                    i += 2
                    continue
                }
                if ch == q { quote = nil }
                i += 1
                continue
            }
            switch ch {
            case "\"", "'":
                quote = ch
                i += 1
            case "[":
                squareDepth += 1
                i += 1
            case "]":
                squareDepth = max(0, squareDepth - 1)
                i += 1
            case "(":
                roundDepth += 1
                i += 1
            case ")":
                roundDepth = max(0, roundDepth - 1)
                i += 1
            case "{":
                curlyDepth += 1
                i += 1
            case "}":
                curlyDepth = max(0, curlyDepth - 1)
                i += 1
            default:
                if squareDepth == 0 && roundDepth == 0 && curlyDepth == 0,
                   let match = matchEdgeOperator(in: chars, at: i) {
                    let lhs = String(chars[segmentStart..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !lhs.isEmpty else {
                        i += 1
                        continue
                    }
                    segments.append(lhs)
                    operators.append((match.label, match.style, match.bidirectional))
                    i = match.nextIndex
                    segmentStart = i
                } else {
                    i += 1
                }
            }
        }

        guard !operators.isEmpty else { return [] }
        let trailing = String(chars[segmentStart..<chars.count]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trailing.isEmpty else { return [] }
        segments.append(trailing)

        var edges: [ParsedChainEdge] = []
        edges.reserveCapacity(operators.count)
        for idx in operators.indices {
            edges.append(ParsedChainEdge(
                lhs: segments[idx],
                rhs: segments[idx + 1],
                label: operators[idx].label,
                style: operators[idx].style,
                bidirectional: operators[idx].bidirectional
            ))
        }
        return edges
    }

    private static func matchEdgeOperator(in chars: [Character], at start: Int) -> EdgeOperatorMatch? {
        guard start < chars.count else { return nil }
        let core: (end: Int, label: String?, style: LeafspanCanvasConnectorStyle, bidirectional: Bool)?
        switch chars[start] {
        case "<":
            core = matchAngleBidirectionalOperator(in: chars, at: start)
        case "o", "x":
            core = matchSymmetricMarkerOperator(in: chars, at: start)
        case "-":
            core = matchDashEdgeOperator(in: chars, at: start)
        case "=":
            core = matchEqualsEdgeOperator(in: chars, at: start)
        default:
            core = nil
        }

        guard let matched = core else { return nil }
        if matched.label != nil {
            return EdgeOperatorMatch(
                nextIndex: matched.end,
                label: matched.label,
                style: matched.style,
                bidirectional: matched.bidirectional
            )
        }
        let pipe = parsePipeEdgeLabel(in: chars, from: matched.end)
        return EdgeOperatorMatch(
            nextIndex: pipe.nextIndex,
            label: pipe.label,
            style: matched.style,
            bidirectional: matched.bidirectional
        )
    }

    private static func matchRepeating(_ ch: Character, minCount: Int, in chars: [Character], from idx: Int) -> Int? {
        var cursor = idx
        while cursor < chars.count && chars[cursor] == ch {
            cursor += 1
        }
        return (cursor - idx) >= minCount ? cursor : nil
    }

    private static func matchAngleBidirectionalOperator(
        in chars: [Character],
        at start: Int
    ) -> (end: Int, label: String?, style: LeafspanCanvasConnectorStyle, bidirectional: Bool)? {
        if let dashEnd = matchRepeating("-", minCount: 2, in: chars, from: start + 1), dashEnd < chars.count {
            if chars[dashEnd] == ">" {
                return (dashEnd + 1, nil, .curved, true)
            }
            if chars[dashEnd].isWhitespace,
               let inline = matchInlineLabelEdge(in: chars, afterOpen: dashEnd, closePrefix: "-", closeChar: "-", allowArrowEnd: true) {
                return (inline.nextIndex, inline.label, .curved, true)
            }
        }
        if start + 2 < chars.count, chars[start + 1] == "-", chars[start + 2] == ".",
           let dashEnd = matchRepeating("-", minCount: 1, in: chars, from: start + 3),
           dashEnd < chars.count, chars[dashEnd] == ">" {
            return (dashEnd + 1, nil, .dashed, true)
        }
        if let eqEnd = matchRepeating("=", minCount: 2, in: chars, from: start + 1),
           eqEnd < chars.count, chars[eqEnd] == ">" {
            return (eqEnd + 1, nil, .curved, true)
        }
        return nil
    }

    private static func matchSymmetricMarkerOperator(
        in chars: [Character],
        at start: Int
    ) -> (end: Int, label: String?, style: LeafspanCanvasConnectorStyle, bidirectional: Bool)? {
        let prevOK = start == 0 || chars[start - 1].isWhitespace || "]})".contains(chars[start - 1])
        guard prevOK,
              let dashEnd = matchRepeating("-", minCount: 2, in: chars, from: start + 1),
              dashEnd < chars.count, chars[dashEnd] == chars[start] else {
            return nil
        }
        return (dashEnd + 1, nil, .curved, true)
    }

    private static func matchDashEdgeOperator(
        in chars: [Character],
        at start: Int
    ) -> (end: Int, label: String?, style: LeafspanCanvasConnectorStyle, bidirectional: Bool)? {
        if start + 2 < chars.count, chars[start + 1] == ".", chars[start + 2] == "-" {
            var cursor = start + 3
            while cursor < chars.count && (chars[cursor] == "-" || chars[cursor] == ".") {
                cursor += 1
            }
            if cursor < chars.count && chars[cursor] == ">" {
                cursor += 1
            }
            return (cursor, nil, .dashed, false)
        }
        if start + 2 < chars.count, chars[start + 1] == ".", chars[start + 2].isWhitespace,
           let inline = matchInlineLabelEdge(in: chars, afterOpen: start + 2, closePrefix: ".", closeChar: "-", allowArrowEnd: true) {
            return (inline.nextIndex, inline.label, .dashed, false)
        }
        guard let dashEnd = matchRepeating("-", minCount: 2, in: chars, from: start) else { return nil }
        if dashEnd < chars.count, (chars[dashEnd] == ">" || chars[dashEnd] == "o" || chars[dashEnd] == "x") {
            return (dashEnd + 1, nil, .curved, false)
        }
        if (dashEnd - start) >= 3 {
            return (dashEnd, nil, .curved, false)
        }
        if dashEnd < chars.count, chars[dashEnd].isWhitespace,
           let inline = matchInlineLabelEdge(in: chars, afterOpen: dashEnd, closePrefix: "-", closeChar: "-", allowArrowEnd: true) {
            return (inline.nextIndex, inline.label, .curved, false)
        }
        return nil
    }

    private static func matchEqualsEdgeOperator(
        in chars: [Character],
        at start: Int
    ) -> (end: Int, label: String?, style: LeafspanCanvasConnectorStyle, bidirectional: Bool)? {
        guard let eqEnd = matchRepeating("=", minCount: 2, in: chars, from: start) else { return nil }
        if eqEnd < chars.count && chars[eqEnd] == ">" {
            return (eqEnd + 1, nil, .curved, false)
        }
        if (eqEnd - start) >= 3 {
            return (eqEnd, nil, .curved, false)
        }
        if eqEnd < chars.count, chars[eqEnd].isWhitespace,
           let inline = matchInlineLabelEdge(in: chars, afterOpen: eqEnd, closePrefix: "=", closeChar: "=", allowArrowEnd: true) {
            return (inline.nextIndex, inline.label, .curved, false)
        }
        return nil
    }

    private static func parsePipeEdgeLabel(in chars: [Character], from start: Int) -> (nextIndex: Int, label: String?) {
        var lookahead = start
        while lookahead < chars.count && chars[lookahead].isWhitespace {
            lookahead += 1
        }
        guard lookahead < chars.count && chars[lookahead] == "|" else {
            return (start, nil)
        }
        var closePipe = lookahead + 1
        while closePipe < chars.count && chars[closePipe] != "|" {
            closePipe += 1
        }
        guard closePipe < chars.count else {
            return (start, nil)
        }
        let raw = String(chars[(lookahead + 1)..<closePipe])
        let normalized = replaceBreakTags(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return (closePipe + 1, normalized.isEmpty ? nil : normalized)
    }

    private static func matchInlineLabelEdge(
        in chars: [Character],
        afterOpen idx: Int,
        closePrefix: Character,
        closeChar: Character,
        allowArrowEnd: Bool
    ) -> (nextIndex: Int, label: String?)? {
        var cursor = idx
        while cursor < chars.count && chars[cursor].isWhitespace {
            cursor += 1
        }
        let textStart = cursor
        while cursor + 2 < chars.count {
            if chars[cursor] == closePrefix && chars[cursor + 1] == closeChar {
                let before = cursor > textStart ? chars[cursor - 1] : " "
                if before.isWhitespace {
                    var closeEnd = cursor + 2
                    while closeEnd < chars.count && chars[closeEnd] == closeChar {
                        closeEnd += 1
                    }
                    if allowArrowEnd && closeEnd < chars.count && chars[closeEnd] == ">" {
                        closeEnd += 1
                    } else if closeEnd == cursor + 2 && closePrefix == "-" && closeChar == "-" {
                        cursor += 1
                        continue
                    }
                    let label = replaceBreakTags(String(chars[textStart..<cursor]))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !label.isEmpty else { return nil }
                    return (closeEnd, label)
                }
            }
            cursor += 1
        }
        return nil
    }

    private static func replaceBreakTags(_ raw: String) -> String {
        let rawNS = raw as NSString
        return brTagRegex?.stringByReplacingMatches(
            in: raw,
            range: NSRange(location: 0, length: rawNS.length),
            withTemplate: "\n"
        ) ?? raw
    }

    private static func parseNodeToken(_ rawToken: String) -> RawNode {
        var token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let nsToken = token as NSString
        if let classMatch = classShorthandRegex?.firstMatch(in: token, range: NSRange(location: 0, length: nsToken.length)) {
            token = nsToken.substring(to: classMatch.range.location).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let ns = token as NSString
        let full = NSRange(location: 0, length: ns.length)
        for item in nodeTokenPatterns {
            if let match = item.regex.firstMatch(in: token, range: full) {
                let id = ns.substring(with: match.range(at: 1))
                let rawCaptured = ns.substring(with: match.range(at: 2))
                let rawTitle = replaceBreakTags(rawCaptured)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                return RawNode(id: id, title: rawTitle.isEmpty ? id : rawTitle, shape: item.shape)
            }
        }
        let cleanID = token.components(separatedBy: CharacterSet.whitespaces).first ?? token
        return RawNode(id: cleanID, title: cleanID, shape: .rounded)
    }
}

/// Shared Markdown placement and deduplication helpers for Mermaid-to-`.leafnote` embeds.
public enum LeafspanMermaidEmbedHelper {
    private struct LineSlice {
        let end: String.Index
        let trimmed: String
    }

    /// Finds the closing fence line end for a fenced Mermaid block matching `mermaidSource`.
    public static func closingLineEnd(
        for mermaidSource: String,
        in markdown: String
    ) -> String.Index? {
        let targetLines = mermaidSource
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !targetLines.isEmpty else { return nil }

        let slices = lineSlices(in: markdown)
        for i in slices.indices {
            guard slices[i].trimmed == targetLines[0],
                  hasPrecedingFence(before: i, in: slices),
                  let closingIndex = matchClosingFence(targetLines: targetLines, from: i, in: slices) else {
                continue
            }
            return slices[closingIndex].end
        }
        return nil
    }

    /// Returns an already-linked `.leafnote` immediately following `mermaidSource` if present in `directory`.
    public static func existingEmbeddedLeafnote(
        afterMermaid mermaidSource: String,
        in markdown: String,
        directory: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        guard let closeEnd = closingLineEnd(for: mermaidSource, in: markdown) else { return nil }
        let trailing = markdown[closeEnd...]
            .split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(4)
        for rawLine in trailing {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            guard let filename = embeddedLeafnoteFilename(from: line) else { break }
            let candidate = directory.appendingPathComponent(filename, isDirectory: true)
            guard !LeafspanPathSecurity.isSymbolicLink(at: candidate, fileManager: fileManager) else {
                break
            }
            if fileManager.fileExists(atPath: candidate.path),
               case .failure = LeafspanPathSecurity.validateContainedURL(
                   candidate,
                   in: directory,
                   allowSymlinks: false,
                   fileManager: fileManager
               ) {
                break
            }
            if LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: candidate, fileManager: fileManager) {
                return candidate
            }
            break
        }
        return nil
    }

    /// Inserts `embed` right after the Mermaid block's closing fence (or appends if unmatched),
    /// returning `markdown` unchanged when `embed` is already present.
    public static func insertingEmbed(
        _ embed: String,
        afterMermaid mermaidSource: String,
        in markdown: String
    ) -> String {
        if markdown.contains(embed) { return markdown }
        if let lineEnd = closingLineEnd(for: mermaidSource, in: markdown) {
            var next = markdown
            next.insert(contentsOf: "\n\n\(embed)\n", at: lineEnd)
            return next
        }
        let separator = markdown.hasSuffix("\n") ? "\n" : "\n\n"
        return "\(markdown)\(separator)\(embed)\n"
    }

    private static func lineSlices(in markdown: String) -> [LineSlice] {
        var slices: [LineSlice] = []
        var idx = markdown.startIndex
        while idx < markdown.endIndex {
            let lineEnd = markdown[idx...].firstIndex(of: "\n") ?? markdown.endIndex
            let rawLine = markdown[idx..<lineEnd].replacingOccurrences(of: "\r", with: "")
            slices.append(LineSlice(end: lineEnd, trimmed: rawLine.trimmingCharacters(in: .whitespaces)))
            if lineEnd == markdown.endIndex { break }
            idx = markdown.index(after: lineEnd)
        }
        return slices
    }

    private static func hasPrecedingFence(before index: Int, in slices: [LineSlice]) -> Bool {
        var back = index - 1
        while back >= 0 && slices[back].trimmed.isEmpty {
            back -= 1
        }
        guard back >= 0 else { return false }
        let opener = slices[back].trimmed
        return opener.hasPrefix("```") || opener.hasPrefix("~~~")
    }

    private static func matchClosingFence(
        targetLines: [String],
        from startIndex: Int,
        in slices: [LineSlice]
    ) -> Int? {
        var cursor = startIndex
        for targetLine in targetLines {
            while cursor < slices.count && slices[cursor].trimmed.isEmpty {
                cursor += 1
            }
            guard cursor < slices.count, slices[cursor].trimmed == targetLine else {
                return nil
            }
            cursor += 1
        }
        while cursor < slices.count {
            let line = slices[cursor].trimmed
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                return cursor
            }
            cursor += 1
        }
        return nil
    }

    private static func embeddedLeafnoteFilename(from trimmedLine: String) -> String? {
        guard trimmedLine.hasPrefix("![["), let endIdx = trimmedLine.range(of: "]]") else {
            return nil
        }
        let inner = String(trimmedLine[trimmedLine.index(trimmedLine.startIndex, offsetBy: 3)..<endIdx.lowerBound])
        let targetPart = inner.split(separator: "|", maxSplits: 1).first.map(String.init) ?? inner
        let filePart = targetPart.split(separator: "#", maxSplits: 1).first.map(String.init) ?? targetPart
        let trimmedFile = filePart.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedFile.lowercased().hasSuffix(".leafnote"),
              !trimmedFile.contains("/"),
              !trimmedFile.contains("\\"),
              !trimmedFile.contains("\0"),
              trimmedFile != ".",
              trimmedFile != ".." else {
            return nil
        }
        return trimmedFile
    }
}
