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
    private typealias RGB = TyporaCSSParser.RGB
    private typealias ParsedStylesheet = TyporaCSSParser.ParsedStylesheet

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
        let styles = TyporaCSSParser.parseStylesheet(from: normalizedCSS, skippedRules: &skippedRules)

        let (palette, chromePalette, isDarkSource) = buildColorsAndChrome(
            from: styles,
            mappedRules: &mappedRules
        )
        let typography = buildTypography(from: styles, mappedRules: &mappedRules)
        let blocks = buildBlocks(
            from: styles,
            canvas: palette.canvas,
            codeBackground: palette.codeBackground,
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

    private static func buildColorsAndChrome(
        from styles: ParsedStylesheet,
        mappedRules: inout [String]
    ) -> (LeafspanCommunityTheme.Palette, LeafspanCommunityTheme.ChromePalette, Bool) {
        let explicitBg = styles.varColor(["--bg-color", "--background-color"])
            ?? TyporaCSSParser.parseColor(styles.prop(["body", "#write", "html"], "background-color"))
            ?? TyporaCSSParser.parseColor(styles.prop(["body", "#write", "html"], "background"))
        let bgRGB = explicitBg ?? RGB(r: 0.98, g: 0.98, b: 0.99)
        let isDarkSource = bgRGB.luminance < 0.35
        if explicitBg != nil { mappedRules.append("colors.canvas (\(bgRGB.hex))") }

        let explicitInk = styles.varColor(["--text-color", "--body-text-color"])
            ?? TyporaCSSParser.parseColor(styles.prop(["body", "#write"], "color"))
        let inkRGB = explicitInk
            ?? (isDarkSource ? RGB(r: 0.90, g: 0.92, b: 0.95) : RGB(r: 0.16, g: 0.19, b: 0.24))
        if explicitInk != nil { mappedRules.append("colors.ink (\(inkRGB.hex))") }

        let explicitLink = styles.varColor(["--primary-color", "--link-color", "--md-char-color"])
            ?? TyporaCSSParser.parseColor(styles.prop(["a", "#write a"], "color"))
        let linkRGB = explicitLink
            ?? (isDarkSource ? RGB(r: 0.49, g: 0.70, b: 0.96) : RGB(r: 0.18, g: 0.37, b: 0.60))
        if explicitLink != nil { mappedRules.append("colors.link (\(linkRGB.hex))") }

        let explicitCodeBg = styles.varColor(["--code-bg", "--code-background", "--rawblock-edit-panel-bd"])
            ?? TyporaCSSParser.parseColor(styles.prop(["code", "pre", ".md-fences"], "background-color"))
            ?? TyporaCSSParser.parseColor(styles.prop(["code", "pre", ".md-fences"], "background"))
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
        let bodyFontName = TyporaCSSParser.firstCustomFontName(from: styles.prop(["body", "#write"], "font-family"))
        let headingFontName = TyporaCSSParser.firstCustomFontName(from: styles.prop(["h1", "h2", "h1, h2, h3"], "font-family"))
        let codeFontName = TyporaCSSParser.firstCustomFontName(from: styles.prop(["code", "pre", ".md-fences"], "font-family"))
        let inferredDesign = TyporaCSSParser.inferFontDesign(from: styles.prop(["body", "#write"], "font-family"))
        let bodySize = clamped(TyporaCSSParser.parsePx(styles.prop(["body", "#write"], "font-size")) ?? 16.5, to: 14...24)
        if let bodyFontName { mappedRules.append("typography.bodyFontName (\(bodyFontName))") }
        if let headingFontName { mappedRules.append("typography.headingFontName (\(headingFontName))") }
        if let codeFontName { mappedRules.append("typography.codeFontName (\(codeFontName))") }

        let h1Ratio = clamped(TyporaCSSParser.parseScale(styles.prop(["h1", "#write h1"], "font-size"), bodySize: bodySize) ?? 2.05, to: 1.55...3.0)
        let rawH2 = TyporaCSSParser.parseScale(styles.prop(["h2", "#write h2"], "font-size"), bodySize: bodySize) ?? 1.48
        let h2Ratio = clamped(min(rawH2, h1Ratio - 0.12), to: 1.25...2.3)
        let rawH3 = TyporaCSSParser.parseScale(styles.prop(["h3", "#write h3"], "font-size"), bodySize: bodySize) ?? 1.20
        let h3Ratio = clamped(min(rawH3, h2Ratio - 0.08), to: 1.05...1.8)
        let h1Weight = TyporaCSSParser.parseWeight(styles.prop(["h1", "#write h1"], "font-weight"))
        let h2Weight = TyporaCSSParser.parseWeight(styles.prop(["h2", "#write h2"], "font-weight"))
        let h3Weight = TyporaCSSParser.parseWeight(styles.prop(["h3", "#write h3"], "font-weight"))

        let h1AlignRaw = styles.prop(["h1", "#write h1"], "text-align")?.lowercased()
        let h1Alignment: String? = (h1AlignRaw == "center") ? "center" : nil
        if h1Alignment != nil { mappedRules.append("typography.heading1Alignment (center)") }

        let hLetterSpacing = TyporaCSSParser.parseLetterSpacingEm(styles.prop(["h1", "h2", "h1, h2"], "letter-spacing"))
            .map { clamped($0, to: -0.08...0.20) }
        let bLetterSpacing = TyporaCSSParser.parseLetterSpacingEm(styles.prop(["body", "#write"], "letter-spacing"))
            .map { clamped($0, to: -0.05...0.15) }
        let lineHeightFactor = TyporaCSSParser.parseLineHeightOffset(styles.prop(["body", "#write"], "line-height"), bodySize: bodySize) ?? 0.38
        let pageWidth = clamped(TyporaCSSParser.parsePx(styles.prop(["#write", "body"], "max-width")) ?? 740, to: 560...1100)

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
        codeBackground: LeafspanCommunityTheme.ColorPair,
        link: LeafspanCommunityTheme.ColorPair,
        isDarkSource: Bool,
        mappedRules: inout [String]
    ) -> LeafspanCommunityTheme.Blocks {
        let headingColorPair: LeafspanCommunityTheme.ColorPair? = TyporaCSSParser.parseColor(
            styles.prop(["h1", "h2", "#write h1", "#write h2"], "color")
        ).map {
            mappedRules.append("blocks.headingColor (\($0.hex))")
            return makeAdaptiveAccentPair(source: $0, canvas: canvas, isDarkSource: isDarkSource, minRatio: 3.0)
        }

        let h1RuleStyle: String? = TyporaCSSParser.hasVisibleBorder(styles.prop(["h1", "#write h1"], "border-bottom")) ? "underlined" : nil
        if h1RuleStyle != nil { mappedRules.append("blocks.heading1RuleStyle (underlined)") }

        let h2RuleStyle: String?
        if TyporaCSSParser.hasVisibleBorder(styles.prop(["h2", "#write h2"], "border-left")) {
            h2RuleStyle = "accentBar"
        } else if TyporaCSSParser.hasVisibleBorder(styles.prop(["h2", "#write h2"], "border-bottom")) {
            h2RuleStyle = "underlined"
        } else {
            h2RuleStyle = nil
        }
        if let h2RuleStyle { mappedRules.append("blocks.heading2RuleStyle (\(h2RuleStyle))") }

        let bqBgRGB = TyporaCSSParser.parseColor(styles.prop(["blockquote", "#write blockquote"], "background-color"))
            ?? TyporaCSSParser.parseColor(styles.prop(["blockquote", "#write blockquote"], "background"))
        let bqBgPair = bqBgRGB.map {
            mappedRules.append("blocks.blockquoteBackground (\($0.hex))")
            return makeAdaptiveSurfacePair(source: $0, isDarkSource: isDarkSource, fallbackLight: "#F2F4F8", fallbackDark: "#1E2430")
        }

        let bqBorderLeft = styles.prop(["blockquote", "#write blockquote"], "border-left")
        let bqBorderRGB = TyporaCSSParser.parseColor(styles.prop(["blockquote", "#write blockquote"], "border-left-color"))
            ?? TyporaCSSParser.parseColorFromShorthand(bqBorderLeft)
        let bqBorderPair = bqBorderRGB.map {
            mappedRules.append("blocks.blockquoteBorderColor (\($0.hex))")
            return makeAdaptiveAccentPair(source: $0, canvas: canvas, isDarkSource: isDarkSource, minRatio: 2.0)
        }

        let inlineCodeRGB = styles.varColor(["--code-color", "--inline-code-color"])
            ?? TyporaCSSParser.parseColor(styles.prop(["code", "#write code"], "color"))
        let inlineCodePair = inlineCodeRGB.map {
            mappedRules.append("blocks.inlineCodeColor (\($0.hex))")
            return makeAdaptiveInkPair(source: $0, canvas: codeBackground, isDarkSource: isDarkSource)
        }

        let tableHeaderRGB = TyporaCSSParser.parseColor(styles.prop(["table th", "th"], "background-color"))
            ?? TyporaCSSParser.parseColor(styles.prop(["table th", "th"], "background"))
        let tableHeaderPair = tableHeaderRGB.map {
            mappedRules.append("blocks.tableHeaderBackground (\($0.hex))")
            return makeAdaptiveSurfacePair(source: $0, isDarkSource: isDarkSource, fallbackLight: "#EEF2F7", fallbackDark: "#1E2633")
        }

        let hrRGB = TyporaCSSParser.parseColor(styles.prop(["hr", "#write hr"], "background-color"))
            ?? TyporaCSSParser.parseColor(styles.prop(["hr", "#write hr"], "background"))
            ?? TyporaCSSParser.parseColorFromShorthand(styles.prop(["hr", "#write hr"], "border-top") ?? styles.prop(["hr", "#write hr"], "border"))
        let hrPair = hrRGB.map {
            mappedRules.append("blocks.horizontalRuleColor (\($0.hex))")
            return makeAdaptiveSurfacePair(source: $0, isDarkSource: isDarkSource, fallbackLight: "#D8DEE9", fallbackDark: "#333A46")
        }

        let linkDeco = styles.prop(["a", "#write a"], "text-decoration")?.lowercased()
        let linkUnderlinePolicy = linkDeco.map { deco -> String in
            let policy = deco.contains("none") ? "hoverOnly" : "always"
            mappedRules.append("blocks.linkUnderlinePolicy (\(policy))")
            return policy
        } ?? "hoverOnly"

        return LeafspanCommunityTheme.Blocks(
            quoteRuleWidth: clamped(TyporaCSSParser.parsePxFromShorthand(bqBorderLeft) ?? 3, to: 1...5),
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
            blockquoteCornerRadius: TyporaCSSParser.parsePx(styles.prop(["blockquote", "#write blockquote"], "border-radius")).map { clamped($0, to: 0...24) },
            inlineCodeColor: inlineCodePair,
            tableHeaderBackground: tableHeaderPair,
            horizontalRuleColor: hrPair,
            linkUnderlinePolicy: linkUnderlinePolicy
        )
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
