import Foundation

/// Builds sanitized CSS variables, v3 theme typography/block rules, and light/dark `@media print`
/// rules for `LeafspanMarkdownHTMLExporter`.
enum LeafspanMarkdownHTMLThemeCSS {
    struct Output {
        let css: String
        let inkHex: String
        let accentHex: String
        let surfaceHex: String
    }

    private struct ResolvedPalette {
        let bgHex: String
        let surfaceHex: String
        let inkHex: String
        let mutedHex: String
        let accentHex: String
        let linkHex: String
        let hairlineHex: String
        let headingHex: String
        let headingRuleHex: String
        let bqBgHex: String
        let bqBorderHex: String
        let thBgHex: String
        let tableStripeHex: String?
        let tableBorderHex: String
        let hrHex: String
        let inlineCodeInkHex: String
        let inlineCodeBorderHex: String?
        let listMarkerHex: String
    }

    private struct ResolvedMetrics {
        let bodyFont: String
        let headingFont: String
        let codeFont: String
        let bodySize: Double
        let lineHeight: Double
        let pageWidth: Int
        let h1Scale: Double
        let h2Scale: Double
        let h3Scale: Double
        let h4Scale: Double
        let h5Scale: Double
        let h6Scale: Double
        let defaultHeadingWeight: Int
        let h1Weight: Int
        let h2Weight: Int
        let h3Weight: Int
        let bodyTrackingDecl: String
        let headingTrackingDecl: String
        let h1RuleCSS: String
        let h2RuleCSS: String
        let h1AlignCSS: String
        let headingTransformCSS: String
        let pMarginEm: Double
        let headingTopMarginEm: Double
        let listItemMarginEm: Double
        let quotePaddingCSS: String
        let quoteWidth: Double
        let quoteRadius: Double
        let quoteItalicCSS: String
        let quoteColorCSS: String
        let inlineCodeScale: Double
        let codeBlockScale: Double
        let codeCorner: Double
        let codePad: Double
        let inlineCodeBorderCSS: String
        let tableStripeCSS: String
        let linkCSS: String
        let printCSS: String
    }

    static func buildStylesheet(
        theme: LeafspanCommunityTheme?,
        isDark: Bool
    ) -> Output {
        let p = resolvePalette(theme: theme, isDark: isDark)
        let m = resolveMetrics(theme: theme, palette: p, isDark: isDark)

        let css = """
        :root {
          --bg: \(p.bgHex);
          --surface: \(p.surfaceHex);
          --ink: \(p.inkHex);
          --muted: \(p.mutedHex);
          --accent: \(p.accentHex);
          --link-color: \(p.linkHex);
          --hairline: \(p.hairlineHex);
          --heading-color: \(p.headingHex);
          --heading-rule: \(p.headingRuleHex);
          --bq-bg: \(p.bqBgHex);
          --bq-border: \(p.bqBorderHex);
          --th-bg: \(p.thBgHex);
          --table-border: \(p.tableBorderHex);
          --hr-color: \(p.hrHex);
          --inline-code-ink: \(p.inlineCodeInkHex);
          --list-marker: \(p.listMarkerHex);
        }
        * { box-sizing: border-box; }
        html, body {
          margin: 0;
          padding: 0;
          background: var(--bg);
          color: var(--ink);
          font-family: \(m.bodyFont);
          font-size: \(formatNumber(m.bodySize))px;
          line-height: \(formatNumber(m.lineHeight));\(m.bodyTrackingDecl)
          -webkit-font-smoothing: antialiased;
        }
        main.leafspan-doc {
          max-width: \(m.pageWidth)px;
          margin: 0 auto;
          padding: 40px 36px 56px;
        }
        h1, h2, h3, h4, h5, h6 {
          font-family: \(m.headingFont);
          line-height: 1.3;
          font-weight: \(m.defaultHeadingWeight);
          margin: \(formatNumber(m.headingTopMarginEm))em 0 0.55em;
          color: var(--heading-color);\(m.headingTrackingDecl)
          page-break-after: avoid;
          break-after: avoid;
        }
        h1 { font-size: \(formatNumber(m.h1Scale))em; font-weight: \(m.h1Weight); margin-top: 0;\(m.headingTransformCSS)\(m.h1AlignCSS)\(m.h1RuleCSS) }
        h2 { font-size: \(formatNumber(m.h2Scale))em; font-weight: \(m.h2Weight);\(m.headingTransformCSS)\(m.h2RuleCSS) }
        h3 { font-size: \(formatNumber(m.h3Scale))em; font-weight: \(m.h3Weight);\(m.headingTransformCSS) }
        h4 { font-size: \(formatNumber(m.h4Scale))em; }
        h5 { font-size: \(formatNumber(m.h5Scale))em; }
        h6 { font-size: \(formatNumber(m.h6Scale))em; }
        p { margin: \(formatNumber(m.pMarginEm))em 0; }
        \(m.linkCSS)
        .wikilink {
          color: var(--accent);
          background: color-mix(in srgb, var(--accent) 10%, transparent);
          padding: 1px 5px;
          border-radius: 4px;
        }
        .pdf-cite {
          font-size: 0.85em;
          font-weight: 500;
          color: var(--accent);
          background: color-mix(in srgb, var(--accent) 11%, transparent);
          padding: 1px 6px;
          border-radius: 999px;
          white-space: nowrap;
        }
        blockquote {
          margin: 1em 0;
          padding: \(m.quotePaddingCSS);
          border-left: \(formatNumber(m.quoteWidth))px solid var(--bq-border);
          background: var(--bq-bg);
          border-radius: 0 \(formatNumber(m.quoteRadius))px \(formatNumber(m.quoteRadius))px 0;
          color: \(m.quoteColorCSS);\(m.quoteItalicCSS)
        }
        blockquote p { margin: 0.35em 0; }
        .leafspan-callout {
          --callout-accent: var(--accent);
          margin: 1em 0;
          padding: 0.7em 1em;
          border-left: 3.5px solid var(--callout-accent);
          background: color-mix(in srgb, var(--callout-accent) \(isDark ? "14%" : "7%"), var(--surface));
          border-radius: 0 8px 8px 0;
          break-inside: avoid;
        }
        .leafspan-callout-tip { --callout-accent: \(isDark ? "#70CCA3" : "#248A63"); }
        .leafspan-callout-important { --callout-accent: \(isDark ? "#B894F0" : "#7047BD"); }
        .leafspan-callout-warning { --callout-accent: \(isDark ? "#EBB357" : "#B8781A"); }
        .leafspan-callout-caution { --callout-accent: \(isDark ? "#ED7A75" : "#C23D38"); }
        .leafspan-callout-title {
          font-weight: 600;
          font-size: 0.94em;
          color: var(--callout-accent);
          margin: 0;
          line-height: 1.4;
        }
        details.leafspan-callout > summary.leafspan-callout-title {
          cursor: pointer;
          list-style: none;
        }
        details.leafspan-callout > summary.leafspan-callout-title::-webkit-details-marker { display: none; }
        details.leafspan-callout > summary.leafspan-callout-title::before {
          content: "▸";
          display: inline-block;
          margin-right: 0.45em;
          font-size: 0.85em;
          transition: transform 0.15s ease;
        }
        details.leafspan-callout[open] > summary.leafspan-callout-title::before {
          transform: rotate(90deg);
        }
        .leafspan-callout-body { margin-top: 0.45em; }
        .leafspan-callout-body > :first-child { margin-top: 0; }
        .leafspan-callout-body > :last-child { margin-bottom: 0; }
        code {
          font-family: \(m.codeFont);
          font-size: \(formatNumber(m.inlineCodeScale))em;
          color: var(--inline-code-ink);
          background: var(--surface);
          padding: 0.15em 0.4em;
          border-radius: 5px;\(m.inlineCodeBorderCSS)
        }
        pre {
          margin: 1em 0;
          padding: \(formatNumber(m.codePad))px 16px;
          background: var(--surface);
          border: 1px solid var(--hairline);
          border-radius: \(formatNumber(m.codeCorner))px;
          overflow-x: auto;
          line-height: 1.5;
          break-inside: avoid;
        }
        pre code { background: transparent; color: var(--ink); border: none; padding: 0; font-size: \(formatNumber(m.codeBlockScale))em; }
        ul, ol { margin: 0.7em 0; padding-left: 1.65em; }
        li { margin: \(formatNumber(m.listItemMarginEm))em 0; }
        ul li::marker, ol li::marker { color: var(--list-marker); }
        li.task-item { list-style: none; margin-left: -1.3em; }
        li.task-item input[type="checkbox"] { margin-right: 0.5em; accent-color: var(--accent); }
        hr { border: 0; border-top: 1px solid var(--hr-color); margin: 1.8em 0; }
        table {
          width: 100%;
          border-collapse: collapse;
          margin: 1.1em 0;
          font-size: 0.94em;
          break-inside: avoid;
        }
        th, td {
          border: 1px solid var(--table-border);
          padding: 8px 11px;
          text-align: left;
          vertical-align: top;
        }
        th { background: var(--th-bg); font-weight: 600; }
        \(m.tableStripeCSS)
        img { max-width: 100%; height: auto; border-radius: 6px; }
        .leafspan-meta {
          display: flex;
          flex-wrap: wrap;
          gap: 8px;
          margin-bottom: 18px;
          font-size: 0.82em;
          color: var(--muted);
        }
        .leafspan-meta span {
          background: var(--surface);
          border: 1px solid var(--hairline);
          padding: 2px 9px;
          border-radius: 999px;
        }
        .leafspan-math-block {
          margin: 1.1em 0;
          padding: 10px 14px;
          text-align: center;
          overflow-x: auto;
          break-inside: avoid;
        }
        .leafspan-mermaid {
          margin: 1.2em 0;
          padding: 12px;
          background: var(--surface);
          border: 1px solid var(--hairline);
          border-radius: 10px;
          text-align: center;
          break-inside: avoid;
        }
        .leafspan-mermaid svg { max-width: 100%; height: auto; }
        .leafspan-leafnote-embed {
          display: block;
          margin: 1.2em 0;
          padding: 10px;
          background: var(--surface);
          border: 1px solid var(--hairline);
          border-radius: 10px;
          text-align: center;
          break-inside: avoid;
        }
        .leafspan-leafnote-embed img {
          margin: 0 auto;
          border-radius: 6px;
          background: #FFFFFF;
        }
        .leafspan-leafnote-caption {
          display: block;
          margin-top: 6px;
          font-size: 0.85em;
          color: var(--muted);
        }
        \(LeafspanDiagramStyle.css(scope: ".leafspan-mermaid", inkColor: p.inkHex))
        @page {
          size: auto;
          margin: 18mm 16mm;
        }
        \(m.printCSS)
        """

        return Output(
            css: css,
            inkHex: p.inkHex,
            accentHex: p.accentHex,
            surfaceHex: p.surfaceHex
        )
    }

    private static func resolveMetrics(
        theme: LeafspanCommunityTheme?,
        palette p: ResolvedPalette,
        isDark: Bool
    ) -> ResolvedMetrics {
        let typo = theme?.typography
        let blocks = theme?.blocks
        let bodyFont = bodyFontStack(typography: typo)
        let defaultHeadingWeight = cssWeight(typo?.headingWeight) ?? 680
        let bodyTracking = typo?.bodyLetterSpacing.map { String(format: "%.3fem", clamped($0, to: -0.05...0.15)) }
        let headingTracking = typo?.headingLetterSpacing.map { String(format: "%.3fem", clamped($0, to: -0.08...0.20)) }

        return ResolvedMetrics(
            bodyFont: bodyFont,
            headingFont: headingFontStack(typography: typo, fallbackBodyStack: bodyFont),
            codeFont: codeFontStack(typography: typo),
            bodySize: typo.map { clamped($0.bodySize, to: 14...24) } ?? 15.0,
            lineHeight: typo.map { 1.25 + clamped($0.lineSpacing, to: 0.08...0.8) } ?? 1.72,
            pageWidth: Int((typo.map { clamped($0.pageWidth, to: 560...1100) } ?? 780.0).rounded()),
            h1Scale: typo.map { clamped($0.heading1, to: 1.5...3.0) } ?? 1.95,
            h2Scale: typo.map { clamped($0.heading2, to: 1.2...2.3) } ?? 1.45,
            h3Scale: typo.map { clamped($0.heading3, to: 1.05...1.8) } ?? 1.20,
            h4Scale: typo?.heading4.map { clamped($0, to: 1.0...1.6) } ?? 1.08,
            h5Scale: typo?.heading5.map { clamped($0, to: 0.95...1.4) } ?? 1.02,
            h6Scale: typo?.heading6.map { clamped($0, to: 0.9...1.3) } ?? 1.00,
            defaultHeadingWeight: defaultHeadingWeight,
            h1Weight: cssWeight(typo?.heading1Weight) ?? defaultHeadingWeight,
            h2Weight: cssWeight(typo?.heading2Weight) ?? defaultHeadingWeight,
            h3Weight: cssWeight(typo?.heading3Weight) ?? defaultHeadingWeight,
            bodyTrackingDecl: bodyTracking.map { "\n  letter-spacing: \($0);" } ?? "",
            headingTrackingDecl: headingTracking.map { "\n  letter-spacing: \($0);" } ?? "",
            h1RuleCSS: heading1RuleCSS(theme: theme, blocks: blocks),
            h2RuleCSS: heading2RuleCSS(blocks: blocks),
            h1AlignCSS: (typo?.heading1Alignment == "center") ? " text-align: center;" : "",
            headingTransformCSS: (typo?.headingTransform == "uppercase") ? " text-transform: uppercase;" : "",
            pMarginEm: typo.map { 0.75 * clamped($0.paragraphSpacing, to: 0.6...2.5) } ?? 0.75,
            headingTopMarginEm: typo.map { clamped($0.headingSpacing, to: 0.6...3.0) } ?? 1.45,
            listItemMarginEm: typo.map { clamped($0.listSpacing, to: 0.08...0.8) } ?? 0.30,
            quotePaddingCSS: typo.map { "0.5em \(formatNumber(clamped($0.quoteInset, to: 4...28)))px" } ?? "0.5em 1em",
            quoteWidth: blocks.map { clamped($0.quoteRuleWidth, to: 1...5) } ?? 3.0,
            quoteRadius: blocks?.blockquoteCornerRadius.map { clamped($0, to: 0...24) } ?? 8.0,
            quoteItalicCSS: (blocks?.quoteItalic == true) ? " font-style: italic;" : "",
            quoteColorCSS: quoteColorRule(blocks: blocks),
            inlineCodeScale: blocks.map { clamped($0.inlineCodeScale, to: 0.75...1.1) } ?? 0.88,
            codeBlockScale: blocks.map { clamped($0.codeBlockScale, to: 0.75...1.1) } ?? 0.86,
            codeCorner: typo.map { clamped($0.codeCorner, to: 0...16) } ?? 9.0,
            codePad: typo.map { clamped($0.codePadding, to: 6...30) } ?? 14.0,
            inlineCodeBorderCSS: p.inlineCodeBorderHex.map { " border: 1px solid \($0);" } ?? "",
            tableStripeCSS: p.tableStripeHex.map { "tbody tr:nth-child(even) td { background: \($0); }" } ?? "",
            linkCSS: linkRuleCSS(policy: blocks?.linkUnderlinePolicy),
            printCSS: printMediaCSS(isDark: isDark)
        )
    }

    private static func quoteColorRule(blocks: LeafspanCommunityTheme.Blocks?) -> String {
        guard let blocks else { return "var(--muted)" }
        let pct = Int((clamped(blocks.quoteOpacity, to: 0.55...1.0) * 100).rounded())
        return pct >= 100 ? "var(--ink)" : "color-mix(in srgb, var(--ink) \(pct)%, transparent)"
    }

    private static func resolvePalette(theme: LeafspanCommunityTheme?, isDark: Bool) -> ResolvedPalette {
        let bgHex = resolveColor(theme?.colors.canvas, isDark: isDark, fallback: isDark ? "#111318" : "#FFFFFF")
        let surfaceHex = resolveColor(theme?.colors.codeBackground, isDark: isDark, fallback: isDark ? "#1B1F27" : "#F6F8FA")
        let inkHex = resolveColor(theme?.colors.ink, isDark: isDark, fallback: isDark ? "#E6E8EC" : "#1F2328")
        let mutedHex = isDark ? "#9AA4B2" : "#59636E"
        let accentHex = resolveColor(theme?.chrome?.accent ?? theme?.colors.link, isDark: isDark, fallback: isDark ? "#7AA2F7" : "#2E7DE9")
        let linkHex = resolveColor(theme?.colors.link ?? theme?.chrome?.accent, isDark: isDark, fallback: accentHex)
        let hairlineHex = isDark ? "#2D333B" : "#D8DEE4"
        let blocks = theme?.blocks

        let headingHex = resolveColor(blocks?.headingColor, isDark: isDark, fallback: inkHex)
        let headingRuleHex = resolveColor(blocks?.headingRuleColor, isDark: isDark, fallback: hairlineHex)
        let bqBgHex = resolveColor(blocks?.blockquoteBackground, isDark: isDark, fallback: surfaceHex)
        let bqBorderHex = resolveColor(blocks?.blockquoteBorderColor, isDark: isDark, fallback: accentHex)
        let thBgHex = resolveColor(blocks?.tableHeaderBackground, isDark: isDark, fallback: surfaceHex)
        let tableStripeHex = resolveOptionalColor(blocks?.tableStripeBackground, isDark: isDark)
        let tableBorderHex = resolveColor(blocks?.tableBorderColor, isDark: isDark, fallback: hairlineHex)
        let hrHex = resolveColor(blocks?.horizontalRuleColor, isDark: isDark, fallback: hairlineHex)
        let inlineCodeInkHex = resolveColor(blocks?.inlineCodeColor, isDark: isDark, fallback: inkHex)
        let inlineCodeBorderHex = resolveOptionalColor(blocks?.inlineCodeBorder, isDark: isDark)
        let listMarkerHex = resolveColor(blocks?.listMarkerColor, isDark: isDark, fallback: accentHex)

        return ResolvedPalette(
            bgHex: bgHex,
            surfaceHex: surfaceHex,
            inkHex: inkHex,
            mutedHex: mutedHex,
            accentHex: accentHex,
            linkHex: linkHex,
            hairlineHex: hairlineHex,
            headingHex: headingHex,
            headingRuleHex: headingRuleHex,
            bqBgHex: bqBgHex,
            bqBorderHex: bqBorderHex,
            thBgHex: thBgHex,
            tableStripeHex: tableStripeHex,
            tableBorderHex: tableBorderHex,
            hrHex: hrHex,
            inlineCodeInkHex: inlineCodeInkHex,
            inlineCodeBorderHex: inlineCodeBorderHex,
            listMarkerHex: listMarkerHex
        )
    }

    private static func resolveColor(
        _ pair: LeafspanCommunityTheme.ColorPair?,
        isDark: Bool,
        fallback: String
    ) -> String {
        guard let pair else { return fallback }
        return sanitizedHexColor(isDark ? pair.dark : pair.light, fallback: fallback)
    }

    private static func resolveOptionalColor(
        _ pair: LeafspanCommunityTheme.ColorPair?,
        isDark: Bool
    ) -> String? {
        guard let pair else { return nil }
        let raw = isDark ? pair.dark : pair.light
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(
            of: #"^#(?:[0-9A-Fa-f]{3}|[0-9A-Fa-f]{4}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"#,
            options: .regularExpression
        ) != nil else {
            return nil
        }
        return trimmed
    }

    private static func sanitizedHexColor(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(
            of: #"^#(?:[0-9A-Fa-f]{3}|[0-9A-Fa-f]{4}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"#,
            options: .regularExpression
        ) != nil else {
            return fallback
        }
        return trimmed
    }

    private static func bodyFontStack(typography: LeafspanCommunityTheme.Typography?) -> String {
        let designStack: String
        switch typography?.fontDesign {
        case "serif":
            designStack = "Georgia, \"New York\", \"Songti SC\", \"Noto Serif CJK SC\", \"Hiragino Mincho ProN\", serif"
        case "monospaced":
            designStack = "ui-monospace, \"SF Mono\", Menlo, Monaco, Consolas, monospace"
        case "rounded":
            designStack = "ui-rounded, \"SF Pro Rounded\", -apple-system, BlinkMacSystemFont, \"PingFang SC\", sans-serif"
        default:
            designStack = "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", \"PingFang SC\", \"Hiragino Sans GB\", \"Helvetica Neue\", sans-serif"
        }
        return sanitizedFontFamily(typography?.bodyFontName, fallbackStack: designStack)
    }

    private static func headingFontStack(
        typography: LeafspanCommunityTheme.Typography?,
        fallbackBodyStack: String
    ) -> String {
        sanitizedFontFamily(typography?.headingFontName, fallbackStack: fallbackBodyStack)
    }

    private static func codeFontStack(typography: LeafspanCommunityTheme.Typography?) -> String {
        sanitizedFontFamily(
            typography?.codeFontName,
            fallbackStack: "ui-monospace, \"SF Mono\", Menlo, Monaco, Consolas, monospace"
        )
    }

    static func sanitizedFontFamily(_ raw: String?, fallbackStack: String) -> String {
        guard let raw else { return fallbackStack }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80 else { return fallbackStack }
        var hasAlnum = false
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                hasAlnum = true
                continue
            }
            if scalar == " " || scalar == "-" || scalar == "_" || scalar == "." {
                continue
            }
            return fallbackStack
        }
        guard hasAlnum else { return fallbackStack }
        return "\"\(trimmed)\", \(fallbackStack)"
    }

    private static func heading1RuleCSS(
        theme: LeafspanCommunityTheme?,
        blocks: LeafspanCommunityTheme.Blocks?
    ) -> String {
        if theme == nil {
            return " padding-bottom: 0.3em; border-bottom: 1px solid var(--hairline);"
        }
        if blocks?.heading1RuleStyle == "underlined" {
            return " padding-bottom: 0.3em; border-bottom: 1px solid var(--heading-rule);"
        }
        return ""
    }

    private static func heading2RuleCSS(blocks: LeafspanCommunityTheme.Blocks?) -> String {
        switch blocks?.heading2RuleStyle {
        case "underlined":
            return " padding-bottom: 0.25em; border-bottom: 1px solid var(--heading-rule);"
        case "accentBar":
            return " border-left: 3.5px solid var(--accent); padding-left: 0.55em;"
        default:
            return ""
        }
    }

    private static func linkRuleCSS(policy: String?) -> String {
        switch policy {
        case "none":
            return "a { color: var(--link-color); text-decoration: none; }\na:hover { text-decoration: none; }"
        case "subtle", "always":
            return "a { color: var(--link-color); text-decoration: underline; text-underline-offset: 2px; }"
        default:
            return "a { color: var(--link-color); text-decoration: none; }\na:hover { text-decoration: underline; }"
        }
    }

    private static func printMediaCSS(isDark: Bool) -> String {
        if isDark {
            return """
            @media print {
              html, body {
                background: var(--bg);
                color: var(--ink);
                font-size: 13.5px;
                -webkit-print-color-adjust: exact;
                print-color-adjust: exact;
              }
              main.leafspan-doc { max-width: none; padding: 0; }
              a { color: var(--link-color); }
            }
            """
        }
        return """
        @media print {
          html, body { background: #FFFFFF; color: #1F2328; font-size: 13.5px; }
          main.leafspan-doc { max-width: none; padding: 0; }
          a { color: #1F2328; text-decoration: none; }
        }
        """
    }

    private static func cssWeight(_ raw: String?) -> Int? {
        switch raw {
        case "regular": return 400
        case "medium": return 500
        case "semibold": return 600
        case "bold": return 700
        default: return nil
        }
    }

    private static func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private static func formatNumber(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        return String(format: "%.2f", rounded)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
    }
}
