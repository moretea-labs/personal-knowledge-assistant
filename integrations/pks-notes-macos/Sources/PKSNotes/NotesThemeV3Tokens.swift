import SwiftUI

enum NotesLinkUnderlinePolicy: String, Equatable {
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

extension NotesTheme {
    var bodyLetterSpacing: Double {
        guard case .community(let package) = self else { return 0 }
        return package.typography.bodyLetterSpacing ?? 0
    }

    var inlineCodeBorder: Color? {
        guard case .community(let package) = self else { return nil }
        return package.blocks.inlineCodeBorder?.color()
    }

    var linkUnderlinePolicy: NotesLinkUnderlinePolicy {
        guard case .community(let package) = self,
              let raw = package.blocks.linkUnderlinePolicy else { return .subtle }
        return NotesLinkUnderlinePolicy(rawValue: raw) ?? .subtle
    }

    func resolvedBodyFont(size: CGFloat) -> Font {
        if let customBody = bodyFontName {
            return .custom(customBody, size: size)
        }
        return .system(size: size, design: typography.design)
    }

    func resolvedHeadingFont(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        if let customHeading = headingFontName {
            return .custom(customHeading, size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: headingDesign)
    }

    var heading4Scale: Double {
        if case .community(let package) = self,
           let value = package.typography.heading4 {
            return min(max(value, 1.0), 1.6)
        }
        return 1.08
    }

    var heading5Scale: Double {
        if case .community(let package) = self,
           let value = package.typography.heading5 {
            return min(max(value, 0.95), 1.4)
        }
        return 1.02
    }

    var heading6Scale: Double {
        if case .community(let package) = self,
           let value = package.typography.heading6 {
            return min(max(value, 0.9), 1.3)
        }
        return 1.00
    }

    func bulletMarkerColor(forLevel level: Int) -> Color {
        min(max(level, 1), 3) == 3 ? listMarkerColor.opacity(0.85) : listMarkerColor
    }
}

/// Pure inline styling helpers extracted from `NotesTheme` to keep the theme type concise.
enum NotesThemeInlineStyling {
    static func resolvedCodeFont(
        for theme: NotesTheme,
        size: CGFloat,
        weight: Font.Weight = .regular
    ) -> Font {
        if let customCode = theme.codeFontName {
            return .custom(customCode, size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: .monospaced)
    }

    /// Cache key component capturing all visual and typographic theme tokens so re-imported
    /// community themes with the same ID never reuse stale styled caches.
    static func cacheKey(for theme: NotesTheme) -> String {
        theme.cacheKey
    }
}

extension NotesTheme {
    var cacheKey: String {
        guard case .community(let package) = self else { return rawValue }
        return NotesCommunityThemeCacheKey.key(for: package)
    }
}

private enum NotesCommunityThemeCacheKey {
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

        mutating func mix(_ pair: CommunityReadingTheme.ColorPair?) {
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

    static func key(for community: CommunityReadingTheme) -> String {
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

    private static func mixTypography(_ typo: CommunityReadingTheme.Typography, into hasher: inout FNV1a64) {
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

    private static func mixBlocks(_ blocks: CommunityReadingTheme.Blocks, into hasher: inout FNV1a64) {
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
