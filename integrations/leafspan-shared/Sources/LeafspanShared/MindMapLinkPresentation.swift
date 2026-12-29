import Foundation

/// A clickable link extracted from a Mind Map node's Markdown title.
public struct LeafspanMindMapNodeLink: Equatable, Sendable {
    public let label: String
    public let target: String
    public let isWikiLink: Bool

    public init(label: String, target: String, isWikiLink: Bool = false) {
        self.label = label
        self.target = target
        self.isWikiLink = isWikiLink
    }

    public var url: URL? {
        if isWikiLink {
            return LeafspanWikiLinkCodec.wikiLinkURL(for: target)
        }
        return LeafspanWikiLinkCodec.linkURL(for: target)
    }
}

/// Clean display title and clickable link targets parsed from a Mind Map node's raw Markdown title.
public struct LeafspanMindMapNodePresentation: Equatable, Sendable {
    public let title: String
    public let links: [LeafspanMindMapNodeLink]
    public let isPureLinkTitle: Bool

    public init(title: String, links: [LeafspanMindMapNodeLink], isPureLinkTitle: Bool = false) {
        self.title = title
        self.links = links
        self.isPureLinkTitle = isPureLinkTitle
    }

    private struct ParsedToken {
        let range: NSRange
        let isWikiLink: Bool
        let rawLabel: String
        let rawTarget: String
        let cleanLabel: String
        let cleanTarget: String
    }

    private static let displayEntities: [String: String] = [
        "&amp;": "&",
        "&lt;": "<",
        "&gt;": ">",
        "&#91;": "[",
        "&#93;": "]"
    ]

    private static let escapableMarkdownChars: Set<Character> = [
        "\\", "`", "*", "_", "[", "]", "<", ">", "(", ")"
    ]

    public static func parse(_ rawTitle: String) -> LeafspanMindMapNodePresentation {
        let tokens = scanLinks(in: rawTitle)
        guard !tokens.isEmpty else {
            return LeafspanMindMapNodePresentation(
                title: unescapeMarkdownPunctuation(rawTitle),
                links: [],
                isPureLinkTitle: false
            )
        }

        let nsTitle = rawTitle as NSString
        var rendered = ""
        var cursor = 0
        var hasNonWhitespaceProse = false

        for token in tokens where token.range.location >= cursor {
            if token.range.location > cursor {
                let between = nsTitle.substring(with: NSRange(location: cursor, length: token.range.location - cursor))
                if !between.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    hasNonWhitespaceProse = true
                }
                rendered += unescapeMarkdownPunctuation(between)
            }
            rendered += token.cleanLabel
            cursor = NSMaxRange(token.range)
        }
        if cursor < nsTitle.length {
            let tail = nsTitle.substring(from: cursor)
            if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                hasNonWhitespaceProse = true
            }
            rendered += unescapeMarkdownPunctuation(tail)
        }

        let cleanTitle = rendered.trimmingCharacters(in: .whitespacesAndNewlines)
        let links = tokens.map {
            LeafspanMindMapNodeLink(
                label: $0.cleanLabel,
                target: $0.cleanTarget,
                isWikiLink: $0.isWikiLink
            )
        }
        return LeafspanMindMapNodePresentation(
            title: cleanTitle.isEmpty ? rawTitle : cleanTitle,
            links: links,
            isPureLinkTitle: !hasNonWhitespaceProse
        )
    }

    /// Returns the preferred prefill text when starting a single-line node rename.
    public static func renamePrefill(for rawTitle: String) -> String {
        let parsed = parse(rawTitle)
        if parsed.isPureLinkTitle, !parsed.links.isEmpty {
            return parsed.title
        }
        return rawTitle
    }

    /// Preserves the primary link destination when renaming a pure-link node with plain text.
    public static func applyingRename(to newTitle: String, existingRawTitle: String) -> String {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("]("),
              !trimmed.contains("[[") else {
            return newTitle
        }
        let tokens = scanLinks(in: existingRawTitle)
        guard !tokens.isEmpty else { return newTitle }
        let parsed = parse(existingRawTitle)
        guard parsed.isPureLinkTitle, let first = tokens.first else {
            return newTitle
        }
        let nsRaw = existingRawTitle as NSString
        let trailing = NSMaxRange(first.range) < nsRaw.length
            ? nsRaw.substring(from: NSMaxRange(first.range))
            : ""
        if first.isWikiLink {
            if trimmed == first.cleanTarget {
                return "[[\(first.rawTarget)]]\(trailing)"
            }
            let safeAlias = trimmed
                .replacingOccurrences(of: "|", with: " ")
                .replacingOccurrences(of: "]]", with: " ")
            return "[[\(first.rawTarget)|\(safeAlias)]]\(trailing)"
        } else {
            let safeLabel = trimmed
                .replacingOccurrences(of: "[", with: "\\[")
                .replacingOccurrences(of: "]", with: "\\]")
            return "[\(safeLabel)](\(first.rawTarget))\(trailing)"
        }
    }

    // MARK: - Scanner

    private static func scanLinks(in text: String) -> [ParsedToken] {
        guard text.contains("[") else { return [] }
        let units = Array(text.utf16)
        let codeRanges = inlineCodeRanges(in: units)
        let nsText = text as NSString
        var tokens: [ParsedToken] = []
        var i = 0

        while i < units.count {
            if let code = codeRanges.first(where: { i >= $0.location && i < NSMaxRange($0) }) {
                i = NSMaxRange(code)
                continue
            }
            guard units[i] == 91, !isEscaped(at: i, in: units) else {
                i += 1
                continue
            }
            let precededByUnescapedBang = i > 0 && units[i - 1] == 33 && !isEscaped(at: i - 1, in: units)

            // WikiLink: [[target]] or [[target|alias]]
            if i + 1 < units.count && units[i + 1] == 91 {
                if let token = parseWikiLink(at: i, units: units, nsText: nsText, codeRanges: codeRanges, precededByBang: precededByUnescapedBang) {
                    tokens.append(token)
                    i = NSMaxRange(token.range)
                    continue
                }
            }

            // Markdown link: [label](destination)
            if !precededByUnescapedBang,
               let token = parseMarkdownLink(at: i, units: units, nsText: nsText, codeRanges: codeRanges) {
                tokens.append(token)
                i = NSMaxRange(token.range)
                continue
            }

            i += 1
        }
        return tokens
    }

    private static func parseWikiLink(
        at start: Int,
        units: [UInt16],
        nsText: NSString,
        codeRanges: [NSRange],
        precededByBang: Bool
    ) -> ParsedToken? {
        var j = start + 2
        while j + 1 < units.count {
            let u = units[j]
            if u == 10 || u == 13 { return nil }
            if u == 93 && units[j + 1] == 93 && !isEscaped(at: j, in: units) {
                let range = NSRange(location: start, length: j + 2 - start)
                guard !intersectsCode(range, codeRanges: codeRanges) else { return nil }
                let innerRange = NSRange(location: start + 2, length: j - (start + 2))
                let inner = nsText.substring(with: innerRange)
                let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                let target = String(parts[0]).trimmingCharacters(in: .whitespaces)
                guard !target.isEmpty else { return nil }
                if precededByBang {
                    let base = target.split(separator: "#", maxSplits: 1).first.map(String.init) ?? target
                    guard base.lowercased().hasSuffix(".leafnote") else { return nil }
                }
                let rawLabel = parts.count == 2 ? String(parts[1]) : target
                let cleanLabel = decodeDisplayLabel(rawLabel)
                return ParsedToken(
                    range: range,
                    isWikiLink: true,
                    rawLabel: rawLabel,
                    rawTarget: target,
                    cleanLabel: cleanLabel.isEmpty ? target : cleanLabel,
                    cleanTarget: target
                )
            }
            j += 1
        }
        return nil
    }

    private static func parseMarkdownLink(
        at start: Int,
        units: [UInt16],
        nsText: NSString,
        codeRanges: [NSRange]
    ) -> ParsedToken? {
        var j = start + 1
        var bracketDepth = 1
        var labelEnd: Int?
        while j < units.count {
            let u = units[j]
            if u == 10 || u == 13 { return nil }
            if u == 91 && !isEscaped(at: j, in: units) {
                bracketDepth += 1
            } else if u == 93 && !isEscaped(at: j, in: units) {
                bracketDepth -= 1
                if bracketDepth == 0 {
                    labelEnd = j
                    break
                }
            }
            j += 1
        }
        guard let closeBracket = labelEnd,
              closeBracket + 1 < units.count,
              units[closeBracket + 1] == 40 else {
            return nil
        }

        let rawLabel = nsText.substring(with: NSRange(location: start + 1, length: closeBracket - (start + 1)))
        guard !rawLabel.isEmpty else { return nil }

        var k = closeBracket + 2
        var parenDepth = 1
        var closeParen: Int?
        while k < units.count {
            let u = units[k]
            if u == 10 || u == 13 { return nil }
            if u == 40 && !isEscaped(at: k, in: units) {
                parenDepth += 1
            } else if u == 41 && !isEscaped(at: k, in: units) {
                parenDepth -= 1
                if parenDepth == 0 {
                    closeParen = k
                    break
                }
            }
            k += 1
        }
        guard let endParen = closeParen else { return nil }

        let range = NSRange(location: start, length: endParen + 1 - start)
        guard !intersectsCode(range, codeRanges: codeRanges) else { return nil }
        let rawTarget = nsText.substring(with: NSRange(location: closeBracket + 2, length: endParen - (closeBracket + 2)))
        var cleanTarget = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanTarget.hasPrefix("<"), cleanTarget.hasSuffix(">"), cleanTarget.count >= 2 {
            cleanTarget = String(cleanTarget.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleanTarget.isEmpty else { return nil }
        let cleanLabel = decodeDisplayLabel(rawLabel)
        return ParsedToken(
            range: range,
            isWikiLink: false,
            rawLabel: rawLabel,
            rawTarget: rawTarget,
            cleanLabel: cleanLabel.isEmpty ? cleanTarget : cleanLabel,
            cleanTarget: cleanTarget
        )
    }

    private static func isEscaped(at offset: Int, in units: [UInt16]) -> Bool {
        var cursor = offset
        while cursor > 0 && units[cursor - 1] == 92 { cursor -= 1 }
        return !(offset - cursor).isMultiple(of: 2)
    }

    private static func inlineCodeRanges(in units: [UInt16]) -> [NSRange] {
        var ranges: [NSRange] = []
        var opening: (start: Int, width: Int)?
        var i = 0
        while i < units.count {
            guard units[i] == 96, !isEscaped(at: i, in: units) else {
                i += 1
                continue
            }
            let start = i
            while i < units.count && units[i] == 96 { i += 1 }
            let width = i - start
            if let prior = opening {
                if prior.width == width {
                    ranges.append(NSRange(location: prior.start, length: i - prior.start))
                    opening = nil
                }
            } else {
                opening = (start, width)
            }
        }
        return ranges
    }

    private static func intersectsCode(_ range: NSRange, codeRanges: [NSRange]) -> Bool {
        codeRanges.contains { NSIntersectionRange($0, range).length > 0 }
    }

    private static func decodeDisplayLabel(_ label: String) -> String {
        decodeDisplayEntities(unescapeMarkdownPunctuation(label))
    }

    private static func decodeDisplayEntities(_ label: String) -> String {
        guard label.contains("&") else { return label }
        var result = ""
        var cursor = label.startIndex
        while cursor < label.endIndex {
            if label[cursor] == "&",
               let end = label[cursor...].firstIndex(of: ";"),
               let decoded = displayEntities[String(label[cursor...end])] {
                result.append(contentsOf: decoded)
                cursor = label.index(after: end)
            } else {
                result.append(label[cursor])
                cursor = label.index(after: cursor)
            }
        }
        return result
    }

    private static func unescapeMarkdownPunctuation(_ text: String) -> String {
        guard text.contains("\\") else { return text }
        var out = ""
        out.reserveCapacity(text.count)
        var i = text.startIndex
        while i < text.endIndex {
            let ch = text[i]
            if ch == "\\" {
                let next = text.index(after: i)
                if next < text.endIndex, escapableMarkdownChars.contains(text[next]) {
                    out.append(text[next])
                    i = text.index(after: next)
                    continue
                }
            }
            out.append(ch)
            i = text.index(after: i)
        }
        return out
    }
}
