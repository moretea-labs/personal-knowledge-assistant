import Foundation

/// Read-only outline projection; the Markdown file remains the source of truth.
struct MindMapNode: Equatable, Identifiable, Sendable {
    let id: Int
    let depth: Int
    let title: String
    let attachedBodyFingerprint: Int

    init(id: Int, depth: Int, title: String, attachedBodyFingerprint: Int = 0) {
        self.id = id
        self.depth = depth
        self.title = title
        self.attachedBodyFingerprint = attachedBodyFingerprint
    }
}

enum MindMapDropPlacement: Equatable {
    case before
    case child
    case after
}

enum MindMapSiblingMoveDirection: Equatable {
    case up
    case down
}

struct MindMapMoveOutcome: Equatable {
    let source: String
    let movedNodeID: Int
}

struct MindMapActionAvailability: Equatable {
    let canMoveUp: Bool
    let canMoveDown: Bool
    let canPromote: Bool
    let canDemote: Bool
    let canDeleteLeaf: Bool
}

enum MindMapOutline {
    /// Return every node that owns at least one descendant in the complete Markdown projection.
    /// A visible/collapsed layout may omit those descendants, so disclosure affordances must
    /// never derive this fact from the filtered canvas projection.
    static func parentIDs(in nodes: [MindMapNode]) -> Set<Int> {
        guard nodes.count > 1 else { return [] }
        var result = Set<Int>()
        for index in 0..<(nodes.count - 1) where nodes[index + 1].depth > nodes[index].depth {
            result.insert(nodes[index].id)
        }
        return result
    }

    /// Escape plain text before embedding it in Markdown structure.
    static func escapeInlineText(_ text: String) -> String {
        let flattened = text.components(separatedBy: .newlines)
            .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let entitySafe = flattened.replacingOccurrences(
            of: #"&(?=[A-Za-z#][A-Za-z0-9#xX]*;)"#,
            with: "&amp;", options: .regularExpression
        )
        let startsOrderedList = flattened.range(
            of: #"^\d{1,9}[.)]\s"#,
            options: .regularExpression
        ) != nil
        let markdownPunctuation: Set<Character> = [
            "\\", "`", "*", "_", "{", "}", "[", "]",
            "#", "+", "-", "!", "|", "~"
        ]
        var escaped = ""
        for character in entitySafe {
            switch character {
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            default:
                let orderedListMarker = startsOrderedList && (character == "." || character == ")")
                if markdownPunctuation.contains(character) || orderedListMarker {
                    escaped.append("\\")
                }
                escaped.append(character)
            }
        }
        return escaped
    }

    /// Encode a user-visible filename before embedding it in a Markdown link label.
    /// Ampersands are escaped first so entity-like filenames remain literal.
    static func escapeMarkdownLinkLabel(_ label: String) -> String {
        label
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "[", with: "&#91;")
            .replacingOccurrences(of: "]", with: "&#93;")
    }

    private static let markdownLinkDisplayEntities = [
        "&amp;": "&",
        "&lt;": "<",
        "&gt;": ">",
        "&#91;": "[",
        "&#93;": "]"
    ]

    /// Decode one layer only; a filename literally named "&amp;" must display "&amp;".
    static func displayMarkdownLinkLabel(_ label: String) -> String {
        var result = ""
        var cursor = label.startIndex
        while cursor < label.endIndex {
            if label[cursor] == "&",
               let end = label[cursor...].firstIndex(of: ";"),
               let decoded = markdownLinkDisplayEntities[String(label[cursor...end])] {
                result.append(contentsOf: decoded)
                cursor = label.index(after: end)
            } else {
                result.append(label[cursor])
                cursor = label.index(after: cursor)
            }
        }
        return result
    }

    private static let wikiLinkRegex = try! NSRegularExpression(pattern: #"\[\[([^\]\n]+)\]\]"#)
    private static let markdownLinkRegex = try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\(([^)\n]+)\)"#)

    private struct EditContext {
        let parsed: [MindMapNode]
        let position: Int
        let node: MindMapNode
        let lines: [String]
    }

    private static func editContext(in source: String, nodeID: Int) -> EditContext? {
        let parsed = nodes(in: source)
        guard let position = parsed.firstIndex(where: { $0.id == nodeID }) else { return nil }
        let lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID) else { return nil }
        return EditContext(parsed: parsed, position: position, node: parsed[position], lines: lines)
    }

    private struct MarkdownFence {
        let marker: Character
        let length: Int
        let baseIndent: Int
    }

    private static func openingFence(in line: String, baseIndent: Int = 0) -> MarkdownFence? {
        let indent = leadingIndentColumns(in: line)
        guard indent >= baseIndent, indent - baseIndent <= 3 else { return nil }
        let content = droppingIndentationColumns(from: line, count: baseIndent)
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        guard let marker = trimmed.first, marker == "`" || marker == "~" else { return nil }
        let length = trimmed.prefix(while: { $0 == marker }).count
        guard length >= 3 else { return nil }
        if marker == "`", trimmed.dropFirst(length).contains(marker) { return nil }
        return MarkdownFence(marker: marker, length: length, baseIndent: baseIndent)
    }

    private static func closesFence(_ line: String, matching fence: MarkdownFence) -> Bool {
        let indent = leadingIndentColumns(in: line)
        guard indent >= fence.baseIndent, indent - fence.baseIndent <= 3 else { return false }
        let content = droppingIndentationColumns(from: line, count: fence.baseIndent)
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        guard trimmed.first == fence.marker else { return false }
        let length = trimmed.prefix(while: { $0 == fence.marker }).count
        guard length >= fence.length else { return false }
        return trimmed.dropFirst(length).allSatisfy(\.isWhitespace)
    }

    /// One block-code classification shared by the outline, preview and editor.
    /// Reuse the same fence lengths and list-relative indentation rules as the
    /// Mind Map parser instead of maintaining a second Markdown code scanner.
    static func blockCodeLineFlags(
        in markdown: String,
        baseIndent: Int = 0,
        nodes suppliedNodes: [MindMapNode]? = nil
    ) -> [Bool] {
        guard !Task.isCancelled else { return [] }
        let lines = markdown.components(separatedBy: "\n")
        // Standalone callers use the lightweight structural pass. A shared
        // semantic snapshot supplies its already-parsed nodes and skips it.
        let parsedNodes = suppliedNodes
            ?? structuralNodes(in: lines, baseIndent: baseIndent)
        guard !Task.isCancelled else { return [] }
        var nodeCursor = 0
        var listIndentStack: [(contentIndent: Int, depth: Int)] = []
        var activeFence: MarkdownFence?
        var flags = Array(repeating: false, count: lines.count)

        for (lineIndex, line) in lines.enumerated() {
            if lineIndex.isMultiple(of: 128), Task.isCancelled { return [] }
            while nodeCursor < parsedNodes.count && parsedNodes[nodeCursor].id < lineIndex {
                advanceListContext(
                    for: parsedNodes[nodeCursor], in: lines, stack: &listIndentStack
                )
                nodeCursor += 1
            }

            let fenceBaseIndent = listContainerIndent(
                for: line, in: listIndentStack, baseIndent: baseIndent
            )
            let opening = openingFence(in: line, baseIndent: fenceBaseIndent)
            let closesActiveFence = activeFence.map { closesFence(line, matching: $0) } ?? false
            flags[lineIndex] = activeFence != nil
                || opening != nil
                || isIndentedCodeLine(line, containerIndent: fenceBaseIndent)
                || listItemStartsWithIndentedCode(line)

            if activeFence != nil {
                if closesActiveFence { activeFence = nil }
            } else if let opening {
                activeFence = opening
            }
        }
        return flags
    }

    private enum ListMarker: Equatable {
        case bullet(Character)
        case ordered(number: Int, delimiter: Character)

        var markdownPrefix: String {
            switch self {
            case .bullet(let marker):
                return "\(marker) "
            case .ordered(let number, let delimiter):
                return "\(number)\(delimiter) "
            }
        }

        var newItemPrefix: String {
            switch self {
            case .bullet:
                return markdownPrefix
            case .ordered(_, let delimiter):
                return "1\(delimiter) "
            }
        }

        func insertionPrefix(
            for source: ListMarker,
            placement: MindMapDropPlacement
        ) -> String? {
            switch (self, source) {
            case (.bullet, .bullet):
                return markdownPrefix
            case let (.ordered(number, delimiter), .ordered(_, _)):
                switch placement {
                case .before:
                    return "\(number)\(delimiter) "
                case .child:
                    return "1\(delimiter) "
                case .after:
                    guard number < 999_999_999 else { return nil }
                    return "\(number + 1)\(delimiter) "
                }
            default:
                return nil
            }
        }
    }

    private static func listMarker(in line: String) -> ListMarker? {
        let content = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let first = content.first else { return nil }
        let bulletSeparator = content.dropFirst().first
        if ["-", "*", "+"].contains(first),
           bulletSeparator == " " || bulletSeparator == "\t" {
            return .bullet(first)
        }

        let digits = content.prefix { $0 >= "0" && $0 <= "9" }
        let orderedSeparator = content.dropFirst(digits.count + 1).first
        guard (1...9).contains(digits.count),
              let number = Int(String(digits)),
              let delimiter = content.dropFirst(digits.count).first,
              delimiter == "." || delimiter == ")",
              orderedSeparator == " " || orderedSeparator == "\t"
        else { return nil }
        return .ordered(number: number, delimiter: delimiter)
    }

    /// CommonMark allows up to four visual columns of padding after a list
    /// marker before ordinary item text. More padding starts an indented code
    /// block as the item's first block, so the marker line is not a map node.
    private static func listItemStartsWithIndentedCode(_ line: String) -> Bool {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let content = line.dropFirst(leading.count)
        guard listMarker(in: String(content)) != nil else { return false }

        let markerWidth = content.prefix(while: { !$0.isWhitespace }).count
        let markerEnd = indentationColumns(in: String(leading)) + markerWidth
        let padding = content.dropFirst(markerWidth).prefix(while: { $0 == " " || $0 == "\t" })
        let itemContent = content.dropFirst(markerWidth + padding.count)
        guard itemContent.contains(where: { !$0.isNewline }) else { return false }
        let paddingEnd = indentationColumns(in: String(padding), startingAt: markerEnd)
        return paddingEnd - markerEnd > 4
    }

    private static func replacingListMarker(in line: String, with prefix: String) -> String? {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let content = line.dropFirst(leading.count)
        guard let marker = listMarker(in: String(content)) else { return nil }
        return String(leading) + prefix + content.dropFirst(marker.markdownPrefix.count)
    }

    private static func isListLine(_ line: String) -> Bool {
        listMarker(in: line) != nil
    }

    private static func advanceListContext(
        for node: MindMapNode,
        in lines: [String],
        stack: inout [(contentIndent: Int, depth: Int)]
    ) {
        guard lines.indices.contains(node.id) else { return }
        let line = lines[node.id]
        if atxHeading(in: line) != nil {
            stack.removeAll(keepingCapacity: true)
            return
        }
        guard isListLine(line) else { return }

        let indent = leadingIndentColumns(in: line)
        while let parent = stack.last, indent < parent.contentIndent {
            stack.removeLast()
        }
        let contentIndent = listContinuationIndent(in: line) ?? (indent + 2)
        stack.append((contentIndent: contentIndent, depth: node.depth))
    }

    private static func listContainerIndent(
        for line: String,
        in stack: [(contentIndent: Int, depth: Int)],
        baseIndent: Int
    ) -> Int {
        let indent = leadingIndentColumns(in: line)
        return stack.last(where: { indent >= $0.contentIndent })?.contentIndent ?? baseIndent
    }

    private static func isIndentedCodeLine(
        _ line: String,
        containerIndent: Int
    ) -> Bool {
        leadingIndentColumns(in: line) >= containerIndent + 4
    }

    /// List bodies move with their node only when every nonempty line is
    /// indented inside that item. This preserves citations, quotes and code.
    private static func hasSafelyIndentedListContent(
        _ lines: [String], from start: Int, to end: Int, baseIndent: Int
    ) -> Bool {
        guard start >= 0, start <= end, end <= lines.count else { return false }
        let continuationIndent = start > 0
            ? (listContinuationIndent(in: lines[start - 1]) ?? (baseIndent + 2))
            : baseIndent + 2
        for line in lines[start..<end] {
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let indent = leadingIndentColumns(in: line)
            guard indent >= continuationIndent else { return false }
        }
        return true
    }

    private static func shiftSubtreeEndLine(_ context: EditContext) -> Int {
        guard context.position + 1 < context.parsed.count else { return context.lines.count }
        for candidate in context.parsed[(context.position + 1)...] where candidate.depth <= context.node.depth {
            return candidate.id
        }
        return context.lines.count
    }

    private static func canShiftNodeSubtree(_ context: EditContext, deeper: Bool) -> Bool {
        let nodeID = context.node.id
        let endLine = shiftSubtreeEndLine(context)

        if isListLine(context.lines[nodeID]) {
            let indent = leadingIndentColumns(in: context.lines[nodeID])
            guard hasSafelyIndentedListContent(
                context.lines, from: nodeID + 1, to: endLine, baseIndent: indent
            ) else { return false }

            if deeper {
                guard context.position > 0,
                      let previousStructural = context.parsed[..<context.position].reversed()
                        .first(where: { $0.depth <= context.node.depth }) else { return false }
                return previousStructural.depth == context.node.depth
                    && isListLine(context.lines[previousStructural.id])
            }
            guard indent >= 2,
                  let parent = context.parsed[..<context.position].reversed()
                    .first(where: { $0.depth < context.node.depth }) else { return false }
            return isListLine(context.lines[parent.id])
        }

        guard let level = headingLevel(in: context.lines[nodeID]) else { return false }
        let delta = deeper ? 1 : -1
        for candidate in context.parsed where candidate.id >= nodeID && candidate.id < endLine {
            guard let candidateLevel = headingLevel(in: context.lines[candidate.id]) else { continue }
            guard (1...6).contains(candidateLevel + delta) else { return false }
        }

        if deeper {
            guard context.position > 0,
                  let previousStructural = context.parsed[..<context.position].reversed()
                    .first(where: { $0.depth <= context.node.depth }),
                  previousStructural.depth == context.node.depth,
                  headingLevel(in: context.lines[previousStructural.id]) != nil else { return false }
            return true
        }
        return level > 1
    }

    private static func canDeleteLeaf(_ context: EditContext) -> Bool {
        if context.position + 1 < context.parsed.count,
           context.parsed[context.position + 1].depth > context.node.depth {
            return false
        }
        let nodeID = context.node.id
        // A heading is a structural map node too. Keep another node when deleting
        // a heading so a heading-only map cannot become an empty canvas.
        guard isListLine(context.lines[nodeID]) || context.parsed.count > 1 else { return false }
        let nextNode = context.position + 1 < context.parsed.count
            ? context.parsed[context.position + 1].id
            : context.lines.count
        return !context.lines[(nodeID + 1)..<nextNode]
            .contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }

    static func actionAvailability(in source: String, nodeID: Int) -> MindMapActionAvailability {
        guard let context = editContext(in: source, nodeID: nodeID) else {
            return .init(
                canMoveUp: false, canMoveDown: false,
                canPromote: false, canDemote: false, canDeleteLeaf: false
            )
        }
        return .init(
            canMoveUp: moveNodeToAdjacentSibling(in: source, context: context, direction: .up) != nil,
            canMoveDown: moveNodeToAdjacentSibling(in: source, context: context, direction: .down) != nil,
            canPromote: canShiftNodeSubtree(context, deeper: false),
            canDemote: canShiftNodeSubtree(context, deeper: true),
            canDeleteLeaf: canDeleteLeaf(context)
        )
    }

    private static func adjacentSiblingID(
        in context: EditContext, direction: MindMapSiblingMoveDirection
    ) -> Int? {
        var parentIDs: [Int: Int] = [:]
        var ancestors: [MindMapNode] = []
        for node in context.parsed {
            while let last = ancestors.last, last.depth >= node.depth {
                ancestors.removeLast()
            }
            if let parent = ancestors.last { parentIDs[node.id] = parent.id }
            ancestors.append(node)
        }

        let currentIsList = isListLine(context.lines[context.node.id])
        let siblings = context.parsed.filter {
            parentIDs[$0.id] == parentIDs[context.node.id]
                && isListLine(context.lines[$0.id]) == currentIsList
        }
        guard let index = siblings.firstIndex(where: { $0.id == context.node.id }) else {
            return nil
        }
        let adjacentIndex = direction == .up ? index - 1 : index + 1
        guard siblings.indices.contains(adjacentIndex) else { return nil }
        return siblings[adjacentIndex].id
    }
    /// Fingerprint the Markdown body owned by one structural line. Strip only
    /// common continuation indentation so a safe subtree reparent keeps the
    /// same derived identity; preserve internal spacing, blank lines and syntax.
    private static func attachedBodyFingerprint(
        in lines: [String], from start: Int, to end: Int
    ) -> Int? {
        var lower = min(max(0, start), lines.count)
        var upper = min(max(lower, end), lines.count)
        func isBlank(_ line: String) -> Bool {
            line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        while lower < upper && isBlank(lines[lower]) { lower += 1 }
        while upper > lower && isBlank(lines[upper - 1]) { upper -= 1 }

        var commonIndent: Int?
        for index in lower..<upper {
            if index.isMultiple(of: 128), Task.isCancelled { return nil }
            let line = lines[index]
            guard !isBlank(line) else { continue }
            let indent = leadingIndentColumns(in: line)
            commonIndent = min(commonIndent ?? indent, indent)
        }

        var hasher = Hasher()
        hasher.combine(upper - lower)
        for index in lower..<upper {
            if (index - lower).isMultiple(of: 128), Task.isCancelled { return nil }
            let line = lines[index]
            let normalized = isBlank(line)
                ? ""
                : droppingIndentationColumns(from: line, count: commonIndent ?? 0)
            hasher.combine(normalized)
        }
        return hasher.finalize()
    }

    private static func structuralNodes(
        in lines: [String],
        baseIndent: Int = 0
    ) -> [MindMapNode] {
        guard !Task.isCancelled else { return [] }
        var result: [MindMapNode] = []
        var headingDepth = 0
        var listIndentStack: [(contentIndent: Int, depth: Int)] = []
        var blankLineSinceListItem = false
        var activeFence: MarkdownFence?

        for (index, line) in lines.enumerated() {
            if index.isMultiple(of: 128), Task.isCancelled { return [] }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if let fence = activeFence {
                if closesFence(line, matching: fence) { activeFence = nil }
                continue
            }
            if trimmed.isEmpty {
                if !listIndentStack.isEmpty { blankLineSinceListItem = true }
                continue
            }
            if blankLineSinceListItem, listMarker(in: trimmed) == nil {
                // After a blank line, a block indented before the current
                // item's content column is outside that item. Pop only the
                // list levels it cannot continue, preserving parent content.
                let blockIndent = leadingIndentColumns(in: line)
                while let parent = listIndentStack.last, blockIndent < parent.contentIndent {
                    listIndentStack.removeLast()
                }
            }
            blankLineSinceListItem = false

            let indent = leadingIndentColumns(in: line)
            let fenceBaseIndent = listContainerIndent(
                for: line, in: listIndentStack, baseIndent: baseIndent
            )
            if let opening = openingFence(in: line, baseIndent: fenceBaseIndent) {
                while let parent = listIndentStack.last, indent < parent.contentIndent {
                    listIndentStack.removeLast()
                }
                activeFence = opening
                continue
            }
            if isIndentedCodeLine(line, containerIndent: fenceBaseIndent) {
                continue
            }
            if let heading = atxHeading(in: line) {
                headingDepth = heading.level
                listIndentStack.removeAll(keepingCapacity: true)
                if !heading.title.isEmpty {
                    result.append(.init(id: index, depth: heading.level - 1, title: heading.title))
                }
                continue
            }
            if let marker = listMarker(in: trimmed) {
                // A marker followed by five or more visual columns starts an
                // indented code block, not a user-visible list-item title.
                guard !listItemStartsWithIndentedCode(line) else { continue }
                let title = String(trimmed.dropFirst(marker.markdownPrefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    // A nested list must begin at the preceding item's content
                    // column, not merely one column after its marker. This also
                    // handles wide ordered markers and extra marker padding.
                    while let parent = listIndentStack.last, indent < parent.contentIndent {
                        listIndentStack.removeLast()
                    }
                    let depth = listIndentStack.last.map { $0.depth + 1 } ?? headingDepth
                    result.append(.init(id: index, depth: depth, title: title))
                    let contentIndent = listContinuationIndent(in: line) ?? (indent + 2)
                    listIndentStack.append((contentIndent: contentIndent, depth: depth))
                }
            }
        }
        return result
    }

    static func nodes(in markdown: String, baseIndent: Int = 0) -> [MindMapNode] {
        guard !Task.isCancelled else { return [] }
        let lines = markdown.components(separatedBy: "\n")
        let result = structuralNodes(in: lines, baseIndent: baseIndent)

        // The node's own attached Markdown body is part of its transient
        // identity. Descendant bodies are included recursively by lineIndexMap.
        var projected: [MindMapNode] = []
        projected.reserveCapacity(result.count)
        for (position, node) in result.enumerated() {
            if position.isMultiple(of: 64), Task.isCancelled { return [] }
            let bodyEnd = position + 1 < result.count ? result[position + 1].id : lines.count
            guard let bodyFingerprint = attachedBodyFingerprint(
                in: lines, from: node.id + 1, to: bodyEnd
            ) else { return [] }
            projected.append(.init(
                id: node.id, depth: node.depth, title: node.title,
                attachedBodyFingerprint: bodyFingerprint
            ))
        }
        return projected
    }

    /// Node IDs are canonical Markdown line indexes. Convert them to native UTF-16
    /// ranges only at the editor boundary so Mind Map never owns a second position model.
    static func sourceLineRange(in markdown: String, nodeID: Int) -> NSRange? {
        guard nodes(in: markdown).contains(where: { $0.id == nodeID }) else { return nil }
        return MarkdownOutline.lineRange(in: markdown, lineIndex: nodeID)
    }

    /// UTF-16 offsets for each Markdown line start, shared by caret-to-node mapping.
    /// Build once with the background outline projection; selection changes then use binary search.
    static func lineStartOffsets(in markdown: String) -> [Int] {
        var offsets = [0]
        for (index, unit) in markdown.utf16.enumerated() where unit == 10 {
            offsets.append(index + 1)
        }
        return offsets
    }

    /// Resolve a projected node's canonical Markdown line to a zero-length editor caret.
    /// Node IDs are line indexes, so this reuses the same cached UTF-16 offsets as caret lookup.
    static func caretRange(atNodeID nodeID: Int, lineStartOffsets: [Int]) -> NSRange? {
        guard lineStartOffsets.indices.contains(nodeID) else { return nil }
        return NSRange(location: lineStartOffsets[nodeID], length: 0)
    }

    /// Resolve an editor caret/selection position to the nearest preceding outline node.
    /// Prose below a heading/list item therefore stays associated with its structural parent.
    static func nodeID(
        atUTF16Offset offset: Int,
        lineStartOffsets: [Int],
        nodes: [MindMapNode]
    ) -> Int? {
        guard !lineStartOffsets.isEmpty, !nodes.isEmpty else { return nil }
        let safeOffset = max(0, offset)

        var lineLower = 0
        var lineUpper = lineStartOffsets.count
        while lineLower < lineUpper {
            let middle = lineLower + (lineUpper - lineLower) / 2
            if lineStartOffsets[middle] <= safeOffset {
                lineLower = middle + 1
            } else {
                lineUpper = middle
            }
        }
        let lineIndex = max(0, lineLower - 1)

        var nodeLower = 0
        var nodeUpper = nodes.count
        while nodeLower < nodeUpper {
            let middle = nodeLower + (nodeUpper - nodeLower) / 2
            if nodes[middle].id <= lineIndex {
                nodeLower = middle + 1
            } else {
                nodeUpper = middle
            }
        }
        return nodeLower > 0 ? nodes[nodeLower - 1].id : nil
    }

    static func nodeID(atUTF16Offset offset: Int, in markdown: String) -> Int? {
        nodeID(
            atUTF16Offset: offset,
            lineStartOffsets: lineStartOffsets(in: markdown),
            nodes: nodes(in: markdown)
        )
    }

    /// PDF citations must remain active Markdown links, never code literals.
    /// Match the outline parser's fenced-block rules and the link parser's
    /// escaped-backtick handling at the editor's UTF-16 insertion boundary.
    static func isInsideCode(in markdown: String, at offset: Int) -> Bool {
        let source = markdown as NSString
        let safeOffset = min(max(0, offset), source.length)
        let lines = markdown.components(separatedBy: "\n")
        let parsedNodes = nodes(in: markdown)
        var nodeCursor = 0
        var listIndentStack: [(contentIndent: Int, depth: Int)] = []
        var lineStart = 0
        var activeFence: MarkdownFence?

        for (lineIndex, line) in lines.enumerated() {
            while nodeCursor < parsedNodes.count && parsedNodes[nodeCursor].id < lineIndex {
                advanceListContext(
                    for: parsedNodes[nodeCursor], in: lines, stack: &listIndentStack
                )
                nodeCursor += 1
            }
            let fenceBaseIndent = listContainerIndent(
                for: line, in: listIndentStack, baseIndent: 0
            )
            let opening = openingFence(in: line, baseIndent: fenceBaseIndent)
            let closesActiveFence = activeFence.map { closesFence(line, matching: $0) } ?? false
            let indentedCode = isIndentedCodeLine(line, containerIndent: fenceBaseIndent)
                || listItemStartsWithIndentedCode(line)
            let lineLength = (line as NSString).length
            let lineEnd = lineStart + lineLength
            let containsOffset = safeOffset >= lineStart && safeOffset <= lineEnd

            if containsOffset {
                if opening != nil || activeFence != nil || indentedCode { return true }
                let lineOffset = safeOffset - lineStart
                return inlineCodeRanges(in: line).contains {
                    lineOffset >= $0.location && lineOffset < NSMaxRange($0)
                }
            }

            if activeFence != nil {
                if closesActiveFence { activeFence = nil }
            } else if let opening {
                activeFence = opening
            }
            lineStart = lineEnd + 1
        }
        return false
    }
}

extension MindMapOutline {
    /// Create a usable map from an empty Markdown file without a secondary map store.
    static func createMap(title: String = "New Mind Map") -> String {
        "# \(title)\n"
    }

    private static func subtreeEndLine(
        at position: Int, nodes parsed: [MindMapNode], lineCount: Int
    ) -> Int {
        let node = parsed[position]
        return parsed.dropFirst(position + 1)
            .first(where: { $0.depth <= node.depth })?.id ?? lineCount
    }

    private static func firstDescendantLine(
        at position: Int, nodes parsed: [MindMapNode], fallback: Int
    ) -> Int {
        let node = parsed[position]
        return parsed.dropFirst(position + 1)
            .first(where: { $0.depth > node.depth })?.id ?? fallback
    }

    /// Convert leading Markdown whitespace to visual columns. Tabs advance to
    /// the next four-column stop, matching CommonMark's indentation model.
    private static func indentationColumns(in whitespace: String, startingAt initial: Int = 0) -> Int {
        var column = initial
        for character in whitespace {
            column += character == "\t" ? 4 - column % 4 : 1
        }
        return column
    }

    /// Remove a visual indentation prefix without splitting a tab into a
    /// different column. Any tab columns beyond the removed prefix become spaces.
    private static func droppingIndentationColumns(from line: String, count: Int) -> String {
        guard count > 0 else { return line }
        var remaining = count
        var column = 0
        var cursor = line.startIndex
        var residualSpaces = 0

        while cursor < line.endIndex, remaining > 0 {
            let character = line[cursor]
            guard character == " " || character == "\t" else { break }
            let width = character == "\t" ? 4 - column % 4 : 1
            column += width
            cursor = line.index(after: cursor)
            if width > remaining {
                residualSpaces = width - remaining
                remaining = 0
            } else {
                remaining -= width
            }
        }

        return String(repeating: " ", count: residualSpaces) + line[cursor...]
    }

    private static func leadingIndentColumns(in line: String) -> Int {
        indentationColumns(in: String(line.prefix(while: { $0 == " " || $0 == "\t" })))
    }

    /// Rebase one Markdown line by display columns and normalize its indentation
    /// to spaces so ordered marker widths and tab stops remain CommonMark-safe.
    private static func shiftingIndentation(in line: String, by delta: Int) -> String? {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let currentIndent = indentationColumns(in: String(leading))
        let nextIndent = currentIndent + delta
        guard nextIndent >= 0 else { return nil }
        return String(repeating: " ", count: nextIndent) + line.dropFirst(leading.count)
    }

    /// Markdown list continuation starts after the full marker and its original
    /// padding, including tabs (e.g. `10.\titem`).
    private static func listContinuationIndent(in line: String) -> Int? {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let baseIndent = indentationColumns(in: String(leading))
        guard listMarker(in: line) != nil else { return nil }
        let content = line.dropFirst(leading.count)
        // Preserve the original marker width: 001. and 1. are different.
        let markerWidth = content.prefix(while: { !$0.isWhitespace }).count
        let markerEnd = baseIndent + markerWidth
        let padding = content.dropFirst(markerWidth).prefix(while: { $0 == " " || $0 == "\t" })
        return max(markerEnd + 1, indentationColumns(in: String(padding), startingAt: markerEnd))
    }

    static func listContinuationIndent(in source: String, nodeID: Int) -> Int? {
        let lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID) else { return nil }
        return listContinuationIndent(in: lines[nodeID])
    }

    static func isListNode(in source: String, nodeID: Int) -> Bool {
        let lines = source.components(separatedBy: "\n")
        return lines.indices.contains(nodeID) && isListLine(lines[nodeID])
    }

    /// Return/Enter creates a sibling after the whole selected subtree.
    /// Headings keep their level; list items keep their indentation.
    static func addSibling(in source: String, nodeID: Int, title: String = "New idea") -> String? {
        addSiblingWithOutcome(in: source, nodeID: nodeID, title: title)?.source
    }

    static func addSiblingWithOutcome(
        in source: String, nodeID: Int, title: String = "New idea"
    ) -> (source: String, nodeID: Int)? {
        let parsed = nodes(in: source)
        guard let position = parsed.firstIndex(where: { $0.id == nodeID }) else { return nil }
        var lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID) else { return nil }
        let line = lines[nodeID]
        let contentLineCount = lines.count - (source.hasSuffix("\n") ? 1 : 0)
        let insertion = subtreeEndLine(at: position, nodes: parsed, lineCount: contentLineCount)

        if let marker = listMarker(in: line) {
            let indent = leadingIndentColumns(in: line)
            lines.insert(
                String(repeating: " ", count: indent) + marker.newItemPrefix + title,
                at: insertion
            )
        } else {
            guard let level = headingLevel(in: line) else { return nil }
            let leading = String(line.prefix(while: \.isWhitespace))
            lines.insert(
                leading + String(repeating: "#", count: level) + " " + title,
                at: insertion
            )
        }
        return (lines.joined(separator: "\n"), insertion)
    }

    static func rename(in source: String, nodeID: Int, to name: String) -> String? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !title.contains("\n"), !title.contains("\r") else { return nil }
        var lines = source.components(separatedBy: "\n")
        guard nodes(in: source).contains(where: { $0.id == nodeID }), lines.indices.contains(nodeID) else { return nil }
        let line = lines[nodeID]
        let leadingWhitespace = line.prefix(while: { $0 == " " || $0 == "\t" })
        let leadingIndent = indentationColumns(in: String(leadingWhitespace))
        let trimmed = String(line.dropFirst(leadingWhitespace.count))
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        let prefix: String
        if hashes > 0 {
            prefix = String(repeating: "#", count: hashes) + " "
        } else if let marker = listMarker(in: trimmed) {
            prefix = marker.markdownPrefix
        } else {
            return nil
        }
        lines[nodeID] = String(repeating: " ", count: leadingIndent) + prefix + title
        return lines.joined(separator: "\n")
    }

    /// Delete a leaf only: never silently discard child nodes or prose attached to a heading.
    static func deleteLeaf(in source: String, nodeID: Int) -> String? {
        guard let context = editContext(in: source, nodeID: nodeID),
              canDeleteLeaf(context) else { return nil }
        var lines = context.lines
        lines.remove(at: nodeID)
        return lines.joined(separator: "\n")
    }

    /// Map transient collapsed-node IDs from one parsed Markdown projection
    /// to the next. The Markdown text remains the only identity authority.
    /// Node titles survive indentation changes, so reparented subtrees keep
    /// their collapsed state; same-position title edits retain the current node.
    static func lineIndexMap(
        from oldNodes: [MindMapNode],
        to newNodes: [MindMapNode]
    ) -> [Int: Int] {
        guard !oldNodes.isEmpty, !newNodes.isEmpty else { return [:] }

        if oldNodes.count == newNodes.count,
           oldNodes.enumerated().allSatisfy({ index, node in
               node.title == newNodes[index].title
                   && node.depth == newNodes[index].depth
                   && node.attachedBodyFingerprint == newNodes[index].attachedBodyFingerprint
           }) {
            return Dictionary(uniqueKeysWithValues: zip(oldNodes, newNodes).map {
                ($0.id, $1.id)
            })
        }

        let changes = newNodes.map(\.title)
            .difference(from: oldNodes.map(\.title))
            .inferringMoves()
        var removedOffsets: Set<Int> = []
        var insertedOffsets: Set<Int> = []
        var movedOffsets: [Int: Int] = [:]

        for change in changes {
            switch change {
            case let .remove(offset, _, associatedWith):
                removedOffsets.insert(offset)
                if let associatedWith { movedOffsets[offset] = associatedWith }
            case let .insert(offset, _, associatedWith):
                insertedOffsets.insert(offset)
                if let associatedWith { movedOffsets[associatedWith] = offset }
            }
        }

        let removed = removedOffsets.sorted()
        let inserted = insertedOffsets.sorted()
        var removedCursor = 0
        var insertedCursor = 0
        var result: [Int: Int] = [:]
        result.reserveCapacity(oldNodes.count)

        for (oldPosition, node) in oldNodes.enumerated() {
            // The sorted cursors only advance. Compute the same remove-before /
            // insert-at-or-before shift in one pass instead of rescanning every
            // change for every node when a large subtree is reordered.
            while removedCursor < removed.count, removed[removedCursor] < oldPosition {
                removedCursor += 1
            }
            let afterRemovals = oldPosition - removedCursor
            while insertedCursor < inserted.count,
                  inserted[insertedCursor] <= afterRemovals + insertedCursor {
                insertedCursor += 1
            }
            let shiftedPosition = afterRemovals + insertedCursor

            let newPosition: Int
            if let moved = movedOffsets[oldPosition] {
                newPosition = moved
            } else if removedOffsets.contains(oldPosition) {
                // A same-position replacement is a rename/edit, not a deletion.
                guard insertedOffsets.contains(oldPosition) else { continue }
                newPosition = oldPosition
            } else {
                newPosition = shiftedPosition
            }

            guard newNodes.indices.contains(newPosition) else { continue }
            result[node.id] = newNodes[newPosition].id
        }

        let oldTitleCounts = Dictionary(grouping: oldNodes, by: \.title).mapValues(\.count)
        let newTitleCounts = Dictionary(grouping: newNodes, by: \.title).mapValues(\.count)
        let ambiguousTitles = Set(oldTitleCounts.compactMap { $0.value > 1 ? $0.key : nil })
            .union(newTitleCounts.compactMap { $0.value > 1 ? $0.key : nil })
        guard !ambiguousTitles.isEmpty else { return result }

        struct ParentTitleKey: Hashable {
            let parentID: Int?
            let title: String
        }
        struct TitleFingerprintKey: Hashable {
            let title: String
            let fingerprint: Int
        }
        func parentIDs(for nodes: [MindMapNode]) -> [Int: Int] {
            var parents: [Int: Int] = [:]
            var ancestors: [MindMapNode] = []
            for node in nodes {
                while let last = ancestors.last, last.depth >= node.depth { ancestors.removeLast() }
                if let parent = ancestors.last { parents[node.id] = parent.id }
                ancestors.append(node)
            }
            return parents
        }
        func siblingGroups(_ nodes: [MindMapNode], parents: [Int: Int]) -> [ParentTitleKey: [MindMapNode]] {
            Dictionary(grouping: nodes) { ParentTitleKey(parentID: parents[$0.id], title: $0.title) }
        }

        let oldParents = parentIDs(for: oldNodes)
        let newParents = parentIDs(for: newNodes)
        let ambiguousOldIDs = Set(oldNodes.filter { ambiguousTitles.contains($0.title) }.map(\.id))
        let ambiguousNewIDs = Set(newNodes.filter { ambiguousTitles.contains($0.title) }.map(\.id))
        let invalidatedMappings = result.compactMap { oldID, newID in
            ambiguousOldIDs.contains(oldID) || ambiguousNewIDs.contains(newID) ? oldID : nil
        }
        for oldID in invalidatedMappings { result.removeValue(forKey: oldID) }

        func subtreeFingerprints(for nodes: [MindMapNode]) -> [Int: Int] {
            var childrenByID: [Int: [Int]] = [:]
            var ancestors: [MindMapNode] = []
            for node in nodes {
                while let last = ancestors.last, last.depth >= node.depth { ancestors.removeLast() }
                if let parent = ancestors.last {
                    childrenByID[parent.id, default: []].append(node.id)
                }
                ancestors.append(node)
            }

            var fingerprints: [Int: Int] = [:]
            fingerprints.reserveCapacity(nodes.count)
            for node in nodes.reversed() {
                // A transient, order-independent subtree fingerprint distinguishes
                // same-title siblings without persisting a second node identity.
                let children = (childrenByID[node.id] ?? [])
                    .compactMap { fingerprints[$0] }
                    .sorted()
                var hasher = Hasher()
                hasher.combine(node.title)
                hasher.combine(node.attachedBodyFingerprint)
                hasher.combine(children.count)
                for child in children { hasher.combine(child) }
                fingerprints[node.id] = hasher.finalize()
            }
            return fingerprints
        }

        // Duplicate titles are identities only within a parent already mapped from Markdown.
        let oldGroups = siblingGroups(oldNodes, parents: oldParents)
        let newGroups = siblingGroups(newNodes, parents: newParents)
        let oldFingerprints = subtreeFingerprints(for: oldNodes)
        let newFingerprints = subtreeFingerprints(for: newNodes)
        var mappedNewIDs = Set(result.values)
        for oldNode in oldNodes where ambiguousTitles.contains(oldNode.title) && result[oldNode.id] == nil {
            let oldParentID = oldParents[oldNode.id]
            let newParentID = oldParentID.flatMap { result[$0] }
            if oldParentID != nil && newParentID == nil { continue }
            let key = ParentTitleKey(parentID: oldParentID, title: oldNode.title)
            let oldSiblings = oldGroups[key] ?? []
            let newSiblings = newGroups[ParentTitleKey(parentID: newParentID, title: oldNode.title)] ?? []
            guard oldSiblings.count == newSiblings.count,
                  let occurrence = oldSiblings.firstIndex(where: { $0.id == oldNode.id }),
                  newSiblings.indices.contains(occurrence) else { continue }

            let fingerprint = oldFingerprints[oldNode.id]
            let oldMatches = oldSiblings.filter { oldFingerprints[$0.id] == fingerprint }
            let newMatches = newSiblings.filter { newFingerprints[$0.id] == fingerprint }
            let newID = oldMatches.count == 1 && newMatches.count == 1
                ? newMatches[0].id
                : newSiblings[occurrence].id
            guard !mappedNewIDs.contains(newID) else { continue }
            result[oldNode.id] = newID
            mappedNewIDs.insert(newID)
        }

        // A node can be moved independently of its former parent. If its
        // complete Markdown-derived subtree is unique for that title across
        // both projections, retain its transient identity across the reparent.
        // Identical duplicate subtrees remain deliberately unresolved.
        let oldFingerprintGroups = Dictionary(grouping: oldNodes) {
            TitleFingerprintKey(title: $0.title, fingerprint: oldFingerprints[$0.id] ?? 0)
        }
        let newFingerprintGroups = Dictionary(grouping: newNodes) {
            TitleFingerprintKey(title: $0.title, fingerprint: newFingerprints[$0.id] ?? 0)
        }
        for oldNode in oldNodes where ambiguousTitles.contains(oldNode.title) && result[oldNode.id] == nil {
            guard let fingerprint = oldFingerprints[oldNode.id] else { continue }
            let key = TitleFingerprintKey(title: oldNode.title, fingerprint: fingerprint)
            let oldMatches = oldFingerprintGroups[key] ?? []
            let newMatches = newFingerprintGroups[key] ?? []
            guard oldMatches.count == 1, newMatches.count == 1,
                  let newNode = newMatches.first,
                  !mappedNewIDs.contains(newNode.id) else { continue }
            result[oldNode.id] = newNode.id
            mappedNewIDs.insert(newNode.id)
        }

        // A unique moved parent may have become resolvable only in the pass
        // above. Revisit its descendants within their now-mapped parent group.
        for oldNode in oldNodes where ambiguousTitles.contains(oldNode.title) && result[oldNode.id] == nil {
            let oldParentID = oldParents[oldNode.id]
            let newParentID = oldParentID.flatMap { result[$0] }
            if oldParentID != nil && newParentID == nil { continue }
            let key = ParentTitleKey(parentID: oldParentID, title: oldNode.title)
            let oldSiblings = oldGroups[key] ?? []
            let newSiblings = newGroups[ParentTitleKey(parentID: newParentID, title: oldNode.title)] ?? []
            guard oldSiblings.count == newSiblings.count,
                  let occurrence = oldSiblings.firstIndex(where: { $0.id == oldNode.id }),
                  newSiblings.indices.contains(occurrence) else { continue }
            let fingerprint = oldFingerprints[oldNode.id]
            let oldMatches = oldSiblings.filter { oldFingerprints[$0.id] == fingerprint }
            let newMatches = newSiblings.filter { newFingerprints[$0.id] == fingerprint }
            let newID = oldMatches.count == 1 && newMatches.count == 1
                ? newMatches[0].id : newSiblings[occurrence].id
            guard !mappedNewIDs.contains(newID) else { continue }
            result[oldNode.id] = newID
            mappedNewIDs.insert(newID)
        }
        return result
    }

    /// One branch-deletion entry point for the Markdown-backed map.
    /// Heading deletion is an explicit destructive section operation; list deletion
    /// retains its stricter list-only safety rule.
    static func deleteNodeSubtree(in source: String, nodeID: Int) -> String? {
        guard let context = editContext(in: source, nodeID: nodeID),
              context.lines.indices.contains(nodeID) else { return nil }
        if isListLine(context.lines[nodeID]) {
            return deleteListSubtree(in: source, nodeID: nodeID)
        }
        guard headingLevel(in: context.lines[nodeID]) != nil else { return nil }

        let contentLineCount = context.lines.count - (source.hasSuffix("\n") ? 1 : 0)
        let endLine = subtreeEndLine(
            at: context.position, nodes: context.parsed, lineCount: contentLineCount
        )
        let nextNode = context.position + 1 < context.parsed.count
            ? context.parsed[context.position + 1] : nil
        let hasDescendants = nextNode.map { $0.depth > context.node.depth } ?? false
        let attachedContentEnd = nextNode?.id ?? contentLineCount
        let hasAttachedContent = context.lines[(nodeID + 1)..<attachedContentEnd]
            .contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        guard hasDescendants || hasAttachedContent else { return nil }

        // A destructive section removal must never leave the map without a node.
        let remainingNodes = context.parsed.filter { !($0.id >= nodeID && $0.id < endLine) }
        guard !remainingNodes.isEmpty else { return nil }

        var lines = context.lines
        lines.removeSubrange(nodeID..<endLine)
        return lines.joined(separator: "\n")
    }

    /// List branches remain removable only when every nonempty line is a list node.
    /// This prevents a graph action from silently deleting attached prose or files.
    private static func deleteListSubtree(in source: String, nodeID: Int) -> String? {
        let parsed = nodes(in: source)
        guard let position = parsed.firstIndex(where: { $0.id == nodeID }) else { return nil }
        var lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID), isListLine(lines[nodeID]) else { return nil }

        let contentLineCount = lines.count - (source.hasSuffix("\n") ? 1 : 0)
        let endID = subtreeEndLine(at: position, nodes: parsed, lineCount: contentLineCount)
        let knownNodeIDs = Set(parsed.map(\.id))
        for index in nodeID..<endID {
            let trimmed = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard knownNodeIDs.contains(index), isListLine(trimmed) else { return nil }
        }
        let remainingNodes = parsed.filter { !($0.id >= nodeID && $0.id < endID) }
        guard !remainingNodes.isEmpty else { return nil }
        lines.removeSubrange(nodeID..<endID)
        return lines.joined(separator: "\n")
    }

    static func addChild(in source: String, parentID: Int, title: String = "New idea") -> String? {
        addChildWithOutcome(in: source, parentID: parentID, title: title)?.source
    }

    static func addChildWithOutcome(
        in source: String, parentID: Int, title: String = "New idea"
    ) -> (source: String, nodeID: Int)? {
        let parsed = nodes(in: source)
        guard let position = parsed.firstIndex(where: { $0.id == parentID }) else { return nil }
        var lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(parentID) else { return nil }

        let parentLine = lines[parentID]
        let parentMarker = listMarker(in: parentLine)
        let isList = parentMarker != nil
        let indent = leadingIndentColumns(in: parentLine)
        let contentLineCount = lines.count - (source.hasSuffix("\n") ? 1 : 0)
        let endLine = subtreeEndLine(at: position, nodes: parsed, lineCount: contentLineCount)
        let insertion = firstDescendantLine(at: position, nodes: parsed, fallback: endLine)

        if isList && !hasSafelyIndentedListContent(
            lines, from: parentID + 1, to: insertion, baseIndent: indent
        ) {
            return nil
        }

        let childIndent = isList
            ? (listContinuationIndent(in: parentLine) ?? (indent + 2))
            : 0
        let childPrefix = parentMarker?.newItemPrefix ?? "- "
        lines.insert(
            String(repeating: " ", count: childIndent) + childPrefix + title,
            at: insertion
        )
        return (lines.joined(separator: "\n"), insertion)
    }
}


/// A note relationship extracted from existing Markdown syntax; no second graph database.
struct MindMapLink: Equatable, Sendable {
    let label: String
    let target: String
}

struct MarkdownLinkOccurrence: Equatable {
    let link: MindMapLink
    let lineIndex: Int
    let context: String

    init(link: MindMapLink, lineIndex: Int, context: String = "") {
        self.link = link
        self.lineIndex = lineIndex
        self.context = context
    }
}

struct MindMapNodePresentation: Equatable, Sendable {
    let title: String
    let links: [MindMapLink]
    // Derived once with the links from the same canonical Markdown segment.
    // The inspector must not split the entire document during pan/pinch redraw.
    let body: String

    init(title: String, links: [MindMapLink], body: String = "") {
        self.title = title
        self.links = links
        self.body = body
    }
}

extension MindMapOutline {
    private struct ParsedLink {
        let range: NSRange
        let targetRange: NSRange
        let isWikiLink: Bool
        let link: MindMapLink
    }

    /// CommonMark escapes punctuation only after an odd-length backslash run.
    /// Two backslashes leave the following delimiter or link opener active.
    private static func isEscaped(at offset: Int, in units: [UInt16]) -> Bool {
        var cursor = offset
        while cursor > 0 && units[cursor - 1] == 92 { cursor -= 1 }
        return !(offset - cursor).isMultiple(of: 2)
    }

    private static func inlineCodeRanges(in text: String) -> [NSRange] {
        let units = Array(text.utf16)
        var ranges: [NSRange] = []
        var opening: (start: Int, width: Int)?
        var i = 0
        while i < units.count {
            guard units[i] == 96, !isEscaped(at: i, in: units) else { i += 1; continue }
            let start = i
            while i < units.count && units[i] == 96 { i += 1 }
            let width = i - start
            if let prior = opening {
                if prior.width == width {
                    ranges.append(NSRange(location: prior.start, length: i - prior.start))
                    opening = nil
                }
            } else { opening = (start, width) }
        }
        return ranges
    }

    private static func parsedLinks(
        in title: String,
        includeImages: Bool = false
    ) -> [ParsedLink] {
        var parsed: [ParsedLink] = []
        let fullRange = NSRange(title.startIndex..<title.endIndex, in: title)
        let nsTitle = title as NSString
        let units = Array(title.utf16)
        let codeRanges = inlineCodeRanges(in: title)

        for match in wikiLinkRegex.matches(in: title, range: fullRange) {
            let start = match.range.location
            guard !isEscaped(at: start, in: units),
                  (start == 0 || includeImages || nsTitle.character(at: start - 1) != 33),
                  !codeRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 }),
                  let labelRange = Range(match.range(at: 1), in: title) else { continue }
            let raw = String(title[labelRange])
            let parts = raw.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let target = String(parts[0]).trimmingCharacters(in: .whitespaces)
            let label = parts.count == 2 ? String(parts[1]) : target
            guard !target.isEmpty else { continue }
            let leading = String(parts[0]).prefix(while: { $0.isWhitespace }).utf16.count
            let targetRange = NSRange(
                location: match.range(at: 1).location + leading,
                length: target.utf16.count
            )
            parsed.append(.init(
                range: match.range(at: 0),
                targetRange: targetRange,
                isWikiLink: true,
                link: .init(label: label, target: target)
            ))
        }

        for match in markdownLinkRegex.matches(in: title, range: fullRange) {
            let start = match.range.location
            guard !isEscaped(at: start, in: units),
                  (start == 0 || includeImages || nsTitle.character(at: start - 1) != 33),
                  !codeRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 })
            else { continue }
            guard let labelRange = Range(match.range(at: 1), in: title),
                  let targetRange = Range(match.range(at: 2), in: title) else { continue }
            parsed.append(.init(
                range: match.range(at: 0),
                targetRange: match.range(at: 2),
                isWikiLink: false,
                link: .init(
                    label: String(title[labelRange]),
                    target: String(title[targetRange])
                )
            ))
        }

        return parsed
    }

    static func links(in title: String) -> [MindMapLink] {
        parsedLinks(in: title).map(\.link)
    }

    /// Inline node editing changes the readable label, not links attached through
    /// the map's Connect actions. Link-only nodes edit the link label while keeping
    /// its target; trailing links are preserved, while links inside prose stay editable.
    private static func inlineTitleParts(
        _ rawTitle: String
    ) -> (label: String, links: String, primaryLink: ParsedLink?) {
        // Task syntax belongs to the node, not its editable label. Parse the
        // visible task body so a link-only task receives the same treatment.
        let task = MindMapTaskNode.parse(rawTitle)
        let taskPrefix: String
        let content: String
        if let task {
            let raw = rawTitle as NSString
            let prefixLength = raw.length - (task.title as NSString).length
            taskPrefix = raw.substring(to: prefixLength)
            content = task.title
        } else {
            taskPrefix = ""
            content = rawTitle
        }

        let nsContent = content as NSString
        let parsed = parsedLinks(in: content).sorted { $0.range.location < $1.range.location }
        if let first = parsed.first, first.range.location == 0 {
            var cursor = NSMaxRange(first.range)
            var isLinkOnlyRun = true
            for link in parsed.dropFirst() {
                guard link.range.location >= cursor else {
                    isLinkOnlyRun = false
                    break
                }
                let gap = nsContent.substring(
                    with: NSRange(location: cursor, length: link.range.location - cursor)
                )
                guard !gap.isEmpty, gap.allSatisfy({ $0.isWhitespace }) else {
                    isLinkOnlyRun = false
                    break
                }
                cursor = NSMaxRange(link.range)
            }
            let trailing = nsContent.substring(from: cursor)
            if isLinkOnlyRun && trailing.allSatisfy({ $0.isWhitespace }) {
                let offset = taskPrefix.utf16.count
                let primaryLink = ParsedLink(
                    range: NSRange(location: first.range.location + offset, length: first.range.length),
                    targetRange: NSRange(location: first.targetRange.location + offset,
                                         length: first.targetRange.length),
                    isWikiLink: first.isWikiLink,
                    link: first.link
                )
                return (
                    taskPrefix + displayMarkdownLinkLabel(first.link.label),
                    nsContent.substring(from: NSMaxRange(first.range)),
                    primaryLink
                )
            }
        }

        let linkedRanges = parsed.map(\.range).sorted { $0.location > $1.location }
        var boundary = nsContent.length
        for range in linkedRanges {
            guard NSMaxRange(range) == boundary else { break }
            let before = nsContent.substring(to: range.location)
            let trailingWhitespace = String(before.reversed().prefix(while: \.isWhitespace).reversed())
            guard !trailingWhitespace.isEmpty else { break }
            boundary = range.location - trailingWhitespace.utf16.count
        }
        guard boundary < nsContent.length else { return (rawTitle, "", nil) }
        let label = nsContent.substring(to: boundary)
        guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (rawTitle, "", nil)
        }
        return (taskPrefix + label, nsContent.substring(from: boundary), nil)
    }

    static func titleForInlineEditing(_ rawTitle: String) -> String {
        inlineTitleParts(rawTitle).label
    }

    static func renameInlineTitle(in source: String, nodeID: Int, to label: String) -> String? {
        guard let node = nodes(in: source).first(where: { $0.id == nodeID }) else { return nil }
        let parts = inlineTitleParts(node.title)
        if let primaryLink = parts.primaryLink {
            let cleanLabel = (MindMapTaskNode.parse(node.title) != nil
                ? (MindMapTaskNode.parse(label)?.title ?? label) : label)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanLabel.isEmpty, !cleanLabel.contains("\n"),
                  !cleanLabel.contains("\r") else { return nil }
            let escapedLabel = escapeMarkdownLinkLabel(cleanLabel)
            let rawTitle = node.title as NSString
            let target = rawTitle.substring(with: primaryLink.targetRange)
            let replacement = primaryLink.isWikiLink
                ? "[[\(target)|\(escapedLabel)]]"
                : "[\(escapedLabel)](\(target))"
            let updatedTitle = rawTitle.replacingCharacters(in: primaryLink.range, with: replacement)
            return rename(in: source, nodeID: nodeID, to: updatedTitle)
        }
        return rename(in: source, nodeID: nodeID, to: label + parts.links)
    }

    /// Display-only WikiLink conversion; Markdown source is never changed.
    static func previewMarkdown(in source: String) -> String {
        let linkedLines = Set(linkOccurrences(in: source).map(\.lineIndex))
        guard !linkedLines.isEmpty else { return source }
        var lines = source.components(separatedBy: "\n")
        for index in linkedLines {
            let original = lines[index] as NSString
            let converted = NSMutableString(string: lines[index])
            let links = parsedLinks(in: lines[index])
                .filter { $0.range.length >= 4
                    && original.substring(with: NSRange(location: $0.range.location, length: 2)) == "[[" }
                .sorted { $0.range.location > $1.range.location }
            for item in links {
                let label = item.link.label
                    .replacingOccurrences(of: "[", with: "\\[")
                    .replacingOccurrences(of: "]", with: "\\]")
                let target = item.link.target
                    .replacingOccurrences(of: " ", with: "%20")
                    .replacingOccurrences(of: "(", with: "%28")
                    .replacingOccurrences(of: ")", with: "%29")
                converted.replaceCharacters(in: item.range, with: "[\(label)](\(target))")
            }
            lines[index] = converted as String
        }
        return lines.joined(separator: "\n")
    }

    /// Explicit repair using the existing canonical link parser and Markdown writer.
    /// Images stay outside knowledge-link semantics by default; path relocation
    /// explicitly opts them in so attachment references survive file moves.
    static func retargetLinks(
        in source: String,
        from oldTarget: String,
        to newTarget: String,
        includeImages: Bool = false
    ) -> String? {
        guard !oldTarget.isEmpty, !newTarget.isEmpty,
              !newTarget.contains("]"), !newTarget.contains(")"),
              !newTarget.contains("|"), !newTarget.contains("\n"),
              !newTarget.contains("\r") else { return nil }
        let touched = Set(linkOccurrences(in: source, includeImages: includeImages)
            .filter { $0.link.target == oldTarget }
            .map(\.lineIndex))
        guard !touched.isEmpty else { return nil }
        var lines = source.components(separatedBy: "\n")
        for lineIndex in touched {
            let changed = NSMutableString(string: lines[lineIndex])
            let matches = parsedLinks(in: lines[lineIndex], includeImages: includeImages)
                .filter { $0.link.target == oldTarget }
                .sorted { $0.targetRange.location > $1.targetRange.location }
            for match in matches {
                let full = changed.substring(with: match.range)
                let isWiki = full.hasPrefix("[[") && full.hasSuffix("]]")
                let hasAlias = isWiki && full.dropFirst(2).dropLast(2).contains("|")
                let isImage = match.range.location > 0
                    && changed.character(at: match.range.location - 1) == 33
                if isWiki && !hasAlias && !isImage {
                    changed.replaceCharacters(
                        in: match.range,
                        with: "[[\(newTarget)|\(match.link.label)]]"
                    )
                } else {
                    changed.replaceCharacters(in: match.targetRange, with: newTarget)
                }
            }
            lines[lineIndex] = changed as String
        }
        return lines.joined(separator: "\n")
    }

    private static func backlinkContext(
        in line: String, matches: [ParsedLink], lines: [String], lineIndex: Int
    ) -> String {
        let rendered = NSMutableString(string: line)
        for match in matches.sorted(by: { $0.range.location > $1.range.location }) {
            rendered.replaceCharacters(in: match.range, with: displayMarkdownLinkLabel(match.link.label))
        }
        var parts = [(rendered as String).trimmingCharacters(in: .whitespacesAndNewlines)]
        let hasPDF = matches.contains { match in
            let path = match.link.target.split(
                separator: "#", maxSplits: 1, omittingEmptySubsequences: false
            ).first.map(String.init) ?? match.link.target
            return URL(fileURLWithPath: path.removingPercentEncoding ?? path)
                .pathExtension.lowercased() == "pdf"
        }
        if hasPDF {
            var next = lineIndex + 1
            if next < lines.count,
               lines[next].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { next += 1 }
            var quoteLines = 0
            while next < lines.count, quoteLines < 8 {
                let candidate = lines[next].trimmingCharacters(in: .whitespacesAndNewlines)
                guard candidate.hasPrefix(">") else { break }
                let quote = String(candidate.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                if !quote.isEmpty { parts.append(quote) }
                next += 1
                quoteLines += 1
                if parts.joined(separator: " ").count >= 180 { break }
            }
        }
        return String(parts.filter { !$0.isEmpty }.joined(separator: " ").prefix(180))
    }

    /// Preserve every Markdown link occurrence and its canonical source line.
    /// Backlinks reuse this parse result; no second occurrence index is created.
    /// Context is opt-in and remains a bounded projection of the same source.
    static func linkOccurrences(
        in markdown: String,
        includeImages: Bool = false,
        baseIndent: Int = 0,
        includeContext: Bool = false,
        nodes suppliedNodes: [MindMapNode]? = nil
    ) -> [MarkdownLinkOccurrence] {
        guard !Task.isCancelled else { return [] }
        let lines = markdown.components(separatedBy: "\n")
        let parsedNodes = suppliedNodes
            ?? nodes(in: markdown, baseIndent: baseIndent)
        var nodeCursor = 0
        var listIndentStack: [(contentIndent: Int, depth: Int)] = []
        let refDefs = PDFCitationReferenceComposer.referenceDefinitions(in: markdown)
        let refUseRegex = refDefs.isEmpty ? nil : (try? NSRegularExpression(pattern: #"\[([^\]]+)\]\[([^\]]+)\]"#))
        var result: [MarkdownLinkOccurrence] = []
        var activeFence: MarkdownFence?
        for (lineIndex, line) in lines.enumerated() {
            if lineIndex.isMultiple(of: 128), Task.isCancelled { return result }
            while nodeCursor < parsedNodes.count && parsedNodes[nodeCursor].id < lineIndex {
                advanceListContext(
                    for: parsedNodes[nodeCursor], in: lines, stack: &listIndentStack
                )
                nodeCursor += 1
            }
            if let fence = activeFence {
                if closesFence(line, matching: fence) { activeFence = nil }
                continue
            }
            let fenceBaseIndent = listContainerIndent(
                for: line, in: listIndentStack, baseIndent: baseIndent
            )
            if let opening = openingFence(in: line, baseIndent: fenceBaseIndent) {
                activeFence = opening
                continue
            }
            guard !isIndentedCodeLine(line, containerIndent: fenceBaseIndent),
                  !listItemStartsWithIndentedCode(line),
                  line.contains("["), line.contains("]") else { continue }
            let matches = parsedLinks(in: line, includeImages: includeImages)
            var refLinks: [MindMapLink] = []
            if let refUseRegex {
                let nsLine = line as NSString
                for m in refUseRegex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
                where m.numberOfRanges >= 3 {
                    let label = nsLine.substring(with: m.range(at: 1))
                    let refKey = nsLine.substring(with: m.range(at: 2)).lowercased()
                    if let target = refDefs[refKey] {
                        refLinks.append(MindMapLink(label: label, target: target))
                    }
                }
            }
            guard !matches.isEmpty || !refLinks.isEmpty else { continue }
            let context = includeContext
                ? backlinkContext(in: line, matches: matches, lines: lines, lineIndex: lineIndex)
                : ""
            for item in matches {
                result.append(.init(link: item.link, lineIndex: lineIndex, context: context))
            }
            for refLink in refLinks {
                result.append(.init(link: refLink, lineIndex: lineIndex, context: context))
            }
        }
        return result
    }

    /// Derive display-only node text from canonical Markdown. Links remain stored
    /// only in the source line; the Mind Map replaces markup with human labels.
    static func presentation(for title: String) -> MindMapNodePresentation {
        let parsed = parsedLinks(in: title).sorted { lhs, rhs in
            if lhs.range.location != rhs.range.location {
                return lhs.range.location < rhs.range.location
            }
            return lhs.range.length > rhs.range.length
        }
        guard !parsed.isEmpty else {
            return .init(title: title, links: [])
        }

        let nsTitle = title as NSString
        var rendered = ""
        var cursor = 0
        for item in parsed where item.range.location >= cursor {
            if item.range.location > cursor {
                rendered += nsTitle.substring(
                    with: NSRange(location: cursor, length: item.range.location - cursor)
                )
            }
            rendered += displayMarkdownLinkLabel(item.link.label)
            cursor = NSMaxRange(item.range)
        }
        if cursor < nsTitle.length {
            rendered += nsTitle.substring(from: cursor)
        }

        let clean = rendered.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayLinks = parsed.map {
            MindMapLink(
                label: displayMarkdownLinkLabel($0.link.label),
                target: $0.link.target
            )
        }
        return .init(title: clean.isEmpty ? title : clean, links: displayLinks)
    }

    /// Derive each node's links from its title plus the Markdown body attached
    /// to that structural line. Body ownership ends at the next heading/list node,
    /// matching nodeID(atUTF16Offset); descendants never leak citations upward.
    /// Markdown remains the only source of truth and each body line is scanned once.
    static func presentations(
        in markdown: String,
        nodes: [MindMapNode]
    ) -> [Int: MindMapNodePresentation] {
        guard !Task.isCancelled else { return [:] }
        let lines = markdown.components(separatedBy: "\n")
        var result: [Int: MindMapNodePresentation] = [:]
        result.reserveCapacity(nodes.count)

        for (position, node) in nodes.enumerated() {
            if position.isMultiple(of: 64), Task.isCancelled { return [:] }
            let title = presentation(for: node.title)
            guard lines.indices.contains(node.id) else {
                result[node.id] = title
                continue
            }

            let bodyStart = node.id + 1
            let nextNodeLine = position + 1 < nodes.count
                ? nodes[position + 1].id
                : lines.count
            let bodyEnd = min(lines.count, max(bodyStart, nextNodeLine))
            let body = bodyStart < bodyEnd
                ? lines[bodyStart..<bodyEnd].joined(separator: "\n")
                : ""

            let nodeLine = lines[node.id]
            let baseIndent = listContinuationIndent(in: nodeLine) ?? 0
            var links = title.links
            var seen = Set(links.map { $0.target + "\u{0}" + $0.label })
            let occurrences = linkOccurrences(in: body, baseIndent: baseIndent)
            guard !Task.isCancelled else { return [:] }
            for link in occurrences.map(\.link) {
                let key = link.target + "\u{0}" + link.label
                if seen.insert(key).inserted {
                    links.append(link)
                }
            }
            result[node.id] = .init(
                title: title.title, links: links,
                body: body.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return result
    }

    /// Append a Markdown block to the body owned by one structural node.
    /// PDF citations and workspace-file links share this insertion path.
    static func appendBlockToNodeBody(
        _ block: String,
        in source: String,
        nodeID: Int
    ) -> String? {
        let parsed = nodes(in: source)
        guard let position = parsed.firstIndex(where: { $0.id == nodeID }) else { return nil }
        let lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID) else { return nil }
        let bodyEnd = parsed.dropFirst(position + 1).first?.id ?? lines.count
        guard bodyEnd > nodeID, bodyEnd <= lines.count else { return nil }

        let insertionLine = (nodeID..<bodyEnd).reversed().first {
            !lines[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? nodeID
        let lineEnding = source.contains("\r\n") ? "\r\n" : "\n"
        let insertionOffset = lines[..<insertionLine].reduce(into: 0) { offset, line in
            offset += (line as NSString).length + 1
        } + (lines[insertionLine] as NSString).length
            - (lineEnding == "\r\n" && insertionLine < lines.count - 1
               && lines[insertionLine].hasSuffix("\r") ? 1 : 0)

        let nodeIndent = leadingIndentColumns(in: lines[nodeID])
        let continuationIndent = listContinuationIndent(in: source, nodeID: nodeID) ?? nodeIndent
        let blockLines = block.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .newlines)
            .components(separatedBy: "\n")
        guard blockLines.contains(where: {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { return nil }

        let indentation = String(repeating: " ", count: continuationIndent)
        let indentedBlock = blockLines.map {
            $0.isEmpty ? $0 : indentation + $0
        }.joined(separator: lineEnding)
        return MarkdownEditing.insert(
            "\(lineEnding)\(lineEnding)\(indentedBlock)\(lineEnding)\(lineEnding)",
            into: source,
            selection: NSRange(location: insertionOffset, length: 0)
        ).text
    }

    /// Insert one workspace-file Markdown link under a node. Repeated drops
    /// of the same target are idempotent.
    static func appendMarkdownLinkToNodeBody(
        _ markdownLink: String,
        in source: String,
        nodeID: Int
    ) -> String? {
        let block = markdownLink.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !block.contains("\n") else { return nil }
        let incoming = links(in: block)
        guard incoming.count == 1, let link = incoming.first else { return nil }

        let parsed = nodes(in: source)
        let existing = presentations(in: source, nodes: parsed)[nodeID]?.links ?? []
        if existing.contains(where: { $0.target == link.target }) { return source }
        return appendBlockToNodeBody(block, in: source, nodeID: nodeID)
    }

    /// Add one canonical WikiLink to an existing structural node. The source
    /// Markdown line remains the only persistence authority.
    static func appendWikiLink(
        in source: String,
        nodeID: Int,
        target: String,
        label: String
    ) -> String? {
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTarget.isEmpty,
              !cleanTarget.contains("|"),
              !cleanTarget.contains("]"),
              !cleanTarget.contains("\n"),
              !cleanTarget.contains("\r"),
              let context = editContext(in: source, nodeID: nodeID)
        else { return nil }

        if links(in: context.node.title).contains(where: { $0.target == cleanTarget }) {
            return source
        }

        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let labelIsSafe = !cleanLabel.isEmpty
            && !cleanLabel.contains("|")
            && !cleanLabel.contains("]")
            && !cleanLabel.contains("\n")
            && !cleanLabel.contains("\r")
        let markup = labelIsSafe
            ? "[[\(cleanTarget)|\(cleanLabel)]]"
            : "[[\(cleanTarget)]]"

        var lines = context.lines
        let separator = lines[nodeID].hasSuffix(" ") ? "" : " "
        lines[nodeID] += separator + markup
        return lines.joined(separator: "\n")
    }
}


extension MindMapOutline {
    /// Change one structural node's hierarchy using the canonical Markdown outline.
    /// List subtrees move by indentation; heading sections move by changing their heading levels.
    static func shiftNodeSubtree(in source: String, nodeID: Int, deeper: Bool) -> String? {
        guard let context = editContext(in: source, nodeID: nodeID),
              canShiftNodeSubtree(context, deeper: deeper) else { return nil }
        var lines = context.lines
        let endLine = shiftSubtreeEndLine(context)

        if isListLine(lines[nodeID]) {
            let currentIndent = leadingIndentColumns(in: lines[nodeID])
            let delta: Int
            if deeper {
                guard context.position > 0,
                      let parent = context.parsed[..<context.position].reversed()
                        .first(where: { $0.depth <= context.node.depth }),
                      parent.depth == context.node.depth,
                      isListLine(lines[parent.id]) else { return nil }
                let parentIndent = leadingIndentColumns(in: lines[parent.id])
                let childIndent = listContinuationIndent(in: lines[parent.id]) ?? (parentIndent + 2)
                delta = childIndent - currentIndent
            } else {
                guard let parent = context.parsed[..<context.position].reversed()
                    .first(where: { $0.depth < context.node.depth }),
                    isListLine(lines[parent.id]) else { return nil }
                delta = leadingIndentColumns(in: lines[parent.id]) - currentIndent
            }
            for index in nodeID..<endLine where !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                guard let shifted = shiftingIndentation(in: lines[index], by: delta) else { return nil }
                lines[index] = shifted
            }
            return lines.joined(separator: "\n")
        }

        let delta = deeper ? 1 : -1
        for candidate in context.parsed where candidate.id >= nodeID && candidate.id < endLine {
            guard let level = headingLevel(in: lines[candidate.id]),
                  let updated = replacingHeadingLevel(in: lines[candidate.id], with: level + delta) else {
                continue
            }
            lines[candidate.id] = updated
        }
        return lines.joined(separator: "\n")
    }
}

extension MindMapOutline {
    /// Reorder a node among siblings using the same Markdown subtree writer as drag-and-drop.
    /// The returned line index is transient; selection is rebased from the original node ID.
    static func moveNodeToAdjacentSibling(
        in source: String, nodeID: Int, direction: MindMapSiblingMoveDirection
    ) -> MindMapMoveOutcome? {
        guard let context = editContext(in: source, nodeID: nodeID) else { return nil }
        return moveNodeToAdjacentSibling(in: source, context: context, direction: direction)
    }

    private static func moveNodeToAdjacentSibling(
        in source: String, context: EditContext, direction: MindMapSiblingMoveDirection
    ) -> MindMapMoveOutcome? {
        guard let targetID = adjacentSiblingID(in: context, direction: direction) else { return nil }
        return moveNodeSubtreeWithOutcome(
            in: source,
            nodeID: context.node.id,
            relativeTo: targetID,
            placement: direction == .up ? .before : .after
        )
    }

    /// Move any structural Markdown node without introducing a second graph authority.
    static func moveNodeSubtree(in source: String, nodeID: Int, asChildOf targetID: Int) -> String? {
        moveNodeSubtreeWithOutcome(in: source, nodeID: nodeID, asChildOf: targetID)?.source
    }

    static func moveNodeSubtreeWithOutcome(
        in source: String, nodeID: Int, asChildOf targetID: Int
    ) -> MindMapMoveOutcome? {
        moveNodeSubtreeWithOutcome(
            in: source, nodeID: nodeID, relativeTo: targetID, placement: .child
        )
    }

    /// Dispatch list indentation and heading-section moves through one public writer.
    static func moveNodeSubtreeWithOutcome(
        in source: String,
        nodeID: Int,
        relativeTo targetID: Int,
        placement: MindMapDropPlacement
    ) -> MindMapMoveOutcome? {
        guard nodeID != targetID else { return nil }
        let lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID), lines.indices.contains(targetID) else { return nil }
        if isListLine(lines[nodeID]) {
            return moveListSubtreeWithOutcome(
                in: source, nodeID: nodeID, relativeTo: targetID, placement: placement
            )
        }
        return moveHeadingSubtreeWithOutcome(
            in: source, nodeID: nodeID, relativeTo: targetID, placement: placement
        )
    }

    /// Reparent a list subtree by indentation while preserving its attached Markdown.
    private static func moveListSubtreeWithOutcome(
        in source: String,
        nodeID: Int,
        relativeTo targetID: Int,
        placement: MindMapDropPlacement
    ) -> MindMapMoveOutcome? {
        guard nodeID != targetID else { return nil }
        let parsed = nodes(in: source)
        guard let sourcePosition = parsed.firstIndex(where: { $0.id == nodeID }),
              let targetPosition = parsed.firstIndex(where: { $0.id == targetID }) else { return nil }

        var lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID), lines.indices.contains(targetID),
              let sourceMarker = listMarker(in: lines[nodeID]) else { return nil }

        let contentLineCount = lines.count - (source.hasSuffix("\n") ? 1 : 0)
        let sourceEnd = subtreeEndLine(at: sourcePosition, nodes: parsed, lineCount: contentLineCount)
        guard !(nodeID..<sourceEnd).contains(targetID) else { return nil }

        let sourceIndent = leadingIndentColumns(in: lines[nodeID])
        guard hasSafelyIndentedListContent(
            lines, from: nodeID + 1, to: sourceEnd, baseIndent: sourceIndent
        ) else { return nil }

        let targetLine = lines[targetID]
        let targetMarker = listMarker(in: targetLine)
        let targetIsList = targetMarker != nil
        let targetIndent = leadingIndentColumns(in: targetLine)
        let targetEnd = subtreeEndLine(at: targetPosition, nodes: parsed, lineCount: contentLineCount)
        let targetFirstChild = firstDescendantLine(
            at: targetPosition, nodes: parsed, fallback: targetEnd
        )

        let insertionLine: Int
        let desiredIndent: Int
        switch placement {
        case .child:
            if targetIsList {
                guard hasSafelyIndentedListContent(
                    lines, from: targetID + 1, to: targetFirstChild, baseIndent: targetIndent
                ) else { return nil }
                desiredIndent = listContinuationIndent(in: targetLine) ?? (targetIndent + 2)
            } else {
                desiredIndent = 0
            }
            insertionLine = targetFirstChild

        case .before:
            guard targetIsList else { return nil }
            desiredIndent = targetIndent
            insertionLine = targetID

        case .after:
            guard targetIsList,
                  hasSafelyIndentedListContent(
                    lines, from: targetID + 1, to: targetEnd, baseIndent: targetIndent
                  ) else { return nil }
            desiredIndent = targetIndent
            insertionLine = targetEnd
        }

        let delta = desiredIndent - sourceIndent
        var moved = Array(lines[nodeID..<sourceEnd])
        for index in moved.indices where !moved[index].trimmingCharacters(in: .whitespaces).isEmpty {
            guard let shifted = shiftingIndentation(in: moved[index], by: delta) else { return nil }
            moved[index] = shifted
        }
        if let targetMarker {
            guard let prefix = targetMarker.insertionPrefix(for: sourceMarker, placement: placement),
                  let rewrittenRoot = replacingListMarker(in: moved[0], with: prefix) else { return nil }
            moved[0] = rewrittenRoot
        }

        let removedCount = sourceEnd - nodeID
        lines.removeSubrange(nodeID..<sourceEnd)
        let adjustedInsertion = insertionLine > nodeID ? insertionLine - removedCount : insertionLine
        guard adjustedInsertion >= 0, adjustedInsertion <= lines.count else { return nil }
        lines.insert(contentsOf: moved, at: adjustedInsertion)
        return MindMapMoveOutcome(
            source: lines.joined(separator: "\n"),
            movedNodeID: adjustedInsertion
        )
    }

    /// Parse an ATX heading's opening marker, title and optional closing hash run.
    /// CommonMark permits a space or tab after the opening hashes; a closing run
    /// is syntax only when whitespace-delimited, otherwise its hashes stay in the title.
    private static func atxHeading(in line: String) -> (level: Int, title: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let level = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(level) else { return nil }
        let content = trimmed.dropFirst(level)
        guard content.first == " " || content.first == "\t" else { return nil }

        let rawTitle = String(content.drop(while: { $0 == " " || $0 == "\t" }))
        let closingCount = rawTitle.reversed().prefix { $0 == "#" }.count
        if closingCount > 0 {
            let beforeClosing = String(rawTitle.dropLast(closingCount))
            if beforeClosing.isEmpty || beforeClosing.last == " " || beforeClosing.last == "\t" {
                return (level, beforeClosing.trimmingCharacters(in: .whitespaces))
            }
        }
        return (level, rawTitle)
    }

    private static func headingLevel(in line: String) -> Int? {
        atxHeading(in: line)?.level
    }

    private static func replacingHeadingLevel(in line: String, with level: Int) -> String? {
        guard (1...6).contains(level) else { return nil }
        let leading = String(line.prefix(while: \.isWhitespace))
        let content = line.dropFirst(leading.count)
        let current = content.prefix(while: { $0 == "#" }).count
        let separator = content.dropFirst(current).first
        guard (1...6).contains(current),
              separator == " " || separator == "\t" else { return nil }
        return leading + String(repeating: "#", count: level) + String(content.dropFirst(current))
    }

    /// Move an entire heading section, including its Markdown body and descendants.
    /// Relevel every heading in the section by one shared delta so its internal hierarchy survives.
    private static func moveHeadingSubtreeWithOutcome(
        in source: String,
        nodeID: Int,
        relativeTo targetID: Int,
        placement: MindMapDropPlacement
    ) -> MindMapMoveOutcome? {
        let parsed = nodes(in: source)
        guard let sourcePosition = parsed.firstIndex(where: { $0.id == nodeID }),
              let targetPosition = parsed.firstIndex(where: { $0.id == targetID }) else { return nil }
        var lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID), lines.indices.contains(targetID),
              let sourceLevel = headingLevel(in: lines[nodeID]),
              let targetLevel = headingLevel(in: lines[targetID]) else { return nil }

        let contentLineCount = lines.count - (source.hasSuffix("\n") ? 1 : 0)
        let sourceEnd = subtreeEndLine(at: sourcePosition, nodes: parsed, lineCount: contentLineCount)
        guard !(nodeID..<sourceEnd).contains(targetID) else { return nil }
        let targetEnd = subtreeEndLine(at: targetPosition, nodes: parsed, lineCount: contentLineCount)
        let targetFirstChild = firstDescendantLine(
            at: targetPosition, nodes: parsed, fallback: targetEnd
        )

        let insertionLine: Int
        let desiredLevel: Int
        switch placement {
        case .child:
            desiredLevel = targetLevel + 1
            guard desiredLevel <= 6 else { return nil }
            insertionLine = targetFirstChild
        case .before:
            desiredLevel = targetLevel
            insertionLine = targetID
        case .after:
            desiredLevel = targetLevel
            insertionLine = targetEnd
        }

        let delta = desiredLevel - sourceLevel
        var moved = Array(lines[nodeID..<sourceEnd])
        for candidate in parsed where candidate.id >= nodeID && candidate.id < sourceEnd {
            let offset = candidate.id - nodeID
            guard moved.indices.contains(offset),
                  let currentLevel = headingLevel(in: moved[offset]) else { continue }
            guard let updated = replacingHeadingLevel(in: moved[offset], with: currentLevel + delta) else {
                return nil
            }
            moved[offset] = updated
        }

        let removedCount = sourceEnd - nodeID
        lines.removeSubrange(nodeID..<sourceEnd)
        let adjustedInsertion = insertionLine > nodeID ? insertionLine - removedCount : insertionLine
        guard adjustedInsertion >= 0, adjustedInsertion <= lines.count else { return nil }
        lines.insert(contentsOf: moved, at: adjustedInsertion)
        return MindMapMoveOutcome(
            source: lines.joined(separator: "\n"),
            movedNodeID: adjustedInsertion
        )
    }
}


extension MindMapOutline {
    /// Extract distinct user-authored links through the canonical occurrence parser.
    static func knowledgeLinks(
        in markdown: String,
        nodes suppliedNodes: [MindMapNode]? = nil
    ) -> [MindMapLink] {
        var seen: Set<String> = []
        return linkOccurrences(in: markdown, nodes: suppliedNodes).compactMap { occurrence in
            let link = occurrence.link
            let key = link.target + "\u{0}" + link.label
            return seen.insert(key).inserted ? link : nil
        }
    }
}
