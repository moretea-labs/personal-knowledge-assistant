import Foundation
import LeafspanShared

/// Composes clean Reference-style Markdown PDF citations (`[p.12][pdf-1]` in body,
/// `[pdf-1]: /path.pdf#page=12&sel=...` at document bottom), compacts verbose PDF
/// links for Read-mode micro-badge rendering, and extracts cited PDF regions for
/// bidirectional PDF -> Note navigation.
enum PDFCitationReferenceComposer {
    static func destination(
        for pdf: URL,
        page: Int,
        root: URL,
        anchor: PDFSourceAnchor? = nil
    ) -> String? {
        guard let full = PDFPageReference.markdown(for: pdf, page: page, root: root, anchor: anchor),
              let openParen = full.lastIndex(of: "("),
              full.hasSuffix(")") else { return nil }
        let start = full.index(after: openParen)
        let end = full.index(before: full.endIndex)
        guard start < end else { return nil }
        return String(full[start..<end])
    }

    /// Find the next unused `pdf-N` reference identifier in a Markdown document.
    static func nextReferenceID(in markdown: String) -> String {
        let pattern = #"\[pdf-(\d+)\]:"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return "pdf-1" }
        let ns = markdown as NSString
        let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
        var maxIndex = 0
        for match in matches where match.numberOfRanges > 1 {
            let numStr = ns.substring(with: match.range(at: 1))
            if let num = Int(numStr), num > maxIndex {
                maxIndex = num
            }
        }
        return "pdf-\(maxIndex + 1)"
    }

    /// Insert a clean Reference-style citation at the end of `markdown` (body gets
    /// `> quote [p.12][pdf-N]`, bottom gets `[pdf-N]: /encoded/path.pdf#page=12&sel=...`).
    static func appendingReferenceCitation(
        quote: String?,
        commentary: String? = nil,
        destination: String,
        page: Int,
        to markdown: String
    ) -> String {
        let refID = nextReferenceID(in: markdown)
        let inlineTag = "[p.\(page)][\(refID)]"
        let defLine = "[\(refID)]: \(destination)"

        var blockParts: [String] = []
        if let rawQuote = quote?.trimmingCharacters(in: .whitespacesAndNewlines), !rawQuote.isEmpty {
            let normalized = rawQuote
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
            var quoted = lines.map { "> \($0)" }
            if !quoted.isEmpty {
                quoted[quoted.count - 1] += " \(inlineTag)"
            }
            blockParts.append(quoted.joined(separator: "\n"))
        } else {
            blockParts.append(inlineTag)
        }
        if let rawNote = commentary?.trimmingCharacters(in: .whitespacesAndNewlines), !rawNote.isEmpty {
            blockParts.append(rawNote)
        }
        let bodyAddition = blockParts.joined(separator: "\n\n")

        // Keep reference definitions grouped at the very bottom of the document.
        let normalizedMarkdown = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let existingLines = normalizedMarkdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var splitIndex = existingLines.count
        while splitIndex > 0 {
            let trimmed = existingLines[splitIndex - 1].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.range(of: #"^\[pdf-\d+\]:\s+\S+"#, options: .regularExpression) != nil {
                splitIndex -= 1
            } else {
                break
            }
        }

        let bodySlice = existingLines[0..<splitIndex].joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trailingDefs = existingLines[splitIndex..<existingLines.count]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var allDefs = trailingDefs
        allDefs.append(defLine)

        if bodySlice.isEmpty {
            return "\(bodyAddition)\n\n\(allDefs.joined(separator: "\n"))\n"
        }
        return "\(bodySlice)\n\n\(bodyAddition)\n\n\(allDefs.joined(separator: "\n"))\n"
    }

    /// Compact verbose inline PDF links (`[Book.pdf · p. 12](/path.pdf#page=12...)`)
    /// and reference-style PDF links (`[p.12][pdf-1]`) into sleek typographic micro-badges
    /// (`[↗ p.12](...)`), and fold detached citation-above-quote lines onto the end of their
    /// blockquote so every citation visually anchors to its quoted passage in Read mode.
    private static func shortPDFSourceName(from destination: String) -> String? {
        let pathPart = destination.split(separator: "#", maxSplits: 1).first.map(String.init) ?? destination
        let decoded = pathPart.removingPercentEncoding ?? pathPart
        let fileName = (decoded as NSString).lastPathComponent
        guard !fileName.isEmpty else { return nil }
        let stem = (fileName as NSString).deletingPathExtension
        let clean = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if clean.count <= 22 {
            return clean
        }
        return String(clean.prefix(21)) + "…"
    }

    static func compactPDFLinksForPreview(in markdown: String) -> String {
        let defs = referenceDefinitions(in: markdown)
        let compactedInline = compactInlinePDFLinks(in: markdown)
        let compactedRefs = compactReferencePDFLinks(in: compactedInline, definitions: defs)
        return foldDetachedCitationBadges(in: compactedRefs)
    }

    private static func compactInlinePDFLinks(in markdown: String) -> String {
        let inlinePattern = #"\[[^\]\n]*?\.pdf(?:\s*·\s*|\s+)p\.\s*(\d+)\]\(([^)\n]+\.pdf#[^)\n]+)\)"#
        guard let regex = try? NSRegularExpression(pattern: inlinePattern, options: [.caseInsensitive]) else {
            return markdown
        }
        var output = markdown
        let ns = output as NSString
        let matches = regex.matches(in: output, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() where match.numberOfRanges > 2 {
            let page = ns.substring(with: match.range(at: 1))
            let dest = ns.substring(with: match.range(at: 2))
            let label: String
            if let source = shortPDFSourceName(from: dest) {
                label = "[↗ \(source) · p.\(page)](\(dest))"
            } else {
                label = "[↗ p.\(page)](\(dest))"
            }
            if let swiftRange = Range(match.range, in: output) {
                output.replaceSubrange(swiftRange, with: label)
            }
        }
        return output
    }

    private static func compactReferencePDFLinks(
        in markdown: String,
        definitions: [String: String]
    ) -> String {
        let refPattern = #"\[p\.(\d+)\]\[(pdf-\d+)\]"#
        guard let regex = try? NSRegularExpression(pattern: refPattern, options: [.caseInsensitive]) else {
            return markdown
        }
        var output = markdown
        let ns = output as NSString
        let matches = regex.matches(in: output, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() where match.numberOfRanges > 2 {
            let page = ns.substring(with: match.range(at: 1))
            let refID = ns.substring(with: match.range(at: 2))
            let label: String
            if let dest = definitions[refID.lowercased()], let source = shortPDFSourceName(from: dest) {
                label = "[↗ \(source) · p.\(page)][\(refID)]"
            } else {
                label = "[↗ p.\(page)][\(refID)]"
            }
            if let swiftRange = Range(match.range, in: output) {
                output.replaceSubrange(swiftRange, with: label)
            }
        }
        return output
    }

    /// Fold detached standalone `[↗ ...p.N](...)` or `[↗ ...p.N][pdf-i]` lines that sit
    /// directly above a blockquote (`> ...`) or immediately above a single note line
    /// so the citation badge sits inline at the end of its paragraph instead of floating.
    private static func foldDetachedCitationBadges(in markdown: String) -> String {
        let standaloneBadgeRegex = try? NSRegularExpression(
            pattern: #"^\s*(\[↗ [^\]\n]*p\.\d+\](?:\([^)\n]+\)|\[[^\]\n]+\]))\s*$"#
        )
        let normalizedMarkdown = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalizedMarkdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var merged: [String] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let nsLine = line as NSString
            if let regex = standaloneBadgeRegex,
               let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)),
               match.numberOfRanges > 1,
               let folded = foldDetachedBadge(
                   nsLine.substring(with: match.range(at: 1)),
                   from: i,
                   in: lines
               ) {
                merged.append(contentsOf: folded.lines)
                i = folded.nextIndex
                continue
            }
            merged.append(line)
            i += 1
        }
        return merged.joined(separator: "\n")
    }

    private static func foldDetachedBadge(
        _ badge: String,
        from index: Int,
        in lines: [String]
    ) -> (lines: [String], nextIndex: Int)? {
        var nextIdx = index + 1
        var skippedBlank = false
        if nextIdx < lines.count && lines[nextIdx].trimmingCharacters(in: .whitespaces).isEmpty {
            nextIdx += 1
            skippedBlank = true
        }
        if nextIdx < lines.count && lines[nextIdx].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
            var quoteEnd = nextIdx
            while quoteEnd + 1 < lines.count
                    && lines[quoteEnd + 1].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                quoteEnd += 1
            }
            var foldedLines = Array(lines[nextIdx..<quoteEnd])
            foldedLines.append("\(lines[quoteEnd])  \(badge)")
            return (foldedLines, quoteEnd + 1)
        }
        guard !skippedBlank, index + 1 < lines.count else { return nil }
        let nextTrimmed = lines[index + 1].trimmingCharacters(in: .whitespaces)
        guard !nextTrimmed.isEmpty,
              !nextTrimmed.hasPrefix("#"),
              !nextTrimmed.hasPrefix("```"),
              !nextTrimmed.hasPrefix("[") else {
            return nil
        }
        return (["\(lines[index + 1])  \(badge)"], index + 2)
    }

    /// Parse all `[ref]: /path.pdf#...` reference definitions in a Markdown string.
    static func referenceDefinitions(in markdown: String) -> [String: String] {
        let pattern = #"^\s*\[([^\]]+)\]:\s*(?:<([^>\n]+)>|(\S+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else {
            return [:]
        }
        let ns = markdown as NSString
        let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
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

    /// Extract all anchored regions of `pdf` referenced by workspace backlink notes
    /// (supporting both inline links and Reference-style definitions) for Phase 3
    /// bidirectional PDF -> Note jump.
    static func extractCitedRegions(
        for pdf: URL,
        in root: URL,
        backlinks: [NoteBacklink]
    ) -> [PDFCitedRegion] {
        let canonicalPDF = pdf.standardizedFileURL.resolvingSymlinksInPath()
        var regions: [PDFCitedRegion] = []
        var seen: Set<String> = []

        let refUseRegex = try? NSRegularExpression(pattern: #"\[[^\]]+\]\[([^\]]+)\]"#)

        for backlink in backlinks {
            guard !Task.isCancelled else { return [] }
            guard let content = WorkspaceFiles.readDecodedMarkdownSync(at: backlink.source)?.textNormalizedLF else { continue }
            let defs = referenceDefinitions(in: content)
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var activeFence: LeafspanPreviewCodeFence?
            for (lineIndex, line) in lines.enumerated() {
                if let fence = activeFence {
                    if fence.isClosed(by: line) { activeFence = nil }
                    continue
                }
                if let opening = LeafspanPreviewCodeFence.parse(line) {
                    activeFence = opening
                    continue
                }
                var destinations = LeafspanPDFCitedRegionScanner.inlineMarkdownLinks(in: line)
                    .map(\.destination)
                    .filter(LeafspanPDFCitedRegionScanner.destinationContainsPDFFragment)
                if let refUseRegex, !defs.isEmpty {
                    let nsLine = line as NSString
                    let fullRange = NSRange(location: 0, length: nsLine.length)
                    for m in refUseRegex.matches(in: line, range: fullRange) where m.numberOfRanges > 1 {
                        let refKey = nsLine.substring(with: m.range(at: 1)).lowercased()
                        if let dest = defs[refKey],
                           LeafspanPDFCitedRegionScanner.destinationContainsPDFFragment(dest) {
                            destinations.append(dest)
                        }
                    }
                }
                for dest in destinations {
                    guard let url = parsePDFDestinationURL(dest),
                          let resolved = WorkspaceFiles.resolve(url, from: backlink.source, in: root),
                          resolved.standardizedFileURL.resolvingSymlinksInPath() == canonicalPDF,
                          let anchor = PDFPageReference.anchor(from: url) else { continue }
                    let regionID = "\(backlink.source.path):\(lineIndex):\(anchor.fragment)"
                    guard seen.insert(regionID).inserted else { continue }
                    regions.append(PDFCitedRegion(
                        id: regionID,
                        sourceNote: backlink.source.standardizedFileURL,
                        sourceTitle: backlink.title,
                        lineIndex: lineIndex,
                        anchor: anchor,
                        excerpt: citedRegionExcerpt(fromLine: line)
                    ))
                }
            }
        }
        return regions
    }

    static func citedRegionExcerpt(fromLine line: String) -> String {
        LeafspanPDFCitedRegionScanner.citedRegionExcerpt(fromLine: line)
    }

    static func parsePDFDestinationURL(_ rawDestination: String) -> URL? {
        LeafspanPDFCitedRegionScanner.parsePDFDestinationURL(rawDestination)
    }
}
