import MarkdownUI
import SwiftUI

/// Document title / H1 reading block with optional centered presentation and outline tracking.
struct LeafspanReadingHeading1View: View {
    let configuration: BlockConfiguration
    let theme: NotesTheme
    let centerDocumentTitle: Bool
    let headingSectionID: Int?
    let isTracked: Bool

    var body: some View {
        let type = theme.typography
        let isCentered = centerDocumentTitle || theme.heading1Alignment == .center
        let tracking = theme.headingLetterSpacing * type.bodySize * type.heading1
        let label = configuration.label
            .markdownHeadingLocator(
                configuration.content,
                level: 1,
                sectionID: headingSectionID,
                enabled: isTracked
            )
            .fontDesign(theme.headingDesign)
            .foregroundStyle(theme.headingColor)
            .tracking(tracking)
            .textCase(theme.headingTransform == .uppercase ? .uppercase : nil)
            .markdownTextStyle {
                if let customFont = theme.headingFontName {
                    FontFamily(.custom(customFont))
                }
                FontWeight(theme.heading1Weight)
                FontSize(.em(type.heading1))
            }
        let aligned: some View = Group {
            if isCentered {
                label
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
            } else {
                label
            }
        }
        Group {
            if theme.heading1RuleStyle == .underlined {
                VStack(alignment: isCentered ? .center : .leading, spacing: 8) {
                    aligned
                    Rectangle()
                        .fill(theme.headingRuleColor)
                        .frame(height: 1.5)
                }
            } else {
                aligned
            }
        }
        .markdownMargin(
            top: .rem(type.headingSpacing * 1.05),
            bottom: .rem(type.paragraphSpacing * 0.9)
        )
    }
}

/// Section H2 reading block supporting clean, underlined, and accent-bar theme ornaments.
struct LeafspanReadingHeading2View: View {
    let configuration: BlockConfiguration
    let theme: NotesTheme
    let headingSectionID: Int?
    let isTracked: Bool

    var body: some View {
        let type = theme.typography
        let tracking = theme.headingLetterSpacing * type.bodySize * type.heading2
        let base = configuration.label
            .markdownHeadingLocator(
                configuration.content,
                level: 2,
                sectionID: headingSectionID,
                enabled: isTracked
            )
            .fontDesign(theme.headingDesign)
            .foregroundStyle(theme.headingColor)
            .tracking(tracking)
            .textCase(theme.headingTransform == .uppercase ? .uppercase : nil)
            .markdownTextStyle {
                if let customFont = theme.headingFontName {
                    FontFamily(.custom(customFont))
                }
                FontWeight(theme.heading2Weight)
                FontSize(.em(type.heading2))
            }
        Group {
            switch theme.heading2RuleStyle {
            case .none:
                base
            case .underlined:
                VStack(alignment: .leading, spacing: 6) {
                    base
                    Rectangle()
                        .fill(theme.headingRuleColor)
                        .frame(height: 1)
                }
            case .accentBar:
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(theme.chromeAccent)
                        .frame(width: 4, height: 22)
                    base
                }
            }
        }
        .markdownMargin(
            top: .rem(type.headingSpacing),
            bottom: .rem(type.paragraphSpacing * 0.6)
        )
    }
}

/// H3–H6 reading heading block parameterized by level, scale, and vertical margins.
struct LeafspanReadingSubheadingView: View {
    let configuration: BlockConfiguration
    let theme: NotesTheme
    let level: Int
    let scale: Double
    let topMarginRem: Double
    let bottomMarginRem: Double
    let useHeadingColor: Bool
    let headingSectionID: Int?
    let isTracked: Bool

    var body: some View {
        let weight = level == 3 ? theme.heading3Weight : .semibold
        let tracking = level <= 3 ? theme.headingLetterSpacing * theme.typography.bodySize * scale : 0
        let design: Font.Design = level <= 3 ? theme.headingDesign : theme.typography.design
        let base = configuration.label
            .markdownHeadingLocator(
                configuration.content,
                level: level,
                sectionID: headingSectionID,
                enabled: isTracked
            )
            .fontDesign(design)
            .tracking(tracking)
            .textCase(level <= 3 && theme.headingTransform == .uppercase ? .uppercase : nil)
            .markdownTextStyle {
                if level <= 3, let customFont = theme.headingFontName {
                    FontFamily(.custom(customFont))
                }
                FontWeight(weight)
                FontSize(.em(scale))
            }
            .markdownMargin(top: .rem(topMarginRem), bottom: .rem(bottomMarginRem))
        if useHeadingColor {
            base.foregroundStyle(theme.headingColor)
        } else {
            base
        }
    }
}

/// Theme-tinted blockquote callout with flush left accent bar and optional italic voice.
struct LeafspanReadingBlockquoteView: View {
    let configuration: BlockConfiguration
    let theme: NotesTheme

    var body: some View {
        let type = theme.typography
        let shape = RoundedRectangle(cornerRadius: theme.quoteCornerRadius, style: .continuous)
        let ruleWidth = max(2.5, theme.quoteRuleWidth)
        Group {
            if theme.quoteItalic {
                configuration.label.italic()
            } else {
                configuration.label
            }
        }
        .foregroundStyle(theme.ink.opacity(theme.quoteTextOpacity))
        .padding(.vertical, 13)
        .padding(.leading, max(16, type.quoteInset + ruleWidth + 4))
        .padding(.trailing, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.blockquoteBackground)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(theme.blockquoteBorderColor)
                .frame(width: ruleWidth)
        }
        .clipShape(shape)
        .markdownMargin(top: .rem(0.6), bottom: .rem(type.paragraphSpacing))
    }
}

extension NotesThemeInlineStyling {
    /// Body font family applied to MarkdownUI `.text` so custom `bodyFontName` and preset
    /// `.serif`/`.rounded`/`.monospaced` designs take effect in macOS Read Preview.
    static func markdownBodyFontFamily(_ theme: NotesTheme) -> FontProperties.Family {
        if let customBody = theme.bodyFontName {
            return .custom(customBody)
        }
        return .system(theme.typography.design)
    }
}
