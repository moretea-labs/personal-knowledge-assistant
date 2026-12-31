import AppKit
import LeafspanShared

extension NSAttributedString.Key {
    static let leafspanCodeBlockBackground = NSAttributedString.Key("leafspan.liveMarkdown.codeBlockBackground")
    static let leafspanCodeBlockCornerRadius = NSAttributedString.Key("leafspan.liveMarkdown.codeBlockCornerRadius")
    static let leafspanInlineCodeBackground = NSAttributedString.Key("leafspan.liveMarkdown.inlineCodeBackground")
    static let leafspanInlineCodeBorder = NSAttributedString.Key("leafspan.liveMarkdown.inlineCodeBorder")
    static let leafspanBulletMarker = NSAttributedString.Key("leafspan.liveMarkdown.bulletMarker")
    static let leafspanTaskCheckbox = NSAttributedString.Key("leafspan.liveMarkdown.taskCheckbox")
    static let leafspanBlockquoteBar = NSAttributedString.Key("leafspan.liveMarkdown.blockquoteBar")
    static let leafspanHorizontalRule = NSAttributedString.Key("leafspan.liveMarkdown.horizontalRule")
    static let leafspanHeadingDecoration = NSAttributedString.Key("leafspan.liveMarkdown.headingDecoration")
}

final class LiveMarkdownHeadingDecoration: NSObject {
    let style: ReadingHeadingStyle
    let color: NSColor

    init(style: ReadingHeadingStyle, color: NSColor) {
        self.style = style
        self.color = color
    }
}

final class LiveMarkdownBulletMarker: NSObject {
    let level: Int
    let color: NSColor

    init(level: Int, color: NSColor) {
        self.level = level
        self.color = color
    }
}

final class LiveMarkdownTaskCheckbox: NSObject {
    let checked: Bool
    let accentColor: NSColor
    let mutedColor: NSColor

    init(checked: Bool, accentColor: NSColor, mutedColor: NSColor) {
        self.checked = checked
        self.accentColor = accentColor
        self.mutedColor = mutedColor
    }
}

final class LiveMarkdownBlockquoteBar: NSObject {
    let depth: Int
    let color: NSColor
    let backgroundColor: NSColor?
    let width: CGFloat
    let cornerRadius: CGFloat
    let inset: CGFloat

    init(depth: Int, color: NSColor, backgroundColor: NSColor? = nil, width: CGFloat = 3, cornerRadius: CGFloat = 7, inset: CGFloat = 14) {
        self.depth = depth
        self.color = color
        self.backgroundColor = backgroundColor
        self.width = width
        self.cornerRadius = cornerRadius
        self.inset = inset
    }
}

struct LeafspanLiveMarkdownTheme {
    let bodyFontSize: CGFloat
    let lineSpacing: CGFloat
    let paragraphSpacing: CGFloat
    let useSerifFont: Bool
    let bodyDesign: NSFontDescriptor.SystemDesign
    let headingDesign: NSFontDescriptor.SystemDesign
    let bodyFontName: String?
    let headingFontName: String?
    let codeFontName: String?
    let headingLetterSpacing: CGFloat
    let bodyLetterSpacing: CGFloat
    let inkColor: NSColor
    let mutedInkColor: NSColor
    let syntaxRevealColor: NSColor
    let accentColor: NSColor
    let linkColor: NSColor
    let codeBackgroundColor: NSColor
    let codeTextColor: NSColor
    let inlineCodeColor: NSColor?
    let inlineCodeBorderColor: NSColor?
    let inlineCodeScale: CGFloat
    let codeBlockScale: CGFloat
    let codePadding: CGFloat
    let codeCorner: CGFloat
    let horizontalRuleColor: NSColor?
    let highlightBackgroundColor: NSColor

    let headingUseSerifFont: Bool
    let heading1Scale: CGFloat
    let heading2Scale: CGFloat
    let heading3Scale: CGFloat
    let heading4Scale: CGFloat
    let heading5Scale: CGFloat
    let heading6Scale: CGFloat
    let headingWeight: NSFont.Weight
    let heading1Weight: NSFont.Weight
    let heading2Weight: NSFont.Weight
    let heading3Weight: NSFont.Weight
    let headingColor: NSColor?
    let headingRuleColor: NSColor?
    let headingSpacingBeforeH1: CGFloat
    let headingSpacingBeforeH2: CGFloat
    let headingSpacingAfter: CGFloat
    let heading1Alignment: ReadingHeadingAlignment
    let heading1RuleStyle: ReadingHeadingStyle
    let heading2RuleStyle: ReadingHeadingStyle
    let blockquoteBackgroundColor: NSColor?
    let blockquoteBorderColor: NSColor?
    let blockquoteTextColor: NSColor
    let blockquoteRuleWidth: CGFloat
    let blockquoteCornerRadius: CGFloat
    let blockquoteItalic: Bool
    let blockquoteInset: CGFloat
    let listSpacing: CGFloat
    let listMarkerColor: NSColor?
    let linkUnderlinePolicy: NotesLinkUnderlinePolicy
    let calmInternalLinks: Bool

    init(
        bodyFontSize: CGFloat,
        lineSpacing: CGFloat,
        paragraphSpacing: CGFloat? = nil,
        useSerifFont: Bool,
        inkColor: NSColor,
        mutedInkColor: NSColor,
        syntaxRevealColor: NSColor,
        accentColor: NSColor,
        linkColor: NSColor,
        codeBackgroundColor: NSColor,
        codeTextColor: NSColor,
        highlightBackgroundColor: NSColor,
        bodyDesign: NSFontDescriptor.SystemDesign? = nil, headingDesign: NSFontDescriptor.SystemDesign? = nil,
        bodyFontName: String? = nil, headingFontName: String? = nil, codeFontName: String? = nil,
        headingLetterSpacing: CGFloat = 0, bodyLetterSpacing: CGFloat = 0,
        inlineCodeColor: NSColor? = nil, inlineCodeBorderColor: NSColor? = nil, horizontalRuleColor: NSColor? = nil,
        inlineCodeScale: CGFloat = 0.9, codeBlockScale: CGFloat = 0.88, codePadding: CGFloat = 12, codeCorner: CGFloat = 8,
        headingUseSerifFont: Bool? = nil,
        heading1Scale: CGFloat = 1.65, heading2Scale: CGFloat = 1.38, heading3Scale: CGFloat = 1.20,
        heading4Scale: CGFloat = 1.08, heading5Scale: CGFloat = 1.02, heading6Scale: CGFloat = 1.00,
        headingWeight: NSFont.Weight = .bold, heading1Weight: NSFont.Weight? = nil,
        heading2Weight: NSFont.Weight? = nil, heading3Weight: NSFont.Weight? = nil,
        headingColor: NSColor? = nil, headingRuleColor: NSColor? = nil,
        headingSpacingBeforeH1: CGFloat = 10, headingSpacingBeforeH2: CGFloat = 8, headingSpacingAfter: CGFloat = 6,
        heading1Alignment: ReadingHeadingAlignment = .leading,
        heading1RuleStyle: ReadingHeadingStyle = .none, heading2RuleStyle: ReadingHeadingStyle = .none,
        blockquoteBackgroundColor: NSColor? = nil, blockquoteBorderColor: NSColor? = nil, blockquoteTextColor: NSColor? = nil,
        blockquoteRuleWidth: CGFloat = 3, blockquoteCornerRadius: CGFloat = 7, blockquoteItalic: Bool = false, blockquoteInset: CGFloat = 14, listSpacing: CGFloat = 0.25,
        listMarkerColor: NSColor? = nil, linkUnderlinePolicy: NotesLinkUnderlinePolicy? = nil, calmInternalLinks: Bool = false
    ) {
        let resolvedBodyDesign = bodyDesign ?? (useSerifFont ? .serif : .default)
        let resolvedHeadingUseSerif = headingUseSerifFont ?? useSerifFont
        self.bodyFontSize = bodyFontSize
        self.lineSpacing = lineSpacing
        self.paragraphSpacing = paragraphSpacing ?? max(4, lineSpacing * 0.65)
        self.useSerifFont = useSerifFont || resolvedBodyDesign == .serif
        self.bodyDesign = resolvedBodyDesign
        self.headingDesign = headingDesign ?? (resolvedHeadingUseSerif ? .serif : resolvedBodyDesign)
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
        self.inlineCodeColor = inlineCodeColor
        self.inlineCodeBorderColor = inlineCodeBorderColor
        self.inlineCodeScale = inlineCodeScale
        self.codeBlockScale = codeBlockScale
        self.codePadding = codePadding
        self.codeCorner = codeCorner
        self.horizontalRuleColor = horizontalRuleColor
        self.highlightBackgroundColor = highlightBackgroundColor
        self.headingUseSerifFont = resolvedHeadingUseSerif || self.headingDesign == .serif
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
        self.headingColor = headingColor
        self.headingRuleColor = headingRuleColor
        self.headingSpacingBeforeH1 = headingSpacingBeforeH1
        self.headingSpacingBeforeH2 = headingSpacingBeforeH2
        self.headingSpacingAfter = headingSpacingAfter
        self.heading1Alignment = heading1Alignment
        self.heading1RuleStyle = heading1RuleStyle
        self.heading2RuleStyle = heading2RuleStyle
        self.blockquoteBackgroundColor = blockquoteBackgroundColor
        self.blockquoteBorderColor = blockquoteBorderColor
        self.blockquoteTextColor = blockquoteTextColor ?? mutedInkColor
        self.blockquoteRuleWidth = blockquoteRuleWidth; self.blockquoteCornerRadius = blockquoteCornerRadius
        self.blockquoteItalic = blockquoteItalic; self.blockquoteInset = blockquoteInset; self.listSpacing = listSpacing
        self.listMarkerColor = listMarkerColor
        let resolvedPolicy = linkUnderlinePolicy ?? (calmInternalLinks ? .subtle : .always)
        self.linkUnderlinePolicy = resolvedPolicy
        self.calmInternalLinks = !resolvedPolicy.showsInternalUnderline
    }
}

struct LiveMarkdownFencedCodeBlock: Equatable {
    let fullRange: NSRange
    let codeBody: String
    let language: String
}

struct LiveMarkdownDecorationFlags: OptionSet {
    let rawValue: UInt8

    static let codeBlockCards   = LiveMarkdownDecorationFlags(rawValue: 1 << 0)
    static let inlineCodePills  = LiveMarkdownDecorationFlags(rawValue: 1 << 1)
    static let blockquoteBars   = LiveMarkdownDecorationFlags(rawValue: 1 << 2)
    static let horizontalRules  = LiveMarkdownDecorationFlags(rawValue: 1 << 3)
    static let bulletMarkers    = LiveMarkdownDecorationFlags(rawValue: 1 << 4)
    static let taskCheckboxes     = LiveMarkdownDecorationFlags(rawValue: 1 << 5)
    static let headingDecorations = LiveMarkdownDecorationFlags(rawValue: 1 << 6)

    static let all: LiveMarkdownDecorationFlags = [
        .codeBlockCards, .inlineCodePills, .blockquoteBars,
        .horizontalRules, .bulletMarkers, .taskCheckboxes, .headingDecorations
    ]
}

struct MacLiveMarkdownStylingResult {
    let document: LeafspanLiveMarkdownDocument
    let fencedCodeBlocks: [LiveMarkdownFencedCodeBlock]
    let presentDecorations: LiveMarkdownDecorationFlags
}

enum LiveMarkdownCodeBlockExtractor {
    /// Extracts fenced code blocks from live Markdown source along with their clean
    /// code body (excluding opening and closing fence lines) for one-click copying.
    static func extract(from source: String) -> [LiveMarkdownFencedCodeBlock] {
        let ns = source as NSString
        guard ns.length > 0, (source.contains("```") || source.contains("~~~")) else { return [] }
        let doc = LeafspanLiveMarkdownEngine.parse(source)
        return extract(from: doc, nsText: ns)
    }

    static func extract(from doc: LeafspanLiveMarkdownDocument, nsText: NSString) -> [LiveMarkdownFencedCodeBlock] {
        guard nsText.length > 0 else { return [] }
        var results: [LiveMarkdownFencedCodeBlock] = []
        var openStart: Int?
        var openLanguage = ""
        var bodyLines: [String] = []

        for line in doc.lines {
            switch line.kind {
            case .codeFence(let isOpening):
                if isOpening {
                    openStart = line.fullLineRange.location
                    let raw = nsText.substring(with: line.lineRange).trimmingCharacters(in: .whitespacesAndNewlines)
                    let stripped = raw.drop(while: { $0 == "`" || $0 == "~" })
                    openLanguage = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
                        .split(whereSeparator: { $0.isWhitespace })
                        .first
                        .map { String($0).lowercased() } ?? ""
                    bodyLines.removeAll(keepingCapacity: true)
                } else if let start = openStart {
                    let end = NSMaxRange(line.fullLineRange)
                    let fullRange = NSRange(location: start, length: max(0, end - start))
                    results.append(LiveMarkdownFencedCodeBlock(
                        fullRange: fullRange,
                        codeBody: bodyLines.joined(separator: "\n"),
                        language: openLanguage
                    ))
                    openStart = nil
                    openLanguage = ""
                    bodyLines.removeAll(keepingCapacity: true)
                }
            case .codeBlockBody:
                if openStart != nil {
                    bodyLines.append(nsText.substring(with: line.lineRange))
                }
            default:
                break
            }
        }
        return results
    }
}

enum MacLiveMarkdownInlineStyler {
    static func applyInlineSpan(
        _ span: LeafspanLiveMarkdownInlineSpan,
        to storage: NSTextStorage,
        isActiveLine: Bool,
        baseFontSize: CGFloat,
        preserveBold: Bool,
        fontDesign: NSFontDescriptor.SystemDesign? = nil,
        baseWeight: NSFont.Weight = .regular,
        baseItalic: Bool = false,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont,
        monoFont: NSFont
    ) {
        let resolvedDesign = fontDesign ?? theme.bodyDesign
        let resolvedFontName = preserveBold ? theme.headingFontName : theme.bodyFontName
        let spanMonoFont = baseFontSize > theme.bodyFontSize
            ? MacLiveMarkdownStyler.cachedMonoFont(size: max(12, baseFontSize - 1.5), weight: preserveBold ? .semibold : .regular, fontName: theme.codeFontName)
            : monoFont
        func styleMarker(_ range: NSRange) {
            if isActiveLine {
                storage.addAttributes([.font: spanMonoFont, .foregroundColor: theme.syntaxRevealColor], range: range)
            } else {
                storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear], range: range)
            }
        }

        switch span {
        case .bold(let content, let lead, let trail):
            applyFontTrait(.boldFontMask, to: content, in: storage, baseFontSize: baseFontSize, preserveBold: preserveBold, fontDesign: resolvedDesign, fontName: resolvedFontName, baseWeight: baseWeight, baseItalic: baseItalic)
            styleMarker(lead); styleMarker(trail)
        case .italic(let content, let lead, let trail):
            applyFontTrait(.italicFontMask, to: content, in: storage, baseFontSize: baseFontSize, preserveBold: preserveBold, fontDesign: resolvedDesign, fontName: resolvedFontName, baseWeight: baseWeight, baseItalic: baseItalic)
            styleMarker(lead); styleMarker(trail)
        case .boldItalic(let content, let lead, let trail):
            let resolvedWeight: NSFont.Weight = preserveBold ? .bold : .semibold
            storage.addAttribute(.font, value: LiveMarkdownFontCache.font(size: baseFontSize, design: resolvedDesign, weight: resolvedWeight, italic: true, fontName: resolvedFontName), range: content)
            styleMarker(lead); styleMarker(trail)
        case .strikethrough(let content, let lead, let trail):
            storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: theme.mutedInkColor], range: content)
            styleMarker(lead); styleMarker(trail)
        case .highlight(let content, let lead, let trail):
            storage.addAttribute(.backgroundColor, value: theme.highlightBackgroundColor, range: content)
            styleMarker(lead); styleMarker(trail)
        case .inlineCode(let content, let lead, let trail):
            applyInlineCodeSpan(
                content: content,
                baseFontSize: baseFontSize,
                preserveBold: preserveBold,
                theme: theme,
                in: storage
            )
            styleMarker(lead); styleMarker(trail)
        case .inlineMath(let content, let lead, let trail):
            let mathFont = LiveMarkdownFontCache.bodyFont(size: baseFontSize, serif: true, bold: preserveBold, italic: true)
            storage.addAttributes([.font: mathFont, .foregroundColor: theme.inkColor, .leafspanInlineCodeBackground: theme.codeBackgroundColor.withAlphaComponent(0.28)], range: content)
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
            storage.addAttributes(LiveMarkdownLinkStyleHelper.attributes(forURLString: urlString, theme: theme), range: label)
            styleMarker(lead); styleMarker(trail)
        case .wikiLink(let label, let target, let lead, let trail):
            storage.addAttributes(LiveMarkdownLinkStyleHelper.wikiLinkAttributes(forTarget: target, theme: theme), range: label)
            styleMarker(lead); styleMarker(trail)
        case .footnoteReference(let label, let lead, let trail):
            let fnFont = NSFont.systemFont(ofSize: max(10, baseFontSize - 4), weight: .semibold)
            storage.addAttributes([
                .font: fnFont,
                .foregroundColor: theme.accentColor,
                .baselineOffset: 4
            ], range: label)
            styleMarker(lead); styleMarker(trail)
        }
    }

    private static func applyInlineCodeSpan(
        content: NSRange,
        baseFontSize: CGFloat,
        preserveBold: Bool,
        theme: LeafspanLiveMarkdownTheme,
        in storage: NSTextStorage
    ) {
        let inlineCodeFont = MacLiveMarkdownStyler.cachedMonoFont(
            size: max(10, (baseFontSize * theme.inlineCodeScale).rounded()),
            weight: preserveBold ? .semibold : .regular,
            fontName: theme.codeFontName
        )
        var codeAttrs: [NSAttributedString.Key: Any] = [
            .font: inlineCodeFont,
            .foregroundColor: theme.inlineCodeColor ?? theme.codeTextColor,
            .leafspanInlineCodeBackground: theme.codeBackgroundColor
        ]
        if let borderColor = theme.inlineCodeBorderColor {
            codeAttrs[.leafspanInlineCodeBorder] = borderColor
        }
        if theme.bodyLetterSpacing != 0 {
            codeAttrs[.kern] = 0 as CGFloat
        }
        storage.addAttributes(codeAttrs, range: content)
    }

    static func parseFenceLanguage(from rawLine: String) -> String {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.drop(while: { $0 == "`" || $0 == "~" })
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .first
            .map { String($0).lowercased() } ?? ""
    }

    static func fenceLanguageRange(in rawLine: String, lineLocation: Int) -> NSRange? {
        let ns = rawLine as NSString
        var idx = 0
        while idx < ns.length {
            let ch = ns.character(at: idx)
            if ch == 32 || ch == 9 || ch == 96 || ch == 126 { idx += 1 } else { break }
        }
        var end = ns.length
        while end > idx {
            let ch = ns.character(at: end - 1)
            if ch == 32 || ch == 9 || ch == 10 || ch == 13 { end -= 1 } else { break }
        }
        guard end > idx else { return nil }
        return NSRange(location: lineLocation + idx, length: end - idx)
    }

    private static func applyFontTrait(
        _ trait: NSFontTraitMask,
        to content: NSRange,
        in storage: NSTextStorage,
        baseFontSize: CGFloat,
        preserveBold: Bool,
        fontDesign: NSFontDescriptor.SystemDesign,
        fontName: String? = nil,
        baseWeight: NSFont.Weight,
        baseItalic: Bool
    ) {
        guard content.location >= 0, content.length > 0, NSMaxRange(content) <= storage.length else { return }
        let unstyledWeight: NSFont.Weight = preserveBold ? (baseWeight == .regular ? .semibold : baseWeight) : baseWeight
        let unstyledFont = LiveMarkdownFontCache.font(
            size: baseFontSize,
            design: fontDesign,
            weight: unstyledWeight,
            italic: baseItalic,
            fontName: fontName
        )
        let boldTargetWeight: NSFont.Weight = unstyledWeight == .bold ? .bold : .semibold
        var effective = NSRange(location: 0, length: 0)
        if let firstFont = storage.attribute(.font, at: content.location, longestEffectiveRange: &effective, in: content) as? NSFont,
           effective == content,
           firstFont === unstyledFont {
            let resolved = LiveMarkdownFontCache.font(
                size: baseFontSize,
                design: fontDesign,
                weight: (preserveBold || trait == .boldFontMask) ? boldTargetWeight : unstyledWeight,
                italic: baseItalic || trait == .italicFontMask,
                fontName: fontName
            )
            storage.addAttribute(.font, value: resolved, range: content)
            return
        }
        var updates: [(NSRange, Bool, Bool)] = []
        storage.enumerateAttribute(.font, in: content, options: []) { value, subrange, _ in
            if let currentFont = value as? NSFont, currentFont === unstyledFont {
                updates.append((subrange, preserveBold || trait == .boldFontMask, baseItalic || trait == .italicFontMask))
                return
            }
            let traits = (value as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
            let bold = preserveBold || trait == .boldFontMask || traits.contains(.boldFontMask)
            let italic = baseItalic || trait == .italicFontMask || traits.contains(.italicFontMask)
            updates.append((subrange, bold, italic))
        }
        for (subrange, bold, italic) in updates {
            storage.addAttribute(
                .font,
                value: LiveMarkdownFontCache.font(
                    size: baseFontSize,
                    design: fontDesign,
                    weight: bold ? boldTargetWeight : unstyledWeight,
                    italic: italic,
                    fontName: fontName
                ),
                range: subrange
            )
        }
    }
}

enum MacLiveMarkdownBlockStyler {
    static func applyFootnoteDefinitionStyle(
        _ line: LeafspanLiveMarkdownLine,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme
    ) {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = max(2, theme.lineSpacing * 0.65)
        p.paragraphSpacing = max(3, theme.lineSpacing * 0.45)
        p.firstLineHeadIndent = 6
        p.headIndent = 20
        let fnBodyFont = LiveMarkdownFontCache.font(
            size: max(11.5, theme.bodyFontSize - 1.5),
            design: theme.bodyDesign,
            weight: .regular,
            italic: false,
            fontName: theme.bodyFontName
        )
        storage.addAttributes([
            .font: fnBodyFont,
            .foregroundColor: theme.mutedInkColor,
            .paragraphStyle: p
        ], range: line.lineRange)
        if let prefix = line.syntaxPrefixRange {
            let fnTagFont = NSFont.monospacedSystemFont(ofSize: max(11, theme.bodyFontSize - 2), weight: .semibold)
            storage.addAttributes([
                .font: fnTagFont,
                .foregroundColor: isActive ? theme.syntaxRevealColor : theme.accentColor
            ], range: prefix)
        }
    }

    private static let calloutTipColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemGreen
            : NSColor(calibratedRed: 0.08, green: 0.48, blue: 0.23, alpha: 1)
    }
    private static let calloutImportantColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemPurple
            : NSColor(calibratedRed: 0.43, green: 0.24, blue: 0.66, alpha: 1)
    }
    private static let calloutWarningColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemOrange
            : NSColor(calibratedRed: 0.70, green: 0.37, blue: 0.00, alpha: 1)
    }
    private static let calloutCautionColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.systemRed
            : NSColor(calibratedRed: 0.71, green: 0.14, blue: 0.09, alpha: 1)
    }

    private static func calloutTint(for kind: LeafspanCalloutKind, theme: LeafspanLiveMarkdownTheme) -> NSColor {
        switch kind {
        case .note: return theme.accentColor
        case .tip: return calloutTipColor
        case .important: return calloutImportantColor
        case .warning: return calloutWarningColor
        case .caution: return calloutCautionColor
        }
    }

    static func applyCalloutHeaderStyle(
        _ line: LeafspanLiveMarkdownLine,
        kind: LeafspanCalloutKind,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont
    ) {
        let tint = calloutTint(for: kind, theme: theme)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 0
        p.paragraphSpacingBefore = 6
        p.paragraphSpacing = 4
        p.firstLineHeadIndent = 14
        p.headIndent = 14
        let headerFont = LiveMarkdownFontCache.bodyFont(size: theme.bodyFontSize, serif: false, bold: true, italic: false)
        storage.addAttributes([
            .font: headerFont,
            .foregroundColor: tint,
            .backgroundColor: tint.withAlphaComponent(0.10),
            .paragraphStyle: p,
            .leafspanBlockquoteBar: LiveMarkdownBlockquoteBar(depth: 1, color: tint.withAlphaComponent(0.85))
        ], range: line.lineRange)
        if let prefix = line.syntaxPrefixRange {
            if isActive {
                storage.addAttribute(.foregroundColor, value: theme.syntaxRevealColor, range: prefix)
            } else {
                storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear], range: prefix)
            }
        }
    }

    static func headingWeight(for level: Int, theme: LeafspanLiveMarkdownTheme) -> NSFont.Weight {
        switch level {
        case 1: theme.heading1Weight
        case 2: theme.heading2Weight
        case 3: theme.heading3Weight
        default: .semibold
        }
    }

    static func codeBlockFont(for theme: LeafspanLiveMarkdownTheme) -> NSFont {
        MacLiveMarkdownStyler.cachedMonoFont(
            size: max(11, (theme.bodyFontSize * theme.codeBlockScale).rounded()),
            weight: .regular,
            fontName: theme.codeFontName
        )
    }

    static func applyCodeFenceStyle(
        _ line: LeafspanLiveMarkdownLine,
        isOpeningFence: Bool,
        nsText: NSString,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont
    ) {
        let codeInset = max(6, min(30, theme.codePadding))
        if isActive {
            let p = MacLiveMarkdownStyler.cachedParagraph(key: "codeFence:active:\(Int(codeInset.rounded()))") {
                let p = NSMutableParagraphStyle()
                p.firstLineHeadIndent = codeInset
                p.headIndent = codeInset
                p.tailIndent = -codeInset
                return p
            }
            storage.addAttributes([
                .font: codeBlockFont(for: theme),
                .foregroundColor: theme.syntaxRevealColor,
                .paragraphStyle: p
            ], range: line.lineRange)
            storage.addAttributes([
                .leafspanCodeBlockBackground: theme.codeBackgroundColor,
                .leafspanCodeBlockCornerRadius: theme.codeCorner
            ], range: line.fullLineRange)
        } else if isOpeningFence,
                  let langRange = MacLiveMarkdownInlineStyler.fenceLanguageRange(in: nsText.substring(with: line.lineRange), lineLocation: line.lineRange.location) {
            let p = MacLiveMarkdownStyler.cachedParagraph(key: "codeFence:openLang:\(Int(codeInset.rounded()))") {
                let p = NSMutableParagraphStyle()
                p.lineSpacing = 1
                p.paragraphSpacing = 3
                p.paragraphSpacingBefore = 8
                p.firstLineHeadIndent = codeInset
                p.headIndent = codeInset
                p.tailIndent = -codeInset
                return p
            }
            storage.addAttributes([
                .font: hiddenFont,
                .foregroundColor: NSColor.clear,
                .paragraphStyle: p
            ], range: line.lineRange)
            storage.addAttributes([
                .leafspanCodeBlockBackground: theme.codeBackgroundColor,
                .leafspanCodeBlockCornerRadius: theme.codeCorner
            ], range: line.fullLineRange)
            storage.addAttributes([
                .font: MacLiveMarkdownStyler.cachedMonoFont(size: 11, weight: .semibold),
                .foregroundColor: theme.mutedInkColor.withAlphaComponent(0.75)
            ], range: langRange)
        } else {
            let p = MacLiveMarkdownStyler.cachedParagraph(key: isOpeningFence ? "codeFence:openHidden" : "codeFence:closeHidden") {
                let p = NSMutableParagraphStyle()
                p.minimumLineHeight = 0.01
                p.maximumLineHeight = 0.01
                p.lineSpacing = 0
                p.paragraphSpacing = isOpeningFence ? 2 : 6
                p.paragraphSpacingBefore = isOpeningFence ? 4 : 0
                return p
            }
            storage.addAttributes([
                .font: hiddenFont,
                .foregroundColor: NSColor.clear,
                .paragraphStyle: p
            ], range: line.lineRange)
        }
    }

    static func applyCodeBlockBodyStyle(
        _ line: LeafspanLiveMarkdownLine,
        nsText: NSString,
        activeCodeLanguage: String?,
        to storage: NSTextStorage,
        theme: LeafspanLiveMarkdownTheme
    ) {
        let codeInset = max(6, min(30, theme.codePadding))
        let p = MacLiveMarkdownStyler.cachedParagraph(key: "codeBody:\(theme.lineSpacing):\(Int(codeInset.rounded()))") {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = max(2, theme.lineSpacing * 0.45)
            p.firstLineHeadIndent = codeInset
            p.headIndent = codeInset
            p.tailIndent = -codeInset
            return p
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: codeBlockFont(for: theme),
            .foregroundColor: theme.codeTextColor,
            .paragraphStyle: p
        ]
        if theme.bodyLetterSpacing != 0 {
            attrs[.kern] = 0 as CGFloat
        }
        storage.addAttributes(attrs, range: line.lineRange)
        storage.addAttributes([
            .leafspanCodeBlockBackground: theme.codeBackgroundColor,
            .leafspanCodeBlockCornerRadius: theme.codeCorner
        ], range: line.fullLineRange)
        LiveMarkdownCodeSyntaxHighlighter.apply(
            in: storage,
            nsText: nsText,
            lineRange: line.lineRange,
            language: activeCodeLanguage ?? "",
            theme: theme
        )
    }

    static func applyHeading(
        _ line: LeafspanLiveMarkdownLine,
        level: Int,
        to storage: NSTextStorage,
        isActive: Bool,
        theme: LeafspanLiveMarkdownTheme,
        hiddenFont: NSFont
    ) {
        let scale: CGFloat = switch level {
        case 1: theme.heading1Scale
        case 2: theme.heading2Scale
        case 3: theme.heading3Scale
        case 4: theme.heading4Scale
        case 5: theme.heading5Scale
        default: theme.heading6Scale
        }
        let resolvedWeight = headingWeight(for: level, theme: theme)
        let font = LiveMarkdownFontCache.font(
            size: (theme.bodyFontSize * scale).rounded(),
            design: theme.headingDesign,
            weight: resolvedWeight,
            italic: false,
            fontName: theme.headingFontName
        )
        let before = level == 1 ? theme.headingSpacingBeforeH1 : theme.headingSpacingBeforeH2
        let after = theme.headingSpacingAfter
        let isCentered = level == 1 && theme.heading1Alignment == .center
        let ruleStyle: ReadingHeadingStyle = switch level {
        case 1: theme.heading1RuleStyle
        case 2: theme.heading2RuleStyle
        default: .none
        }
        let hasAccentBar = ruleStyle == .accentBar
        let extraIndent: CGFloat = hasAccentBar ? 10 : 0
        let p = MacLiveMarkdownStyler.cachedParagraph(key: "heading:\(level):\(theme.lineSpacing):\(Int(before)):\(Int(after)):\(hasAccentBar):\(isCentered):\(ruleStyle)") {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = max(2, theme.lineSpacing * 0.6)
            p.paragraphSpacingBefore = before
            p.paragraphSpacing = hasAccentBar ? max(after, 7) : (ruleStyle == .underlined ? max(after, 9) : after)
            p.firstLineHeadIndent = extraIndent
            p.headIndent = extraIndent
            if isCentered {
                p.alignment = .center
            }
            return p
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: theme.headingColor ?? theme.inkColor,
            .paragraphStyle: p
        ]
        if level <= 3, theme.headingLetterSpacing != 0 {
            attrs[.kern] = theme.headingLetterSpacing * font.pointSize
        } else if theme.bodyLetterSpacing != 0 {
            attrs[.kern] = 0 as CGFloat
        }
        if ruleStyle != .none {
            let decoColor = ruleStyle == .accentBar
                ? (theme.listMarkerColor ?? theme.accentColor)
                : (theme.headingRuleColor ?? (theme.headingColor ?? theme.inkColor).withAlphaComponent(0.18))
            attrs[.leafspanHeadingDecoration] = LiveMarkdownHeadingDecoration(
                style: ruleStyle,
                color: decoColor
            )
        }
        storage.addAttributes(attrs, range: line.lineRange)
        if let prefix = line.syntaxPrefixRange {
            if isActive {
                storage.addAttributes([.font: font, .foregroundColor: theme.syntaxRevealColor], range: prefix)
            } else {
                storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear], range: prefix)
            }
        }
    }
}
