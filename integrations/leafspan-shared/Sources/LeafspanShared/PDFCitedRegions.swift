import CoreGraphics
import Foundation

public struct LeafspanPDFCitedRegion: Identifiable, Equatable, Sendable {
    public let id: String
    public let sourceNote: URL
    public let sourceTitle: String
    public let lineIndex: Int
    public let anchor: LeafspanPDFSourceAnchor
    public let excerpt: String

    public init(
        id: String,
        sourceNote: URL,
        sourceTitle: String,
        lineIndex: Int,
        anchor: LeafspanPDFSourceAnchor,
        excerpt: String = ""
    ) {
        self.id = id
        self.sourceNote = sourceNote
        self.sourceTitle = sourceTitle
        self.lineIndex = lineIndex
        self.anchor = anchor
        self.excerpt = excerpt
    }
}

public enum LeafspanPDFCitedRegionScanner {
    public struct InlineMarkdownLink: Equatable, Sendable {
        public let range: Range<String.Index>
        public let label: String
        public let destination: String

        public init(range: Range<String.Index>, label: String, destination: String) {
            self.range = range
            self.label = label
            self.destination = destination
        }
    }

    public static func extractCitedRegions(
        for pdfURL: URL,
        in workspaceRoot: URL,
        noteSources: [(url: URL, title: String)],
        isCancelled: () -> Bool = { false }
    ) -> [LeafspanPDFCitedRegion] {
        guard case .success(let validatedPDF) = LeafspanPathSecurity.validateContainedURL(
            pdfURL,
            in: workspaceRoot,
            allowSymlinks: false
        ) else {
            return []
        }
        let canonicalPDF = validatedPDF.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalRoot = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()

        let refUseRegex = try? NSRegularExpression(
            pattern: #"\[[^\]]+\]\[([^\]]+)\]"#
        )

        var regions: [LeafspanPDFCitedRegion] = []
        var seen: Set<String> = []

        for source in noteSources {
            if isCancelled() { return [] }
            guard case .success(let safeNoteURL) = LeafspanPathSecurity.validateContainedURL(
                source.url,
                in: canonicalRoot,
                allowSymlinks: false
            ) else { continue }
            guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: safeNoteURL) else {
                continue
            }
            guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: safeNoteURL),
                  case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
                continue
            }
            let content = decoded.textNormalizedLF
            let defs = referenceDefinitions(in: content)
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let resolvedTitle = source.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? safeNoteURL.deletingPathExtension().lastPathComponent
                : source.title

            var activeFence: LeafspanPreviewCodeFence?
            for (lineIndex, line) in lines.enumerated() {
                if isCancelled() { return [] }
                if let fence = activeFence {
                    if fence.isClosed(by: line) { activeFence = nil }
                    continue
                }
                if let opening = LeafspanPreviewCodeFence.parse(line) {
                    activeFence = opening
                    continue
                }
                let destinations = linePDFDestinations(
                    line: line,
                    refUseRegex: refUseRegex,
                    defs: defs
                )
                guard !destinations.isEmpty else { continue }

                for dest in destinations {
                    guard let linkURL = parsePDFDestinationURL(dest),
                          let resolvedTarget = resolvePDFLink(
                              linkURL,
                              sourceNote: safeNoteURL,
                              workspaceRoot: canonicalRoot
                          ),
                          resolvedTarget == canonicalPDF,
                          let anchor = LeafspanPDFPageReference.anchor(from: linkURL) else {
                        continue
                    }
                    let regionID = "\(safeNoteURL.path):\(lineIndex):\(anchor.fragment)"
                    guard seen.insert(regionID).inserted else { continue }
                    let excerpt = extractExcerpt(lines: lines, lineIndex: lineIndex)
                    regions.append(
                        LeafspanPDFCitedRegion(
                            id: regionID,
                            sourceNote: safeNoteURL,
                            sourceTitle: resolvedTitle,
                            lineIndex: lineIndex,
                            anchor: anchor,
                            excerpt: excerpt
                        )
                    )
                }
            }
        }

        return regions.sorted { lhs, rhs in
            if lhs.anchor.page != rhs.anchor.page {
                return lhs.anchor.page < rhs.anchor.page
            }
            if lhs.sourceTitle != rhs.sourceTitle {
                return lhs.sourceTitle.localizedStandardCompare(rhs.sourceTitle) == .orderedAscending
            }
            return lhs.lineIndex < rhs.lineIndex
        }
    }

    public static func destinationContainsPDFFragment(_ destination: String) -> Bool {
        destination.lowercased().contains(".pdf#")
    }

    /// Scans a single line for inline Markdown `[label](destination)` links while skipping
    /// inline code spans and image embeds, and supporting `<...>` angle-bracket destinations,
    /// balanced parentheses inside filenames, and optional link titles.
    public static func inlineMarkdownLinks(in line: String) -> [InlineMarkdownLink] {
        guard line.contains("["), line.contains("]"), line.contains("(") else { return [] }
        var links: [InlineMarkdownLink] = []
        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]
            if ch == "\\", !isEscaped(line, at: idx) {
                let next = line.index(after: idx)
                idx = next < line.endIndex ? line.index(after: next) : next
                continue
            }
            if ch == "`", !isEscaped(line, at: idx) {
                idx = advancePastInlineCodeSpan(in: line, from: idx)
                continue
            }
            if ch == "[", !isEscaped(line, at: idx), !isImageOrWikiPrefix(line, at: idx) {
                if let parsed = parseInlineMarkdownLink(in: line, from: idx) {
                    links.append(parsed)
                    idx = parsed.range.upperBound
                    continue
                }
            }
            idx = line.index(after: idx)
        }
        return links
    }

    private static func isEscaped(_ text: String, at index: String.Index) -> Bool {
        var backslashes = 0
        var cursor = index
        while cursor > text.startIndex {
            let prev = text.index(before: cursor)
            guard text[prev] == "\\" else { break }
            backslashes += 1
            cursor = prev
        }
        return backslashes % 2 == 1
    }

    private static func isImageOrWikiPrefix(_ text: String, at bracketIndex: String.Index) -> Bool {
        if bracketIndex > text.startIndex {
            let prev = text.index(before: bracketIndex)
            if text[prev] == "!" && !isEscaped(text, at: prev) {
                return true
            }
        }
        let next = text.index(after: bracketIndex)
        if next < text.endIndex && text[next] == "[" {
            return true
        }
        return false
    }

    private static func advancePastInlineCodeSpan(in line: String, from start: String.Index) -> String.Index {
        var openLen = 0
        var cursor = start
        while cursor < line.endIndex && line[cursor] == "`" {
            openLen += 1
            cursor = line.index(after: cursor)
        }
        var scan = cursor
        while scan < line.endIndex {
            if line[scan] == "`" {
                var runLen = 0
                var runEnd = scan
                while runEnd < line.endIndex && line[runEnd] == "`" {
                    runLen += 1
                    runEnd = line.index(after: runEnd)
                }
                if runLen == openLen {
                    return runEnd
                }
                scan = runEnd
            } else {
                scan = line.index(after: scan)
            }
        }
        return cursor
    }

    private static func parseInlineMarkdownLink(in line: String, from start: String.Index) -> InlineMarkdownLink? {
        let labelStart = line.index(after: start)
        var cursor = labelStart
        var labelEnd: String.Index?
        while cursor < line.endIndex {
            let ch = line[cursor]
            if ch == "\\" {
                let next = line.index(after: cursor)
                if next < line.endIndex {
                    cursor = line.index(after: next)
                    continue
                }
                return nil
            }
            if ch == "\n" || ch == "[" {
                return nil
            }
            if ch == "]" {
                labelEnd = cursor
                break
            }
            cursor = line.index(after: cursor)
        }
        guard let closeBracket = labelEnd else { return nil }
        let openParen = line.index(after: closeBracket)
        guard openParen < line.endIndex, line[openParen] == "(" else { return nil }

        let label = String(line[labelStart..<closeBracket])
        var destCursor = skipHorizontalSpaces(in: line, from: line.index(after: openParen))
        guard destCursor < line.endIndex else { return nil }

        if line[destCursor] == "<" {
            let angleStart = line.index(after: destCursor)
            var scan = angleStart
            var angleEnd: String.Index?
            while scan < line.endIndex {
                let ch = line[scan]
                if ch == "\\" {
                    let next = line.index(after: scan)
                    if next < line.endIndex {
                        scan = line.index(after: next)
                        continue
                    }
                    return nil
                }
                if ch == "\n" || ch == "<" {
                    return nil
                }
                if ch == ">" {
                    angleEnd = scan
                    break
                }
                scan = line.index(after: scan)
            }
            guard let closeAngle = angleEnd else { return nil }
            let destination = String(line[angleStart..<closeAngle]).trimmingCharacters(in: .whitespaces)
            guard !destination.isEmpty else { return nil }
            let afterAngle = skipHorizontalSpaces(in: line, from: line.index(after: closeAngle))
            guard let closeParen = skipOptionalLinkTitle(in: line, from: afterAngle),
                  closeParen < line.endIndex,
                  line[closeParen] == ")" else {
                return nil
            }
            let afterClose = line.index(after: closeParen)
            return InlineMarkdownLink(range: start..<afterClose, label: label, destination: destination)
        }

        // Unbracketed destination: support balanced parentheses (e.g. `Paper (2026).pdf#page=1`)
        // and unencoded spaces (e.g. `Study Paper 2026.pdf#page=2`) plus optional trailing title.
        var depth = 1
        let rawStart = destCursor
        var closeParen: String.Index?
        while destCursor < line.endIndex {
            let ch = line[destCursor]
            if ch == "\\" {
                let next = line.index(after: destCursor)
                if next < line.endIndex {
                    destCursor = line.index(after: next)
                    continue
                }
                return nil
            }
            if ch == "\n" {
                return nil
            }
            if ch == "(" {
                depth += 1
            } else if ch == ")" {
                depth -= 1
                if depth == 0 {
                    closeParen = destCursor
                    break
                }
            }
            destCursor = line.index(after: destCursor)
        }
        guard let matchedClose = closeParen else { return nil }
        let rawInside = String(line[rawStart..<matchedClose])
        let destination = stripOptionalTrailingLinkTitle(rawInside)
        guard !destination.isEmpty else { return nil }
        let afterClose = line.index(after: matchedClose)
        return InlineMarkdownLink(range: start..<afterClose, label: label, destination: destination)
    }

    private static func skipHorizontalSpaces(in line: String, from index: String.Index) -> String.Index {
        var cursor = index
        while cursor < line.endIndex && (line[cursor] == " " || line[cursor] == "\t") {
            cursor = line.index(after: cursor)
        }
        return cursor
    }

    private static func skipOptionalLinkTitle(in line: String, from index: String.Index) -> String.Index? {
        guard index < line.endIndex else { return nil }
        let quote = line[index]
        guard quote == "\"" || quote == "'" || quote == "(" else {
            return index
        }
        let closeQuote: Character = (quote == "(") ? ")" : quote
        var cursor = line.index(after: index)
        while cursor < line.endIndex {
            let ch = line[cursor]
            if ch == "\\" {
                let next = line.index(after: cursor)
                if next < line.endIndex {
                    cursor = line.index(after: next)
                    continue
                }
                return nil
            }
            if ch == "\n" {
                return nil
            }
            if ch == closeQuote {
                return skipHorizontalSpaces(in: line, from: line.index(after: cursor))
            }
            cursor = line.index(after: cursor)
        }
        return nil
    }

    private static func stripOptionalTrailingLinkTitle(_ rawInside: String) -> String {
        var dest = rawInside.trimmingCharacters(in: .whitespaces)
        if let titleRange = dest.range(of: #"(\s+(?:"[^"]*"|'[^']*'))$"#, options: .regularExpression) {
            dest = String(dest[..<titleRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return dest
    }

    private static func referenceDefinitions(in content: String) -> [String: String] {
        let pattern = #"(?m)^\s*\[([^\]]+)\]:\s*(?:<([^>\n]+)>|(\S+))(?:\s+.*)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
        let ns = content as NSString
        let matches = regex.matches(in: content, range: NSRange(location: 0, length: ns.length))
        var defs: [String: String] = [:]
        for match in matches where match.numberOfRanges >= 4 {
            let key = ns.substring(with: match.range(at: 1)).lowercased()
            let angleRange = match.range(at: 2)
            let bareRange = match.range(at: 3)
            let dest: String
            if angleRange.location != NSNotFound {
                dest = ns.substring(with: angleRange)
            } else if bareRange.location != NSNotFound {
                dest = ns.substring(with: bareRange)
            } else {
                continue
            }
            defs[key] = dest
        }
        return defs
    }

    public static func parsePDFDestinationURL(_ rawDestination: String) -> URL? {
        var trimmed = rawDestination.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), trimmed.hasSuffix(">"), trimmed.count >= 2 {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://"), let direct = URL(string: trimmed) {
            return direct
        }
        guard let hashIndex = trimmed.firstIndex(of: "#") else {
            let normalized = trimmed.removingPercentEncoding ?? trimmed
            return normalized.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap(URL.init(string:))
        }
        let pathPart = String(trimmed[..<hashIndex])
        let fragmentPart = String(trimmed[trimmed.index(after: hashIndex)...])
        let normalizedPath = pathPart.removingPercentEncoding ?? pathPart
        guard let encodedPath = normalizedPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "\(encodedPath)#\(fragmentPart)")
    }

    private static func linePDFDestinations(
        line: String,
        refUseRegex: NSRegularExpression?,
        defs: [String: String]
    ) -> [String] {
        var destinations = inlineMarkdownLinks(in: line)
            .map(\.destination)
            .filter(destinationContainsPDFFragment)
        if let refUseRegex, !defs.isEmpty {
            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            for match in refUseRegex.matches(in: line, range: fullRange) where match.numberOfRanges > 1 {
                let refKey = nsLine.substring(with: match.range(at: 1)).lowercased()
                if let dest = defs[refKey], destinationContainsPDFFragment(dest) {
                    destinations.append(dest)
                }
            }
        }
        return destinations
    }

    private static func resolvePDFLink(
        _ link: URL,
        sourceNote: URL,
        workspaceRoot: URL
    ) -> URL? {
        guard link.scheme == nil || link.scheme == "file" else { return nil }
        let rawPath = link.path.removingPercentEncoding ?? link.path
        guard !rawPath.isEmpty else { return nil }
        let isRootRelative = rawPath.hasPrefix("/")
        let relativePath = isRootRelative ? String(rawPath.dropFirst()) : rawPath
        guard !relativePath.isEmpty else { return nil }

        let baseDir = isRootRelative ? workspaceRoot : sourceNote.deletingLastPathComponent()
        let candidate = baseDir.appendingPathComponent(relativePath)
        if case .success(let validated) = LeafspanPathSecurity.validateContainedURL(
            candidate,
            in: workspaceRoot,
            allowSymlinks: false
        ) {
            return validated.standardizedFileURL.resolvingSymlinksInPath()
        }

        if !isRootRelative {
            let rootFallback = workspaceRoot.appendingPathComponent(relativePath)
            if case .success(let validatedFallback) = LeafspanPathSecurity.validateContainedURL(
                rootFallback,
                in: workspaceRoot,
                allowSymlinks: false
            ) {
                return validatedFallback.standardizedFileURL.resolvingSymlinksInPath()
            }
        }
        return nil
    }

    public static func citedRegionExcerpt(fromLine line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(
            of: #"^(?:>\s*)+|^(?:[-*+]\s+(?:\[[ xX]\]\s+)?|\d+[.)]\s+|#{1,6}\s+)"#,
            with: "",
            options: .regularExpression
        )
        let strippedInline = replaceInlineMarkdownLinks(in: text, stripPDFCitations: true)
        let strippedRef = strippedInline.replacingOccurrences(
            of: #"\s*\[[^\]]+\]\[[^\]]+\]"#,
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        if !strippedRef.isEmpty {
            text = strippedRef
        } else {
            text = replaceInlineMarkdownLinks(in: text, stripPDFCitations: false)
                .replacingOccurrences(
                    of: #"\[([^\]]+)\]\[[^\]]+\]"#,
                    with: "$1",
                    options: .regularExpression
                )
        }
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > 120 {
            return String(text.prefix(117)) + "…"
        }
        return text
    }

    private static func extractExcerpt(lines: [String], lineIndex: Int) -> String {
        if let quote = adjacentBlockquoteExcerpt(lines: lines, around: lineIndex) {
            return quote
        }
        guard lineIndex >= 0, lineIndex < lines.count else { return "" }
        return citedRegionExcerpt(fromLine: lines[lineIndex])
    }

    private static func adjacentBlockquoteExcerpt(lines: [String], around lineIndex: Int) -> String? {
        var candidates = [lineIndex - 1]
        if lineIndex >= 2, lines[lineIndex - 1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            candidates.append(lineIndex - 2)
        }
        candidates.append(lineIndex + 1)
        for idx in candidates where idx >= 0 && idx < lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(">") else { continue }
            let body = citedRegionExcerpt(fromLine: trimmed)
            guard !body.isEmpty else { continue }
            return body
        }
        return nil
    }

    private static func replaceInlineMarkdownLinks(in line: String, stripPDFCitations: Bool) -> String {
        let links = inlineMarkdownLinks(in: line)
        guard !links.isEmpty else { return line }
        var output = line
        for link in links.reversed() {
            let replacement = (stripPDFCitations && destinationContainsPDFFragment(link.destination))
                ? ""
                : link.label
            output.replaceSubrange(link.range, with: replacement)
        }
        return output
    }
}
