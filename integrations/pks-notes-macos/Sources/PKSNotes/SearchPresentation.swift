import Foundation

/// Presentation only: PKS owns retrieval order, scores and chunks.
struct SearchResultGroup: Identifiable {
    let id: String
    let hits: [SearchHit]
    var primary: SearchHit { hits[0] }

    static func group(_ hits: [SearchHit]) -> [SearchResultGroup] {
        var ordered: [(key: String, matches: [SearchHit])] = []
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
        return ordered.map { SearchResultGroup(id: $0.key, hits: $0.matches) }
    }
}

struct HighlightedPiece: Equatable {
    let text: String
    let matched: Bool
}

enum MatchHighlighter {
    /// Literal Unicode/case-insensitive match: no regex interpretation.
    static func pieces(in source: String, query: String) -> [HighlightedPiece] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [HighlightedPiece(text: source, matched: false)] }
        var remaining = source[...]
        var result: [HighlightedPiece] = []
        while let match = remaining.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
            if match.lowerBound > remaining.startIndex {
                result.append(HighlightedPiece(text: String(remaining[..<match.lowerBound]), matched: false))
            }
            result.append(HighlightedPiece(text: String(remaining[match]), matched: true))
            remaining = remaining[match.upperBound...]
        }
        if !remaining.isEmpty {
            result.append(HighlightedPiece(text: String(remaining), matched: false))
        }
        return result.isEmpty ? [HighlightedPiece(text: source, matched: false)] : result
    }
}

struct MarkdownSection: Identifiable {
    let id: Int
    let heading: String?
    let markdown: String
    let isContinuation: Bool

    init(id: Int, heading: String?, markdown: String, isContinuation: Bool = false) {
        self.id = id
        self.heading = heading
        self.markdown = markdown
        self.isContinuation = isContinuation
    }

    static func sections(
        in source: String,
        codeLines suppliedCodeLines: [Bool]? = nil,
        isCancelled: () -> Bool = { Task.isCancelled }
    ) -> [MarkdownSection] {
        guard !isCancelled() else { return [] }
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        let codeLines = suppliedCodeLines?.count == lines.count
            ? suppliedCodeLines!
            : MindMapOutline.blockCodeLineFlags(in: source)
        guard !isCancelled() else { return [] }
        var result: [MarkdownSection] = []
        var currentLines: [Substring] = []
        var currentHeading: String?

        func flush() {
            if !currentLines.isEmpty {
                result.append(MarkdownSection(id: result.count,
                                              heading: currentHeading,
                                              markdown: currentLines.joined(separator: "\n")))
            }
            currentLines = []
        }

        for (index, line) in lines.enumerated() {
            if index.isMultiple(of: 128), isCancelled() { return [] }
            if !codeLines[index], let heading = MarkdownHeadingScanner.heading(in: line) {
                flush()
                currentHeading = heading.title
            }
            currentLines.append(line)
        }
        guard !isCancelled() else { return [] }
        flush()
        return result
    }

    static func targetIndex(in sections: [MarkdownSection],
                            headingPath: String?,
                            snippet: String?,
                            query: String) -> Int? {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let excerpt = snippet.map {
            String($0.prefix(32)).trimmingCharacters(in: .whitespacesAndNewlines)
        } ?? ""

        if let headingPath, !headingPath.isEmpty {
            let target = headingPath.components(separatedBy: " > ").last!
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let exactIndex = sections.firstIndex(where: {
                $0.heading?.localizedCaseInsensitiveCompare(target) == .orderedSame
            })
            let headingIndex = exactIndex ?? sections.firstIndex(where: {
                $0.heading?.localizedCaseInsensitiveContains(target) == true
            })

            if let headingIndex {
                let headingID = sections[headingIndex].id
                // A lazy prose-only document may have several continuation chunks
                // under its one document title. Resolve the query/snippet inside
                // that heading scope before falling back to the first chunk.
                let headingScope = sections[headingIndex...].prefix {
                    $0.id == headingID || $0.isContinuation
                }
                if !term.isEmpty, let match = headingScope.first(where: {
                    $0.markdown.localizedCaseInsensitiveContains(term)
                }) { return match.id }
                if !excerpt.isEmpty, let match = headingScope.first(where: {
                    $0.markdown.localizedCaseInsensitiveContains(excerpt)
                }) { return match.id }
                return headingID
            }
        }

        if !term.isEmpty, let match = sections.first(where: {
            $0.markdown.localizedCaseInsensitiveContains(term)
        }) { return match.id }
        if !excerpt.isEmpty, let match = sections.first(where: {
            $0.markdown.localizedCaseInsensitiveContains(excerpt)
        }) { return match.id }
        return sections.first?.id
    }
}
