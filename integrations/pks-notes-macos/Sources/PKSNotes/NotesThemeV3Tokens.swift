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
        if case .community(let package) = self {
            return package.typography.bodyLetterSpacing ?? 0
        }
        return 0
    }

    var inlineCodeBorder: Color? {
        if case .community(let package) = self,
           let border = package.blocks.inlineCodeBorder {
            return border.color()
        }
        return nil
    }

    var linkUnderlinePolicy: NotesLinkUnderlinePolicy {
        if case .community(let package) = self,
           let raw = package.blocks.linkUnderlinePolicy,
           let parsed = NotesLinkUnderlinePolicy(rawValue: raw) {
            return parsed
        }
        return .subtle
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

    /// Cache key component capturing inline-affecting tokens so re-imported community
    /// themes with the same ID never reuse stale styled AttributedStrings.
    static func cacheKey(for theme: NotesTheme) -> String {
        guard case .community(let package) = theme else { return theme.rawValue }
        let accentLight = package.chrome?.accent.light ?? ""
        let accentDark = package.chrome?.accent.dark ?? ""
        let codeColorLight = package.blocks.inlineCodeColor?.light ?? ""
        let codeColorDark = package.blocks.inlineCodeColor?.dark ?? ""
        let codeFont = package.typography.codeFontName ?? ""
        let policy = package.blocks.linkUnderlinePolicy ?? ""
        let codeScale = Int((package.blocks.inlineCodeScale * 1000).rounded())
        return "\(theme.rawValue)|\(package.colors.link.light):\(package.colors.link.dark)|\(package.colors.codeBackground.light):\(package.colors.codeBackground.dark)|\(accentLight):\(accentDark)|\(codeColorLight):\(codeColorDark)|\(policy)|\(codeFont)|\(codeScale)"
    }
}
