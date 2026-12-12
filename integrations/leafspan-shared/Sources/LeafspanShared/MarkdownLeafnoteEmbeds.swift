import Foundation

/// Rewrites Obsidian-style `![[Diagram.leafnote]]` embeds into standard Markdown image syntax
/// for MarkdownUI preview rendering, while ignoring fenced code blocks and inline code spans.
public enum LeafspanMarkdownLeafnoteEmbeds {
    /// Parses a `#page-N`, `#page=N`, `#pN`, or `#N` fragment into a 0-based page index.
    public static func pageIndex(fromFragment fragment: String?) -> Int {
        guard let fragment else { return 0 }
        let cleaned = fragment
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "page-", with: "")
            .replacingOccurrences(of: "page=", with: "")
            .replacingOccurrences(of: "p.", with: "")
            .replacingOccurrences(of: "p", with: "")
        guard let oneBased = Int(cleaned), oneBased >= 1 else { return 0 }
        return oneBased - 1
    }

    /// Rewrites `![[...leafnote...]]` embeds to `![Caption](encodedPath#fragment)` outside code blocks/spans.
    public static func rewriteEmbeds(in markdown: String) -> String {
        guard markdown.contains("![["), markdown.localizedCaseInsensitiveContains(".leafnote") else {
            return markdown
        }

        var outputLines: [String] = []
        let lines = markdown.components(separatedBy: .newlines)
        outputLines.reserveCapacity(lines.count)

        var activeFenceChar: Character?
        var activeFenceLength = 0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let fence = detectCodeFence(in: trimmed) {
                if let current = activeFenceChar {
                    if fence.char == current && fence.length >= activeFenceLength {
                        activeFenceChar = nil
                        activeFenceLength = 0
                    }
                } else {
                    activeFenceChar = fence.char
                    activeFenceLength = fence.length
                }
                outputLines.append(line)
                continue
            }

            if activeFenceChar != nil || !line.contains("![[") {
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
            }

            // Detect `![[...]]`.
            if i + 2 < chars.count && chars[i] == "!" && chars[i + 1] == "[" && chars[i + 2] == "[" {
                var closeIdx: Int?
                var j = i + 3
                while j + 1 < chars.count {
                    if chars[j] == "]" && chars[j + 1] == "]" {
                        closeIdx = j
                        break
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
        if let hashIdx = targetAndAnchor.firstIndex(of: "#") {
            targetPath = String(targetAndAnchor[..<hashIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawFrag = String(targetAndAnchor[targetAndAnchor.index(after: hashIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            fragment = rawFrag.isEmpty ? nil : rawFrag
        } else {
            targetPath = targetAndAnchor
            fragment = nil
        }

        guard targetPath.lowercased().hasSuffix(".leafnote") else { return nil }

        let fallbackCaption = URL(fileURLWithPath: targetPath).deletingPathExtension().lastPathComponent
        let caption = (explicitCaption ?? fallbackCaption)
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")

        let encodedPath = targetPath
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { segment -> String in
                String(segment).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(segment)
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

    private static func detectCodeFence(in trimmedLine: String) -> (char: Character, length: Int)? {
        guard let first = trimmedLine.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in trimmedLine {
            if ch == first { count += 1 } else { break }
        }
        guard count >= 3 else { return nil }
        return (first, count)
    }
}
