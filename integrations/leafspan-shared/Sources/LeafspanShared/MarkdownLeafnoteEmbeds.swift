import Foundation

/// Rewrites Obsidian-style `![[Diagram.leafnote]]` embeds into standard Markdown image syntax
/// for MarkdownUI preview rendering, while ignoring YAML frontmatter, CommonMark fenced code
/// blocks, inline code spans, and backslash-escaped delimiters.
public enum LeafspanMarkdownLeafnoteEmbeds {
    private static let pathAllowedCharacters: CharacterSet = {
        var allowed = CharacterSet.urlPathAllowed
        // Keep delimiters such as parentheses, brackets, `#`, `?`, and `%` percent-encoded
        // so Markdown image destination parsing `(url)` never terminates early.
        allowed.remove(charactersIn: "#?[]|%()")
        return allowed
    }()

    private static let fragmentAllowedCharacters: CharacterSet = {
        var allowed = CharacterSet.urlFragmentAllowed
        // Keep Markdown destination delimiters and literal `%` percent-encoded
        // so `![Caption](path#fragment)` never terminates early.
        allowed.remove(charactersIn: "()[]|%")
        return allowed
    }()

    /// Parses a `#page-N`, `#page=N`, `#pN`, `#p-N`, `#p.N`, or `#N` fragment into a 0-based page index,
    /// returning `nil` when the fragment is absent or not a valid 1-based page anchor.
    public static func optionalPageIndex(fromFragment fragment: String?) -> Int? {
        guard let fragment else { return nil }
        let trimmed = fragment.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: "&").map { String($0).trimmingCharacters(in: .whitespaces) }
        for part in parts {
            if let index = parsePageToken(part, allowBareDigits: parts.count == 1) {
                return index
            }
        }
        return nil
    }

    /// Parses a `#page-N`, `#page=N`, `#pN`, `#p-N`, `#p.N`, or `#N` fragment into a 0-based page index.
    public static func pageIndex(fromFragment fragment: String?) -> Int {
        optionalPageIndex(fromFragment: fragment) ?? 0
    }

    private static func parsePageToken(_ token: String, allowBareDigits: Bool) -> Int? {
        let prefixes = ["page=", "page-", "p.", "p-", "p"]
        for prefix in prefixes where token.hasPrefix(prefix) {
            let digits = String(token.dropFirst(prefix.count))
            return zeroBasedPageIndex(fromDigits: digits)
        }
        if allowBareDigits {
            return zeroBasedPageIndex(fromDigits: token)
        }
        return nil
    }

    private static func zeroBasedPageIndex(fromDigits digits: String) -> Int? {
        guard !digits.isEmpty,
              digits.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }),
              let oneBased = Int(digits),
              oneBased >= 1 else {
            return nil
        }
        return oneBased - 1
    }

    /// Rewrites `![[...leafnote...]]` embeds to `![Caption](encodedPath#fragment)` outside
    /// YAML frontmatter, CommonMark code fences, inline code spans, and escaped delimiters.
    public static func rewriteEmbeds(in markdown: String) -> String {
        guard markdown.contains("![["), markdown.localizedCaseInsensitiveContains(".leafnote") else {
            return markdown
        }

        let lines = LeafspanPreviewCodeFence.splitLinesNormalized(markdown)
        var outputLines: [String] = []
        outputLines.reserveCapacity(lines.count)

        let bodyStartIndex = LeafspanPreviewCodeFence.frontmatterBodyStartIndex(in: lines)
        if bodyStartIndex > 0 {
            outputLines.append(contentsOf: lines[0..<bodyStartIndex])
        }

        var activeFence: LeafspanPreviewCodeFence?
        for index in bodyStartIndex..<lines.count {
            let line = lines[index]
            if let fence = LeafspanPreviewCodeFence.parse(line) {
                if let current = activeFence {
                    if current.isClosed(by: line) {
                        activeFence = nil
                    }
                } else {
                    activeFence = fence
                }
                outputLines.append(line)
                continue
            }

            if activeFence != nil || !line.contains("![[") {
                outputLines.append(line)
                continue
            }

            outputLines.append(rewriteLine(line))
        }

        return outputLines.joined(separator: "\n")
    }

    private static func rewriteLine(_ line: String) -> String {
        let chars = Array(line)
        var out = ""
        out.reserveCapacity(line.count + 32)
        var i = 0

        while i < chars.count {
            // Preserve backslash-escaped delimiters (`\![[...]]`, `` \` ``, `\\`).
            if chars[i] == "\\", i + 1 < chars.count {
                out.append(chars[i])
                out.append(chars[i + 1])
                i += 2
                continue
            }

            // Preserve inline code spans verbatim.
            if chars[i] == "`" {
                var tickCount = 0
                while i + tickCount < chars.count && chars[i + tickCount] == "`" {
                    tickCount += 1
                }
                var search = i + tickCount
                var closedAt: Int?
                while search < chars.count {
                    if chars[search] == "`" {
                        var endTicks = 0
                        while search + endTicks < chars.count && chars[search + endTicks] == "`" {
                            endTicks += 1
                        }
                        if endTicks == tickCount {
                            closedAt = search + endTicks
                            break
                        }
                        search += endTicks
                    } else {
                        search += 1
                    }
                }
                if let end = closedAt {
                    out.append(contentsOf: chars[i..<end])
                    i = end
                    continue
                }
                out.append(contentsOf: chars[i..<(i + tickCount)])
                i += tickCount
                continue
            }

            // Detect `![[...]]`.
            if i + 2 < chars.count && chars[i] == "!" && chars[i + 1] == "[" && chars[i + 2] == "[" {
                var closeIdx: Int?
                var j = i + 3
                var innerBracketDepth = 0
                while j < chars.count {
                    if chars[j] == "\\", j + 1 < chars.count {
                        j += 2
                        continue
                    }
                    if j + 1 < chars.count && chars[j] == "[" && chars[j + 1] == "[" {
                        // A nested `[[` or `![[` means the outer `![[` was unclosed.
                        break
                    }
                    if chars[j] == "[" {
                        innerBracketDepth += 1
                        j += 1
                        continue
                    }
                    if chars[j] == "]" {
                        if innerBracketDepth > 0 {
                            innerBracketDepth -= 1
                            j += 1
                            continue
                        }
                        if j + 1 < chars.count && chars[j + 1] == "]" {
                            closeIdx = j
                            break
                        }
                    }
                    j += 1
                }
                if let end = closeIdx {
                    let inner = String(chars[(i + 3)..<end])
                    if let replacement = convertWikiEmbedToMarkdownImage(inner) {
                        out.append(replacement)
                        i = end + 2
                        continue
                    }
                }
            }

            out.append(chars[i])
            i += 1
        }

        return out
    }

    private static func convertWikiEmbedToMarkdownImage(_ inner: String) -> String? {
        let trimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let targetAndAnchor: String
        let explicitCaption: String?
        if let pipeIdx = trimmed.firstIndex(of: "|") {
            targetAndAnchor = String(trimmed[..<pipeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawCaption = String(trimmed[trimmed.index(after: pipeIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            explicitCaption = rawCaption.isEmpty ? nil : rawCaption
        } else {
            targetAndAnchor = trimmed
            explicitCaption = nil
        }

        let targetPath: String
        let fragment: String?
        if targetAndAnchor.lowercased().hasSuffix(".leafnote") {
            targetPath = targetAndAnchor
            fragment = nil
        } else if let hashIdx = targetAndAnchor.lastIndex(of: "#") {
            targetPath = String(targetAndAnchor[..<hashIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawFrag = String(targetAndAnchor[targetAndAnchor.index(after: hashIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            fragment = rawFrag.isEmpty ? nil : rawFrag
        } else {
            targetPath = targetAndAnchor
            fragment = nil
        }

        guard targetPath.lowercased().hasSuffix(".leafnote") else { return nil }

        let rawFallback = URL(fileURLWithPath: targetPath).deletingPathExtension().lastPathComponent
        let fallbackCaption = rawFallback.isEmpty ? URL(fileURLWithPath: targetPath).lastPathComponent : rawFallback
        let caption = escapeMarkdownAltBrackets(explicitCaption ?? fallbackCaption)

        let encodedPath = targetPath
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { segment -> String in
                String(segment).addingPercentEncoding(withAllowedCharacters: pathAllowedCharacters) ?? String(segment)
            }
            .joined(separator: "/")

        let destination: String
        if let fragment {
            let encodedFrag = fragment.addingPercentEncoding(withAllowedCharacters: fragmentAllowedCharacters) ?? fragment
            destination = "\(encodedPath)#\(encodedFrag)"
        } else {
            destination = encodedPath
        }

        return "![\(caption)](\(destination))"
    }

    private static func escapeMarkdownAltBrackets(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var trailingBackslashes = 0
        for ch in text {
            if ch == "\\" {
                trailingBackslashes += 1
                result.append(ch)
                continue
            }
            if (ch == "[" || ch == "]") && trailingBackslashes % 2 == 0 {
                result.append("\\")
            }
            trailingBackslashes = 0
            result.append(ch)
        }
        return result
    }
}

/// Normalizes Markdown image and `.leafnote` attachment destinations across macOS and iPadOS
/// without double-decoding or exposing raw percent-escapes in UI titles.
public enum LeafspanMarkdownAttachmentDestination {
    /// Trims outer whitespace and strips matching CommonMark `<...>` angle brackets.
    /// Returns an empty string if the input is blank or contains a NUL byte.
    public static func normalizedDestination(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), trimmed.hasSuffix(">"), trimmed.count >= 2 {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty, !trimmed.contains("\0") else { return "" }
        return trimmed
    }

    /// Splits a normalized destination into `(path, fragment)` at the first `#`.
    public static func splitPathAndFragment(_ raw: String) -> (path: String, fragment: String?) {
        let normalized = normalizedDestination(raw)
        guard !normalized.isEmpty else { return ("", nil) }
        guard let hashIndex = normalized.firstIndex(of: "#") else {
            return (normalized, nil)
        }
        let pathPart = String(normalized[..<hashIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rawFragment = String(normalized[normalized.index(after: hashIndex)...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (pathPart, rawFragment.isEmpty ? nil : rawFragment)
    }

    /// Returns a human-readable, percent-decoded file name (or stem when `strippingExtension` is true)
    /// for image cards, placeholders, and rich-block tray headers.
    public static func decodedDisplayFileName(_ raw: String, strippingExtension: Bool = false) -> String {
        let (pathPart, _) = splitPathAndFragment(raw)
        guard !pathPart.isEmpty else { return "" }
        let decoded = pathPart.removingPercentEncoding ?? pathPart
        let fileURL = URL(fileURLWithPath: decoded)
        return strippingExtension
            ? fileURL.deletingPathExtension().lastPathComponent
            : fileURL.lastPathComponent
    }
}
