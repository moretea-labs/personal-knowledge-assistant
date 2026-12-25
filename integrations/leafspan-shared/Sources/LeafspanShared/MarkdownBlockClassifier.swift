import Foundation

/// Canonical block-code classifier shared by Markdown editing, outline and rendering semantics.
/// It follows the same fence/list-relative indentation rules on macOS and iPadOS.
public enum LeafspanMarkdownBlockClassifier {
    private struct StructuralNode {
        let id: Int
        let depth: Int
    }

    private struct MarkdownFence {
        let marker: Character
        let length: Int
        let baseIndent: Int
    }

    private enum ListMarker {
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

    public static func blockCodeLineFlags(
        in markdown: String,
        baseIndent: Int = 0,
        nodes suppliedNodes: [LeafspanMindMapNode]? = nil
    ) -> [Bool] {
        guard !Task.isCancelled else { return [] }
        let lines = markdown.utf8
            .split(separator: 0x0A, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        var lineIndents = [Int]()
        lineIndents.reserveCapacity(lines.count)
        for line in lines {
            lineIndents.append(leadingIndentColumns(in: line))
        }
        let bodyStartLineIndex = baseIndent == 0 ? LeafspanLiveFrontmatterSummary.bodyStartLineIndex(in: markdown) : 0
        let parsedNodes = suppliedNodes.map {
            $0.map { StructuralNode(id: $0.id, depth: $0.depth) }
        } ?? structuralNodes(in: lines, lineIndents: lineIndents, baseIndent: baseIndent, startLineIndex: bodyStartLineIndex)
        guard !Task.isCancelled else { return [] }

        var nodeCursor = 0
        var listIndentStack: [(contentIndent: Int, depth: Int)] = []
        var activeFence: MarkdownFence?
        var flags = Array(repeating: false, count: lines.count)

        for (lineIndex, rawLine) in lines.enumerated() {
            if lineIndex.isMultiple(of: 128), Task.isCancelled { return [] }
            if lineIndex < bodyStartLineIndex { continue }
            let line = (lineIndex == 0 && rawLine.hasPrefix("\u{FEFF}")) ? String(rawLine.dropFirst()) : rawLine
            let indent = (lineIndex == 0 && rawLine.hasPrefix("\u{FEFF}"))
                ? leadingIndentColumns(in: line)
                : lineIndents[lineIndex]
            while nodeCursor < parsedNodes.count && parsedNodes[nodeCursor].id < lineIndex {
                advanceListContext(
                    for: parsedNodes[nodeCursor],
                    in: lines,
                    lineIndents: lineIndents,
                    stack: &listIndentStack
                )
                nodeCursor += 1
            }

            let fenceBaseIndent = listContainerIndent(
                forIndent: indent,
                in: listIndentStack,
                baseIndent: baseIndent
            )
            let opening = (indent >= fenceBaseIndent && indent - fenceBaseIndent <= 3)
                ? openingFence(in: line, indent: indent, baseIndent: fenceBaseIndent)
                : nil
            let closesActiveFence = activeFence.map {
                closesFence(line, indent: indent, matching: $0)
            } ?? false

            let isCode = activeFence != nil
                || opening != nil
                || indent >= fenceBaseIndent + 4
                || listItemStartsWithIndentedCode(line)
            flags[lineIndex] = isCode

            if activeFence != nil {
                if closesActiveFence { activeFence = nil }
            } else if let opening {
                activeFence = opening
            }
        }

        return flags
    }

    private static func popListIndentStack(
        for indent: Int,
        stack: inout [(contentIndent: Int, depth: Int)]
    ) {
        while let parent = stack.last, indent < parent.contentIndent {
            stack.removeLast()
        }
    }

    private static func isPotentialListStart(_ char: Character) -> Bool {
        char == "-" || char == "*" || char == "+" || (char >= "0" && char <= "9")
    }

    private static func appendListNodeIfValid(
        index: Int,
        line: String,
        strippedLeading: Substring,
        indent: Int,
        headingDepth: Int,
        listIndentStack: inout [(contentIndent: Int, depth: Int)],
        into result: inout [StructuralNode]
    ) {
        guard listMarker(in: strippedLeading) != nil, !listItemStartsWithIndentedCode(line) else { return }
        let markerWidth = strippedLeading.prefix(while: { $0 != " " && $0 != "\t" }).count
        let title = strippedLeading.dropFirst(markerWidth).drop(while: { $0 == " " || $0 == "\t" || $0 == "\r" })
        guard !title.isEmpty else { return }
        popListIndentStack(for: indent, stack: &listIndentStack)
        let depth = listIndentStack.last.map { $0.depth + 1 } ?? headingDepth
        result.append(.init(id: index, depth: depth))
        let contentIndent = listContinuationIndent(in: line) ?? (indent + 2)
        listIndentStack.append((contentIndent: contentIndent, depth: depth))
    }

    private static func structuralNodes(
        in lines: [String],
        lineIndents: [Int],
        baseIndent: Int,
        startLineIndex: Int = 0
    ) -> [StructuralNode] {
        guard !Task.isCancelled else { return [] }
        var result: [StructuralNode] = []
        var headingDepth = 0
        var listIndentStack: [(contentIndent: Int, depth: Int)] = []
        var blankLineSinceListItem = false
        var activeFence: MarkdownFence?

        for (index, rawLine) in lines.enumerated() {
            if index.isMultiple(of: 128), Task.isCancelled { return [] }
            if index < startLineIndex { continue }
            let line = (index == 0 && rawLine.hasPrefix("\u{FEFF}")) ? String(rawLine.dropFirst()) : rawLine
            let indent = (index == 0 && rawLine.hasPrefix("\u{FEFF}"))
                ? leadingIndentColumns(in: line)
                : lineIndents[index]
            let strippedLeading = line.drop(while: { $0 == " " || $0 == "\t" || $0 == "\r" })
            if let fence = activeFence {
                if closesFence(line, indent: indent, matching: fence) { activeFence = nil }
                continue
            }
            if strippedLeading.isEmpty {
                if !listIndentStack.isEmpty { blankLineSinceListItem = true }
                continue
            }
            let firstChar = strippedLeading.first!
            if blankLineSinceListItem, listMarker(in: strippedLeading) == nil {
                popListIndentStack(for: indent, stack: &listIndentStack)
            }
            blankLineSinceListItem = false
            let fenceBaseIndent = listContainerIndent(forIndent: indent, in: listIndentStack, baseIndent: baseIndent)
            if (firstChar == "`" || firstChar == "~"),
               let opening = openingFence(in: line, indent: indent, baseIndent: fenceBaseIndent) {
                popListIndentStack(for: indent, stack: &listIndentStack)
                activeFence = opening
                continue
            }
            if indent >= fenceBaseIndent + 4 { continue }
            if firstChar == "#", let heading = atxHeading(in: line) {
                headingDepth = heading.level
                listIndentStack.removeAll(keepingCapacity: true)
                if !heading.title.isEmpty { result.append(.init(id: index, depth: heading.level - 1)) }
                continue
            }
            if isPotentialListStart(firstChar) {
                appendListNodeIfValid(index: index, line: line, strippedLeading: strippedLeading, indent: indent, headingDepth: headingDepth, listIndentStack: &listIndentStack, into: &result)
            }
        }
        return result
    }

    private static func openingFence(
        in line: String,
        indent: Int,
        baseIndent: Int
    ) -> MarkdownFence? {
        guard indent >= baseIndent, indent - baseIndent <= 3 else { return nil }
        guard line.contains("`") || line.contains("~") else { return nil }
        let content = droppingIndentationColumns(from: line, count: baseIndent)
        let trimmed = content.drop(while: { $0 == " " || $0 == "\t" })
        guard let marker = trimmed.first, marker == "`" || marker == "~" else {
            return nil
        }
        let length = trimmed.prefix(while: { $0 == marker }).count
        guard length >= 3 else { return nil }
        if marker == "`", trimmed.dropFirst(length).contains(marker) {
            return nil
        }
        return MarkdownFence(marker: marker, length: length, baseIndent: baseIndent)
    }

    private static func closesFence(
        _ line: String,
        indent: Int,
        matching fence: MarkdownFence
    ) -> Bool {
        guard indent >= fence.baseIndent,
              indent - fence.baseIndent <= 3 else {
            return false
        }
        guard line.contains(fence.marker) else { return false }
        let content = droppingIndentationColumns(from: line, count: fence.baseIndent)
        let trimmed = content.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmed.first == fence.marker else { return false }
        let length = trimmed.prefix(while: { $0 == fence.marker }).count
        guard length >= fence.length else { return false }
        return trimmed.dropFirst(length).allSatisfy(\.isWhitespace)
    }

    private static func listMarker(in line: Substring) -> ListMarker? {
        let content = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let first = content.first else { return nil }

        if first == "-" || first == "*" || first == "+" {
            let bulletSeparator = content.dropFirst().first
            if bulletSeparator == " " || bulletSeparator == "\t" {
                return .bullet(first)
            }
            return nil
        }

        guard first >= "0" && first <= "9" else { return nil }
        let digits = content.prefix { $0 >= "0" && $0 <= "9" }
        let orderedSeparator = content.dropFirst(digits.count + 1).first
        guard (1...9).contains(digits.count),
              let number = Int(digits),
              let delimiter = content.dropFirst(digits.count).first,
              delimiter == "." || delimiter == ")",
              orderedSeparator == " " || orderedSeparator == "\t"
        else {
            return nil
        }

        return .ordered(number: number, delimiter: delimiter)
    }

    private static func listItemStartsWithIndentedCode(_ line: String) -> Bool {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let content = line.dropFirst(leading.count)
        guard let first = content.first,
              first == "-" || first == "*" || first == "+" || (first >= "0" && first <= "9"),
              listMarker(in: content) != nil else { return false }

        let markerWidth = content.prefix(while: { !$0.isWhitespace }).count
        let markerEnd = indentationColumns(in: leading) + markerWidth
        let padding = content.dropFirst(markerWidth)
            .prefix(while: { $0 == " " || $0 == "\t" })
        let itemContent = content.dropFirst(markerWidth + padding.count)
        guard itemContent.contains(where: { !$0.isNewline }) else { return false }

        let paddingEnd = indentationColumns(
            in: padding,
            startingAt: markerEnd
        )
        return paddingEnd - markerEnd > 4
    }

    private static func advanceListContext(
        for node: StructuralNode,
        in lines: [String],
        lineIndents: [Int],
        stack: inout [(contentIndent: Int, depth: Int)]
    ) {
        guard lines.indices.contains(node.id) else { return }
        let rawLine = lines[node.id]
        let isBOM = node.id == 0 && rawLine.hasPrefix("\u{FEFF}")
        let line = isBOM ? String(rawLine.dropFirst()) : rawLine
        if atxHeading(in: line) != nil {
            stack.removeAll(keepingCapacity: true)
            return
        }
        guard listMarker(in: line[...]) != nil else { return }

        let indent = isBOM ? leadingIndentColumns(in: line) : lineIndents[node.id]
        while let parent = stack.last, indent < parent.contentIndent {
            stack.removeLast()
        }
        let contentIndent = listContinuationIndent(in: line) ?? (indent + 2)
        stack.append((contentIndent: contentIndent, depth: node.depth))
    }

    private static func listContainerIndent(
        forIndent indent: Int,
        in stack: [(contentIndent: Int, depth: Int)],
        baseIndent: Int
    ) -> Int {
        stack.last(where: { indent >= $0.contentIndent })?.contentIndent
            ?? baseIndent
    }

    private static func indentationColumns(
        in whitespace: Substring,
        startingAt initial: Int = 0
    ) -> Int {
        var column = initial
        for character in whitespace {
            column += character == "\t" ? 4 - column % 4 : 1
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
        var column = 0
        for byte in line.utf8 {
            if byte == 0x20 {
                column += 1
            } else if byte == 0x09 {
                column += 4 - column % 4
            } else {
                break
            }
        }
        return column
    }

    private static func listContinuationIndent(in line: String) -> Int? {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let baseIndent = indentationColumns(in: leading)
        guard listMarker(in: line[...]) != nil else { return nil }

        let content = line.dropFirst(leading.count)
        let markerWidth = content.prefix(while: { !$0.isWhitespace }).count
        let markerEnd = baseIndent + markerWidth
        let padding = content.dropFirst(markerWidth)
            .prefix(while: { $0 == " " || $0 == "\t" })
        return max(
            markerEnd + 1,
            indentationColumns(in: padding, startingAt: markerEnd)
        )
    }

    private static func atxHeading(
        in line: String
    ) -> (level: Int, title: String)? {
        let leadingSkipped = line.drop(while: { $0 == " " || $0 == "\t" || $0 == "\r" })
        guard leadingSkipped.first == "#" else { return nil }
        let trimmed = leadingSkipped.trimmingCharacters(in: .whitespacesAndNewlines)
        let level = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(level) else { return nil }
        let content = trimmed.dropFirst(level)
        guard content.first == " " || content.first == "\t" else { return nil }

        let rawTitle = String(content.drop(while: { $0 == " " || $0 == "\t" }))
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
}
