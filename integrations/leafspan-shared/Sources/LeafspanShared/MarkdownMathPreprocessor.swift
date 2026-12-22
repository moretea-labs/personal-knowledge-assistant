import Foundation

/// Preprocesses Markdown for Read-mode rendering across macOS and iPadOS:
/// 1. Converts block-level `$$...$$` display math into fenced ```leafspan-math``` blocks
///    for offline KaTeX rendering (skipping code fences).
/// 2. Converts inline `$...$` LaTeX math into crisp Unicode typographic math (skipping
///    code fences, inline code spans, escaped `\$`, and currency like `$100`).
public enum LeafspanMarkdownMathPreprocessor {
    private static let currencyRegex = try? NSRegularExpression(pattern: #"^\d[\d,.]*(?:\s*(?:to|-|–|~)\s*\d[\d,.]*)?$"#)
    private static let maxMacroNestingDepth = 8

    public static func transformForPreview(_ markdown: String) -> String {
        guard markdown.contains("$") else { return markdown }

        let hasBOM = markdown.hasPrefix("\u{FEFF}")
        let source = hasBOM ? String(markdown.dropFirst()) : markdown
        let bomPrefix = hasBOM ? "\u{FEFF}" : ""
        let lines = splitLinesNormalized(source)
        var output: [String] = []
        output.reserveCapacity(lines.count)
        let bodyStartIndex = frontmatterBodyStartIndex(in: lines)
        if bodyStartIndex > 0 {
            output.append(contentsOf: lines[0..<bodyStartIndex])
        }
        var activeFence: LeafspanPreviewCodeFence?
        var lastMathFenceLine: Int?
        var didScanMathFence = false
        var i = bodyStartIndex

        while i < lines.count {
            let line = lines[i]
            if let fence = LeafspanPreviewCodeFence.parse(line) {
                if let currentFence = activeFence {
                    if currentFence.isClosed(by: line) {
                        activeFence = nil
                    }
                } else {
                    activeFence = fence
                }
                output.append(line)
                i += 1
                continue
            }

            if activeFence != nil {
                output.append(line)
                i += 1
                continue
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Single-line display math: $$ ... $$ (excluding multi-inline `$$a$$ + $$b$$`)
            if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count > 4 {
                let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty && !inner.contains("$$") {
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
                    lastMathFenceLine = findNonFenceMathDelimiterLine(
                        in: lines,
                        range: (i + 1)..<lines.count,
                        findLast: true
                    )
                }
                if let last = lastMathFenceLine, i < last,
                   let closeIndex = findNonFenceMathDelimiterLine(
                       in: lines,
                       range: (i + 1)..<(last + 1),
                       findLast: false
                   ) {
                    output.append("```leafspan-math")
                    output.append(contentsOf: lines[(i + 1)..<closeIndex])
                    output.append("```")
                    i = closeIndex + 1
                    continue
                }
            }

            // Inline `$...$` conversion on regular prose lines
            output.append(transformInlineMath(in: line))
            i += 1
        }

        return bomPrefix + output.joined(separator: "\n")
    }

    private static func splitLinesNormalized(_ text: String) -> [String] {
        if text.utf8.contains(0x0D) {
            let normalized = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            return LeafspanPreviewCodeFence.splitLFStrippingCR(normalized)
        }
        return LeafspanPreviewCodeFence.splitLFStrippingCR(text)
    }

    private static func frontmatterBodyStartIndex(in lines: [String]) -> Int {
        guard let first = lines.first,
              first.trimmingCharacters(in: .whitespaces) == "---" else {
            return 0
        }
        let limit = min(lines.count, 202)
        for idx in 1..<limit {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                return idx + 1
            }
        }
        return 0
    }

    private static func findNonFenceMathDelimiterLine(
        in lines: [String],
        range: Range<Int>,
        findLast: Bool
    ) -> Int? {
        guard !range.isEmpty else { return nil }
        var fence: LeafspanPreviewCodeFence?
        var match: Int?
        for idx in range {
            if let parsed = LeafspanPreviewCodeFence.parse(lines[idx]) {
                if let active = fence {
                    if active.isClosed(by: lines[idx]) { fence = nil }
                } else {
                    fence = parsed
                }
            } else if fence == nil, lines[idx].trimmingCharacters(in: .whitespaces) == "$$" {
                if !findLast { return idx }
                match = idx
            }
        }
        return match
    }

    public static func transformInlineMath(in line: String) -> String {
        guard line.contains("$") else { return line }
        let chars = Array(line)
        let n = chars.count
        var result = ""
        result.reserveCapacity(n)
        var i = 0

        while i < n {
            let ch = chars[i]
            if ch == "\\" && i + 1 < n {
                let next = chars[i + 1]
                if next == "\\" || next == "$" || next == "`" {
                    result.append(ch)
                    result.append(next)
                    i += 2
                    continue
                }
            }
            if ch == "`" {
                let nextIndex = appendInlineCodeSpanOrRun(chars, from: i, to: &result)
                i = nextIndex
                continue
            }
            if ch == "$" {
                // Skip `$$` (already handled or literal)
                if i + 1 < n && chars[i + 1] == "$" {
                    result.append("$$")
                    i += 2
                    continue
                }
                if let match = matchInlineMathSpan(in: chars, from: i) {
                    let rendered = renderInlineUnicodeMath(match.expression)
                    result.append("*\(rendered)*")
                    i = match.nextIndex
                    continue
                }
            }
            result.append(ch)
            i += 1
        }
        return result
    }

    private static func appendInlineCodeSpanOrRun(
        _ chars: [Character],
        from start: Int,
        to result: inout String
    ) -> Int {
        let n = chars.count
        var openLen = 0
        while start + openLen < n && chars[start + openLen] == "`" {
            openLen += 1
        }
        var scan = start + openLen
        while scan < n {
            if chars[scan] == "`" {
                var runLen = 0
                while scan + runLen < n && chars[scan + runLen] == "`" {
                    runLen += 1
                }
                if runLen == openLen {
                    let end = scan + runLen
                    result.append(contentsOf: chars[start..<end])
                    return end
                }
                scan += runLen
            } else {
                scan += 1
            }
        }
        let runEnd = start + openLen
        result.append(contentsOf: chars[start..<runEnd])
        return runEnd
    }

    static func matchInlineMathSpan(
        in chars: [Character],
        from start: Int
    ) -> (expression: String, nextIndex: Int)? {
        let n = chars.count
        // Opening `$` cannot be followed by whitespace
        guard start + 1 < n, !chars[start + 1].isWhitespace else { return nil }
        var j = start + 1
        while j < n {
            if chars[j] == "\n" { return nil }
            if chars[j] == "\\" && j + 1 < n {
                j += 2
                continue
            }
            if chars[j] == "`" { return nil }
            if chars[j] == "$" {
                guard j > start + 1, !chars[j - 1].isWhitespace else { return nil }
                if j + 1 < n && chars[j + 1].isASCII && chars[j + 1].isNumber {
                    return nil
                }
                let expr = String(chars[(start + 1)..<j])
                guard looksLikeMath(expr) else { return nil }
                return (expr, j + 1)
            }
            j += 1
        }
        return nil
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
        // Reject prose/currency fragments ending in an open delimiter or separator.
        if let last = trimmed.last, "(,[;:–—".contains(last) {
            return false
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
        if trimmed.first?.isNumber == true {
            if let last = trimmed.last, "-+/*=".contains(last) {
                return false
            }
            if hasMathCue {
                return true
            }
            return trimmed.count <= 8 && !trimmed.contains(where: { $0.isWhitespace })
        }
        return hasMathCue || trimmed.count <= 8
    }

    private static let latexCommandMap: [String: String] = [
        "\\alpha": "α", "\\beta": "β", "\\gamma": "γ", "\\delta": "δ",
        "\\epsilon": "ε", "\\varepsilon": "ε", "\\zeta": "ζ", "\\eta": "η",
        "\\theta": "θ", "\\lambda": "λ", "\\mu": "μ", "\\nu": "ν",
        "\\xi": "ξ", "\\pi": "π", "\\rho": "ρ", "\\sigma": "σ",
        "\\tau": "τ", "\\phi": "φ", "\\varphi": "φ", "\\chi": "χ",
        "\\psi": "ψ", "\\omega": "ω",
        "\\Gamma": "Γ", "\\Delta": "Δ", "\\Theta": "Θ", "\\Lambda": "Λ",
        "\\Pi": "Π", "\\Sigma": "Σ", "\\Phi": "Φ", "\\Psi": "Ψ", "\\Omega": "Ω",
        "\\infty": "∞", "\\sum": "∑", "\\prod": "∏", "\\int": "∫",
        "\\partial": "∂", "\\nabla": "∇", "\\forall": "∀", "\\exists": "∃",
        "\\in": "∈", "\\notin": "∉", "\\subset": "⊂", "\\subseteq": "⊆",
        "\\cup": "∪", "\\cap": "∩", "\\emptyset": "∅",
        "\\leq": "≤", "\\le": "≤", "\\geq": "≥", "\\ge": "≥",
        "\\neq": "≠", "\\ne": "≠", "\\approx": "≈", "\\equiv": "≡",
        "\\sim": "∼", "\\propto": "∝", "\\pm": "±", "\\mp": "∓",
        "\\times": "×", "\\cdot": "·", "\\div": "÷", "\\circ": "∘",
        "\\to": "→", "\\rightarrow": "→", "\\leftarrow": "←",
        "\\Rightarrow": "⇒", "\\Leftarrow": "⇐", "\\leftrightarrow": "↔",
        "\\Leftrightarrow": "⇔", "\\mapsto": "↦",
        "\\dots": "…", "\\ldots": "…", "\\cdots": "⋯",
        "\\sqrt": "√", "\\angle": "∠", "\\degree": "°",
        "\\left": "", "\\right": "", "\\,": " ", "\\;": " ", "\\quad": "  "
    ]

    public static func renderInlineUnicodeMath(_ expr: String) -> String {
        var s = expr

        if s.contains("\\") {
            s = expandBraceMacros(in: s, depth: 0)
            s = replaceLatexCommands(in: s)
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

    private static func isASCIILetter(_ ch: Character) -> Bool {
        ("a"..."z").contains(ch) || ("A"..."Z").contains(ch)
    }

    private static func expandBraceMacros(in input: String, depth: Int) -> String {
        guard depth < maxMacroNestingDepth, input.contains("\\frac") || input.contains("\\sqrt") else {
            return input
        }
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            if chars[i] == "\\",
               matchesCommand(chars, at: i, name: "frac"),
               let num = readBraceGroup(chars, from: i + 5),
               let den = readBraceGroup(chars, from: num.nextIndex) {
                let expandedNum = expandBraceMacros(in: num.content, depth: depth + 1)
                let expandedDen = expandBraceMacros(in: den.content, depth: depth + 1)
                out.append("(\(expandedNum))/(\(expandedDen))")
                i = den.nextIndex
                continue
            }
            if chars[i] == "\\",
               matchesCommand(chars, at: i, name: "sqrt"),
               let radicand = readBraceGroup(chars, from: i + 5) {
                let expanded = expandBraceMacros(in: radicand.content, depth: depth + 1)
                out.append("√(\(expanded))")
                i = radicand.nextIndex
                continue
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func matchesCommand(_ chars: [Character], at index: Int, name: String) -> Bool {
        let nameChars = Array(name)
        let end = index + 1 + nameChars.count
        guard end <= chars.count else { return false }
        for offset in 0..<nameChars.count where chars[index + 1 + offset] != nameChars[offset] {
            return false
        }
        return end == chars.count || !isASCIILetter(chars[end])
    }

    private static func readBraceGroup(_ chars: [Character], from start: Int) -> (content: String, nextIndex: Int)? {
        let n = chars.count
        var k = start
        while k < n && (chars[k] == " " || chars[k] == "\t") {
            k += 1
        }
        guard k < n, chars[k] == "{" else { return nil }
        var depth = 1
        var m = k + 1
        while m < n {
            if chars[m] == "\\" && m + 1 < n {
                m += 2
                continue
            }
            if chars[m] == "{" {
                depth += 1
            } else if chars[m] == "}" {
                depth -= 1
                if depth == 0 {
                    return (String(chars[(k + 1)..<m]), m + 1)
                }
            }
            m += 1
        }
        return nil
    }

    private static func replaceLatexCommands(in input: String) -> String {
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            if chars[i] == "\\" && i + 1 < n {
                let next = chars[i + 1]
                if isASCIILetter(next) {
                    var end = i + 2
                    while end < n && isASCIILetter(chars[end]) {
                        end += 1
                    }
                    let cmd = String(chars[i..<end])
                    out.append(latexCommandMap[cmd] ?? cmd)
                    i = end
                    continue
                }
                if next == "," || next == ";" {
                    let cmd = String(chars[i...(i + 1)])
                    out.append(latexCommandMap[cmd] ?? cmd)
                    i += 2
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }
}
