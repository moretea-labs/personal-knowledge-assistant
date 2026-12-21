import Foundation
import MarkdownUI
import SwiftUI

struct SyntaxColorPalette: Equatable {
    let keyword: Color
    let string: Color
    let comment: Color
    let type: Color
    let number: Color
    let function: Color
    let plain: Color
}

/// Fast, zero-dependency lexical syntax highlighter for MarkdownUI code blocks.
/// Supports Swift, Java, Kotlin, Python, JS/TS, Go, Rust, C/C++, Bash, JSON, SQL, YAML, HTML/CSS.
struct LeafspanCodeSyntaxHighlighter: CodeSyntaxHighlighter {
    let palette: SyntaxColorPalette

    private static let universalKeywords: Set<String> = [
        // Swift / Kotlin / Java / C-family / JS / TS / Go / Rust / Python
        "func", "def", "fn", "function", "return", "if", "else", "elif", "switch", "case",
        "default", "for", "while", "repeat", "do", "break", "continue", "guard", "where",
        "in", "is", "as", "try", "catch", "throw", "throws", "finally", "async", "await",
        "let", "var", "const", "val", "mut", "static", "final", "public", "private",
        "internal", "fileprivate", "protected", "open", "override", "class", "struct",
        "enum", "protocol", "interface", "extension", "trait", "impl", "type", "typealias",
        "import", "from", "export", "package", "module", "use", "pub", "mod", "crate",
        "init", "deinit", "self", "Self", "super", "this", "new", "nil", "null", "None",
        "true", "false", "True", "False", "and", "or", "not", "some", "any", "inout",
        "actor", "nonisolated", "isolated", "weak", "unowned", "lazy", "defer", "yield",
        "match", "loop", "go", "chan", "select", "range", "map", "with", "lambda", "pass",
        "raise", "assert", "void", "extends", "implements", "abstract", "synchronized",
        "volatile", "transient", "sizeof", "typedef", "namespace", "template", "typename",
        "constexpr", "auto", "virtual", "explicit", "operator", "delete",
        // SQL
        "SELECT", "FROM", "WHERE", "JOIN", "LEFT", "RIGHT", "INNER", "OUTER", "ON",
        "GROUP", "BY", "ORDER", "HAVING", "LIMIT", "OFFSET", "INSERT", "INTO", "VALUES",
        "UPDATE", "SET", "DELETE", "CREATE", "TABLE", "INDEX", "VIEW", "DROP", "ALTER",
        "ADD", "PRIMARY", "KEY", "FOREIGN", "REFERENCES", "NOT", "NULL", "AND", "OR",
        "AS", "DISTINCT", "UNION", "ALL", "CASE", "WHEN", "THEN", "ELSE", "END",
        "select", "from", "where", "join", "group", "order", "limit", "insert", "update",
        "create", "table", "drop", "alter", "values", "distinct"
    ]

    private static let hashCommentLanguages: Set<String> = [
        "python", "py", "bash", "sh", "zsh", "shell", "yaml", "yml", "toml", "ruby", "rb", "r", "dockerfile", "makefile"
    ]

    private static let dashCommentLanguages: Set<String> = [
        "sql", "lua", "haskell", "hs"
    ]

    private static let blockCommentRegex = try? NSRegularExpression(pattern: #"/\*[\s\S]*?\*/"#)
    private static let stringRegex = try? NSRegularExpression(pattern: #"(?:"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`)"#)
    private static let slashCommentRegex = try? NSRegularExpression(pattern: #"//[^\n]*"#)
    private static let hashCommentRegex = try? NSRegularExpression(pattern: #"#[^\n]*"#)
    private static let dashCommentRegex = try? NSRegularExpression(pattern: #"--[^\n]*"#)
    private static let attributeRegex = try? NSRegularExpression(pattern: #"@[A-Za-z_][A-Za-z0-9_]*"#)
    private static let numberRegex = try? NSRegularExpression(pattern: #"\b(?:0x[0-9A-Fa-f_]+|\d[\d_]*(?:\.[\d_]+)?)\b"#)
    private static let identifierRegex = try? NSRegularExpression(pattern: #"\b[A-Za-z_][A-Za-z0-9_]*\b"#)

    func highlightCode(_ code: String, language: String?) -> Text {
        let lang = (language ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let attributed = Self.highlightAttributed(code, language: lang, palette: palette)
        return Text(attributed)
    }

    private struct TokenSpan {
        let range: NSRange
        let color: Color
        let italic: Bool
    }

    private struct TokenSpanCollector {
        let totalLength: Int
        var spans: [TokenSpan] = []
        var occupied = IndexSet()

        mutating func claim(_ range: NSRange, color: Color, italic: Bool = false) {
            guard range.location >= 0, range.length > 0, range.location + range.length <= totalLength else {
                return
            }
            let idxRange = range.location..<(range.location + range.length)
            guard !occupied.intersects(integersIn: idxRange) else { return }
            occupied.insert(integersIn: idxRange)
            spans.append(TokenSpan(range: range, color: color, italic: italic))
        }

        mutating func claimMatches(
            regex: NSRegularExpression?,
            in code: String,
            color: Color,
            italic: Bool = false
        ) {
            guard let regex else { return }
            for match in regex.matches(in: code, range: NSRange(location: 0, length: totalLength)) {
                claim(match.range, color: color, italic: italic)
            }
        }
    }

    private final class HighlightCacheBox: NSObject {
        let attributed: AttributedString
        init(_ attributed: AttributedString) { self.attributed = attributed }
    }

    private static let highlightCache: NSCache<NSString, HighlightCacheBox> = {
        let cache = NSCache<NSString, HighlightCacheBox>()
        cache.countLimit = 192
        cache.totalCostLimit = 6 * 1024 * 1024
        return cache
    }()

    private static func stableCacheKey(_ code: String, language: String, palette: SyntaxColorPalette) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in code.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return "\(language)|\(code.utf8.count)|\(String(hash, radix: 16))|\(palette.keyword.description)|\(palette.plain.description)"
    }

    static func highlightAttributed(
        _ code: String,
        language: String,
        palette: SyntaxColorPalette
    ) -> AttributedString {
        guard !code.isEmpty else {
            var empty = AttributedString(code)
            empty.foregroundColor = palette.plain
            return empty
        }
        guard code.count <= 16_000 else {
            var plain = AttributedString(code)
            plain.foregroundColor = palette.plain
            return plain
        }
        let cacheKey = stableCacheKey(code, language: language, palette: palette) as NSString
        if let cached = highlightCache.object(forKey: cacheKey) {
            return cached.attributed
        }

        let hints = scanSyntaxHints(in: code)
        let ns = code as NSString
        var collector = TokenSpanCollector(totalLength: ns.length)

        if hints.hasBlockComment {
            collector.claimMatches(regex: blockCommentRegex, in: code, color: palette.comment, italic: true)
        }
        if hints.hasQuote {
            claimStrings(in: code, ns: ns, isJSON: language == "json" || language == "jsonc", palette: palette, collector: &collector)
        }
        if hints.hasSlash || hints.hasHash || hints.hasDash {
            claimLineComments(in: code, language: language, hasSlash: hints.hasSlash, hasHash: hints.hasHash, hasDash: hints.hasDash, palette: palette, collector: &collector)
        }
        if hints.hasAt {
            collector.claimMatches(regex: attributeRegex, in: code, color: palette.keyword)
        }
        if hints.hasDigit {
            collector.claimMatches(regex: numberRegex, in: code, color: palette.number)
        }
        if hints.hasAlphaOrUnderscore {
            claimIdentifiers(in: code, ns: ns, palette: palette, collector: &collector)
        }

        let result = applySpans(collector.spans, ns: ns, to: code, plainColor: palette.plain)
        highlightCache.setObject(HighlightCacheBox(result), forKey: cacheKey, cost: max(1, code.utf8.count * 4))
        return result
    }

    private struct SyntaxHints {
        var hasBlockComment = false
        var hasQuote = false
        var hasSlash = false
        var hasHash = false
        var hasDash = false
        var hasAt = false
        var hasDigit = false
        var hasAlphaOrUnderscore = false
    }

    private static func scanSyntaxHints(in code: String) -> SyntaxHints {
        var hints = SyntaxHints()
        var prevByte: UInt8 = 0
        for byte in code.utf8 {
            if byte == 42 && prevByte == 47 { hints.hasBlockComment = true }
            else if byte == 34 || byte == 39 || byte == 96 { hints.hasQuote = true }
            else if byte == 47 && prevByte == 47 { hints.hasSlash = true }
            else if byte == 35 { hints.hasHash = true }
            else if byte == 45 && prevByte == 45 { hints.hasDash = true }
            else if byte == 64 { hints.hasAt = true }
            else if byte >= 48 && byte <= 57 { hints.hasDigit = true }
            else if (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 95 { hints.hasAlphaOrUnderscore = true }
            prevByte = byte
        }
        return hints
    }

    private static func claimStrings(
        in code: String,
        ns: NSString,
        isJSON: Bool,
        palette: SyntaxColorPalette,
        collector: inout TokenSpanCollector
    ) {
        guard let regex = stringRegex else { return }
        for match in regex.matches(in: code, range: NSRange(location: 0, length: collector.totalLength)) {
            if isJSON && isJSONKey(after: match.range, in: ns, totalLength: collector.totalLength) {
                collector.claim(match.range, color: palette.type)
                continue
            }
            collector.claim(match.range, color: palette.string)
        }
    }

    private static func isJSONKey(after range: NSRange, in ns: NSString, totalLength: Int) -> Bool {
        var cursor = range.location + range.length
        while cursor < totalLength {
            let ch = ns.character(at: cursor)
            if ch == 32 || ch == 9 { cursor += 1; continue }
            break
        }
        return cursor < totalLength && ns.character(at: cursor) == 58 // ':'
    }

    private static func claimLineComments(
        in code: String,
        language: String,
        hasSlash: Bool,
        hasHash: Bool,
        hasDash: Bool,
        palette: SyntaxColorPalette,
        collector: inout TokenSpanCollector
    ) {
        if hasSlash {
            collector.claimMatches(regex: slashCommentRegex, in: code, color: palette.comment, italic: true)
        }
        if hasHash && hashCommentLanguages.contains(language) {
            collector.claimMatches(regex: hashCommentRegex, in: code, color: palette.comment, italic: true)
        }
        if hasDash && dashCommentLanguages.contains(language) {
            collector.claimMatches(regex: dashCommentRegex, in: code, color: palette.comment, italic: true)
        }
    }

    private static func claimIdentifiers(
        in code: String,
        ns: NSString,
        palette: SyntaxColorPalette,
        collector: inout TokenSpanCollector
    ) {
        guard let regex = identifierRegex else { return }
        for match in regex.matches(in: code, range: NSRange(location: 0, length: collector.totalLength)) {
            let idxRange = match.range.location..<(match.range.location + match.range.length)
            if collector.occupied.intersects(integersIn: idxRange) { continue }
            let word = ns.substring(with: match.range)
            if universalKeywords.contains(word) {
                collector.claim(match.range, color: palette.keyword)
                continue
            }
            let afterLoc = match.range.location + match.range.length
            if afterLoc < collector.totalLength && ns.character(at: afterLoc) == 40 { // '('
                collector.claim(match.range, color: palette.function)
            } else if let first = word.first, first.isUppercase, word.count > 1,
                      word.contains(where: { $0.isLowercase }) {
                collector.claim(match.range, color: palette.type)
            }
        }
    }

    private static func applySpans(
        _ spans: [TokenSpan],
        ns: NSString,
        to code: String,
        plainColor: Color
    ) -> AttributedString {
        guard !spans.isEmpty else {
            var result = AttributedString(code)
            result.foregroundColor = plainColor
            return result
        }
        let sorted = spans.sorted { $0.range.location < $1.range.location }
        var result = AttributedString()
        var cursor = 0
        for span in sorted {
            if span.range.location > cursor {
                var plainChunk = AttributedString(ns.substring(with: NSRange(location: cursor, length: span.range.location - cursor)))
                plainChunk.foregroundColor = plainColor
                result.append(plainChunk)
            }
            var tokenChunk = AttributedString(ns.substring(with: span.range))
            tokenChunk.foregroundColor = span.color
            result.append(tokenChunk)
            cursor = NSMaxRange(span.range)
        }
        if cursor < ns.length {
            var tail = AttributedString(ns.substring(with: NSRange(location: cursor, length: ns.length - cursor)))
            tail.foregroundColor = plainColor
            result.append(tail)
        }
        return result
    }
}
