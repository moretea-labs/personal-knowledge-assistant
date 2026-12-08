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
    case edit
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
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return createMap(title: title)
        }

        // "\r\n" is a single Character, so `hasSuffix("\n")` is false for CRLF
        // documents; compare line breaks by scalar and keep the document's separator.
        let separator = source.contains("\r\n") ? "\r\n" : "\n"
        let map = "# \(title)" + separator
        if source.hasSuffix(separator + separator) {
            return source + map
        }
        if endsWithLineBreak(source) {
            return source + separator + map
        }
        return source + separator + separator + map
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
    /// The edited result is parsed once to confirm the new node's parent.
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
        let lineCount = contentLineCount(in: source, lineStartOffsets: offsets)
        let subtreeEnd = subtreeEndLine(
            at: position,
            nodes: parsed,
            lineCount: lineCount
        )

        let insertedLine: String
        let insertion: Int
        if let marker = listMarker(in: line) {
            let indent = leadingIndentColumns(in: line)
            insertedLine = String(repeating: " ", count: indent) + marker.newItemPrefix + title
            // Stay inside the list: a paragraph or code block that follows the item
            // after a blank line closes the list, so a sibling written after it would
            // attach to the section instead of the item's parent.
            insertion = listItemBlockEnd(
                at: position,
                nodes: parsed,
                lineCount: lineCount,
                lineProvider: { lineAt($0, in: source, lineStartOffsets: offsets) }
            ) ?? subtreeEnd
        } else {
            guard let level = headingLevel(in: line) else { return nil }
            let leading = String(line.prefix(while: \.isWhitespace))
            insertedLine = leading + String(repeating: "#", count: level) + " " + title
            insertion = subtreeEnd
        }
        guard let updated = insertingLine(
            insertedLine,
            at: insertion,
            in: source,
            lineStartOffsets: offsets
        ),
        insertionPreservesHierarchy(
            before: parsed,
            after: updated,
            insertedAt: insertion,
            originalLineCount: offsets.count,
            intendedParentID: LeafspanMindMapProjection.parentByID(in: parsed)[nodeID]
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
    /// caller already owns a projection for this exact Markdown source. The edited
    /// result is parsed once to confirm that no existing node changes parent.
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
        let lineCount = contentLineCount(in: source, lineStartOffsets: offsets)
        let subtreeEnd = subtreeEndLine(
            at: position,
            nodes: parsed,
            lineCount: lineCount
        )
        let endLine = isList
            ? (listItemBlockEnd(
                at: position,
                nodes: parsed,
                lineCount: lineCount,
                lineProvider: { lineAt($0, in: source, lineStartOffsets: offsets) }
            ) ?? subtreeEnd)
            : subtreeEnd
        let firstChild = firstChildID(at: position, nodes: parsed)
        let insertion = firstChild ?? endLine

        if isList && !hasSafelyIndentedListContent(
            in: source,
            lineStartOffsets: offsets,
            from: parentID + 1,
            to: insertion,
            baseIndent: indent
        ) {
            return nil
        }

        // Reuse the first existing list child's exact indentation (Tab or 4-space
        // outlines included) so the new line becomes its sibling instead of adopting it.
        let childLeading: String
        if let firstChild,
           let firstChildLine = lineAt(firstChild, in: source, lineStartOffsets: offsets),
           listMarker(in: firstChildLine) != nil {
            childLeading = String(firstChildLine.prefix(while: {
                $0 == " " || $0 == "\t"
            }))
        } else {
            let childIndent = isList
                ? (listContinuationIndent(in: parentLine) ?? (indent + 2))
                : 0
            childLeading = String(repeating: " ", count: childIndent)
        }
        let childPrefix = parentMarker?.newItemPrefix ?? "- "
        let insertedLine = childLeading + childPrefix + title
        guard let updated = insertingLine(
            insertedLine,
            at: insertion,
            in: source,
            lineStartOffsets: offsets
        ),
        insertionPreservesHierarchy(
            before: parsed,
            after: updated,
            insertedAt: insertion,
            originalLineCount: offsets.count,
            intendedParentID: parentID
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
        removeLines(nodeID..<(nodeID + 1), from: &lines)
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
        removeLines(nodeID..<endLine, from: &lines)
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
        // A paragraph that follows a list item after a blank line belongs to the
        // enclosing section, not to the item, so it must not block the deletion.
        let attachedEnd = isListLine(context.lines[nodeID])
            ? min(
                nextNode,
                listItemBlockEnd(
                    at: context.position,
                    nodes: context.parsed,
                    lineCount: context.lines.count,
                    lineProvider: { lineAt($0, in: context.lines) }
                ) ?? nextNode
            )
            : nextNode
        return !context.lines[
            (nodeID + 1)..<attachedEnd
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
        removeLines(nodeID..<endID, from: &lines)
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
        let sourceSubtreeEnd = subtreeEndLine(
            at: sourcePosition,
            nodes: parsed,
            lineCount: count
        )
        let sourceEnd = listItemBlockEnd(
            at: sourcePosition,
            nodes: parsed,
            lineCount: count,
            lineProvider: { lineAt($0, in: lines) }
        ) ?? sourceSubtreeEnd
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
        let targetSubtreeEnd = subtreeEndLine(
            at: targetPosition,
            nodes: parsed,
            lineCount: count
        )
        let targetEnd = targetIsList
            ? (listItemBlockEnd(
                at: targetPosition,
                nodes: parsed,
                lineCount: count,
                lineProvider: { lineAt($0, in: lines) }
            ) ?? targetSubtreeEnd)
            : targetSubtreeEnd
        let targetChildID = firstChildID(at: targetPosition, nodes: parsed)
        let targetFirstChild = targetChildID ?? targetEnd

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
            }
            if let targetChildID, isListLine(lines[targetChildID]) {
                // Match the existing children's actual indentation so the moved
                // branch lands beside them instead of adopting them.
                desiredIndent = leadingIndentColumns(in: lines[targetChildID])
            } else if targetIsList {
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
        let updated = lines.joined(separator: "\n")
        if placement == .child {
            guard moveResultPreservesHierarchy(
                before: parsed,
                after: updated,
                lineCount: lines.count,
                movedRange: nodeID..<sourceEnd,
                insertedAt: adjustedInsertion,
                targetID: targetID
            ) else {
                return nil
            }
        }
        return .init(
            source: updated,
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

        let insertionLine: Int
        let desiredLevel: Int
        switch placement {
        case .child:
            desiredLevel = targetLevel + 1
            guard desiredLevel <= 6 else { return nil }
            // Keep the target's own list items, body and deeper headings in its
            // section: insert before its first heading child that is not deeper
            // than the moved section, or at the end of the target's subtree.
            let targetDepth = parsed[targetPosition].depth
            insertionLine = parsed[(targetPosition + 1)...]
                .prefix(while: { $0.depth > targetDepth })
                .first(where: { candidate in
                    headingLevel(in: lines[candidate.id])
                        .map { $0 <= desiredLevel } ?? false
                })?.id ?? targetEnd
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
        let updated = lines.joined(separator: "\n")
        if placement == .child {
            guard moveResultPreservesHierarchy(
                before: parsed,
                after: updated,
                lineCount: lines.count,
                movedRange: nodeID..<sourceEnd,
                insertedAt: adjustedInsertion,
                targetID: targetID
            ) else {
                return nil
            }
        }
        return .init(
            source: updated,
            movedNodeID: adjustedInsertion
        )
    }

    private static func contentLineCount(
        in source: String,
        lines: [String]
    ) -> Int {
        lines.count - (endsWithLineBreak(source) ? 1 : 0)
    }

    /// `"\r\n"` is one grapheme, so `hasSuffix("\n")` misses CRLF line breaks.
    private static func endsWithLineBreak(_ source: String) -> Bool {
        source.utf16.last == 0x0A
    }

    /// Removing the final line of an unterminated document also removes the line
    /// break before it; for CRLF that break would otherwise leave a stray "\r".
    private static func removeLines(
        _ range: Range<Int>,
        from lines: inout [String]
    ) {
        let removesUnterminatedTail = range.upperBound == lines.count
        lines.removeSubrange(range)
        if removesUnterminatedTail,
           range.lowerBound > 0,
           lines[range.lowerBound - 1].hasSuffix("\r") {
            lines[range.lowerBound - 1].removeLast()
        }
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

    /// The node's first child is the node immediately after it, and only when it is
    /// deeper; scanning further would cross into a later sibling's subtree.
    private static func firstChildID(
        at position: Int,
        nodes parsed: [LeafspanMindMapNode]
    ) -> Int? {
        guard position + 1 < parsed.count,
              parsed[position + 1].depth > parsed[position].depth else {
            return nil
        }
        return parsed[position + 1].id
    }

    private static func shiftSubtreeEndLine(
        _ context: EditContext
    ) -> Int {
        var structuralEnd = context.lines.count
        if context.position + 1 < context.parsed.count {
            for candidate in context.parsed[
                (context.position + 1)...
            ] where candidate.depth <= context.node.depth {
                structuralEnd = candidate.id
                break
            }
        }
        guard isListLine(context.lines[context.node.id]) else {
            return structuralEnd
        }
        return listItemBlockEnd(
            at: context.position,
            nodes: context.parsed,
            lineCount: context.lines.count,
            lineProvider: { lineAt($0, in: context.lines) }
        ) ?? structuralEnd
    }

    /// Returns the exclusive end of a list item's own Markdown block when content
    /// that does not belong to the item (a paragraph after a blank line, a fence or
    /// heading outside its content column) appears before its next structural
    /// boundary. Trailing blank lines stay outside so edits remain inside the list.
    /// Returns nil when the block runs to the structural subtree end, or when the
    /// scan disagrees with the parsed descendants; callers then keep that end.
    /// The rules mirror `LeafspanMindMapProjection.structuralNodes`.
    private static func listItemBlockEnd(
        at position: Int,
        nodes parsed: [LeafspanMindMapNode],
        lineCount: Int,
        lineProvider: (Int) -> String?
    ) -> Int? {
        let node = parsed[position]
        guard let itemLine = lineProvider(node.id),
              let contentIndent = listContinuationIndent(in: itemLine) else {
            return nil
        }
        let subtreeEnd = subtreeEndLine(
            at: position,
            nodes: parsed,
            lineCount: lineCount
        )
        guard subtreeEnd > node.id + 1 else { return nil }

        var nestedContentIndents: [Int] = []
        var fence: (marker: Character, length: Int)?
        var sawBlank = false
        var lastContentLine = node.id
        var stopLine: Int?
        for index in (node.id + 1)..<subtreeEnd {
            guard let text = lineProvider(index) else { return nil }
            if let open = fence {
                if closesFence(text, marker: open.marker, length: open.length) {
                    fence = nil
                }
                lastContentLine = index
                continue
            }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sawBlank = true
                continue
            }
            let indent = leadingIndentColumns(in: text)
            let isList = isListLine(text)
            if indent < contentIndent {
                // Outside the content column only a lazy paragraph line continues
                // the item; after a blank line any such line closes it.
                if sawBlank
                    || isList
                    || headingLevel(in: text) != nil
                    || openingFence(in: text) != nil {
                    stopLine = index
                    break
                }
                lastContentLine = index
                continue
            }
            if sawBlank && !isList {
                while let last = nestedContentIndents.last, indent < last {
                    nestedContentIndents.removeLast()
                }
            }
            sawBlank = false
            let container = nestedContentIndents.last(where: { indent >= $0 })
                ?? contentIndent
            if indent - container <= 3, let open = openingFence(in: text) {
                while let last = nestedContentIndents.last, indent < last {
                    nestedContentIndents.removeLast()
                }
                fence = open
                lastContentLine = index
                continue
            }
            if indent >= container + 4 {
                lastContentLine = index
                continue
            }
            if headingLevel(in: text) != nil {
                stopLine = index
                break
            }
            if isList, let nestedIndent = listContinuationIndent(in: text) {
                while let last = nestedContentIndents.last, indent < last {
                    nestedContentIndents.removeLast()
                }
                nestedContentIndents.append(nestedIndent)
            }
            lastContentLine = index
        }

        guard let stopLine else { return nil }
        let blockEnd = lastContentLine + 1
        // Every parsed descendant must stay inside the block.
        if let lastDescendant = parsed[(position + 1)...]
            .prefix(while: { $0.depth > node.depth })
            .last,
           lastDescendant.id >= blockEnd {
            return nil
        }
        return blockEnd <= stopLine ? blockEnd : nil
    }

    private static func openingFence(
        in line: String
    ) -> (marker: Character, length: Int)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let marker = trimmed.first,
              marker == "\u{0060}" || marker == "~" else {
            return nil
        }
        let length = trimmed.prefix(while: { $0 == marker }).count
        guard length >= 3 else { return nil }
        if marker == "\u{0060}", trimmed.dropFirst(length).contains(marker) {
            return nil
        }
        return (marker, length)
    }

    private static func closesFence(
        _ line: String,
        marker: Character,
        length: Int
    ) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.first == marker else { return false }
        let count = trimmed.prefix(while: { $0 == marker }).count
        guard count >= length else { return false }
        return trimmed.dropFirst(count).allSatisfy(\.isWhitespace)
    }

    private static func lineAt(
        _ lineIndex: Int,
        in lines: [String]
    ) -> String? {
        lines.indices.contains(lineIndex) ? lines[lineIndex] : nil
    }

    /// Verifies a single-line insertion: see `editPreservesHierarchy`.
    private static func insertionPreservesHierarchy(
        before oldNodes: [LeafspanMindMapNode],
        after updatedSource: String,
        insertedAt insertion: Int,
        originalLineCount: Int,
        intendedParentID: Int?
    ) -> Bool {
        guard insertion >= 0, insertion <= originalLineCount else { return false }
        var lineOrigins: [Int?] = (0..<originalLineCount).map { Optional($0) }
        lineOrigins.insert(nil, at: insertion)
        return editPreservesHierarchy(
            before: oldNodes,
            after: updatedSource,
            lineOrigins: lineOrigins,
            subjectLine: insertion,
            intendedParentID: intendedParentID
        )
    }

    /// Verifies a subtree move made as a child of `targetID`: see `editPreservesHierarchy`.
    private static func moveResultPreservesHierarchy(
        before oldNodes: [LeafspanMindMapNode],
        after updatedSource: String,
        lineCount: Int,
        movedRange: Range<Int>,
        insertedAt insertion: Int,
        targetID: Int
    ) -> Bool {
        var lineOrigins: [Int?] = (0..<lineCount).map { Optional($0) }
        guard movedRange.lowerBound >= 0,
              movedRange.upperBound <= lineOrigins.count else {
            return false
        }
        let movedOrigins = Array(lineOrigins[movedRange])
        lineOrigins.removeSubrange(movedRange)
        guard insertion >= 0, insertion <= lineOrigins.count else { return false }
        lineOrigins.insert(contentsOf: movedOrigins, at: insertion)
        return editPreservesHierarchy(
            before: oldNodes,
            after: updatedSource,
            lineOrigins: lineOrigins,
            subjectLine: insertion,
            intendedParentID: targetID
        )
    }

    /// Re-parses an edited document and checks that the edit kept the outline
    /// intact: every pre-existing node is still a node under the same parent, and
    /// the inserted or moved node at `subjectLine` sits under `intendedParentID`
    /// (a pre-edit node ID; nil means top level). `lineOrigins[i]` is the pre-edit
    /// line index of updated line `i`, or nil for a newly inserted line.
    private static func editPreservesHierarchy(
        before oldNodes: [LeafspanMindMapNode],
        after updatedSource: String,
        lineOrigins: [Int?],
        subjectLine: Int,
        intendedParentID: Int?
    ) -> Bool {
        guard lineOrigins.indices.contains(subjectLine) else { return false }
        let newNodes = LeafspanMindMapProjection.nodes(in: updatedSource)
        let insertedCount = lineOrigins[subjectLine] == nil ? 1 : 0
        guard newNodes.count == oldNodes.count + insertedCount else {
            return false
        }

        var newLineByOldLine: [Int: Int] = [:]
        newLineByOldLine.reserveCapacity(lineOrigins.count)
        for (newLine, origin) in lineOrigins.enumerated() {
            if let origin { newLineByOldLine[origin] = newLine }
        }
        let newIDs = Set(newNodes.map(\.id))
        let oldParents = LeafspanMindMapProjection.parentByID(in: oldNodes)
        let newParents = LeafspanMindMapProjection.parentByID(in: newNodes)

        guard newIDs.contains(subjectLine) else { return false }
        if let intendedParentID {
            guard let mappedParent = newLineByOldLine[intendedParentID],
                  newParents[subjectLine] == mappedParent else {
                return false
            }
        } else if newParents[subjectLine] != nil {
            return false
        }

        for node in oldNodes {
            guard let newID = newLineByOldLine[node.id],
                  newIDs.contains(newID) else {
                return false
            }
            if newID == subjectLine { continue }
            if let oldParentID = oldParents[node.id] {
                guard let mappedParent = newLineByOldLine[oldParentID],
                      newParents[newID] == mappedParent else {
                    return false
                }
            } else if newParents[newID] != nil {
                return false
            }
        }
        return true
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
        max(0, lineStartOffsets.count - (endsWithLineBreak(source) ? 1 : 0))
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
            && !endsWithLineBreak(source)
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
