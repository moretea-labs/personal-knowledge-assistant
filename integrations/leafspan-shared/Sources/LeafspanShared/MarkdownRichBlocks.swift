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

public enum LeafspanMarkdownRichBlockParser {
    public static func segments(in markdown: String) -> [LeafspanMarkdownRenderSegment] {
        let lines = LeafspanPreviewCodeFence.splitLFStrippingCR(markdown)

        var segments: [LeafspanMarkdownRenderSegment] = []
        var markdownBuffer: [String] = []
        var nextID = 0
        var index = 0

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
