import Foundation

public struct LeafspanWikiLinkCandidate: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let relativePath: String
    public let linkTarget: String
    public let symbolName: String

    public init(
        title: String,
        relativePath: String,
        linkTarget: String,
        symbolName: String = "doc.text"
    ) {
        self.id = relativePath
        self.title = title
        self.relativePath = relativePath
        self.linkTarget = linkTarget
        self.symbolName = symbolName
    }

    public init(document: LeafspanDocument, workspaceRoot: URL?) {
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
            symbolName: icon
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
        "[[\(linkTarget)]]"
    }

    public var parentFolder: String? {
        let dir = (relativePath as NSString).deletingLastPathComponent
        return dir.isEmpty || dir == "." ? nil : dir
    }
}

public struct LeafspanWikiLinkQuery: Equatable, Sendable {
    public let query: String
    public let replaceRangeUTF16: NSRange

    public init(query: String, replaceRangeUTF16: NSRange) {
        self.query = query
        self.replaceRangeUTF16 = replaceRangeUTF16
    }
}

public enum LeafspanWikiLinkParser {
    /// Detects an active `[[query` immediately preceding `caretUTF16Offset`
    /// on the current line (before any `]]`, `|`, or newline), ignoring YAML
    /// frontmatter, CommonMark fenced code blocks, inline code spans, and
    /// backslash-escaped `\[[` delimiters. If `]]` immediately follows the
    /// caret, `replaceRangeUTF16` includes those closing brackets so replacing
    /// with `[[Target]]` never leaves duplicate `]]]]`.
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

        if isCaretInFrontmatterOrCodeFence(
            in: ns,
            caretUTF16Offset: caretUTF16Offset,
            currentLineStartUTF16: lineRange.location,
            currentLinePrefix: linePrefix
        ) {
            return nil
        }

        let afterOpenStart = linePrefix.index(openStart, offsetBy: 2)
        let afterOpen = String(linePrefix[afterOpenStart...])
        if afterOpen.contains("]]") || afterOpen.contains("\n") || afterOpen.contains("\r") || afterOpen.contains("|") {
            return nil
        }

        let openUTF16Len = (String(linePrefix[..<openStart]) as NSString).length
        let startUTF16 = lineRange.location + openUTF16Len
        var endUTF16 = caretUTF16Offset

        if caretUTF16Offset + 2 <= ns.length,
           ns.substring(with: NSRange(location: caretUTF16Offset, length: 2)) == "]]" {
            endUTF16 += 2
        }

        return LeafspanWikiLinkQuery(
            query: afterOpen.trimmingCharacters(in: .whitespaces),
            replaceRangeUTF16: NSRange(location: startUTF16, length: endUTF16 - startUTF16)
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
                    // Escaped `[` or `` ` `` or `\` cannot open a wikilink or code span.
                    // Keep `\]` visible for `]]` closure checks when already inside `[[`.
                    if escaped == "[" || escaped == "`" || escaped == "\\" {
                        index = linePrefix.index(after: next)
                        continue
                    }
                }
            }

            if ch == "`" {
                let (runEnd, runCount) = backtickRun(in: linePrefix, from: index)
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

    private static func backtickRun(in text: String, from start: String.Index) -> (end: String.Index, count: Int) {
        var cursor = start
        var count = 0
        while cursor < text.endIndex, text[cursor] == "`" {
            count += 1
            cursor = text.index(after: cursor)
        }
        return (cursor, count)
    }

    private static func isCaretInFrontmatterOrCodeFence(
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
            if caretUTF16Offset <= frontmatterEnd {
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
                    .prefix(limit)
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
}
