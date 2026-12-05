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

public enum LeafspanMarkdownRichBlockParser {
    public static func segments(in markdown: String) -> [LeafspanMarkdownRenderSegment] {
        let lines = markdown.split(
            separator: "\n",
            omittingEmptySubsequences: false
        ).map(String.init)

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
            guard let fence = openingFence(in: line),
                  let kind = LeafspanRichBlockKind.detect(
                    language: fence.language
                  ) else {
                markdownBuffer.append(line)
                index += 1
                continue
            }

            var body: [String] = []
            var cursor = index + 1
            var foundClose = false

            while cursor < lines.count {
                if isClosingFence(lines[cursor], matching: fence) {
                    foundClose = true
                    break
                }
                body.append(lines[cursor])
                cursor += 1
            }

            guard foundClose else {
                markdownBuffer.append(line)
                index += 1
                continue
            }

            flushMarkdown()
            segments.append(
                .rich(
                    .init(
                        id: nextID,
                        kind: kind,
                        source: body.joined(separator: "\n")
                    )
                )
            )
            nextID += 1
            index = cursor + 1
        }

        flushMarkdown()
        return segments
    }

    private struct Fence {
        let marker: Character
        let length: Int
        let language: String
    }

    private static func openingFence(in line: String) -> Fence? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let marker = trimmed.first,
              marker.asciiValue == 96 || marker == "~" else {
            return nil
        }
        let length = trimmed.prefix { $0 == marker }.count
        guard length >= 3 else { return nil }
        let language = trimmed
            .dropFirst(length)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(
            marker: marker,
            length: length,
            language: language
        )
    }

    private static func isClosingFence(
        _ line: String,
        matching fence: Fence
    ) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.first == fence.marker else { return false }
        let count = trimmed.prefix { $0 == fence.marker }.count
        guard count >= fence.length else { return false }
        return trimmed
            .dropFirst(count)
            .trimmingCharacters(in: .whitespaces)
            .isEmpty
    }
}
