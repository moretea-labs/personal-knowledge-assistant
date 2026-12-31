import LeafspanShared
import UIKit

struct IPadLiveMarkdownTheme {
    let bodyFontSize: CGFloat
    let lineSpacing: CGFloat
    let useSerifFont: Bool
    let bodyDesign: UIFontDescriptor.SystemDesign
    let bodyFontName: String?
    let headingFontName: String?
    let codeFontName: String?
    let headingLetterSpacing: CGFloat
    let bodyLetterSpacing: CGFloat
    let inkColor: UIColor
    let mutedInkColor: UIColor
    let syntaxRevealColor: UIColor
    let accentColor: UIColor
    let linkColor: UIColor
    let codeBackgroundColor: UIColor
    let codeTextColor: UIColor
    let inlineCodeBorderColor: UIColor?
    let highlightBackgroundColor: UIColor
    let headingColor: UIColor
    let headingRuleColor: UIColor?
    let headingDesign: UIFontDescriptor.SystemDesign
    let heading1Scale: CGFloat
    let heading2Scale: CGFloat
    let heading3Scale: CGFloat
    let heading4Scale: CGFloat
    let heading5Scale: CGFloat
    let heading6Scale: CGFloat
    let headingWeight: UIFont.Weight
    let heading1Weight: UIFont.Weight
    let heading2Weight: UIFont.Weight
    let heading3Weight: UIFont.Weight
    let heading1Alignment: IPadHeadingAlignment
    let heading1RuleStyle: IPadHeadingRuleStyle
    let heading2RuleStyle: IPadHeadingRuleStyle
    let blockquoteBackgroundColor: UIColor?
    let blockquoteBorderColor: UIColor
    let blockquoteCornerRadius: CGFloat
    let blockquoteItalic: Bool
    let listMarkerColor: UIColor?
    let horizontalRuleColor: UIColor?
    let linkUnderlinePolicy: IPadLinkUnderlinePolicy
    let calmInternalLinks: Bool

    init(
        bodyFontSize: CGFloat,
        lineSpacing: CGFloat,
        useSerifFont: Bool,
        inkColor: UIColor,
        mutedInkColor: UIColor,
        syntaxRevealColor: UIColor,
        accentColor: UIColor,
        linkColor: UIColor,
        codeBackgroundColor: UIColor,
        codeTextColor: UIColor,
        highlightBackgroundColor: UIColor,
        bodyDesign: UIFontDescriptor.SystemDesign? = nil,
        bodyFontName: String? = nil,
        headingFontName: String? = nil,
        codeFontName: String? = nil,
        headingLetterSpacing: CGFloat = 0,
        bodyLetterSpacing: CGFloat = 0,
        inlineCodeBorderColor: UIColor? = nil,
        headingColor: UIColor? = nil,
        headingRuleColor: UIColor? = nil,
        headingDesign: UIFontDescriptor.SystemDesign? = nil,
        heading1Scale: CGFloat = 1.65,
        heading2Scale: CGFloat = 1.38,
        heading3Scale: CGFloat = 1.20,
        heading4Scale: CGFloat = 1.09,
        heading5Scale: CGFloat = 1.03,
        heading6Scale: CGFloat = 1.00,
        headingWeight: UIFont.Weight = .semibold,
        heading1Weight: UIFont.Weight? = nil,
        heading2Weight: UIFont.Weight? = nil,
        heading3Weight: UIFont.Weight? = nil,
        heading1Alignment: IPadHeadingAlignment = .leading,
        heading1RuleStyle: IPadHeadingRuleStyle = .none,
        heading2RuleStyle: IPadHeadingRuleStyle = .none,
        blockquoteBackgroundColor: UIColor? = nil,
        blockquoteBorderColor: UIColor? = nil,
        blockquoteCornerRadius: CGFloat = 7,
        blockquoteItalic: Bool = false,
        listMarkerColor: UIColor? = nil,
        horizontalRuleColor: UIColor? = nil,
        linkUnderlinePolicy: IPadLinkUnderlinePolicy? = nil,
        calmInternalLinks: Bool = true
    ) {
        let resolvedBodyDesign = bodyDesign ?? (useSerifFont ? .serif : .default)
        self.bodyFontSize = bodyFontSize
        self.lineSpacing = lineSpacing
        self.useSerifFont = useSerifFont || resolvedBodyDesign == .serif
        self.bodyDesign = resolvedBodyDesign
        self.bodyFontName = bodyFontName
        self.headingFontName = headingFontName
        self.codeFontName = codeFontName
        self.headingLetterSpacing = headingLetterSpacing
        self.bodyLetterSpacing = bodyLetterSpacing
        self.inkColor = inkColor
        self.mutedInkColor = mutedInkColor
        self.syntaxRevealColor = syntaxRevealColor
        self.accentColor = accentColor
        self.linkColor = linkColor
        self.codeBackgroundColor = codeBackgroundColor
        self.codeTextColor = codeTextColor
        self.inlineCodeBorderColor = inlineCodeBorderColor
        self.highlightBackgroundColor = highlightBackgroundColor
        self.headingColor = headingColor ?? inkColor
        self.headingRuleColor = headingRuleColor
        self.headingDesign = headingDesign ?? resolvedBodyDesign
        self.heading1Scale = heading1Scale
        self.heading2Scale = heading2Scale
        self.heading3Scale = heading3Scale
        self.heading4Scale = heading4Scale
        self.heading5Scale = heading5Scale
        self.heading6Scale = heading6Scale
        self.headingWeight = headingWeight
        self.heading1Weight = heading1Weight ?? headingWeight
        self.heading2Weight = heading2Weight ?? headingWeight
        self.heading3Weight = heading3Weight ?? .semibold
        self.heading1Alignment = heading1Alignment
        self.heading1RuleStyle = heading1RuleStyle
        self.heading2RuleStyle = heading2RuleStyle
        self.blockquoteBackgroundColor = blockquoteBackgroundColor
        self.blockquoteBorderColor = blockquoteBorderColor ?? accentColor.withAlphaComponent(0.55)
        self.blockquoteCornerRadius = blockquoteCornerRadius
        self.blockquoteItalic = blockquoteItalic
        self.listMarkerColor = listMarkerColor
        self.horizontalRuleColor = horizontalRuleColor
        self.linkUnderlinePolicy = linkUnderlinePolicy ?? (calmInternalLinks ? .subtle : .always)
        self.calmInternalLinks = calmInternalLinks
    }
}

enum IPadLiveMarkdownStyler {
    @discardableResult
    static func applyLiveStyling(
        to textStorage: NSTextStorage,
        selection: NSRange,
        theme: IPadLiveMarkdownTheme,
        externalReferenceDefinitions: [String: String] = [:],
        isFocused: Bool = true,
        previousDocument: LeafspanLiveMarkdownDocument? = nil,
        previousSelection: NSRange? = nil,
        previousIsFocused: Bool = false,
        previousThemeSignature: String? = nil,
        themeSignature: String? = nil,
        lastRestyledLineCount: UnsafeMutablePointer<Int>? = nil
    ) -> LeafspanLiveMarkdownDocument? {
        let totalRange = NSRange(location: 0, length: textStorage.length)
        guard totalRange.length > 0 else { return nil }

        let doc = LeafspanLiveMarkdownEngine.parse(
            textStorage.string,
            externalReferenceDefinitions: externalReferenceDefinitions
        )
        let baseFont = IPadLiveMarkdownFontCache.makeFont(size: theme.bodyFontSize, design: theme.bodyDesign, weight: .regular, italic: false, fontName: theme.bodyFontName)
        let monoFont = IPadLiveMarkdownFontCache.cachedMonospacedFont(size: max(12, theme.bodyFontSize - 1.5), weight: .regular, fontName: theme.codeFontName)
        let hiddenFont = IPadLiveMarkdownFontCache.cachedSystemFont(size: 0.01)
        var baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: theme.inkColor,
            .paragraphStyle: makeBaseParagraph(lineSpacing: theme.lineSpacing)
        ]
        if theme.bodyLetterSpacing != 0 {
            baseAttrs[.kern] = theme.bodyLetterSpacing * baseFont.pointSize
        }
        let nsText = textStorage.string as NSString

        if let previousDocument, let previousSelection, let previousThemeSignature, let themeSignature,
           previousThemeSignature == themeSignature,
           let changes = IPadLiveMarkdownIncrementalDiff.changedLines(
               oldDocument: previousDocument,
               oldSelection: previousSelection,
               oldIsFocused: previousIsFocused,
               newDocument: doc,
               newSelection: selection,
               newIsFocused: isFocused
           ) {
            lastRestyledLineCount?.pointee = changes.count
            guard !changes.isEmpty else { return doc }
            applyLineChanges(changes, to: textStorage, nsText: nsText, baseAttrs: baseAttrs, theme: theme, monoFont: monoFont, hiddenFont: hiddenFont)
            return doc
        }

        lastRestyledLineCount?.pointee = doc.lines.count
        textStorage.beginEditing()
        defer { textStorage.endEditing() }
        textStorage.setAttributes(baseAttrs, range: totalRange)
        applyFrontmatter(doc.frontmatter, to: textStorage, selection: selection, isFocused: isFocused, theme: theme, monoFont: monoFont, hiddenFont: hiddenFont)
        var activeCodeLanguage: String? = nil
        for line in doc.lines where line.kind != .frontmatter {
            let isActive = isFocused && line.isActive(selection: selection)
            applySingleLine(line, to: textStorage, nsText: nsText, activeCodeLanguage: &activeCodeLanguage, isActive: isActive, theme: theme, monoFont: monoFont, hiddenFont: hiddenFont)
        }
        return doc
    }

    private static func applyLineChanges(
        _ changes: [IPadLiveMarkdownIncrementalDiff.LineChange],
        to textStorage: NSTextStorage,
        nsText: NSString,
        baseAttrs: [NSAttributedString.Key: Any],
        theme: IPadLiveMarkdownTheme,
        monoFont: UIFont,
        hiddenFont: UIFont
    ) {
        textStorage.beginEditing()
        defer { textStorage.endEditing() }
        for entry in changes {
            textStorage.setAttributes(baseAttrs, range: entry.line.fullLineRange)
            var lineCodeLang = entry.codeLanguageBeforeLine
            applySingleLine(entry.line, to: textStorage, nsText: nsText, activeCodeLanguage: &lineCodeLang, isActive: entry.isActive, theme: theme, monoFont: monoFont, hiddenFont: hiddenFont)
        }
    }

    private static func applySingleLine(
        _ line: LeafspanLiveMarkdownLine,
        to textStorage: NSTextStorage,
        nsText: NSString,
        activeCodeLanguage: inout String?,
        isActive: Bool,
        theme: IPadLiveMarkdownTheme,
        monoFont: UIFont,
        hiddenFont: UIFont
    ) {
        applyLineStyle(line, to: textStorage, nsText: nsText, activeCodeLanguage: &activeCodeLanguage, isActive: isActive, theme: theme, monoFont: monoFont, hiddenFont: hiddenFont)
        let lineFontSize = fontSize(for: line.kind, theme: theme)
        let isHeadingLine: Bool = if case .heading = line.kind { true } else { false }
        for span in line.inlineSpans {
            IPadLiveMarkdownInlineStyler.applyInlineSpan(span, to: textStorage, isActiveLine: isActive, baseFontSize: lineFontSize, preserveBold: isHeadingLine, theme: theme, hiddenFont: hiddenFont, monoFont: monoFont)
        }
    }

    /// Incrementally restyles ONLY the lines whose active syntax-reveal state changed
    /// when the cursor/selection or focus moved without changing underlying text.
    /// Returns `true` if handled incrementally, or `false` if a full restyle is required.
    static func applySelectionChangeStyling(
        to textStorage: NSTextStorage,
        document doc: LeafspanLiveMarkdownDocument,
        oldSelection: NSRange,
        oldIsFocused: Bool,
        newSelection: NSRange,
        newIsFocused: Bool,
        theme: IPadLiveMarkdownTheme
    ) -> Bool {
        let totalLen = textStorage.length
        guard totalLen > 0 else { return true }
        if let fm = doc.frontmatter {
            let wasFmActive = oldIsFocused && LeafspanLiveMarkdownEngine.selectionIntersects(oldSelection, range: fm.range)
            let isFmActive = newIsFocused && LeafspanLiveMarkdownEngine.selectionIntersects(newSelection, range: fm.range)
            if wasFmActive != isFmActive { return false }
        }

        let nsText = textStorage.string as NSString
        var activeFenceRange: NSRange?
        var changedLines: [(line: LeafspanLiveMarkdownLine, isActive: Bool, codeLanguageBeforeLine: String?)] = []

        for line in doc.lines where line.kind != .frontmatter {
            let fenceRangeBefore = activeFenceRange
            if case .codeFence(let isOpening) = line.kind {
                if isOpening {
                    guard line.lineRange.location >= 0, NSMaxRange(line.lineRange) <= totalLen else { return false }
                    activeFenceRange = line.lineRange
                } else {
                    activeFenceRange = nil
                }
            }
            let wasActive = oldIsFocused && line.isActive(selection: oldSelection)
            let isActive = newIsFocused && line.isActive(selection: newSelection)
            if wasActive != isActive {
                guard NSMaxRange(line.fullLineRange) <= totalLen else { return false }
                let langBefore = fenceRangeBefore.map {
                    IPadLiveMarkdownCodeSyntaxStyler.parseFenceLanguage(from: nsText.substring(with: $0))
                }
                let codeLangForLine: String?
                if case .codeFence(let isOpening) = line.kind {
                    codeLangForLine = isOpening ? nil : (langBefore ?? "")
                } else {
                    codeLangForLine = langBefore
                }
                changedLines.append((line, isActive, codeLangForLine))
            }
        }

        guard !changedLines.isEmpty else { return true }

        let baseFont = IPadLiveMarkdownFontCache.makeFont(size: theme.bodyFontSize, design: theme.bodyDesign, weight: .regular, italic: false, fontName: theme.bodyFontName)
        let monoFont = IPadLiveMarkdownFontCache.cachedMonospacedFont(size: max(12, theme.bodyFontSize - 1.5), weight: .regular, fontName: theme.codeFontName)
        let hiddenFont = IPadLiveMarkdownFontCache.cachedSystemFont(size: 0.01)
        var baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: theme.inkColor,
            .paragraphStyle: makeBaseParagraph(lineSpacing: theme.lineSpacing)
        ]
        if theme.bodyLetterSpacing != 0 {
            baseAttrs[.kern] = theme.bodyLetterSpacing * baseFont.pointSize
        }

        textStorage.beginEditing()
        defer { textStorage.endEditing() }

        for entry in changedLines {
            textStorage.setAttributes(baseAttrs, range: entry.line.fullLineRange)
            var lineCodeLang = entry.codeLanguageBeforeLine
            applyLineStyle(
                entry.line,
                to: textStorage,
                nsText: nsText,
                activeCodeLanguage: &lineCodeLang,
                isActive: entry.isActive,
                theme: theme,
                monoFont: monoFont,
                hiddenFont: hiddenFont
            )
            let lineFontSize = fontSize(for: entry.line.kind, theme: theme)
            let isHeadingLine: Bool = if case .heading = entry.line.kind { true } else { false }
            for span in entry.line.inlineSpans {
                IPadLiveMarkdownInlineStyler.applyInlineSpan(
                    span,
                    to: textStorage,
                    isActiveLine: entry.isActive,
                    baseFontSize: lineFontSize,
                    preserveBold: isHeadingLine,
                    theme: theme,
                    hiddenFont: hiddenFont,
                    monoFont: monoFont
                )
            }
        }
        return true
    }

    private static func makeBaseParagraph(lineSpacing: CGFloat) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = lineSpacing
        p.paragraphSpacing = max(4, lineSpacing * 0.65)
        return p
    }

    private static func applyFrontmatter(
        _ fm: LeafspanLiveFrontmatterSummary?,
        to storage: NSTextStorage,
        selection: NSRange,
        isFocused: Bool,
        theme: IPadLiveMarkdownTheme,
        monoFont: UIFont,
        hiddenFont: UIFont
    ) {
        guard let fm else { return }
        if isFocused && LeafspanLiveMarkdownEngine.selectionIntersects(selection, range: fm.range) {
            storage.addAttributes([.font: monoFont, .foregroundColor: theme.syntaxRevealColor], range: fm.range)
        } else {
            let p = NSMutableParagraphStyle()
            p.minimumLineHeight = 0.01
            p.maximumLineHeight = 0.01
            p.lineSpacing = 0
            p.paragraphSpacing = 0
            p.paragraphSpacingBefore = 0
            storage.addAttributes([.font: hiddenFont, .foregroundColor: UIColor.clear, .paragraphStyle: p], range: fm.range)
        }
    }

    private static func indentLevel(for line: LeafspanLiveMarkdownLine, in nsText: NSString) -> Int {
        let raw = nsText.substring(with: line.lineRange)
        var spaces = 0
        for ch in raw {
            if ch == " " { spaces += 1 }
            else if ch == "\t" { spaces += 2 }
            else { break }
        }
        return min(6, spaces / 2)
    }

    private static func blockquoteDepth(for line: LeafspanLiveMarkdownLine, in nsText: NSString) -> Int {
        guard let prefix = line.syntaxPrefixRange else { return 1 }
        let raw = nsText.substring(with: prefix)
        return max(1, min(6, raw.filter { $0 == ">" }.count))
    }

    private static func fontSize(for kind: LeafspanLiveMarkdownLineKind, theme: IPadLiveMarkdownTheme) -> CGFloat {
        if case .heading(let level) = kind {
            let scale: CGFloat = switch level {
            case 1: theme.heading1Scale
            case 2: theme.heading2Scale
            case 3: theme.heading3Scale
            case 4: theme.heading4Scale
            case 5: theme.heading5Scale
            default: theme.heading6Scale
            }
            return (theme.bodyFontSize * scale).rounded()
        }
        return theme.bodyFontSize
    }

    private static func applyListStyle(
        _ line: LeafspanLiveMarkdownLine,
        nsText: NSString,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: IPadLiveMarkdownTheme,
        hiddenFont: UIFont
    ) {
        let levelInt = indentLevel(for: line, in: nsText)
        let level = CGFloat(levelInt)
        let isOrdered: Bool = if case .orderedList = line.kind { true } else { false }
        let p = NSMutableParagraphStyle()
        p.lineSpacing = theme.lineSpacing
        p.paragraphSpacing = max(3, theme.lineSpacing * 0.5)
        let extraChars = max(0, (line.syntaxPrefixRange?.length ?? 0) - 3)
        let orderedExtra: CGFloat = isOrdered ? CGFloat(extraChars) * 8 : 0
        let contentIndent = (isOrdered ? 28 + orderedExtra : 24) + level * 18
        p.firstLineHeadIndent = (!isActive && !isOrdered) ? contentIndent : (8 + level * 18)
        p.headIndent = contentIndent
        if !isActive, let prefix = line.syntaxPrefixRange, NSMaxRange(prefix) >= NSMaxRange(line.lineRange) {
            p.minimumLineHeight = IPadLiveMarkdownFontCache.makeFont(size: theme.bodyFontSize, design: theme.bodyDesign, weight: .regular, italic: false).lineHeight
        }
        storage.addAttribute(.paragraphStyle, value: p, range: line.lineRange)

        guard let prefix = line.syntaxPrefixRange else { return }
        if !isActive, prefix.location > line.lineRange.location {
            let indentRange = NSRange(location: line.lineRange.location, length: prefix.location - line.lineRange.location)
            storage.addAttributes([.font: hiddenFont, .foregroundColor: UIColor.clear], range: indentRange)
        }
        if isActive {
            storage.addAttribute(.foregroundColor, value: theme.syntaxRevealColor, range: prefix)
        } else if isOrdered {
            let markerColor = theme.listMarkerColor ?? theme.accentColor
            let numFont = IPadLiveMarkdownFontCache.cachedMonospacedDigitFont(size: theme.bodyFontSize, weight: .semibold)
            storage.addAttributes([
                .font: numFont,
                .foregroundColor: markerColor
            ], range: prefix)
        } else {
            let markerColor = theme.listMarkerColor ?? theme.accentColor
            storage.addAttributes([
                .font: hiddenFont,
                .foregroundColor: UIColor.clear,
                .leafspanIPadBulletMarker: IPadLiveMarkdownBulletMarker(level: levelInt, color: markerColor)
            ], range: prefix)
        }
    }

    private static func applyBlockquoteStyle(
        _ line: LeafspanLiveMarkdownLine,
        nsText: NSString,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: IPadLiveMarkdownTheme,
        hiddenFont: UIFont
    ) {
        let depthInt = blockquoteDepth(for: line, in: nsText)
        let depth = CGFloat(depthInt)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = theme.lineSpacing
        p.paragraphSpacing = max(4, theme.lineSpacing * 0.65)
        p.firstLineHeadIndent = 14 * depth
        p.headIndent = 14 * depth
        if !isActive, let prefix = line.syntaxPrefixRange, NSMaxRange(prefix) >= NSMaxRange(line.lineRange) {
            p.minimumLineHeight = IPadLiveMarkdownFontCache.makeFont(size: theme.bodyFontSize, design: theme.bodyDesign, weight: .regular, italic: false).lineHeight
        }
        let quoteFont = IPadLiveMarkdownFontCache.makeFont(
            size: theme.bodyFontSize,
            design: theme.bodyDesign,
            weight: .regular,
            italic: theme.blockquoteItalic
        )
        storage.addAttributes([
            .font: quoteFont,
            .paragraphStyle: p,
            .foregroundColor: theme.mutedInkColor
        ], range: line.lineRange)
        storage.addAttribute(
            .leafspanIPadBlockquoteBar,
            value: IPadLiveMarkdownBlockquoteBar(
                depth: depthInt,
                color: theme.blockquoteBorderColor,
                backgroundColor: theme.blockquoteBackgroundColor,
                cornerRadius: theme.blockquoteCornerRadius
            ),
            range: line.fullLineRange
        )
        hideOrRevealPrefix(line.syntaxPrefixRange, in: storage, isActive: isActive, revealColor: theme.syntaxRevealColor, hiddenFont: hiddenFont)
    }

    private static func applyCodeFenceStyle(
        _ line: LeafspanLiveMarkdownLine,
        nsText: NSString,
        activeCodeLanguage: inout String?,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: IPadLiveMarkdownTheme,
        monoFont: UIFont,
        hiddenFont: UIFont
    ) {
        let rawLine = nsText.substring(with: line.lineRange)
        let isOpeningFence = (activeCodeLanguage == nil)
        activeCodeLanguage = isOpeningFence ? IPadLiveMarkdownCodeSyntaxStyler.parseFenceLanguage(from: rawLine) : nil

        if isActive {
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: theme.syntaxRevealColor,
                .leafspanIPadCodeBlockBackground: theme.codeBackgroundColor
            ], range: line.fullLineRange)
        } else if isOpeningFence, let langRange = IPadLiveMarkdownCodeSyntaxStyler.fenceLanguageRange(in: rawLine, lineLocation: line.lineRange.location) {
            let badgeFont = IPadLiveMarkdownFontCache.cachedMonospacedFont(size: max(10, theme.bodyFontSize - 4), weight: .semibold)
            let p = NSMutableParagraphStyle()
            p.firstLineHeadIndent = 10
            p.headIndent = 10
            p.paragraphSpacingBefore = 6
            p.paragraphSpacing = 2
            storage.addAttributes([
                .font: hiddenFont,
                .foregroundColor: UIColor.clear,
                .leafspanIPadCodeBlockBackground: theme.codeBackgroundColor,
                .paragraphStyle: p
            ], range: line.fullLineRange)
            storage.addAttributes([
                .font: badgeFont,
                .foregroundColor: theme.mutedInkColor.withAlphaComponent(0.75)
            ], range: langRange)
        } else {
            let p = NSMutableParagraphStyle()
            p.minimumLineHeight = 0.01
            p.maximumLineHeight = 0.01
            p.lineSpacing = 0
            p.paragraphSpacing = isOpeningFence ? 2 : 6
            p.paragraphSpacingBefore = isOpeningFence ? 4 : 0
            storage.addAttributes([
                .font: hiddenFont,
                .foregroundColor: UIColor.clear,
                .paragraphStyle: p
            ], range: line.lineRange)
        }
    }

    private static func applyCodeBlockBodyStyle(
        _ line: LeafspanLiveMarkdownLine,
        nsText: NSString,
        activeCodeLanguage: String?,
        to storage: NSTextStorage,
        theme: IPadLiveMarkdownTheme,
        monoFont: UIFont
    ) {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = max(2, theme.lineSpacing * 0.45)
        p.firstLineHeadIndent = 10
        p.headIndent = 10
        storage.addAttributes([
            .font: monoFont,
            .foregroundColor: theme.codeTextColor,
            .leafspanIPadCodeBlockBackground: theme.codeBackgroundColor,
            .paragraphStyle: p
        ], range: line.fullLineRange)
        IPadLiveMarkdownCodeSyntaxStyler.applyCodeSyntaxHighlighting(
            in: storage,
            nsText: nsText,
            lineRange: line.lineRange,
            language: activeCodeLanguage ?? "",
            theme: theme
        )
    }

    private static func applyMathBlockBodyStyle(
        _ line: LeafspanLiveMarkdownLine,
        to storage: NSTextStorage,
        theme: IPadLiveMarkdownTheme
    ) {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = max(2, theme.lineSpacing * 0.5)
        p.firstLineHeadIndent = 12
        p.headIndent = 12
        let mathFont = IPadLiveMarkdownFontCache.makeBodyFont(size: theme.bodyFontSize, serif: true, bold: false, italic: true)
        storage.addAttributes([
            .font: mathFont,
            .foregroundColor: theme.accentColor,
            .backgroundColor: theme.codeBackgroundColor.withAlphaComponent(0.45),
            .paragraphStyle: p
        ], range: line.lineRange)
    }

    private static func applyLineStyle(
        _ line: LeafspanLiveMarkdownLine,
        to storage: NSTextStorage,
        nsText: NSString,
        activeCodeLanguage: inout String?,
        isActive: Bool,
        theme: IPadLiveMarkdownTheme,
        monoFont: UIFont,
        hiddenFont: UIFont
    ) {
        switch line.kind {
        case .frontmatter, .paragraph:
            break
        case .heading(let level):
            applyHeading(line, level: level, to: storage, isActive: isActive, theme: theme, hiddenFont: hiddenFont)
        case .taskItem(let checked, let checkboxRange):
            applyTaskItem(line, nsText: nsText, checked: checked, checkboxRange: checkboxRange, to: storage, isActive: isActive, theme: theme, monoFont: monoFont, hiddenFont: hiddenFont)
        case .bulletList, .orderedList:
            applyListStyle(line, nsText: nsText, to: storage, isActive: isActive, theme: theme, hiddenFont: hiddenFont)
        case .blockquote:
            applyBlockquoteStyle(line, nsText: nsText, to: storage, isActive: isActive, theme: theme, hiddenFont: hiddenFont)
        case .calloutHeader(let kind):
            applyCalloutHeaderStyle(line, kind: kind, to: storage, isActive: isActive, theme: theme, hiddenFont: hiddenFont)
        case .codeFence:
            applyCodeFenceStyle(
                line,
                nsText: nsText,
                activeCodeLanguage: &activeCodeLanguage,
                to: storage,
                isActive: isActive,
                theme: theme,
                monoFont: monoFont,
                hiddenFont: hiddenFont
            )
        case .codeBlockBody:
            applyCodeBlockBodyStyle(
                line,
                nsText: nsText,
                activeCodeLanguage: activeCodeLanguage,
                to: storage,
                theme: theme,
                monoFont: monoFont
            )
        case .mathBlockDelimiter:
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: isActive ? theme.syntaxRevealColor : theme.mutedInkColor.withAlphaComponent(0.32),
                .backgroundColor: theme.codeBackgroundColor.withAlphaComponent(0.55)
            ], range: line.lineRange)
        case .mathBlockBody:
            applyMathBlockBodyStyle(line, to: storage, theme: theme)
        case .tableRow(let isSeparator):
            let p = NSMutableParagraphStyle()
            p.lineSpacing = max(2, theme.lineSpacing * 0.4)
            p.paragraphSpacing = 2
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: (isSeparator && !isActive) ? theme.mutedInkColor.withAlphaComponent(0.35) : theme.inkColor,
                .backgroundColor: theme.codeBackgroundColor.withAlphaComponent(isSeparator ? 0.35 : 0.2),
                .paragraphStyle: p
            ], range: line.lineRange)
        case .horizontalRule:
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = 8
            p.paragraphSpacing = 8
            p.alignment = isActive ? .natural : .center
            var attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: isActive ? theme.syntaxRevealColor : UIColor.clear,
                .paragraphStyle: p
            ]
            if !isActive {
                attrs[.leafspanIPadHorizontalRule] = theme.horizontalRuleColor ?? theme.mutedInkColor.withAlphaComponent(0.38)
            }
            storage.addAttributes(attrs, range: line.lineRange)
        case .referenceDefinition:
            let refFont = IPadLiveMarkdownFontCache.cachedMonospacedFont(size: max(11, theme.bodyFontSize - 2.5), weight: .regular)
            storage.addAttributes([
                .font: refFont,
                .foregroundColor: isActive ? theme.syntaxRevealColor : theme.mutedInkColor.withAlphaComponent(0.50)
            ], range: line.lineRange)
        case .footnoteDefinition:
            applyFootnoteDefinitionStyle(line, to: storage, isActive: isActive, theme: theme)
        }
    }

    private static func applyFootnoteDefinitionStyle(
        _ line: LeafspanLiveMarkdownLine,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: IPadLiveMarkdownTheme
    ) {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = max(2, theme.lineSpacing * 0.65)
        p.paragraphSpacing = max(3, theme.lineSpacing * 0.45)
        p.firstLineHeadIndent = 6
        p.headIndent = 20
        let fnBodyFont = IPadLiveMarkdownFontCache.makeFont(size: max(11.5, theme.bodyFontSize - 1.5), design: theme.bodyDesign, weight: .regular, italic: false)
        storage.addAttributes([
            .font: fnBodyFont,
            .foregroundColor: theme.mutedInkColor,
            .paragraphStyle: p
        ], range: line.lineRange)
        if let prefix = line.syntaxPrefixRange {
            let fnTagFont = IPadLiveMarkdownFontCache.cachedMonospacedFont(size: max(11, theme.bodyFontSize - 2), weight: .semibold)
            storage.addAttributes([
                .font: fnTagFont,
                .foregroundColor: isActive ? theme.syntaxRevealColor : theme.accentColor
            ], range: prefix)
        }
    }

    private static let calloutTipColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemGreen
            : UIColor(red: 0.08, green: 0.48, blue: 0.23, alpha: 1)
    }
    private static let calloutImportantColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemPurple
            : UIColor(red: 0.43, green: 0.24, blue: 0.66, alpha: 1)
    }
    private static let calloutWarningColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemOrange
            : UIColor(red: 0.70, green: 0.37, blue: 0.00, alpha: 1)
    }
    private static let calloutCautionColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemRed
            : UIColor(red: 0.71, green: 0.14, blue: 0.09, alpha: 1)
    }

    private static func calloutTint(for kind: LeafspanCalloutKind, theme: IPadLiveMarkdownTheme) -> UIColor {
        switch kind {
        case .note: return theme.accentColor
        case .tip: return calloutTipColor
        case .important: return calloutImportantColor
        case .warning: return calloutWarningColor
        case .caution: return calloutCautionColor
        }
    }

    private static func applyCalloutHeaderStyle(
        _ line: LeafspanLiveMarkdownLine,
        kind: LeafspanCalloutKind,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: IPadLiveMarkdownTheme,
        hiddenFont: UIFont
    ) {
        let tint = calloutTint(for: kind, theme: theme)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 0
        p.paragraphSpacingBefore = 6
        p.paragraphSpacing = 4
        p.firstLineHeadIndent = 14
        p.headIndent = 14
        let headerFont = IPadLiveMarkdownFontCache.makeBodyFont(size: theme.bodyFontSize, serif: false, bold: true, italic: false)
        storage.addAttributes([
            .font: headerFont,
            .foregroundColor: tint,
            .backgroundColor: tint.withAlphaComponent(0.10),
            .paragraphStyle: p
        ], range: line.lineRange)
        if let prefix = line.syntaxPrefixRange {
            if isActive {
                storage.addAttribute(.foregroundColor, value: theme.syntaxRevealColor, range: prefix)
            } else {
                storage.addAttributes([.font: hiddenFont, .foregroundColor: UIColor.clear], range: prefix)
            }
        }
    }

    private static func applyHeading(
        _ line: LeafspanLiveMarkdownLine,
        level: Int,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: IPadLiveMarkdownTheme,
        hiddenFont: UIFont
    ) {
        let size = fontSize(for: .heading(level: level), theme: theme)
        let weight: UIFont.Weight = switch level {
        case 1: theme.heading1Weight
        case 2: theme.heading2Weight
        case 3: theme.heading3Weight
        default: .semibold
        }
        let font = IPadLiveMarkdownFontCache.makeFont(size: size, design: theme.headingDesign, weight: weight, italic: false, fontName: theme.headingFontName)
        let ruleStyle: IPadHeadingRuleStyle = switch level {
        case 1: theme.heading1RuleStyle
        case 2: theme.heading2RuleStyle
        default: .none
        }
        let hasAccentBar = ruleStyle == .accentBar
        let p = NSMutableParagraphStyle()
        p.lineSpacing = max(2, theme.lineSpacing * 0.6)
        p.paragraphSpacingBefore = level == 1 ? 10 : 8
        p.paragraphSpacing = ruleStyle == .underlined ? 9 : (hasAccentBar ? 7 : 6)
        if level == 1 && theme.heading1Alignment == .center && !isActive {
            p.alignment = .center
        }
        if hasAccentBar {
            p.firstLineHeadIndent = 10
            p.headIndent = 10
        }
        if !isActive, let prefix = line.syntaxPrefixRange, NSMaxRange(prefix) >= NSMaxRange(line.lineRange) {
            p.minimumLineHeight = font.lineHeight
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: theme.headingColor,
            .paragraphStyle: p
        ]
        if level <= 3, theme.headingLetterSpacing != 0 {
            attrs[.kern] = theme.headingLetterSpacing * font.pointSize
        }
        if ruleStyle != .none {
            let decoColor = ruleStyle == .accentBar
                ? theme.accentColor
                : (theme.headingRuleColor ?? theme.headingColor.withAlphaComponent(0.18))
            attrs[.leafspanIPadHeadingDecoration] = IPadLiveMarkdownHeadingDecoration(style: ruleStyle, color: decoColor)
        }
        storage.addAttributes(attrs, range: line.lineRange)
        if let prefix = line.syntaxPrefixRange {
            if isActive {
                storage.addAttributes([.font: font, .foregroundColor: theme.syntaxRevealColor], range: prefix)
            } else {
                storage.addAttributes([.font: hiddenFont, .foregroundColor: UIColor.clear], range: prefix)
            }
        }
    }

    private static func applyTaskItem(
        _ line: LeafspanLiveMarkdownLine,
        nsText: NSString,
        checked: Bool,
        checkboxRange: NSRange,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: IPadLiveMarkdownTheme,
        monoFont: UIFont,
        hiddenFont: UIFont
    ) {
        let level = CGFloat(indentLevel(for: line, in: nsText))
        let p = NSMutableParagraphStyle()
        p.lineSpacing = theme.lineSpacing
        p.paragraphSpacing = max(3, theme.lineSpacing * 0.5)
        p.firstLineHeadIndent = 8 + level * 18
        p.headIndent = 28 + level * 18
        storage.addAttribute(.paragraphStyle, value: p, range: line.lineRange)
        if !isActive, let prefix = line.syntaxPrefixRange, prefix.location > line.lineRange.location {
            let indentRange = NSRange(location: line.lineRange.location, length: prefix.location - line.lineRange.location)
            storage.addAttributes([.font: hiddenFont, .foregroundColor: UIColor.clear], range: indentRange)
        }
        hideOrRevealPrefix(line.syntaxPrefixRange, in: storage, isActive: isActive, revealColor: theme.syntaxRevealColor, hiddenFont: hiddenFont)
        if isActive {
            storage.addAttributes([.font: monoFont, .foregroundColor: checked ? theme.accentColor : theme.mutedInkColor], range: checkboxRange)
        } else {
            storage.addAttributes([
                .font: monoFont,
                .foregroundColor: UIColor.clear,
                .leafspanIPadTaskCheckbox: IPadLiveMarkdownTaskCheckbox(
                    checked: checked,
                    accentColor: theme.accentColor,
                    mutedColor: theme.mutedInkColor
                )
            ], range: checkboxRange)
        }
        if checked {
            var bodyStart = NSMaxRange(checkboxRange)
            let lineEnd = NSMaxRange(line.lineRange)
            while bodyStart < lineEnd {
                let ch = nsText.character(at: bodyStart)
                if ch == 32 || ch == 9 { // space or tab
                    bodyStart += 1
                } else {
                    break
                }
            }
            let bodyLen = lineEnd - bodyStart
            if bodyLen > 0 {
                storage.addAttributes([
                    .foregroundColor: theme.mutedInkColor,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue
                ], range: NSRange(location: bodyStart, length: bodyLen))
            }
        }
    }

    static func linkAttributes(
        forURLString urlString: String,
        theme: IPadLiveMarkdownTheme
    ) -> [NSAttributedString.Key: Any] {
        IPadLiveMarkdownInlineStyler.linkAttributes(forURLString: urlString, theme: theme)
    }

    private static func hideOrRevealPrefix(
        _ prefix: NSRange?,
        in storage: NSTextStorage,
        isActive: Bool,
        revealColor: UIColor,
        hiddenFont: UIFont
    ) {
        guard let prefix else { return }
        if isActive {
            storage.addAttribute(.foregroundColor, value: revealColor, range: prefix)
        } else {
            storage.addAttributes([.font: hiddenFont, .foregroundColor: UIColor.clear], range: prefix)
        }
    }
}

private enum IPadLiveMarkdownInlineStyler {
    static func applyInlineSpan(
        _ span: LeafspanLiveMarkdownInlineSpan,
        to storage: NSTextStorage,
        isActiveLine: Bool,
        baseFontSize: CGFloat,
        preserveBold: Bool,
        theme: IPadLiveMarkdownTheme,
        hiddenFont: UIFont,
        monoFont: UIFont
    ) {
        let spanMonoFont = baseFontSize > theme.bodyFontSize
            ? IPadLiveMarkdownFontCache.cachedMonospacedFont(size: max(12, baseFontSize - 1.5), weight: preserveBold ? .semibold : .regular)
            : monoFont
        func styleMarker(_ range: NSRange) {
            if isActiveLine {
                storage.addAttributes([.font: spanMonoFont, .foregroundColor: theme.syntaxRevealColor], range: range)
            } else {
                storage.addAttributes([.font: hiddenFont, .foregroundColor: UIColor.clear], range: range)
            }
        }

        switch span {
        case .bold(let content, let lead, let trail):
            IPadLiveMarkdownFontCache.applyFontTrait(.traitBold, to: content, in: storage, baseFontSize: baseFontSize, preserveBold: preserveBold, theme: theme)
            styleMarker(lead); styleMarker(trail)
        case .italic(let content, let lead, let trail):
            IPadLiveMarkdownFontCache.applyFontTrait(.traitItalic, to: content, in: storage, baseFontSize: baseFontSize, preserveBold: preserveBold, theme: theme)
            styleMarker(lead); styleMarker(trail)
        case .boldItalic(let content, let lead, let trail):
            let biDesign = preserveBold ? theme.headingDesign : theme.bodyDesign
            let biWeight: UIFont.Weight = preserveBold && theme.headingWeight == .bold ? .bold : .semibold
            storage.addAttribute(.font, value: IPadLiveMarkdownFontCache.makeFont(size: baseFontSize, design: biDesign, weight: biWeight, italic: true), range: content)
            styleMarker(lead); styleMarker(trail)
        case .strikethrough(let content, let lead, let trail):
            storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: theme.mutedInkColor], range: content)
            styleMarker(lead); styleMarker(trail)
        case .highlight(let content, let lead, let trail):
            storage.addAttribute(.backgroundColor, value: theme.highlightBackgroundColor, range: content)
            styleMarker(lead); styleMarker(trail)
        case .inlineCode(let content, let lead, let trail):
            var codeAttrs: [NSAttributedString.Key: Any] = [
                .font: spanMonoFont,
                .foregroundColor: theme.codeTextColor,
                .leafspanIPadInlineCodeBackground: theme.codeBackgroundColor
            ]
            if let borderColor = theme.inlineCodeBorderColor {
                codeAttrs[.leafspanIPadInlineCodeBorder] = borderColor
            }
            storage.addAttributes(codeAttrs, range: content)
            styleMarker(lead); styleMarker(trail)
        case .inlineMath(let content, let lead, let trail):
            let mathFont = IPadLiveMarkdownFontCache.makeBodyFont(size: baseFontSize, serif: true, bold: preserveBold, italic: true)
            storage.addAttributes([
                .font: mathFont,
                .foregroundColor: theme.inkColor,
                .leafspanIPadInlineCodeBackground: theme.codeBackgroundColor.withAlphaComponent(0.28)
            ], range: content)
            styleMarker(lead); styleMarker(trail)
        case .image(let alt, _, let lead, let trail):
            if alt.length > 0 {
                storage.addAttributes([
                    .foregroundColor: theme.accentColor,
                    .backgroundColor: theme.accentColor.withAlphaComponent(0.10),
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ], range: alt)
                styleMarker(lead); styleMarker(trail)
            } else {
                storage.addAttributes([.font: monoFont, .foregroundColor: theme.accentColor], range: lead)
                storage.addAttributes([.font: monoFont, .foregroundColor: isActiveLine ? theme.syntaxRevealColor : theme.mutedInkColor], range: trail)
            }
        case .link(let label, let urlString, let lead, let trail):
            var attrs = linkAttributes(forURLString: urlString, theme: theme)
            if let url = LeafspanWikiLinkCodec.linkURL(for: urlString) {
                attrs[.link] = url
            }
            storage.addAttributes(attrs, range: label)
            styleMarker(lead); styleMarker(trail)
        case .wikiLink(let label, let target, let lead, let trail):
            var attrs = linkAttributes(forURLString: target, theme: theme)
            if let url = LeafspanWikiLinkCodec.wikiLinkURL(for: target) {
                attrs[.link] = url
            }
            storage.addAttributes(attrs, range: label)
            styleMarker(lead); styleMarker(trail)
        case .footnoteReference(let label, let lead, let trail):
            let fnFont = IPadLiveMarkdownFontCache.cachedSystemFont(size: max(10, baseFontSize - 4), weight: .semibold)
            storage.addAttributes([
                .font: fnFont,
                .foregroundColor: theme.accentColor,
                .baselineOffset: 4
            ], range: label)
            styleMarker(lead); styleMarker(trail)
        }
    }

    static func linkAttributes(
        forURLString urlString: String,
        theme: IPadLiveMarkdownTheme
    ) -> [NSAttributedString.Key: Any] {
        switch LeafspanLinkKind.classify(urlString: urlString) {
        case .externalWeb:
            var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: theme.linkColor]
            switch theme.linkUnderlinePolicy {
            case .always:
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            case .subtle:
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attrs[.underlineColor] = theme.linkColor.withAlphaComponent(0.32)
            case .none, .hoverOnly:
                break
            }
            return attrs
        case .sameDocumentAnchor:
            var attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: theme.accentColor.withAlphaComponent(0.9)
            ]
            if theme.linkUnderlinePolicy.showsInternalUnderline {
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue
            }
            return attrs
        case .internalWorkspace:
            var attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: theme.accentColor,
                .leafspanIPadInlineCodeBackground: theme.accentColor.withAlphaComponent(0.08)
            ]
            if theme.linkUnderlinePolicy.showsInternalUnderline {
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDash.rawValue
            }
            return attrs
        }
    }
}
