import Foundation

/// Pure CSS tokenization and scalar/color value parsing helpers for `TyporaThemeConverter`.
enum TyporaCSSParser {
    struct RGB: Equatable {
        let r: Double
        let g: Double
        let b: Double

        var hex: String {
            String(
                format: "#%02X%02X%02X",
                Int((clamped(r) * 255).rounded()),
                Int((clamped(g) * 255).rounded()),
                Int((clamped(b) * 255).rounded())
            )
        }

        private func clamped(_ v: Double) -> Double {
            min(max(v, 0), 1)
        }

        var luminance: Double {
            LeafspanCommunityTheme.ColorPair.luminance(hex)
        }
    }

    struct ParsedStylesheet {
        let rootVars: [String: String]
        let selectorProps: [String: [String: String]]

        func resolve(_ raw: String?) -> String? {
            guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
                return nil
            }
            for _ in 0..<4 {
                guard let varStart = value.range(of: "var(", options: .caseInsensitive),
                      let varEnd = Self.matchingParenIndex(in: value, after: varStart.upperBound) else {
                    break
                }
                let inside = value[varStart.upperBound..<varEnd]
                let parts = inside.split(separator: ",", maxSplits: 1)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                let varName = (parts.first ?? "").lowercased()
                let replacement = rootVars[varName] ?? (parts.count > 1 ? parts[1] : "")
                if replacement.isEmpty { break }
                value.replaceSubrange(varStart.lowerBound...varEnd, with: replacement)
            }
            if let importantRange = value.range(of: "!important", options: .caseInsensitive) {
                value.removeSubrange(importantRange)
            }
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func prop(_ selectors: [String], _ key: String) -> String? {
            for sel in selectors {
                if let value = selectorProps[sel]?[key] {
                    return resolve(value)
                }
            }
            return nil
        }

        func varColor(_ keys: [String]) -> RGB? {
            for key in keys {
                if let raw = resolve(rootVars[key.lowercased()]), let rgb = TyporaCSSParser.parseColor(raw) {
                    return rgb
                }
            }
            return nil
        }

        private static func matchingParenIndex(in string: String, after openEnd: String.Index) -> String.Index? {
            var depth = 1
            var index = openEnd
            while index < string.endIndex {
                let ch = string[index]
                if ch == "(" { depth += 1 }
                else if ch == ")" {
                    depth -= 1
                    if depth == 0 { return index }
                }
                index = string.index(after: index)
            }
            return nil
        }
    }

    struct RuleBlock {
        let selector: String
        let declarations: [String: String]
    }

    static func parseStylesheet(
        from css: String,
        skippedRules: inout [String]
    ) -> ParsedStylesheet {
        let stripped = stripComments(from: css)
        for marker in ["@font-face", "@keyframes", "@import", "@supports"] {
            if stripped.localizedCaseInsensitiveContains(marker) {
                skippedRules.append("Skipped \(marker) rule (unsupported natively).")
            }
        }
        if stripped.contains("::before") || stripped.contains("::after") {
            skippedRules.append("Skipped ::before/::after pseudo-element rules.")
        }

        let blocks = parseRuleBlocks(from: stripped, skipped: &skippedRules)
        var rootVars: [String: String] = [:]
        var selectorProps: [String: [String: String]] = [:]

        for block in blocks {
            for rawSelector in block.selector.split(separator: ",") {
                let selector = rawSelector.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !selector.isEmpty else { continue }
                let isRoot = (selector == ":root" || selector == "html")
                for (k, v) in block.declarations {
                    if isRoot && k.hasPrefix("--") {
                        rootVars[k] = v
                    } else {
                        selectorProps[selector, default: [:]][k] = v
                    }
                }
            }
        }
        return ParsedStylesheet(rootVars: rootVars, selectorProps: selectorProps)
    }

    private static func stripComments(from css: String) -> String {
        var result = ""
        result.reserveCapacity(css.count)
        let chars = Array(css)
        var i = 0
        while i < chars.count {
            if i + 1 < chars.count && chars[i] == "/" && chars[i + 1] == "*" {
                i += 2
                while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") {
                    i += 1
                }
                i += 2
            } else {
                result.append(chars[i])
                i += 1
            }
        }
        return result
    }

    private static func parseRuleBlocks(from css: String, skipped: inout [String]) -> [RuleBlock] {
        var blocks: [RuleBlock] = []
        var cursor = css.startIndex

        while cursor < css.endIndex {
            while cursor < css.endIndex && (css[cursor].isWhitespace || css[cursor] == ";") {
                cursor = css.index(after: cursor)
            }
            guard cursor < css.endIndex,
                  let (delimiter, idx) = scanTopLevelHeaderDelimiter(in: css, from: cursor) else { break }
            if delimiter == ";" {
                cursor = css.index(after: idx)
                continue
            }

            let selector = css[cursor..<idx].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let closeIdx = scanMatchingCloseBrace(in: css, after: idx) else { break }
            let body = String(css[css.index(after: idx)..<closeIdx])
            cursor = css.index(after: closeIdx)

            if selector.hasPrefix("@") {
                if selector.lowercased().hasPrefix("@media") {
                    skipped.append("Skipped \(selector) block (Leafspan handles light/dark natively).")
                }
                continue
            }

            let declarations = parseDeclarations(from: body)
            if !selector.isEmpty && !declarations.isEmpty {
                blocks.append(RuleBlock(selector: selector, declarations: declarations))
            }
        }
        return blocks
    }

    private static func scanTopLevelHeaderDelimiter(
        in css: String,
        from start: String.Index
    ) -> (Character, String.Index)? {
        var scan = start
        var quote: Character?
        var parenDepth = 0
        while scan < css.endIndex {
            let ch = css[scan]
            if let q = quote {
                if ch == "\\" {
                    let next = css.index(after: scan)
                    if next < css.endIndex { scan = css.index(after: next); continue }
                } else if ch == q {
                    quote = nil
                }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == "(" {
                parenDepth += 1
            } else if ch == ")" {
                parenDepth = max(0, parenDepth - 1)
            } else if parenDepth == 0 && (ch == ";" || ch == "{") {
                return (ch, scan)
            }
            scan = css.index(after: scan)
        }
        return nil
    }

    private static func scanMatchingCloseBrace(
        in css: String,
        after openIdx: String.Index
    ) -> String.Index? {
        var depth = 1
        var scan = css.index(after: openIdx)
        var quote: Character?
        while scan < css.endIndex && depth > 0 {
            let ch = css[scan]
            if let q = quote {
                if ch == "\\" {
                    let next = css.index(after: scan)
                    if next < css.endIndex { scan = css.index(after: next); continue }
                } else if ch == q {
                    quote = nil
                }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
            }
            if depth > 0 { scan = css.index(after: scan) }
        }
        return depth == 0 ? scan : nil
    }

    private static func parseDeclarations(from body: String) -> [String: String] {
        var declarations: [String: String] = [:]
        for decl in splitTopLevel(body, separator: ";") {
            guard let colon = decl.firstIndex(of: ":") else { continue }
            let key = decl[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = decl[decl.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty && !value.isEmpty {
                declarations[key] = value
            }
        }
        return declarations
    }

    private static func splitTopLevel(_ text: String, separator: Character) -> [String] {
        var parts: [String] = []
        var start = text.startIndex
        var idx = start
        var quote: Character?
        var parenDepth = 0
        while idx < text.endIndex {
            let ch = text[idx]
            if let q = quote {
                if ch == "\\" {
                    let next = text.index(after: idx)
                    if next < text.endIndex {
                        idx = text.index(after: next)
                        continue
                    }
                } else if ch == q {
                    quote = nil
                }
            } else {
                if ch == "\"" || ch == "'" { quote = ch }
                else if ch == "(" { parenDepth += 1 }
                else if ch == ")" { parenDepth = max(0, parenDepth - 1) }
                else if ch == separator && parenDepth == 0 {
                    parts.append(String(text[start..<idx]))
                    start = text.index(after: idx)
                }
            }
            idx = text.index(after: idx)
        }
        if start <= text.endIndex {
            parts.append(String(text[start..<text.endIndex]))
        }
        return parts
    }

    private static func splitWhitespaceOutsideParens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var parenDepth = 0
        var quote: Character?
        for ch in text {
            if let q = quote {
                current.append(ch)
                if ch == q { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                current.append(ch)
            } else if ch == "(" {
                parenDepth += 1
                current.append(ch)
            } else if ch == ")" {
                parenDepth = max(0, parenDepth - 1)
                current.append(ch)
            } else if ch.isWhitespace && parenDepth == 0 {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    // MARK: - Color & Scalar Parsers

    private static let namedColors: [String: RGB] = [
        "white": RGB(r: 1.0, g: 1.0, b: 1.0),
        "black": RGB(r: 0.0, g: 0.0, b: 0.0),
        "silver": RGB(r: 0.753, g: 0.753, b: 0.753),
        "gray": RGB(r: 0.502, g: 0.502, b: 0.502),
        "grey": RGB(r: 0.502, g: 0.502, b: 0.502),
        "darkgray": RGB(r: 0.663, g: 0.663, b: 0.663),
        "darkgrey": RGB(r: 0.663, g: 0.663, b: 0.663),
        "lightgray": RGB(r: 0.827, g: 0.827, b: 0.827),
        "lightgrey": RGB(r: 0.827, g: 0.827, b: 0.827),
        "whitesmoke": RGB(r: 0.961, g: 0.961, b: 0.961),
        "ivory": RGB(r: 1.0, g: 1.0, b: 0.941),
        "snow": RGB(r: 1.0, g: 0.980, b: 0.980),
        "red": RGB(r: 1.0, g: 0.0, b: 0.0),
        "maroon": RGB(r: 0.502, g: 0.0, b: 0.0),
        "yellow": RGB(r: 1.0, g: 1.0, b: 0.0),
        "olive": RGB(r: 0.502, g: 0.502, b: 0.0),
        "lime": RGB(r: 0.0, g: 1.0, b: 0.0),
        "green": RGB(r: 0.0, g: 0.502, b: 0.0),
        "aqua": RGB(r: 0.0, g: 1.0, b: 1.0),
        "cyan": RGB(r: 0.0, g: 1.0, b: 1.0),
        "teal": RGB(r: 0.0, g: 0.502, b: 0.502),
        "blue": RGB(r: 0.0, g: 0.0, b: 1.0),
        "navy": RGB(r: 0.0, g: 0.0, b: 0.502),
        "fuchsia": RGB(r: 1.0, g: 0.0, b: 1.0),
        "magenta": RGB(r: 1.0, g: 0.0, b: 1.0),
        "purple": RGB(r: 0.502, g: 0.0, b: 0.502),
        "rebeccapurple": RGB(r: 0.400, g: 0.200, b: 0.600),
        "orange": RGB(r: 1.0, g: 0.647, b: 0.0),
    ]

    static func parseColor(_ raw: String?) -> RGB? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        if let named = namedColors[raw] {
            return named
        }
        if raw.hasPrefix("#") {
            return parseHexColor(String(raw.dropFirst()))
        }
        if raw.hasPrefix("rgb(") || raw.hasPrefix("rgba("),
           let inner = extractFunctionArguments(raw) {
            return parseRGBArguments(inner)
        }
        if raw.hasPrefix("hsl(") || raw.hasPrefix("hsla("),
           let inner = extractFunctionArguments(raw) {
            return parseHSLArguments(inner)
        }
        return nil
    }

    private static func parseHexColor(_ hex: String) -> RGB? {
        if hex.count == 3 {
            let chars = Array(hex)
            let expanded = "\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
            return parseHex6(expanded)
        }
        if hex.count == 6 {
            return parseHex6(hex)
        }
        if hex.count == 8 {
            let alphaHex = String(hex.suffix(2))
            if let alphaByte = UInt32(alphaHex, radix: 16), alphaByte == 0 {
                return nil
            }
            return parseHex6(String(hex.prefix(6)))
        }
        return nil
    }

    private static func extractFunctionArguments(_ raw: String) -> String? {
        guard let open = raw.firstIndex(of: "("),
              let close = raw.lastIndex(of: ")"),
              open < close else {
            return nil
        }
        return String(raw[raw.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
    }

    private static func splitColorFunctionComponents(_ inner: String) -> [String]? {
        let components: [String]
        if inner.contains(",") {
            let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count >= 4, let alpha = parseAlpha(parts[3]), alpha <= 0.001 {
                return nil
            }
            components = Array(parts.prefix(3))
        } else {
            let slashParts = inner.split(separator: "/", maxSplits: 1)
            if slashParts.count == 2,
               let alpha = parseAlpha(String(slashParts[1]).trimmingCharacters(in: .whitespaces)),
               alpha <= 0.001 {
                return nil
            }
            components = slashParts[0].split(whereSeparator: { $0.isWhitespace }).map(String.init)
        }
        return components.count >= 3 ? Array(components.prefix(3)) : nil
    }

    private static func parseRGBArguments(_ inner: String) -> RGB? {
        guard let components = splitColorFunctionComponents(inner) else { return nil }
        let channels = components.compactMap { token -> Double? in
            if token.hasSuffix("%"), let pct = Double(token.dropLast().trimmingCharacters(in: .whitespaces)) {
                return pct / 100.0
            }
            if let value = Double(token) {
                return value / 255.0
            }
            return nil
        }
        guard channels.count == 3 else { return nil }
        return RGB(r: channels[0], g: channels[1], b: channels[2])
    }

    private static func parseHSLArguments(_ inner: String) -> RGB? {
        guard let components = splitColorFunctionComponents(inner),
              let hue = parseHueDegrees(components[0]),
              let sat = parsePercentageRatio(components[1]),
              let light = parsePercentageRatio(components[2]) else {
            return nil
        }
        return hslToRGB(h: hue, s: sat, l: light)
    }

    private static func parseHueDegrees(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix("deg"), let v = Double(trimmed.dropLast(3).trimmingCharacters(in: .whitespaces)) {
            return v
        }
        if trimmed.hasSuffix("turn"), let v = Double(trimmed.dropLast(4).trimmingCharacters(in: .whitespaces)) {
            return v * 360.0
        }
        if trimmed.hasSuffix("rad"), let v = Double(trimmed.dropLast(3).trimmingCharacters(in: .whitespaces)) {
            return v * 180.0 / .pi
        }
        return Double(trimmed)
    }

    private static func parsePercentageRatio(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix("%"),
              let pct = Double(trimmed.dropLast().trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        return min(max(pct / 100.0, 0), 1)
    }

    private static func hslToRGB(h: Double, s: Double, l: Double) -> RGB {
        let hue = ((h.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 360.0
        if s <= 0.0001 {
            return RGB(r: l, g: l, b: l)
        }
        let q = l < 0.5 ? l * (1.0 + s) : l + s - l * s
        let p = 2.0 * l - q
        func hueToChannel(_ t: Double) -> Double {
            var wrapped = t
            if wrapped < 0 { wrapped += 1 }
            if wrapped > 1 { wrapped -= 1 }
            if wrapped < 1.0 / 6.0 { return p + (q - p) * 6.0 * wrapped }
            if wrapped < 0.5 { return q }
            if wrapped < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - wrapped) * 6.0 }
            return p
        }
        return RGB(
            r: hueToChannel(hue + 1.0 / 3.0),
            g: hueToChannel(hue),
            b: hueToChannel(hue - 1.0 / 3.0)
        )
    }

    private static func parseAlpha(_ raw: String) -> Double? {
        if raw.hasSuffix("%"), let pct = Double(raw.dropLast().trimmingCharacters(in: .whitespaces)) {
            return pct / 100.0
        }
        return Double(raw)
    }

    private static func parseHex6(_ hex: String) -> RGB? {
        guard hex.range(of: "^[0-9a-f]{6}$", options: .regularExpression) != nil,
              let value = UInt32(hex, radix: 16) else { return nil }
        return RGB(
            r: Double((value >> 16) & 0xFF) / 255.0,
            g: Double((value >> 8) & 0xFF) / 255.0,
            b: Double(value & 0xFF) / 255.0
        )
    }

    static func parseColorFromShorthand(_ raw: String?) -> RGB? {
        guard let raw else { return nil }
        for token in splitWhitespaceOutsideParens(raw) {
            if let rgb = parseColor(token) { return rgb }
        }
        return nil
    }

    static func parsePx(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if raw.hasSuffix("px"), let v = Double(raw.dropLast(2).trimmingCharacters(in: .whitespaces)) {
            return v
        }
        return nil
    }

    static func parsePxFromShorthand(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        for token in splitWhitespaceOutsideParens(raw) {
            if let px = parsePx(token) { return px }
        }
        return nil
    }

    static func parseScale(_ raw: String?, bodySize: Double) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if raw.hasSuffix("rem"), let v = Double(raw.dropLast(3).trimmingCharacters(in: .whitespaces)) { return v }
        if raw.hasSuffix("em"), let v = Double(raw.dropLast(2).trimmingCharacters(in: .whitespaces)) { return v }
        if raw.hasSuffix("%"), let pct = Double(raw.dropLast().trimmingCharacters(in: .whitespaces)) { return pct / 100.0 }
        if raw.hasSuffix("px"), let v = Double(raw.dropLast(2).trimmingCharacters(in: .whitespaces)), bodySize > 0 {
            return v / bodySize
        }
        return nil
    }

    static func parseLetterSpacingEm(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if raw.hasSuffix("em"), let v = Double(raw.dropLast(2).trimmingCharacters(in: .whitespaces)) { return v }
        if raw.hasSuffix("px"), let v = Double(raw.dropLast(2).trimmingCharacters(in: .whitespaces)) { return v / 16.0 }
        return nil
    }

    static func parseLineHeightOffset(_ raw: String?, bodySize: Double) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if let ratio = Double(raw) { return max(0.08, min(0.8, ratio - 1.15)) }
        if raw.hasSuffix("px"), let px = Double(raw.dropLast(2)), bodySize > 0 {
            return max(0.08, min(0.8, (px / bodySize) - 1.15))
        }
        return nil
    }

    static func parseWeight(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        switch raw {
        case "400", "normal", "regular": return "regular"
        case "500", "medium": return "medium"
        case "600", "semibold": return "semibold"
        case "700", "800", "900", "bold", "bolder": return "bold"
        default: return nil
        }
    }

    static func hasVisibleBorder(_ raw: String?) -> Bool {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return false
        }
        if raw == "none" || raw == "0" || raw.hasPrefix("0px") { return false }
        return true
    }

    static func firstCustomFontName(from raw: String?) -> String? {
        guard let raw else { return nil }
        let generic: Set<String> = [
            "sans-serif", "serif", "monospace", "cursive", "fantasy", "system-ui",
            "-apple-system", "blinkmacsystemfont", "ui-sans-serif", "ui-serif", "ui-monospace"
        ]
        for part in raw.split(separator: ",") {
            let cleaned = part.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
            if !cleaned.isEmpty && !generic.contains(cleaned.lowercased()) && cleaned.count <= 80 {
                return cleaned
            }
        }
        return nil
    }

    static func inferFontDesign(from raw: String?) -> String {
        guard let raw else { return "default" }
        let serifMarkers = [
            "serif", "ui-serif", "georgia", "times", "songti", "noto serif", "source serif",
            "palatino", "garamond", "baskerville", "merriweather", "lora", "playfair",
        ]
        let sansMarkers = ["sans-serif", "ui-sans-serif", "system-ui", "-apple-system", "blinkmacsystemfont"]
        let monoMarkers = ["monospace", "ui-monospace", "mono", "menlo", "consolas", "courier", "jetbrains"]
        for part in raw.split(separator: ",") {
            let token = part
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
                .lowercased()
            guard !token.isEmpty else { continue }
            if sansMarkers.contains(token) || token.contains("sans-serif") || token.contains("sans serif") {
                return "default"
            }
            if serifMarkers.contains(where: { token == $0 || token.contains($0) }) {
                return "serif"
            }
            if monoMarkers.contains(where: { token == $0 || token.contains($0) }) {
                return "monospaced"
            }
        }
        return "default"
    }
}
