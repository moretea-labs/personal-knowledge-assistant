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

        let inlineRegex = try? NSRegularExpression(
            pattern: #"\]\(([^)\n]+\.pdf#[^)\n]+)\)"#,
            options: [.caseInsensitive]
        )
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

            for (lineIndex, line) in lines.enumerated() {
                if isCancelled() { return [] }
                let destinations = linePDFDestinations(
                    line: line,
                    inlineRegex: inlineRegex,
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

    static func parsePDFDestinationURL(_ rawDestination: String) -> URL? {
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
        inlineRegex: NSRegularExpression?,
        refUseRegex: NSRegularExpression?,
        defs: [String: String]
    ) -> [String] {
        var destinations: [String] = []
        let nsLine = line as NSString
        let fullRange = NSRange(location: 0, length: nsLine.length)
        if let inlineRegex {
            for match in inlineRegex.matches(in: line, range: fullRange) where match.numberOfRanges > 1 {
                destinations.append(nsLine.substring(with: match.range(at: 1)))
            }
        }
        if let refUseRegex, !defs.isEmpty {
            for match in refUseRegex.matches(in: line, range: fullRange) where match.numberOfRanges > 1 {
                let refKey = nsLine.substring(with: match.range(at: 1)).lowercased()
                if let dest = defs[refKey], dest.lowercased().contains(".pdf#") {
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

    private static func extractExcerpt(lines: [String], lineIndex: Int) -> String {
        if let quote = adjacentBlockquoteExcerpt(lines: lines, around: lineIndex) {
            return quote
        }
        guard lineIndex >= 0, lineIndex < lines.count else { return "" }
        let cleaned = stripMarkdownLinkSyntax(lines[lineIndex])
            .replacingOccurrences(of: #"^\s*(?:>+|[-*+]|\d+\.)\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count > 120 {
            return String(cleaned.prefix(117)) + "…"
        }
        return cleaned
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
            var body = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            body = stripMarkdownLinkSyntax(body).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            return body.count > 120 ? String(body.prefix(117)) + "…" : body
        }
        return nil
    }

    private static func stripMarkdownLinkSyntax(_ line: String) -> String {
        var output = line.replacingOccurrences(
            of: #"\[[^\]]*\]\([^)\n]+\.pdf#[^)\n]+\)"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        output = output.replacingOccurrences(
            of: #"\[p\.\s*\d+\]\[[^\]]+\]"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        output = output.replacingOccurrences(
            of: #"\[([^\]]+)\]\([^)\n]+\)"#,
            with: "$1",
            options: .regularExpression
        )
        output = output.replacingOccurrences(
            of: #"\[([^\]]+)\]\[[^\]]+\]"#,
            with: "$1",
            options: .regularExpression
        )
        return output
    }
}
