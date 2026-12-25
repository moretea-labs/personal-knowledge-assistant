import Foundation

public enum LeafspanMindMapEditing {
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
        if LeafspanMindMapLineSupport.endsWithLineBreak(source) {
            return source + separator + map
        }
        return source + separator + separator + map
    }

    public static func actionAvailability(
        in source: String,
        nodeID: Int
    ) -> LeafspanMindMapActionAvailability {
        guard let context = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: nodeID) else {
            return .init(
                canMoveUp: false,
                canMoveDown: false,
                canPromote: false,
                canDemote: false,
                canDeleteLeaf: false
            )
        }
        return .init(
            canMoveUp: LeafspanMindMapSubtreeOperations.moveNodeToAdjacentSibling(
                in: source, context: context, direction: .up
            ) != nil,
            canMoveDown: LeafspanMindMapSubtreeOperations.moveNodeToAdjacentSibling(
                in: source, context: context, direction: .down
            ) != nil,
            canPromote: LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(context, deeper: false),
            canDemote: LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(context, deeper: true),
            canDeleteLeaf: LeafspanMindMapSubtreeOperations.canDeleteLeaf(context)
        )
    }

    public static func listContinuationIndent(
        in source: String,
        nodeID: Int
    ) -> Int? {
        let lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID) else { return nil }
        return LeafspanMindMapLineSupport.listContinuationIndent(in: lines[nodeID])
    }

    public static func isListNode(
        in source: String,
        nodeID: Int
    ) -> Bool {
        let lines = source.components(separatedBy: "\n")
        return lines.indices.contains(nodeID) && LeafspanMindMapLineSupport.isListLine(lines[nodeID])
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
    private static func validatedSingleLineTitle(_ rawTitle: String) -> String? {
        guard !rawTitle.contains("\n"),
              !rawTitle.contains("\r") else {
            return nil
        }
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func addSiblingWithOutcome(
        in source: String,
        nodeID: Int,
        title: String = "New idea",
        cachedNodes: [LeafspanMindMapNode]? = nil,
        cachedLineStartOffsets: [Int]? = nil
    ) -> (source: String, nodeID: Int)? {
        guard let normalizedTitle = validatedSingleLineTitle(title) else { return nil }
        let parsed = cachedNodes ?? LeafspanMindMapProjection.nodes(in: source)
        let offsets = cachedLineStartOffsets ?? LeafspanMindMapProjection.lineStartOffsets(in: source)
        guard let position = parsed.firstIndex(where: { $0.id == nodeID }),
              let line = LeafspanMindMapLineSupport.lineAt(nodeID, in: source, lineStartOffsets: offsets) else {
            return nil
        }
        let lineCount = LeafspanMindMapLineSupport.contentLineCount(in: source, lineStartOffsets: offsets)
        let subtreeEnd = LeafspanMindMapLineSupport.subtreeEndLine(
            at: position,
            nodes: parsed,
            lineCount: lineCount
        )

        let insertedLine: String
        let insertion: Int
        if let marker = LeafspanMindMapLineSupport.listMarker(in: line) {
            let indent = LeafspanMindMapLineSupport.leadingIndentColumns(in: line)
            insertedLine = String(repeating: " ", count: max(0, indent)) + marker.newItemPrefix + normalizedTitle
            // Stay inside the list: a paragraph or code block that follows the item
            // after a blank line closes the list, so a sibling written after it would
            // attach to the section instead of the item's parent.
            insertion = LeafspanMindMapLineSupport.listItemBlockEnd(
                at: position,
                nodes: parsed,
                lineCount: lineCount,
                lineProvider: { LeafspanMindMapLineSupport.lineAt($0, in: source, lineStartOffsets: offsets) }
            ) ?? subtreeEnd
        } else {
            guard let level = LeafspanMindMapLineSupport.headingLevel(in: line) else { return nil }
            let leading = String(LeafspanMindMapLineSupport.strippingLeadingBOM(line).content.prefix(while: \.isWhitespace))
            insertedLine = leading + String(repeating: "#", count: level) + " " + normalizedTitle
            insertion = subtreeEnd
        }
        guard let updated = LeafspanMindMapLineSupport.insertingLine(
            insertedLine,
            at: insertion,
            in: source,
            lineStartOffsets: offsets
        ),
        LeafspanMindMapLineSupport.insertionPreservesHierarchy(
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
        guard let normalizedTitle = validatedSingleLineTitle(title) else { return nil }
        let parsed = cachedNodes ?? LeafspanMindMapProjection.nodes(in: source)
        let offsets = cachedLineStartOffsets ?? LeafspanMindMapProjection.lineStartOffsets(in: source)
        guard let position = parsed.firstIndex(where: { $0.id == parentID }),
              let parentLine = LeafspanMindMapLineSupport.lineAt(parentID, in: source, lineStartOffsets: offsets) else {
            return nil
        }

        let parentMarker = LeafspanMindMapLineSupport.listMarker(in: parentLine)
        let isList = parentMarker != nil
        let indent = LeafspanMindMapLineSupport.leadingIndentColumns(in: parentLine)
        let lineCount = LeafspanMindMapLineSupport.contentLineCount(in: source, lineStartOffsets: offsets)
        let subtreeEnd = LeafspanMindMapLineSupport.subtreeEndLine(
            at: position,
            nodes: parsed,
            lineCount: lineCount
        )
        let endLine = isList
            ? (LeafspanMindMapLineSupport.listItemBlockEnd(
                at: position,
                nodes: parsed,
                lineCount: lineCount,
                lineProvider: { LeafspanMindMapLineSupport.lineAt($0, in: source, lineStartOffsets: offsets) }
            ) ?? subtreeEnd)
            : subtreeEnd
        let firstChild = LeafspanMindMapLineSupport.firstChildID(at: position, nodes: parsed)
        let insertion = firstChild ?? endLine

        if isList {
            guard insertion >= parentID else { return nil }
            let contentStart = min(parentID + 1, insertion)
            guard LeafspanMindMapLineSupport.hasSafelyIndentedListContent(
                in: source,
                lineStartOffsets: offsets,
                from: contentStart,
                to: insertion,
                baseIndent: indent
            ) else {
                return nil
            }
        }

        // Reuse the first existing list child's exact indentation (Tab or 4-space
        // outlines included) so the new line becomes its sibling instead of adopting it.
        let childLeading: String
        if let firstChild,
           let firstChildLine = LeafspanMindMapLineSupport.lineAt(firstChild, in: source, lineStartOffsets: offsets),
           LeafspanMindMapLineSupport.listMarker(in: firstChildLine) != nil {
            childLeading = String(firstChildLine.prefix(while: {
                $0 == " " || $0 == "\t"
            }))
        } else {
            let childIndent: Int
            if isList {
                if let continuation = LeafspanMindMapLineSupport.listContinuationIndent(in: parentLine) {
                    childIndent = continuation
                } else {
                    let (fallbackIndent, overflow) = indent.addingReportingOverflow(2)
                    guard !overflow, fallbackIndent >= 0 else { return nil }
                    childIndent = fallbackIndent
                }
            } else {
                childIndent = 0
            }
            childLeading = String(repeating: " ", count: max(0, childIndent))
        }
        let childPrefix = parentMarker?.newItemPrefix ?? "- "
        let insertedLine = childLeading + childPrefix + normalizedTitle
        guard let updated = LeafspanMindMapLineSupport.insertingLine(
            insertedLine,
            at: insertion,
            in: source,
            lineStartOffsets: offsets
        ),
        LeafspanMindMapLineSupport.insertionPreservesHierarchy(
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
        guard let title = validatedSingleLineTitle(name) else {
            return nil
        }
        let parsed = cachedNodes ?? LeafspanMindMapProjection.nodes(in: source)
        let offsets = cachedLineStartOffsets ?? LeafspanMindMapProjection.lineStartOffsets(in: source)
        guard parsed.contains(where: { $0.id == nodeID }),
              let line = LeafspanMindMapLineSupport.lineAt(nodeID, in: source, lineStartOffsets: offsets) else {
            return nil
        }

        let lineEnding = line.hasSuffix("\r") ? "\r" : ""
        let contentLine = lineEnding.isEmpty ? line : String(line.dropLast())
        let (bom, bodyLine) = LeafspanMindMapLineSupport.strippingLeadingBOM(contentLine)
        let leadingWhitespace = bodyLine.prefix {
            $0 == " " || $0 == "\t"
        }
        let leadingIndent = LeafspanMindMapLineSupport.indentationColumns(
            in: String(leadingWhitespace)
        )
        let trimmed = String(bodyLine.dropFirst(leadingWhitespace.count))
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        let prefix: String
        if hashes > 0 {
            prefix = String(repeating: "#", count: hashes) + " "
        } else if let marker = LeafspanMindMapLineSupport.listMarker(in: trimmed) {
            prefix = marker.markdownPrefix
        } else {
            return nil
        }

        let updatedLine = bom + String(repeating: " ", count: max(0, leadingIndent))
            + prefix + title + lineEnding
        return LeafspanMindMapLineSupport.replacingLine(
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
        guard let context = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: nodeID),
              LeafspanMindMapSubtreeOperations.canDeleteLeaf(context) else {
            return nil
        }
        var lines = context.lines
        let hadBOM = LeafspanMindMapLineSupport.detachLeadingBOM(from: &lines)
        LeafspanMindMapLineSupport.removeLines(nodeID..<(nodeID + 1), from: &lines)
        LeafspanMindMapLineSupport.restoreLeadingBOM(hadBOM, to: &lines)
        return lines.joined(separator: "\n")
    }

    public static func deleteNodeSubtree(
        in source: String,
        nodeID: Int
    ) -> String? {
        guard let context = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: nodeID),
              context.lines.indices.contains(nodeID) else {
            return nil
        }
        if LeafspanMindMapLineSupport.isListLine(context.lines[nodeID]) {
            return LeafspanMindMapSubtreeOperations.deleteListSubtree(in: source, nodeID: nodeID)
        }
        guard LeafspanMindMapLineSupport.headingLevel(in: context.lines[nodeID]) != nil else {
            return nil
        }

        let count = LeafspanMindMapLineSupport.contentLineCount(in: source, lines: context.lines)
        let endLine = LeafspanMindMapLineSupport.subtreeEndLine(
            at: context.position,
            nodes: context.parsed,
            lineCount: count
        )
        guard endLine >= nodeID, endLine <= context.lines.count else {
            return nil
        }
        let nextNode = context.position + 1 < context.parsed.count
            ? context.parsed[context.position + 1]
            : nil
        let hasDescendants = nextNode.map {
            $0.depth > context.node.depth
        } ?? false
        let attachedContentStart = nodeID < context.lines.count ? nodeID + 1 : context.lines.count
        let attachedContentEnd = min(max(nextNode?.id ?? count, attachedContentStart), context.lines.count)
        let hasAttachedContent = context.lines[
            attachedContentStart..<attachedContentEnd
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
        let clampedEnd = min(max(endLine, nodeID), lines.count)
        let hadBOM = LeafspanMindMapLineSupport.detachLeadingBOM(from: &lines)
        LeafspanMindMapLineSupport.removeLines(nodeID..<clampedEnd, from: &lines)
        LeafspanMindMapLineSupport.restoreLeadingBOM(hadBOM, to: &lines)
        return lines.joined(separator: "\n")
    }

    public static func shiftNodeSubtree(
        in source: String,
        nodeID: Int,
        deeper: Bool
    ) -> String? {
        guard let context = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: nodeID),
              LeafspanMindMapSubtreeOperations.canShiftNodeSubtree(context, deeper: deeper) else {
            return nil
        }

        var lines = context.lines
        guard lines.indices.contains(nodeID) else { return nil }
        let endLine = min(max(LeafspanMindMapLineSupport.shiftSubtreeEndLine(context), nodeID), lines.count)

        if LeafspanMindMapLineSupport.isListLine(lines[nodeID]) {
            let currentIndent = LeafspanMindMapLineSupport.leadingIndentColumns(in: lines[nodeID])
            let delta: Int
            if deeper {
                guard context.position > 0,
                      let parent = context.parsed[
                        ..<context.position
                      ].reversed().first(
                        where: { $0.depth <= context.node.depth }
                      ),
                      parent.depth == context.node.depth,
                      lines.indices.contains(parent.id),
                      LeafspanMindMapLineSupport.isListLine(lines[parent.id]) else {
                    return nil
                }
                let parentIndent = LeafspanMindMapLineSupport.leadingIndentColumns(
                    in: lines[parent.id]
                )
                let childIndent: Int
                if let continuation = LeafspanMindMapLineSupport.listContinuationIndent(
                    in: lines[parent.id]
                ) {
                    childIndent = continuation
                } else {
                    let (fallbackIndent, overflow) = parentIndent.addingReportingOverflow(2)
                    guard !overflow else { return nil }
                    childIndent = fallbackIndent
                }
                let (computedDelta, deltaOverflow) = childIndent.subtractingReportingOverflow(currentIndent)
                guard !deltaOverflow else { return nil }
                delta = computedDelta
            } else {
                guard let parent = context.parsed[
                    ..<context.position
                ].reversed().first(
                    where: { $0.depth < context.node.depth }
                ),
                lines.indices.contains(parent.id),
                LeafspanMindMapLineSupport.isListLine(lines[parent.id]) else {
                    return nil
                }
                let parentIndent = LeafspanMindMapLineSupport.leadingIndentColumns(
                    in: lines[parent.id]
                )
                let (computedDelta, deltaOverflow) = parentIndent.subtractingReportingOverflow(currentIndent)
                guard !deltaOverflow else { return nil }
                delta = computedDelta
            }

            for index in nodeID..<endLine
            where !lines[index].trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty {
                guard let shifted = LeafspanMindMapLineSupport.shiftingIndentation(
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
        where candidate.id >= nodeID && candidate.id < endLine && lines.indices.contains(candidate.id) {
            guard let level = LeafspanMindMapLineSupport.headingLevel(in: lines[candidate.id]) else {
                continue
            }
            let (shiftedLevel, overflow) = level.addingReportingOverflow(delta)
            guard !overflow,
                  let updated = LeafspanMindMapLineSupport.replacingHeadingLevel(
                    in: lines[candidate.id],
                    with: shiftedLevel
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
        guard let context = LeafspanMindMapSubtreeOperations.editContext(in: source, nodeID: nodeID)
        else { return nil }
        return LeafspanMindMapSubtreeOperations.moveNodeToAdjacentSibling(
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
        if LeafspanMindMapLineSupport.isListLine(lines[nodeID]) {
            return LeafspanMindMapSubtreeOperations.moveListSubtreeWithOutcome(
                in: source,
                nodeID: nodeID,
                relativeTo: targetID,
                placement: placement
            )
        }
        return LeafspanMindMapSubtreeOperations.moveHeadingSubtreeWithOutcome(
            in: source,
            nodeID: nodeID,
            relativeTo: targetID,
            placement: placement
        )
    }


}
