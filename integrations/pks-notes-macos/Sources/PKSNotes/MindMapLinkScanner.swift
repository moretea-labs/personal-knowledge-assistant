import Foundation
import LeafspanShared

/// Semantic target kind for a mind map link, derived directly from existing Markdown syntax.
enum MindMapLinkKind: Equatable, Sendable {
    case note
    case handwritten
    case pdf
    case web

    var symbolName: String {
        switch self {
        case .note: return "link"
        case .handwritten: return "pencil.and.outline"
        case .pdf: return "doc.richtext"
        case .web: return "globe"
        }
    }
}

/// Resolution status of a mind map link against the active workspace.
enum MindMapLinkHealth: Equatable, Sendable {
    case valid
    case broken
    case external
    case pending
}

/// A note relationship extracted from existing Markdown syntax; no second graph database.
struct MindMapLink: Equatable, Sendable {
    let label: String
    let target: String

    var kind: MindMapLinkKind {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return .web
        }
        let pathOnly = String(trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            .split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first
            .map(String.init) ?? ""
        let decoded = pathOnly.removingPercentEncoding ?? pathOnly
        switch URL(fileURLWithPath: decoded).pathExtension.lowercased() {
        case "leafnote":
            return .handwritten
        case "pdf":
            return .pdf
        default:
            return .note
        }
    }

    var symbolName: String { kind.symbolName }
    var isHandwrittenNotebook: Bool { kind == .handwritten }
}

struct MarkdownLinkOccurrence: Equatable {
    let link: MindMapLink
    let lineIndex: Int
    let context: String

    init(link: MindMapLink, lineIndex: Int, context: String = "") {
        self.link = link
        self.lineIndex = lineIndex
        self.context = context
    }
}

struct MindMapNodePresentation: Equatable, Sendable {
    let title: String
    let links: [MindMapLink]
    // Derived once with the links from the same canonical Markdown segment.
    // The inspector must not split the entire document during pan/pinch redraw.
    let body: String

    init(title: String, links: [MindMapLink], body: String = "") {
        self.title = title
        self.links = links
        self.body = body
    }
}

/// Canonical Markdown link, inline-title, code-context, and node-body helper
/// backing `MindMapOutline`'s link/presentation facade.
enum MindMapLinkScanner {
    private static let wikiLinkRegex = try! NSRegularExpression(pattern: #"\[\[([^\]\n]+)\]\]"#)
    private static let markdownLinkRegex = try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\(([^)\n]+)\)"#)

    private struct MarkdownFence {
        let marker: Character
        let length: Int
        let baseIndent: Int
    }

    private struct ParsedLink {
        let range: NSRange
        let targetRange: NSRange
        let isWikiLink: Bool
        let link: MindMapLink
    }

    // MARK: - Code-context & line indentation helpers

    private static func openingFence(in line: String, baseIndent: Int = 0) -> MarkdownFence? {
        let indent = leadingIndentColumns(in: line)
        guard indent >= baseIndent, indent - baseIndent <= 3 else { return nil }
        let content = droppingIndentationColumns(from: line, count: baseIndent)
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let marker = trimmed.first, marker == "`" || marker == "~" else { return nil }
        let length = trimmed.prefix(while: { $0 == marker }).count
        guard length >= 3 else { return nil }
        if marker == "`", trimmed.dropFirst(length).contains(marker) { return nil }
        return MarkdownFence(marker: marker, length: length, baseIndent: baseIndent)
    }

    private static func closesFence(_ line: String, matching fence: MarkdownFence) -> Bool {
        let indent = leadingIndentColumns(in: line)
        guard indent >= fence.baseIndent, indent - fence.baseIndent <= 3 else { return false }
        let content = droppingIndentationColumns(from: line, count: fence.baseIndent)
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.first == fence.marker else { return false }
        let length = trimmed.prefix(while: { $0 == fence.marker }).count
        guard length >= fence.length else { return false }
        return trimmed.dropFirst(length).allSatisfy(\.isWhitespace)
    }

    private static func isListLine(_ line: String) -> Bool {
        let content = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let first = content.first else { return false }
        let bulletSeparator = content.dropFirst().first
        if ["-", "*", "+"].contains(first),
           bulletSeparator == " " || bulletSeparator == "\t" {
            return true
        }
        let digits = content.prefix { $0 >= "0" && $0 <= "9" }
        let orderedSeparator = content.dropFirst(digits.count + 1).first
        guard (1...9).contains(digits.count),
              Int(String(digits)) != nil,
              let delimiter = content.dropFirst(digits.count).first,
              delimiter == "." || delimiter == ")",
              orderedSeparator == " " || orderedSeparator == "\t"
        else { return false }
        return true
    }

    /// CommonMark allows up to four visual columns of padding after a list
    /// marker before ordinary item text. More padding starts an indented code
    /// block as the item's first block, so the marker line is not a map node.
    private static func listItemStartsWithIndentedCode(_ line: String) -> Bool {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let content = line.dropFirst(leading.count)
        guard isListLine(String(content)) else { return false }

        let markerWidth = content.prefix(while: { !$0.isWhitespace }).count
        let markerEnd = indentationColumns(in: String(leading)) + markerWidth
        let padding = content.dropFirst(markerWidth).prefix(while: { $0 == " " || $0 == "\t" })
        let itemContent = content.dropFirst(markerWidth + padding.count)
        guard itemContent.contains(where: { !$0.isNewline }) else { return false }
        let paddingEnd = indentationColumns(in: String(padding), startingAt: markerEnd)
        return paddingEnd - markerEnd > 4
    }

    private static func advanceListContext(
        for node: MindMapNode,
        in lines: [String],
        stack: inout [(contentIndent: Int, depth: Int)]
    ) {
        guard lines.indices.contains(node.id) else { return }
        let line = lines[node.id]
        if atxHeading(in: line) != nil {
            stack.removeAll(keepingCapacity: true)
            return
        }
        guard isListLine(line) else { return }

        let indent = leadingIndentColumns(in: line)
        while let parent = stack.last, indent < parent.contentIndent {
            stack.removeLast()
        }
        let contentIndent = listContinuationIndent(in: line) ?? (indent + 2)
        stack.append((contentIndent: contentIndent, depth: node.depth))
    }

    private static func listContainerIndent(
        for line: String,
        in stack: [(contentIndent: Int, depth: Int)],
        baseIndent: Int
    ) -> Int {
        let indent = leadingIndentColumns(in: line)
        return stack.last(where: { indent >= $0.contentIndent })?.contentIndent ?? baseIndent
    }

    private static func isIndentedCodeLine(_ line: String, containerIndent: Int) -> Bool {
        leadingIndentColumns(in: line) >= containerIndent + 4
    }

    private static func indentationColumns(in whitespace: String, startingAt initial: Int = 0) -> Int {
        var column = initial
        for character in whitespace {
            column += character == "\t" ? 4 - column % 4 : 1
        }
        return column
    }

    private static func droppingIndentationColumns(from line: String, count: Int) -> String {
        guard count > 0 else { return line }
        var remaining = count
        var column = 0
        var cursor = line.startIndex
        var residualSpaces = 0

        while cursor < line.endIndex, remaining > 0 {
            let character = line[cursor]
            guard character == " " || character == "\t" else { break }
            let width = character == "\t" ? 4 - column % 4 : 1
            column += width
            cursor = line.index(after: cursor)
            if width > remaining {
                residualSpaces = width - remaining
                remaining = 0
            } else {
                remaining -= width
            }
        }

        return String(repeating: " ", count: residualSpaces) + line[cursor...]
    }

    private static func leadingIndentColumns(in line: String) -> Int {
        indentationColumns(in: String(line.prefix(while: { $0 == " " || $0 == "\t" })))
    }

    private static func listContinuationIndent(in line: String) -> Int? {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let baseIndent = indentationColumns(in: String(leading))
        guard isListLine(line) else { return nil }
        let content = line.dropFirst(leading.count)
        let markerWidth = content.prefix(while: { !$0.isWhitespace }).count
        let markerEnd = baseIndent + markerWidth
        let padding = content.dropFirst(markerWidth).prefix(while: { $0 == " " || $0 == "\t" })
        return max(markerEnd + 1, indentationColumns(in: String(padding), startingAt: markerEnd))
    }

    private static func atxHeading(in line: String) -> (level: Int, title: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let level = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(level) else { return nil }
        let content = trimmed.dropFirst(level)
        guard content.first == " " || content.first == "\t" else { return nil }

        let rawTitle = String(content.drop(while: { $0 == " " || $0 == "\t" }))
        let closingCount = rawTitle.reversed().prefix { $0 == "#" }.count
        if closingCount > 0 {
            let beforeClosing = String(rawTitle.dropLast(closingCount))
            if beforeClosing.isEmpty || beforeClosing.last == " " || beforeClosing.last == "\t" {
                return (level, beforeClosing.trimmingCharacters(in: .whitespaces))
            }
        }
        return (level, rawTitle)
    }

    private static func headingLevel(in line: String) -> Int? {
        atxHeading(in: line)?.level
    }

    private static func strippingATXClosingSequence(from line: String) -> String {
        var body = Substring(line)
        while let last = body.last, last == " " || last == "\t" {
            body = body.dropLast()
        }
        let closingCount = body.reversed().prefix(while: { $0 == "#" }).count
        guard closingCount > 0 else { return line }
        var title = body.dropLast(closingCount)
        guard let delimiter = title.last, delimiter == " " || delimiter == "\t" else {
            return line
        }
        while let last = title.last, last == " " || last == "\t" {
            title = title.dropLast()
        }
        let content = title.drop(while: { $0 == " " || $0 == "\t" })
        let openingCount = content.prefix(while: { $0 == "#" }).count
        guard content.count > openingCount else { return line }
        return String(title)
    }

    static func isInsideCode(in markdown: String, at offset: Int) -> Bool {
        let source = markdown as NSString
        let safeOffset = min(max(0, offset), source.length)
        let lines = markdown.components(separatedBy: "\n")
        let parsedNodes = MindMapOutline.nodes(in: markdown)
        var nodeCursor = 0
        var listIndentStack: [(contentIndent: Int, depth: Int)] = []
        var lineStart = 0
        var activeFence: MarkdownFence?

        for (lineIndex, line) in lines.enumerated() {
            while nodeCursor < parsedNodes.count && parsedNodes[nodeCursor].id < lineIndex {
                advanceListContext(
                    for: parsedNodes[nodeCursor], in: lines, stack: &listIndentStack
                )
                nodeCursor += 1
            }
            let fenceBaseIndent = listContainerIndent(
                for: line, in: listIndentStack, baseIndent: 0
            )
            let opening = openingFence(in: line, baseIndent: fenceBaseIndent)
            let closesActiveFence = activeFence.map { closesFence(line, matching: $0) } ?? false
            let indentedCode = isIndentedCodeLine(line, containerIndent: fenceBaseIndent)
                || listItemStartsWithIndentedCode(line)
            let lineLength = (line as NSString).length
            let lineEnd = lineStart + lineLength
            let containsOffset = safeOffset >= lineStart && safeOffset <= lineEnd

            if containsOffset {
                if opening != nil || activeFence != nil || indentedCode { return true }
                let lineOffset = safeOffset - lineStart
                return inlineCodeRanges(in: line).contains {
                    lineOffset >= $0.location && lineOffset < NSMaxRange($0)
                }
            }

            if activeFence != nil {
                if closesActiveFence { activeFence = nil }
            } else if let opening {
                activeFence = opening
            }
            lineStart = lineEnd + 1
        }
        return false
    }

    // MARK: - Link & inline title parsing

    private static func isEscaped(at offset: Int, in units: [UInt16]) -> Bool {
        var cursor = offset
        while cursor > 0 && units[cursor - 1] == 92 { cursor -= 1 }
        return !(offset - cursor).isMultiple(of: 2)
    }

    private static func inlineCodeRanges(in text: String) -> [NSRange] {
        let units = Array(text.utf16)
        var ranges: [NSRange] = []
        var opening: (start: Int, width: Int)?
        var i = 0
        while i < units.count {
            guard units[i] == 96, !isEscaped(at: i, in: units) else { i += 1; continue }
            let start = i
            while i < units.count && units[i] == 96 { i += 1 }
            let width = i - start
            if let prior = opening {
                if prior.width == width {
                    ranges.append(NSRange(location: prior.start, length: i - prior.start))
                    opening = nil
                }
            } else { opening = (start, width) }
        }
        return ranges
    }

    private static func parsedLinks(
        in title: String,
        includeImages: Bool = false
    ) -> [ParsedLink] {
        var parsed: [ParsedLink] = []
        let fullRange = NSRange(title.startIndex..<title.endIndex, in: title)
        let nsTitle = title as NSString
        let units = Array(title.utf16)
        let codeRanges = inlineCodeRanges(in: title)

        for match in wikiLinkRegex.matches(in: title, range: fullRange) {
            let start = match.range.location
            guard !isEscaped(at: start, in: units),
                  !codeRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 }),
                  let labelRange = Range(match.range(at: 1), in: title) else { continue }
            let raw = String(title[labelRange])
            let parts = raw.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let target = String(parts[0]).trimmingCharacters(in: .whitespaces)
            guard start == 0 || includeImages || nsTitle.character(at: start - 1) != 33 || (target.split(separator: "#", maxSplits: 1).first?.lowercased().hasSuffix(".leafnote") == true) else { continue }
            let label = parts.count == 2 ? String(parts[1]) : target
            guard !target.isEmpty else { continue }
            let leading = String(parts[0]).prefix(while: { $0.isWhitespace }).utf16.count
            let targetRange = NSRange(
                location: match.range(at: 1).location + leading,
                length: target.utf16.count
            )
            parsed.append(.init(
                range: match.range(at: 0),
                targetRange: targetRange,
                isWikiLink: true,
                link: .init(label: label, target: target)
            ))
        }

        for match in markdownLinkRegex.matches(in: title, range: fullRange) {
            let start = match.range.location
            guard !isEscaped(at: start, in: units),
                  !codeRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 }),
                  let labelRange = Range(match.range(at: 1), in: title),
                  let targetRange = Range(match.range(at: 2), in: title)
            else { continue }
            let target = String(title[targetRange])
            let isHandwrittenEmbed = target
                .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
                .first
                .map { String($0).trimmingCharacters(in: .whitespaces).lowercased().hasSuffix(".leafnote") } ?? false
            guard start == 0 || includeImages || nsTitle.character(at: start - 1) != 33 || isHandwrittenEmbed else {
                continue
            }
            parsed.append(.init(
                range: match.range(at: 0),
                targetRange: match.range(at: 2),
                isWikiLink: false,
                link: .init(
                    label: String(title[labelRange]),
                    target: target
                )
            ))
        }

        return parsed
    }

    static func links(in title: String) -> [MindMapLink] {
        parsedLinks(in: title).map(\.link)
    }

    private static func inlineTitleParts(
        _ rawTitle: String
    ) -> (label: String, links: String, primaryLink: ParsedLink?) {
        let task = MindMapTaskNode.parse(rawTitle)
        let taskPrefix: String
        let content: String
        if let task {
            let raw = rawTitle as NSString
            let prefixLength = raw.length - (task.title as NSString).length
            taskPrefix = raw.substring(to: prefixLength)
            content = task.title
        } else {
            taskPrefix = ""
            content = rawTitle
        }

        let nsContent = content as NSString
        let parsed = parsedLinks(in: content).sorted { $0.range.location < $1.range.location }
        if let first = parsed.first, first.range.location == 0 {
            var cursor = NSMaxRange(first.range)
            var isLinkOnlyRun = true
            for link in parsed.dropFirst() {
                guard link.range.location >= cursor else {
                    isLinkOnlyRun = false
                    break
                }
                let gap = nsContent.substring(
                    with: NSRange(location: cursor, length: link.range.location - cursor)
                )
                guard !gap.isEmpty, gap.allSatisfy({ $0.isWhitespace }) else {
                    isLinkOnlyRun = false
                    break
                }
                cursor = NSMaxRange(link.range)
            }
            let trailing = nsContent.substring(from: cursor)
            if isLinkOnlyRun && trailing.allSatisfy({ $0.isWhitespace }) {
                let offset = taskPrefix.utf16.count
                let primaryLink = ParsedLink(
                    range: NSRange(location: first.range.location + offset, length: first.range.length),
                    targetRange: NSRange(location: first.targetRange.location + offset,
                                         length: first.targetRange.length),
                    isWikiLink: first.isWikiLink,
                    link: first.link
                )
                return (
                    taskPrefix + MindMapOutline.displayMarkdownLinkLabel(first.link.label),
                    nsContent.substring(from: NSMaxRange(first.range)),
                    primaryLink
                )
            }
        }

        let linkedRanges = parsed.map(\.range).sorted { $0.location > $1.location }
        var boundary = nsContent.length
        for range in linkedRanges {
            guard NSMaxRange(range) == boundary else { break }
            let before = nsContent.substring(to: range.location)
            let trailingWhitespace = String(before.reversed().prefix(while: \.isWhitespace).reversed())
            guard !trailingWhitespace.isEmpty else { break }
            boundary = range.location - trailingWhitespace.utf16.count
        }
        guard boundary < nsContent.length else { return (rawTitle, "", nil) }
        let label = nsContent.substring(to: boundary)
        guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (rawTitle, "", nil)
        }
        return (taskPrefix + label, nsContent.substring(from: boundary), nil)
    }

    static func titleForInlineEditing(_ rawTitle: String) -> String {
        inlineTitleParts(rawTitle).label
    }

    static func renameInlineTitle(
        in source: String,
        nodeID: Int,
        to label: String,
        cachedNodes: [MindMapNode]? = nil,
        cachedLineStartOffsets: [Int]? = nil
    ) -> String? {
        let parsed = cachedNodes ?? MindMapOutline.nodes(in: source)
        guard let node = parsed.first(where: { $0.id == nodeID }) else { return nil }
        let parts = inlineTitleParts(node.title)
        if let primaryLink = parts.primaryLink {
            let cleanLabel = (MindMapTaskNode.parse(node.title) != nil
                ? (MindMapTaskNode.parse(label)?.title ?? label) : label)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanLabel.isEmpty, !containsNewline(cleanLabel) else { return nil }
            let escapedLabel = MindMapOutline.escapeMarkdownLinkLabel(cleanLabel)
            let rawTitle = node.title as NSString
            let target = rawTitle.substring(with: primaryLink.targetRange)
            let replacement = primaryLink.isWikiLink
                ? "[[\(target)|\(escapedLabel)]]"
                : "[\(escapedLabel)](\(target))"
            let updatedTitle = rawTitle.replacingCharacters(in: primaryLink.range, with: replacement)
            return MindMapOutline.rename(
                in: source,
                nodeID: nodeID,
                to: updatedTitle,
                cachedNodes: parsed,
                cachedLineStartOffsets: cachedLineStartOffsets
            )
        }
        return MindMapOutline.rename(
            in: source,
            nodeID: nodeID,
            to: label + parts.links,
            cachedNodes: parsed,
            cachedLineStartOffsets: cachedLineStartOffsets
        )
    }

    static func previewMarkdown(in source: String) -> String {
        let linkedLines = Set(linkOccurrences(in: source).map(\.lineIndex))
        guard !linkedLines.isEmpty else { return source }
        var lines = source.components(separatedBy: "\n")
        for index in linkedLines {
            let original = lines[index] as NSString
            let converted = NSMutableString(string: lines[index])
            let links = parsedLinks(in: lines[index])
                .filter { $0.range.length >= 4
                    && original.substring(with: NSRange(location: $0.range.location, length: 2)) == "[[" }
                .sorted { $0.range.location > $1.range.location }
            for item in links {
                let label = item.link.label
                    .replacingOccurrences(of: "[", with: "\\[")
                    .replacingOccurrences(of: "]", with: "\\]")
                let target = item.link.target
                    .replacingOccurrences(of: " ", with: "%20")
                    .replacingOccurrences(of: "(", with: "%28")
                    .replacingOccurrences(of: ")", with: "%29")
                converted.replaceCharacters(in: item.range, with: "[\(label)](\(target))")
            }
            lines[index] = converted as String
        }
        return lines.joined(separator: "\n")
    }

    static func retargetLinks(
        in source: String,
        from oldTarget: String,
        to newTarget: String,
        includeImages: Bool = false
    ) -> String? {
        guard !oldTarget.isEmpty, !newTarget.isEmpty,
              !newTarget.contains("]"), !newTarget.contains(")"),
              !newTarget.contains("|"), !containsNewline(newTarget) else { return nil }
        let touched = Set(linkOccurrences(in: source, includeImages: includeImages)
            .filter { $0.link.target == oldTarget }
            .map(\.lineIndex))
        guard !touched.isEmpty else { return nil }
        var lines = source.components(separatedBy: "\n")
        for lineIndex in touched {
            let changed = NSMutableString(string: lines[lineIndex])
            let matches = parsedLinks(in: lines[lineIndex], includeImages: includeImages)
                .filter { $0.link.target == oldTarget }
                .sorted { $0.targetRange.location > $1.targetRange.location }
            for match in matches {
                let full = changed.substring(with: match.range)
                let isWiki = full.hasPrefix("[[") && full.hasSuffix("]]")
                let hasAlias = isWiki && full.dropFirst(2).dropLast(2).contains("|")
                let isImage = match.range.location > 0
                    && changed.character(at: match.range.location - 1) == 33
                if isWiki && !hasAlias && !isImage {
                    changed.replaceCharacters(
                        in: match.range,
                        with: "[[\(newTarget)|\(match.link.label)]]"
                    )
                } else {
                    changed.replaceCharacters(in: match.targetRange, with: newTarget)
                }
            }
            lines[lineIndex] = changed as String
        }
        return lines.joined(separator: "\n")
    }

    private static func backlinkContext(
        in line: String, matches: [ParsedLink], lines: [String], lineIndex: Int
    ) -> String {
        let rendered = NSMutableString(string: line)
        for match in matches.sorted(by: { $0.range.location > $1.range.location }) {
            rendered.replaceCharacters(
                in: match.range,
                with: MindMapOutline.displayMarkdownLinkLabel(match.link.label)
            )
        }
        var parts = [(rendered as String).trimmingCharacters(in: .whitespacesAndNewlines)]
        let hasPDF = matches.contains { match in
            let path = match.link.target.split(
                separator: "#", maxSplits: 1, omittingEmptySubsequences: false
            ).first.map(String.init) ?? match.link.target
            return URL(fileURLWithPath: path.removingPercentEncoding ?? path)
                .pathExtension.lowercased() == "pdf"
        }
        if hasPDF {
            var next = lineIndex + 1
            if next < lines.count,
               lines[next].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { next += 1 }
            var quoteLines = 0
            while next < lines.count, quoteLines < 8 {
                let candidate = lines[next].trimmingCharacters(in: .whitespacesAndNewlines)
                guard candidate.hasPrefix(">") else { break }
                let quote = String(candidate.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                if !quote.isEmpty { parts.append(quote) }
                next += 1
                quoteLines += 1
                if parts.joined(separator: " ").count >= 180 { break }
            }
        }
        return String(parts.filter { !$0.isEmpty }.joined(separator: " ").prefix(180))
    }

    static func linkOccurrences(
        in markdown: String,
        includeImages: Bool = false,
        baseIndent: Int = 0,
        includeContext: Bool = false,
        nodes suppliedNodes: [MindMapNode]? = nil
    ) -> [MarkdownLinkOccurrence] {
        guard !Task.isCancelled else { return [] }
        let lines = markdown.components(separatedBy: "\n")
        let parsedNodes = suppliedNodes
            ?? MindMapOutline.nodes(in: markdown, baseIndent: baseIndent)
        var nodeCursor = 0
        var listIndentStack: [(contentIndent: Int, depth: Int)] = []
        let refDefs = PDFCitationReferenceComposer.referenceDefinitions(in: markdown)
        let refUseRegex = refDefs.isEmpty ? nil : (try? NSRegularExpression(pattern: #"\[([^\]]+)\]\[([^\]]+)\]"#))
        var result: [MarkdownLinkOccurrence] = []
        var activeFence: MarkdownFence?
        for (lineIndex, line) in lines.enumerated() {
            if lineIndex.isMultiple(of: 128), Task.isCancelled { return result }
            while nodeCursor < parsedNodes.count && parsedNodes[nodeCursor].id < lineIndex {
                advanceListContext(
                    for: parsedNodes[nodeCursor], in: lines, stack: &listIndentStack
                )
                nodeCursor += 1
            }
            if let fence = activeFence {
                if closesFence(line, matching: fence) { activeFence = nil }
                continue
            }
            let fenceBaseIndent = listContainerIndent(
                for: line, in: listIndentStack, baseIndent: baseIndent
            )
            if let opening = openingFence(in: line, baseIndent: fenceBaseIndent) {
                activeFence = opening
                continue
            }
            guard !isIndentedCodeLine(line, containerIndent: fenceBaseIndent),
                  !listItemStartsWithIndentedCode(line),
                  line.contains("["), line.contains("]") else { continue }
            let matches = parsedLinks(in: line, includeImages: includeImages)
            var refLinks: [MindMapLink] = []
            if let refUseRegex {
                let nsLine = line as NSString
                let refMatches = refUseRegex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
                if !refMatches.isEmpty {
                    let units = Array(line.utf16)
                    let codeRanges = inlineCodeRanges(in: line)
                    for m in refMatches where m.numberOfRanges >= 3 {
                        let start = m.range.location
                        guard !isEscaped(at: start, in: units),
                              start == 0 || includeImages || nsLine.character(at: start - 1) != 33,
                              !codeRanges.contains(where: { NSIntersectionRange($0, m.range).length > 0 })
                        else { continue }
                        let label = nsLine.substring(with: m.range(at: 1))
                        let refKey = nsLine.substring(with: m.range(at: 2)).lowercased()
                        if let target = refDefs[refKey] {
                            refLinks.append(MindMapLink(label: label, target: target))
                        }
                    }
                }
            }
            guard !matches.isEmpty || !refLinks.isEmpty else { continue }
            let context = includeContext
                ? backlinkContext(in: line, matches: matches, lines: lines, lineIndex: lineIndex)
                : ""
            for item in matches {
                result.append(.init(link: item.link, lineIndex: lineIndex, context: context))
            }
            for refLink in refLinks {
                result.append(.init(link: refLink, lineIndex: lineIndex, context: context))
            }
        }
        return result
    }

    static func presentation(for title: String) -> MindMapNodePresentation {
        let parsed = parsedLinks(in: title).sorted { lhs, rhs in
            if lhs.range.location != rhs.range.location {
                return lhs.range.location < rhs.range.location
            }
            return lhs.range.length > rhs.range.length
        }
        guard !parsed.isEmpty else {
            return .init(title: title, links: [])
        }

        let nsTitle = title as NSString
        var rendered = ""
        var cursor = 0
        for item in parsed where item.range.location >= cursor {
            if item.range.location > cursor {
                rendered += nsTitle.substring(
                    with: NSRange(location: cursor, length: item.range.location - cursor)
                )
            }
            rendered += MindMapOutline.displayMarkdownLinkLabel(item.link.label)
            cursor = NSMaxRange(item.range)
        }
        if cursor < nsTitle.length {
            rendered += nsTitle.substring(from: cursor)
        }

        let clean = rendered.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayLinks = parsed.map {
            MindMapLink(
                label: MindMapOutline.displayMarkdownLinkLabel($0.link.label),
                target: $0.link.target
            )
        }
        return .init(title: clean.isEmpty ? title : clean, links: displayLinks)
    }

    static func presentations(
        in markdown: String,
        nodes: [MindMapNode]
    ) -> [Int: MindMapNodePresentation] {
        guard !Task.isCancelled else { return [:] }
        let lines = markdown.components(separatedBy: "\n")
        var result: [Int: MindMapNodePresentation] = [:]
        result.reserveCapacity(nodes.count)

        for (position, node) in nodes.enumerated() {
            if position.isMultiple(of: 64), Task.isCancelled { return [:] }
            let title = presentation(for: node.title)
            guard lines.indices.contains(node.id) else {
                result[node.id] = title
                continue
            }

            let bodyStart = node.id + 1
            let nextNodeLine = position + 1 < nodes.count
                ? nodes[position + 1].id
                : lines.count
            let bodyEnd = min(lines.count, max(bodyStart, nextNodeLine))
            let body = bodyStart < bodyEnd
                ? lines[bodyStart..<bodyEnd].joined(separator: "\n")
                : ""

            let nodeLine = lines[node.id]
            let baseIndent = listContinuationIndent(in: nodeLine) ?? 0
            var links = title.links
            var seen = Set(links.map { $0.target + "\u{0}" + $0.label })
            let occurrences = linkOccurrences(in: body, baseIndent: baseIndent)
            guard !Task.isCancelled else { return [:] }
            for link in occurrences.map(\.link) {
                let key = link.target + "\u{0}" + link.label
                if seen.insert(key).inserted {
                    links.append(link)
                }
            }
            result[node.id] = .init(
                title: title.title, links: links,
                body: body.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return result
    }

    static func appendBlockToNodeBody(
        _ block: String,
        in source: String,
        nodeID: Int
    ) -> String? {
        let parsed = MindMapOutline.nodes(in: source)
        guard let position = parsed.firstIndex(where: { $0.id == nodeID }) else { return nil }
        let lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(nodeID) else { return nil }
        let bodyEnd = parsed.dropFirst(position + 1).first?.id ?? lines.count
        guard bodyEnd > nodeID, bodyEnd <= lines.count else { return nil }

        let insertionLine = (nodeID..<bodyEnd).reversed().first {
            !lines[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? nodeID
        let lineEnding = source.contains("\r\n") ? "\r\n" : "\n"
        let insertionOffset = lines[..<insertionLine].reduce(into: 0) { offset, line in
            offset += (line as NSString).length + 1
        } + (lines[insertionLine] as NSString).length
            - (lineEnding == "\r\n" && insertionLine < lines.count - 1
               && lines[insertionLine].hasSuffix("\r") ? 1 : 0)

        let nodeIndent = leadingIndentColumns(in: lines[nodeID])
        let continuationIndent = MindMapOutline.listContinuationIndent(in: source, nodeID: nodeID) ?? nodeIndent
        let blockLines = block
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .newlines)
            .components(separatedBy: .newlines)
        guard blockLines.contains(where: {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { return nil }

        let indentation = String(repeating: " ", count: continuationIndent)
        let indentedBlock = blockLines.map {
            $0.isEmpty ? $0 : indentation + $0
        }.joined(separator: lineEnding)
        return MarkdownEditing.insert(
            "\(lineEnding)\(lineEnding)\(indentedBlock)\(lineEnding)\(lineEnding)",
            into: source,
            selection: NSRange(location: insertionOffset, length: 0)
        ).text
    }

    private static func containsNewline(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) })
    }

    static func appendMarkdownLinkToNodeBody(
        _ markdownLink: String,
        in source: String,
        nodeID: Int
    ) -> String? {
        let block = markdownLink.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !containsNewline(block) else { return nil }
        let incoming = links(in: block)
        guard incoming.count == 1, let link = incoming.first else { return nil }

        let parsed = MindMapOutline.nodes(in: source)
        guard parsed.contains(where: { $0.id == nodeID }) else { return nil }
        let existing = presentations(in: source, nodes: parsed)[nodeID]?.links ?? []
        if existing.contains(where: { $0.target == link.target }) { return source }
        return appendBlockToNodeBody(block, in: source, nodeID: nodeID)
    }

    static func appendWikiLink(
        in source: String,
        nodeID: Int,
        target: String,
        label: String
    ) -> String? {
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = MindMapOutline.nodes(in: source)
        var lines = source.components(separatedBy: "\n")
        guard !cleanTarget.isEmpty,
              !cleanTarget.contains("|"),
              !cleanTarget.contains("]"),
              !containsNewline(cleanTarget),
              let node = parsed.first(where: { $0.id == nodeID }),
              lines.indices.contains(nodeID)
        else { return nil }

        if links(in: node.title).contains(where: { $0.target == cleanTarget }) {
            return source
        }

        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let labelIsSafe = !cleanLabel.isEmpty
            && !cleanLabel.contains("|")
            && !cleanLabel.contains("]")
            && !containsNewline(cleanLabel)
        let markup = labelIsSafe
            ? "[[\(cleanTarget)|\(cleanLabel)]]"
            : "[[\(cleanTarget)]]"

        var line = lines[nodeID]
        let lineEnding = line.hasSuffix("\r") ? "\r" : ""
        if !lineEnding.isEmpty { line.removeLast() }
        if headingLevel(in: line) != nil {
            line = strippingATXClosingSequence(from: line)
        }
        let separator = line.hasSuffix(" ") ? "" : " "
        lines[nodeID] = line + separator + markup + lineEnding
        return lines.joined(separator: "\n")
    }

    static func knowledgeLinks(
        in markdown: String,
        nodes suppliedNodes: [MindMapNode]? = nil
    ) -> [MindMapLink] {
        var seen: Set<String> = []
        return linkOccurrences(in: markdown, nodes: suppliedNodes).compactMap { occurrence in
            let link = occurrence.link
            let key = link.target + "\u{0}" + link.label
            return seen.insert(key).inserted ? link : nil
        }
    }
}
