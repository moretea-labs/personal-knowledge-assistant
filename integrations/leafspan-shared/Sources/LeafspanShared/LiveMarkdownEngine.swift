import Foundation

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
        var firstLine = strippingLineEnding(ns.substring(with: firstLineRange))
        if firstLine.hasPrefix("\u{FEFF}") {
            firstLine.removeFirst()
        }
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

    public static func parse(
        _ source: String,
        externalReferenceDefinitions: [String: String] = [:]
    ) -> LeafspanLiveMarkdownDocument {
        let ns = source as NSString
        let totalLength = ns.length
        let frontmatter = extractFrontmatter(in: source)
        let frontmatterEnd = frontmatter.map { NSMaxRange($0.range) } ?? 0

        var state = ParseState()
        var mergedRefs = externalReferenceDefinitions
        for (key, value) in extractReferenceLinkDefinitions(in: source, frontmatterEnd: frontmatterEnd) {
            mergedRefs[key] = value
        }
        state.referenceDefinitions = mergedRefs
        var cursor = 0

        while cursor < totalLength {
            let fullLineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let content = strippingLineEnding(ns.substring(with: fullLineRange))
            let lineRange = NSRange(location: fullLineRange.location, length: content.utf16.count)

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
                totalLength: totalLength,
                referenceDefinitions: state.referenceDefinitions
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
        var referenceDefinitions: [String: String] = [:]
        var inCodeFence = false
        var activeFenceChar: Character = "`"
        var activeFenceCount = 3
        var activeFenceLanguage = ""
        var activeFenceOrigin = 0
        var activeFenceBody: [String] = []
        var inMathBlock = false
        var mathBlockOrigin = 0
        var mathBlockBody: [String] = []
        var didScanClosingMathDelimiter = false
        var lastClosingMathDelimiterStart: Int? = nil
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
                if let richKind = LeafspanRichBlockKind.detect(language: state.activeFenceLanguage) {
                    let blockRange = NSRange(location: state.activeFenceOrigin, length: NSMaxRange(lineRange) - state.activeFenceOrigin)
                    let body = state.activeFenceBody.joined(separator: "\n")
                    switch richKind {
                    case .mermaid:
                        state.richBlocks.append(LeafspanLiveRichBlock(id: "mermaid-\(blockRange.location)-\(blockRange.length)", range: blockRange, kind: .mermaid(source: body)))
                    case .math:
                        state.richBlocks.append(LeafspanLiveRichBlock(id: "math-\(blockRange.location)-\(blockRange.length)", range: blockRange, kind: .math(source: body)))
                    }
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
        if !state.inMathBlock && !content.contains("$$") {
            return false
        }
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        if trimmed == "$$" {
            if !state.inMathBlock {
                let nextStart = NSMaxRange(fullLineRange)
                if !state.didScanClosingMathDelimiter {
                    state.didScanClosingMathDelimiter = true
                    state.lastClosingMathDelimiterStart = lastClosingMathDelimiterStart(in: ns, startingAt: nextStart)
                }
                if let lastStart = state.lastClosingMathDelimiterStart, nextStart <= lastStart {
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
            if !inner.isEmpty, !inner.contains("$$") {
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
        let inlineSpans = parseInlineSpans(
            in: content,
            lineOrigin: lineRange.location,
            prefixLength: classified.inlineStartOffset,
            referenceDefinitions: state.referenceDefinitions
        )
        for span in inlineSpans {
            if case .image(let altRange, let path, let leading, let trailing) = span {
                let altText = altRange.length > 0 ? ns.substring(with: altRange) : ""
                let fullImageRange = NSRange(location: leading.location, length: NSMaxRange(trailing) - leading.location)
                let (basePath, fragment) = splitPathAndFragment(path)
                if basePath.lowercased().hasSuffix(".leafnote") {
                    let pageIndex = LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: fragment)
                    state.richBlocks.append(LeafspanLiveRichBlock(
                        id: "leafnote-\(fullImageRange.location)-\(fullImageRange.length)",
                        range: fullImageRange,
                        kind: .leafnoteEmbed(path: basePath, pageIndex: pageIndex, caption: altText)
                    ))
                } else {
                    state.richBlocks.append(LeafspanLiveRichBlock(
                        id: "img-\(fullImageRange.location)-\(fullImageRange.length)",
                        range: fullImageRange,
                        kind: .image(alt: altText, path: path)
                    ))
                }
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

    private static let referenceDefinitionRegex = try? NSRegularExpression(pattern: #"^\s{0,3}\[([^\]]+)\]:\s*(?:<([^>\s]+)>|(\S+))"#)

    private struct LineClassification {
        let kind: LeafspanLiveMarkdownLineKind
        let syntaxPrefixRange: NSRange?
        let inlineStartOffset: Int
    }

    private static func classifyLine(_ content: String, lineOrigin: Int) -> LineClassification {
        let contentLen = content.utf16.count
        var indentUTF16 = 0
        var idx = content.startIndex
        while idx < content.endIndex {
            let ch = content[idx]
            if ch == " " || ch == "\t" {
                indentUTF16 += 1
                idx = content.index(after: idx)
            } else {
                break
            }
        }
        let trimmed = (idx == content.startIndex) ? content : String(content[idx...])
        guard let firstChar = trimmed.first else {
            return LineClassification(kind: .paragraph, syntaxPrefixRange: nil, inlineStartOffset: 0)
        }

        if (firstChar == "-" || firstChar == "*" || firstChar == "_"), isHorizontalRule(trimmed) {
            return LineClassification(kind: .horizontalRule, syntaxPrefixRange: NSRange(location: lineOrigin, length: contentLen), inlineStartOffset: contentLen)
        }
        if indentUTF16 <= 3, firstChar == "#" {
            let hashes = trimmed.prefix { $0 == "#" }
            if (1...6).contains(hashes.count), let sep = trimmed.dropFirst(hashes.count).first, sep == " " || sep == "\t" {
                return LineClassification(kind: .heading(level: hashes.count), syntaxPrefixRange: NSRange(location: lineOrigin + indentUTF16, length: hashes.count + 1), inlineStartOffset: indentUTF16 + hashes.count + 1)
            }
        }
        if firstChar == "-" || firstChar == "*" || firstChar == "+" || (firstChar.isASCII && firstChar.isNumber),
           let listHit = classifyListLine(trimmed, contentLen: contentLen, lineOrigin: lineOrigin, indentUTF16: indentUTF16) {
            return listHit
        }
        if firstChar == ">" {
            let prefixLen = blockquotePrefixUTF16Length(in: trimmed)
            let nsTrimmed = trimmed as NSString
            if prefixLen < nsTrimmed.length, let callout = parseCalloutKind(from: nsTrimmed.substring(from: prefixLen)) {
                return LineClassification(kind: .calloutHeader(kind: callout.kind), syntaxPrefixRange: NSRange(location: lineOrigin + indentUTF16, length: prefixLen), inlineStartOffset: indentUTF16 + prefixLen + callout.tagUTF16Length)
            }
            return LineClassification(kind: .blockquote, syntaxPrefixRange: NSRange(location: lineOrigin + indentUTF16, length: prefixLen), inlineStartOffset: indentUTF16 + prefixLen)
        }
        if indentUTF16 <= 3, firstChar == "[" {
            let fullRange = NSRange(location: 0, length: contentLen)
            if trimmed.hasPrefix("[^"), let fnMatch = Self.footnoteDefinitionRegex?.firstMatch(in: content, range: fullRange) {
                return LineClassification(kind: .footnoteDefinition, syntaxPrefixRange: NSRange(location: lineOrigin + fnMatch.range.location, length: fnMatch.range.length), inlineStartOffset: NSMaxRange(fnMatch.range))
            }
            if trimmed.contains("]:"), Self.referenceDefinitionRegex?.firstMatch(in: content, range: fullRange) != nil {
                return LineClassification(kind: .referenceDefinition, syntaxPrefixRange: NSRange(location: lineOrigin, length: contentLen), inlineStartOffset: contentLen)
            }
        }
        return LineClassification(kind: .paragraph, syntaxPrefixRange: nil, inlineStartOffset: 0)
    }

    private static func classifyListLine(_ trimmed: String, contentLen: Int, lineOrigin: Int, indentUTF16: Int) -> LineClassification? {
        if let marker = trimmed.first, marker == "-" || marker == "*" || marker == "+",
           let sep = trimmed.dropFirst().first, sep == " " || sep == "\t" {
            let afterSep = trimmed.dropFirst(2)
            let isUnchecked = afterSep == "[ ]" || afterSep.hasPrefix("[ ] ") || afterSep.hasPrefix("[ ]\t")
            let isChecked = afterSep == "[x]" || afterSep == "[X]" || afterSep.hasPrefix("[x] ") || afterSep.hasPrefix("[X] ") || afterSep.hasPrefix("[x]\t") || afterSep.hasPrefix("[X]\t")
            if isUnchecked || isChecked {
                let checkboxRange = NSRange(location: lineOrigin + indentUTF16 + 2, length: 3)
                return LineClassification(kind: .taskItem(checked: isChecked, checkboxRange: checkboxRange), syntaxPrefixRange: NSRange(location: lineOrigin + indentUTF16, length: 2), inlineStartOffset: min(contentLen, indentUTF16 + 6))
            }
            return LineClassification(kind: .bulletList, syntaxPrefixRange: NSRange(location: lineOrigin + indentUTF16, length: 2), inlineStartOffset: indentUTF16 + 2)
        }
        let digits = trimmed.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count <= 9 {
            let afterDigits = trimmed.dropFirst(digits.count)
            if let punct = afterDigits.first, punct == "." || punct == ")",
               let sep = afterDigits.dropFirst().first, sep == " " || sep == "\t" {
                let len = digits.count + 2
                return LineClassification(kind: .orderedList, syntaxPrefixRange: NSRange(location: lineOrigin + indentUTF16, length: len), inlineStartOffset: indentUTF16 + len)
            }
        }
        return nil
    }

    private static func blockquotePrefixUTF16Length(in trimmed: String) -> Int {
        let chars = Array(trimmed)
        var idx = 0
        var lastMarkerEnd = 0
        while idx < chars.count {
            if chars[idx] == ">" {
                idx += 1
                if idx < chars.count && chars[idx] == " " {
                    idx += 1
                }
                lastMarkerEnd = idx
            } else if chars[idx] == " " && idx + 1 < chars.count && chars[idx + 1] == ">" {
                idx += 1
            } else {
                break
            }
        }
        return (String(chars[0..<lastMarkerEnd]) as NSString).length
    }

    private static let calloutHeaderRegex = try? NSRegularExpression(
        pattern: #"^\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\](?:\s+|$)"#,
        options: [.caseInsensitive]
    )
    private static let footnoteDefinitionRegex = try? NSRegularExpression(
        pattern: #"^\s{0,3}\[\^[^\]\s]+\]:(?:\s+|$)"#
    )

    private static func parseCalloutKind(from remainder: String) -> (kind: LeafspanCalloutKind, tagUTF16Length: Int)? {
        let ns = remainder as NSString
        guard let regex = Self.calloutHeaderRegex,
              let match = regex.firstMatch(in: remainder, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        let rawKind = ns.substring(with: match.range(at: 1)).lowercased()
        guard let kind = LeafspanCalloutKind(rawValue: rawKind) else { return nil }
        return (kind, match.range.length)
    }

    private static func parseInlineSpans(
        in content: String,
        lineOrigin: Int,
        prefixLength: Int,
        referenceDefinitions: [String: String] = [:]
    ) -> [LeafspanLiveMarkdownInlineSpan] {
        LiveMarkdownInlineParser.parse(
            in: content,
            lineOrigin: lineOrigin,
            prefixLength: prefixLength,
            referenceDefinitions: referenceDefinitions
        )
    }

    private struct CodeFenceInfo {
        let char: Character
        let count: Int
        let language: String
        let infoIsEmpty: Bool
    }

    private static func parseCodeFence(_ line: String) -> CodeFenceInfo? {
        var leadingSpaces = 0
        var idx = line.startIndex
        while idx < line.endIndex, line[idx] == " " {
            leadingSpaces += 1
            idx = line.index(after: idx)
        }
        guard leadingSpaces <= 3 else { return nil }
        let trimmed = line[idx...]
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let fence = trimmed.prefix { $0 == first }
        guard fence.count >= 3 else { return nil }
        let rest = trimmed.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
        // CommonMark §4.5: backtick code-fence info strings cannot contain backticks
        // (e.g. ```inline``` at line start is an inline code span, not an opening fence).
        if first == "`", rest.contains("`") { return nil }
        let langToken = rest.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        return CodeFenceInfo(char: first, count: fence.count, language: langToken, infoIsEmpty: rest.isEmpty)
    }

    private static func lastClosingMathDelimiterStart(in ns: NSString, startingAt start: Int) -> Int? {
        var cursor = start
        var lastFound: Int?
        var inCodeFence = false
        var activeFenceChar: Character = "`"
        var activeFenceCount = 3
        while cursor < ns.length {
            let lr = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let raw = strippingLineEnding(ns.substring(with: lr))
            if let fence = parseCodeFence(raw) {
                if !inCodeFence {
                    inCodeFence = true
                    activeFenceChar = fence.char
                    activeFenceCount = fence.count
                } else if fence.char == activeFenceChar, fence.count >= activeFenceCount, fence.infoIsEmpty {
                    inCodeFence = false
                }
            } else if !inCodeFence, raw.trimmingCharacters(in: .whitespaces) == "$$" {
                lastFound = lr.location
            }
            cursor = NSMaxRange(lr)
        }
        return lastFound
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
        totalLength: Int,
        referenceDefinitions: [String: String]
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

        let headerSpans = parseInlineSpans(
            in: firstLine,
            lineOrigin: firstLineRange.location,
            prefixLength: 0,
            referenceDefinitions: referenceDefinitions
        )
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

            let rowSpans = parseInlineSpans(
                in: rowContent,
                lineOrigin: rowLineRange.location,
                prefixLength: 0,
                referenceDefinitions: referenceDefinitions
            )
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
        if trimmed.hasSuffix("|") {
            // Only treat the trailing pipe as escaped when preceded by an odd number of backslashes.
            var backslashes = 0
            var idx = trimmed.index(before: trimmed.endIndex)
            while idx > trimmed.startIndex {
                let prev = trimmed.index(before: idx)
                if trimmed[prev] == "\\" {
                    backslashes += 1
                    idx = prev
                } else {
                    break
                }
            }
            if backslashes % 2 == 0 {
                trimmed.removeLast()
            }
        }

        var cells: [String] = []
        var current = ""
        var escaping = false
        for ch in trimmed {
            if escaping {
                if ch == "|" {
                    current.append("|")
                } else {
                    current.append("\\")
                    current.append(ch)
                }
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
        if escaping {
            current.append("\\")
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
        guard let first = trimmed.first, first == "-" || first == "*" || first == "_" else { return false }
        var count = 0
        for ch in trimmed {
            if ch == " " || ch == "\t" { continue }
            guard ch == first else { return false }
            count += 1
        }
        return count >= 3
    }

    /// Extracts document-wide Markdown reference link definitions (`[id]: url`)
    /// so segmented editors can resolve links defined in other segments.
    public static func extractReferenceDefinitions(in source: String) -> [String: String] {
        let frontmatterEnd = extractFrontmatter(in: source).map { NSMaxRange($0.range) } ?? 0
        return extractReferenceLinkDefinitions(in: source, frontmatterEnd: frontmatterEnd)
    }

    private static func extractReferenceLinkDefinitions(in source: String, frontmatterEnd: Int) -> [String: String] {
        guard let regex = Self.referenceDefinitionRegex, source.contains("]:") else { return [:] }
        let ns = source as NSString
        let totalLength = ns.length
        var definitions: [String: String] = [:]
        var cursor = frontmatterEnd
        var inCodeFence = false
        var activeFenceChar: Character = "`"
        var activeFenceCount = 3

        while cursor < totalLength {
            let fullLineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let content = strippingLineEnding(ns.substring(with: fullLineRange))
            cursor = NSMaxRange(fullLineRange)

            if let fence = parseCodeFence(content) {
                if !inCodeFence {
                    inCodeFence = true
                    activeFenceChar = fence.char
                    activeFenceCount = fence.count
                } else if fence.char == activeFenceChar, fence.count >= activeFenceCount, fence.infoIsEmpty {
                    inCodeFence = false
                }
                continue
            }
            if inCodeFence { continue }

            let lineNS = content as NSString
            if let match = regex.firstMatch(in: content, range: NSRange(location: 0, length: lineNS.length)) {
                let keyRange = match.range(at: 1)
                let angleURLRange = match.range(at: 2)
                let bareURLRange = match.range(at: 3)
                let urlRange = (angleURLRange.location != NSNotFound && angleURLRange.length > 0) ? angleURLRange : bareURLRange
                if keyRange.length > 0, urlRange.location != NSNotFound, urlRange.length > 0 {
                    let key = lineNS.substring(with: keyRange).trimmingCharacters(in: .whitespaces).lowercased()
                    let url = lineNS.substring(with: urlRange).trimmingCharacters(in: .whitespaces)
                    if !key.isEmpty, !url.isEmpty, definitions[key] == nil {
                        definitions[key] = url
                    }
                }
            }
        }
        return definitions
    }

    private static func splitPathAndFragment(_ rawPath: String) -> (String, String?) {
        guard let hashIdx = rawPath.firstIndex(of: "#") else {
            return (rawPath, nil)
        }
        let base = String(rawPath[..<hashIdx])
        let fragment = String(rawPath[rawPath.index(after: hashIdx)...])
        return (base, fragment.isEmpty ? nil : fragment)
    }

    private static func strippingLineEnding(_ line: String) -> String {
        var scalars = line.unicodeScalars
        if scalars.last == "\n" { scalars.removeLast() }
        if scalars.last == "\r" { scalars.removeLast() }
        return String(scalars)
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
                                let item = (nextTrimmed.hasPrefix("- ") ? String(nextTrimmed.dropFirst(2)) : nextTrimmed)
                                    .trimmingCharacters(in: .whitespaces)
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
}


public struct LeafspanLiveActiveLineBounds: Equatable, Sendable {
    public let startLine: Int
    public let endLine: Int

    public init(startLine: Int, endLine: Int) {
        self.startLine = startLine
        self.endLine = endLine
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

    /// Computes both start and end line indices for a UTF-16 selection range so multi-line
    /// selections and selection collapses always trigger live-preview syntax reveal updates.
    static func activeLineBounds(in text: String, selection: NSRange) -> LeafspanLiveActiveLineBounds {
        let ns = text as NSString
        guard ns.length > 0 else {
            return LeafspanLiveActiveLineBounds(startLine: 0, endLine: 0)
        }
        let clampedStart = max(0, min(selection.location, ns.length))
        let clampedEnd = max(clampedStart, min(selection.location + max(0, selection.length), ns.length))
        var line = 0
        var startLine = 0
        var idx = 0
        while idx < clampedEnd {
            if idx == clampedStart {
                startLine = line
            }
            if ns.character(at: idx) == 10 { // '\n'
                line += 1
            }
            idx += 1
        }
        if clampedStart == clampedEnd {
            startLine = line
        }
        return LeafspanLiveActiveLineBounds(startLine: startLine, endLine: line)
    }

    /// Migrates active inline rich-block editing IDs when editing `editedBlock` changes its
    /// UTF-16 length (and shifts the `range`-encoded `id` of subsequent rich blocks).
    static func remappingEditingBlockIDs(
        _ editingIDs: Set<String>,
        previousBlocks: [LeafspanLiveRichBlock] = [],
        editedBlock: LeafspanLiveRichBlock,
        updatedBlocks: [LeafspanLiveRichBlock],
        replacementUTF16Length: Int? = nil
    ) -> Set<String> {
        guard !editingIDs.isEmpty else { return editingIDs }
        let updatedEdited = updatedBlocks.first { $0.range.location == editedBlock.range.location }
        let delta = (replacementUTF16Length ?? updatedEdited?.range.length ?? 0) - editedBlock.range.length
        let prevByID = Dictionary(uniqueKeysWithValues: previousBlocks.map { ($0.id, $0) })
        let updatedIDs = Set(updatedBlocks.map(\.id))
        var next: Set<String> = []
        for id in editingIDs {
            if id == editedBlock.id {
                if let replacement = updatedEdited { next.insert(replacement.id) }
            } else if let prev = prevByID[id] {
                if prev.range.location < editedBlock.range.location {
                    if updatedIDs.contains(id) { next.insert(id) }
                } else {
                    let loc = max(0, prev.range.location + delta)
                    if let hit = updatedBlocks.first(where: { $0.range.location == loc && $0.range.length == prev.range.length })
                        ?? updatedBlocks.first(where: { $0.range.location == loc }) {
                        next.insert(hit.id)
                    }
                }
            } else {
                next.insert(id)
            }
        }
        return next
    }

    /// Shifts UTF-16 ranges of rich blocks positioned at or after `editEnd` by `delta`
    /// so segmented editors keep block ranges synchronized without a stale intermediate frame.
    static func shiftingRichBlocks(
        _ blocks: [LeafspanLiveRichBlock],
        after editEnd: Int,
        by delta: Int
    ) -> [LeafspanLiveRichBlock] {
        guard delta != 0 else { return blocks }
        return blocks.map { block in
            guard block.range.location >= editEnd else { return block }
            let shiftedRange = NSRange(location: max(0, block.range.location + delta), length: block.range.length)
            let shiftedKind: LeafspanLiveRichBlockKind
            if case .table(let table) = block.kind {
                shiftedKind = .table(
                    LeafspanLiveMarkdownTable(
                        range: shiftedRange,
                        headers: table.headers,
                        alignments: table.alignments,
                        rows: table.rows
                    )
                )
            } else {
                shiftedKind = block.kind
            }
            return LeafspanLiveRichBlock(id: block.id, range: shiftedRange, kind: shiftedKind)
        }
    }
}

