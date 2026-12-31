import LeafspanShared
import UIKit

struct IPadLiveMarkdownTheme {
    let bodyFontSize: CGFloat
    let lineSpacing: CGFloat
    let paragraphSpacing: CGFloat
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
    let inlineCodeScale: CGFloat
    let codeBlockScale: CGFloat
    let codePadding: CGFloat
    let codeCorner: CGFloat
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
    let headingSpacingBeforeH1: CGFloat
    let headingSpacingBeforeH2: CGFloat
    let headingSpacingAfter: CGFloat
    let heading1Alignment: IPadHeadingAlignment
    let heading1RuleStyle: IPadHeadingRuleStyle
    let heading2RuleStyle: IPadHeadingRuleStyle
    let blockquoteBackgroundColor: UIColor?
    let blockquoteBorderColor: UIColor
    let blockquoteRuleWidth: CGFloat
    let blockquoteCornerRadius: CGFloat
    let blockquoteItalic: Bool
    let blockquoteInset: CGFloat
    let blockquoteOpacity: CGFloat
    let listSpacing: CGFloat
    let listMarkerColor: UIColor?
    let horizontalRuleColor: UIColor?
    let linkUnderlinePolicy: IPadLinkUnderlinePolicy
    let calmInternalLinks: Bool

    init(
        bodyFontSize: CGFloat,
        lineSpacing: CGFloat,
        paragraphSpacing: CGFloat? = nil,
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
        inlineCodeScale: CGFloat = 0.9,
        codeBlockScale: CGFloat = 0.88,
        codePadding: CGFloat = 10,
        codeCorner: CGFloat = 8,
        headingColor: UIColor? = nil,
        headingRuleColor: UIColor? = nil,
        headingDesign: UIFontDescriptor.SystemDesign? = nil,
        heading1Scale: CGFloat = 1.65, heading2Scale: CGFloat = 1.38, heading3Scale: CGFloat = 1.20,
        heading4Scale: CGFloat = 1.09, heading5Scale: CGFloat = 1.03, heading6Scale: CGFloat = 1.00,
        headingWeight: UIFont.Weight = .semibold,
        heading1Weight: UIFont.Weight? = nil, heading2Weight: UIFont.Weight? = nil, heading3Weight: UIFont.Weight? = nil,
        headingSpacingBeforeH1: CGFloat = 10, headingSpacingBeforeH2: CGFloat = 8, headingSpacingAfter: CGFloat = 6,
        heading1Alignment: IPadHeadingAlignment = .leading,
        heading1RuleStyle: IPadHeadingRuleStyle = .none,
        heading2RuleStyle: IPadHeadingRuleStyle = .none,
        blockquoteBackgroundColor: UIColor? = nil,
        blockquoteBorderColor: UIColor? = nil,
        blockquoteRuleWidth: CGFloat = 2.5,
        blockquoteCornerRadius: CGFloat = 7,
        blockquoteItalic: Bool = false,
        blockquoteInset: CGFloat = 14,
        blockquoteOpacity: CGFloat = 0.78,
        listSpacing: CGFloat = 0.25,
        listMarkerColor: UIColor? = nil,
        horizontalRuleColor: UIColor? = nil,
        linkUnderlinePolicy: IPadLinkUnderlinePolicy? = nil,
        calmInternalLinks: Bool = true
    ) {
        let resolvedBodyDesign = bodyDesign ?? (useSerifFont ? .serif : .default)
        self.bodyFontSize = bodyFontSize
        self.lineSpacing = lineSpacing
        self.paragraphSpacing = paragraphSpacing ?? max(4, lineSpacing * 0.65)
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
        self.inlineCodeScale = inlineCodeScale
        self.codeBlockScale = codeBlockScale
        self.codePadding = codePadding
        self.codeCorner = codeCorner
        self.highlightBackgroundColor = highlightBackgroundColor
        self.headingColor = headingColor ?? inkColor
        self.headingRuleColor = headingRuleColor
        self.headingDesign = headingDesign ?? resolvedBodyDesign
        self.heading1Scale = heading1Scale; self.heading2Scale = heading2Scale; self.heading3Scale = heading3Scale
        self.heading4Scale = heading4Scale; self.heading5Scale = heading5Scale; self.heading6Scale = heading6Scale
        self.headingWeight = headingWeight
        self.heading1Weight = heading1Weight ?? headingWeight; self.heading2Weight = heading2Weight ?? headingWeight; self.heading3Weight = heading3Weight ?? .semibold
        self.headingSpacingBeforeH1 = headingSpacingBeforeH1
        self.headingSpacingBeforeH2 = headingSpacingBeforeH2
        self.headingSpacingAfter = headingSpacingAfter
        self.heading1Alignment = heading1Alignment
        self.heading1RuleStyle = heading1RuleStyle
        self.heading2RuleStyle = heading2RuleStyle
        self.blockquoteBackgroundColor = blockquoteBackgroundColor
        self.blockquoteBorderColor = blockquoteBorderColor ?? accentColor.withAlphaComponent(0.55)
        self.blockquoteRuleWidth = blockquoteRuleWidth
        self.blockquoteCornerRadius = blockquoteCornerRadius
        self.blockquoteItalic = blockquoteItalic
        self.blockquoteInset = blockquoteInset
        self.blockquoteOpacity = blockquoteOpacity
        self.listSpacing = listSpacing
        self.listMarkerColor = listMarkerColor
        self.horizontalRuleColor = horizontalRuleColor
        self.linkUnderlinePolicy = linkUnderlinePolicy ?? (calmInternalLinks ? .subtle : .always)
        self.calmInternalLinks = calmInternalLinks
    }
}
