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
