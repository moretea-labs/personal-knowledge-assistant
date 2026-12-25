import Foundation

/// Document type tracked by the unified rebuildable workspace index (`IDX-01`).
public enum LeafspanIndexedDocumentKind: String, Codable, Equatable, Hashable, Sendable {
    case markdown
    case leafnote
    case pdf
    case other

    public static func from(pathExtension: String) -> LeafspanIndexedDocumentKind {
        switch pathExtension.lowercased() {
        case "md", "markdown":
            return .markdown
        case "leafnote":
            return .leafnote
        case "pdf":
            return .pdf
        default:
            return .other
        }
    }
}

/// Extracted Markdown heading for `#heading` anchor resolution and jump navigation.
public struct LeafspanIndexedHeading: Equatable, Hashable, Sendable {
    public let text: String
    public let slug: String
    public let level: Int
    public let lineNumber: Int

    public init(text: String, slug: String, level: Int, lineNumber: Int) {
        self.text = text
        self.slug = slug
        self.level = level
        self.lineNumber = lineNumber
    }
}

/// Origin syntax of an extracted outgoing document reference.
public enum LeafspanIndexedLinkSourceKind: String, Codable, Equatable, Hashable, Sendable {
    case wikilink
    case markdownLink
    case leafnoteReference
}

/// Raw outgoing document link extracted from Markdown or `.leafnote` content.
public struct LeafspanIndexedLink: Equatable, Hashable, Sendable {
    public let rawTarget: String
    public let targetPathComponent: String
    public let headingAnchor: String?
    public let displayLabel: String?
    public let lineNumber: Int
    public let contextSnippet: String
    public let sourceKind: LeafspanIndexedLinkSourceKind

    public init(
        rawTarget: String,
        targetPathComponent: String,
        headingAnchor: String?,
        displayLabel: String?,
        lineNumber: Int,
        contextSnippet: String,
        sourceKind: LeafspanIndexedLinkSourceKind
    ) {
        self.rawTarget = rawTarget
        self.targetPathComponent = targetPathComponent
        self.headingAnchor = headingAnchor
        self.displayLabel = displayLabel
        self.lineNumber = lineNumber
        self.contextSnippet = contextSnippet
        self.sourceKind = sourceKind
    }
}

/// Lightweight fingerprint used by incremental index updates (`IDX-01`).
public struct LeafspanDocumentFingerprint: Equatable, Hashable, Sendable {
    public let fileSize: Int64
    public let modifiedAt: TimeInterval

    public init(fileSize: Int64, modifiedAt: TimeInterval) {
        self.fileSize = fileSize
        self.modifiedAt = modifiedAt
    }
}

/// Pure parser extracting title, headings, outgoing references, and bounded
/// searchable text from Markdown and `.leafnote` documents.
public enum LeafspanWorkspaceIndexParser {
    public struct ParsedContent: Equatable, Sendable {
        public let title: String
        public let headings: [LeafspanIndexedHeading]
        public let outgoingLinks: [LeafspanIndexedLink]
        public let searchableText: String
    }

    /// Canonical heading anchor slug matching GitHub/Markdown anchor conventions.
    public static func headingSlug(_ heading: String) -> String {
        let trimmed = heading.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var result = ""
        result.reserveCapacity(trimmed.count)
        var lastWasDash = false
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar.value >= 0x4E00 {
                result.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if scalar == "-" || scalar == "_" || CharacterSet.whitespaces.contains(scalar) {
                if !result.isEmpty && !lastWasDash {
                    result.append("-")
                    lastWasDash = true
                }
            }
        }
        while result.hasSuffix("-") {
            result.removeLast()
        }
        return result
    }

    public static func parseMarkdown(
        _ text: String,
        fallbackTitle: String,
        maxSearchableBytes: Int = 65_536
    ) -> ParsedContent {
        let bomStripped = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let normalized = LeafspanLineEnding.normalizeToLF(bomStripped)
        let lines = LeafspanPreviewCodeFence.splitLFStrippingCR(normalized)
        let frontmatter = parseFrontmatterTitle(lines: lines)
        var headings: [LeafspanIndexedHeading] = []
        var links: [LeafspanIndexedLink] = []
        var firstH1: String?
        var activeFence: LeafspanPreviewCodeFence?

        for index in frontmatter.bodyStartIndex..<lines.count {
            let line = lines[index]
            if let fence = activeFence {
                if fence.isClosed(by: line) {
                    activeFence = nil
                }
                continue
            }
            if let opening = LeafspanPreviewCodeFence.parse(line) {
                activeFence = opening
                continue
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let lineNumber = index + 1
            if let heading = parseHeading(trimmed, lineNumber: lineNumber) {
                headings.append(heading)
                if heading.level == 1, firstH1 == nil {
                    firstH1 = heading.text
                }
            }
            extractLinks(from: line, lineNumber: lineNumber, sourceKind: nil, into: &links)
        }

        let resolvedTitle = frontmatter.title ?? firstH1 ?? fallbackTitle
        let boundedText = boundedUTF8Prefix(normalized, maxBytes: maxSearchableBytes)
        return ParsedContent(
            title: resolvedTitle,
            headings: headings,
            outgoingLinks: links,
            searchableText: boundedText
        )
    }

    public static func parseLeafnote(
        descriptor: LeafspanInkDocumentDescriptor,
        fallbackTitle: String,
        maxSearchableBytes: Int = 65_536
    ) -> ParsedContent {
        var textSegments: [String] = []
        var links: [LeafspanIndexedLink] = []
        var virtualLine = 1

        for node in descriptor.nodes {
            let cleaned = node.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            textSegments.append(cleaned)
            extractLinks(from: cleaned, lineNumber: virtualLine, sourceKind: .leafnoteReference, into: &links)
            virtualLine += 1
        }

        for pageKey in descriptor.recognizedTextByPage.keys.sorted() {
            guard let text = descriptor.recognizedTextByPage[pageKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            textSegments.append(text)
            let normalizedText = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            for rawLine in normalizedText.utf8.split(separator: 0x0A, omittingEmptySubsequences: true) {
                let line = String(decoding: rawLine, as: UTF8.self)
                extractLinks(from: line, lineNumber: virtualLine, sourceKind: .leafnoteReference, into: &links)
                virtualLine += 1
            }
        }

        let combined = textSegments.joined(separator: "\n")
        return ParsedContent(
            title: fallbackTitle,
            headings: [],
            outgoingLinks: links,
            searchableText: boundedUTF8Prefix(combined, maxBytes: maxSearchableBytes)
        )
    }

    private static func parseFrontmatterTitle(lines: [String]) -> (title: String?, bodyStartIndex: Int) {
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return (nil, 0)
        }
        var title: String?
        let limit = min(lines.count, 202)
        for idx in 1..<limit {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                return (title, idx + 1)
            }
            let isTopLevel = !line.hasPrefix(" ") && !line.hasPrefix("\t")
            if isTopLevel, trimmed.lowercased().hasPrefix("title:") {
                let raw = String(trimmed.dropFirst("title:".count)).trimmingCharacters(in: .whitespaces)
                let cleaned = unquoteFrontmatterScalar(raw)
                if !cleaned.isEmpty {
                    title = cleaned
                }
            }
        }
        return (nil, 0)
    }

    private static func unquoteFrontmatterScalar(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        if let quote = raw.first, quote == "\"" || quote == "'" {
            let afterOpen = raw.index(after: raw.startIndex)
            if let closeIdx = raw[afterOpen...].lastIndex(of: quote) {
                let trailing = raw[raw.index(after: closeIdx)...].trimmingCharacters(in: .whitespaces)
                if trailing.isEmpty || trailing.hasPrefix("#") {
                    return String(raw[afterOpen..<closeIdx])
                }
            }
        }
        if let commentStart = raw.range(of: " #")?.lowerBound {
            return String(raw[..<commentStart]).trimmingCharacters(in: .whitespaces)
        }
        return raw
    }

    private static func parseHeading(_ trimmed: String, lineNumber: Int) -> LeafspanIndexedHeading? {
        var level = 0
        for ch in trimmed {
            if ch == "#" { level += 1 } else { break }
        }
        guard level >= 1, level <= 6 else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        let withoutTrailingHashes = text.reversed().drop(while: { $0 == "#" })
        if withoutTrailingHashes.count < text.count {
            if withoutTrailingHashes.isEmpty {
                text = ""
            } else if let preceding = withoutTrailingHashes.first, preceding == " " || preceding == "\t" {
                text = String(withoutTrailingHashes.reversed()).trimmingCharacters(in: .whitespaces)
            }
        }
        guard !text.isEmpty else { return nil }
        return LeafspanIndexedHeading(
            text: text,
            slug: headingSlug(text),
            level: level,
            lineNumber: lineNumber
        )
    }

    private static func extractLinks(
        from line: String,
        lineNumber: Int,
        sourceKind overrideKind: LeafspanIndexedLinkSourceKind?,
        into results: inout [LeafspanIndexedLink]
    ) {
        let snippet = line.trimmingCharacters(in: .whitespaces)
        let stripped = stripInlineCodeSpans(line)
        extractWikiLinks(from: stripped, lineNumber: lineNumber, snippet: snippet, sourceKind: overrideKind ?? .wikilink, into: &results)
        extractMarkdownLinks(from: stripped, lineNumber: lineNumber, snippet: snippet, sourceKind: overrideKind ?? .markdownLink, into: &results)
    }

    static func stripInlineCodeSpans(_ line: String) -> String {
        guard line.contains("`") else { return line }
        let chars = Array(line)
        let count = chars.count
        var out = ""
        out.reserveCapacity(count)
        var i = 0

        while i < count {
            if chars[i] == "\\" && i + 1 < count {
                out.append(chars[i])
                out.append(chars[i + 1])
                i += 2
                continue
            }
            guard chars[i] == "`" else {
                out.append(chars[i])
                i += 1
                continue
            }
            var openLen = 0
            while i + openLen < count && chars[i + openLen] == "`" {
                openLen += 1
            }
            if let closeEnd = closingBacktickEnd(in: chars, from: i + openLen, length: openLen) {
                out.append(" ")
                i = closeEnd
            } else {
                out.append(contentsOf: chars[i..<(i + openLen)])
                i += openLen
            }
        }
        return out
    }

    private static func closingBacktickEnd(in chars: [Character], from start: Int, length openLen: Int) -> Int? {
        var scan = start
        while scan < chars.count {
            guard chars[scan] == "`" else {
                scan += 1
                continue
            }
            var runLen = 0
            while scan + runLen < chars.count && chars[scan + runLen] == "`" {
                runLen += 1
            }
            if runLen == openLen {
                return scan + runLen
            }
            scan += runLen
        }
        return nil
    }

    static func isEscaped(in line: String, at index: String.Index) -> Bool {
        var backslashes = 0
        var cursor = index
        while cursor > line.startIndex {
            let prev = line.index(before: cursor)
            if line[prev] == "\\" {
                backslashes += 1
                cursor = prev
            } else {
                break
            }
        }
        return backslashes % 2 == 1
    }

    private static func extractWikiLinks(
        from line: String,
        lineNumber: Int,
        snippet: String,
        sourceKind: LeafspanIndexedLinkSourceKind,
        into results: inout [LeafspanIndexedLink]
    ) {
        var cursor = line.startIndex
        while let openRange = line.range(of: "[[", range: cursor..<line.endIndex) {
            if isEscaped(in: line, at: openRange.lowerBound) {
                cursor = line.index(after: openRange.lowerBound)
                continue
            }
            let isEmbed = openRange.lowerBound > line.startIndex && line[line.index(before: openRange.lowerBound)] == "!"
            guard let closeRange = line.range(of: "]]", range: openRange.upperBound..<line.endIndex) else {
                break
            }
            cursor = closeRange.upperBound
            if isEmbed { continue }
            let inner = String(line[openRange.upperBound..<closeRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            guard !inner.isEmpty else { continue }
            let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let rawTarget = String(parts[0]).trimmingCharacters(in: .whitespaces)
            let label = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : nil
            if let link = makeIndexedLink(
                rawTarget: rawTarget,
                displayLabel: label,
                lineNumber: lineNumber,
                snippet: snippet,
                sourceKind: sourceKind
            ) {
                results.append(link)
            }
        }
    }

    private static func extractMarkdownLinks(
        from line: String,
        lineNumber: Int,
        snippet: String,
        sourceKind: LeafspanIndexedLinkSourceKind,
        into results: inout [LeafspanIndexedLink]
    ) {
        var cursor = line.startIndex
        while let openBracket = line[cursor...].firstIndex(of: "[") {
            if isEscaped(in: line, at: openBracket) {
                cursor = line.index(after: openBracket)
                continue
            }
            let isImage = openBracket > line.startIndex && line[line.index(before: openBracket)] == "!"
            let nextIdx = line.index(after: openBracket)
            if nextIdx < line.endIndex && line[nextIdx] == "[" {
                cursor = line.index(after: nextIdx)
                continue
            }
            guard let closeBracket = closingBracketIndex(in: line, from: nextIdx) else {
                cursor = nextIdx
                continue
            }
            let afterBracket = line.index(after: closeBracket)
            guard afterBracket < line.endIndex, line[afterBracket] == "(" else {
                cursor = nextIdx
                continue
            }
            let targetStart = line.index(after: afterBracket)
            guard let closeParen = closingLinkParenIndex(in: line, from: targetStart) else {
                cursor = targetStart
                continue
            }
            if isImage {
                cursor = line.index(after: closeParen)
                continue
            }
            cursor = line[nextIdx..<closeBracket].contains("[") ? nextIdx : line.index(after: closeParen)

            let label = String(line[nextIdx..<closeBracket]).trimmingCharacters(in: .whitespaces)
            var rawDest = String(line[targetStart..<closeParen]).trimmingCharacters(in: .whitespaces)
            if rawDest.hasPrefix("<") {
                let afterAngle = rawDest.index(after: rawDest.startIndex)
                if let closeAngle = rawDest[afterAngle...].firstIndex(of: ">") {
                    rawDest = String(rawDest[afterAngle..<closeAngle])
                } else {
                    rawDest = ""
                }
            } else if let spaceIdx = rawDest.firstIndex(where: { $0.isWhitespace }) {
                rawDest = String(rawDest[..<spaceIdx])
            }
            if isExternalScheme(rawDest) { continue }
            if let link = makeIndexedLink(
                rawTarget: rawDest,
                displayLabel: label.isEmpty ? nil : label,
                lineNumber: lineNumber,
                snippet: snippet,
                sourceKind: sourceKind
            ) {
                results.append(link)
            }
        }
    }

    static func closingBracketIndex(in line: String, from start: String.Index) -> String.Index? {
        var idx = start
        var depth = 0
        while idx < line.endIndex {
            let ch = line[idx]
            if ch == "\\" {
                let next = line.index(after: idx)
                idx = next < line.endIndex ? line.index(after: next) : next
                continue
            }
            if ch == "[" {
                depth += 1
            } else if ch == "]" {
                if depth == 0 {
                    return idx
                }
                depth -= 1
            }
            idx = line.index(after: idx)
        }
        return nil
    }

    static func closingLinkParenIndex(in line: String, from start: String.Index) -> String.Index? {
        var idx = start
        var parenDepth = 0
        while idx < line.endIndex {
            let ch = line[idx]
            if ch == "\\" {
                let next = line.index(after: idx)
                idx = next < line.endIndex ? line.index(after: next) : next
                continue
            }
            if ch == "(" {
                parenDepth += 1
            } else if ch == ")" {
                if parenDepth == 0 {
                    return idx
                }
                parenDepth -= 1
            }
            idx = line.index(after: idx)
        }
        return nil
    }

    private static func isExternalScheme(_ destination: String) -> Bool {
        let lower = destination.lowercased()
        return lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || lower.hasPrefix("mailto:")
            || lower.hasPrefix("tel:")
            || lower.hasPrefix("file://")
            || lower.hasPrefix("data:")
            || lower.hasPrefix("javascript:")
            || lower.hasPrefix("about:")
    }

    private static func makeIndexedLink(
        rawTarget: String,
        displayLabel: String?,
        lineNumber: Int,
        snippet: String,
        sourceKind: LeafspanIndexedLinkSourceKind
    ) -> LeafspanIndexedLink? {
        let trimmedRaw = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRaw.isEmpty else { return nil }
        // Split `#fragment` before percent-decoding so `%23` inside filenames
        // (e.g. `C%23%20Notes.md#Generics`) is not treated as a heading separator.
        let hashParts = trimmedRaw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let rawPath = String(hashParts[0])
        let pathPart = (rawPath.removingPercentEncoding ?? rawPath)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let anchor: String?
        if hashParts.count > 1 {
            let rawAnchor = String(hashParts[1])
            let decodedAnchor = (rawAnchor.removingPercentEncoding ?? rawAnchor)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            anchor = decodedAnchor.isEmpty ? nil : decodedAnchor
        } else {
            anchor = nil
        }
        // Same-file heading links (`#section`) are intra-document anchors, not cross-document edges.
        guard !pathPart.isEmpty else { return nil }
        return LeafspanIndexedLink(
            rawTarget: rawTarget,
            targetPathComponent: pathPart,
            headingAnchor: anchor,
            displayLabel: displayLabel,
            lineNumber: lineNumber,
            contextSnippet: String(snippet.prefix(160)),
            sourceKind: sourceKind
        )
    }

    private static func boundedUTF8Prefix(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else { return text }
        var end = text.startIndex
        var bytes = 0
        for ch in text {
            let size = ch.utf8.count
            if bytes + size > maxBytes { break }
            bytes += size
            end = text.index(after: end)
        }
        return String(text[..<end])
    }
}
