import LeafspanShared
import UIKit

enum IPadLiveMarkdownCodeSyntaxStyler {
    private static let codeKeywords: Set<String> = [
        "func", "let", "var", "struct", "class", "enum", "protocol", "extension",
        "import", "return", "if", "else", "guard", "switch", "case", "default",
        "for", "while", "in", "break", "continue", "async", "await", "throws",
        "throw", "try", "catch", "finally", "private", "public", "protected",
        "static", "final", "abstract", "override", "synchronized", "extends",
        "implements", "void", "boolean", "int", "long", "double", "float",
        "this", "super", "record", "sealed", "self", "nil", "true", "false",
        "init", "def", "from", "as", "with", "None", "True", "False",
        "const", "function", "export", "interface", "type", "new", "null",
        "fn", "pub", "mut", "match", "impl", "package", "go", "defer", "select",
        "SELECT", "FROM", "WHERE", "INSERT", "UPDATE", "DELETE", "CREATE", "TABLE",
        "flowchart", "graph", "subgraph", "end", "sequenceDiagram", "classDiagram",
        "stateDiagram", "erDiagram", "gantt", "participant", "actor"
    ]
    private static let hashCommentLanguages: Set<String> = [
        "py", "python", "sh", "bash", "zsh", "yaml", "yml", "toml", "ruby"
    ]
    private static let numberRegex = try? NSRegularExpression(pattern: "\\b\\d+(?:\\.\\d+)?\\b")
    private static let wordRegex = try? NSRegularExpression(pattern: "\\b[A-Za-z_][A-Za-z0-9_]*\\b")
    private static let stringRegex = try? NSRegularExpression(pattern: "\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'")
    private static let slashCommentRegex = try? NSRegularExpression(pattern: "//[^\\n]*")
    private static let hashCommentRegex = try? NSRegularExpression(pattern: "#[^\\n]*")
    private static let mermaidCommentRegex = try? NSRegularExpression(pattern: "%%[^\\n]*")

    private static let liveCodeStringColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.54, green: 0.82, blue: 0.56, alpha: 1)
            : UIColor(red: 0.16, green: 0.50, blue: 0.25, alpha: 1)
    }
    private static let liveCodeNumberColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.88, green: 0.68, blue: 0.42, alpha: 1)
            : UIColor(red: 0.68, green: 0.38, blue: 0.10, alpha: 1)
    }

    static func parseFenceLanguage(from rawLine: String) -> String {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.drop(while: { $0 == "`" || $0 == "~" })
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .first
            .map { String($0).lowercased() } ?? ""
    }

    static func fenceLanguageRange(in rawLine: String, lineLocation: Int) -> NSRange? {
        let ns = rawLine as NSString
        var idx = 0
        while idx < ns.length {
            let ch = ns.character(at: idx)
            if ch == 32 || ch == 9 || ch == 96 || ch == 126 { // space, tab, `, ~
                idx += 1
            } else {
                break
            }
        }
        var end = ns.length
        while end > idx {
            let ch = ns.character(at: end - 1)
            if ch == 32 || ch == 9 || ch == 10 || ch == 13 {
                end -= 1
            } else {
                break
            }
        }
        guard end > idx else { return nil }
        return NSRange(location: lineLocation + idx, length: end - idx)
    }

    private struct LineTokenHints {
        var hasDigit = false
        var hasAlphaOrUnderscore = false
        var hasQuote = false
        var hasCommentChar = false
        var isEmpty: Bool { !(hasDigit || hasAlphaOrUnderscore || hasQuote || hasCommentChar) }
    }

    private static func scanLineHints(in line: String) -> LineTokenHints {
        var hints = LineTokenHints()
        for byte in line.utf8 {
            if byte >= 48 && byte <= 57 { hints.hasDigit = true }
            else if (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 95 { hints.hasAlphaOrUnderscore = true }
            else if byte == 34 || byte == 39 { hints.hasQuote = true }
            else if byte == 47 || byte == 35 || byte == 37 { hints.hasCommentChar = true }
        }
        return hints
    }

    private static func commentRegex(for language: String) -> NSRegularExpression? {
        if language == "mermaid" { return mermaidCommentRegex }
        return hashCommentLanguages.contains(language) ? hashCommentRegex : slashCommentRegex
    }

    static func applyCodeSyntaxHighlighting(
        in storage: NSTextStorage,
        nsText: NSString,
        lineRange: NSRange,
        language: String,
        theme: IPadLiveMarkdownTheme
    ) {
        guard lineRange.length > 0, lineRange.length <= 2_000 else { return }
        let lineString = nsText.substring(with: lineRange)
        let hints = scanLineHints(in: lineString)
        guard !hints.isEmpty else { return }
        let localFull = NSRange(location: 0, length: (lineString as NSString).length)
        if hints.hasDigit { applyRegex(numberRegex, color: liveCodeNumberColor, in: lineString, localFull: localFull, offset: lineRange.location, storage: storage) }
        if hints.hasAlphaOrUnderscore { applyKeywords(in: lineString, localFull: localFull, offset: lineRange.location, color: theme.accentColor, storage: storage) }
        let stringRanges = hints.hasQuote ? applyStrings(in: lineString, localFull: localFull, offset: lineRange.location, storage: storage) : []
        if hints.hasCommentChar { applyComments(regex: commentRegex(for: language), in: lineString, localFull: localFull, offset: lineRange.location, excluding: stringRanges, color: theme.mutedInkColor, storage: storage) }
    }

    private static func applyRegex(_ regex: NSRegularExpression?, color: UIColor, in line: String, localFull: NSRange, offset: Int, storage: NSTextStorage) {
        guard let regex else { return }
        for match in regex.matches(in: line, range: localFull) {
            storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: offset + match.range.location, length: match.range.length))
        }
    }

    private static func applyKeywords(in line: String, localFull: NSRange, offset: Int, color: UIColor, storage: NSTextStorage) {
        guard let wordRegex else { return }
        let localNS = line as NSString
        for match in wordRegex.matches(in: line, range: localFull) where codeKeywords.contains(localNS.substring(with: match.range)) {
            storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: offset + match.range.location, length: match.range.length))
        }
    }

    private static func applyStrings(in line: String, localFull: NSRange, offset: Int, storage: NSTextStorage) -> [NSRange] {
        guard let stringRegex else { return [] }
        var ranges: [NSRange] = []
        for match in stringRegex.matches(in: line, range: localFull) {
            ranges.append(match.range)
            storage.addAttribute(.foregroundColor, value: liveCodeStringColor, range: NSRange(location: offset + match.range.location, length: match.range.length))
        }
        return ranges
    }

    private static func applyComments(regex: NSRegularExpression?, in line: String, localFull: NSRange, offset: Int, excluding stringRanges: [NSRange], color: UIColor, storage: NSTextStorage) {
        guard let regex else { return }
        for match in regex.matches(in: line, range: localFull) {
            guard !stringRanges.contains(where: { match.range.location >= $0.location && match.range.location < NSMaxRange($0) }) else { continue }
            storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: offset + match.range.location, length: match.range.length))
        }
    }
}


enum IPadLiveMarkdownIncrementalDiff {
    struct LineChange {
        let line: LeafspanLiveMarkdownLine
        let isActive: Bool
        let codeLanguageBeforeLine: String?
    }

    static func changedLines(
        oldDocument: LeafspanLiveMarkdownDocument,
        oldSelection: NSRange,
        oldIsFocused: Bool,
        newDocument: LeafspanLiveMarkdownDocument,
        newSelection: NSRange,
        newIsFocused: Bool
    ) -> [LineChange]? {
        guard canDiff(oldDocument: oldDocument, oldSelection: oldSelection, oldIsFocused: oldIsFocused, newDocument: newDocument, newSelection: newSelection, newIsFocused: newIsFocused) else {
            return nil
        }
        let oldNS = oldDocument.source as NSString
        let newNS = newDocument.source as NSString
        let diffSpan = utf16DiffSpan(oldNS: oldNS, newNS: newNS, sameSource: oldDocument.source == newDocument.source)
        var oldFence: NSRange?
        var newFence: NSRange?
        var changes: [LineChange] = []

        for idx in 0..<newDocument.lines.count {
            let oldLine = oldDocument.lines[idx]
            let newLine = newDocument.lines[idx]
            if oldLine.kind == .frontmatter || newLine.kind == .frontmatter {
                if oldLine.kind != newLine.kind { return nil }
                continue
            }
            guard let oldState = advanceFence(line: oldLine, fence: &oldFence, ns: oldNS),
                  let newState = advanceFence(line: newLine, fence: &newFence, ns: newNS),
                  NSMaxRange(newLine.fullLineRange) <= newNS.length else {
                return nil
            }
            let wasActive = oldIsFocused && oldLine.isActive(selection: oldSelection)
            let isActive = newIsFocused && newLine.isActive(selection: newSelection)
            if lineNeedsRestyle(oldLine: oldLine, newLine: newLine, oldLang: oldState.effectiveLang, newLang: newState.effectiveLang, wasActive: wasActive, isActive: isActive, diffSpan: diffSpan) {
                changes.append(LineChange(line: newLine, isActive: isActive, codeLanguageBeforeLine: newState.langBefore))
            }
        }
        return changes
    }

    private static func canDiff(
        oldDocument: LeafspanLiveMarkdownDocument,
        oldSelection: NSRange,
        oldIsFocused: Bool,
        newDocument: LeafspanLiveMarkdownDocument,
        newSelection: NSRange,
        newIsFocused: Bool
    ) -> Bool {
        guard oldDocument.frontmatter == newDocument.frontmatter,
              oldDocument.lines.count == newDocument.lines.count,
              !newDocument.lines.isEmpty else {
            return false
        }
        if let fm = newDocument.frontmatter {
            let wasFmActive = oldIsFocused && LeafspanLiveMarkdownEngine.selectionIntersects(oldSelection, range: fm.range)
            let isFmActive = newIsFocused && LeafspanLiveMarkdownEngine.selectionIntersects(newSelection, range: fm.range)
            return wasFmActive == isFmActive
        }
        return true
    }

    private static func utf16DiffSpan(oldNS: NSString, newNS: NSString, sameSource: Bool) -> (same: Bool, start: Int, oldEnd: Int) {
        if sameSource { return (true, oldNS.length, 0) }
        let oldLen = oldNS.length
        let newLen = newNS.length
        let minLen = min(oldLen, newLen)
        var prefix = 0
        while prefix < minLen && oldNS.character(at: prefix) == newNS.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < (minLen - prefix) && oldNS.character(at: oldLen - 1 - suffix) == newNS.character(at: newLen - 1 - suffix) { suffix += 1 }
        return (false, prefix, oldLen - suffix)
    }

    private static func advanceFence(line: LeafspanLiveMarkdownLine, fence: inout NSRange?, ns: NSString) -> (langBefore: String?, effectiveLang: String?)? {
        let beforeRange = fence
        if case .codeFence(let isOpening) = line.kind {
            if isOpening {
                guard line.lineRange.location >= 0, NSMaxRange(line.lineRange) <= ns.length else { return nil }
                fence = line.lineRange
            } else {
                fence = nil
            }
        }
        let langBefore = beforeRange.map { IPadLiveMarkdownCodeSyntaxStyler.parseFenceLanguage(from: ns.substring(with: $0)) }
        if case .codeFence(let isOpening) = line.kind {
            return (langBefore, isOpening ? nil : (langBefore ?? ""))
        }
        return (langBefore, langBefore)
    }

    private static func lineNeedsRestyle(
        oldLine: LeafspanLiveMarkdownLine,
        newLine: LeafspanLiveMarkdownLine,
        oldLang: String?,
        newLang: String?,
        wasActive: Bool,
        isActive: Bool,
        diffSpan: (same: Bool, start: Int, oldEnd: Int)
    ) -> Bool {
        if wasActive != isActive || oldLang != newLang || oldLine.kind != newLine.kind { return true }
        if !diffSpan.same && !(NSMaxRange(oldLine.fullLineRange) <= diffSpan.start || oldLine.fullLineRange.location >= diffSpan.oldEnd) {
            return true
        }
        return oldLine.fullLineRange.length != newLine.fullLineRange.length
            || oldLine.lineRange.length != newLine.lineRange.length
            || !relativeSyntaxAndSpansEqual(oldLine: oldLine, newLine: newLine)
    }

    private static func relativeSyntaxAndSpansEqual(oldLine: LeafspanLiveMarkdownLine, newLine: LeafspanLiveMarkdownLine) -> Bool {
        let oldBase = oldLine.lineRange.location
        let newBase = newLine.lineRange.location
        let oldPrefix = oldLine.syntaxPrefixRange.map { NSRange(location: $0.location - oldBase, length: $0.length) }
        let newPrefix = newLine.syntaxPrefixRange.map { NSRange(location: $0.location - newBase, length: $0.length) }
        if oldPrefix != newPrefix || oldLine.inlineSpans.count != newLine.inlineSpans.count { return false }
        let delta = newBase - oldBase
        if delta == 0 { return oldLine.inlineSpans == newLine.inlineSpans }
        for (oldSpan, newSpan) in zip(oldLine.inlineSpans, newLine.inlineSpans) {
            if shifted(oldSpan, by: delta) != newSpan { return false }
        }
        return true
    }

    private static func shift(_ r: NSRange, by delta: Int) -> NSRange {
        NSRange(location: r.location + delta, length: r.length)
    }

    private static func shifted(_ span: LeafspanLiveMarkdownInlineSpan, by delta: Int) -> LeafspanLiveMarkdownInlineSpan {
        switch span {
        case .bold(let c, let l, let t): return .bold(contentRange: shift(c, by: delta), leadingSyntax: shift(l, by: delta), trailingSyntax: shift(t, by: delta))
        case .italic(let c, let l, let t): return .italic(contentRange: shift(c, by: delta), leadingSyntax: shift(l, by: delta), trailingSyntax: shift(t, by: delta))
        case .boldItalic(let c, let l, let t): return .boldItalic(contentRange: shift(c, by: delta), leadingSyntax: shift(l, by: delta), trailingSyntax: shift(t, by: delta))
        case .strikethrough(let c, let l, let t): return .strikethrough(contentRange: shift(c, by: delta), leadingSyntax: shift(l, by: delta), trailingSyntax: shift(t, by: delta))
        case .highlight(let c, let l, let t): return .highlight(contentRange: shift(c, by: delta), leadingSyntax: shift(l, by: delta), trailingSyntax: shift(t, by: delta))
        case .inlineCode(let c, let l, let t): return .inlineCode(contentRange: shift(c, by: delta), leadingSyntax: shift(l, by: delta), trailingSyntax: shift(t, by: delta))
        case .inlineMath(let c, let l, let t): return .inlineMath(contentRange: shift(c, by: delta), leadingSyntax: shift(l, by: delta), trailingSyntax: shift(t, by: delta))
        case .image(let a, let path, let l, let t): return .image(altRange: shift(a, by: delta), path: path, leadingSyntax: shift(l, by: delta), trailingSyntax: shift(t, by: delta))
        case .link(let a, let url, let l, let t): return .link(labelRange: shift(a, by: delta), urlString: url, leadingSyntax: shift(l, by: delta), trailingSyntax: shift(t, by: delta))
        case .wikiLink(let a, let target, let l, let t): return .wikiLink(labelRange: shift(a, by: delta), target: target, leadingSyntax: shift(l, by: delta), trailingSyntax: shift(t, by: delta))
        case .footnoteReference(let a, let l, let t): return .footnoteReference(labelRange: shift(a, by: delta), leadingSyntax: shift(l, by: delta), trailingSyntax: shift(t, by: delta))
        }
    }
}
