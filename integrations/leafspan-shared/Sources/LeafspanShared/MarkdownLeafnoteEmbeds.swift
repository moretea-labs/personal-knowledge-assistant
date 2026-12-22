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

    /// Parses a `#page-N`, `#page=N`, `#pN`, `#p-N`, `#p.N`, or `#N` fragment into a 0-based page index.
    public static func pageIndex(fromFragment fragment: String?) -> Int {
        guard let fragment else { return 0 }
        let trimmed = fragment.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return 0 }

        let parts = trimmed.split(separator: "&").map { String($0).trimmingCharacters(in: .whitespaces) }
        for part in parts {
            if let index = parsePageToken(part, allowBareDigits: parts.count == 1) {
                return index
            }
        }
        return 0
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

        let lines = splitLinesNormalized(markdown)
        var outputLines: [String] = []
        outputLines.reserveCapacity(lines.count)

        let bodyStartIndex = frontmatterBodyStartIndex(in: lines)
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

    private static func splitLinesNormalized(_ text: String) -> [String] {
        if text.utf8.contains(0x0D) {
            let normalized = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            return LeafspanPreviewCodeFence.splitLFStrippingCR(normalized)
        }
        return LeafspanPreviewCodeFence.splitLFStrippingCR(text)
    }

    private static func frontmatterBodyStartIndex(in lines: [String]) -> Int {
        guard let first = lines.first else { return 0 }
        let strippedFirst = first.hasPrefix("\u{FEFF}") ? String(first.dropFirst()) : first
        guard strippedFirst.trimmingCharacters(in: .whitespaces) == "---" else { return 0 }
        let limit = min(lines.count, 202)
        for idx in 1..<limit {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                return idx + 1
            }
        }
        return 0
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
        let caption = (explicitCaption ?? fallbackCaption)
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")

        let encodedPath = targetPath
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { segment -> String in
                String(segment).addingPercentEncoding(withAllowedCharacters: pathAllowedCharacters) ?? String(segment)
            }
            .joined(separator: "/")

        let destination: String
        if let fragment {
            let encodedFrag = fragment.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? fragment
            destination = "\(encodedPath)#\(encodedFrag)"
        } else {
            destination = encodedPath
        }

        return "![\(caption)](\(destination))"
    }
}
