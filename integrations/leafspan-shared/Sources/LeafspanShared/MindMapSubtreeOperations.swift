import Foundation

enum LeafspanMindMapSubtreeOperations {
    static func editContext(
        in source: String,
        nodeID: Int
    ) -> LeafspanMindMapLineSupport.EditContext? {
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

    static func canShiftNodeSubtree(
        _ context: LeafspanMindMapLineSupport.EditContext,
        deeper: Bool
    ) -> Bool {
        let nodeID = context.node.id
        guard context.parsed.indices.contains(context.position),
              context.lines.indices.contains(nodeID) else {
            return false
        }
        let endLine = LeafspanMindMapLineSupport.shiftSubtreeEndLine(context)
        guard endLine >= nodeID, endLine <= context.lines.count else {
            return false
        }

        if LeafspanMindMapLineSupport.isListLine(context.lines[nodeID]) {
            let indent = LeafspanMindMapLineSupport.leadingIndentColumns(in: context.lines[nodeID])
            let contentStart = min(nodeID + 1, endLine)
            guard LeafspanMindMapLineSupport.hasSafelyIndentedListContent(
                context.lines,
                from: contentStart,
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
                    && context.lines.indices.contains(previousStructural.id)
                    && LeafspanMindMapLineSupport.isListLine(context.lines[previousStructural.id])
            }

            guard indent >= 2,
                  let parent = context.parsed[
                    ..<context.position
                  ].reversed().first(
                    where: { $0.depth < context.node.depth }
                  ) else {
                return false
            }
            return context.lines.indices.contains(parent.id)
                && LeafspanMindMapLineSupport.isListLine(context.lines[parent.id])
        }

        guard let level = LeafspanMindMapLineSupport.headingLevel(in: context.lines[nodeID])
        else { return false }
        let delta = deeper ? 1 : -1
        for candidate in context.parsed
        where candidate.id >= nodeID && candidate.id < endLine {
            guard context.lines.indices.contains(candidate.id) else {
                return false
            }
            guard let candidateLevel = LeafspanMindMapLineSupport.headingLevel(
                in: context.lines[candidate.id]
            ) else {
                continue
            }
            let (shiftedLevel, overflow) = candidateLevel.addingReportingOverflow(delta)
            guard !overflow, (1...6).contains(shiftedLevel)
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
                  context.lines.indices.contains(previousStructural.id),
                  LeafspanMindMapLineSupport.headingLevel(
                    in: context.lines[previousStructural.id]
                  ) != nil else {
                return false
            }
            return true
        }
        return level > 1
    }

    static func canDeleteLeaf(
        _ context: LeafspanMindMapLineSupport.EditContext
    ) -> Bool {
        guard context.parsed.indices.contains(context.position),
              context.lines.indices.contains(context.node.id) else {
            return false
        }
        if context.position + 1 < context.parsed.count,
           context.parsed[context.position + 1].depth
            > context.node.depth {
            return false
        }

        let nodeID = context.node.id
        guard LeafspanMindMapLineSupport.isListLine(context.lines[nodeID])
                || context.parsed.count > 1 else {
            return false
        }
        let nextNode = context.position + 1 < context.parsed.count
            ? context.parsed[context.position + 1].id
            : context.lines.count
        // A paragraph that follows a list item after a blank line belongs to the
        // enclosing section, not to the item, so it must not block the deletion.
        let attachedEnd = LeafspanMindMapLineSupport.isListLine(context.lines[nodeID])
            ? min(
                nextNode,
                LeafspanMindMapLineSupport.listItemBlockEnd(
                    at: context.position,
                    nodes: context.parsed,
                    lineCount: context.lines.count,
                    lineProvider: { LeafspanMindMapLineSupport.lineAt($0, in: context.lines) }
                ) ?? nextNode
            )
            : nextNode
        let sliceStart = nodeID + 1
        let clampedEnd = min(max(attachedEnd, sliceStart), context.lines.count)
        guard sliceStart <= clampedEnd else { return true }
        return !context.lines[
            sliceStart..<clampedEnd
        ].contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    static func adjacentSiblingID(
        in context: LeafspanMindMapLineSupport.EditContext,
        direction: LeafspanMindMapSiblingMoveDirection
    ) -> Int? {
        guard context.lines.indices.contains(context.node.id) else {
            return nil
        }
        let parentIDs = LeafspanMindMapProjection.parentByID(
            in: context.parsed
        )
        let currentIsList = LeafspanMindMapLineSupport.isListLine(
            context.lines[context.node.id]
        )
        let siblings = context.parsed.filter {
            parentIDs[$0.id] == parentIDs[context.node.id]
                && context.lines.indices.contains($0.id)
                && LeafspanMindMapLineSupport.isListLine(context.lines[$0.id]) == currentIsList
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

    static func moveNodeToAdjacentSibling(
        in source: String,
        context: LeafspanMindMapLineSupport.EditContext,
        direction: LeafspanMindMapSiblingMoveDirection
    ) -> LeafspanMindMapMoveOutcome? {
        guard let targetID = adjacentSiblingID(
            in: context,
            direction: direction
        ) else {
            return nil
        }
        return LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
            in: source,
            nodeID: context.node.id,
            relativeTo: targetID,
            placement: direction == .up ? .before : .after
        )
    }

    static func deleteListSubtree(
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
        let hadBOM = LeafspanMindMapLineSupport.detachLeadingBOM(from: &lines)
        guard lines.indices.contains(nodeID),
              LeafspanMindMapLineSupport.isListLine(lines[nodeID]) else {
            return nil
        }

        let count = LeafspanMindMapLineSupport.contentLineCount(in: source, lines: lines)
        let endID = LeafspanMindMapLineSupport.subtreeEndLine(
            at: position,
            nodes: parsed,
            lineCount: count
        )
        guard endID >= nodeID, endID <= lines.count else { return nil }
        let knownNodeIDs = Set(parsed.map(\.id))
        for index in nodeID..<endID {
            let trimmed = lines[index]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard knownNodeIDs.contains(index),
                  LeafspanMindMapLineSupport.isListLine(trimmed) else {
                return nil
            }
        }

        let remainingNodes = parsed.filter {
            !($0.id >= nodeID && $0.id < endID)
        }
        guard !remainingNodes.isEmpty else { return nil }
        LeafspanMindMapLineSupport.removeLines(nodeID..<endID, from: &lines)
        LeafspanMindMapLineSupport.restoreLeadingBOM(hadBOM, to: &lines)
        return lines.joined(separator: "\n")
    }


    static func moveListSubtreeWithOutcome(
        in source: String,
        nodeID: Int,
        relativeTo targetID: Int,
        placement: LeafspanMindMapDropPlacement
    ) -> LeafspanMindMapMoveOutcome? {
        guard nodeID != targetID else { return nil }
        let parsed = LeafspanMindMapProjection.nodes(in: source)
        guard let sourcePosition = parsed.firstIndex(where: { $0.id == nodeID }),
              let targetPosition = parsed.firstIndex(where: { $0.id == targetID }) else { return nil }

        var lines = source.components(separatedBy: "\n")
        let usesCRLF = source.contains("\r\n")
        let hadBOM = LeafspanMindMapLineSupport.detachLeadingBOM(from: &lines)
        guard lines.indices.contains(nodeID), lines.indices.contains(targetID),
              let sourceMarker = LeafspanMindMapLineSupport.listMarker(in: lines[nodeID]) else { return nil }

        let count = LeafspanMindMapLineSupport.contentLineCount(in: source, lines: lines)
        let sourceSubtreeEnd = LeafspanMindMapLineSupport.subtreeEndLine(at: sourcePosition, nodes: parsed, lineCount: count)
        let sourceEnd = LeafspanMindMapLineSupport.listItemBlockEnd(
            at: sourcePosition, nodes: parsed, lineCount: count, lineProvider: { LeafspanMindMapLineSupport.lineAt($0, in: lines) }
        ) ?? sourceSubtreeEnd
        let sourceIndent = LeafspanMindMapLineSupport.leadingIndentColumns(in: lines[nodeID])
        guard sourceEnd > nodeID,
              sourceEnd <= lines.count,
              !(nodeID..<sourceEnd).contains(targetID),
              LeafspanMindMapLineSupport.hasSafelyIndentedListContent(lines, from: min(nodeID + 1, sourceEnd), to: sourceEnd, baseIndent: sourceIndent),
              let insertion = resolveListMoveInsertion(
                lines: lines, parsed: parsed, targetPosition: targetPosition,
                targetID: targetID, placement: placement, count: count
              ) else { return nil }
        let (indentDelta, indentOverflow) = insertion.desiredIndent.subtractingReportingOverflow(sourceIndent)
        guard !indentOverflow,
              let moved = prepareMovedListLines(
                lines, range: nodeID..<sourceEnd, delta: indentDelta,
                sourceMarker: sourceMarker, targetMarker: insertion.targetMarker, placement: placement
              ) else { return nil }

        let removedCount = sourceEnd - nodeID
        lines.removeSubrange(nodeID..<sourceEnd)
        let adjustedInsertion = insertion.insertionLine > nodeID ? insertion.insertionLine - removedCount : insertion.insertionLine
        guard adjustedInsertion >= 0, adjustedInsertion <= lines.count else { return nil }
        lines.insert(contentsOf: moved, at: adjustedInsertion)
        LeafspanMindMapLineSupport.normalizeCRLFLineArray(&lines, usesCRLF: usesCRLF)
        LeafspanMindMapLineSupport.restoreLeadingBOM(hadBOM, to: &lines)
        let updated = lines.joined(separator: "\n")
        if placement == .child, !LeafspanMindMapLineSupport.moveResultPreservesHierarchy(
            before: parsed, after: updated, lineCount: lines.count,
            movedRange: nodeID..<sourceEnd, insertedAt: adjustedInsertion, targetID: targetID
        ) {
            return nil
        }
        return .init(source: updated, movedNodeID: adjustedInsertion)
    }

    static func resolveListMoveInsertion(
        lines: [String], parsed: [LeafspanMindMapNode], targetPosition: Int,
        targetID: Int, placement: LeafspanMindMapDropPlacement, count: Int
    ) -> (insertionLine: Int, desiredIndent: Int, targetMarker: LeafspanMindMapLineSupport.ListMarker?)? {
        guard lines.indices.contains(targetID),
              parsed.indices.contains(targetPosition),
              count >= 0,
              count <= lines.count else { return nil }
        let targetLine = lines[targetID]
        let targetMarker = LeafspanMindMapLineSupport.listMarker(in: targetLine)
        let targetIsList = targetMarker != nil
        let targetIndent = LeafspanMindMapLineSupport.leadingIndentColumns(in: targetLine)
        let targetSubtreeEnd = LeafspanMindMapLineSupport.subtreeEndLine(at: targetPosition, nodes: parsed, lineCount: count)
        let targetEnd = targetIsList
            ? (LeafspanMindMapLineSupport.listItemBlockEnd(at: targetPosition, nodes: parsed, lineCount: count, lineProvider: { LeafspanMindMapLineSupport.lineAt($0, in: lines) }) ?? targetSubtreeEnd)
            : targetSubtreeEnd
        let targetChildID = LeafspanMindMapLineSupport.firstChildID(at: targetPosition, nodes: parsed)
        let targetFirstChild = targetChildID ?? targetEnd

        switch placement {
        case .child:
            guard targetFirstChild >= targetID,
                  targetFirstChild <= lines.count else { return nil }
            let (contentStart, startOverflow) = targetID.addingReportingOverflow(1)
            guard !startOverflow else { return nil }
            if targetIsList, !LeafspanMindMapLineSupport.hasSafelyIndentedListContent(lines, from: min(contentStart, targetFirstChild), to: targetFirstChild, baseIndent: targetIndent) {
                return nil
            }
            let desiredIndent: Int
            if let targetChildID,
               lines.indices.contains(targetChildID),
               LeafspanMindMapLineSupport.isListLine(lines[targetChildID]) {
                // Match the existing children's actual indentation so the moved
                // branch lands beside them instead of adopting them.
                desiredIndent = LeafspanMindMapLineSupport.leadingIndentColumns(in: lines[targetChildID])
            } else if targetIsList {
                if let continuation = LeafspanMindMapLineSupport.listContinuationIndent(in: targetLine) {
                    desiredIndent = continuation
                } else {
                    let (fallbackIndent, overflow) = targetIndent.addingReportingOverflow(2)
                    guard !overflow else { return nil }
                    desiredIndent = fallbackIndent
                }
            } else {
                desiredIndent = 0
            }
            return (targetFirstChild, desiredIndent, targetMarker)
        case .before:
            guard targetIsList else { return nil }
            return (targetID, targetIndent, targetMarker)
        case .after:
            guard targetIsList,
                  targetEnd >= targetID,
                  targetEnd <= lines.count else { return nil }
            let (afterStart, afterOverflow) = targetID.addingReportingOverflow(1)
            guard !afterOverflow,
                  LeafspanMindMapLineSupport.hasSafelyIndentedListContent(lines, from: min(afterStart, targetEnd), to: targetEnd, baseIndent: targetIndent) else {
                return nil
            }
            return (targetEnd, targetIndent, targetMarker)
        }
    }

    static func prepareMovedListLines(
        _ lines: [String], range: Range<Int>, delta: Int,
        sourceMarker: LeafspanMindMapLineSupport.ListMarker, targetMarker: LeafspanMindMapLineSupport.ListMarker?, placement: LeafspanMindMapDropPlacement
    ) -> [String]? {
        guard !range.isEmpty,
              range.lowerBound >= 0,
              range.upperBound <= lines.count else { return nil }
        var moved = Array(lines[range])
        for index in moved.indices where !moved[index].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let shifted = LeafspanMindMapLineSupport.shiftingIndentation(in: moved[index], by: delta) else { return nil }
            moved[index] = shifted
        }
        if let targetMarker {
            guard let prefix = targetMarker.insertionPrefix(for: sourceMarker, placement: placement),
                  let rewrittenRoot = LeafspanMindMapLineSupport.replacingListMarker(in: moved[0], with: prefix) else { return nil }
            moved[0] = rewrittenRoot
        }
        return moved
    }

    static func moveHeadingSubtreeWithOutcome(
        in source: String,
        nodeID: Int,
        relativeTo targetID: Int,
        placement: LeafspanMindMapDropPlacement
    ) -> LeafspanMindMapMoveOutcome? {
        guard nodeID != targetID else { return nil }
        let parsed = LeafspanMindMapProjection.nodes(in: source)
        guard let sourcePosition = parsed.firstIndex(where: { $0.id == nodeID }),
              let targetPosition = parsed.firstIndex(where: { $0.id == targetID }) else {
            return nil
        }

        var lines = source.components(separatedBy: "\n")
        let usesCRLF = source.contains("\r\n")
        let hadBOM = LeafspanMindMapLineSupport.detachLeadingBOM(from: &lines)
        guard lines.indices.contains(nodeID),
              lines.indices.contains(targetID),
              let sourceLevel = LeafspanMindMapLineSupport.headingLevel(in: lines[nodeID]),
              let targetLevel = LeafspanMindMapLineSupport.headingLevel(in: lines[targetID]) else {
            return nil
        }

        let count = LeafspanMindMapLineSupport.contentLineCount(in: source, lines: lines)
        let sourceEnd = LeafspanMindMapLineSupport.subtreeEndLine(at: sourcePosition, nodes: parsed, lineCount: count)
        guard sourceEnd > nodeID,
              sourceEnd <= lines.count,
              !(nodeID..<sourceEnd).contains(targetID) else { return nil }
        let targetEnd = LeafspanMindMapLineSupport.subtreeEndLine(at: targetPosition, nodes: parsed, lineCount: count)
        guard targetEnd >= targetID, targetEnd <= lines.count else { return nil }

        guard let plan = LeafspanMindMapHeadingMoveSupport.insertionPlan(
            targetID: targetID,
            targetPosition: targetPosition,
            targetLevel: targetLevel,
            targetEnd: targetEnd,
            placement: placement,
            parsed: parsed,
            lines: lines,
            headingLevel: { LeafspanMindMapLineSupport.headingLevel(in: $0) }
        ) else {
            return nil
        }

        let (levelDelta, deltaOverflow) = plan.desiredLevel.subtractingReportingOverflow(sourceLevel)
        guard !deltaOverflow,
              let moved = LeafspanMindMapHeadingMoveSupport.relevelSubtree(
            Array(lines[nodeID..<sourceEnd]),
            parsed: parsed,
            sourceRange: nodeID..<sourceEnd,
            delta: levelDelta,
            headingLevel: { LeafspanMindMapLineSupport.headingLevel(in: $0) },
            replacingHeadingLevel: { LeafspanMindMapLineSupport.replacingHeadingLevel(in: $0, with: $1) }
        ) else {
            return nil
        }

        let removedCount = sourceEnd - nodeID
        lines.removeSubrange(nodeID..<sourceEnd)
        let adjustedInsertion = plan.insertionLine > nodeID
            ? plan.insertionLine - removedCount
            : plan.insertionLine
        guard adjustedInsertion >= 0, adjustedInsertion <= lines.count else { return nil }
        lines.insert(contentsOf: moved, at: adjustedInsertion)
        LeafspanMindMapLineSupport.normalizeCRLFLineArray(&lines, usesCRLF: usesCRLF)
        LeafspanMindMapLineSupport.restoreLeadingBOM(hadBOM, to: &lines)
        let updated = lines.joined(separator: "\n")
        if placement == .child {
            guard LeafspanMindMapLineSupport.moveResultPreservesHierarchy(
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
        return .init(source: updated, movedNodeID: adjustedInsertion)
    }

}
