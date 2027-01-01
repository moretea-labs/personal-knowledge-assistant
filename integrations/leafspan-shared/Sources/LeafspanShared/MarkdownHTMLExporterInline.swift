import Foundation

/// Per-export context that caches and budget-caps local raster images inlined as `data:` URIs.
final class LeafspanMarkdownHTMLAssetInliner {
    static let defaultMaxSingleImageBytes = 10 * 1024 * 1024
    static let defaultMaxTotalBytes = 25 * 1024 * 1024

    let leafnotePreviewRenderer: (@Sendable (_ packageURL: URL, _ pageIndex: Int) -> Data?)?
    private let maxSingleImageBytes: Int
    private var remainingBudgetBytes: Int
    private var cache: [String: String] = [:]

    init(
        maxSingleImageBytes: Int = defaultMaxSingleImageBytes,
        maxTotalBytes: Int = defaultMaxTotalBytes,
        leafnotePreviewRenderer: (@Sendable (_ packageURL: URL, _ pageIndex: Int) -> Data?)? = nil
    ) {
        self.maxSingleImageBytes = max(1, maxSingleImageBytes)
        self.remainingBudgetBytes = max(0, maxTotalBytes)
        self.leafnotePreviewRenderer = leafnotePreviewRenderer
    }

    func cachedDataURI(forKey key: String) -> String? {
        cache[key]
    }

    func storeInlineData(_ data: Data, mimeType: String, cacheKey: String) -> String? {
        if let cached = cache[cacheKey] {
            return cached
        }
        guard !data.isEmpty,
              data.count <= maxSingleImageBytes,
              data.count <= remainingBudgetBytes else {
            return nil
        }
        remainingBudgetBytes -= data.count
        let dataURI = "data:\(mimeType);base64,\(data.base64EncodedString())"
        cache[cacheKey] = dataURI
        return dataURI
    }

    func inlineDataURIIfSafe(for rawTarget: String, baseURL: URL?) -> String? {
        guard let baseURL else { return nil }
        let baseDir = baseURL.deletingLastPathComponent().standardizedFileURL
        guard let candidateURL = resolvedLocalCandidateURL(rawTarget, baseDir: baseDir),
              let mimeType = Self.mimeType(forExtension: candidateURL.pathExtension.lowercased()),
              case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
                candidateURL,
                in: baseDir,
                allowSymlinks: false
              ) else {
            return nil
        }

        if let cached = cache[validatedURL.path] {
            return cached
        }
        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedURL),
              !LeafspanCloudFileInspector.isDataless(validatedURL),
              let values = try? validatedURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
              ),
              values.isRegularFile == true,
              values.isSymbolicLink != true else {
            return nil
        }
        if let fileSize = values.fileSize,
           (fileSize <= 0 || fileSize > maxSingleImageBytes || fileSize > remainingBudgetBytes) {
            return nil
        }
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: validatedURL),
              !data.isEmpty,
              data.count <= maxSingleImageBytes,
              data.count <= remainingBudgetBytes else {
            return nil
        }
        remainingBudgetBytes -= data.count
        let dataURI = "data:\(mimeType);base64,\(data.base64EncodedString())"
        cache[validatedURL.path] = dataURI
        return dataURI
    }

    private func resolvedLocalCandidateURL(_ rawTarget: String, baseDir: URL) -> URL? {
        let lower = rawTarget.lowercased()
        if lower.hasPrefix("file://") {
            guard let parsed = URL(string: rawTarget), parsed.isFileURL else { return nil }
            return parsed
        }
        if let relative = URL(string: rawTarget, relativeTo: baseDir)?.absoluteURL, relative.isFileURL {
            return relative
        }
        return baseDir.appendingPathComponent(rawTarget, isDirectory: false)
    }

    private static func mimeType(forExtension ext: String) -> String? {
        switch ext {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        default: return nil
        }
    }
}

enum LeafspanMarkdownHTMLInlineRenderer {
    static func renderInline(
        _ raw: String,
        references: [String: String],
        baseURL: URL?,
        assetInliner: LeafspanMarkdownHTMLAssetInliner? = nil
    ) -> (html: String, hasMath: Bool) {
        var placeholders: [String] = []
        var hasMath = false

        func stash(_ html: String) -> String {
            let idx = placeholders.count
            placeholders.append(html)
            return "\u{0000}PH\(idx)\u{0000}"
        }

        var working = raw.replacingOccurrences(of: "\u{0000}", with: "")

        // 1. Inline code spans (supports single and multi-backtick runs)
        working = stashInlineCodeSpans(in: working, stash: stash)

        // 2. Inline math $...$ (avoiding currency amounts/ranges, $$ runs, and escaped $)
        working = stashInlineMathSpans(in: working, hasMath: &hasMath, stash: stash)

        // 3. Images ![alt](src) (supports balanced parentheses, <...> destinations, and .leafnote embeds)
        working = LeafspanMarkdownHTMLInlineLinks.replaceInlineLinks(in: working, imagesOnly: true) { alt, rawTarget in
            let (pathPart, _) = LeafspanMarkdownAttachmentDestination.splitPathAndFragment(rawTarget)
            if LeafspanMarkdownHTMLLeafnoteEmbedRenderer.isLeafnotePath(pathPart) {
                let fallbackAlt = LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(
                    pathPart,
                    strippingExtension: true
                )
                let label = alt.isEmpty ? (fallbackAlt.isEmpty ? pathPart : fallbackAlt) : alt
                if isSafeExportURL(pathPart, allowDataImage: false),
                   let dataURI = LeafspanMarkdownHTMLLeafnoteEmbedRenderer.inlinePNGDataURI(
                       for: rawTarget,
                       baseURL: baseURL,
                       assetInliner: assetInliner
                   ) {
                    return stash(renderLeafnoteEmbedHTML(dataURI: dataURI, caption: label))
                }
                return stash("<span class=\"wikilink\">\(escapeHTML(label))</span>")
            }
            guard isSafeExportURL(rawTarget, allowDataImage: true) else {
                return stash(escapeHTML(alt))
            }
            let resolved = resolveResourceURL(rawTarget, baseURL: baseURL, assetInliner: assetInliner)
            return stash("<img src=\"\(escapeAttribute(resolved))\" alt=\"\(escapeAttribute(alt))\">")
        }

        // 4. Embedded wikilinks ![[Target]] or ![[Target|Alias]] (raster images & .leafnote embeds)
        working = replaceWikilinks(
            in: working,
            embedsOnly: true,
            baseURL: baseURL,
            assetInliner: assetInliner,
            stash: stash
        )

        // 5. Reference-style images ![alt][ref] and links [label][ref] (including [p.1][pdf-1])
        working = replaceReferenceLinksAndImages(
            in: working,
            references: references,
            baseURL: baseURL,
            assetInliner: assetInliner,
            stash: stash
        )

        // 6. Inline links [label](url) (supports balanced parentheses and <...> destinations)
        working = LeafspanMarkdownHTMLInlineLinks.replaceInlineLinks(in: working, imagesOnly: false) { label, url in
            let formattedLabel = applyInlineEmphasis(escapeHTML(label))
            guard isSafeExportURL(url, allowDataImage: false) else {
                return stash(formattedLabel)
            }
            if url.lowercased().contains(".pdf#page=") {
                return stash("<span class=\"pdf-cite\" title=\"\(escapeAttribute(url))\">↗ \(formattedLabel)</span>")
            }
            return stash("<a href=\"\(escapeAttribute(url))\">\(formattedLabel)</a>")
        }

        // 7. Wikilinks [[Target]] or [[Target|Alias]]
        working = replaceWikilinks(
            in: working,
            embedsOnly: false,
            baseURL: nil,
            assetInliner: nil,
            stash: stash
        )

        // Escape remaining raw HTML
        working = applyInlineEmphasis(escapeHTML(working))

        // Restore stashed HTML tokens in reverse order so nested placeholders (e.g. linked images/code) expand cleanly.
        for idx in placeholders.indices.reversed() {
            working = working.replacingOccurrences(of: "\u{0000}PH\(idx)\u{0000}", with: placeholders[idx])
        }
        return (working, hasMath)
    }

    static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    static func escapeAttribute(_ text: String) -> String {
        escapeHTML(text)
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func applyInlineEmphasis(_ escapedText: String) -> String {
        var working = escapedText
        working = replaceRegex(working, pattern: #"\*\*(?=\S)(.+?)(?<=\S)\*\*(?!\*)"#) { "<strong>\($0[1])</strong>" }
        working = replaceRegex(working, pattern: #"(?<![_\p{L}\p{N}])__(?=\S)(.+?)(?<=\S)__(?![_\p{L}\p{N}])"#) { "<strong>\($0[1])</strong>" }
        working = replaceRegex(working, pattern: #"(?<!\*)\*(?!\*)(?=\S)([^\*\n]+?)(?<=\S)\*"#) { "<em>\($0[1])</em>" }
        working = replaceRegex(working, pattern: #"~~(?=\S)([^~\n]+?)(?<=\S)~~"#) { "<del>\($0[1])</del>" }
        return working
    }

    private static func stashInlineCodeSpans(
        in input: String,
        stash: (String) -> String
    ) -> String {
        guard input.contains("`") else { return input }
        let chars = Array(input)
        let count = chars.count
        var out = ""
        out.reserveCapacity(count)
        var i = 0

        while i < count {
            guard chars[i] == "`", !LeafspanMarkdownHTMLInlineLinks.isEscaped(chars, at: i) else {
                out.append(chars[i])
                i += 1
                continue
            }
            var openLen = 0
            while i + openLen < count && chars[i + openLen] == "`" {
                openLen += 1
            }
            var scan = i + openLen
            var closeStart: Int?
            while scan < count {
                if chars[scan] == "`" {
                    var runLen = 0
                    while scan + runLen < count && chars[scan + runLen] == "`" {
                        runLen += 1
                    }
                    if runLen == openLen {
                        closeStart = scan
                        break
                    }
                    scan += runLen
                } else {
                    scan += 1
                }
            }
            guard let closeIdx = closeStart else {
                out.append(contentsOf: chars[i..<(i + openLen)])
                i += openLen
                continue
            }
            var inner = String(chars[(i + openLen)..<closeIdx])
            if inner.count >= 2 && inner.hasPrefix(" ") && inner.hasSuffix(" ") && inner.contains(where: { $0 != " " }) {
                inner = String(inner.dropFirst().dropLast())
            }
            out += stash("<code>\(escapeHTML(inner))</code>")
            i = closeIdx + openLen
        }
        return out
    }

    private static func stashInlineMathSpans(
        in input: String,
        hasMath: inout Bool,
        stash: (String) -> String
    ) -> String {
        guard input.contains("$") else { return input }
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            if chars[i] == "\\" && i + 1 < n {
                let next = chars[i + 1]
                if next == "\\" || next == "$" {
                    out.append(chars[i])
                    out.append(next)
                    i += 2
                    continue
                }
            }
            if chars[i] == "$" {
                if i + 1 < n && chars[i + 1] == "$" {
                    out.append("$$")
                    i += 2
                    continue
                }
                if let match = LeafspanMarkdownMathPreprocessor.matchInlineMathSpan(in: chars, from: i) {
                    hasMath = true
                    let expr = match.expression
                    out += stash("<span class=\"leafspan-math-inline\" data-math=\"\(escapeAttribute(expr))\">\(escapeHTML(expr))</span>")
                    i = match.nextIndex
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func replaceReferenceLinksAndImages(
        in input: String,
        references: [String: String],
        baseURL: URL?,
        assetInliner: LeafspanMarkdownHTMLAssetInliner?,
        stash: (String) -> String
    ) -> String {
        guard !references.isEmpty, input.contains("[") else { return input }
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            let isImage = i + 1 < n && chars[i] == "!" && chars[i + 1] == "["
            let isLink = chars[i] == "[" && !(i > 0 && chars[i - 1] == "!")
            if (isImage || isLink),
               !LeafspanMarkdownHTMLInlineLinks.isEscaped(chars, at: i),
               let parsed = parseBracketPair(chars, from: i + (isImage ? 2 : 1)) {
                let key = parsed.second.trimmingCharacters(in: .whitespaces).lowercased()
                if let target = references[key] {
                    if isImage {
                        let (pathPart, _) = LeafspanMarkdownAttachmentDestination.splitPathAndFragment(target)
                        if LeafspanMarkdownHTMLLeafnoteEmbedRenderer.isLeafnotePath(pathPart) {
                            let fallbackAlt = LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(
                                pathPart,
                                strippingExtension: true
                            )
                            let label = parsed.first.isEmpty ? (fallbackAlt.isEmpty ? pathPart : fallbackAlt) : parsed.first
                            if isSafeExportURL(pathPart, allowDataImage: false),
                               let dataURI = LeafspanMarkdownHTMLLeafnoteEmbedRenderer.inlinePNGDataURI(
                                   for: target,
                                   baseURL: baseURL,
                                   assetInliner: assetInliner
                               ) {
                                out += stash(renderLeafnoteEmbedHTML(dataURI: dataURI, caption: label))
                            } else {
                                out += stash("<span class=\"wikilink\">\(escapeHTML(label))</span>")
                            }
                        } else if isSafeExportURL(target, allowDataImage: true) {
                            let resolved = resolveResourceURL(target, baseURL: baseURL, assetInliner: assetInliner)
                            out += stash("<img src=\"\(escapeAttribute(resolved))\" alt=\"\(escapeAttribute(parsed.first))\">")
                        } else {
                            out += stash(escapeHTML(parsed.first))
                        }
                    } else {
                        let formattedLabel = applyInlineEmphasis(escapeHTML(parsed.first))
                        if !isSafeExportURL(target, allowDataImage: false) {
                            out += stash(formattedLabel)
                        } else if target.lowercased().contains(".pdf") {
                            out += stash("<span class=\"pdf-cite\" title=\"\(escapeAttribute(target))\">↗ \(formattedLabel)</span>")
                        } else {
                            out += stash("<a href=\"\(escapeAttribute(target))\">\(formattedLabel)</a>")
                        }
                    }
                    i = parsed.nextIndex
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func parseBracketPair(
        _ chars: [Character],
        from firstStart: Int
    ) -> (first: String, second: String, nextIndex: Int)? {
        let n = chars.count
        guard let firstEnd = findSimpleClosingBracket(chars, from: firstStart),
              firstEnd + 1 < n,
              chars[firstEnd + 1] == "[",
              let secondEnd = findSimpleClosingBracket(chars, from: firstEnd + 2) else {
            return nil
        }
        let first = String(chars[firstStart..<firstEnd])
        let second = String(chars[(firstEnd + 2)..<secondEnd])
        guard !first.isEmpty, !second.isEmpty else { return nil }
        return (first, second, secondEnd + 1)
    }

    private static func findSimpleClosingBracket(_ chars: [Character], from start: Int) -> Int? {
        var j = start
        while j < chars.count {
            let ch = chars[j]
            if ch == "\n" || ch == "[" { return nil }
            if ch == "\\" && j + 1 < chars.count {
                j += 2
                continue
            }
            if ch == "]" { return j }
            j += 1
        }
        return nil
    }

    private static func isRasterImageExtension(_ path: String) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp":
            return true
        default:
            return false
        }
    }

    private static func replaceWikilinks(
        in input: String,
        embedsOnly: Bool,
        baseURL: URL?,
        assetInliner: LeafspanMarkdownHTMLAssetInliner?,
        stash: (String) -> String
    ) -> String {
        guard input.contains("[[") else { return input }
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            let isEmbed = i + 2 < n && chars[i] == "!" && chars[i + 1] == "[" && chars[i + 2] == "["
            let isWiki = i + 1 < n && chars[i] == "[" && chars[i + 1] == "[" && !(i > 0 && chars[i - 1] == "!")
            let matchesKind = embedsOnly ? isEmbed : isWiki
            if matchesKind, !LeafspanMarkdownHTMLInlineLinks.isEscaped(chars, at: i) {
                let bodyStart = i + (embedsOnly ? 3 : 2)
                var j = bodyStart
                var closedAt: Int?
                while j + 1 < n {
                    if chars[j] == "\n" { break }
                    if chars[j] == "]" && chars[j + 1] == "]" {
                        closedAt = j
                        break
                    }
                    j += 1
                }
                if let closeIdx = closedAt, closeIdx > bodyStart {
                    let inner = String(chars[bodyStart..<closeIdx])
                    let rawTarget: String
                    let explicitAlias: String?
                    let label: String
                    if let pipe = inner.firstIndex(of: "|") {
                        let target = String(inner[..<pipe]).trimmingCharacters(in: .whitespaces)
                        let alias = String(inner[inner.index(after: pipe)...]).trimmingCharacters(in: .whitespaces)
                        rawTarget = target
                        explicitAlias = alias.isEmpty ? nil : alias
                        label = (!target.isEmpty && !alias.isEmpty) ? alias : inner
                    } else {
                        rawTarget = inner.trimmingCharacters(in: .whitespaces)
                        explicitAlias = nil
                        label = inner
                    }
                    if !label.isEmpty && !inner.hasPrefix("|") {
                        if embedsOnly {
                            let (pathPart, _) = LeafspanMarkdownAttachmentDestination.splitPathAndFragment(rawTarget)
                            if !pathPart.isEmpty && isRasterImageExtension(pathPart) {
                                let fallbackAlt = LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(
                                    pathPart,
                                    strippingExtension: true
                                )
                                let alt = explicitAlias ?? (fallbackAlt.isEmpty ? label : fallbackAlt)
                                if isSafeExportURL(pathPart, allowDataImage: false) {
                                    let resolved = resolveResourceURL(pathPart, baseURL: baseURL, assetInliner: assetInliner)
                                    out += stash("<img src=\"\(escapeAttribute(resolved))\" alt=\"\(escapeAttribute(alt))\">")
                                } else {
                                    out += stash(escapeHTML(alt))
                                }
                                i = closeIdx + 2
                                continue
                            }
                            if !pathPart.isEmpty && LeafspanMarkdownHTMLLeafnoteEmbedRenderer.isLeafnotePath(pathPart) {
                                let fallbackAlt = LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(
                                    pathPart,
                                    strippingExtension: true
                                )
                                let alt = explicitAlias ?? (fallbackAlt.isEmpty ? label : fallbackAlt)
                                if isSafeExportURL(pathPart, allowDataImage: false),
                                   let dataURI = LeafspanMarkdownHTMLLeafnoteEmbedRenderer.inlinePNGDataURI(
                                       for: rawTarget,
                                       baseURL: baseURL,
                                       assetInliner: assetInliner
                                   ) {
                                    out += stash(renderLeafnoteEmbedHTML(dataURI: dataURI, caption: alt))
                                    i = closeIdx + 2
                                    continue
                                }
                            }
                        }
                        out += stash("<span class=\"wikilink\">\(escapeHTML(label))</span>")
                        i = closeIdx + 2
                        continue
                    }
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func renderLeafnoteEmbedHTML(dataURI: String, caption: String) -> String {
        let trimmedCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let captionHTML = trimmedCaption.isEmpty
            ? ""
            : "<span class=\"leafspan-leafnote-caption\">\(escapeHTML(trimmedCaption))</span>"
        return "<span class=\"leafspan-leafnote-embed\"><img src=\"\(escapeAttribute(dataURI))\" alt=\"\(escapeAttribute(trimmedCaption))\">\(captionHTML)</span>"
    }

    private static func isSafeExportURL(_ raw: String, allowDataImage: Bool) -> Bool {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              cleaned.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        let lower = cleaned.lowercased()
        if allowDataImage && (
            lower.hasPrefix("data:image/png;") || lower.hasPrefix("data:image/png,")
            || lower.hasPrefix("data:image/jpeg;") || lower.hasPrefix("data:image/jpeg,")
            || lower.hasPrefix("data:image/jpg;") || lower.hasPrefix("data:image/jpg,")
            || lower.hasPrefix("data:image/gif;") || lower.hasPrefix("data:image/gif,")
            || lower.hasPrefix("data:image/webp;") || lower.hasPrefix("data:image/webp,")
        ) {
            return true
        }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://")
            || lower.hasPrefix("mailto:") || lower.hasPrefix("leafspan://")
            || lower.hasPrefix("file://") {
            return true
        }
        if cleaned.hasPrefix("#") || cleaned.hasPrefix("/") || cleaned.hasPrefix("./") || cleaned.hasPrefix("../") {
            return true
        }
        // Reject explicit dangerous schemes (`javascript:`, `vbscript:`, `data:text/html`, etc.).
        if let colon = cleaned.firstIndex(of: ":") {
            let prefix = cleaned[..<colon]
            if prefix.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }) {
                return false
            }
        }
        return true
    }

    private static func resolveResourceURL(
        _ raw: String,
        baseURL: URL?,
        assetInliner: LeafspanMarkdownHTMLAssetInliner?
    ) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://")
            || lower.hasPrefix("data:") || trimmed.hasPrefix("#") {
            return trimmed
        }
        if let assetInliner,
           let inlined = assetInliner.inlineDataURIIfSafe(for: trimmed, baseURL: baseURL) {
            return inlined
        }
        if lower.hasPrefix("file://") {
            return trimmed
        }
        guard let baseURL else { return trimmed }
        let baseDir = baseURL.deletingLastPathComponent()
        if let relativeURL = URL(string: trimmed, relativeTo: baseDir) {
            return relativeURL.absoluteURL.standardizedFileURL.absoluteString
        }
        return baseDir.appendingPathComponent(trimmed).standardizedFileURL.absoluteString
    }

    private static func replaceRegex(
        _ input: String,
        pattern: String,
        transform: ([String]) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return input
        }
        let nsInput = input as NSString
        let matches = regex.matches(in: input, options: [], range: NSRange(location: 0, length: nsInput.length))
        guard !matches.isEmpty else { return input }

        var result = ""
        var lastEnd = 0
        for match in matches {
            let fullRange = match.range
            if fullRange.location > lastEnd {
                result += nsInput.substring(with: NSRange(location: lastEnd, length: fullRange.location - lastEnd))
            }
            var groups: [String] = []
            for idx in 0..<match.numberOfRanges {
                let r = match.range(at: idx)
                groups.append(r.location == NSNotFound ? "" : nsInput.substring(with: r))
            }
            result += transform(groups)
            lastEnd = fullRange.location + fullRange.length
        }
        if lastEnd < nsInput.length {
            result += nsInput.substring(from: lastEnd)
        }
        return result
    }
}

private enum LeafspanMarkdownHTMLInlineLinks {
    static func replaceInlineLinks(
        in input: String,
        imagesOnly: Bool,
        transform: (String, String) -> String
    ) -> String {
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0
        while i < n {
            let isImage = i + 1 < n && chars[i] == "!" && chars[i + 1] == "["
            let startsMatch = imagesOnly ? isImage : (chars[i] == "[" && !(i > 0 && chars[i - 1] == "!"))
            if startsMatch,
               !isEscaped(chars, at: i),
               let parsed = parseInlineLink(chars, from: i, isImage: imagesOnly),
               !parsed.label.isEmpty || imagesOnly {
                out += transform(parsed.label, parsed.destination)
                i = parsed.nextIndex
                continue
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    static func isEscaped(_ chars: [Character], at index: Int) -> Bool {
        var backslashes = 0
        var k = index - 1
        while k >= 0 && chars[k] == "\\" {
            backslashes += 1
            k -= 1
        }
        return backslashes % 2 == 1
    }

    private static func parseInlineLink(
        _ chars: [Character],
        from start: Int,
        isImage: Bool
    ) -> (label: String, destination: String, nextIndex: Int)? {
        let labelStart = start + (isImage ? 2 : 1)
        guard let labelEnd = findClosingBracket(chars, from: labelStart),
              labelEnd + 1 < chars.count,
              chars[labelEnd + 1] == "(" else {
            return nil
        }
        let label = String(chars[labelStart..<labelEnd])
        let cursor = skipSpaces(chars, from: labelEnd + 2)
        guard let (dest, afterDest) = scanDestination(chars, from: cursor),
              !dest.isEmpty else {
            return nil
        }
        let titleStart = skipSpaces(chars, from: afterDest)
        guard let closeIdx = skipOptionalTitle(chars, from: titleStart),
              closeIdx < chars.count,
              chars[closeIdx] == ")" else {
            return nil
        }
        return (label, dest, closeIdx + 1)
    }

    private static func findClosingBracket(_ chars: [Character], from start: Int) -> Int? {
        var j = start
        var depth = 0
        while j < chars.count {
            let ch = chars[j]
            if ch == "\n" { return nil }
            if ch == "\\" && j + 1 < chars.count {
                j += 2
                continue
            }
            if ch == "[" { depth += 1 }
            else if ch == "]" {
                if depth == 0 { return j }
                depth -= 1
            }
            j += 1
        }
        return nil
    }

    private static func scanDestination(_ chars: [Character], from start: Int) -> (String, Int)? {
        let n = chars.count
        guard start < n else { return nil }
        if chars[start] == "<" {
            var c = start + 1
            while c < n && chars[c] != ">" && chars[c] != "\n" {
                c += (chars[c] == "\\" && c + 1 < n) ? 2 : 1
            }
            guard c < n, chars[c] == ">" else { return nil }
            return (String(chars[(start + 1)..<c]), c + 1)
        }
        var c = start
        var parenDepth = 0
        while c < n {
            let ch = chars[c]
            if ch == "\n" || ch.isWhitespace { break }
            if ch == "(" { parenDepth += 1 }
            else if ch == ")" {
                if parenDepth == 0 { break }
                parenDepth -= 1
            }
            c += 1
        }
        guard c <= n, !(c < n && chars[c] == "\n") else { return nil }
        return (String(chars[start..<c]), c)
    }

    private static func skipOptionalTitle(_ chars: [Character], from start: Int) -> Int? {
        let n = chars.count
        guard start < n else { return nil }
        guard chars[start] == "\"" || chars[start] == "'" else { return start }
        let quote = chars[start]
        var c = start + 1
        while c < n && chars[c] != quote && chars[c] != "\n" {
            c += (chars[c] == "\\" && c + 1 < n) ? 2 : 1
        }
        guard c < n, chars[c] == quote else { return nil }
        return skipSpaces(chars, from: c + 1)
    }

    private static func skipSpaces(_ chars: [Character], from start: Int) -> Int {
        var c = start
        while c < chars.count && chars[c] == " " { c += 1 }
        return c
    }
}
