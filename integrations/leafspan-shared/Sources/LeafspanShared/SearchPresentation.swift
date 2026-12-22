import Foundation

public struct LeafspanSearchResultGroup: Identifiable, Sendable {
    public let id: String
    public let hits: [LeafspanSearchHit]

    public init(id: String, hits: [LeafspanSearchHit]) {
        self.id = id
        self.hits = hits
    }

    public var primary: LeafspanSearchHit { hits[0] }

    public static func group(
        _ hits: [LeafspanSearchHit]
    ) -> [LeafspanSearchResultGroup] {
        var ordered: [(key: String, matches: [LeafspanSearchHit])] = []
        var indices: [String: Int] = [:]
        for hit in hits {
            let key = hit.documentId + "|" + hit.uri
            if let index = indices[key] {
                ordered[index].matches.append(hit)
            } else {
                indices[key] = ordered.count
                ordered.append((key, [hit]))
            }
        }
        return ordered.map {
            LeafspanSearchResultGroup(id: $0.key, hits: $0.matches)
        }
    }
}

public struct LeafspanHighlightedPiece: Equatable, Sendable {
    public let text: String
    public let matched: Bool

    public init(text: String, matched: Bool) {
        self.text = text
        self.matched = matched
    }
}

public enum LeafspanMatchHighlighter {
    public static func pieces(
        in source: String,
        query: String
    ) -> [LeafspanHighlightedPiece] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            return [LeafspanHighlightedPiece(text: source, matched: false)]
        }

        var remaining = source[...]
        var result: [LeafspanHighlightedPiece] = []
        while let match = remaining.range(
            of: term,
            options: [.caseInsensitive, .diacriticInsensitive]
        ) {
            if match.lowerBound > remaining.startIndex {
                result.append(
                    LeafspanHighlightedPiece(
                        text: String(remaining[..<match.lowerBound]),
                        matched: false
                    )
                )
            }
            result.append(
                LeafspanHighlightedPiece(
                    text: String(remaining[match]),
                    matched: true
                )
            )
            remaining = remaining[match.upperBound...]
        }
        if !remaining.isEmpty {
            result.append(
                LeafspanHighlightedPiece(text: String(remaining), matched: false)
            )
        }
        return result.isEmpty
            ? [LeafspanHighlightedPiece(text: source, matched: false)]
            : result
    }
}

public struct LeafspanMarkdownSection: Identifiable, Sendable {
    public let id: Int
    public let heading: String?
    public let markdown: String
    public let isContinuation: Bool

    public init(
        id: Int,
        heading: String?,
        markdown: String,
        isContinuation: Bool = false
    ) {
        self.id = id
        self.heading = heading
        self.markdown = markdown
        self.isContinuation = isContinuation
    }

    public static func sections(
        in source: String,
        codeLines suppliedCodeLines: [Bool]? = nil,
        isCancelled: () -> Bool = { Task.isCancelled }
    ) -> [LeafspanMarkdownSection] {
        guard !isCancelled() else { return [] }
        let lines = source.utf8
            .split(separator: 0x0A, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        let codeLines = suppliedCodeLines?.count == lines.count
            ? suppliedCodeLines!
            : LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: source)
        guard !isCancelled(), codeLines.count == lines.count else { return [] }

        let frontmatterLineCount = LeafspanLiveFrontmatterSummary.bodyStartLineIndex(in: source)
        var result: [LeafspanMarkdownSection] = []
        var currentLines: [String] = []
        var currentHeading: String?

        func flush() {
            if !currentLines.isEmpty {
                result.append(
                    LeafspanMarkdownSection(
                        id: result.count,
                        heading: currentHeading,
                        markdown: currentLines.joined(separator: "\n")
                    )
                )
            }
            currentLines = []
        }

        for (index, line) in lines.enumerated() {
            if index.isMultiple(of: 128), isCancelled() { return [] }
            if index >= frontmatterLineCount, !codeLines[index] {
                let parseLine = (index == 0 && line.hasPrefix("\u{FEFF}")) ? String(line.dropFirst()) : line
                if let heading = LeafspanMarkdownParser.heading(in: parseLine) {
                    flush()
                    currentHeading = heading.title
                }
            }
            currentLines.append(line)
        }
        guard !isCancelled() else { return [] }
        flush()
        return result
    }

    public static func targetIndex(
        in sections: [LeafspanMarkdownSection],
        headingPath: String?,
        snippet: String?,
        query: String
    ) -> Int? {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let excerpt = snippet.map {
            String($0.prefix(32)).trimmingCharacters(in: .whitespacesAndNewlines)
        } ?? ""

        if let headingPath, !headingPath.isEmpty {
            let target = headingPath.components(separatedBy: " > ").last!
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let exactIndex = sections.firstIndex {
                $0.heading?.localizedCaseInsensitiveCompare(target) == .orderedSame
            }
            let headingIndex = exactIndex ?? sections.firstIndex {
                $0.heading?.localizedCaseInsensitiveContains(target) == true
            }

            if let headingIndex {
                let headingID = sections[headingIndex].id
                let headingScope = sections[headingIndex...].prefix {
                    $0.id == headingID || $0.isContinuation
                }
                // The snippet is more specific than the broad query and is
                // therefore the primary disambiguator when the same query
                // appears more than once inside one heading scope.
                if !excerpt.isEmpty, let match = headingScope.first(where: {
                    $0.markdown.localizedCaseInsensitiveContains(excerpt)
                }) {
                    return match.id
                }
                if !term.isEmpty, let match = headingScope.first(where: {
                    $0.markdown.localizedCaseInsensitiveContains(term)
                }) {
                    return match.id
                }
                // A still-valid heading path is a safe coarse fallback.
                return headingID
            }
        }

        if !excerpt.isEmpty, let match = sections.first(where: {
            $0.markdown.localizedCaseInsensitiveContains(excerpt)
        }) {
            return match.id
        }
        if !term.isEmpty, let match = sections.first(where: {
            $0.markdown.localizedCaseInsensitiveContains(term)
        }) {
            return match.id
        }
        // A stale result with no surviving provenance must not jump to an
        // unrelated first section in the current document.
        return nil
    }
}
