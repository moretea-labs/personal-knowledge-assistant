import Foundation

/// Preprocesses Markdown for Read-mode rendering across macOS and iPadOS:
/// 1. Converts block-level `$$...$$` display math into fenced ```leafspan-math``` blocks
///    for offline KaTeX rendering (skipping code fences).
/// 2. Converts inline `$...$` LaTeX math into crisp Unicode typographic math (skipping
///    code fences, inline code spans, escaped `\$`, and currency like `$100`).
public enum LeafspanMarkdownMathPreprocessor {
    private static let currencyRegex = try? NSRegularExpression(pattern: #"^\d[\d,.]*(?:\s*(?:to|-|–|~)\s*\d[\d,.]*)?$"#)
    private static let fracRegex = try? NSRegularExpression(pattern: #"\\frac\{([^{}]+)\}\{([^{}]+)\}"#)
    private static let sqrtRegex = try? NSRegularExpression(pattern: #"\\sqrt\{([^{}]+)\}"#)

    public static func transformForPreview(_ markdown: String) -> String {
        guard markdown.contains("$") else { return markdown }

        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var output: [String] = []
        output.reserveCapacity(lines.count)
        var inCodeFence = false
        var fenceChar: Character = "`"
        var fenceLen = 0
        var lastMathFenceLine: Int? = nil
        var didScanMathFence = false
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Track fenced code blocks (``` or ~~~)
            if let first = trimmed.first, (first == "`" || first == "~") {
                let count = trimmed.prefix(while: { $0 == first }).count
                if count >= 3 {
                    if !inCodeFence {
                        inCodeFence = true
                        fenceChar = first
                        fenceLen = count
                        output.append(line)
                        i += 1
                        continue
                    } else if first == fenceChar && count >= fenceLen && trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty {
                        inCodeFence = false
                        output.append(line)
                        i += 1
                        continue
                    }
                }
            }

            if inCodeFence {
                output.append(line)
                i += 1
                continue
            }

            // Single-line display math: $$ ... $$
            if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count > 4 {
                let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty {
                    output.append("```leafspan-math")
                    output.append(inner)
                    output.append("```")
                    i += 1
                    continue
                }
            }

            // Multi-line display math:
            // $$
            // ...
            // $$
            if trimmed == "$$" {
                if !didScanMathFence {
                    didScanMathFence = true
                    for k in stride(from: lines.count - 1, through: i + 1, by: -1) {
                        if lines[k].trimmingCharacters(in: .whitespaces) == "$$" {
                            lastMathFenceLine = k
                            break
                        }
                    }
                }
                if let last = lastMathFenceLine, i < last {
                    var j = i + 1
                    var mathLines: [String] = []
                    var foundClose = false
                    while j <= last {
                        if lines[j].trimmingCharacters(in: .whitespaces) == "$$" {
                            foundClose = true
                            break
                        }
                        mathLines.append(lines[j])
                        j += 1
                    }
                    if foundClose {
                        output.append("```leafspan-math")
                        output.append(contentsOf: mathLines)
                        output.append("```")
                        i = j + 1
                        continue
                    }
                }
            }

            // Inline `$...$` conversion on regular prose lines
            output.append(transformInlineMath(in: line))
            i += 1
        }

        return output.joined(separator: "\n")
    }

    public static func transformInlineMath(in line: String) -> String {
        guard line.contains("$") else { return line }
        let chars = Array(line)
        let n = chars.count
        var result = ""
        result.reserveCapacity(n)
        var i = 0
        var inInlineCode = false

        while i < n {
            let ch = chars[i]
            if ch == "`" {
                inInlineCode.toggle()
                result.append(ch)
                i += 1
                continue
            }
            if inInlineCode {
                result.append(ch)
                i += 1
                continue
            }
            if ch == "\\" && i + 1 < n && chars[i + 1] == "$" {
                result.append("\\$")
                i += 2
                continue
            }
            if ch == "$" {
                // Skip `$$` (already handled or literal)
                if i + 1 < n && chars[i + 1] == "$" {
                    result.append("$$")
                    i += 2
                    continue
                }
                // Opening `$` cannot be followed by whitespace
                if i + 1 < n && !chars[i + 1].isWhitespace {
                    // Find matching closing `$` on the same line
                    var j = i + 1
                    var foundClose: Int? = nil
                    while j < n {
                        if chars[j] == "\\" && j + 1 < n {
                            j += 2
                            continue
                        }
                        if chars[j] == "`" { break }
                        if chars[j] == "$" {
                            if j > i + 1 && !chars[j - 1].isWhitespace {
                                foundClose = j
                            }
                            break
                        }
                        j += 1
                    }
                    if let close = foundClose {
                        let expr = String(chars[(i + 1)..<close])
                        if looksLikeMath(expr) {
                            let rendered = renderInlineUnicodeMath(expr)
                            result.append("*\(rendered)*")
                            i = close + 1
                            continue
                        }
                    }
                }
            }
            result.append(ch)
            i += 1
        }
        return result
    }

    private static func looksLikeMath(_ expr: String) -> Bool {
        let trimmed = expr.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        // Reject pure currency amounts like "100", "5.99", "1,200"
        if let currencyRegex {
            let range = NSRange(location: 0, length: (trimmed as NSString).length)
            if currencyRegex.firstMatch(in: trimmed, range: range) != nil {
                return false
            }
        }
        let hasMathCue = trimmed.contains("\\")
            || trimmed.contains("^")
            || trimmed.contains("_")
            || trimmed.contains("=")
            || trimmed.contains("+")
            || trimmed.contains("-")
            || trimmed.contains("*")
            || trimmed.contains("/")
            || trimmed.contains("<")
            || trimmed.contains(">")
            || trimmed.count <= 8
        return hasMathCue
    }

    private static let latexCommands: [(String, String)] = [
        ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"),
        ("\\epsilon", "ε"), ("\\varepsilon", "ε"), ("\\zeta", "ζ"), ("\\eta", "η"),
        ("\\theta", "θ"), ("\\lambda", "λ"), ("\\mu", "μ"), ("\\nu", "ν"),
        ("\\xi", "ξ"), ("\\pi", "π"), ("\\rho", "ρ"), ("\\sigma", "σ"),
        ("\\tau", "τ"), ("\\phi", "φ"), ("\\varphi", "φ"), ("\\chi", "χ"),
        ("\\psi", "ψ"), ("\\omega", "ω"),
        ("\\Gamma", "Γ"), ("\\Delta", "Δ"), ("\\Theta", "Θ"), ("\\Lambda", "Λ"),
        ("\\Pi", "Π"), ("\\Sigma", "Σ"), ("\\Phi", "Φ"), ("\\Psi", "Ψ"), ("\\Omega", "Ω"),
        ("\\infty", "∞"), ("\\sum", "∑"), ("\\prod", "∏"), ("\\int", "∫"),
        ("\\partial", "∂"), ("\\nabla", "∇"), ("\\forall", "∀"), ("\\exists", "∃"),
        ("\\in", "∈"), ("\\notin", "∉"), ("\\subset", "⊂"), ("\\subseteq", "⊆"),
        ("\\cup", "∪"), ("\\cap", "∩"), ("\\emptyset", "∅"),
        ("\\leq", "≤"), ("\\le", "≤"), ("\\geq", "≥"), ("\\ge", "≥"),
        ("\\neq", "≠"), ("\\ne", "≠"), ("\\approx", "≈"), ("\\equiv", "≡"),
        ("\\sim", "∼"), ("\\propto", "∝"), ("\\pm", "±"), ("\\mp", "∓"),
        ("\\times", "×"), ("\\cdot", "·"), ("\\div", "÷"), ("\\circ", "∘"),
        ("\\to", "→"), ("\\rightarrow", "→"), ("\\leftarrow", "←"),
        ("\\Rightarrow", "⇒"), ("\\Leftarrow", "⇐"), ("\\leftrightarrow", "↔"),
        ("\\Leftrightarrow", "⇔"), ("\\mapsto", "↦"),
        ("\\dots", "…"), ("\\ldots", "…"), ("\\cdots", "⋯"),
        ("\\sqrt", "√"), ("\\angle", "∠"), ("\\degree", "°"),
        ("\\left", ""), ("\\right", ""), ("\\,", " "), ("\\;", " "), ("\\quad", "  ")
    ]

    public static func renderInlineUnicodeMath(_ expr: String) -> String {
        var s = expr

        if s.contains("\\") {
            if let fracRegex {
                let range = NSRange(location: 0, length: (s as NSString).length)
                s = fracRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "($1)/($2)")
            }
            if let sqrtRegex {
                let range = NSRange(location: 0, length: (s as NSString).length)
                s = sqrtRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "√($1)")
            }
            for (cmd, sym) in latexCommands {
                s = s.replacingOccurrences(of: cmd, with: sym)
            }
        }

        let supMap: [Character: Character] = [
            "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
            "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
            "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
            "n": "ⁿ", "i": "ⁱ", "x": "ˣ", "y": "ʸ", "k": "ᵏ", "t": "ᵗ"
        ]
        let subMap: [Character: Character] = [
            "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
            "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
            "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
            "a": "ₐ", "e": "ₑ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ",
            "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ",
            "s": "ₛ", "t": "ₜ", "u": "ᵤ", "v": "ᵥ", "x": "ₓ"
        ]

        func mapScript(_ input: String, marker: Character, table: [Character: Character]) -> String {
            let chars = Array(input)
            var out = ""
            var i = 0
            while i < chars.count {
                if chars[i] == marker && i + 1 < chars.count {
                    if chars[i + 1] == "{" {
                        if let close = chars[(i + 2)...].firstIndex(of: "}") {
                            let body = chars[(i + 2)..<close]
                            if !body.isEmpty && body.allSatisfy({ table[$0] != nil }) {
                                out.append(contentsOf: body.compactMap { table[$0] })
                                i = close + 1
                                continue
                            }
                        }
                    } else if let mapped = table[chars[i + 1]] {
                        out.append(mapped)
                        i += 2
                        continue
                    }
                }
                out.append(chars[i])
                i += 1
            }
            return out
        }

        s = mapScript(s, marker: "^", table: supMap)
        s = mapScript(s, marker: "_", table: subMap)
        return s.trimmingCharacters(in: .whitespaces)
    }
}
