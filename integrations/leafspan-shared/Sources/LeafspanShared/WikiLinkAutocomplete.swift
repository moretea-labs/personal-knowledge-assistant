import Foundation

public struct LeafspanWikiLinkCandidate: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let relativePath: String
    public let linkTarget: String
    public let symbolName: String
    public let isCloudPlaceholder: Bool

    public init(
        title: String,
        relativePath: String,
        linkTarget: String,
        symbolName: String = "doc.text",
        isCloudPlaceholder: Bool = false
    ) {
        self.id = relativePath
        self.title = title
        self.relativePath = relativePath
        self.linkTarget = linkTarget
        self.symbolName = symbolName
        self.isCloudPlaceholder = isCloudPlaceholder
    }

    public init(
        document: LeafspanDocument,
        workspaceRoot: URL?,
        isCloudPlaceholder: Bool = false
    ) {
        let rel = Self.relativePath(for: document.url, root: workspaceRoot)
        let ext = document.url.pathExtension.lowercased()
        let stem = document.url.deletingPathExtension().lastPathComponent
        let target: String
        if ["md", "markdown"].contains(ext) {
            target = (rel as NSString).deletingPathExtension
        } else {
            target = rel
        }
        let icon: String
        switch document.kind {
        case .pdf: icon = "doc.richtext"
        case .handwritten: icon = "pencil.and.scribble"
        case .mindMap: icon = "point.3.connected.trianglepath.dotted"
        case .image: icon = "photo"
        default: icon = "doc.text"
        }
        self.init(
            title: stem.isEmpty ? document.name : stem,
            relativePath: rel,
            linkTarget: target.isEmpty ? document.name : target,
            symbolName: icon,
            isCloudPlaceholder: isCloudPlaceholder
        )
    }

    public static func relativePath(for url: URL, root: URL?) -> String {
        let stdPath = url.standardizedFileURL.path
        if let root {
            let rootPath = root.standardizedFileURL.path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            if stdPath.hasPrefix(prefix) {
                return String(stdPath.dropFirst(prefix.count))
            }

            let canonicalPath = url.resolvingSymlinksInPath().standardizedFileURL.path
            let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL.path
            let canonicalPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"
            if canonicalPath.hasPrefix(canonicalPrefix) {
                return String(canonicalPath.dropFirst(canonicalPrefix.count))
            }
        }
        return url.lastPathComponent
    }

    public var insertionMarkdown: String {
        insertionMarkdown(heading: nil, alias: nil)
    }

    public func insertionMarkdown(heading: String? = nil, alias: String? = nil) -> String {
        let trimmedHeading = heading?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAlias = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
        var inner = linkTarget
        if let trimmedHeading, !trimmedHeading.isEmpty {
            inner += "#\(trimmedHeading)"
        }
        if let trimmedAlias, !trimmedAlias.isEmpty {
            inner += "|\(trimmedAlias)"
        }
        return "[[\(inner)]]"
    }

    public var parentFolder: String? {
        let dir = (relativePath as NSString).deletingLastPathComponent
        return dir.isEmpty || dir == "." ? nil : dir
    }
}

public struct LeafspanWikiLinkQuery: Equatable, Sendable {
    public let query: String
    public let noteQuery: String
    public let headingQuery: String?
    public let existingAlias: String?
    public let replaceRangeUTF16: NSRange

    public var isHeadingMode: Bool { headingQuery != nil }
    public var isSameDocumentHeading: Bool { isHeadingMode && noteQuery.isEmpty }

    public init(
        query: String,
        replaceRangeUTF16: NSRange,
        noteQuery: String? = nil,
        headingQuery: String? = nil,
        existingAlias: String? = nil
    ) {
        self.query = query
        self.replaceRangeUTF16 = replaceRangeUTF16
        if let noteQuery {
            self.noteQuery = noteQuery
            self.headingQuery = headingQuery
        } else if let hashIndex = query.firstIndex(of: "#") {
            self.noteQuery = String(query[..<hashIndex]).trimmingCharacters(in: .whitespaces)
            self.headingQuery = String(query[query.index(after: hashIndex)...]).trimmingCharacters(in: .whitespaces)
        } else {
            self.noteQuery = query
            self.headingQuery = headingQuery
        }
        self.existingAlias = existingAlias
    }
}

public enum LeafspanWikiLinkParser {
    /// Detects an active `[[query` (including `[[note#heading` and `[[#heading`)
    /// immediately preceding `caretUTF16Offset` on the current line, ignoring YAML
    /// frontmatter, CommonMark fenced code blocks, inline code spans, and
    /// backslash-escaped `\[[` delimiters.
    ///
    /// If `]]` or `|alias]]` immediately follows the caret on the same line,
    /// `replaceRangeUTF16` consumes through the closing brackets and preserves
    /// `existingAlias` so replacing never leaves duplicate `]]]]` or drops aliases.
    public static func activeQuery(
        in text: String,
        caretUTF16Offset: Int
    ) -> LeafspanWikiLinkQuery? {
        let ns = text as NSString
        guard caretUTF16Offset >= 2, caretUTF16Offset <= ns.length else { return nil }

        let lineRange = ns.lineRange(for: NSRange(location: caretUTF16Offset, length: 0))
        let prefixLength = caretUTF16Offset - lineRange.location
        guard prefixLength >= 2 else { return nil }

        let linePrefix = ns.substring(with: NSRange(location: lineRange.location, length: prefixLength))
        guard linePrefix.contains("[[") else { return nil }

        guard let openStart = activeOpenBracketStart(in: linePrefix) else {
            return nil
        }

        if LeafspanMarkdownCursorContext.isCaretInFrontmatterOrCodeFence(
            in: ns,
            caretUTF16Offset: caretUTF16Offset,
            currentLineStartUTF16: lineRange.location,
            currentLinePrefix: linePrefix
        ) {
            return nil
        }

        let afterOpenStart = linePrefix.index(openStart, offsetBy: 2)
        let afterOpen = String(linePrefix[afterOpenStart...])
        if afterOpen.contains("]]") || afterOpen.contains(where: \.isNewline) || afterOpen.contains("|") {
            return nil
        }

        let openUTF16Len = (String(linePrefix[..<openStart]) as NSString).length
        let startUTF16 = lineRange.location + openUTF16Len
        var endUTF16 = caretUTF16Offset
        var existingAlias: String? = nil

        let lineEndUTF16 = NSMaxRange(lineRange)
        let suffixLength = max(0, lineEndUTF16 - caretUTF16Offset)
        if suffixLength >= 2 {
            let suffix = ns.substring(with: NSRange(location: caretUTF16Offset, length: suffixLength))
            if suffix.hasPrefix("]]") {
                endUTF16 += 2
            } else if suffix.hasPrefix("|") {
                let afterPipe = suffix.dropFirst()
                if let closeRange = afterPipe.range(of: "]]") {
                    let candidateAlias = String(afterPipe[..<closeRange.lowerBound])
                    if !candidateAlias.contains("[[") && !candidateAlias.contains(where: \.isNewline) {
                        let trimmedAlias = candidateAlias.trimmingCharacters(in: .whitespaces)
                        if !trimmedAlias.isEmpty {
                            existingAlias = trimmedAlias
                        }
                        let consumedSuffix = String(suffix[..<closeRange.upperBound])
                        endUTF16 += (consumedSuffix as NSString).length
                    }
                }
            }
        }

        let rawTrimmed = afterOpen.trimmingCharacters(in: .whitespaces)
        return LeafspanWikiLinkQuery(
            query: rawTrimmed,
            replaceRangeUTF16: NSRange(location: startUTF16, length: endUTF16 - startUTF16),
            existingAlias: existingAlias
        )
    }

    private static func activeOpenBracketStart(in linePrefix: String) -> String.Index? {
        var activeCodeTicks: Int?
        var openStart: String.Index?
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
                    let escaped = linePrefix[next]
                    // Escaped `[` or `` ` `` or `\` cannot open a wikilink or code span.
                    // Keep `\]` visible for `]]` closure checks when already inside `[[`.
                    if escaped == "[" || escaped == "`" || escaped == "\\" {
                        index = linePrefix.index(after: next)
                        continue
                    }
                }
            }

            if ch == "`" {
                let (runEnd, runCount) = LeafspanMarkdownCursorContext.backtickRun(in: linePrefix, from: index)
                activeCodeTicks = runCount
                openStart = nil
                index = runEnd
                continue
            }

            if ch == "[" {
                let next = linePrefix.index(after: index)
                if next < linePrefix.endIndex, linePrefix[next] == "[" {
                    openStart = index
                    index = linePrefix.index(after: next)
                    continue
                }
            } else if ch == "]" {
                let next = linePrefix.index(after: index)
                if next < linePrefix.endIndex, linePrefix[next] == "]" {
                    openStart = nil
                    index = linePrefix.index(after: next)
                    continue
                }
            } else if ch == "|" || ch == "\n" || ch == "\r" {
                openStart = nil
            }

            index = linePrefix.index(after: index)
        }

        return activeCodeTicks == nil ? openStart : nil
    }
}

public enum LeafspanWikiLinkMatcher {
    public static func rank(
        candidates: [LeafspanWikiLinkCandidate],
        query rawQuery: String,
        excludingRelativePath: String? = nil,
        limit: Int = 8
    ) -> [LeafspanWikiLinkCandidate] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = candidates.filter { candidate in
            if let excluded = excludingRelativePath,
               candidate.relativePath.caseInsensitiveCompare(excluded) == .orderedSame {
                return false
            }
            return true
        }

        if q.isEmpty {
            return Array(
                filtered
                    .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                    .prefix(max(0, limit))
            )
        }

        let scored: [(LeafspanWikiLinkCandidate, Int)] = filtered.compactMap { candidate in
            let titleLower = candidate.title.lowercased()
            let pathLower = candidate.relativePath.lowercased()
            if titleLower == q {
                return (candidate, 120)
            } else if titleLower.hasPrefix(q) {
                return (candidate, 100)
            } else if titleLower.contains(q) {
                return (candidate, 75)
            } else if pathLower.contains(q) {
                return (candidate, 45)
            } else if let titleFuzzy = fuzzySubsequenceScore(query: q, target: titleLower) {
                return (candidate, 25 + titleFuzzy)
            } else if let pathFuzzy = fuzzySubsequenceScore(query: q, target: pathLower) {
                return (candidate, 10 + min(pathFuzzy, 10))
            }
            return nil
        }

        return Array(
            scored
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    let titleOrder = lhs.0.title.localizedStandardCompare(rhs.0.title)
                    if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
                    return lhs.0.relativePath.localizedStandardCompare(rhs.0.relativePath) == .orderedAscending
                }
                .map(\.0)
                .prefix(max(0, limit))
        )
    }

    public static func rankHeadings(
        _ headings: [String],
        query rawQuery: String,
        limit: Int = 8
    ) -> [String] {
        var seen = Set<String>()
        let unique = headings.compactMap { raw -> String? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let key = trimmed.lowercased()
            guard seen.insert(key).inserted else { return nil }
            return trimmed
        }

        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            return Array(unique.prefix(max(0, limit)))
        }

        let scored: [(String, Int, Int)] = unique.enumerated().compactMap { idx, heading in
            let lower = heading.lowercased()
            if lower == q {
                return (heading, 120, idx)
            } else if lower.hasPrefix(q) {
                return (heading, 100, idx)
            } else if lower.contains(q) {
                return (heading, 75, idx)
            } else if let fuzzy = fuzzySubsequenceScore(query: q, target: lower) {
                return (heading, 25 + fuzzy, idx)
            }
            return nil
        }

        return Array(
            scored
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    return lhs.2 < rhs.2
                }
                .map(\.0)
                .prefix(max(0, limit))
        )
    }

    /// Returns a sanitized new-note title when the user can create and link a brand-new note,
    /// or `nil` when in heading mode, query is empty/unsafe, or an exact candidate already exists.
    public static func creatableNoteTitle(
        for query: LeafspanWikiLinkQuery,
        candidates: [LeafspanWikiLinkCandidate]
    ) -> String? {
        guard !query.isHeadingMode else { return nil }
        let trimmed = query.noteQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains(".."),
              !trimmed.contains(":"),
              !trimmed.contains("["),
              !trimmed.contains("]") else {
            return nil
        }
        let hasExactMatch = candidates.contains { candidate in
            candidate.title.caseInsensitiveCompare(trimmed) == .orderedSame
                || candidate.linkTarget.caseInsensitiveCompare(trimmed) == .orderedSame
        }
        return hasExactMatch ? nil : trimmed
    }

    /// Deterministic fuzzy subsequence score in `1...15`, favoring word-boundary and contiguous hits.
    static func fuzzySubsequenceScore(query: String, target: String) -> Int? {
        let qChars = Array(query)
        let tChars = Array(target)
        guard qChars.count >= 2, qChars.count <= tChars.count else { return nil }

        var qIdx = 0
        var lastMatchIndex = -2
        var boundaryHits = 0
        var contiguousHits = 0

        for tIdx in 0..<tChars.count {
            if tChars[tIdx] == qChars[qIdx] {
                if tIdx == 0 || isWordBoundarySeparator(tChars[tIdx - 1]) {
                    boundaryHits += 1
                }
                if tIdx == lastMatchIndex + 1 {
                    contiguousHits += 1
                }
                lastMatchIndex = tIdx
                qIdx += 1
                if qIdx == qChars.count {
                    break
                }
            }
        }
        guard qIdx == qChars.count else { return nil }
        return min(15, 1 + boundaryHits * 3 + contiguousHits * 2)
    }

    private static func isWordBoundarySeparator(_ ch: Character) -> Bool {
        ch == " " || ch == "-" || ch == "_" || ch == "/" || ch == "."
    }
}

public enum LeafspanWikiLinkApplier {
    public static func applyCandidate(
        _ candidate: LeafspanWikiLinkCandidate,
        for query: LeafspanWikiLinkQuery,
        in text: String
    ) -> (updated: String, nextCaretUTF16: Int)? {
        let replacement = candidate.insertionMarkdown(alias: query.existingAlias)
        return replace(query.replaceRangeUTF16, with: replacement, in: text)
    }

    public static func applyHeading(
        _ heading: String,
        targetLink: String?,
        for query: LeafspanWikiLinkQuery,
        in text: String
    ) -> (updated: String, nextCaretUTF16: Int)? {
        let cleanHeading = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHeading.isEmpty else { return nil }
        let baseTarget = targetLink?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var inner = baseTarget.isEmpty ? "#\(cleanHeading)" : "\(baseTarget)#\(cleanHeading)"
        if let alias = query.existingAlias, !alias.isEmpty {
            inner += "|\(alias)"
        }
        return replace(query.replaceRangeUTF16, with: "[[\(inner)]]", in: text)
    }

    public static func applyCreateAndLink(
        target: String,
        for query: LeafspanWikiLinkQuery,
        in text: String
    ) -> (updated: String, nextCaretUTF16: Int)? {
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTarget.isEmpty else { return nil }
        var inner = cleanTarget
        if let alias = query.existingAlias, !alias.isEmpty {
            inner += "|\(alias)"
        }
        return replace(query.replaceRangeUTF16, with: "[[\(inner)]]", in: text)
    }

    private static func replace(
        _ range: NSRange,
        with replacement: String,
        in text: String
    ) -> (updated: String, nextCaretUTF16: Int)? {
        let ns = text as NSString
        guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= ns.length else {
            return nil
        }
        let updated = ns.replacingCharacters(in: range, with: replacement)
        let caret = range.location + (replacement as NSString).length
        return (updated, caret)
    }
}
