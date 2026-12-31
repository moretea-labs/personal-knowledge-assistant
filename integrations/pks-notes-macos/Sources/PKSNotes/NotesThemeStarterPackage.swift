import AppKit
import Foundation
import LeafspanShared
import SwiftUI

enum NotesThemeStarterPackageBuilder {
    static func build(for theme: NotesTheme) -> CommunityReadingTheme {
        if case .community(let package) = theme {
            return package
        }
        let hexPair = starterHexPalette(for: theme)
        let typo = theme.typography
        return CommunityReadingTheme(
            formatVersion: CommunityReadingTheme.currentFormatVersion,
            id: "custom-\(theme.rawValue)",
            name: "\(theme.name) Custom",
            colors: hexPair.colors,
            chrome: hexPair.chrome,
            syntax: hexPair.syntax,
            typography: CommunityReadingTheme.Typography(
                fontDesign: fontDesignName(typo.design),
                bodySize: typo.bodySize,
                heading1: typo.heading1,
                heading2: typo.heading2,
                heading3: typo.heading3,
                headingWeight: fontWeightName(typo.headingWeight),
                lineSpacing: typo.lineSpacing,
                paragraphSpacing: typo.paragraphSpacing,
                headingSpacing: typo.headingSpacing,
                pageWidth: Double(typo.pageWidth),
                quoteInset: Double(typo.quoteInset),
                codePadding: Double(typo.codePadding),
                codeCorner: Double(typo.codeCorner),
                listSpacing: typo.listSpacing
            ),
            blocks: CommunityReadingTheme.Blocks(
                quoteRuleWidth: Double(theme.quoteRuleWidth),
                quoteOpacity: theme.quoteTextOpacity,
                quoteItalic: theme.quoteItalic,
                inlineCodeScale: theme.inlineCodeScale,
                codeBlockScale: theme.codeBlockScale
            )
        )
    }

    static func buildSharedExportTheme(for theme: NotesTheme) -> LeafspanCommunityTheme {
        if case .community(let package) = theme {
            return package.toSharedCommunityTheme()
        }
        let hexPair = starterHexPalette(for: theme)
        let typo = theme.typography
        let canvasPair = hexPair.colors.canvas
        let h1Rule: String = theme.heading1RuleStyle == .underlined ? "underlined" : "none"
        let h2Rule: String = switch theme.heading2RuleStyle {
        case .underlined: "underlined"
        case .accentBar: "accentBar"
        case .none: "none"
        }

        return LeafspanCommunityTheme(
            formatVersion: LeafspanCommunityTheme.latestFormatVersion,
            id: "export-\(theme.rawValue)",
            name: theme.name,
            colors: LeafspanCommunityTheme.Palette(
                canvas: toSharedPair(canvasPair),
                ink: toSharedPair(hexPair.colors.ink),
                codeBackground: toSharedPair(hexPair.colors.codeBackground),
                link: toSharedPair(hexPair.colors.link)
            ),
            chrome: LeafspanCommunityTheme.ChromePalette(
                toolbarSurface: toSharedPair(hexPair.chrome.toolbarSurface),
                glassTint: toSharedPair(hexPair.chrome.glassTint),
                accent: toSharedPair(hexPair.chrome.accent)
            ),
            syntax: LeafspanCommunityTheme.SyntaxPalette(
                keyword: toSharedPair(hexPair.syntax.keyword),
                string: toSharedPair(hexPair.syntax.string),
                comment: toSharedPair(hexPair.syntax.comment),
                type: toSharedPair(hexPair.syntax.type),
                number: toSharedPair(hexPair.syntax.number),
                function: toSharedPair(hexPair.syntax.function)
            ),
            typography: LeafspanCommunityTheme.Typography(
                fontDesign: fontDesignName(typo.design),
                bodySize: typo.bodySize,
                heading1: typo.heading1,
                heading2: typo.heading2,
                heading3: typo.heading3,
                headingWeight: fontWeightName(typo.headingWeight),
                lineSpacing: typo.lineSpacing,
                paragraphSpacing: typo.paragraphSpacing,
                headingSpacing: typo.headingSpacing,
                pageWidth: Double(typo.pageWidth),
                quoteInset: Double(typo.quoteInset),
                codePadding: Double(typo.codePadding),
                codeCorner: Double(typo.codeCorner),
                listSpacing: typo.listSpacing,
                headingLetterSpacing: theme.headingLetterSpacing == 0 ? nil : theme.headingLetterSpacing,
                heading1Alignment: theme.heading1Alignment == .center ? "center" : "leading",
                heading1Weight: fontWeightName(theme.heading1Weight),
                heading2Weight: fontWeightName(theme.heading2Weight),
                heading3Weight: fontWeightName(theme.heading3Weight),
                heading4: theme.heading4Scale,
                heading5: theme.heading5Scale,
                heading6: theme.heading6Scale
            ),
            blocks: LeafspanCommunityTheme.Blocks(
                quoteRuleWidth: Double(theme.quoteRuleWidth),
                quoteOpacity: theme.quoteTextOpacity,
                quoteItalic: theme.quoteItalic,
                inlineCodeScale: theme.inlineCodeScale,
                codeBlockScale: theme.codeBlockScale,
                headingColor: resolveColorPair(theme.headingColor, overCanvas: canvasPair),
                heading1RuleStyle: h1Rule,
                heading2RuleStyle: h2Rule,
                headingRuleColor: resolveColorPair(theme.headingRuleColor, overCanvas: canvasPair),
                blockquoteBackground: resolveColorPair(theme.blockquoteBackground, overCanvas: canvasPair),
                blockquoteBorderColor: resolveColorPair(theme.blockquoteBorderColor, overCanvas: canvasPair),
                blockquoteCornerRadius: Double(theme.quoteCornerRadius),
                inlineCodeColor: resolveColorPair(theme.inlineCodeColor, overCanvas: canvasPair),
                tableHeaderBackground: resolveColorPair(theme.tableHeaderBackground, overCanvas: canvasPair),
                tableStripeBackground: resolveColorPair(theme.tableStripeBackground, overCanvas: canvasPair),
                tableBorderColor: resolveColorPair(theme.tableBorderColor, overCanvas: canvasPair),
                horizontalRuleColor: resolveColorPair(theme.horizontalRuleColor, overCanvas: canvasPair),
                listMarkerColor: resolveColorPair(theme.listMarkerColor, overCanvas: canvasPair),
                linkUnderlinePolicy: theme.linkUnderlinePolicy.rawValue
            )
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

    private static func toSharedPair(_ pair: CommunityReadingTheme.ColorPair) -> LeafspanCommunityTheme.ColorPair {
        LeafspanCommunityTheme.ColorPair(light: pair.light, dark: pair.dark)
    }

    private static func resolveColorPair(
        _ color: Color,
        overCanvas canvas: CommunityReadingTheme.ColorPair
    ) -> LeafspanCommunityTheme.ColorPair {
        let lightHex = resolveHex(NSColor(color), appearanceName: .aqua, overHex: canvas.light)
        let darkHex = resolveHex(NSColor(color), appearanceName: .darkAqua, overHex: canvas.dark)
        return LeafspanCommunityTheme.ColorPair(light: lightHex, dark: darkHex)
    }

    private static func resolveHex(
        _ color: NSColor,
        appearanceName: NSAppearance.Name,
        overHex backgroundHex: String
    ) -> String {
        var resolved = color
        if let appearance = NSAppearance(named: appearanceName) {
            appearance.performAsCurrentDrawingAppearance {
                resolved = color.usingColorSpace(.sRGB) ?? color
            }
        } else {
            resolved = color.usingColorSpace(.sRGB) ?? color
        }
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        let bg = CommunityReadingTheme.ColorPair.nsColor(backgroundHex).usingColorSpace(.sRGB) ?? .white
        var br: CGFloat = 1
        var bgG: CGFloat = 1
        var bb: CGFloat = 1
        var ba: CGFloat = 1
        bg.getRed(&br, green: &bgG, blue: &bb, alpha: &ba)
        let alpha = min(max(a, 0), 1)
        let outR = Int((min(max(r * alpha + br * (1 - alpha), 0), 1) * 255).rounded())
        let outG = Int((min(max(g * alpha + bgG * (1 - alpha), 0), 1) * 255).rounded())
        let outB = Int((min(max(b * alpha + bb * (1 - alpha), 0), 1) * 255).rounded())
        return String(format: "#%02X%02X%02X", outR, outG, outB)
    }

    private static func starterHexPalette(for theme: NotesTheme) -> (
        colors: CommunityReadingTheme.Palette,
        chrome: CommunityReadingTheme.ChromePalette,
        syntax: CommunityReadingTheme.SyntaxPalette
    ) {
        typealias CP = CommunityReadingTheme.ColorPair
        switch theme {
        case .leafspan:
            return (
                .init(canvas: CP(light: "#F7F3EE", dark: "#1F1B18"), ink: CP(light: "#2E2620", dark: "#EFE7DF"), codeBackground: CP(light: "#EFE7DF", dark: "#2A241F"), link: CP(light: "#A65E33", dark: "#E8B18C")),
                .init(toolbarSurface: CP(light: "#EFE9E2", dark: "#27221E"), glassTint: CP(light: "#E8C6AE", dark: "#4D3526"), accent: CP(light: "#A65E33", dark: "#E8B18C")),
                .init(keyword: CP(light: "#9E4F28", dark: "#F1BD99"), string: CP(light: "#4F7345", dark: "#9EC28E"), comment: CP(light: "#8E7F74", dark: "#8C7E73"), type: CP(light: "#3A6B78", dark: "#8AC0CC"), number: CP(light: "#A35762", dark: "#E5A0AA"), function: CP(light: "#7A5638", dark: "#DFB37A"))
            )
        case .lapis:
            return (
                .init(canvas: CP(light: "#FAFBFD", dark: "#151A22"), ink: CP(light: "#263242", dark: "#DFE6F0"), codeBackground: CP(light: "#EEF2F7", dark: "#1E2633"), link: CP(light: "#2F5F98", dark: "#7FB2F0")),
                .init(toolbarSurface: CP(light: "#F1F4F9", dark: "#1B212B"), glassTint: CP(light: "#C2D6F0", dark: "#2E4770"), accent: CP(light: "#2F5F98", dark: "#7FB2F0")),
                .init(keyword: CP(light: "#2F5F98", dark: "#7FB2F0"), string: CP(light: "#2E7D6B", dark: "#7FD1B9"), comment: CP(light: "#7B8A9C", dark: "#6F8196"), type: CP(light: "#5863A8", dark: "#A5AEEC"), number: CP(light: "#B45309", dark: "#FBBF24"), function: CP(light: "#2563EB", dark: "#93C5FD"))
            )
        case .matcha:
            return (
                .init(canvas: CP(light: "#F5F7F0", dark: "#181F1A"), ink: CP(light: "#273329", dark: "#E1ECE2"), codeBackground: CP(light: "#E8EFE6", dark: "#222D24"), link: CP(light: "#3A6B4C", dark: "#8BC49E")),
                .init(toolbarSurface: CP(light: "#EAEFE7", dark: "#1D261F"), glassTint: CP(light: "#C2DBC4", dark: "#2B4A36"), accent: CP(light: "#3A6B4C", dark: "#8BC49E")),
                .init(keyword: CP(light: "#3A6B4C", dark: "#8BC49E"), string: CP(light: "#6D7A33", dark: "#B9C97B"), comment: CP(light: "#7D8A7E", dark: "#718073"), type: CP(light: "#356D78", dark: "#85C3CC"), number: CP(light: "#9E5D47", dark: "#E0A28A"), function: CP(light: "#4D7A5E", dark: "#95D1AB"))
            )
        case .newsprint:
            return (
                .init(canvas: CP(light: "#F4F0E6", dark: "#1D1B18"), ink: CP(light: "#2B2723", dark: "#EAE3D5"), codeBackground: CP(light: "#EAE4D6", dark: "#28241F"), link: CP(light: "#6E4F3A", dark: "#D9B48F")),
                .init(toolbarSurface: CP(light: "#ECE7DC", dark: "#23201C"), glassTint: CP(light: "#D9CCB3", dark: "#3D3326"), accent: CP(light: "#6E4F3A", dark: "#D9B48F")),
                .init(keyword: CP(light: "#6E4F3A", dark: "#D9B48F"), string: CP(light: "#4A6B4E", dark: "#9AC49F"), comment: CP(light: "#857E74", dark: "#8A8378"), type: CP(light: "#4C6073", dark: "#9EB5CC"), number: CP(light: "#8C4A42", dark: "#D9968E"), function: CP(light: "#5C5242", dark: "#C4B69F"))
            )
        case .nord:
            return (
                .init(canvas: CP(light: "#ECEFF4", dark: "#2E3440"), ink: CP(light: "#2E3440", dark: "#ECEFF4"), codeBackground: CP(light: "#E5E9F0", dark: "#3B4252"), link: CP(light: "#5E81AC", dark: "#88C0D0")),
                .init(toolbarSurface: CP(light: "#E6EAF1", dark: "#363D4B"), glassTint: CP(light: "#B8CCE6", dark: "#3B4D6B"), accent: CP(light: "#5E81AC", dark: "#88C0D0")),
                .init(keyword: CP(light: "#5E81AC", dark: "#81A1C1"), string: CP(light: "#6E9454", dark: "#A3BE8C"), comment: CP(light: "#7B88A1", dark: "#616E88"), type: CP(light: "#4C7A8A", dark: "#8FBCBB"), number: CP(light: "#9B638E", dark: "#B48EAD"), function: CP(light: "#3B6B8C", dark: "#88C0D0"))
            )
        case .catppuccin:
            return (
                .init(canvas: CP(light: "#EFF1F5", dark: "#1E1E2E"), ink: CP(light: "#4C4F69", dark: "#CDD6F4"), codeBackground: CP(light: "#E6E9EF", dark: "#262637"), link: CP(light: "#1E66F5", dark: "#89B4FA")),
                .init(toolbarSurface: CP(light: "#EAECEF", dark: "#262638"), glassTint: CP(light: "#C7CCEB", dark: "#3D3861"), accent: CP(light: "#1E66F5", dark: "#89B4FA")),
                .init(keyword: CP(light: "#8839EF", dark: "#CBA6F7"), string: CP(light: "#40A02B", dark: "#A6E3A1"), comment: CP(light: "#8C8FA1", dark: "#6C7086"), type: CP(light: "#DF8E1D", dark: "#F9E2AF"), number: CP(light: "#FE640B", dark: "#FAB387"), function: CP(light: "#1E66F5", dark: "#89B4FA"))
            )
        case .tokyoNight:
            return (
                .init(canvas: CP(light: "#F0F2F8", dark: "#1A1B26"), ink: CP(light: "#24283B", dark: "#C0CAF5"), codeBackground: CP(light: "#E4E8F3", dark: "#24283B"), link: CP(light: "#2E7DE9", dark: "#7AA2F7")),
                .init(toolbarSurface: CP(light: "#EAEDF5", dark: "#202332"), glassTint: CP(light: "#BDC7EB", dark: "#29335C"), accent: CP(light: "#2E7DE9", dark: "#7AA2F7")),
                .init(keyword: CP(light: "#7847BD", dark: "#BB9AF7"), string: CP(light: "#587539", dark: "#9ECE6A"), comment: CP(light: "#848CB5", dark: "#565F89"), type: CP(light: "#188092", dark: "#2AC3DE"), number: CP(light: "#B15C00", dark: "#FF9E64"), function: CP(light: "#2E7DE9", dark: "#7AA2F7"))
            )
        case .obsidian:
            return (
                .init(canvas: CP(light: "#FAFAFC", dark: "#141418"), ink: CP(light: "#1E1E24", dark: "#E6E6EE"), codeBackground: CP(light: "#F0F0F5", dark: "#1E1E24"), link: CP(light: "#6C47FF", dark: "#A78BFA")),
                .init(toolbarSurface: CP(light: "#F5F5F8", dark: "#1B1B21"), glassTint: CP(light: "#D1CCEB", dark: "#29243D"), accent: CP(light: "#6C47FF", dark: "#A78BFA")),
                .init(keyword: CP(light: "#7C3AED", dark: "#C4B5FD"), string: CP(light: "#059669", dark: "#6EE7B7"), comment: CP(light: "#71717A", dark: "#71717A"), type: CP(light: "#0284C7", dark: "#7DD3FC"), number: CP(light: "#D97706", dark: "#FCD34D"), function: CP(light: "#2563EB", dark: "#93C5FD"))
            )
        case .solarized:
            return (
                .init(canvas: CP(light: "#FDF6E3", dark: "#002B36"), ink: CP(light: "#3B525A", dark: "#C8D4D4"), codeBackground: CP(light: "#EEE8D5", dark: "#073642"), link: CP(light: "#268BD2", dark: "#2AA198")),
                .init(toolbarSurface: CP(light: "#F2EBD8", dark: "#063440"), glassTint: CP(light: "#E6D6AD", dark: "#05404F"), accent: CP(light: "#268BD2", dark: "#2AA198")),
                .init(keyword: CP(light: "#859900", dark: "#859900"), string: CP(light: "#2AA198", dark: "#2AA198"), comment: CP(light: "#93A1A1", dark: "#586E75"), type: CP(light: "#B58900", dark: "#B58900"), number: CP(light: "#D33682", dark: "#D33682"), function: CP(light: "#268BD2", dark: "#268BD2"))
            )
        case .warm:
            return (
                .init(canvas: CP(light: "#F8F2E6", dark: "#221D17"), ink: CP(light: "#474036", dark: "#EDE0C9"), codeBackground: CP(light: "#EBE2D3", dark: "#342B22"), link: CP(light: "#7A4A24", dark: "#D99952")),
                .init(toolbarSurface: CP(light: "#F4EFE4", dark: "#2C261E"), glassTint: CP(light: "#E0CCA6", dark: "#594226"), accent: CP(light: "#7A4A24", dark: "#D99952")),
                .init(keyword: CP(light: "#8F3F71", dark: "#D3869B"), string: CP(light: "#5E7A32", dark: "#B8BB26"), comment: CP(light: "#928374", dark: "#928374"), type: CP(light: "#B57614", dark: "#FABD2F"), number: CP(light: "#AF3A03", dark: "#FE8019"), function: CP(light: "#076678", dark: "#83A598"))
            )
        case .midnight:
            return (
                .init(canvas: CP(light: "#F6F8FA", dark: "#1C2024"), ink: CP(light: "#212E38", dark: "#E0E6E8"), codeBackground: CP(light: "#E6EBF0", dark: "#2B3038"), link: CP(light: "#1A6B8F", dark: "#78BAD1")),
                .init(toolbarSurface: CP(light: "#F1F5F8", dark: "#22272D"), glassTint: CP(light: "#FFFFFF", dark: "#000000"), accent: CP(light: "#1A6B8F", dark: "#78BAD1")),
                .init(keyword: CP(light: "#9B2393", dark: "#FC5FA3"), string: CP(light: "#C41A16", dark: "#FC6A5D"), comment: CP(light: "#6C7986", dark: "#7F8C98"), type: CP(light: "#1C464A", dark: "#5DD8FF"), number: CP(light: "#1C00CF", dark: "#D0BF69"), function: CP(light: "#326D74", dark: "#67B7A4"))
            )
        case .graphite:
            return (
                .init(canvas: CP(light: "#F5F6F4", dark: "#202123"), ink: CP(light: "#262926", dark: "#E9EAE6"), codeBackground: CP(light: "#E6E8E3", dark: "#2C2E31"), link: CP(light: "#7D5417", dark: "#EBB863")),
                .init(toolbarSurface: CP(light: "#F1F2EE", dark: "#27282A"), glassTint: CP(light: "#FFFFFF", dark: "#000000"), accent: CP(light: "#7D5417", dark: "#EBB863")),
                .init(keyword: CP(light: "#9B2393", dark: "#FC5FA3"), string: CP(light: "#C41A16", dark: "#FC6A5D"), comment: CP(light: "#6C7986", dark: "#7F8C98"), type: CP(light: "#1C464A", dark: "#5DD8FF"), number: CP(light: "#1C00CF", dark: "#D0BF69"), function: CP(light: "#326D74", dark: "#67B7A4"))
            )
        default:
            return (
                .init(canvas: CP(light: "#FFFEFD", dark: "#1B1D20"), ink: CP(light: "#29303B", dark: "#E8EBF0"), codeBackground: CP(light: "#F3F5F7", dark: "#272B30"), link: CP(light: "#2E5C94", dark: "#78B3F5")),
                .init(toolbarSurface: CP(light: "#F7F8F9", dark: "#252627"), glassTint: CP(light: "#FFFFFF", dark: "#000000"), accent: CP(light: "#2E5C94", dark: "#78B3F5")),
                .init(keyword: CP(light: "#9B2393", dark: "#FC5FA3"), string: CP(light: "#C41A16", dark: "#FC6A5D"), comment: CP(light: "#6C7986", dark: "#7F8C98"), type: CP(light: "#1C464A", dark: "#5DD8FF"), number: CP(light: "#1C00CF", dark: "#D0BF69"), function: CP(light: "#326D74", dark: "#67B7A4"))
            )
        }
    }
}
