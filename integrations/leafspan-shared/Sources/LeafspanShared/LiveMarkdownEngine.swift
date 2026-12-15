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
    case mathBlockDelimiter(isOpening: Bool)
    case mathBlockBody
    case tableRow(isSeparator: Bool)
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
    case inlineMath(contentRange: NSRange, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case image(altRange: NSRange, path: String, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case link(labelRange: NSRange, urlString: String, leadingSyntax: NSRange, trailingSyntax: NSRange)
    case wikiLink(labelRange: NSRange, target: String, leadingSyntax: NSRange, trailingSyntax: NSRange)
}

public enum LeafspanTableAlignment: String, Codable, Equatable, Sendable {
    case none
    case left
    case center
    case right

    public var markdownSeparator: String {
        switch self {
        case .none: "---"
        case .left: ":---"
        case .center: ":---:"
        case .right: "---:"
        }
    }

    public var next: LeafspanTableAlignment {
        switch self {
        case .none: .left
        case .left: .center
        case .center: .right
        case .right: .none
        }
    }
}

public struct LeafspanLiveMarkdownTable: Equatable, Sendable {
    public let range: NSRange
    public let headers: [String]
    public let alignments: [LeafspanTableAlignment]
    public let rows: [[String]]

    public init(
        range: NSRange,
        headers: [String],
        alignments: [LeafspanTableAlignment],
        rows: [[String]]
    ) {
        self.range = range
        self.headers = headers
        self.alignments = alignments
        self.rows = rows
    }

    public func updatingHeader(at column: Int, to value: String) -> LeafspanLiveMarkdownTable {
        guard headers.indices.contains(column) else { return self }
        var nextHeaders = headers
        nextHeaders[column] = value
        return LeafspanLiveMarkdownTable(range: range, headers: nextHeaders, alignments: alignments, rows: rows)
    }

    public func updatingCell(row: Int, column: Int, to value: String) -> LeafspanLiveMarkdownTable {
        guard rows.indices.contains(row), headers.indices.contains(column) else { return self }
        var nextRows = rows
        var targetRow = nextRows[row]
        while targetRow.count < headers.count { targetRow.append("") }
        targetRow[column] = value
        nextRows[row] = targetRow
        return LeafspanLiveMarkdownTable(range: range, headers: headers, alignments: alignments, rows: nextRows)
    }

    public func addingRow() -> LeafspanLiveMarkdownTable {
        let emptyRow = Array(repeating: "", count: max(1, headers.count))
        return LeafspanLiveMarkdownTable(range: range, headers: headers, alignments: alignments, rows: rows + [emptyRow])
    }

    public func removingRow(at row: Int) -> LeafspanLiveMarkdownTable {
        guard rows.indices.contains(row) else { return self }
        var nextRows = rows
        nextRows.remove(at: row)
        return LeafspanLiveMarkdownTable(range: range, headers: headers, alignments: alignments, rows: nextRows)
    }

    public func addingColumn(title: String = "Column") -> LeafspanLiveMarkdownTable {
        let nextHeaders = headers + [title]
        let nextAlignments = alignments + [.none]
        let nextRows = rows.map { row in
            var padded = row
            while padded.count < headers.count { padded.append("") }
            return padded + [""]
        }
        return LeafspanLiveMarkdownTable(range: range, headers: nextHeaders, alignments: nextAlignments, rows: nextRows)
    }

    public func removingColumn(at column: Int) -> LeafspanLiveMarkdownTable {
        guard headers.count > 1, headers.indices.contains(column) else { return self }
        var nextHeaders = headers
        nextHeaders.remove(at: column)
        var nextAlignments = alignments
        if nextAlignments.indices.contains(column) {
            nextAlignments.remove(at: column)
        }
        let nextRows = rows.map { row in
            var copy = row
            if copy.indices.contains(column) { copy.remove(at: column) }
            return copy
        }
        return LeafspanLiveMarkdownTable(range: range, headers: nextHeaders, alignments: nextAlignments, rows: nextRows)
    }

    public func cyclingAlignment(at column: Int) -> LeafspanLiveMarkdownTable {
        guard headers.indices.contains(column) else { return self }
        var nextAlignments = alignments
        while nextAlignments.count < headers.count { nextAlignments.append(.none) }
        nextAlignments[column] = nextAlignments[column].next
        return LeafspanLiveMarkdownTable(range: range, headers: headers, alignments: nextAlignments, rows: rows)
    }

    public func serializedMarkdown() -> String {
        let colCount = max(1, headers.count)
        func escapedCell(_ raw: String) -> String {
            raw.replacingOccurrences(of: "|", with: "\\|")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespaces)
        }
        let headerLine = "| " + (0..<colCount).map { i in
            let cell = headers.indices.contains(i) ? escapedCell(headers[i]) : ""
            return cell.isEmpty ? " " : cell
        }.joined(separator: " | ") + " |"

        let separatorLine = "| " + (0..<colCount).map { i in
            let align = alignments.indices.contains(i) ? alignments[i] : .none
            return align.markdownSeparator
        }.joined(separator: " | ") + " |"

        let bodyLines = rows.map { row in
            "| " + (0..<colCount).map { i in
                let cell = row.indices.contains(i) ? escapedCell(row[i]) : ""
                return cell.isEmpty ? " " : cell
            }.joined(separator: " | ") + " |"
        }

        return ([headerLine, separatorLine] + bodyLines).joined(separator: "\n")
    }

    public func replacing(in source: String) -> String {
        let ns = source as NSString
        let safeLoc = min(max(0, range.location), ns.length)
        let safeLen = min(max(0, range.length), ns.length - safeLoc)
        return ns.replacingCharacters(in: NSRange(location: safeLoc, length: safeLen), with: serializedMarkdown())
    }
}

public enum LeafspanLiveRichBlockKind: Equatable, Sendable {
    case image(alt: String, path: String)
    case math(source: String)
    case mermaid(source: String)
    case table(LeafspanLiveMarkdownTable)
}

public struct LeafspanLiveRichBlock: Equatable, Identifiable, Sendable {
    public let id: String
    public let range: NSRange
    public let kind: LeafspanLiveRichBlockKind

    public init(id: String, range: NSRange, kind: LeafspanLiveRichBlockKind) {
        self.id = id
        self.range = range
        self.kind = kind
    }

    public func isActive(selection: NSRange) -> Bool {
        let selStart = selection.location
        let selEnd = selection.location + selection.length
        let rStart = range.location
        let rEnd = NSMaxRange(range)
        if selection.length == 0 {
            return selStart >= rStart && selStart <= rEnd
        }
        return selStart <= rEnd && selEnd >= rStart
    }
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
    public let richBlocks: [LeafspanLiveRichBlock]

    public init(
        source: String,
        frontmatter: LeafspanLiveFrontmatterSummary?,
        lines: [LeafspanLiveMarkdownLine],
        richBlocks: [LeafspanLiveRichBlock] = []
    ) {
        self.source = source
        self.frontmatter = frontmatter
        self.lines = lines
        self.richBlocks = richBlocks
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

        var state = ParseState()
        var cursor = 0

        while cursor < totalLength {
            let fullLineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let content = strippingLineEnding(ns.substring(with: fullLineRange))
            let lineRange = NSRange(location: fullLineRange.location, length: (content as NSString).length)

            if fullLineRange.location < frontmatterEnd {
                state.lines.append(LeafspanLiveMarkdownLine(lineRange: lineRange, fullLineRange: fullLineRange, kind: .frontmatter, syntaxPrefixRange: nil, inlineSpans: []))
                cursor = NSMaxRange(fullLineRange)
                continue
            }

            if !state.inMathBlock, handleCodeFenceStep(content: content, lineRange: lineRange, fullLineRange: fullLineRange, state: &state) {
                cursor = NSMaxRange(fullLineRange)
                continue
            }

            if handleMathBlockStep(ns: ns, content: content, lineRange: lineRange, fullLineRange: fullLineRange, state: &state) {
                cursor = NSMaxRange(fullLineRange)
                continue
            }

            if let tableMatch = parsePipeTable(
                in: ns,
                firstLine: content,
                firstLineRange: lineRange,
                firstFullLineRange: fullLineRange,
                totalLength: totalLength
            ) {
                state.lines.append(contentsOf: tableMatch.lines)
                state.richBlocks.append(
                    LeafspanLiveRichBlock(
                        id: "table-\(tableMatch.table.range.location)-\(tableMatch.table.range.length)",
                        range: tableMatch.table.range,
                        kind: .table(tableMatch.table)
                    )
                )
                cursor = tableMatch.nextCursor
                continue
            }

            appendRegularLine(ns: ns, content: content, lineRange: lineRange, fullLineRange: fullLineRange, state: &state)
            cursor = NSMaxRange(fullLineRange)
        }

        return LeafspanLiveMarkdownDocument(
            source: source,
            frontmatter: frontmatter,
            lines: state.lines,
            richBlocks: state.richBlocks
        )
    }

    private struct ParseState {
        var lines: [LeafspanLiveMarkdownLine] = []
        var richBlocks: [LeafspanLiveRichBlock] = []
        var inCodeFence = false
        var activeFenceChar: Character = "`"
        var activeFenceCount = 3
        var activeFenceLanguage = ""
        var activeFenceOrigin = 0
        var activeFenceBody: [String] = []
        var inMathBlock = false
        var mathBlockOrigin = 0
        var mathBlockBody: [String] = []
    }

    private static func handleCodeFenceStep(
        content: String,
        lineRange: NSRange,
        fullLineRange: NSRange,
        state: inout ParseState
    ) -> Bool {
        if let fence = parseCodeFence(content) {
            if !state.inCodeFence {
                state.inCodeFence = true
                state.activeFenceChar = fence.char
                state.activeFenceCount = fence.count
                state.activeFenceLanguage = fence.language.lowercased()
                state.activeFenceOrigin = lineRange.location
                state.activeFenceBody.removeAll(keepingCapacity: true)
                state.lines.append(LeafspanLiveMarkdownLine(lineRange: lineRange, fullLineRange: fullLineRange, kind: .codeFence(isOpening: true), syntaxPrefixRange: lineRange, inlineSpans: []))
                return true
            } else if fence.char == state.activeFenceChar && fence.count >= state.activeFenceCount && fence.infoIsEmpty {
                state.inCodeFence = false
                state.lines.append(LeafspanLiveMarkdownLine(lineRange: lineRange, fullLineRange: fullLineRange, kind: .codeFence(isOpening: false), syntaxPrefixRange: lineRange, inlineSpans: []))
                if state.activeFenceLanguage == "mermaid" {
                    let blockRange = NSRange(location: state.activeFenceOrigin, length: NSMaxRange(lineRange) - state.activeFenceOrigin)
                    state.richBlocks.append(LeafspanLiveRichBlock(id: "mermaid-\(blockRange.location)-\(blockRange.length)", range: blockRange, kind: .mermaid(source: state.activeFenceBody.joined(separator: "\n"))))
                }
                state.activeFenceLanguage = ""
                state.activeFenceBody.removeAll(keepingCapacity: true)
                return true
            }
        }

        if state.inCodeFence {
            state.activeFenceBody.append(content)
            state.lines.append(LeafspanLiveMarkdownLine(lineRange: lineRange, fullLineRange: fullLineRange, kind: .codeBlockBody, syntaxPrefixRange: nil, inlineSpans: []))
            return true
        }
        return false
    }

    private static func handleMathBlockStep(
        ns: NSString,
        content: String,
        lineRange: NSRange,
        fullLineRange: NSRange,
        state: inout ParseState
    ) -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        if trimmed == "$$" {
            if !state.inMathBlock {
                if hasClosingMathDelimiter(in: ns, startingAt: NSMaxRange(fullLineRange)) {
                    state.inMathBlock = true
                    state.mathBlockOrigin = lineRange.location
                    state.mathBlockBody.removeAll(keepingCapacity: true)
                    state.lines.append(LeafspanLiveMarkdownLine(lineRange: lineRange, fullLineRange: fullLineRange, kind: .mathBlockDelimiter(isOpening: true), syntaxPrefixRange: lineRange, inlineSpans: []))
                    return true
                }
            } else {
                state.inMathBlock = false
                state.lines.append(LeafspanLiveMarkdownLine(lineRange: lineRange, fullLineRange: fullLineRange, kind: .mathBlockDelimiter(isOpening: false), syntaxPrefixRange: lineRange, inlineSpans: []))
                let blockRange = NSRange(location: state.mathBlockOrigin, length: NSMaxRange(lineRange) - state.mathBlockOrigin)
                state.richBlocks.append(LeafspanLiveRichBlock(id: "math-\(blockRange.location)-\(blockRange.length)", range: blockRange, kind: .math(source: state.mathBlockBody.joined(separator: "\n"))))
                state.mathBlockBody.removeAll(keepingCapacity: true)
                return true
            }
        }

        if state.inMathBlock {
            state.mathBlockBody.append(content)
            state.lines.append(LeafspanLiveMarkdownLine(lineRange: lineRange, fullLineRange: fullLineRange, kind: .mathBlockBody, syntaxPrefixRange: nil, inlineSpans: []))
            return true
        }

        if trimmed.hasPrefix("$$"), trimmed.hasSuffix("$$"), trimmed.count > 4 {
            let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty {
                state.lines.append(LeafspanLiveMarkdownLine(lineRange: lineRange, fullLineRange: fullLineRange, kind: .mathBlockBody, syntaxPrefixRange: nil, inlineSpans: []))
                state.richBlocks.append(LeafspanLiveRichBlock(id: "math-\(lineRange.location)-\(lineRange.length)", range: lineRange, kind: .math(source: inner)))
                return true
            }
        }
        return false
    }

    private static func appendRegularLine(
        ns: NSString,
        content: String,
        lineRange: NSRange,
        fullLineRange: NSRange,
        state: inout ParseState
    ) {
        let classified = classifyLine(content, lineOrigin: lineRange.location)
        let inlineSpans = parseInlineSpans(in: content, lineOrigin: lineRange.location, prefixLength: classified.inlineStartOffset)
        for span in inlineSpans {
            if case .image(let altRange, let path, let leading, let trailing) = span {
                let altText = altRange.length > 0 ? ns.substring(with: altRange) : ""
                let fullImageRange = NSRange(location: leading.location, length: NSMaxRange(trailing) - leading.location)
                state.richBlocks.append(LeafspanLiveRichBlock(id: "img-\(fullImageRange.location)-\(fullImageRange.length)", range: fullImageRange, kind: .image(alt: altText, path: path)))
            }
        }
        state.lines.append(LeafspanLiveMarkdownLine(lineRange: lineRange, fullLineRange: fullLineRange, kind: classified.kind, syntaxPrefixRange: classified.syntaxPrefixRange, inlineSpans: inlineSpans))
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
    private static let inlineMathRegex = try? NSRegularExpression(pattern: #"(?<!\\)(?<!\$)\$(?!\$)(?=\S)([^$\n]+?)(?<=\S)(?<!\\)\$(?!\$)(?!\d)"#)
    private static let markdownImageRegex = try? NSRegularExpression(pattern: #"!\[([^\]\n]*)\]\(([^)\n]+)\)"#)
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
        collectInlineMath(in: content, ns: ns, searchRange: searchRange, lineOrigin: lineOrigin, occupied: &occupied, into: &spans)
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
        if let imageRegex = Self.markdownImageRegex {
            for m in imageRegex.matches(in: content, range: searchRange) {
                let full = m.range
                let alt = m.range(at: 1)
                let pathRange = m.range(at: 2)
                guard canClaim(full, length: ns.length, occupied: occupied), pathRange.length > 0 else { continue }
                claim(full, in: &occupied)
                let leadLen = alt.location - full.location // `![`
                let trailStart = NSMaxRange(alt)
                spans.append(.image(
                    altRange: shift(alt, by: lineOrigin),
                    path: ns.substring(with: pathRange).trimmingCharacters(in: .whitespaces),
                    leadingSyntax: shift(NSRange(location: full.location, length: leadLen), by: lineOrigin),
                    trailingSyntax: shift(NSRange(location: trailStart, length: NSMaxRange(full) - trailStart), by: lineOrigin)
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

    private static func collectInlineMath(
        in content: String,
        ns: NSString,
        searchRange: NSRange,
        lineOrigin: Int,
        occupied: inout IndexSet,
        into spans: inout [LeafspanLiveMarkdownInlineSpan]
    ) {
        guard let mathRegex = Self.inlineMathRegex else { return }
        for m in mathRegex.matches(in: content, range: searchRange) {
            let full = m.range
            let inner = m.range(at: 1)
            guard canClaim(full, length: ns.length, occupied: occupied), inner.length > 0 else { continue }
            claim(full, in: &occupied)
            spans.append(.inlineMath(
                contentRange: shift(inner, by: lineOrigin),
                leadingSyntax: shift(NSRange(location: full.location, length: 1), by: lineOrigin),
                trailingSyntax: shift(NSRange(location: NSMaxRange(full) - 1, length: 1), by: lineOrigin)
            ))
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
        let language: String
        let infoIsEmpty: Bool
    }

    private static func parseCodeFence(_ line: String) -> CodeFenceInfo? {
        let trimmed = line.drop(while: { $0 == " " })
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let fence = trimmed.prefix { $0 == first }
        guard fence.count >= 3 else { return nil }
        let rest = trimmed.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
        let langToken = rest.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        return CodeFenceInfo(char: first, count: fence.count, language: langToken, infoIsEmpty: rest.isEmpty)
    }

    private static func hasClosingMathDelimiter(in ns: NSString, startingAt start: Int) -> Bool {
        var cursor = start
        while cursor < ns.length {
            let lr = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let raw = strippingLineEnding(ns.substring(with: lr))
            if raw.trimmingCharacters(in: .whitespaces) == "$$" {
                return true
            }
            cursor = NSMaxRange(lr)
        }
        return false
    }

    private struct PipeTableMatch {
        let lines: [LeafspanLiveMarkdownLine]
        let table: LeafspanLiveMarkdownTable
        let nextCursor: Int
    }

    private static func parsePipeTable(
        in ns: NSString,
        firstLine: String,
        firstLineRange: NSRange,
        firstFullLineRange: NSRange,
        totalLength: Int
    ) -> PipeTableMatch? {
        guard firstLine.contains("|"),
              let headers = splitPipeCells(firstLine),
              !headers.isEmpty else {
            return nil
        }
        let secondCursor = NSMaxRange(firstFullLineRange)
        guard secondCursor < totalLength else { return nil }

        let sepFullRange = ns.lineRange(for: NSRange(location: secondCursor, length: 0))
        let sepContent = strippingLineEnding(ns.substring(with: sepFullRange))
        let sepLineRange = NSRange(location: sepFullRange.location, length: (sepContent as NSString).length)
        guard sepContent.contains("|"),
              let alignments = parseTableSeparatorAlignments(sepContent),
              alignments.count == headers.count else {
            return nil
        }

        let headerSpans = parseInlineSpans(in: firstLine, lineOrigin: firstLineRange.location, prefixLength: 0)
        var tableLines: [LeafspanLiveMarkdownLine] = [
            LeafspanLiveMarkdownLine(
                lineRange: firstLineRange,
                fullLineRange: firstFullLineRange,
                kind: .tableRow(isSeparator: false),
                syntaxPrefixRange: nil,
                inlineSpans: headerSpans
            ),
            LeafspanLiveMarkdownLine(
                lineRange: sepLineRange,
                fullLineRange: sepFullRange,
                kind: .tableRow(isSeparator: true),
                syntaxPrefixRange: nil,
                inlineSpans: []
            )
        ]

        var rows: [[String]] = []
        var cursor = NSMaxRange(sepFullRange)
        var lastLineRange = sepLineRange

        while cursor < totalLength {
            let rowFullRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let rowContent = strippingLineEnding(ns.substring(with: rowFullRange))
            let trimmedRow = rowContent.trimmingCharacters(in: .whitespaces)
            guard !trimmedRow.isEmpty,
                  rowContent.contains("|"),
                  !trimmedRow.hasPrefix("#"),
                  parseCodeFence(rowContent) == nil,
                  trimmedRow != "$$",
                  let rowCells = splitPipeCells(rowContent) else {
                break
            }

            let rowLineRange = NSRange(location: rowFullRange.location, length: (rowContent as NSString).length)
            var padded = rowCells
            if padded.count < headers.count {
                padded.append(contentsOf: Array(repeating: "", count: headers.count - padded.count))
            } else if padded.count > headers.count {
                padded = Array(padded.prefix(headers.count))
            }
            rows.append(padded)

            let rowSpans = parseInlineSpans(in: rowContent, lineOrigin: rowLineRange.location, prefixLength: 0)
            tableLines.append(
                LeafspanLiveMarkdownLine(
                    lineRange: rowLineRange,
                    fullLineRange: rowFullRange,
                    kind: .tableRow(isSeparator: false),
                    syntaxPrefixRange: nil,
                    inlineSpans: rowSpans
                )
            )
            lastLineRange = rowLineRange
            cursor = NSMaxRange(rowFullRange)
        }

        let tableRange = NSRange(location: firstLineRange.location, length: NSMaxRange(lastLineRange) - firstLineRange.location)
        let table = LeafspanLiveMarkdownTable(
            range: tableRange,
            headers: headers,
            alignments: alignments,
            rows: rows
        )
        return PipeTableMatch(lines: tableLines, table: table, nextCursor: cursor)
    }

    private static func splitPipeCells(_ line: String) -> [String]? {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return nil }
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") { trimmed.removeLast() }

        var cells: [String] = []
        var current = ""
        var escaping = false
        for ch in trimmed {
            if escaping {
                current.append(ch)
                escaping = false
            } else if ch == "\\" {
                escaping = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(ch)
            }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func parseTableSeparatorAlignments(_ line: String) -> [LeafspanTableAlignment]? {
        guard let rawCells = splitPipeCells(line), !rawCells.isEmpty else { return nil }
        var alignments: [LeafspanTableAlignment] = []
        for raw in rawCells {
            let cell = raw.trimmingCharacters(in: .whitespaces)
            guard !cell.isEmpty else { return nil }
            let startsColon = cell.hasPrefix(":")
            let endsColon = cell.hasSuffix(":")
            let middle = cell.dropFirst(startsColon ? 1 : 0).dropLast(endsColon ? 1 : 0)
            guard !middle.isEmpty, middle.allSatisfy({ $0 == "-" }) else { return nil }
            switch (startsColon, endsColon) {
            case (true, true): alignments.append(.center)
            case (true, false): alignments.append(.left)
            case (false, true): alignments.append(.right)
            case (false, false): alignments.append(.none)
            }
        }
        return alignments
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

