import Foundation

public struct LeafspanMindMapNode: Equatable, Identifiable, Sendable {
    public let id: Int
    public let depth: Int
    public let title: String
    public let attachedBodyFingerprint: Int

    public init(
        id: Int,
        depth: Int,
        title: String,
        attachedBodyFingerprint: Int = 0
    ) {
        self.id = id
        self.depth = depth
        self.title = title
        self.attachedBodyFingerprint = attachedBodyFingerprint
    }
}

public enum LeafspanMindMapProjection {
    public static func parentIDs(in nodes: [LeafspanMindMapNode]) -> Set<Int> {
        guard nodes.count > 1 else { return [] }
        var result = Set<Int>()
        for index in 0..<(nodes.count - 1)
        where nodes[index + 1].depth > nodes[index].depth {
            result.insert(nodes[index].id)
        }
        return result
    }

    public static func parentByID(in nodes: [LeafspanMindMapNode]) -> [Int: Int] {
        var result: [Int: Int] = [:]
        var ancestors: [LeafspanMindMapNode] = []
        for node in nodes {
            while let last = ancestors.last, last.depth >= node.depth {
                ancestors.removeLast()
            }
            if let parent = ancestors.last {
                result[node.id] = parent.id
            }
            ancestors.append(node)
        }
        return result
    }

    public static func childrenByID(in nodes: [LeafspanMindMapNode]) -> [Int: [Int]] {
        let parents = parentByID(in: nodes)
        var result: [Int: [Int]] = [:]
        for node in nodes {
            if let parent = parents[node.id] {
                result[parent, default: []].append(node.id)
            }
        }
        return result
    }

    public static func visibleNodes(
        in nodes: [LeafspanMindMapNode],
        collapsed: Set<Int>
    ) -> [LeafspanMindMapNode] {
        guard !collapsed.isEmpty else { return nodes }
        var hiddenBelow: Int?
        return nodes.filter { node in
            if let depth = hiddenBelow {
                if node.depth > depth { return false }
                hiddenBelow = nil
            }
            if collapsed.contains(node.id) {
                hiddenBelow = node.depth
            }
            return true
        }
    }

    public static func rebasedNodeIDs(
        _ ids: Set<Int>,
        from oldNodes: [LeafspanMindMapNode],
        to newNodes: [LeafspanMindMapNode]
    ) -> Set<Int> {
        guard !ids.isEmpty else { return [] }
        let mapping = lineIndexMap(from: oldNodes, to: newNodes)
        return Set(ids.compactMap { mapping[$0] })
    }

    public static func branchIndices(_ nodes: [LeafspanMindMapNode]) -> [Int: Int] {
        var result: [Int: Int] = [:]
        var currentBranch = 0
        for node in nodes {
            if node.depth == 0 {
                currentBranch = 0
            } else if node.depth == 1 {
                currentBranch += 1
            }
            result[node.id] = currentBranch
        }
        return result
    }

    public static func nodes(
        in markdown: String,
        baseIndent: Int = 0
    ) -> [LeafspanMindMapNode] {
        guard !Task.isCancelled else { return [] }
        let safeBaseIndent = max(0, baseIndent)
        let lines = markdown.components(separatedBy: "\n")
        let bodyStartLineIndex = safeBaseIndent == 0 ? LeafspanLiveFrontmatterSummary.bodyStartLineIndex(in: markdown) : 0
        let result = structuralNodes(in: lines, baseIndent: safeBaseIndent, startLineIndex: bodyStartLineIndex)

        var projected: [LeafspanMindMapNode] = []
        projected.reserveCapacity(result.count)
        for (position, node) in result.enumerated() {
            if position.isMultiple(of: 64), Task.isCancelled { return [] }
            let bodyEnd = position + 1 < result.count
                ? result[position + 1].id
                : lines.count
            guard let bodyFingerprint = attachedBodyFingerprint(
                in: lines,
                from: node.id + 1,
                to: bodyEnd
            ) else {
                return []
            }
            projected.append(
                .init(
                    id: node.id,
                    depth: node.depth,
                    title: node.title,
                    attachedBodyFingerprint: bodyFingerprint
                )
            )
        }
        return projected
    }

    public static func lineStartOffsets(in markdown: String) -> [Int] {
        var offsets = [0]
        for (index, unit) in markdown.utf16.enumerated() where unit == 10 {
            offsets.append(index + 1)
        }
        return offsets
    }

    public static func caretRange(
        atNodeID nodeID: Int,
        lineStartOffsets: [Int]
    ) -> NSRange? {
        guard lineStartOffsets.indices.contains(nodeID) else { return nil }
        return NSRange(location: lineStartOffsets[nodeID], length: 0)
    }

    public static func nodeID(
        atUTF16Offset offset: Int,
        lineStartOffsets: [Int],
        nodes: [LeafspanMindMapNode]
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

    public static func nodeID(atUTF16Offset offset: Int, in markdown: String) -> Int? {
        nodeID(
            atUTF16Offset: offset,
            lineStartOffsets: lineStartOffsets(in: markdown),
            nodes: nodes(in: markdown)
        )
    }

    private struct ParentTitleKey: Hashable {
        let parentID: Int?
        let title: String
    }

    private struct TitleFingerprintKey: Hashable {
        let title: String
        let fingerprint: Int
    }

    public static func lineIndexMap(
        from oldNodes: [LeafspanMindMapNode],
        to newNodes: [LeafspanMindMapNode]
    ) -> [Int: Int] {
        guard !oldNodes.isEmpty, !newNodes.isEmpty else { return [:] }
        if nodesMatchInPlace(oldNodes, newNodes) {
            return Dictionary(zip(oldNodes, newNodes).map { ($0.id, $1.id) }, uniquingKeysWith: { _, latest in latest })
        }

        var result = diffBasedLineIndexMap(from: oldNodes, to: newNodes)
        let ambiguousTitles = ambiguousNodeTitles(oldNodes: oldNodes, newNodes: newNodes)
        guard !ambiguousTitles.isEmpty else { return result }

        disambiguateLineIndexMap(
            &result,
            oldNodes: oldNodes,
            newNodes: newNodes,
            ambiguousTitles: ambiguousTitles
        )
        return result
    }

    private static func nodesMatchInPlace(
        _ oldNodes: [LeafspanMindMapNode],
        _ newNodes: [LeafspanMindMapNode]
    ) -> Bool {
        guard oldNodes.count == newNodes.count else { return false }
        return oldNodes.enumerated().allSatisfy { index, node in
            node.title == newNodes[index].title
                && node.depth == newNodes[index].depth
                && node.attachedBodyFingerprint == newNodes[index].attachedBodyFingerprint
        }
    }

    private static func diffBasedLineIndexMap(
        from oldNodes: [LeafspanMindMapNode],
        to newNodes: [LeafspanMindMapNode]
    ) -> [Int: Int] {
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
            while removedCursor < removed.count, removed[removedCursor] < oldPosition {
                removedCursor += 1
            }
            let afterRemovals = oldPosition - removedCursor
            while insertedCursor < inserted.count, inserted[insertedCursor] <= afterRemovals + insertedCursor {
                insertedCursor += 1
            }
            let shiftedPosition = afterRemovals + insertedCursor

            let newPosition: Int
            if let moved = movedOffsets[oldPosition] {
                newPosition = moved
            } else if removedOffsets.contains(oldPosition) {
                guard insertedOffsets.contains(oldPosition) else { continue }
                newPosition = oldPosition
            } else {
                newPosition = shiftedPosition
            }

            guard newNodes.indices.contains(newPosition) else { continue }
            result[node.id] = newNodes[newPosition].id
        }
        return result
    }

    private static func ambiguousNodeTitles(
        oldNodes: [LeafspanMindMapNode],
        newNodes: [LeafspanMindMapNode]
    ) -> Set<String> {
        let oldTitleCounts = Dictionary(grouping: oldNodes, by: \.title).mapValues(\.count)
        let newTitleCounts = Dictionary(grouping: newNodes, by: \.title).mapValues(\.count)
        return Set(oldTitleCounts.compactMap { $0.value > 1 ? $0.key : nil })
            .union(newTitleCounts.compactMap { $0.value > 1 ? $0.key : nil })
    }

    private static func siblingGroups(
        _ nodes: [LeafspanMindMapNode],
        parents: [Int: Int]
    ) -> [ParentTitleKey: [LeafspanMindMapNode]] {
        Dictionary(grouping: nodes) {
            ParentTitleKey(parentID: parents[$0.id], title: $0.title)
        }
    }

    private static func subtreeFingerprints(for nodes: [LeafspanMindMapNode]) -> [Int: Int] {
        let children = childrenByID(in: nodes)
        var fingerprints: [Int: Int] = [:]
        fingerprints.reserveCapacity(nodes.count)
        for node in nodes.reversed() {
            let childFingerprints = (children[node.id] ?? [])
                .compactMap { fingerprints[$0] }
                .sorted()
            var hasher = Hasher()
            hasher.combine(node.title)
            hasher.combine(node.attachedBodyFingerprint)
            hasher.combine(childFingerprints.count)
            for child in childFingerprints { hasher.combine(child) }
            fingerprints[node.id] = hasher.finalize()
        }
        return fingerprints
    }

    private static func disambiguateLineIndexMap(
        _ result: inout [Int: Int],
        oldNodes: [LeafspanMindMapNode],
        newNodes: [LeafspanMindMapNode],
        ambiguousTitles: Set<String>
    ) {
        let oldParents = parentByID(in: oldNodes)
        let newParents = parentByID(in: newNodes)
        let ambiguousOldIDs = Set(oldNodes.filter { ambiguousTitles.contains($0.title) }.map(\.id))
        let ambiguousNewIDs = Set(newNodes.filter { ambiguousTitles.contains($0.title) }.map(\.id))
        for oldID in result.compactMap({ oldID, newID in
            ambiguousOldIDs.contains(oldID) || ambiguousNewIDs.contains(newID) ? oldID : nil
        }) {
            result.removeValue(forKey: oldID)
        }

        let oldGroups = siblingGroups(oldNodes, parents: oldParents)
        let newGroups = siblingGroups(newNodes, parents: newParents)
        let oldFingerprints = subtreeFingerprints(for: oldNodes)
        let newFingerprints = subtreeFingerprints(for: newNodes)
        var mappedNewIDs = Set(result.values)

        mapAmbiguousWithinParentGroups(
            result: &result,
            mappedNewIDs: &mappedNewIDs,
            oldNodes: oldNodes,
            ambiguousTitles: ambiguousTitles,
            oldParents: oldParents,
            oldGroups: oldGroups,
            newGroups: newGroups,
            oldFingerprints: oldFingerprints,
            newFingerprints: newFingerprints
        )
        mapAmbiguousByUniqueFingerprint(
            result: &result,
            mappedNewIDs: &mappedNewIDs,
            oldNodes: oldNodes,
            newNodes: newNodes,
            ambiguousTitles: ambiguousTitles,
            oldFingerprints: oldFingerprints,
            newFingerprints: newFingerprints
        )
        mapAmbiguousWithinParentGroups(
            result: &result,
            mappedNewIDs: &mappedNewIDs,
            oldNodes: oldNodes,
            ambiguousTitles: ambiguousTitles,
            oldParents: oldParents,
            oldGroups: oldGroups,
            newGroups: newGroups,
            oldFingerprints: oldFingerprints,
            newFingerprints: newFingerprints
        )
    }

    private static func mapAmbiguousWithinParentGroups(
        result: inout [Int: Int],
        mappedNewIDs: inout Set<Int>,
        oldNodes: [LeafspanMindMapNode],
        ambiguousTitles: Set<String>,
        oldParents: [Int: Int],
        oldGroups: [ParentTitleKey: [LeafspanMindMapNode]],
        newGroups: [ParentTitleKey: [LeafspanMindMapNode]],
        oldFingerprints: [Int: Int],
        newFingerprints: [Int: Int]
    ) {
        for oldNode in oldNodes where ambiguousTitles.contains(oldNode.title) && result[oldNode.id] == nil {
            let oldParentID = oldParents[oldNode.id]
            let newParentID = oldParentID.flatMap { result[$0] }
            if oldParentID != nil && newParentID == nil { continue }

            let oldSiblings = oldGroups[ParentTitleKey(parentID: oldParentID, title: oldNode.title)] ?? []
            let newSiblings = newGroups[ParentTitleKey(parentID: newParentID, title: oldNode.title)] ?? []
            guard oldSiblings.count == newSiblings.count,
                  let occurrence = oldSiblings.firstIndex(where: { $0.id == oldNode.id }),
                  newSiblings.indices.contains(occurrence) else {
                continue
            }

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
    }

    private static func mapAmbiguousByUniqueFingerprint(
        result: inout [Int: Int],
        mappedNewIDs: inout Set<Int>,
        oldNodes: [LeafspanMindMapNode],
        newNodes: [LeafspanMindMapNode],
        ambiguousTitles: Set<String>,
        oldFingerprints: [Int: Int],
        newFingerprints: [Int: Int]
    ) {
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
            guard oldMatches.count == 1,
                  newMatches.count == 1,
                  let newNode = newMatches.first,
                  !mappedNewIDs.contains(newNode.id) else {
                continue
            }
            result[oldNode.id] = newNode.id
            mappedNewIDs.insert(newNode.id)
        }
    }

    private struct MarkdownFence {
        let marker: Character
        let length: Int
        let baseIndent: Int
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
    }

    private static func openingFence(
        in line: String,
        baseIndent: Int = 0
    ) -> MarkdownFence? {
        let safeBaseIndent = max(0, baseIndent)
        let indent = leadingIndentColumns(in: line)
        guard indent >= safeBaseIndent, indent - safeBaseIndent <= 3 else { return nil }
        let content = droppingIndentationColumns(from: line, count: safeBaseIndent)
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let marker = trimmed.first,
              marker == "\u{0060}" || marker == "~" else {
            return nil
        }
        let length = trimmed.prefix(while: { $0 == marker }).count
        guard length >= 3 else { return nil }
        if marker == "\u{0060}", trimmed.dropFirst(length).contains(marker) {
            return nil
        }
        return .init(marker: marker, length: length, baseIndent: safeBaseIndent)
    }

    private static func closesFence(
        _ line: String,
        matching fence: MarkdownFence
    ) -> Bool {
        let safeBaseIndent = max(0, fence.baseIndent)
        let indent = leadingIndentColumns(in: line)
        guard indent >= safeBaseIndent,
              indent - safeBaseIndent <= 3 else {
            return false
        }
        let content = droppingIndentationColumns(from: line, count: safeBaseIndent)
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.first == fence.marker else { return false }
        let length = trimmed.prefix(while: { $0 == fence.marker }).count
        guard length >= fence.length else { return false }
        return trimmed.dropFirst(length).allSatisfy(\.isWhitespace)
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
              orderedSeparator == " " || orderedSeparator == "\t" else {
            return nil
        }
        return .ordered(number: number, delimiter: delimiter)
    }

    private static func listItemStartsWithIndentedCode(_ line: String) -> Bool {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let content = line.dropFirst(leading.count)
        guard listMarker(in: String(content)) != nil else { return false }
        let markerWidth = content.prefix(while: { !$0.isWhitespace }).count
        let markerEnd = indentationColumns(in: String(leading)) + markerWidth
        let padding = content.dropFirst(markerWidth)
            .prefix(while: { $0 == " " || $0 == "\t" })
        let itemContent = content.dropFirst(markerWidth + padding.count)
        guard itemContent.contains(where: { !$0.isNewline }) else { return false }
        let paddingEnd = indentationColumns(
            in: String(padding),
            startingAt: markerEnd
        )
        return paddingEnd - markerEnd > 4
    }

    private static func listContainerIndent(
        for line: String,
        in stack: [(contentIndent: Int, depth: Int)],
        baseIndent: Int
    ) -> Int {
        let indent = leadingIndentColumns(in: line)
        return stack.last(where: { indent >= $0.contentIndent })?.contentIndent
            ?? baseIndent
    }

    private static func isIndentedCodeLine(
        _ line: String,
        containerIndent: Int
    ) -> Bool {
        let safeContainerIndent = max(0, containerIndent)
        let (threshold, overflow) = safeContainerIndent.addingReportingOverflow(4)
        guard !overflow else { return false }
        return leadingIndentColumns(in: line) >= threshold
    }

    private static func indentationColumns(
        in whitespace: String,
        startingAt initial: Int = 0
    ) -> Int {
        var column = max(0, initial)
        for character in whitespace {
            let step = character == "\t" ? 4 - column % 4 : 1
            let (next, overflow) = column.addingReportingOverflow(step)
            if overflow { return Int.max }
            column = next
        }
        return column
    }

    private static func droppingIndentationColumns(
        from line: String,
        count: Int
    ) -> String {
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
        indentationColumns(
            in: String(line.prefix(while: { $0 == " " || $0 == "\t" }))
        )
    }

    private static func listContinuationIndent(in line: String) -> Int? {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let baseIndent = indentationColumns(in: String(leading))
        guard listMarker(in: line) != nil else { return nil }
        let content = line.dropFirst(leading.count)
        let markerWidth = content.prefix(while: { !$0.isWhitespace }).count
        let (markerEnd, markerOverflow) = baseIndent.addingReportingOverflow(markerWidth)
        guard !markerOverflow else { return Int.max }
        let padding = content.dropFirst(markerWidth)
            .prefix(while: { $0 == " " || $0 == "\t" })
        let (minContinuation, minOverflow) = markerEnd.addingReportingOverflow(1)
        let minimum = minOverflow ? Int.max : minContinuation
        return max(
            minimum,
            indentationColumns(in: String(padding), startingAt: markerEnd)
        )
    }

    private static func atxHeading(
        in line: String
    ) -> (level: Int, title: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let level = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(level) else { return nil }
        let content = trimmed.dropFirst(level)
        guard content.first == " " || content.first == "\t" else { return nil }

        let rawTitle = String(
            content.drop(while: { $0 == " " || $0 == "\t" })
        )
        let closingCount = rawTitle.reversed().prefix { $0 == "#" }.count
        if closingCount > 0 {
            let beforeClosing = String(rawTitle.dropLast(closingCount))
            if beforeClosing.isEmpty
                || beforeClosing.last == " "
                || beforeClosing.last == "\t" {
                return (
                    level,
                    beforeClosing.trimmingCharacters(in: .whitespaces)
                )
            }
        }
        return (level, rawTitle)
    }

    private static func structuralNodes(
        in lines: [String],
        baseIndent: Int = 0,
        startLineIndex: Int = 0
    ) -> [LeafspanMindMapNode] {
        guard !Task.isCancelled else { return [] }
        let safeBaseIndent = max(0, baseIndent)
        let safeStartLineIndex = max(0, startLineIndex)
        var result: [LeafspanMindMapNode] = []
        var headingDepth = 0
        var listIndentStack: [(contentIndent: Int, depth: Int)] = []
        var blankLineSinceListItem = false
        var activeFence: MarkdownFence?

        for (index, rawLine) in lines.enumerated() {
            if index.isMultiple(of: 128), Task.isCancelled { return [] }
            if index < safeStartLineIndex { continue }
            let line = (index == 0 && rawLine.hasPrefix("\u{FEFF}")) ? String(rawLine.dropFirst()) : rawLine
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
                let blockIndent = leadingIndentColumns(in: line)
                while let parent = listIndentStack.last,
                      blockIndent < parent.contentIndent {
                    listIndentStack.removeLast()
                }
            }
            blankLineSinceListItem = false

            let indent = leadingIndentColumns(in: line)
            let fenceBaseIndent = listContainerIndent(
                for: line,
                in: listIndentStack,
                baseIndent: safeBaseIndent
            )
            if let opening = openingFence(in: line, baseIndent: fenceBaseIndent) {
                while let parent = listIndentStack.last,
                      indent < parent.contentIndent {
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
                    result.append(
                        .init(
                            id: index,
                            depth: heading.level - 1,
                            title: heading.title
                        )
                    )
                }
                continue
            }
            if listMarker(in: trimmed) != nil {
                guard !listItemStartsWithIndentedCode(line) else { continue }
                let markerWidth = trimmed.prefix(while: { $0 != " " && $0 != "\t" }).count
                let title = String(
                    trimmed.dropFirst(markerWidth)
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    while let parent = listIndentStack.last,
                          indent < parent.contentIndent {
                        listIndentStack.removeLast()
                    }
                    let depth = listIndentStack.last.map { $0.depth + 1 }
                        ?? headingDepth
                    result.append(.init(id: index, depth: depth, title: title))
                    let contentIndent = listContinuationIndent(in: line)
                        ?? (indent + 2)
                    listIndentStack.append(
                        (contentIndent: contentIndent, depth: depth)
                    )
                }
            }
        }
        return result
    }

    private static func attachedBodyFingerprint(
        in lines: [String],
        from start: Int,
        to end: Int
    ) -> Int? {
        var lower = min(max(0, start), lines.count)
        var upper = min(max(lower, end), lines.count)

        func isBlank(_ line: String) -> Bool {
            line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        while lower < upper, isBlank(lines[lower]) { lower += 1 }
        while upper > lower, isBlank(lines[upper - 1]) { upper -= 1 }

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
            if (index - lower).isMultiple(of: 128), Task.isCancelled {
                return nil
            }
            let line = lines[index]
            let raw = isBlank(line)
                ? ""
                : droppingIndentationColumns(
                    from: line,
                    count: commonIndent ?? 0
                )
            let normalized = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            hasher.combine(normalized)
        }
        return hasher.finalize()
    }
}
