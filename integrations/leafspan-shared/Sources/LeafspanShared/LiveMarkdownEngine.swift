import Foundation

/// Shared editor engine preference across macOS, iPadOS, and iOS.
/// Defaults to Typora-style live WYSIWYG (`livePreview`) while preserving
/// lossless 1-click switching to classic raw source & split preview (`classicSource`).
public enum LeafspanMarkdownEditorEngineMode: String, Codable, CaseIterable, Sendable {
    case livePreview
    case classicSource

    public static let userDefaultsKey = "leafspan.markdownEditorEngineMode"

    public static func restored(from rawValue: String?) -> LeafspanMarkdownEditorEngineMode {
        guard let rawValue, let mode = LeafspanMarkdownEditorEngineMode(rawValue: rawValue) else {
            return .livePreview
        }
        return mode
    }
}

/// Parsed YAML frontmatter summary for collapsing raw YAML into a top tag capsule bar.
public struct LeafspanLiveFrontmatterSummary: Equatable, Sendable {
    public let range: NSRange
    public let tags: [String]
    public let propertyCount: Int

    public init(range: NSRange, tags: [String], propertyCount: Int) {
        self.range = range
        self.tags = tags
        self.propertyCount = propertyCount
    }
}

public enum LeafspanLiveMarkdownLineKind: Equatable, Sendable {
    case frontmatter
    case heading(level: Int)
    case taskItem(checked: Bool, checkboxRange: NSRange)
    case bulletList
    case orderedList
    case blockquote
    case codeFence(isOpening: Bool)
    case codeBlockBody
    case horizontalRule
    case paragraph
}

public enum LeafspanLiveMarkdownInlineSpan: Equatable, Sendable {
    case bold(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case italic(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case boldItalic(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case strikethrough(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case highlight(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case inlineCode(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case link(labelRange: NSRange, urlString: String, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case wikiLink(labelRange: NSRange, target: String, leadingSyntax: NSRange, trailingSyntax: NSRange)
}

public struct LeafspanLiveMarkdownLine: Equatable, Sendable {
    public let lineRange: NSRange
    public let fullLineRange: NSRange
    public let kind: LeafspanLiveMarkdownLineKind
    public let syntaxPrefixRange: NSRange?
    public let inlineSpans: [LeafspanLiveMarkdownInlineSpan]

    public init(
        lineRange: NSRange,
        fullLineRange: NSRange,
        kind: LeafspanLiveMarkdownLineKind,
        syntaxPrefixRange: NSRange?,
        inlineSpans: [LeafspanLiveMarkdownInlineSpan]
    ) {
        self.lineRange = lineRange
        self.fullLineRange = fullLineRange
        self.kind = kind
        self.syntaxPrefixRange = syntaxPrefixRange
        self.inlineSpans = inlineSpans
    }

    /// Returns true if the caret or selection touches this line.
    public func isActive(selection: NSRange) -> Bool {
        let selStart = selection.location
        let selEnd = selection.location + selection.length
        let lineStart = lineRange.location
        let lineEnd = lineRange.location + lineRange.length
        if selection.length == 0 {
            return selStart >= lineStart && selStart <= lineEnd
        }
        return selStart <= lineEnd && selEnd >= lineStart
    }
}

public struct LeafspanLiveMarkdownDocument: Equatable, Sendable {
    public let source: String
    public let frontmatter: LeafspanLiveFrontmatterSummary?
    public let lines: [LeafspanLiveMarkdownLine]

    public init(
        source: String,
        frontmatter: LeafspanLiveFrontmatterSummary?,
        lines: [LeafspanLiveMarkdownLine]
    ) {
        self.source = source
        self.frontmatter = frontmatter
        self.lines = lines
    }
}

/// Platform-neutral TextKit live-preview Markdown parser and attribute engine.
/// Preserves 100% of the underlying `.md` UTF-16 characters so IME composition,
/// Apple Pencil Scribble, UndoManager, and file saving remain completely lossless.
public enum LeafspanLiveMarkdownEngine {
    /// Never mutate `NSTextStorage` attributes while IME marked text or Scribble is active.
    public static func shouldDeferStyling(hasMarkedText: Bool, isScribbleActive: Bool = false) -> Bool {
        hasMarkedText || isScribbleActive
    }

    public static func extractFrontmatter(in source: String) -> LeafspanLiveFrontmatterSummary? {
        let ns = source as NSString
        guard ns.length >= 3 else { return nil }
        let firstLineRange = ns.lineRange(for: NSRange(location: 0, length: 0))
        let firstLine = strippingLineEnding(ns.substring(with: firstLineRange))
        guard firstLine.trimmingCharacters(in: .whitespaces) == "---" else { return nil }

        var cursor = NSMaxRange(firstLineRange)
        var yamlLines: [String] = []
        while cursor < ns.length {
            let lr = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let raw = strippingLineEnding(ns.substring(with: lr))
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                let fullRange = NSRange(location: 0, length: NSMaxRange(lr))
                let tags = parseTagsFromYAMLLines(yamlLines)
                let propCount = yamlLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
                return LeafspanLiveFrontmatterSummary(
                    range: fullRange,
                    tags: tags,
                    propertyCount: propCount
                )
            }
            yamlLines.append(raw)
            cursor = NSMaxRange(lr)
        }
        return nil
    }

    public static func parse(_ source: String) -> LeafspanLiveMarkdownDocument {
        let ns = source as NSString
        let totalLength = ns.length
        let frontmatter = extractFrontmatter(in: source)
        let frontmatterEnd = frontmatter.map { NSMaxRange($0.range) } ?? 0

        var lines: [LeafspanLiveMarkdownLine] = []
        var cursor = 0
        var inCodeFence = false
        var activeFenceChar: Character = "`"
        var activeFenceCount = 3

        while cursor < totalLength {
            let fullLineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let rawLine = ns.substring(with: fullLineRange)
            let content = strippingLineEnding(rawLine)
            let lineRange = NSRange(location: fullLineRange.location, length: (content as NSString).length)

            if fullLineRange.location < frontmatterEnd {
                lines.append(
                    LeafspanLiveMarkdownLine(
                        lineRange: lineRange,
                        fullLineRange: fullLineRange,
                        kind: .frontmatter,
                        syntaxPrefixRange: nil,
                        inlineSpans: []
                    )
                )
                cursor = NSMaxRange(fullLineRange)
                continue
            }

            if let fence = parseCodeFence(content) {
                if !inCodeFence {
                    inCodeFence = true
                    activeFenceChar = fence.char
                    activeFenceCount = fence.count
                    lines.append(
                        LeafspanLiveMarkdownLine(
                            lineRange: lineRange,
                            fullLineRange: fullLineRange,
                            kind: .codeFence(isOpening: true),
                            syntaxPrefixRange: lineRange,
                            inlineSpans: []
                        )
                    )
                    cursor = NSMaxRange(fullLineRange)
                    continue
                } else if fence.char == activeFenceChar && fence.count >= activeFenceCount && fence.infoIsEmpty {
                    inCodeFence = false
                    lines.append(
                        LeafspanLiveMarkdownLine(
                            lineRange: lineRange,
                            fullLineRange: fullLineRange,
                            kind: .codeFence(isOpening: false),
                            syntaxPrefixRange: lineRange,
                            inlineSpans: []
                        )
                    )
                    cursor = NSMaxRange(fullLineRange)
                    continue
                }
            }

            if inCodeFence {
                lines.append(
                    LeafspanLiveMarkdownLine(
                        lineRange: lineRange,
                        fullLineRange: fullLineRange,
                        kind: .codeBlockBody,
                        syntaxPrefixRange: nil,
                        inlineSpans: []
                    )
                )
                cursor = NSMaxRange(fullLineRange)
                continue
            }

            let classified = classifyLine(content, lineOrigin: lineRange.location)
            let inlineSpans = parseInlineSpans(in: content, lineOrigin: lineRange.location, prefixLength: classified.inlineStartOffset)
            lines.append(
                LeafspanLiveMarkdownLine(
                    lineRange: lineRange,
                    fullLineRange: fullLineRange,
                    kind: classified.kind,
                    syntaxPrefixRange: classified.syntaxPrefixRange,
                    inlineSpans: inlineSpans
                )
            )
            cursor = NSMaxRange(fullLineRange)
        }

        return LeafspanLiveMarkdownDocument(
            source: source,
            frontmatter: frontmatter,
            lines: lines
        )
    }

    /// Checks whether a click/tap at `utf16Index` hit a task checkbox `[ ]` / `[x]`
    /// and returns the toggled Markdown edit result if so.
    public static func togglingCheckbox(in source: String, atUTF16Index utf16Index: Int) -> MarkdownEditResult? {
        let doc = parse(source)
        for line in doc.lines {
            if case .taskItem(_, let checkboxRange) = line.kind {
                // Allow a generous hit target covering the marker prefix (`- [ ]`)
                let hitStart = line.lineRange.location
                let hitEnd = NSMaxRange(checkboxRange) + 1
                if utf16Index >= hitStart && utf16Index <= hitEnd {
                    return MarkdownSmartEditing.toggleTaskCompletion(
                        in: source,
                        selection: NSRange(location: checkboxRange.location, length: 0)
                    )
                }
            }
        }
        return nil
    }

    // MARK: - Private Line & Inline Parsing

    private static let inlineCodeRegex = try? NSRegularExpression(pattern: #"`([^`\n]+)`"#)
    private static let markdownLinkRegex = try? NSRegularExpression(pattern: #"(?<!!)\[([^\]\n]+)\]\(([^)\n]+)\)"#)
    private static let wikiLinkRegex = try? NSRegularExpression(pattern: #"\[\[([^\]\n|]+)(?:\|([^\]\n]+))?\]\]"#)
    private static let boldItalicRegex = try? NSRegularExpression(pattern: #"(\*\*\*|___)(?=\S)(.+?)(?<=\S)\1"#)
    private static let boldRegex = try? NSRegularExpression(pattern: #"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let strikeRegex = try? NSRegularExpression(pattern: #"~~(?=\S)(.+?)(?<=\S)~~"#)
    private static let highlightRegex = try? NSRegularExpression(pattern: #"==(?=\S)(.+?)(?<=\S)=="#)
    private static let italicRegex = try? NSRegularExpression(pattern: #"(?<!\*)\*(?!\*)(?=\S)([^*\n]+?)(?<=\S)(?<!\*)\*(?!\*)"#)

    private struct LineClassification {
        let kind: LeafspanLiveMarkdownLineKind
        let syntaxPrefixRange: NSRange?
        let inlineStartOffset: Int
    }

    private static func classifyLine(_ content: String, lineOrigin: Int) -> LineClassification {
        let leadingSpaces = content.prefix { $0 == " " || $0 == "\t" }
        let indentUTF16 = (String(leadingSpaces) as NSString).length
        let trimmed = String(content.dropFirst(leadingSpaces.count))

        // Horizontal rule: ---, ***, ___ (3+ matching chars, optional spaces)
        if isHorizontalRule(trimmed) {
            return LineClassification(
                kind: .horizontalRule,
                syntaxPrefixRange: NSRange(location: lineOrigin, length: (content as NSString).length),
                inlineStartOffset: (content as NSString).length
            )
        }

        // ATX Heading: # .. ###### followed by space
        if indentUTF16 <= 3 {
            let hashes = trimmed.prefix { $0 == "#" }
            if (1...6).contains(hashes.count), trimmed.dropFirst(hashes.count).first == " " {
                let prefixLen = indentUTF16 + hashes.count + 1
                return LineClassification(
                    kind: .heading(level: hashes.count),
                    syntaxPrefixRange: NSRange(location: lineOrigin + indentUTF16, length: hashes.count + 1),
                    inlineStartOffset: prefixLen
                )
            }
        }

        // Task list: - [ ] , * [x] , + [X] (also matches empty task `- [ ]`)
        if trimmed.count >= 5, let marker = trimmed.first, marker == "-" || marker == "*" || marker == "+" {
            let afterMarker = trimmed.dropFirst()
            let isUnchecked = afterMarker == " [ ]" || afterMarker.hasPrefix(" [ ] ")
            let isChecked = afterMarker == " [x]" || afterMarker == " [X]" || afterMarker.hasPrefix(" [x] ") || afterMarker.hasPrefix(" [X] ")
            if isUnchecked || isChecked {
                let checkboxRange = NSRange(location: lineOrigin + indentUTF16 + 2, length: 3) // `[ ]` or `[x]`
                let prefixRange = NSRange(location: lineOrigin + indentUTF16, length: 2) // `- `
                let inlineStart = min((content as NSString).length, indentUTF16 + 6)
                return LineClassification(
                    kind: .taskItem(checked: isChecked, checkboxRange: checkboxRange),
                    syntaxPrefixRange: prefixRange,
                    inlineStartOffset: inlineStart
                )
            }
        }

        // Bullet list: - , * , +
        if trimmed.count >= 2, let marker = trimmed.first, marker == "-" || marker == "*" || marker == "+" {
            if trimmed.dropFirst().first == " " {
                return LineClassification(
                    kind: .bulletList,
                    syntaxPrefixRange: NSRange(location: lineOrigin + indentUTF16, length: 2),
                    inlineStartOffset: indentUTF16 + 2
                )
            }
        }

        // Ordered list: 1. , 12)
        let digits = trimmed.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 9 {
            let afterDigits = trimmed.dropFirst(digits.count)
            if let punct = afterDigits.first, punct == "." || punct == ")", afterDigits.dropFirst().first == " " {
                let len = digits.count + 2
                return LineClassification(
                    kind: .orderedList,
                    syntaxPrefixRange: NSRange(location: lineOrigin + indentUTF16, length: len),
                    inlineStartOffset: indentUTF16 + len
                )
            }
        }

        // Blockquote: >
        if trimmed.hasPrefix(">") {
            let prefixLen = trimmed.hasPrefix("> ") ? 2 : 1
            return LineClassification(
                kind: .blockquote,
                syntaxPrefixRange: NSRange(location: lineOrigin + indentUTF16, length: prefixLen),
                inlineStartOffset: indentUTF16 + prefixLen
            )
        }

        return LineClassification(kind: .paragraph, syntaxPrefixRange: nil, inlineStartOffset: 0)
    }

    private static func parseInlineSpans(
        in content: String,
        lineOrigin: Int,
        prefixLength: Int
    ) -> [LeafspanLiveMarkdownInlineSpan] {
        let ns = content as NSString
        guard ns.length > prefixLength else { return [] }
        let searchRange = NSRange(location: prefixLength, length: ns.length - prefixLength)
        var spans: [LeafspanLiveMarkdownInlineSpan] = []
        var occupied = IndexSet()
        collectInlineCodeAndLinks(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, occupied: &occupied, into: &spans)
        collectInlineEmphasis(in: content, searchRange: searchRange, lineOrigin: lineOrigin, length: ns.length, occupied: &occupied, into: &spans)
        return spans
    }

    private static func collectInlineCodeAndLinks(
        in content: String,
        ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        occupied: inout IndexSet,
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        if let codeRegex = Self.inlineCodeRegex {
            for m in codeRegex.matches(in: content, range: searchRange) {
                let full = m.range
                let inner = m.range(at: 1)
                guard canClaim(full, length: ns.length, occupied: occupied), inner.length > 0 else { continue }
                claim(full, in: &occupied)
                spans.append(.inlineCode(
                    contentRange: shift(inner, by: lineOrigin),
                    leadingSyntax: shift(NSRange(location: full.location, length: 1), by: lineOrigin),
                    trailingSyntax: shift(NSRange(location: NSMaxRange(full) - 1, length: 1), by: lineOrigin)
                ))
            }
        }
        if let linkRegex = Self.markdownLinkRegex {
            for m in linkRegex.matches(in: content, range: searchRange) {
                let full = m.range
                let label = m.range(at: 1)
                let urlRange = m.range(at: 2)
                guard canClaim(full, length: ns.length, occupied: occupied), label.length > 0, urlRange.length > 0 else { continue }
                claim(full, in: &occupied)
                spans.append(.link(
                    labelRange: shift(label, by: lineOrigin),
                    urlString: ns.substring(with: urlRange),
                    leadingSyntax: shift(NSRange(location: full.location, length: 1), by: lineOrigin),
                    trailingSyntax: shift(NSRange(location: NSMaxRange(label), length: NSMaxRange(full) - NSMaxRange(label)), by: lineOrigin)
                ))
            }
        }
        if let wikiRegex = Self.wikiLinkRegex {
            for m in wikiRegex.matches(in: content, range: searchRange) {
                let full = m.range
                let targetRange = m.range(at: 1)
                let aliasRange = m.range(at: 2)
                guard canClaim(full, length: ns.length, occupied: occupied), targetRange.length > 0 else { continue }
                claim(full, in: &occupied)
                let visibleRange = aliasRange.location != NSNotFound && aliasRange.length > 0 ? aliasRange : targetRange
                spans.append(.wikiLink(
                    labelRange: shift(visibleRange, by: lineOrigin),
                    target: ns.substring(with: targetRange),
                    leadingSyntax: shift(NSRange(location: full.location, length: visibleRange.location - full.location), by: lineOrigin),
                    trailingSyntax: shift(NSRange(location: NSMaxRange(visibleRange), length: NSMaxRange(full) - NSMaxRange(visibleRange)), by: lineOrigin)
                ))
            }
        }
    }

    private static func collectInlineEmphasis(
        in content: String,
        searchRange: NSRange,
        lineOrigin: Int,
        length: Int,
        occupied: inout IndexSet,
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        let rules: [(NSRegularExpression?, Int, (NSRange, NSRange, NSRange) -> LeafspanLiveMarkdownInlineSpan)] = [
            (Self.boldItalicRegex, 2, { .boldItalic(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) }),
            (Self.boldRegex, 2, { .bold(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) }),
            (Self.strikeRegex, 1, { .strikethrough(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) }),
            (Self.highlightRegex, 1, { .highlight(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) }),
            (Self.italicRegex, 1, { .italic(contentRange: $0, leadingSyntax: $1, trailingSyntax: $2) })
        ]
        for (regex, group, builder) in rules {
            guard let regex else { continue }
            for m in regex.matches(in: content, range: searchRange) {
                let full = m.range
                let inner = m.range(at: group)
                guard canClaim(full, length: length, occupied: occupied), inner.length > 0 else { continue }
                claim(full, in: &occupied)
                let markerLen = (full.length - inner.length) / 2
                let lead = shift(NSRange(location: full.location, length: markerLen), by: lineOrigin)
                let trail = shift(NSRange(location: NSMaxRange(full) - markerLen, length: markerLen), by: lineOrigin)
                spans.append(builder(shift(inner, by: lineOrigin), lead, trail))
            }
        }
    }

    private static func canClaim(_ range: NSRange, length: Int, occupied: IndexSet) -> Bool {
        range.location >= 0 && range.length > 0 && NSMaxRange(range) <= length && !occupied.intersects(integersIn: range.location..<NSMaxRange(range))
    }

    private static func claim(_ range: NSRange, in occupied: inout IndexSet) {
        occupied.insert(integersIn: range.location..<NSMaxRange(range))
    }

    private struct CodeFenceInfo {
        let char: Character
        let count: Int
        let infoIsEmpty: Bool
    }

    private static func parseCodeFence(_ line: String) -> CodeFenceInfo? {
        let trimmed = line.drop(while: { $0 == " " })
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let fence = trimmed.prefix { $0 == first }
        guard fence.count >= 3 else { return nil }
        let rest = trimmed.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
        return CodeFenceInfo(char: first, count: fence.count, infoIsEmpty: rest.isEmpty)
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let noSpaces = trimmed.filter { $0 != " " && $0 != "\t" }
        guard noSpaces.count >= 3, let first = noSpaces.first else { return false }
        guard first == "-" || first == "*" || first == "_" else { return false }
        return noSpaces.allSatisfy { $0 == first }
    }

    private static func strippingLineEnding(_ line: String) -> String {
        if line.hasSuffix("\r\n") {
            return String(line.dropLast(2))
        }
        if line.hasSuffix("\n") || line.hasSuffix("\r") {
            return String(line.dropLast())
        }
        return line
    }

    private static func parseTagsFromYAMLLines(_ yamlLines: [String]) -> [String] {
        var collected: [String] = []
        var idx = 0
        while idx < yamlLines.count {
            let line = yamlLines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let isTopLevel = !line.hasPrefix(" ") && !line.hasPrefix("\t")
            if isTopLevel, let colon = trimmed.firstIndex(of: ":") {
                let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if key == "tags" || key == "tag" {
                    let afterColon = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if !afterColon.isEmpty {
                        let stripped = afterColon
                            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                        let parts = stripped.split(separator: ",").map {
                            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
                                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                        }
                        collected.append(contentsOf: parts)
                    } else {
                        var next = idx + 1
                        while next < yamlLines.count {
                            let nextLine = yamlLines[next]
                            let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                            if nextTrimmed.isEmpty { break }
                            if nextLine.hasPrefix(" ") || nextLine.hasPrefix("\t") || nextTrimmed.hasPrefix("- ") {
                                let item = nextTrimmed.hasPrefix("- ") ? String(nextTrimmed.dropFirst(2)) : nextTrimmed
                                collected.append(item.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")))
                                next += 1
                            } else {
                                break
                            }
                        }
                        idx = next
                        continue
                    }
                }
            }
            idx += 1
        }
        return LeafspanFrontmatterTagEditor.normalizedTags(collected)
    }
    private static func shift(_ range: NSRange, by origin: Int) -> NSRange {
        NSRange(location: origin + range.location, length: range.length)
    }
}


public extension LeafspanLiveMarkdownEngine {
    static func selectionIntersects(_ selection: NSRange, range: NSRange) -> Bool {
        let selStart = selection.location
        let selEnd = selection.location + selection.length
        let rStart = range.location
        let rEnd = NSMaxRange(range)
        if selection.length == 0 {
            return selStart >= rStart && selStart < rEnd
        }
        return selStart < rEnd && selEnd > rStart
    }
}

