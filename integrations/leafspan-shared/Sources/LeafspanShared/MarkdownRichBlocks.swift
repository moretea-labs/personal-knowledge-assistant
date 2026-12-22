import Foundation

public struct LeafspanMarkdownRichBlock: Equatable, Sendable, Identifiable {
    public let id: Int
    public let kind: LeafspanRichBlockKind
    public let source: String

    public init(id: Int, kind: LeafspanRichBlockKind, source: String) {
        self.id = id
        self.kind = kind
        self.source = source
    }
}

public enum LeafspanMarkdownRenderSegment: Equatable, Sendable, Identifiable {
    case markdown(id: Int, source: String)
    case rich(LeafspanMarkdownRichBlock)

    public var id: Int {
        switch self {
        case .markdown(let id, _): id
        case .rich(let block): block.id
        }
    }
}

public struct LeafspanPreviewCodeFence: Sendable {
    public let marker: Character
    public let length: Int
    public let language: String
    public let infoIsEmpty: Bool

    public static func splitLFStrippingCR(_ text: String) -> [String] {
        text.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map { slice in
            let trimmed = slice.last == 0x0D ? slice.dropLast() : slice[...]
            return String(decoding: trimmed, as: UTF8.self)
        }
    }

    public static func splitLinesNormalized(_ text: String) -> [String] {
        if text.utf8.contains(0x0D) {
            let normalized = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            return splitLFStrippingCR(normalized)
        }
        return splitLFStrippingCR(text)
    }

    public static func frontmatterBodyStartIndex(in lines: [String], maxLines: Int = 202) -> Int {
        guard let first = lines.first else { return 0 }
        let strippedFirst = first.hasPrefix("\u{FEFF}") ? String(first.dropFirst()) : first
        guard strippedFirst.trimmingCharacters(in: .whitespaces) == "---" else { return 0 }
        let limit = min(lines.count, maxLines)
        for idx in 1..<limit {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                return idx + 1
            }
        }
        return 0
    }

    public static func parse(_ line: String) -> LeafspanPreviewCodeFence? {
        var leadingSpaces = 0
        var idx = line.startIndex
        while idx < line.endIndex, line[idx] == " " {
            leadingSpaces += 1
            idx = line.index(after: idx)
        }
        guard leadingSpaces <= 3 else { return nil }
        let trimmed = line[idx...]
        guard let marker = trimmed.first, marker == "`" || marker == "~" else { return nil }
        let length = trimmed.prefix { $0 == marker }.count
        guard length >= 3 else { return nil }
        let rest = trimmed.dropFirst(length).trimmingCharacters(in: .whitespaces)
        // CommonMark §4.5: backtick code-fence info strings cannot contain backticks.
        if marker == "`", rest.contains("`") { return nil }
        let language = rest.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        return LeafspanPreviewCodeFence(
            marker: marker,
            length: length,
            language: language,
            infoIsEmpty: rest.isEmpty
        )
    }

    public func isClosed(by line: String) -> Bool {
        guard let candidate = Self.parse(line) else { return false }
        return candidate.marker == marker && candidate.length >= length && candidate.infoIsEmpty
    }
}

enum LeafspanMarkdownCursorContext {
    static func backtickRun(in text: String, from start: String.Index) -> (end: String.Index, count: Int) {
        var cursor = start
        var count = 0
        while cursor < text.endIndex, text[cursor] == "`" {
            count += 1
            cursor = text.index(after: cursor)
        }
        return (cursor, count)
    }

    static func isInsideInlineCodeSpan(in linePrefix: String) -> Bool {
        var activeCodeTicks: Int?
        var index = linePrefix.startIndex

        while index < linePrefix.endIndex {
            let ch = linePrefix[index]
            if let ticks = activeCodeTicks {
                if ch == "`" {
                    let (runEnd, runCount) = backtickRun(in: linePrefix, from: index)
                    if runCount == ticks {
                        activeCodeTicks = nil
                    }
                    index = runEnd
                    continue
                }
                index = linePrefix.index(after: index)
                continue
            }

            if ch == "\\" {
                let next = linePrefix.index(after: index)
                if next < linePrefix.endIndex {
                    let escaped = linePrefix[next]
                    if escaped == "`" || escaped == "\\" {
                        index = linePrefix.index(after: next)
                        continue
                    }
                }
            }

            if ch == "`" {
                let (runEnd, runCount) = backtickRun(in: linePrefix, from: index)
                activeCodeTicks = runCount
                index = runEnd
                continue
            }

            index = linePrefix.index(after: index)
        }

        return activeCodeTicks != nil
    }

    static func isCaretInFrontmatterOrCodeFence(
        in ns: NSString,
        caretUTF16Offset: Int,
        currentLineStartUTF16: Int,
        currentLinePrefix: String
    ) -> Bool {
        if LeafspanPreviewCodeFence.parse(currentLinePrefix) != nil {
            return true
        }

        var cursor = 0
        if let frontmatterEnd = frontmatterEndUTF16(in: ns) {
            if currentLineStartUTF16 < frontmatterEnd {
                return true
            }
            cursor = frontmatterEnd
        }

        var activeFence: LeafspanPreviewCodeFence?
        while cursor < currentLineStartUTF16 {
            let lineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let line = strippedTrailingNewlines(ns.substring(with: lineRange))
            if let current = activeFence {
                if current.isClosed(by: line) {
                    activeFence = nil
                }
            } else if let opening = LeafspanPreviewCodeFence.parse(line) {
                activeFence = opening
            }
            let next = NSMaxRange(lineRange)
            if next <= cursor { break }
            cursor = next
        }

        return activeFence != nil
    }

    /// Returns the UTF-16 start offset of every line up to `endOffset` that lies
    /// inside YAML frontmatter or a CommonMark fenced code block (including fence delimiters).
    static func protectedLineStartsUTF16(
        in ns: NSString,
        upToUTF16 endOffset: Int
    ) -> Set<Int> {
        let clampedEnd = min(max(0, endOffset), ns.length)
        guard clampedEnd > 0 else { return [] }

        var protectedStarts: Set<Int> = []
        let frontmatterEnd = frontmatterEndUTF16(in: ns) ?? 0
        var cursor = 0
        var activeFence: LeafspanPreviewCodeFence?

        while cursor < clampedEnd && cursor < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            if lineRange.location < frontmatterEnd {
                protectedStarts.insert(lineRange.location)
            } else {
                let line = strippedTrailingNewlines(ns.substring(with: lineRange))
                if let current = activeFence {
                    protectedStarts.insert(lineRange.location)
                    if current.isClosed(by: line) {
                        activeFence = nil
                    }
                } else if let opening = LeafspanPreviewCodeFence.parse(line) {
                    protectedStarts.insert(lineRange.location)
                    activeFence = opening
                }
            }
            let next = NSMaxRange(lineRange)
            if next <= cursor { break }
            cursor = next
        }

        return protectedStarts
    }

    private static func frontmatterEndUTF16(in ns: NSString) -> Int? {
        guard ns.length >= 3 else { return nil }
        let firstRange = ns.lineRange(for: NSRange(location: 0, length: 0))
        var firstLine = strippedTrailingNewlines(ns.substring(with: firstRange))
        if firstLine.hasPrefix("\u{FEFF}") {
            firstLine.removeFirst()
        }
        guard firstLine.trimmingCharacters(in: .whitespaces) == "---" else { return nil }

        var cursor = NSMaxRange(firstRange)
        var lineCount = 1
        while cursor < ns.length, lineCount < 202 {
            let lineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let trimmed = strippedTrailingNewlines(ns.substring(with: lineRange))
                .trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                return NSMaxRange(lineRange)
            }
            let next = NSMaxRange(lineRange)
            if next <= cursor { break }
            cursor = next
            lineCount += 1
        }
        return nil
    }

    private static func strippedTrailingNewlines(_ line: String) -> String {
        var result = line
        while let last = result.last, last == "\n" || last == "\r" || last == "\r\n" {
            result.removeLast()
        }
        return result
    }
}

public enum LeafspanMarkdownRichBlockParser {
    public static func segments(in markdown: String) -> [LeafspanMarkdownRenderSegment] {
        let lines = LeafspanPreviewCodeFence.splitLinesNormalized(markdown)

        var segments: [LeafspanMarkdownRenderSegment] = []
        var markdownBuffer: [String] = []
        var nextID = 0
        var index = 0

        let bodyStartIndex = LeafspanPreviewCodeFence.frontmatterBodyStartIndex(in: lines)
        if bodyStartIndex > 0 {
            markdownBuffer.append(contentsOf: lines[0..<bodyStartIndex])
            index = bodyStartIndex
        }

        func flushMarkdown() {
            guard !markdownBuffer.isEmpty else { return }
            let value = markdownBuffer.joined(separator: "\n")
            if !value.isEmpty {
                segments.append(.markdown(id: nextID, source: value))
                nextID += 1
            }
            markdownBuffer.removeAll(keepingCapacity: true)
        }

        while index < lines.count {
            let line = lines[index]
            guard let fence = LeafspanPreviewCodeFence.parse(line) else {
                markdownBuffer.append(line)
                index += 1
                continue
            }

            let closingIndex = findClosingFenceIndex(in: lines, startingAt: index + 1, matching: fence)
            guard let kind = LeafspanRichBlockKind.detect(language: fence.language),
                  let closingIndex else {
                let endIndex = closingIndex ?? (lines.count - 1)
                markdownBuffer.append(contentsOf: lines[index...endIndex])
                index = endIndex + 1
                continue
            }

            flushMarkdown()
            let body = lines[(index + 1)..<closingIndex].joined(separator: "\n")
            segments.append(.rich(.init(id: nextID, kind: kind, source: body)))
            nextID += 1
            index = closingIndex + 1
        }

        flushMarkdown()
        return segments
    }

    private static func findClosingFenceIndex(
        in lines: [String],
        startingAt start: Int,
        matching fence: LeafspanPreviewCodeFence
    ) -> Int? {
        var cursor = start
        while cursor < lines.count {
            if fence.isClosed(by: lines[cursor]) {
                return cursor
            }
            cursor += 1
        }
        return nil
    }
}
