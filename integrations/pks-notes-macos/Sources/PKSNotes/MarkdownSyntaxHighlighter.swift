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

    static func highlightAttributed(
        _ code: String,
        language: String,
        palette: SyntaxColorPalette
    ) -> AttributedString {
        var result = AttributedString(code)
        result.foregroundColor = palette.plain
        guard !code.isEmpty else { return result }

        let ns = code as NSString
        let totalLen = ns.length
        let useHashComment = hashCommentLanguages.contains(language)
        let useDashComment = dashCommentLanguages.contains(language)
        let isJSON = (language == "json" || language == "jsonc")

        // Collect non-overlapping token spans (UTF-16 ranges -> AttributedString ranges)
        struct TokenSpan {
            let range: NSRange
            let color: Color
            let italic: Bool
        }

        var spans: [TokenSpan] = []
        var occupied = IndexSet()

        func claim(_ range: NSRange, color: Color, italic: Bool = false) {
            guard range.location >= 0, range.length > 0, range.location + range.length <= totalLen else { return }
            let idxRange = range.location..<(range.location + range.length)
            guard !occupied.intersects(integersIn: idxRange) else { return }
            occupied.insert(integersIn: idxRange)
            spans.append(TokenSpan(range: range, color: color, italic: italic))
        }

        // 1. Block comments /* ... */
        if let regex = try? NSRegularExpression(pattern: #"/\*[\s\S]*?\*/"#) {
            for m in regex.matches(in: code, range: NSRange(location: 0, length: totalLen)) {
                claim(m.range, color: palette.comment, italic: true)
            }
        }

        // 2. Strings ("...", '...', `...`)
        if let regex = try? NSRegularExpression(pattern: #"(?:"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`)"#) {
            for m in regex.matches(in: code, range: NSRange(location: 0, length: totalLen)) {
                if isJSON {
                    // Distinguish JSON object keys ("key":) from string values
                    let afterLoc = m.range.location + m.range.length
                    var cursor = afterLoc
                    while cursor < totalLen {
                        let ch = ns.character(at: cursor)
                        if ch == 32 || ch == 9 { cursor += 1; continue }
                        break
                    }
                    if cursor < totalLen && ns.character(at: cursor) == 58 { // ':'
                        claim(m.range, color: palette.type)
                        continue
                    }
                }
                claim(m.range, color: palette.string)
            }
        }

        // 3. Single-line comments (//, #, --)
        var lineCommentPatterns: [String] = [#"//[^\n]*"#]
        if useHashComment { lineCommentPatterns.append(#"#[^\n]*"#) }
        if useDashComment { lineCommentPatterns.append(#"--[^\n]*"#) }
        for pat in lineCommentPatterns {
            if let regex = try? NSRegularExpression(pattern: pat) {
                for m in regex.matches(in: code, range: NSRange(location: 0, length: totalLen)) {
                    claim(m.range, color: palette.comment, italic: true)
                }
            }
        }

        // 4. Attributes / Decorators (@MainActor, @State, @Override)
        if let regex = try? NSRegularExpression(pattern: #"@[A-Za-z_][A-Za-z0-9_]*"#) {
            for m in regex.matches(in: code, range: NSRange(location: 0, length: totalLen)) {
                claim(m.range, color: palette.keyword)
            }
        }

        // 5. Numbers (hex, float, int)
        if let regex = try? NSRegularExpression(pattern: #"\b(?:0x[0-9A-Fa-f_]+|\d[\d_]*(?:\.[\d_]+)?)\b"#) {
            for m in regex.matches(in: code, range: NSRange(location: 0, length: totalLen)) {
                claim(m.range, color: palette.number)
            }
        }

        // 6. Identifiers -> keywords, function calls, UpperCamelCase types
        if let regex = try? NSRegularExpression(pattern: #"\b[A-Za-z_][A-Za-z0-9_]*\b"#) {
            for m in regex.matches(in: code, range: NSRange(location: 0, length: totalLen)) {
                let idxRange = m.range.location..<(m.range.location + m.range.length)
                if occupied.intersects(integersIn: idxRange) { continue }
                let word = ns.substring(with: m.range)
                if universalKeywords.contains(word) {
                    claim(m.range, color: palette.keyword)
                } else {
                    let afterLoc = m.range.location + m.range.length
                    if afterLoc < totalLen && ns.character(at: afterLoc) == 40 { // '('
                        claim(m.range, color: palette.function)
                    } else if let first = word.first, first.isUppercase, word.count > 1,
                              word.contains(where: { $0.isLowercase }) {
                        claim(m.range, color: palette.type)
                    }
                }
            }
        }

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
