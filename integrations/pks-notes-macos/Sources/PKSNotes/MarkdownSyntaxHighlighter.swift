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
            pattern: String,
            in code: String,
            color: Color,
            italic: Bool = false
        ) {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
            for match in regex.matches(in: code, range: NSRange(location: 0, length: totalLength)) {
                claim(match.range, color: color, italic: italic)
            }
        }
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

        let ns = code as NSString
        var collector = TokenSpanCollector(totalLength: ns.length)

        // 1. Block comments /* ... */
        collector.claimMatches(pattern: #"/\*[\s\S]*?\*/"#, in: code, color: palette.comment, italic: true)
        // 2. Strings ("...", '...', `...`)
        claimStrings(in: code, ns: ns, isJSON: language == "json" || language == "jsonc", palette: palette, collector: &collector)
        // 3. Single-line comments (//, #, --)
        claimLineComments(in: code, language: language, palette: palette, collector: &collector)
        // 4. Attributes / Decorators (@MainActor, @State, @Override)
        collector.claimMatches(pattern: #"@[A-Za-z_][A-Za-z0-9_]*"#, in: code, color: palette.keyword)
        // 5. Numbers (hex, float, int)
        collector.claimMatches(pattern: #"\b(?:0x[0-9A-Fa-f_]+|\d[\d_]*(?:\.[\d_]+)?)\b"#, in: code, color: palette.number)
        // 6. Identifiers -> keywords, function calls, UpperCamelCase types
        claimIdentifiers(in: code, ns: ns, palette: palette, collector: &collector)

        return applySpans(collector.spans, to: code, plainColor: palette.plain)
    }

    private static func claimStrings(
        in code: String,
        ns: NSString,
        isJSON: Bool,
        palette: SyntaxColorPalette,
        collector: inout TokenSpanCollector
    ) {
        let pattern = #"(?:"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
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
        palette: SyntaxColorPalette,
        collector: inout TokenSpanCollector
    ) {
        var patterns = [#"//[^\n]*"#]
        if hashCommentLanguages.contains(language) { patterns.append(#"#[^\n]*"#) }
        if dashCommentLanguages.contains(language) { patterns.append(#"--[^\n]*"#) }
        for pattern in patterns {
            collector.claimMatches(pattern: pattern, in: code, color: palette.comment, italic: true)
        }
    }

    private static func claimIdentifiers(
        in code: String,
        ns: NSString,
        palette: SyntaxColorPalette,
        collector: inout TokenSpanCollector
    ) {
        guard let regex = try? NSRegularExpression(pattern: #"\b[A-Za-z_][A-Za-z0-9_]*\b"#) else { return }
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
        to code: String,
        plainColor: Color
    ) -> AttributedString {
        var result = AttributedString(code)
        result.foregroundColor = plainColor
        for span in spans {
            guard let swiftRange = Range(span.range, in: code),
                  let attrLower = AttributedString.Index(swiftRange.lowerBound, within: result),
                  let attrUpper = AttributedString.Index(swiftRange.upperBound, within: result)
            else { continue }
            result[attrLower..<attrUpper].foregroundColor = span.color
        }
        return result
    }
}
