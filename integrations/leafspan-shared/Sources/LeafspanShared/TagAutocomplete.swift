import Foundation

public struct LeafspanTagQuery: Equatable, Sendable {
    public let query: String
    public let replaceRangeUTF16: NSRange

    public init(query: String, replaceRangeUTF16: NSRange) {
        self.query = query
        self.replaceRangeUTF16 = replaceRangeUTF16
    }
}

public enum LeafspanTagAutocompleteParser {
    /// Detects an active inline `#tag` prefix immediately preceding `caretUTF16Offset`
    /// on the current line.
    ///
    /// Guards against false positives inside:
    /// - YAML frontmatter & CommonMark fenced code blocks
    /// - Inline code spans (`` `...` ``) and backslash-escaped `\#`
    /// - Markdown ATX headings (`# `, `## `, etc. at line start)
    /// - Unclosed `[[WikiLink#heading` spans (yields to `LeafspanWikiLinkParser`)
    /// - URL fragments or mid-word `#` (`https://example.com#sec`, `C#`)
    public static func activeQuery(
        in text: String,
        caretUTF16Offset: Int
    ) -> LeafspanTagQuery? {
        let ns = text as NSString
        guard caretUTF16Offset >= 1, caretUTF16Offset <= ns.length else { return nil }

        let lineRange = ns.lineRange(for: NSRange(location: caretUTF16Offset, length: 0))
        let prefixLength = caretUTF16Offset - lineRange.location
        guard prefixLength >= 1 else { return nil }

        let linePrefix = ns.substring(with: NSRange(location: lineRange.location, length: prefixLength))
        guard linePrefix.contains("#") else { return nil }

        if LeafspanMarkdownCursorContext.isCaretInFrontmatterOrCodeFence(
            in: ns,
            caretUTF16Offset: caretUTF16Offset,
            currentLineStartUTF16: lineRange.location,
            currentLinePrefix: linePrefix
        ) {
            return nil
        }

        // Yield to active [[WikiLink#heading]] queries.
        if LeafspanWikiLinkParser.activeQuery(in: text, caretUTF16Offset: caretUTF16Offset) != nil {
            return nil
        }

        guard let hashStart = activeHashStart(in: linePrefix) else {
            return nil
        }

        let afterHash = String(linePrefix[linePrefix.index(after: hashStart)...])
        // Do not trigger on bare `#` at the very start of a line (could be an ATX heading `# Title`).
        // Once the user types a valid tag character (e.g. `#p`), it is unambiguously an inline tag.
        let beforeHash = linePrefix[..<hashStart]
        let isAtLineStart = beforeHash.allSatisfy { $0 == " " || $0 == "\t" }
        if isAtLineStart && afterHash.isEmpty {
            return nil
        }

        guard afterHash.unicodeScalars.allSatisfy(isValidTagScalar) else {
            return nil
        }

        let hashUTF16Offset = (String(beforeHash) as NSString).length
        let startUTF16 = lineRange.location + hashUTF16Offset
        let lengthUTF16 = caretUTF16Offset - startUTF16
        guard lengthUTF16 >= 1 else { return nil }

        return LeafspanTagQuery(
            query: afterHash,
            replaceRangeUTF16: NSRange(location: startUTF16, length: lengthUTF16)
        )
    }

    private static func activeHashStart(in linePrefix: String) -> String.Index? {
        var activeCodeTicks: Int?
        var insideWikiLink = false
        var candidateHash: String.Index?
        var index = linePrefix.startIndex

        while index < linePrefix.endIndex {
            let ch = linePrefix[index]

            if let ticks = activeCodeTicks {
                if ch == "`" {
                    let (runEnd, runCount) = LeafspanMarkdownCursorContext.backtickRun(in: linePrefix, from: index)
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
                    candidateHash = nil
                    index = linePrefix.index(after: next)
                    continue
                }
            }

            if ch == "`" {
                let (runEnd, runCount) = LeafspanMarkdownCursorContext.backtickRun(in: linePrefix, from: index)
                activeCodeTicks = runCount
                candidateHash = nil
                index = runEnd
                continue
            }

            if ch == "[" {
                let next = linePrefix.index(after: index)
                if next < linePrefix.endIndex, linePrefix[next] == "[" {
                    insideWikiLink = true
                    candidateHash = nil
                    index = linePrefix.index(after: next)
                    continue
                }
            } else if ch == "]" {
                let next = linePrefix.index(after: index)
                if next < linePrefix.endIndex, linePrefix[next] == "]" {
                    insideWikiLink = false
                    candidateHash = nil
                    index = linePrefix.index(after: next)
                    continue
                }
            }

            if !insideWikiLink && ch == "#" {
                if isValidPrecedingBoundary(in: linePrefix, before: index) {
                    candidateHash = index
                } else {
                    candidateHash = nil
                }
                index = linePrefix.index(after: index)
                continue
            }

            if candidateHash != nil && !ch.unicodeScalars.allSatisfy(isValidTagScalar) {
                candidateHash = nil
            }

            index = linePrefix.index(after: index)
        }

        return activeCodeTicks == nil && !insideWikiLink ? candidateHash : nil
    }

    private static func isValidPrecedingBoundary(in linePrefix: String, before index: String.Index) -> Bool {
        guard index > linePrefix.startIndex else { return true }
        let prev = linePrefix[linePrefix.index(before: index)]
        if prev.isWhitespace { return true }
        let allowedSeparators: Set<Character> = [
            "(", "[", "{", "（", "【", "「", "『", ",", "，", "、", ";", "；", "。", "!", "！", "?", "？", "-", "*", "•"
        ]
        return allowedSeparators.contains(prev)
    }

    private static func isValidTagScalar(_ scalar: UnicodeScalar) -> Bool {
        if CharacterSet.alphanumerics.contains(scalar) { return true }
        return scalar == "_" || scalar == "-" || scalar == "/"
    }
}

public enum LeafspanTagAutocompleteMatcher {
    public static func rank(
        tags: [LeafspanTagSummary],
        query rawQuery: String,
        limit: Int = 8
    ) -> [LeafspanTagSummary] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            return Array(
                tags
                    .sorted { lhs, rhs in
                        if lhs.documentCount != rhs.documentCount {
                            return lhs.documentCount > rhs.documentCount
                        }
                        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                    }
                    .prefix(max(0, limit))
            )
        }

        let scored: [(LeafspanTagSummary, Int)] = tags.compactMap { tag in
            let lower = tag.name.lowercased()
            if lower == q {
                return (tag, 120)
            } else if lower.hasPrefix(q) {
                return (tag, 100)
            } else if lower.split(separator: "/").dropFirst().contains(where: { $0.hasPrefix(q) }) {
                return (tag, 85)
            } else if lower.contains(q) {
                return (tag, 65)
            } else if let fuzzy = LeafspanWikiLinkMatcher.fuzzySubsequenceScore(query: q, target: lower) {
                return (tag, 25 + fuzzy)
            }
            return nil
        }

        return Array(
            scored
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    if lhs.0.documentCount != rhs.0.documentCount {
                        return lhs.0.documentCount > rhs.0.documentCount
                    }
                    return lhs.0.name.localizedStandardCompare(rhs.0.name) == .orderedAscending
                }
                .map(\.0)
                .prefix(max(0, limit))
        )
    }
}

public enum LeafspanTagAutocompleteApplier {
    public static func applying(
        _ tagName: String,
        for query: LeafspanTagQuery,
        in text: String
    ) -> (updated: String, nextCaretUTF16: Int)? {
        let clean = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !clean.isEmpty else { return nil }

        let ns = text as NSString
        let range = query.replaceRangeUTF16
        guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= ns.length else {
            return nil
        }

        let afterIndex = NSMaxRange(range)
        let needsTrailingSpace: Bool
        if afterIndex < ns.length {
            let nextChar = ns.substring(with: NSRange(location: afterIndex, length: 1))
            needsTrailingSpace = nextChar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                && ![" ", "\t", "\n", "\r", ",", ".", ";", ":", ")", "]", "}"].contains(nextChar)
        } else {
            needsTrailingSpace = true
        }

        let replacement = needsTrailingSpace ? "#\(clean) " : "#\(clean)"
        let updated = ns.replacingCharacters(in: range, with: replacement)
        let caret = range.location + (replacement as NSString).length
        return (updated, caret)
    }
}
