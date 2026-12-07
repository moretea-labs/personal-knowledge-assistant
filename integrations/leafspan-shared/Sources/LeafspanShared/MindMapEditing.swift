import Foundation

public enum LeafspanMindMapDropPlacement: Equatable, Sendable {
    case before
    case child
    case after
}

public enum LeafspanMindMapSiblingMoveDirection: Equatable, Sendable {
    case up
    case down
}

public enum LeafspanMindMapEditAction: String, Equatable, Sendable {
    case createMap
    case addChild
    case addSibling
    case rename
    case move
    case promote
    case demote
    case deleteNode
    case deleteBranch
}

public struct LeafspanMindMapEditTransaction: Equatable, Sendable {
    public let beforeSource: String
    public let afterSource: String
    public let beforeSelectionID: Int?
    public let afterSelectionID: Int?
    public let action: LeafspanMindMapEditAction

    public init?(
        beforeSource: String,
        afterSource: String,
        beforeSelectionID: Int?,
        afterSelectionID: Int?,
        action: LeafspanMindMapEditAction
    ) {
        guard beforeSource != afterSource else { return nil }
        self.beforeSource = beforeSource
        self.afterSource = afterSource
        self.beforeSelectionID = beforeSelectionID
        self.afterSelectionID = afterSelectionID
        self.action = action
    }

    public var reversed: LeafspanMindMapEditTransaction {
        LeafspanMindMapEditTransaction(
            uncheckedBeforeSource: afterSource,
            afterSource: beforeSource,
            beforeSelectionID: afterSelectionID,
            afterSelectionID: beforeSelectionID,
            action: action
        )
    }

    private init(
        uncheckedBeforeSource beforeSource: String,
        afterSource: String,
        beforeSelectionID: Int?,
        afterSelectionID: Int?,
        action: LeafspanMindMapEditAction
    ) {
        self.beforeSource = beforeSource
        self.afterSource = afterSource
        self.beforeSelectionID = beforeSelectionID
        self.afterSelectionID = afterSelectionID
        self.action = action
    }
}

public enum LeafspanMindMapDropPlacementResolver {
    public static func placement(
        sourceIsList: Bool,
        targetIsList: Bool,
        locationY: Double,
        targetHeight: Double
    ) -> LeafspanMindMapDropPlacement {
        guard sourceIsList == targetIsList,
              targetHeight > 0 else {
            return .child
        }

        let edgeZone = min(16, targetHeight * 0.25)
        if locationY < edgeZone {
            return .before
        }
        if locationY > targetHeight - edgeZone {
            return .after
        }
        return .child
    }
}

public struct LeafspanMindMapMoveOutcome: Equatable, Sendable {
    public let source: String
    public let movedNodeID: Int

    public init(source: String, movedNodeID: Int) {
        self.source = source
        self.movedNodeID = movedNodeID
    }
}

public struct LeafspanMindMapActionAvailability: Equatable, Sendable {
    public let canMoveUp: Bool
    public let canMoveDown: Bool
    public let canPromote: Bool
    public let canDemote: Bool
    public let canDeleteLeaf: Bool

    public init(
        canMoveUp: Bool,
        canMoveDown: Bool,
        canPromote: Bool,
        canDemote: Bool,
        canDeleteLeaf: Bool
    ) {
        self.canMoveUp = canMoveUp
        self.canMoveDown = canMoveDown
        self.canPromote = canPromote
        self.canDemote = canDemote
        self.canDeleteLeaf = canDeleteLeaf
    }
}

public enum LeafspanMindMapEditing {
    private struct EditContext {
        let parsed: [LeafspanMindMapNode]
        let position: Int
        let node: LeafspanMindMapNode
        let lines: [String]
    }

    private enum ListMarker: Equatable {
        case bullet(Character)
        case ordered(number: Int, delimiter: Character)

        var markdownPrefix: String {
            switch self {
            case .bullet(let marker): return "\(marker) "
            case .ordered(let number, let delimiter): return "\(number)\(delimiter) "
            }
        }

        var newItemPrefix: String {
            switch self {
            case .bullet: return markdownPrefix
            case .ordered(_, let delimiter): return "1\(delimiter) "
            }
        }

        func insertionPrefix(
            for source: ListMarker,
            placement: LeafspanMindMapDropPlacement
        ) -> String? {
            switch (self, source) {
            case (.bullet, .bullet):
                return markdownPrefix
            case let (.ordered(number, delimiter), .ordered(_, _)):
                switch placement {
                case .before: return "\(number)\(delimiter) "
                case .child: return "1\(delimiter) "
                case .after:
                    guard number < 999_999_999 else { return nil }
                    return "\(number + 1)\(delimiter) "
                }
            default:
                return nil
            }
        }
    }

    public static func createMap(title: String = "New Mind Map") -> String {
        "# \(title)\n"
    }

    public static func createMap(
        in source: String,
        title: String = "New Mind Map"
    ) -> String {
        let map = createMap(title: title)
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return map
        }

        if source.hasSuffix("\n\n") {
            return source + map
        }
        if source.hasSuffix("\n") {
            return source + "\n" + map
        }
        return source + "\n\n" + map
    }

    public static func actionAvailability(
        in source: String,
        nodeID: Int
    ) -> LeafspanMindMapActionAvailability {
        guard let context = editContext(in: source, nodeID: nodeID) else {
            return .init(
                canMoveUp: false,
                canMoveDown: false,
                canPromote: false,
                canDemote: false,
                canDeleteLeaf: false
            )
        }
        return .init(
            canMoveUp: moveNodeToAdjacentSibling(
                in: source, context: context, direction: .up
            ) != nil,
            canMoveDown: moveNodeToAdjacentSibling(
                in: source, context: context, direction: .down
            ) != nil,
            canPromote: canShiftNodeSubtree(context, deeper: false),
            canDemote: canShiftNodeSubtree(context, deeper: true),
            canDeleteLeaf: canDeleteLeaf(context)
        )
    }

    public static func listContinuationIndent(
        in source: String,
        nodeID: Int
    ) -> Int? {
        let lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID) else { return nil }
        return listContinuationIndent(in: lines[nodeID])
    }

    public static func isListNode(
        in source: String,
        nodeID: Int
    ) -> Bool {
        let lines = source.components(separatedBy: "\n")
        return lines.indices.contains(nodeID) && isListLine(lines[nodeID])
    }

    public static func addSibling(
        in source: String,
        nodeID: Int,
        title: String = "New idea"
    ) -> String? {
        addSiblingWithOutcome(in: source, nodeID: nodeID, title: title)?.source
    }

    /// Adds a sibling using a previously validated Markdown projection when supplied.
    /// The cached nodes and offsets must have been produced from this exact source.
    public static func addSiblingWithOutcome(
        in source: String,
        nodeID: Int,
        title: String = "New idea",
        cachedNodes: [LeafspanMindMapNode]? = nil,
        cachedLineStartOffsets: [Int]? = nil
    ) -> (source: String, nodeID: Int)? {
        let parsed = cachedNodes ?? LeafspanMindMapProjection.nodes(in: source)
        let offsets = cachedLineStartOffsets ?? LeafspanMindMapProjection.lineStartOffsets(in: source)
        guard let position = parsed.firstIndex(where: { $0.id == nodeID }),
              let line = lineAt(nodeID, in: source, lineStartOffsets: offsets) else {
            return nil
        }
        let insertion = subtreeEndLine(
            at: position,
            nodes: parsed,
            lineCount: contentLineCount(in: source, lineStartOffsets: offsets)
        )

        let insertedLine: String
        if let marker = listMarker(in: line) {
            let indent = leadingIndentColumns(in: line)
            insertedLine = String(repeating: " ", count: indent) + marker.newItemPrefix + title
        } else {
            guard let level = headingLevel(in: line) else { return nil }
            let leading = String(line.prefix(while: \.isWhitespace))
            insertedLine = leading + String(repeating: "#", count: level) + " " + title
        }
        guard let updated = insertingLine(
            insertedLine,
            at: insertion,
            in: source,
            lineStartOffsets: offsets
        ) else {
            return nil
        }
        return (updated, insertion)
    }

    public static func addChild(
        in source: String,
        parentID: Int,
        title: String = "New idea"
    ) -> String? {
        addChildWithOutcome(in: source, parentID: parentID, title: title)?.source
    }

    /// Adds a child without reparsing or splitting the whole document when the
    /// caller already owns a projection for this exact Markdown source.
    public static func addChildWithOutcome(
        in source: String,
        parentID: Int,
        title: String = "New idea",
        cachedNodes: [LeafspanMindMapNode]? = nil,
        cachedLineStartOffsets: [Int]? = nil
    ) -> (source: String, nodeID: Int)? {
        let parsed = cachedNodes ?? LeafspanMindMapProjection.nodes(in: source)
        let offsets = cachedLineStartOffsets ?? LeafspanMindMapProjection.lineStartOffsets(in: source)
        guard let position = parsed.firstIndex(where: { $0.id == parentID }),
              let parentLine = lineAt(parentID, in: source, lineStartOffsets: offsets) else {
            return nil
        }

        let parentMarker = listMarker(in: parentLine)
        let isList = parentMarker != nil
        let indent = leadingIndentColumns(in: parentLine)
        let endLine = subtreeEndLine(
            at: position,
            nodes: parsed,
            lineCount: contentLineCount(in: source, lineStartOffsets: offsets)
        )
        let insertion = firstDescendantLine(
            at: position,
            nodes: parsed,
            fallback: endLine
        )

        if isList && !hasSafelyIndentedListContent(
            in: source,
            lineStartOffsets: offsets,
            from: parentID + 1,
            to: insertion,
            baseIndent: indent
        ) {
            return nil
        }

        let childIndent = isList
            ? (listContinuationIndent(in: parentLine) ?? (indent + 2))
            : 0
        let childPrefix = parentMarker?.newItemPrefix ?? "- "
        let insertedLine = String(repeating: " ", count: childIndent) + childPrefix + title
        guard let updated = insertingLine(
            insertedLine,
            at: insertion,
            in: source,
            lineStartOffsets: offsets
        ) else {
            return nil
        }
        return (updated, insertion)
    }

    public static func rename(
        in source: String,
        nodeID: Int,
        to name: String,
        cachedNodes: [LeafspanMindMapNode]? = nil,
        cachedLineStartOffsets: [Int]? = nil
    ) -> String? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty,
              !title.contains("\n"),
              !title.contains("\r") else {
            return nil
        }
        let parsed = cachedNodes ?? LeafspanMindMapProjection.nodes(in: source)
        let offsets = cachedLineStartOffsets ?? LeafspanMindMapProjection.lineStartOffsets(in: source)
        guard parsed.contains(where: { $0.id == nodeID }),
              let line = lineAt(nodeID, in: source, lineStartOffsets: offsets) else {
            return nil
        }

        let lineEnding = line.hasSuffix("\r") ? "\r" : ""
        let contentLine = lineEnding.isEmpty ? line : String(line.dropLast())
        let leadingWhitespace = contentLine.prefix {
            $0 == " " || $0 == "\t"
        }
        let leadingIndent = indentationColumns(
            in: String(leadingWhitespace)
        )
        let trimmed = String(contentLine.dropFirst(leadingWhitespace.count))
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        let prefix: String
        if hashes > 0 {
            prefix = String(repeating: "#", count: hashes) + " "
        } else if let marker = listMarker(in: trimmed) {
            prefix = marker.markdownPrefix
        } else {
            return nil
        }

        let updatedLine = String(repeating: " ", count: leadingIndent)
            + prefix + title + lineEnding
        return replacingLine(
            updatedLine,
            at: nodeID,
            in: source,
            lineStartOffsets: offsets
        )
    }

    public static func deleteLeaf(
        in source: String,
        nodeID: Int
    ) -> String? {
        guard let context = editContext(in: source, nodeID: nodeID),
              canDeleteLeaf(context) else {
            return nil
        }
        var lines = context.lines
        lines.remove(at: nodeID)
        return lines.joined(separator: "\n")
    }

    public static func deleteNodeSubtree(
        in source: String,
        nodeID: Int
    ) -> String? {
        guard let context = editContext(in: source, nodeID: nodeID),
              context.lines.indices.contains(nodeID) else {
            return nil
        }
        if isListLine(context.lines[nodeID]) {
            return deleteListSubtree(in: source, nodeID: nodeID)
        }
        guard headingLevel(in: context.lines[nodeID]) != nil else {
            return nil
        }

        let count = contentLineCount(in: source, lines: context.lines)
        let endLine = subtreeEndLine(
            at: context.position,
            nodes: context.parsed,
            lineCount: count
        )
        let nextNode = context.position + 1 < context.parsed.count
            ? context.parsed[context.position + 1]
            : nil
        let hasDescendants = nextNode.map {
            $0.depth > context.node.depth
        } ?? false
        let attachedContentEnd = nextNode?.id ?? count
        let hasAttachedContent = context.lines[
            (nodeID + 1)..<attachedContentEnd
        ].contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard hasDescendants || hasAttachedContent else {
            return nil
        }

        let remainingNodes = context.parsed.filter {
            !($0.id >= nodeID && $0.id < endLine)
        }
        guard !remainingNodes.isEmpty else { return nil }

        var lines = context.lines
        lines.removeSubrange(nodeID..<endLine)
        return lines.joined(separator: "\n")
    }

    public static func shiftNodeSubtree(
        in source: String,
        nodeID: Int,
        deeper: Bool
    ) -> String? {
        guard let context = editContext(in: source, nodeID: nodeID),
              canShiftNodeSubtree(context, deeper: deeper) else {
            return nil
        }

        var lines = context.lines
        let endLine = shiftSubtreeEndLine(context)

        if isListLine(lines[nodeID]) {
            let currentIndent = leadingIndentColumns(in: lines[nodeID])
            let delta: Int
            if deeper {
                guard context.position > 0,
                      let parent = context.parsed[
                        ..<context.position
                      ].reversed().first(
                        where: { $0.depth <= context.node.depth }
                      ),
                      parent.depth == context.node.depth,
                      isListLine(lines[parent.id]) else {
                    return nil
                }
                let parentIndent = leadingIndentColumns(
                    in: lines[parent.id]
                )
                let childIndent = listContinuationIndent(
                    in: lines[parent.id]
                ) ?? (parentIndent + 2)
                delta = childIndent - currentIndent
            } else {
                guard let parent = context.parsed[
                    ..<context.position
                ].reversed().first(
                    where: { $0.depth < context.node.depth }
                ),
                isListLine(lines[parent.id]) else {
                    return nil
                }
                delta = leadingIndentColumns(
                    in: lines[parent.id]
                ) - currentIndent
            }

            for index in nodeID..<endLine
            where !lines[index].trimmingCharacters(
                in: .whitespaces
            ).isEmpty {
                guard let shifted = shiftingIndentation(
                    in: lines[index],
                    by: delta
                ) else {
                    return nil
                }
                lines[index] = shifted
            }
            return lines.joined(separator: "\n")
        }

        let delta = deeper ? 1 : -1
        for candidate in context.parsed
        where candidate.id >= nodeID && candidate.id < endLine {
            guard let level = headingLevel(in: lines[candidate.id]),
                  let updated = replacingHeadingLevel(
                    in: lines[candidate.id],
                    with: level + delta
                  ) else {
                continue
            }
            lines[candidate.id] = updated
        }
        return lines.joined(separator: "\n")
    }

    public static func moveNodeToAdjacentSibling(
        in source: String,
        nodeID: Int,
        direction: LeafspanMindMapSiblingMoveDirection
    ) -> LeafspanMindMapMoveOutcome? {
        guard let context = editContext(in: source, nodeID: nodeID)
        else { return nil }
        return moveNodeToAdjacentSibling(
            in: source,
            context: context,
            direction: direction
        )
    }

    public static func moveNodeSubtree(
        in source: String,
        nodeID: Int,
        asChildOf targetID: Int
    ) -> String? {
        moveNodeSubtreeWithOutcome(
            in: source,
            nodeID: nodeID,
            asChildOf: targetID
        )?.source
    }

    public static func moveNodeSubtreeWithOutcome(
        in source: String,
        nodeID: Int,
        asChildOf targetID: Int
    ) -> LeafspanMindMapMoveOutcome? {
        moveNodeSubtreeWithOutcome(
            in: source,
            nodeID: nodeID,
            relativeTo: targetID,
            placement: .child
        )
    }

    public static func moveNodeSubtreeWithOutcome(
        in source: String,
        nodeID: Int,
        relativeTo targetID: Int,
        placement: LeafspanMindMapDropPlacement
    ) -> LeafspanMindMapMoveOutcome? {
        guard nodeID != targetID else { return nil }
        let lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID),
              lines.indices.contains(targetID) else {
            return nil
        }
        if isListLine(lines[nodeID]) {
            return moveListSubtreeWithOutcome(
                in: source,
                nodeID: nodeID,
                relativeTo: targetID,
                placement: placement
            )
        }
        return moveHeadingSubtreeWithOutcome(
            in: source,
            nodeID: nodeID,
            relativeTo: targetID,
            placement: placement
        )
    }


    private static func editContext(
        in source: String,
        nodeID: Int
    ) -> EditContext? {
        let parsed = LeafspanMindMapProjection.nodes(in: source)
        guard let position = parsed.firstIndex(
            where: { $0.id == nodeID }
        ) else {
            return nil
        }
        let lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID) else { return nil }
        return .init(
            parsed: parsed,
            position: position,
            node: parsed[position],
            lines: lines
        )
    }

    private static func canShiftNodeSubtree(
        _ context: EditContext,
        deeper: Bool
    ) -> Bool {
        let nodeID = context.node.id
        let endLine = shiftSubtreeEndLine(context)

        if isListLine(context.lines[nodeID]) {
            let indent = leadingIndentColumns(in: context.lines[nodeID])
            guard hasSafelyIndentedListContent(
                context.lines,
                from: nodeID + 1,
                to: endLine,
                baseIndent: indent
            ) else {
                return false
            }

            if deeper {
                guard context.position > 0,
                      let previousStructural = context.parsed[
                        ..<context.position
                      ].reversed().first(
                        where: { $0.depth <= context.node.depth }
                      ) else {
                    return false
                }
                return previousStructural.depth == context.node.depth
                    && isListLine(context.lines[previousStructural.id])
            }

            guard indent >= 2,
                  let parent = context.parsed[
                    ..<context.position
                  ].reversed().first(
                    where: { $0.depth < context.node.depth }
                  ) else {
                return false
            }
            return isListLine(context.lines[parent.id])
        }

        guard let level = headingLevel(in: context.lines[nodeID])
        else { return false }
        let delta = deeper ? 1 : -1
        for candidate in context.parsed
        where candidate.id >= nodeID && candidate.id < endLine {
            guard let candidateLevel = headingLevel(
                in: context.lines[candidate.id]
            ) else {
                continue
            }
            guard (1...6).contains(candidateLevel + delta)
            else { return false }
        }

        if deeper {
            guard context.position > 0,
                  let previousStructural = context.parsed[
                    ..<context.position
                  ].reversed().first(
                    where: { $0.depth <= context.node.depth }
                  ),
                  previousStructural.depth == context.node.depth,
                  headingLevel(
                    in: context.lines[previousStructural.id]
                  ) != nil else {
                return false
            }
            return true
        }
        return level > 1
    }

    private static func canDeleteLeaf(
        _ context: EditContext
    ) -> Bool {
        if context.position + 1 < context.parsed.count,
           context.parsed[context.position + 1].depth
            > context.node.depth {
            return false
        }

        let nodeID = context.node.id
        guard isListLine(context.lines[nodeID])
                || context.parsed.count > 1 else {
            return false
        }
        let nextNode = context.position + 1 < context.parsed.count
            ? context.parsed[context.position + 1].id
            : context.lines.count
        return !context.lines[
            (nodeID + 1)..<nextNode
        ].contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private static func adjacentSiblingID(
        in context: EditContext,
        direction: LeafspanMindMapSiblingMoveDirection
    ) -> Int? {
        let parentIDs = LeafspanMindMapProjection.parentByID(
            in: context.parsed
        )
        let currentIsList = isListLine(
            context.lines[context.node.id]
        )
        let siblings = context.parsed.filter {
            parentIDs[$0.id] == parentIDs[context.node.id]
                && isListLine(context.lines[$0.id]) == currentIsList
        }
        guard let index = siblings.firstIndex(
            where: { $0.id == context.node.id }
        ) else {
            return nil
        }

        let adjacentIndex = direction == .up
            ? index - 1
            : index + 1
        guard siblings.indices.contains(adjacentIndex)
        else { return nil }
        return siblings[adjacentIndex].id
    }

    private static func moveNodeToAdjacentSibling(
        in source: String,
        context: EditContext,
        direction: LeafspanMindMapSiblingMoveDirection
    ) -> LeafspanMindMapMoveOutcome? {
        guard let targetID = adjacentSiblingID(
            in: context,
            direction: direction
        ) else {
            return nil
        }
        return moveNodeSubtreeWithOutcome(
            in: source,
            nodeID: context.node.id,
            relativeTo: targetID,
            placement: direction == .up ? .before : .after
        )
    }

    private static func deleteListSubtree(
        in source: String,
        nodeID: Int
    ) -> String? {
        let parsed = LeafspanMindMapProjection.nodes(in: source)
        guard let position = parsed.firstIndex(
            where: { $0.id == nodeID }
        ) else {
            return nil
        }
        var lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID),
              isListLine(lines[nodeID]) else {
            return nil
        }

        let count = contentLineCount(in: source, lines: lines)
        let endID = subtreeEndLine(
            at: position,
            nodes: parsed,
            lineCount: count
        )
        let knownNodeIDs = Set(parsed.map(\.id))
        for index in nodeID..<endID {
            let trimmed = lines[index]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard knownNodeIDs.contains(index),
                  isListLine(trimmed) else {
                return nil
            }
        }

        let remainingNodes = parsed.filter {
            !($0.id >= nodeID && $0.id < endID)
        }
        guard !remainingNodes.isEmpty else { return nil }
        lines.removeSubrange(nodeID..<endID)
        return lines.joined(separator: "\n")
    }


    private static func moveListSubtreeWithOutcome(
        in source: String,
        nodeID: Int,
        relativeTo targetID: Int,
        placement: LeafspanMindMapDropPlacement
    ) -> LeafspanMindMapMoveOutcome? {
        guard nodeID != targetID else { return nil }
        let parsed = LeafspanMindMapProjection.nodes(in: source)
        guard let sourcePosition = parsed.firstIndex(
            where: { $0.id == nodeID }
        ),
        let targetPosition = parsed.firstIndex(
            where: { $0.id == targetID }
        ) else {
            return nil
        }

        var lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID),
              lines.indices.contains(targetID),
              let sourceMarker = listMarker(in: lines[nodeID])
        else {
            return nil
        }

        let count = contentLineCount(in: source, lines: lines)
        let sourceEnd = subtreeEndLine(
            at: sourcePosition,
            nodes: parsed,
            lineCount: count
        )
        guard !(nodeID..<sourceEnd).contains(targetID) else {
            return nil
        }

        let sourceIndent = leadingIndentColumns(in: lines[nodeID])
        guard hasSafelyIndentedListContent(
            lines,
            from: nodeID + 1,
            to: sourceEnd,
            baseIndent: sourceIndent
        ) else {
            return nil
        }

        let targetLine = lines[targetID]
        let targetMarker = listMarker(in: targetLine)
        let targetIsList = targetMarker != nil
        let targetIndent = leadingIndentColumns(in: targetLine)
        let targetEnd = subtreeEndLine(
            at: targetPosition,
            nodes: parsed,
            lineCount: count
        )
        let targetFirstChild = firstDescendantLine(
            at: targetPosition,
            nodes: parsed,
            fallback: targetEnd
        )

        let insertionLine: Int
        let desiredIndent: Int
        switch placement {
        case .child:
            if targetIsList {
                guard hasSafelyIndentedListContent(
                    lines,
                    from: targetID + 1,
                    to: targetFirstChild,
                    baseIndent: targetIndent
                ) else {
                    return nil
                }
                desiredIndent = listContinuationIndent(in: targetLine)
                    ?? (targetIndent + 2)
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
                    lines,
                    from: targetID + 1,
                    to: targetEnd,
                    baseIndent: targetIndent
                  ) else {
                return nil
            }
            desiredIndent = targetIndent
            insertionLine = targetEnd
        }

        let delta = desiredIndent - sourceIndent
        var moved = Array(lines[nodeID..<sourceEnd])
        for index in moved.indices
        where !moved[index].trimmingCharacters(in: .whitespaces).isEmpty {
            guard let shifted = shiftingIndentation(
                in: moved[index],
                by: delta
            ) else {
                return nil
            }
            moved[index] = shifted
        }

        if let targetMarker {
            guard let prefix = targetMarker.insertionPrefix(
                for: sourceMarker,
                placement: placement
            ),
            let rewrittenRoot = replacingListMarker(
                in: moved[0],
                with: prefix
            ) else {
                return nil
            }
            moved[0] = rewrittenRoot
        }

        let removedCount = sourceEnd - nodeID
        lines.removeSubrange(nodeID..<sourceEnd)
        let adjustedInsertion = insertionLine > nodeID
            ? insertionLine - removedCount
            : insertionLine
        guard adjustedInsertion >= 0,
              adjustedInsertion <= lines.count else {
            return nil
        }
        lines.insert(contentsOf: moved, at: adjustedInsertion)
        return .init(
            source: lines.joined(separator: "\n"),
            movedNodeID: adjustedInsertion
        )
    }

    private static func moveHeadingSubtreeWithOutcome(
        in source: String,
        nodeID: Int,
        relativeTo targetID: Int,
        placement: LeafspanMindMapDropPlacement
    ) -> LeafspanMindMapMoveOutcome? {
        let parsed = LeafspanMindMapProjection.nodes(in: source)
        guard let sourcePosition = parsed.firstIndex(
            where: { $0.id == nodeID }
        ),
        let targetPosition = parsed.firstIndex(
            where: { $0.id == targetID }
        ) else {
            return nil
        }

        var lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID),
              lines.indices.contains(targetID),
              let sourceLevel = headingLevel(in: lines[nodeID]),
              let targetLevel = headingLevel(in: lines[targetID]) else {
            return nil
        }

        let count = contentLineCount(in: source, lines: lines)
        let sourceEnd = subtreeEndLine(
            at: sourcePosition,
            nodes: parsed,
            lineCount: count
        )
        guard !(nodeID..<sourceEnd).contains(targetID) else {
            return nil
        }
        let targetEnd = subtreeEndLine(
            at: targetPosition,
            nodes: parsed,
            lineCount: count
        )
        let targetFirstChild = firstDescendantLine(
            at: targetPosition,
            nodes: parsed,
            fallback: targetEnd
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
        for candidate in parsed
        where candidate.id >= nodeID && candidate.id < sourceEnd {
            let offset = candidate.id - nodeID
            guard moved.indices.contains(offset),
                  let currentLevel = headingLevel(in: moved[offset]) else {
                continue
            }
            guard let updated = replacingHeadingLevel(
                in: moved[offset],
                with: currentLevel + delta
            ) else {
                return nil
            }
            moved[offset] = updated
        }

        let removedCount = sourceEnd - nodeID
        lines.removeSubrange(nodeID..<sourceEnd)
        let adjustedInsertion = insertionLine > nodeID
            ? insertionLine - removedCount
            : insertionLine
        guard adjustedInsertion >= 0,
              adjustedInsertion <= lines.count else {
            return nil
        }
        lines.insert(contentsOf: moved, at: adjustedInsertion)
        return .init(
            source: lines.joined(separator: "\n"),
            movedNodeID: adjustedInsertion
        )
    }

    private static func contentLineCount(
        in source: String,
        lines: [String]
    ) -> Int {
        lines.count - (source.hasSuffix("\n") ? 1 : 0)
    }

    private static func subtreeEndLine(
        at position: Int,
        nodes parsed: [LeafspanMindMapNode],
        lineCount: Int
    ) -> Int {
        let node = parsed[position]
        return parsed.dropFirst(position + 1)
            .first(where: { $0.depth <= node.depth })?.id
            ?? lineCount
    }

    private static func firstDescendantLine(
        at position: Int,
        nodes parsed: [LeafspanMindMapNode],
        fallback: Int
    ) -> Int {
        let node = parsed[position]
        return parsed.dropFirst(position + 1)
            .first(where: { $0.depth > node.depth })?.id
            ?? fallback
    }

    private static func shiftSubtreeEndLine(
        _ context: EditContext
    ) -> Int {
        guard context.position + 1 < context.parsed.count
        else { return context.lines.count }
        for candidate in context.parsed[
            (context.position + 1)...
        ] where candidate.depth <= context.node.depth {
            return candidate.id
        }
        return context.lines.count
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

    private static func isListLine(_ line: String) -> Bool {
        listMarker(in: line) != nil
    }

    private static func replacingListMarker(
        in line: String,
        with prefix: String
    ) -> String? {
        let leading = line.prefix { $0 == " " || $0 == "\t" }
        let content = line.dropFirst(leading.count)
        guard let marker = listMarker(in: String(content)) else {
            return nil
        }
        return String(leading)
            + prefix
            + content.dropFirst(marker.markdownPrefix.count)
    }


    private static func lineAt(
        _ lineIndex: Int,
        in source: String,
        lineStartOffsets: [Int]
    ) -> String? {
        guard lineStartOffsets.indices.contains(lineIndex) else { return nil }
        let ns = source as NSString
        let start = lineStartOffsets[lineIndex]
        let end = lineIndex + 1 < lineStartOffsets.count
            ? lineStartOffsets[lineIndex + 1] - 1
            : ns.length
        guard start >= 0, end >= start, end <= ns.length else { return nil }
        return ns.substring(with: NSRange(location: start, length: end - start))
    }

    private static func contentLineCount(
        in source: String,
        lineStartOffsets: [Int]
    ) -> Int {
        max(0, lineStartOffsets.count - (source.hasSuffix("\n") ? 1 : 0))
    }

    private static func insertingLine(
        _ line: String,
        at lineIndex: Int,
        in source: String,
        lineStartOffsets: [Int]
    ) -> String? {
        let ns = source as NSString
        guard lineIndex >= 0 else { return nil }
        let offset: Int
        if lineStartOffsets.indices.contains(lineIndex) {
            offset = lineStartOffsets[lineIndex]
        } else if lineIndex == lineStartOffsets.count {
            offset = ns.length
        } else {
            return nil
        }
        guard offset >= 0, offset <= ns.length else { return nil }
        let insertionIndex = String.Index(utf16Offset: offset, in: source)
        let separator = source.contains("\r\n") ? "\r\n" : "\n"
        let appendingAfterUnterminatedLine = lineIndex == lineStartOffsets.count
            && !source.isEmpty
            && !source.hasSuffix("\n")
        let prefix = appendingAfterUnterminatedLine ? separator : ""
        let suffix = appendingAfterUnterminatedLine ? "" : separator
        return String(source[..<insertionIndex])
            + prefix
            + line
            + suffix
            + String(source[insertionIndex...])
    }

    private static func replacingLine(
        _ line: String,
        at lineIndex: Int,
        in source: String,
        lineStartOffsets: [Int]
    ) -> String? {
        guard lineStartOffsets.indices.contains(lineIndex) else { return nil }
        let ns = source as NSString
        let start = lineStartOffsets[lineIndex]
        let end = lineIndex + 1 < lineStartOffsets.count
            ? lineStartOffsets[lineIndex + 1] - 1
            : ns.length
        guard start >= 0, end >= start, end <= ns.length else { return nil }
        return ns.replacingCharacters(
            in: NSRange(location: start, length: end - start),
            with: line
        )
    }

    private static func hasSafelyIndentedListContent(
        in source: String,
        lineStartOffsets: [Int],
        from start: Int,
        to end: Int,
        baseIndent: Int
    ) -> Bool {
        let lineCount = contentLineCount(in: source, lineStartOffsets: lineStartOffsets)
        guard start >= 0, start <= end, end <= lineCount else { return false }
        let continuationIndent = start > 0
            ? (lineAt(start - 1, in: source, lineStartOffsets: lineStartOffsets)
                .flatMap(listContinuationIndent(in:)) ?? (baseIndent + 2))
            : baseIndent + 2
        for index in start..<end {
            guard let line = lineAt(index, in: source, lineStartOffsets: lineStartOffsets) else {
                return false
            }
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                continue
            }
            guard leadingIndentColumns(in: line) >= continuationIndent else {
                return false
            }
        }
        return true
    }

    private static func hasSafelyIndentedListContent(
        _ lines: [String],
        from start: Int,
        to end: Int,
        baseIndent: Int
    ) -> Bool {
        guard start >= 0,
              start <= end,
              end <= lines.count else {
            return false
        }
        let continuationIndent = start > 0
            ? (listContinuationIndent(in: lines[start - 1])
                ?? (baseIndent + 2))
            : baseIndent + 2
        for line in lines[start..<end] {
            if line.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty {
                continue
            }
            let indent = leadingIndentColumns(in: line)
            guard indent >= continuationIndent else {
                return false
            }
        }
        return true
    }

    private static func indentationColumns(
        in whitespace: String,
        startingAt initial: Int = 0
    ) -> Int {
        var column = initial
        for character in whitespace {
            column += character == "\t"
                ? 4 - column % 4
                : 1
        }
        return column
    }

    private static func leadingIndentColumns(
        in line: String
    ) -> Int {
        indentationColumns(
            in: String(
                line.prefix(while: {
                    $0 == " " || $0 == "\t"
                })
            )
        )
    }

    private static func shiftingIndentation(
        in line: String,
        by delta: Int
    ) -> String? {
        let leading = line.prefix {
            $0 == " " || $0 == "\t"
        }
        let currentIndent = indentationColumns(
            in: String(leading)
        )
        let nextIndent = currentIndent + delta
        guard nextIndent >= 0 else { return nil }
        return String(repeating: " ", count: nextIndent)
            + line.dropFirst(leading.count)
    }

    private static func listContinuationIndent(
        in line: String
    ) -> Int? {
        let leading = line.prefix {
            $0 == " " || $0 == "\t"
        }
        let baseIndent = indentationColumns(
            in: String(leading)
        )
        guard listMarker(in: line) != nil else {
            return nil
        }
        let content = line.dropFirst(leading.count)
        let markerWidth = content.prefix(
            while: { !$0.isWhitespace }
        ).count
        let markerEnd = baseIndent + markerWidth
        let padding = content.dropFirst(markerWidth)
            .prefix(while: {
                $0 == " " || $0 == "\t"
            })
        return max(
            markerEnd + 1,
            indentationColumns(
                in: String(padding),
                startingAt: markerEnd
            )
        )
    }

    private static func atxHeading(
        in line: String
    ) -> (level: Int, title: String)? {
        let trimmed = line.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let level = trimmed.prefix(
            while: { $0 == "#" }
        ).count
        guard (1...6).contains(level) else {
            return nil
        }
        let content = trimmed.dropFirst(level)
        guard content.first == " "
                || content.first == "\t" else {
            return nil
        }

        let rawTitle = String(
            content.drop(while: {
                $0 == " " || $0 == "\t"
            })
        )
        let closingCount = rawTitle.reversed()
            .prefix { $0 == "#" }
            .count
        if closingCount > 0 {
            let beforeClosing = String(
                rawTitle.dropLast(closingCount)
            )
            if beforeClosing.isEmpty
                || beforeClosing.last == " "
                || beforeClosing.last == "\t" {
                return (
                    level,
                    beforeClosing.trimmingCharacters(
                        in: .whitespaces
                    )
                )
            }
        }
        return (level, rawTitle)
    }

    private static func headingLevel(in line: String) -> Int? {
        atxHeading(in: line)?.level
    }

    private static func replacingHeadingLevel(
        in line: String,
        with level: Int
    ) -> String? {
        guard (1...6).contains(level) else {
            return nil
        }
        let leading = String(
            line.prefix(while: \.isWhitespace)
        )
        let content = line.dropFirst(leading.count)
        let current = content.prefix(
            while: { $0 == "#" }
        ).count
        let separator = content.dropFirst(current).first
        guard (1...6).contains(current),
              separator == " "
                || separator == "\t" else {
            return nil
        }
        return leading
            + String(repeating: "#", count: level)
            + String(content.dropFirst(current))
    }
}
