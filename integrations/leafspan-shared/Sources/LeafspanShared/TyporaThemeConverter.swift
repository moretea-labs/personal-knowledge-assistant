import Foundation

public struct TyporaThemeConversionResult: Equatable, Sendable {
    public let theme: LeafspanCommunityTheme
    public let mappedRules: [String]
    public let skippedRules: [String]

    public init(
        theme: LeafspanCommunityTheme,
        mappedRules: [String],
        skippedRules: [String]
    ) {
        self.theme = theme
        self.mappedRules = mappedRules
        self.skippedRules = skippedRules
    }
}

public enum TyporaThemeConversionError: LocalizedError, Equatable, Sendable {
    case emptyInput
    case inputTooLarge
    case invalidThemeName

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .emptyInput:
            return language.localized(
                en: "The Typora CSS file is empty.",
                zh: "Typora CSS 文件为空。",
                ja: "Typora CSS ファイルが空です。"
            )
        case .inputTooLarge:
            return language.localized(
                en: "The Typora CSS file exceeds the 128 KB conversion limit.",
                zh: "Typora CSS 文件超出 128 KB 转换上限。",
                ja: "Typora CSS ファイルが 128 KB の変換上限を超えています。"
            )
        case .invalidThemeName:
            return language.localized(
                en: "Could not derive a valid theme name.",
                zh: "无法生成有效的主题名称。",
                ja: "有効なテーマ名を生成できませんでした。"
            )
        }
    }
}

/// Pure, bounded Typora `.css` -> `.leafspan-theme` v3 converter.
/// Safely extracts `:root` variables and core Markdown element styles while
/// skipping CSS-only features (`@font-face`, pseudo-elements, animations).
public enum TyporaThemeConverter {
    public static let maxCSSBytes = 131_072

    private struct RGB: Equatable {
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

    private struct ParsedStylesheet {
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
                if let raw = resolve(rootVars[key.lowercased()]), let rgb = TyporaThemeConverter.parseColor(raw) {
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

    public static func convert(
        css: String,
        id: String? = nil,
        name: String? = nil
    ) throws -> TyporaThemeConversionResult {
        guard css.utf8.count <= maxCSSBytes else {
            throw TyporaThemeConversionError.inputTooLarge
        }
        let normalizedCSS = css.hasPrefix("\u{FEFF}") ? String(css.dropFirst()) : css
        let trimmed = normalizedCSS.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TyporaThemeConversionError.emptyInput
        }

        let resolvedName = sanitizeName(name ?? "Imported Typora Theme")
        let resolvedID = sanitizeID(id ?? resolvedName)

        var skippedRules: [String] = []
        var mappedRules: [String] = []
        let styles = parseStylesheet(from: normalizedCSS, skippedRules: &skippedRules)

        let (palette, chromePalette, isDarkSource) = buildColorsAndChrome(
            from: styles,
            mappedRules: &mappedRules
        )
        let typography = buildTypography(from: styles, mappedRules: &mappedRules)
        let blocks = buildBlocks(
            from: styles,
            canvas: palette.canvas,
            link: palette.link,
            isDarkSource: isDarkSource,
            mappedRules: &mappedRules
        )

        let theme = LeafspanCommunityTheme(
            formatVersion: LeafspanCommunityTheme.latestFormatVersion,
            id: resolvedID,
            name: resolvedName,
            colors: palette,
            chrome: chromePalette,
            syntax: nil,
            typography: typography,
            blocks: blocks
        )

        return TyporaThemeConversionResult(
            theme: theme,
            mappedRules: mappedRules,
            skippedRules: skippedRules
        )
    }

    private static func parseStylesheet(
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

    private static func buildColorsAndChrome(
        from styles: ParsedStylesheet,
        mappedRules: inout [String]
    ) -> (LeafspanCommunityTheme.Palette, LeafspanCommunityTheme.ChromePalette, Bool) {
        let explicitBg = styles.varColor(["--bg-color", "--background-color"])
            ?? parseColor(styles.prop(["body", "#write", "html"], "background-color"))
            ?? parseColor(styles.prop(["body", "#write", "html"], "background"))
        let bgRGB = explicitBg ?? RGB(r: 0.98, g: 0.98, b: 0.99)
        let isDarkSource = bgRGB.luminance < 0.35
        if explicitBg != nil { mappedRules.append("colors.canvas (\(bgRGB.hex))") }

        let explicitInk = styles.varColor(["--text-color", "--body-text-color"])
            ?? parseColor(styles.prop(["body", "#write"], "color"))
        let inkRGB = explicitInk
            ?? (isDarkSource ? RGB(r: 0.90, g: 0.92, b: 0.95) : RGB(r: 0.16, g: 0.19, b: 0.24))
        if explicitInk != nil { mappedRules.append("colors.ink (\(inkRGB.hex))") }

        let explicitLink = styles.varColor(["--primary-color", "--link-color", "--md-char-color"])
            ?? parseColor(styles.prop(["a", "#write a"], "color"))
        let linkRGB = explicitLink
            ?? (isDarkSource ? RGB(r: 0.49, g: 0.70, b: 0.96) : RGB(r: 0.18, g: 0.37, b: 0.60))
        if explicitLink != nil { mappedRules.append("colors.link (\(linkRGB.hex))") }

        let explicitCodeBg = styles.varColor(["--code-bg", "--code-background", "--rawblock-edit-panel-bd"])
            ?? parseColor(styles.prop(["code", "pre", ".md-fences"], "background-color"))
            ?? parseColor(styles.prop(["code", "pre", ".md-fences"], "background"))
        let codeBgRGB = explicitCodeBg
            ?? (isDarkSource ? RGB(r: 0.14, g: 0.16, b: 0.21) : RGB(r: 0.94, g: 0.95, b: 0.97))
        if explicitCodeBg != nil { mappedRules.append("colors.codeBackground (\(codeBgRGB.hex))") }

        let sidebarBgRGB = styles.varColor(["--side-bar-bg-color", "--sidebar-bg"]) ?? codeBgRGB

        let canvasPair = makeAdaptiveCanvasPair(source: bgRGB, isDarkSource: isDarkSource)
        let inkPair = makeAdaptiveInkPair(source: inkRGB, canvas: canvasPair, isDarkSource: isDarkSource)
        let rawCodeBgPair = makeAdaptiveSurfacePair(
            source: codeBgRGB,
            isDarkSource: isDarkSource,
            fallbackLight: "#EEF2F7",
            fallbackDark: "#212733"
        )
        let codeBgPair = ensureSurfaceContrast(
            surface: rawCodeBgPair,
            against: inkPair,
            fallbackLight: "#EEF2F7",
            fallbackDark: "#212733"
        )
        let ensuredInkPair = ensureMinContrast(foreground: inkPair, against: codeBgPair, minRatio: 4.5, isInk: true)
        let linkPair = makeAdaptiveAccentPair(source: linkRGB, canvas: canvasPair, isDarkSource: isDarkSource)

        let palette = LeafspanCommunityTheme.Palette(
            canvas: canvasPair,
            ink: ensuredInkPair,
            codeBackground: codeBgPair,
            link: linkPair
        )
        let chrome = LeafspanCommunityTheme.ChromePalette(
            toolbarSurface: makeAdaptiveSurfacePair(
                source: sidebarBgRGB,
                isDarkSource: isDarkSource,
                fallbackLight: "#F1F4F9",
                fallbackDark: "#1B212B"
            ),
            glassTint: codeBgPair,
            accent: linkPair
        )
        return (palette, chrome, isDarkSource)
    }

    private static func buildTypography(
        from styles: ParsedStylesheet,
        mappedRules: inout [String]
    ) -> LeafspanCommunityTheme.Typography {
        let bodyFontName = firstCustomFontName(from: styles.prop(["body", "#write"], "font-family"))
        let headingFontName = firstCustomFontName(from: styles.prop(["h1", "h2", "h1, h2, h3"], "font-family"))
        let codeFontName = firstCustomFontName(from: styles.prop(["code", "pre", ".md-fences"], "font-family"))
        let inferredDesign = inferFontDesign(from: styles.prop(["body", "#write"], "font-family"))
        let bodySize = clamped(parsePx(styles.prop(["body", "#write"], "font-size")) ?? 16.5, to: 14...24)
        if let bodyFontName { mappedRules.append("typography.bodyFontName (\(bodyFontName))") }
        if let headingFontName { mappedRules.append("typography.headingFontName (\(headingFontName))") }
        if let codeFontName { mappedRules.append("typography.codeFontName (\(codeFontName))") }

        let h1Ratio = clamped(parseScale(styles.prop(["h1", "#write h1"], "font-size"), bodySize: bodySize) ?? 2.05, to: 1.55...3.0)
        let rawH2 = parseScale(styles.prop(["h2", "#write h2"], "font-size"), bodySize: bodySize) ?? 1.48
        let h2Ratio = clamped(min(rawH2, h1Ratio - 0.12), to: 1.25...2.3)
        let rawH3 = parseScale(styles.prop(["h3", "#write h3"], "font-size"), bodySize: bodySize) ?? 1.20
        let h3Ratio = clamped(min(rawH3, h2Ratio - 0.08), to: 1.05...1.8)
        let h1Weight = parseWeight(styles.prop(["h1", "#write h1"], "font-weight"))
        let h2Weight = parseWeight(styles.prop(["h2", "#write h2"], "font-weight"))
        let h3Weight = parseWeight(styles.prop(["h3", "#write h3"], "font-weight"))

        let h1AlignRaw = styles.prop(["h1", "#write h1"], "text-align")?.lowercased()
        let h1Alignment: String? = (h1AlignRaw == "center") ? "center" : nil
        if h1Alignment != nil { mappedRules.append("typography.heading1Alignment (center)") }

        let hLetterSpacing = parseLetterSpacingEm(styles.prop(["h1", "h2", "h1, h2"], "letter-spacing"))
            .map { clamped($0, to: -0.08...0.20) }
        let bLetterSpacing = parseLetterSpacingEm(styles.prop(["body", "#write"], "letter-spacing"))
            .map { clamped($0, to: -0.05...0.15) }
        let lineHeightFactor = parseLineHeightOffset(styles.prop(["body", "#write"], "line-height"), bodySize: bodySize) ?? 0.38
        let pageWidth = clamped(parsePx(styles.prop(["#write", "body"], "max-width")) ?? 740, to: 560...1100)

        return LeafspanCommunityTheme.Typography(
            fontDesign: inferredDesign,
            bodySize: bodySize,
            heading1: h1Ratio,
            heading2: h2Ratio,
            heading3: h3Ratio,
            headingWeight: h2Weight ?? h1Weight ?? "semibold",
            lineSpacing: clamped(lineHeightFactor, to: 0.08...0.8),
            paragraphSpacing: 1.25,
            headingSpacing: 1.65,
            pageWidth: pageWidth,
            quoteInset: 14,
            codePadding: 14,
            codeCorner: 8,
            listSpacing: 0.30,
            headingFontName: headingFontName,
            bodyFontName: bodyFontName,
            codeFontName: codeFontName,
            headingLetterSpacing: hLetterSpacing,
            bodyLetterSpacing: bLetterSpacing,
            heading1Alignment: h1Alignment,
            heading1Weight: h1Weight,
            heading2Weight: h2Weight,
            heading3Weight: h3Weight
        )
    }

    private static func buildBlocks(
        from styles: ParsedStylesheet,
        canvas: LeafspanCommunityTheme.ColorPair,
        link: LeafspanCommunityTheme.ColorPair,
        isDarkSource: Bool,
        mappedRules: inout [String]
    ) -> LeafspanCommunityTheme.Blocks {
        let headingColorPair: LeafspanCommunityTheme.ColorPair? = parseColor(
            styles.prop(["h1", "h2", "#write h1", "#write h2"], "color")
        ).map {
            mappedRules.append("blocks.headingColor (\($0.hex))")
            return makeAdaptiveAccentPair(source: $0, canvas: canvas, isDarkSource: isDarkSource, minRatio: 3.0)
        }

        let h1RuleStyle: String? = hasVisibleBorder(styles.prop(["h1", "#write h1"], "border-bottom")) ? "underlined" : nil
        if h1RuleStyle != nil { mappedRules.append("blocks.heading1RuleStyle (underlined)") }

        let h2RuleStyle: String?
        if hasVisibleBorder(styles.prop(["h2", "#write h2"], "border-left")) {
            h2RuleStyle = "accentBar"
        } else if hasVisibleBorder(styles.prop(["h2", "#write h2"], "border-bottom")) {
            h2RuleStyle = "underlined"
        } else {
            h2RuleStyle = nil
        }
        if let h2RuleStyle { mappedRules.append("blocks.heading2RuleStyle (\(h2RuleStyle))") }

        let bqBgRGB = parseColor(styles.prop(["blockquote", "#write blockquote"], "background-color"))
            ?? parseColor(styles.prop(["blockquote", "#write blockquote"], "background"))
        let bqBgPair = bqBgRGB.map {
            mappedRules.append("blocks.blockquoteBackground (\($0.hex))")
            return makeAdaptiveSurfacePair(source: $0, isDarkSource: isDarkSource, fallbackLight: "#F2F4F8", fallbackDark: "#1E2430")
        }

        let bqBorderLeft = styles.prop(["blockquote", "#write blockquote"], "border-left")
        let bqBorderRGB = parseColor(styles.prop(["blockquote", "#write blockquote"], "border-left-color"))
            ?? parseColorFromShorthand(bqBorderLeft)
        let bqBorderPair = bqBorderRGB.map {
            mappedRules.append("blocks.blockquoteBorderColor (\($0.hex))")
            return makeAdaptiveAccentPair(source: $0, canvas: canvas, isDarkSource: isDarkSource, minRatio: 2.0)
        }

        let tableHeaderRGB = parseColor(styles.prop(["table th", "th"], "background-color"))
            ?? parseColor(styles.prop(["table th", "th"], "background"))
        let tableHeaderPair = tableHeaderRGB.map {
            mappedRules.append("blocks.tableHeaderBackground (\($0.hex))")
            return makeAdaptiveSurfacePair(source: $0, isDarkSource: isDarkSource, fallbackLight: "#EEF2F7", fallbackDark: "#1E2633")
        }

        let linkDeco = styles.prop(["a", "#write a"], "text-decoration")?.lowercased()
        let linkUnderlinePolicy = linkDeco.map { deco -> String in
            let policy = deco.contains("none") ? "hoverOnly" : "always"
            mappedRules.append("blocks.linkUnderlinePolicy (\(policy))")
            return policy
        } ?? "hoverOnly"

        return LeafspanCommunityTheme.Blocks(
            quoteRuleWidth: clamped(parsePxFromShorthand(bqBorderLeft) ?? 3, to: 1...5),
            quoteOpacity: 0.86,
            quoteItalic: styles.prop(["blockquote", "#write blockquote"], "font-style")?.lowercased().contains("italic") ?? false,
            inlineCodeScale: 0.90,
            codeBlockScale: 0.88,
            headingColor: headingColorPair,
            heading1RuleStyle: h1RuleStyle,
            heading2RuleStyle: h2RuleStyle,
            headingRuleColor: link,
            blockquoteBackground: bqBgPair,
            blockquoteBorderColor: bqBorderPair,
            blockquoteCornerRadius: parsePx(styles.prop(["blockquote", "#write blockquote"], "border-radius")).map { clamped($0, to: 0...24) },
            tableHeaderBackground: tableHeaderPair,
            linkUnderlinePolicy: linkUnderlinePolicy
        )
    }

    // MARK: - CSS Parsing Helpers

    private struct RuleBlock {
        let selector: String
        let declarations: [String: String]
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

    // MARK: - Value Parsers

    private static func parseColor(_ raw: String?) -> RGB? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("#") {
            let hex = String(raw.dropFirst())
            if hex.count == 3 {
                let chars = Array(hex)
                let expanded = "\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
                return parseHex6(expanded)
            } else if hex.count == 6 {
                return parseHex6(hex)
            } else if hex.count == 8 {
                let alphaHex = String(hex.suffix(2))
                if let alphaByte = UInt32(alphaHex, radix: 16), alphaByte == 0 {
                    return nil
                }
                return parseHex6(String(hex.prefix(6)))
            }
        }
        if raw.hasPrefix("rgb(") || raw.hasPrefix("rgba("),
           let open = raw.firstIndex(of: "("),
           let close = raw.lastIndex(of: ")") {
            let inner = String(raw[raw.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
            if inner.contains(",") {
                let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count >= 4, let alpha = parseAlpha(parts[3]), alpha <= 0.001 {
                    return nil
                }
                let nums = parts.prefix(3).compactMap { Double($0) }
                if nums.count == 3 {
                    return RGB(r: nums[0] / 255.0, g: nums[1] / 255.0, b: nums[2] / 255.0)
                }
            } else {
                let slashParts = inner.split(separator: "/", maxSplits: 1)
                if slashParts.count == 2,
                   let alpha = parseAlpha(String(slashParts[1]).trimmingCharacters(in: .whitespaces)),
                   alpha <= 0.001 {
                    return nil
                }
                let nums = slashParts[0]
                    .split(whereSeparator: { $0.isWhitespace })
                    .compactMap { Double($0) }
                if nums.count == 3 {
                    return RGB(r: nums[0] / 255.0, g: nums[1] / 255.0, b: nums[2] / 255.0)
                }
            }
        }
        return nil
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

    private static func parseColorFromShorthand(_ raw: String?) -> RGB? {
        guard let raw else { return nil }
        for token in splitWhitespaceOutsideParens(raw) {
            if let rgb = parseColor(token) { return rgb }
        }
        return nil
    }

    private static func parsePx(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if raw.hasSuffix("px"), let v = Double(raw.dropLast(2).trimmingCharacters(in: .whitespaces)) {
            return v
        }
        return nil
    }

    private static func parsePxFromShorthand(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        for token in splitWhitespaceOutsideParens(raw) {
            if let px = parsePx(token) { return px }
        }
        return nil
    }

    private static func parseScale(_ raw: String?, bodySize: Double) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if raw.hasSuffix("rem"), let v = Double(raw.dropLast(3).trimmingCharacters(in: .whitespaces)) { return v }
        if raw.hasSuffix("em"), let v = Double(raw.dropLast(2).trimmingCharacters(in: .whitespaces)) { return v }
        if raw.hasSuffix("px"), let v = Double(raw.dropLast(2).trimmingCharacters(in: .whitespaces)), bodySize > 0 {
            return v / bodySize
        }
        return nil
    }

    private static func parseLetterSpacingEm(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if raw.hasSuffix("em"), let v = Double(raw.dropLast(2).trimmingCharacters(in: .whitespaces)) { return v }
        if raw.hasSuffix("px"), let v = Double(raw.dropLast(2).trimmingCharacters(in: .whitespaces)) { return v / 16.0 }
        return nil
    }

    private static func parseLineHeightOffset(_ raw: String?, bodySize: Double) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if let ratio = Double(raw) { return max(0.08, min(0.8, ratio - 1.15)) }
        if raw.hasSuffix("px"), let px = Double(raw.dropLast(2)), bodySize > 0 {
            return max(0.08, min(0.8, (px / bodySize) - 1.15))
        }
        return nil
    }

    private static func parseWeight(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        switch raw {
        case "400", "normal", "regular": return "regular"
        case "500", "medium": return "medium"
        case "600", "semibold": return "semibold"
        case "700", "800", "900", "bold", "bolder": return "bold"
        default: return nil
        }
    }

    private static func hasVisibleBorder(_ raw: String?) -> Bool {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return false
        }
        if raw == "none" || raw == "0" || raw.hasPrefix("0px") { return false }
        return true
    }

    private static func firstCustomFontName(from raw: String?) -> String? {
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

    private static func inferFontDesign(from raw: String?) -> String {
        guard let lower = raw?.lowercased() else { return "default" }
        if lower.contains("georgia") || lower.contains("times") || lower.contains("songti") || lower.contains("noto serif") || lower.contains("serif") && !lower.contains("sans-serif") {
            return "serif"
        }
        if lower.contains("mono") || lower.contains("menlo") || lower.contains("courier") {
            return "monospaced"
        }
        return "default"
    }

    // MARK: - Adaptive Light/Dark Synthesis & Contrast Guard

    private static func makeAdaptiveCanvasPair(source: RGB, isDarkSource: Bool) -> LeafspanCommunityTheme.ColorPair {
        if isDarkSource {
            return .init(light: "#FAFBFD", dark: source.luminance < 0.25 ? source.hex : "#181C22")
        } else {
            return .init(light: source.luminance > 0.6 ? source.hex : "#FAFBFD", dark: "#181C22")
        }
    }

    private static func makeAdaptiveInkPair(
        source: RGB,
        canvas: LeafspanCommunityTheme.ColorPair,
        isDarkSource: Bool
    ) -> LeafspanCommunityTheme.ColorPair {
        let base = isDarkSource
            ? LeafspanCommunityTheme.ColorPair(light: "#263242", dark: source.hex)
            : LeafspanCommunityTheme.ColorPair(light: source.hex, dark: "#E2E8F0")
        return ensureMinContrast(foreground: base, against: canvas, minRatio: 4.5, isInk: true)
    }

    private static func makeAdaptiveSurfacePair(
        source: RGB,
        isDarkSource: Bool,
        fallbackLight: String,
        fallbackDark: String
    ) -> LeafspanCommunityTheme.ColorPair {
        isDarkSource
            ? .init(light: fallbackLight, dark: source.hex)
            : .init(light: source.hex, dark: fallbackDark)
    }

    private static func ensureSurfaceContrast(
        surface: LeafspanCommunityTheme.ColorPair,
        against ink: LeafspanCommunityTheme.ColorPair,
        fallbackLight: String,
        fallbackDark: String
    ) -> LeafspanCommunityTheme.ColorPair {
        let light = LeafspanCommunityTheme.ColorPair.contrast(surface.light, ink.light) >= 4.5
            ? surface.light
            : fallbackLight
        let dark = LeafspanCommunityTheme.ColorPair.contrast(surface.dark, ink.dark) >= 4.5
            ? surface.dark
            : fallbackDark
        return .init(light: light, dark: dark)
    }

    private static func makeAdaptiveAccentPair(
        source: RGB,
        canvas: LeafspanCommunityTheme.ColorPair,
        isDarkSource: Bool,
        minRatio: Double = 3.0
    ) -> LeafspanCommunityTheme.ColorPair {
        let base = isDarkSource
            ? LeafspanCommunityTheme.ColorPair(light: "#2F5F98", dark: source.hex)
            : LeafspanCommunityTheme.ColorPair(light: source.hex, dark: "#86B7F2")
        return ensureMinContrast(foreground: base, against: canvas, minRatio: minRatio, isInk: false)
    }

    private static func ensureMinContrast(
        foreground: LeafspanCommunityTheme.ColorPair,
        against background: LeafspanCommunityTheme.ColorPair,
        minRatio: Double,
        isInk: Bool
    ) -> LeafspanCommunityTheme.ColorPair {
        let light = LeafspanCommunityTheme.ColorPair.contrast(background.light, foreground.light) >= minRatio
            ? foreground.light
            : (isInk ? "#1E242E" : "#254E85")
        let dark = LeafspanCommunityTheme.ColorPair.contrast(background.dark, foreground.dark) >= minRatio
            ? foreground.dark
            : (isInk ? "#EAEFF5" : "#8CC0F5")
        return .init(light: light, dark: dark)
    }

    private static func sanitizeName(_ raw: String) -> String {
        let cleaned = raw
            .components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return "Imported Typora Theme" }
        return String(cleaned.prefix(50))
    }

    private static func sanitizeID(_ raw: String) -> String {
        let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmedRaw.lowercased()
        let mapped = lowered.map { ch -> Character in
            if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") || ch == "-" {
                return ch
            }
            return "-"
        }
        var collapsed = String(mapped)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let hasNonASCIIAlnum = trimmedRaw.unicodeScalars.contains {
            !$0.isASCII && CharacterSet.alphanumerics.contains($0)
        }
        if collapsed.isEmpty || !(collapsed.first?.isLetter == true && collapsed.first?.isASCII == true) {
            collapsed = collapsed.isEmpty ? "typora" : "typora-" + collapsed
        }
        if hasNonASCIIAlnum || collapsed == "typora" {
            let suffix = stableShortHash(trimmedRaw.isEmpty ? "typora" : trimmedRaw)
            let maxPrefixLen = 40 - 1 - suffix.count
            let prefix = String(collapsed.prefix(maxPrefixLen)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let base = prefix.isEmpty ? "typora" : prefix
            return "\(base)-\(suffix)"
        }
        return String(collapsed.prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private static func stableShortHash(_ input: String) -> String {
        var hash: UInt32 = 2_166_136_261
        for byte in input.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return String(format: "%08x", hash)
    }

    private static func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
