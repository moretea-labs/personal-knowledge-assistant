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

enum IPadHeadingTransform: Equatable {
    case none
    case uppercase
}

enum IPadLinkUnderlinePolicy: String, Equatable {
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
    let cacheKey: String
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
    let headingTransform: IPadHeadingTransform
    let heading1RuleStyle: IPadHeadingRuleStyle
    let heading2RuleStyle: IPadHeadingRuleStyle
    let blockquoteBackground: Color
    let blockquoteCornerRadius: CGFloat
    let blockquoteItalic: Bool
    let quoteRuleWidth: CGFloat
    let quoteOpacity: Double
    let quoteInset: CGFloat
    let paragraphSpacing: CGFloat
    let headingSpacing: CGFloat
    let listSpacing: CGFloat
    let pageWidth: CGFloat?
    let tableHeaderBackground: Color
    let tableStripeBackground: Color
    let tableBorderColor: Color
    let horizontalRuleColor: Color
    let listMarkerColor: Color
    let inlineCodeColor: Color
    let inlineCodeBorder: Color?
    let inlineCodeScale: CGFloat
    let codeBlockScale: CGFloat
    let codePadding: CGFloat
    let codeCorner: CGFloat
    let headingFontName: String?
    let bodyFontName: String?
    let codeFontName: String?
    let headingLetterSpacing: CGFloat
    let bodyLetterSpacing: CGFloat
    let linkUnderlinePolicy: IPadLinkUnderlinePolicy

    static func from(preset: IPadThemePreset) -> IPadActiveTheme {
        IPadActiveTheme(
            rawValue: "preset:\(preset.rawValue)",
            cacheKey: "preset:\(preset.rawValue)",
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
            headingTransform: .none,
            heading1RuleStyle: preset.heading1RuleStyle,
            heading2RuleStyle: preset.heading2RuleStyle,
            blockquoteBackground: preset.blockquoteBackground,
            blockquoteCornerRadius: 12,
            blockquoteItalic: preset.blockquoteItalic,
            quoteRuleWidth: preset.quoteRuleWidth,
            quoteOpacity: preset.quoteOpacity,
            quoteInset: 14,
            paragraphSpacing: CGFloat(preset.paragraphSpacing),
            headingSpacing: CGFloat(preset.headingSpacing),
            listSpacing: 0.25,
            pageWidth: nil,
            tableHeaderBackground: preset.surface,
            tableStripeBackground: preset.surface.opacity(0.45),
            tableBorderColor: preset.hairline,
            horizontalRuleColor: preset.hairline,
            listMarkerColor: preset.accent.opacity(0.85),
            inlineCodeColor: preset.inlineCodeColor,
            inlineCodeBorder: nil,
            inlineCodeScale: (preset == .midnight || preset == .graphite) ? 0.94 : 0.88,
            codeBlockScale: preset.codeBlockScale,
            codePadding: preset.codePadding,
            codeCorner: preset.codeCorner,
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
            cacheKey: IPadCommunityThemeCacheKey.key(for: community),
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
            headingTransform: typo.headingTransform == "uppercase" ? .uppercase : .none,
            heading1RuleStyle: blocks.heading1RuleStyle == "underlined" ? .underlined : .none,
            heading2RuleStyle: headingRuleStyle(blocks.heading2RuleStyle),
            blockquoteBackground: pairColor(blocks.blockquoteBackground) ?? surface,
            blockquoteCornerRadius: CGFloat(blocks.blockquoteCornerRadius ?? 12).clamped(to: 0...24),
            blockquoteItalic: blocks.quoteItalic,
            quoteRuleWidth: CGFloat(blocks.quoteRuleWidth).clamped(to: 1.0...5.0),
            quoteOpacity: blocks.quoteOpacity.clamped(to: 0.55...1.0),
            quoteInset: CGFloat(typo.quoteInset).clamped(to: 4.0...28.0),
            paragraphSpacing: CGFloat(typo.paragraphSpacing).clamped(to: 0.6...2.5),
            headingSpacing: CGFloat(typo.headingSpacing).clamped(to: 0.6...3.0),
            listSpacing: CGFloat(typo.listSpacing).clamped(to: 0.08...0.8),
            pageWidth: CGFloat(typo.pageWidth).clamped(to: 560.0...1100.0),
            tableHeaderBackground: pairColor(blocks.tableHeaderBackground) ?? surface,
            tableStripeBackground: pairColor(blocks.tableStripeBackground) ?? surface.opacity(0.45),
            tableBorderColor: pairColor(blocks.tableBorderColor) ?? hairline,
            horizontalRuleColor: pairColor(blocks.horizontalRuleColor) ?? hairline,
            listMarkerColor: pairColor(blocks.listMarkerColor) ?? accent.opacity(0.85),
            inlineCodeColor: pairColor(blocks.inlineCodeColor) ?? ink,
            inlineCodeBorder: pairColor(blocks.inlineCodeBorder),
            inlineCodeScale: CGFloat(blocks.inlineCodeScale).clamped(to: 0.75...1.1),
            codeBlockScale: CGFloat(blocks.codeBlockScale).clamped(to: 0.75...1.1),
            codePadding: CGFloat(typo.codePadding).clamped(to: 6.0...30.0),
            codeCorner: CGFloat(typo.codeCorner).clamped(to: 0.0...16.0),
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

    /// Exports this active iPadOS/iPhone theme (including all v3 typography and surface tokens)
    /// into a validated `LeafspanCommunityTheme` for HTML/PDF/long-image PNG/AirPrint export and starter packages.
    func sharedExportTheme(
        fontStyle: IPadReadingFontStyle = .sans,
        readingScale: IPadReadingScale = .comfortable,
        idPrefix: String = "export"
    ) -> LeafspanCommunityTheme {
        let canvasPair = Self.resolveOpaqueColorPair(canvas, lightFallback: "#FFFFFF", darkFallback: "#111318")
        let inkPair = Self.resolveColorPair(ink, overCanvas: canvasPair)
        let codeBgPair = Self.resolveColorPair(codeBackground, overCanvas: canvasPair)
        let safeLinkPair = Self.ensureMinimumContrast(
            Self.resolveColorPair(linkColor, overCanvas: canvasPair),
            against: canvasPair,
            minimumRatio: 3.0,
            fallback: inkPair
        )
        let safeHeadingPair = Self.ensureMinimumContrast(
            Self.resolveColorPair(headingColor, overCanvas: canvasPair),
            against: canvasPair,
            minimumRatio: 3.0,
            fallback: inkPair
        )
        let rawID = "\(idPrefix)-\(preset.rawValue)"
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9-]", with: "-", options: .regularExpression)
        let trimmedID = String(rawID.prefix(40))
        let safeID = trimmedID.first?.isLetter == true ? trimmedID : "export-leafspan"
        let cleanName = String(displayName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))

        return LeafspanCommunityTheme(
            formatVersion: LeafspanCommunityTheme.latestFormatVersion,
            id: safeID,
            name: cleanName.isEmpty ? "Leafspan" : cleanName,
            colors: LeafspanCommunityTheme.Palette(
                canvas: canvasPair,
                ink: inkPair,
                codeBackground: codeBgPair,
                link: safeLinkPair
            ),
            chrome: LeafspanCommunityTheme.ChromePalette(
                toolbarSurface: Self.resolveColorPair(sidebarCanvas, overCanvas: canvasPair),
                glassTint: Self.resolveColorPair(surface, overCanvas: canvasPair),
                accent: Self.resolveColorPair(accent, overCanvas: canvasPair)
            ),
            syntax: nil,
            typography: sharedExportTypography(fontStyle: fontStyle, readingScale: readingScale),
            blocks: sharedExportBlocks(canvasPair: canvasPair, safeHeadingPair: safeHeadingPair)
        )
    }

    private func sharedExportTypography(
        fontStyle: IPadReadingFontStyle,
        readingScale: IPadReadingScale
    ) -> LeafspanCommunityTheme.Typography {
        let usesThemeDefaultFonts = fontStyle == .sans
        let effectiveBodyDesign = usesThemeDefaultFonts ? bodyDesign : fontStyle.fontDesign
        let h1 = Double(heading1Scale).clamped(to: 1.5...3.0)
        let h2 = min(h1 - 0.05, Double(heading2Scale).clamped(to: 1.2...2.3))
        let h3 = min(h2 - 0.05, Double(heading3Scale).clamped(to: 1.05...1.8))
        return LeafspanCommunityTheme.Typography(
            fontDesign: Self.fontDesignName(effectiveBodyDesign),
            bodySize: Double(readingScale.bodyPointSize).clamped(to: 14.0...24.0),
            heading1: h1,
            heading2: h2,
            heading3: h3,
            headingWeight: Self.fontWeightName(headingWeight),
            lineSpacing: Double(readingScale.lineSpacing / max(readingScale.bodyPointSize, 1.0)).clamped(to: 0.08...0.8),
            paragraphSpacing: Double(paragraphSpacing).clamped(to: 0.6...2.5),
            headingSpacing: Double(headingSpacing).clamped(to: 0.6...3.0),
            pageWidth: Double(pageWidth ?? readingScale.maxReadingWidth).clamped(to: 560.0...1100.0),
            quoteInset: Double(quoteInset).clamped(to: 4.0...28.0),
            codePadding: Double(codePadding).clamped(to: 6.0...30.0),
            codeCorner: Double(codeCorner).clamped(to: 0.0...16.0),
            listSpacing: Double(listSpacing).clamped(to: 0.08...0.8),
            headingFontName: usesThemeDefaultFonts ? headingFontName : nil,
            bodyFontName: usesThemeDefaultFonts ? bodyFontName : nil,
            codeFontName: codeFontName,
            headingLetterSpacing: headingLetterSpacing == 0 ? nil : Double(headingLetterSpacing).clamped(to: -0.08...0.20),
            bodyLetterSpacing: bodyLetterSpacing == 0 ? nil : Double(bodyLetterSpacing).clamped(to: -0.05...0.15),
            heading1Alignment: heading1Alignment == .center ? "center" : "leading",
            headingTransform: headingTransform == .uppercase ? "uppercase" : "none",
            heading1Weight: Self.fontWeightName(heading1Weight),
            heading2Weight: Self.fontWeightName(heading2Weight),
            heading3Weight: Self.fontWeightName(heading3Weight),
            heading4: Double(heading4Scale).clamped(to: 1.0...1.6),
            heading5: Double(heading5Scale).clamped(to: 0.95...1.4),
            heading6: Double(heading6Scale).clamped(to: 0.9...1.3)
        )
    }

    private func sharedExportBlocks(
        canvasPair: LeafspanCommunityTheme.ColorPair,
        safeHeadingPair: LeafspanCommunityTheme.ColorPair
    ) -> LeafspanCommunityTheme.Blocks {
        let h1Rule = heading1RuleStyle == .underlined ? "underlined" : "none"
        let h2Rule: String = switch heading2RuleStyle {
        case .underlined: "underlined"
        case .accentBar: "accentBar"
        case .none: "none"
        }
        return LeafspanCommunityTheme.Blocks(
            quoteRuleWidth: Double(quoteRuleWidth).clamped(to: 1.0...5.0),
            quoteOpacity: quoteOpacity.clamped(to: 0.55...1.0),
            quoteItalic: blockquoteItalic,
            inlineCodeScale: Double(inlineCodeScale).clamped(to: 0.75...1.1),
            codeBlockScale: Double(codeBlockScale).clamped(to: 0.75...1.1),
            headingColor: safeHeadingPair,
            heading1RuleStyle: h1Rule,
            heading2RuleStyle: h2Rule,
            headingRuleColor: Self.resolveColorPair(headingRuleColor, overCanvas: canvasPair),
            blockquoteBackground: Self.resolveColorPair(blockquoteBackground, overCanvas: canvasPair),
            blockquoteBorderColor: Self.resolveColorPair(quoteBar, overCanvas: canvasPair),
            blockquoteCornerRadius: Double(blockquoteCornerRadius).clamped(to: 0.0...24.0),
            inlineCodeColor: Self.resolveColorPair(inlineCodeColor, overCanvas: canvasPair),
            inlineCodeBorder: inlineCodeBorder.map { Self.resolveColorPair($0, overCanvas: canvasPair) },
            tableHeaderBackground: Self.resolveColorPair(tableHeaderBackground, overCanvas: canvasPair),
            tableStripeBackground: Self.resolveColorPair(tableStripeBackground, overCanvas: canvasPair),
            tableBorderColor: Self.resolveColorPair(tableBorderColor, overCanvas: canvasPair),
            horizontalRuleColor: Self.resolveColorPair(horizontalRuleColor, overCanvas: canvasPair),
            listMarkerColor: Self.resolveColorPair(listMarkerColor, overCanvas: canvasPair),
            linkUnderlinePolicy: linkUnderlinePolicy.rawValue
        )
    }

    private static func fontDesignName(_ design: Font.Design) -> String {
        switch design {
        case .serif: "serif"
        case .rounded: "rounded"
        case .monospaced: "monospaced"
        default: "default"
        }
    }

    private static func fontWeightName(_ weight: Font.Weight) -> String {
        switch weight {
        case .bold: "bold"
        case .semibold: "semibold"
        case .regular: "regular"
        default: "medium"
        }
    }

    private static func resolveOpaqueColorPair(
        _ color: Color,
        lightFallback: String,
        darkFallback: String
    ) -> LeafspanCommunityTheme.ColorPair {
        let lightHex = resolveHex(UIColor(color), style: .light, overHex: lightFallback)
        let darkHex = resolveHex(UIColor(color), style: .dark, overHex: darkFallback)
        return LeafspanCommunityTheme.ColorPair(light: lightHex, dark: darkHex)
    }

    private static func resolveColorPair(
        _ color: Color,
        overCanvas canvas: LeafspanCommunityTheme.ColorPair
    ) -> LeafspanCommunityTheme.ColorPair {
        let lightHex = resolveHex(UIColor(color), style: .light, overHex: canvas.light)
        let darkHex = resolveHex(UIColor(color), style: .dark, overHex: canvas.dark)
        return LeafspanCommunityTheme.ColorPair(light: lightHex, dark: darkHex)
    }

    private static func resolveHex(
        _ color: UIColor,
        style: UIUserInterfaceStyle,
        overHex backgroundHex: String
    ) -> String {
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        if !resolved.getRed(&r, green: &g, blue: &b, alpha: &a) {
            if let srgb = CGColorSpace(name: CGColorSpace.sRGB),
               let converted = resolved.cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
               let components = converted.components, components.count >= 3 {
                r = components[0]
                g = components[1]
                b = components[2]
                a = components.count >= 4 ? components[3] : 1
            } else {
                return backgroundHex
            }
        }
        let clampedAlpha = a.clamped(to: 0...1)
        let (bgR, bgG, bgB) = rgbComponents(fromHex: backgroundHex)
        let outR = (r.clamped(to: 0...1) * clampedAlpha) + (bgR * (1 - clampedAlpha))
        let outG = (g.clamped(to: 0...1) * clampedAlpha) + (bgG * (1 - clampedAlpha))
        let outB = (b.clamped(to: 0...1) * clampedAlpha) + (bgB * (1 - clampedAlpha))
        return String(
            format: "#%02X%02X%02X",
            Int((outR * 255).rounded()),
            Int((outG * 255).rounded()),
            Int((outB * 255).rounded())
        )
    }

    private static func rgbComponents(fromHex hex: String) -> (CGFloat, CGFloat, CGFloat) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        return (
            CGFloat((value >> 16) & 0xFF) / 255.0,
            CGFloat((value >> 8) & 0xFF) / 255.0,
            CGFloat(value & 0xFF) / 255.0
        )
    }

    private static func ensureMinimumContrast(
        _ pair: LeafspanCommunityTheme.ColorPair,
        against canvas: LeafspanCommunityTheme.ColorPair,
        minimumRatio: Double,
        fallback: LeafspanCommunityTheme.ColorPair
    ) -> LeafspanCommunityTheme.ColorPair {
        let light = LeafspanCommunityTheme.ColorPair.contrast(canvas.light, pair.light) >= minimumRatio
            ? pair.light
            : fallback.light
        let dark = LeafspanCommunityTheme.ColorPair.contrast(canvas.dark, pair.dark) >= minimumRatio
            ? pair.dark
            : fallback.dark
        return LeafspanCommunityTheme.ColorPair(light: light, dark: dark)
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

private enum IPadCommunityThemeCacheKey {
    private struct FNV1a64 {
        private(set) var state: UInt64 = 14695981039346656037

        mutating func mix(_ value: String?) {
            guard let value else {
                mixByte(0x00)
                return
            }
            mixByte(0x01)
            for byte in value.utf8 {
                mixByte(byte)
            }
            mixByte(0x1F)
        }

        mutating func mix(_ pair: LeafspanCommunityTheme.ColorPair?) {
            guard let pair else {
                mixByte(0x00)
                return
            }
            mixByte(0x01)
            mix(pair.light)
            mix(pair.dark)
        }

        mutating func mix(_ value: Double?) {
            guard let value else {
                mixByte(0x00)
                return
            }
            mixByte(0x01)
            var bits = value.bitPattern
            for _ in 0..<8 {
                mixByte(UInt8(truncatingIfNeeded: bits))
                bits >>= 8
            }
        }

        mutating func mix(_ value: Bool) {
            mixByte(value ? 0x02 : 0x01)
        }

        mutating func mix(_ value: Int) {
            mix(Double(value))
        }

        private mutating func mixByte(_ byte: UInt8) {
            state ^= UInt64(byte)
            state &*= 1099511628211
        }
    }

    static func key(for community: LeafspanCommunityTheme) -> String {
        var hasher = FNV1a64()
        hasher.mix(community.formatVersion)
        hasher.mix(community.id)
        hasher.mix(community.name)
        hasher.mix(community.colors.canvas)
        hasher.mix(community.colors.ink)
        hasher.mix(community.colors.codeBackground)
        hasher.mix(community.colors.link)
        hasher.mix(community.chrome?.toolbarSurface)
        hasher.mix(community.chrome?.glassTint)
        hasher.mix(community.chrome?.accent)
        hasher.mix(community.syntax?.keyword)
        hasher.mix(community.syntax?.string)
        hasher.mix(community.syntax?.comment)
        hasher.mix(community.syntax?.type)
        hasher.mix(community.syntax?.number)
        hasher.mix(community.syntax?.function)
        mixTypography(community.typography, into: &hasher)
        mixBlocks(community.blocks, into: &hasher)
        return "community:\(community.id)#\(String(hasher.state, radix: 16))"
    }

    private static func mixTypography(_ typo: LeafspanCommunityTheme.Typography, into hasher: inout FNV1a64) {
        hasher.mix(typo.fontDesign)
        hasher.mix(typo.bodySize)
        hasher.mix(typo.heading1)
        hasher.mix(typo.heading2)
        hasher.mix(typo.heading3)
        hasher.mix(typo.headingWeight)
        hasher.mix(typo.lineSpacing)
        hasher.mix(typo.paragraphSpacing)
        hasher.mix(typo.headingSpacing)
        hasher.mix(typo.pageWidth)
        hasher.mix(typo.quoteInset)
        hasher.mix(typo.codePadding)
        hasher.mix(typo.codeCorner)
        hasher.mix(typo.listSpacing)
        hasher.mix(typo.headingFontName)
        hasher.mix(typo.bodyFontName)
        hasher.mix(typo.codeFontName)
        hasher.mix(typo.headingLetterSpacing)
        hasher.mix(typo.bodyLetterSpacing)
        hasher.mix(typo.heading1Alignment)
        hasher.mix(typo.headingTransform)
        hasher.mix(typo.heading1Weight)
        hasher.mix(typo.heading2Weight)
        hasher.mix(typo.heading3Weight)
        hasher.mix(typo.heading4)
        hasher.mix(typo.heading5)
        hasher.mix(typo.heading6)
    }

    private static func mixBlocks(_ blocks: LeafspanCommunityTheme.Blocks, into hasher: inout FNV1a64) {
        hasher.mix(blocks.quoteRuleWidth)
        hasher.mix(blocks.quoteOpacity)
        hasher.mix(blocks.quoteItalic)
        hasher.mix(blocks.inlineCodeScale)
        hasher.mix(blocks.codeBlockScale)
        hasher.mix(blocks.headingColor)
        hasher.mix(blocks.heading1RuleStyle)
        hasher.mix(blocks.heading2RuleStyle)
        hasher.mix(blocks.headingRuleColor)
        hasher.mix(blocks.blockquoteBackground)
        hasher.mix(blocks.blockquoteBorderColor)
        hasher.mix(blocks.blockquoteCornerRadius)
        hasher.mix(blocks.inlineCodeColor)
        hasher.mix(blocks.inlineCodeBorder)
        hasher.mix(blocks.tableHeaderBackground)
        hasher.mix(blocks.tableStripeBackground)
        hasher.mix(blocks.tableBorderColor)
        hasher.mix(blocks.horizontalRuleColor)
        hasher.mix(blocks.listMarkerColor)
        hasher.mix(blocks.linkUnderlinePolicy)
    }
}
