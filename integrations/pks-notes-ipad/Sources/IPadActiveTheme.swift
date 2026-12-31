import LeafspanShared
import SwiftUI
import UIKit

enum IPadHeadingRuleStyle: Equatable {
    case none
    case underlined
    case accentBar
}

enum IPadHeadingAlignment: Equatable {
    case leading
    case center
}

enum IPadLinkUnderlinePolicy: Equatable {
    case none
    case hoverOnly
    case subtle
    case always

    var showsExternalUnderline: Bool {
        self == .subtle || self == .always
    }

    var showsInternalUnderline: Bool {
        self == .always
    }
}

struct IPadActiveTheme: Equatable {
    let rawValue: String
    let displayName: String
    let preset: IPadThemePreset
    let communityThemeID: String?
    let canvas: Color
    let sidebarCanvas: Color
    let surface: Color
    let codeBackground: Color
    let ink: Color
    let secondaryInk: Color
    let mutedInk: Color
    let accent: Color
    let hairline: Color
    let selectionFill: Color
    let quoteBar: Color
    let linkColor: Color
    let mindMapBranchPalette: [Color]
    let headingColor: Color
    let headingRuleColor: Color
    let bodyDesign: Font.Design
    let headingDesign: Font.Design
    let heading1Scale: CGFloat
    let heading2Scale: CGFloat
    let heading3Scale: CGFloat
    let heading4Scale: CGFloat
    let heading5Scale: CGFloat
    let heading6Scale: CGFloat
    let headingWeight: Font.Weight
    let heading1Weight: Font.Weight
    let heading2Weight: Font.Weight
    let heading3Weight: Font.Weight
    let heading1Alignment: IPadHeadingAlignment
    let heading1RuleStyle: IPadHeadingRuleStyle
    let heading2RuleStyle: IPadHeadingRuleStyle
    let blockquoteBackground: Color
    let blockquoteCornerRadius: CGFloat
    let blockquoteItalic: Bool
    let tableHeaderBackground: Color
    let tableStripeBackground: Color
    let tableBorderColor: Color
    let horizontalRuleColor: Color
    let listMarkerColor: Color
    let inlineCodeColor: Color
    let inlineCodeBorder: Color?
    let headingFontName: String?
    let bodyFontName: String?
    let codeFontName: String?
    let headingLetterSpacing: CGFloat
    let bodyLetterSpacing: CGFloat
    let linkUnderlinePolicy: IPadLinkUnderlinePolicy

    static func from(preset: IPadThemePreset) -> IPadActiveTheme {
        IPadActiveTheme(
            rawValue: "preset:\(preset.rawValue)",
            displayName: preset.displayName,
            preset: preset,
            communityThemeID: nil,
            canvas: preset.canvas,
            sidebarCanvas: preset.sidebarCanvas,
            surface: preset.surface,
            codeBackground: preset.codeBackground,
            ink: preset.ink,
            secondaryInk: preset.secondaryInk,
            mutedInk: preset.mutedInk,
            accent: preset.accent,
            hairline: preset.hairline,
            selectionFill: preset.selectionFill,
            quoteBar: preset.quoteBar,
            linkColor: preset.linkColor,
            mindMapBranchPalette: preset.mindMapBranchPalette,
            headingColor: preset.headingColor,
            headingRuleColor: preset.hairline,
            bodyDesign: .default,
            headingDesign: preset.headingDesign,
            heading1Scale: preset.heading1Scale,
            heading2Scale: preset.heading2Scale,
            heading3Scale: preset.heading3Scale,
            heading4Scale: 1.08,
            heading5Scale: 1.02,
            heading6Scale: 1.00,
            headingWeight: preset.headingWeight,
            heading1Weight: preset.headingWeight == .regular ? .semibold : preset.headingWeight,
            heading2Weight: preset.headingWeight,
            heading3Weight: preset.headingWeight == .bold ? .semibold : preset.headingWeight,
            heading1Alignment: .leading,
            heading1RuleStyle: preset.heading1RuleStyle,
            heading2RuleStyle: preset.heading2RuleStyle,
            blockquoteBackground: preset.blockquoteBackground,
            blockquoteCornerRadius: 12,
            blockquoteItalic: preset.blockquoteItalic,
            tableHeaderBackground: preset.surface,
            tableStripeBackground: preset.surface.opacity(0.45),
            tableBorderColor: preset.hairline,
            horizontalRuleColor: preset.hairline,
            listMarkerColor: preset.accent.opacity(0.85),
            inlineCodeColor: preset.inlineCodeColor,
            inlineCodeBorder: nil,
            headingFontName: nil,
            bodyFontName: nil,
            codeFontName: nil,
            headingLetterSpacing: preset == .newsprint ? -0.01 : (preset == .lapis ? -0.005 : 0),
            bodyLetterSpacing: 0,
            linkUnderlinePolicy: .subtle
        )
    }

    static func from(community: LeafspanCommunityTheme, fallback: IPadThemePreset = .leafspan) -> IPadActiveTheme {
        let canvas = pairColor(community.colors.canvas)
        let ink = pairColor(community.colors.ink)
        let codeBackground = pairColor(community.colors.codeBackground)
        let linkColor = pairColor(community.colors.link)
        let accent = pairColor(community.chrome?.accent ?? community.colors.link)
        let sidebarCanvas = pairColor(community.chrome?.toolbarSurface) ?? codeBackground
        let surface = pairColor(community.chrome?.glassTint) ?? codeBackground
        let hairline = ink.opacity(0.09)
        let typo = community.typography
        let blocks = community.blocks
        let weight = fontWeight(typo.headingWeight)
        return IPadActiveTheme(
            rawValue: "community:\(community.id)",
            displayName: community.name,
            preset: fallback,
            communityThemeID: community.id,
            canvas: canvas,
            sidebarCanvas: sidebarCanvas,
            surface: surface,
            codeBackground: codeBackground,
            ink: ink,
            secondaryInk: ink.opacity(0.62),
            mutedInk: ink.opacity(0.42),
            accent: accent,
            hairline: hairline,
            selectionFill: accent.opacity(0.12),
            quoteBar: pairColor(blocks.blockquoteBorderColor) ?? accent.opacity(0.65),
            linkColor: linkColor,
            mindMapBranchPalette: defaultMindMapPalette(accent: accent),
            headingColor: pairColor(blocks.headingColor) ?? ink,
            headingRuleColor: pairColor(blocks.headingRuleColor) ?? hairline,
            bodyDesign: fontDesign(typo.fontDesign),
            headingDesign: fontDesign(typo.fontDesign),
            heading1Scale: CGFloat(typo.heading1).clamped(to: 1.45...2.05),
            heading2Scale: CGFloat(typo.heading2).clamped(to: 1.24...1.62),
            heading3Scale: CGFloat(typo.heading3).clamped(to: 1.10...1.36),
            heading4Scale: CGFloat(typo.heading4 ?? 1.08).clamped(to: 1.0...1.35),
            heading5Scale: CGFloat(typo.heading5 ?? 1.02).clamped(to: 0.95...1.25),
            heading6Scale: CGFloat(typo.heading6 ?? 1.00).clamped(to: 0.90...1.18),
            headingWeight: weight,
            heading1Weight: typo.heading1Weight.map(fontWeight) ?? (weight == .regular ? .semibold : weight),
            heading2Weight: typo.heading2Weight.map(fontWeight) ?? weight,
            heading3Weight: typo.heading3Weight.map(fontWeight) ?? (weight == .bold ? .semibold : weight),
            heading1Alignment: typo.heading1Alignment == "center" ? .center : .leading,
            heading1RuleStyle: blocks.heading1RuleStyle == "underlined" ? .underlined : .none,
            heading2RuleStyle: headingRuleStyle(blocks.heading2RuleStyle),
            blockquoteBackground: pairColor(blocks.blockquoteBackground) ?? surface,
            blockquoteCornerRadius: CGFloat(blocks.blockquoteCornerRadius ?? 12).clamped(to: 0...24),
            blockquoteItalic: blocks.quoteItalic,
            tableHeaderBackground: pairColor(blocks.tableHeaderBackground) ?? surface,
            tableStripeBackground: pairColor(blocks.tableStripeBackground) ?? surface.opacity(0.45),
            tableBorderColor: pairColor(blocks.tableBorderColor) ?? hairline,
            horizontalRuleColor: pairColor(blocks.horizontalRuleColor) ?? hairline,
            listMarkerColor: pairColor(blocks.listMarkerColor) ?? accent.opacity(0.85),
            inlineCodeColor: pairColor(blocks.inlineCodeColor) ?? ink,
            inlineCodeBorder: pairColor(blocks.inlineCodeBorder),
            headingFontName: resolvedCustomFontName(typo.headingFontName),
            bodyFontName: resolvedCustomFontName(typo.bodyFontName),
            codeFontName: resolvedCustomFontName(typo.codeFontName),
            headingLetterSpacing: CGFloat(typo.headingLetterSpacing ?? 0),
            bodyLetterSpacing: CGFloat(typo.bodyLetterSpacing ?? 0),
            linkUnderlinePolicy: underlinePolicy(blocks.linkUnderlinePolicy)
        )
    }

    private static func pairColor(_ pair: LeafspanCommunityTheme.ColorPair) -> Color {
        IPadThemePreset.pair(pair.light, pair.dark)
    }

    private static func pairColor(_ pair: LeafspanCommunityTheme.ColorPair?) -> Color? {
        pair.map { IPadThemePreset.pair($0.light, $0.dark) }
    }

    static func resolvedCustomFontName(_ candidate: String?) -> String? {
        guard let candidate else { return nil }
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, UIFont(name: trimmed, size: 15) != nil else { return nil }
        return trimmed
    }

    private static func fontDesign(_ raw: String) -> Font.Design {
        switch raw {
        case "serif": return .serif
        case "rounded": return .rounded
        case "monospaced": return .monospaced
        default: return .default
        }
    }

    private static func fontWeight(_ raw: String) -> Font.Weight {
        switch raw {
        case "bold": return .bold
        case "medium": return .medium
        case "regular": return .regular
        default: return .semibold
        }
    }

    private static func headingRuleStyle(_ raw: String?) -> IPadHeadingRuleStyle {
        switch raw {
        case "underlined": return .underlined
        case "accentBar": return .accentBar
        default: return .none
        }
    }

    private static func underlinePolicy(_ raw: String?) -> IPadLinkUnderlinePolicy {
        switch raw {
        case "none": return .none
        case "hoverOnly": return .hoverOnly
        case "always": return .always
        default: return .subtle
        }
    }

    private static func defaultMindMapPalette(accent: Color) -> [Color] {
        [
            accent,
            IPadThemePreset.pair("#2E7D63", "#64C5A3"),
            IPadThemePreset.pair("#A85B2A", "#E39B66"),
            IPadThemePreset.pair("#6853A6", "#A994EA"),
            IPadThemePreset.pair("#B14B5C", "#E88B9A"),
            IPadThemePreset.pair("#3A748A", "#7ABFD6"),
        ]
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
