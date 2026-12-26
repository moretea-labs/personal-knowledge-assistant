import Foundation

enum LeafspanMindMapLineSupport {
    struct EditContext {
        let parsed: [LeafspanMindMapNode]
        let position: Int
        let node: LeafspanMindMapNode
        let lines: [String]
    }

    enum ListMarker: Equatable {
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

    static func contentLineCount(
        in source: String,
        lines: [String]
    ) -> Int {
        max(0, lines.count - (endsWithLineBreak(source) ? 1 : 0))
    }

    /// `"\r\n"` is one grapheme, so `hasSuffix("\n")` misses CRLF line breaks.
    static func endsWithLineBreak(_ source: String) -> Bool {
        source.utf16.last == 0x0A
    }

    /// Removing the final line of an unterminated document also removes the line
    /// break before it; for CRLF that break would otherwise leave a stray "\r".
    static func removeLines(
        _ range: Range<Int>,
        from lines: inout [String]
    ) {
        guard range.lowerBound >= 0, range.upperBound <= lines.count else { return }
        let removesUnterminatedTail = range.upperBound == lines.count
        lines.removeSubrange(range)
        if removesUnterminatedTail,
           range.lowerBound > 0,
           lines[range.lowerBound - 1].hasSuffix("\r") {
            lines[range.lowerBound - 1].removeLast()
        }
    }

    static func subtreeEndLine(
        at position: Int,
        nodes parsed: [LeafspanMindMapNode],
        lineCount: Int
    ) -> Int {
        guard parsed.indices.contains(position) else { return max(0, lineCount) }
        let node = parsed[position]
        return parsed.dropFirst(position + 1)
            .first(where: { $0.depth <= node.depth })?.id
            ?? lineCount
    }

    /// The node's first child is the node immediately after it, and only when it is
    /// deeper; scanning further would cross into a later sibling's subtree.
    static func firstChildID(
        at position: Int,
        nodes parsed: [LeafspanMindMapNode]
    ) -> Int? {
        guard parsed.indices.contains(position),
              position + 1 < parsed.count,
              parsed[position + 1].depth > parsed[position].depth else {
            return nil
        }
        return parsed[position + 1].id
    }

    static func shiftSubtreeEndLine(
        _ context: LeafspanMindMapLineSupport.EditContext
    ) -> Int {
        var structuralEnd = context.lines.count
        guard context.parsed.indices.contains(context.position),
              context.lines.indices.contains(context.node.id) else {
            return structuralEnd
        }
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
    static func listItemBlockEnd(
        at position: Int,
        nodes parsed: [LeafspanMindMapNode],
        lineCount: Int,
        lineProvider: (Int) -> String?
    ) -> Int? {
        guard parsed.indices.contains(position) else { return nil }
        let node = parsed[position]
        guard node.id >= 0,
              lineCount >= 0,
              node.id < lineCount,
              let itemLine = lineProvider(node.id),
              let contentIndent = listContinuationIndent(in: itemLine) else {
            return nil
        }
        let subtreeEnd = subtreeEndLine(
            at: position,
            nodes: parsed,
            lineCount: lineCount
        )
        let (scanStart, scanOverflow) = node.id.addingReportingOverflow(1)
        guard !scanOverflow, subtreeEnd > scanStart, subtreeEnd <= lineCount else { return nil }

        var nestedContentIndents: [Int] = []
        var fence: (marker: Character, length: Int)?
        var sawBlank = false
        var lastContentLine = node.id
        var stopLine: Int?
        for index in scanStart..<subtreeEnd {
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
            let (indentedCodeThreshold, thresholdOverflow) = container.addingReportingOverflow(4)
            if !thresholdOverflow, indent >= indentedCodeThreshold {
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

    static func openingFence(
        in line: String
    ) -> (marker: Character, length: Int)? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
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

    static func closesFence(
        _ line: String,
        marker: Character,
        length: Int
    ) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.first == marker else { return false }
        let count = trimmed.prefix(while: { $0 == marker }).count
        guard count >= length else { return false }
        return trimmed.dropFirst(count).allSatisfy(\.isWhitespace)
    }

    static func lineAt(
        _ lineIndex: Int,
        in lines: [String]
    ) -> String? {
        lines.indices.contains(lineIndex) ? lines[lineIndex] : nil
    }

    /// Verifies a single-line insertion: see `editPreservesHierarchy`.
    static func insertionPreservesHierarchy(
        before oldNodes: [LeafspanMindMapNode],
        after updatedSource: String,
        insertedAt insertion: Int,
        originalLineCount: Int,
        intendedParentID: Int?
    ) -> Bool {
        guard originalLineCount >= 0, insertion >= 0, insertion <= originalLineCount else { return false }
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
    static func moveResultPreservesHierarchy(
        before oldNodes: [LeafspanMindMapNode],
        after updatedSource: String,
        lineCount: Int,
        movedRange: Range<Int>,
        insertedAt insertion: Int,
        targetID: Int
    ) -> Bool {
        guard lineCount >= 0 else { return false }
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
    static func editPreservesHierarchy(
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

    static func strippingLeadingBOM(_ line: String) -> (bom: String, content: String) {
        if line.hasPrefix("\u{FEFF}") {
            return ("\u{FEFF}", String(line.dropFirst()))
        }
        return ("", line)
    }

    static func detachLeadingBOM(from lines: inout [String]) -> Bool {
        guard !lines.isEmpty, lines[0].hasPrefix("\u{FEFF}") else {
            return false
        }
        lines[0].removeFirst()
        return true
    }

    static func restoreLeadingBOM(_ hadBOM: Bool, to lines: inout [String]) {
        guard hadBOM,
              !lines.isEmpty,
              lines.contains(where: { !$0.isEmpty }),
              !lines[0].hasPrefix("\u{FEFF}") else {
            return
        }
        lines[0] = "\u{FEFF}" + lines[0]
    }

    static func normalizeCRLFLineArray(_ lines: inout [String], usesCRLF: Bool) {
        guard usesCRLF, !lines.isEmpty else { return }
        let lastIndex = lines.count - 1
        for index in 0..<lastIndex where !lines[index].hasSuffix("\r") {
            lines[index].append("\r")
        }
        if lines[lastIndex].hasSuffix("\r") {
            lines[lastIndex].removeLast()
        }
    }

    static func listMarker(in line: String) -> ListMarker? {
        let content = strippingLeadingBOM(line).content.drop(while: { $0 == " " || $0 == "\t" })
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

    static func isListLine(_ line: String) -> Bool {
        listMarker(in: line) != nil
    }

    static func replacingListMarker(
        in line: String,
        with prefix: String
    ) -> String? {
        let (bom, body) = strippingLeadingBOM(line)
        let leading = body.prefix { $0 == " " || $0 == "\t" }
        let content = body.dropFirst(leading.count)
        guard let marker = listMarker(in: String(content)) else {
            return nil
        }
        let rawMarkerWidth: Int
        switch marker {
        case .bullet:
            rawMarkerWidth = 2
        case .ordered:
            let digitsCount = content.prefix { $0 >= "0" && $0 <= "9" }.count
            rawMarkerWidth = digitsCount + 2
        }
        return bom
            + String(leading)
            + prefix
            + content.dropFirst(rawMarkerWidth)
    }


    static func lineAt(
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

    static func contentLineCount(
        in source: String,
        lineStartOffsets: [Int]
    ) -> Int {
        max(0, lineStartOffsets.count - (endsWithLineBreak(source) ? 1 : 0))
    }

    static func insertingLine(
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

    static func replacingLine(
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

    static func hasSafelyIndentedListContent(
        in source: String,
        lineStartOffsets: [Int],
        from start: Int,
        to end: Int,
        baseIndent: Int
    ) -> Bool {
        let lineCount = contentLineCount(in: source, lineStartOffsets: lineStartOffsets)
        guard start >= 0, start <= end, end <= lineCount else { return false }
        let (fallbackContinuation, fallbackOverflow) = max(0, baseIndent).addingReportingOverflow(2)
        let safeFallbackContinuation = fallbackOverflow ? Int.max : fallbackContinuation
        let continuationIndent = start > 0
            ? (lineAt(start - 1, in: source, lineStartOffsets: lineStartOffsets)
                .flatMap(listContinuationIndent(in:)) ?? safeFallbackContinuation)
            : safeFallbackContinuation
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

    static func hasSafelyIndentedListContent(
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
        let (fallbackContinuation, fallbackOverflow) = max(0, baseIndent).addingReportingOverflow(2)
        let safeFallbackContinuation = fallbackOverflow ? Int.max : fallbackContinuation
        let continuationIndent = start > 0
            ? (listContinuationIndent(in: lines[start - 1])
                ?? safeFallbackContinuation)
            : safeFallbackContinuation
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

    static func indentationColumns(
        in whitespace: String,
        startingAt initial: Int = 0
    ) -> Int {
        var column = max(0, initial)
        for character in whitespace {
            let step = character == "\t"
                ? 4 - column % 4
                : 1
            let (next, overflow) = column.addingReportingOverflow(step)
            if overflow { return Int.max }
            column = next
        }
        return column
    }

    static func leadingIndentColumns(
        in line: String
    ) -> Int {
        indentationColumns(
            in: String(
                strippingLeadingBOM(line).content.prefix(while: {
                    $0 == " " || $0 == "\t"
                })
            )
        )
    }

    static func shiftingIndentation(
        in line: String,
        by delta: Int
    ) -> String? {
        let (bom, body) = strippingLeadingBOM(line)
        let leading = body.prefix {
            $0 == " " || $0 == "\t"
        }
        let currentIndent = indentationColumns(
            in: String(leading)
        )
        let (nextIndent, overflow) = currentIndent.addingReportingOverflow(delta)
        guard !overflow, nextIndent >= 0 else { return nil }
        return bom
            + String(repeating: " ", count: nextIndent)
            + body.dropFirst(leading.count)
    }

    static func listContinuationIndent(
        in line: String
    ) -> Int? {
        let body = strippingLeadingBOM(line).content
        let leading = body.prefix {
            $0 == " " || $0 == "\t"
        }
        let baseIndent = indentationColumns(
            in: String(leading)
        )
        guard listMarker(in: body) != nil else {
            return nil
        }
        let content = body.dropFirst(leading.count)
        let markerWidth = content.prefix(
            while: { !$0.isWhitespace }
        ).count
        let (markerEnd, endOverflow) = baseIndent.addingReportingOverflow(markerWidth)
        let safeMarkerEnd = endOverflow ? Int.max : markerEnd
        let (minContinuation, minOverflow) = safeMarkerEnd.addingReportingOverflow(1)
        let safeMinContinuation = minOverflow ? Int.max : minContinuation
        let padding = content.dropFirst(markerWidth)
            .prefix(while: {
                $0 == " " || $0 == "\t"
            })
        return max(
            safeMinContinuation,
            indentationColumns(
                in: String(padding),
                startingAt: safeMarkerEnd
            )
        )
    }

    static func atxHeading(
        in line: String
    ) -> (level: Int, title: String)? {
        let trimmed = strippingLeadingBOM(line).content.trimmingCharacters(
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

    static func headingLevel(in line: String) -> Int? {
        atxHeading(in: line)?.level
    }

    static func replacingHeadingLevel(
        in line: String,
        with level: Int
    ) -> String? {
        guard (1...6).contains(level) else {
            return nil
        }
        let (bom, body) = strippingLeadingBOM(line)
        let leading = String(
            body.prefix(while: \.isWhitespace)
        )
        let content = body.dropFirst(leading.count)
        let current = content.prefix(
            while: { $0 == "#" }
        ).count
        let separator = content.dropFirst(current).first
        guard (1...6).contains(current),
              separator == " "
                || separator == "\t" else {
            return nil
        }
        return bom
            + leading
            + String(repeating: "#", count: level)
            + String(content.dropFirst(current))
    }
}
