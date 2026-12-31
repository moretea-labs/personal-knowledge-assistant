import AppKit
import LeafspanShared
import SwiftUI

/// Whole-app presentation theme covering content canvas, workspace chrome harmony,
/// and lexical code syntax highlighting. Notes remain plain Markdown on disk.
enum NotesTheme: RawRepresentable, CaseIterable, Identifiable, Equatable, Hashable {
    case leafspan
    case lapis
    case newsprint
    case matcha
    case system
    case paper
    case warm
    case midnight
    case graphite
    case nord
    case catppuccin
    case tokyoNight
    case obsidian
    case solarized
    case community(CommunityReadingTheme)

    static var allCases: [NotesTheme] {
        [.leafspan, .lapis, .newsprint, .matcha, .system, .paper, .warm, .midnight, .graphite, .nord, .catppuccin, .tokyoNight, .obsidian, .solarized]
    }

    /// Curated flagship themes shown in the primary gallery.
    static let curatedCases: [NotesTheme] = [
        .leafspan, .lapis, .newsprint, .matcha, .system, .nord, .tokyoNight, .warm
    ]

    /// Additional classic built-in presets tucked into a collapsible disclosure group.
    static let classicCases: [NotesTheme] = [
        .paper, .midnight, .graphite, .catppuccin, .obsidian, .solarized
    ]

    init?(rawValue: String) {
        switch rawValue {
        case "leafspan": self = .leafspan
        case "lapis": self = .lapis
        case "newsprint": self = .newsprint
        case "matcha": self = .matcha
        case "system": self = .system
        case "paper": self = .paper
        case "warm": self = .warm
        case "midnight": self = .midnight
        case "graphite": self = .graphite
        case "nord": self = .nord
        case "catppuccin": self = .catppuccin
        case "tokyo-night": self = .tokyoNight
        case "obsidian": self = .obsidian
        case "solarized": self = .solarized
        default:
            guard rawValue.hasPrefix("community:"),
                  let package = CommunityThemeStore.application.load(id: String(rawValue.dropFirst(10)))
            else { return nil }
            self = .community(package)
        }
    }

    var rawValue: String {
        switch self {
        case .leafspan: "leafspan"
        case .lapis: "lapis"
        case .newsprint: "newsprint"
        case .matcha: "matcha"
        case .system: "system"
        case .paper: "paper"
        case .warm: "warm"
        case .midnight: "midnight"
        case .graphite: "graphite"
        case .nord: "nord"
        case .catppuccin: "catppuccin"
        case .tokyoNight: "tokyo-night"
        case .obsidian: "obsidian"
        case .solarized: "solarized"
        case .community(let package): "community:" + package.id
        }
    }

    var id: String { rawValue }

    static func == (lhs: NotesTheme, rhs: NotesTheme) -> Bool {
        switch (lhs, rhs) {
        case (.community(let a), .community(let b)): return a == b
        default: return lhs.rawValue == rhs.rawValue
        }
    }

    func hash(into hasher: inout Hasher) {
        if case .community(let pkg) = self { hasher.combine(pkg) } else { hasher.combine(rawValue) }
    }

    var name: String {
        switch self {
        case .leafspan: "Leafspan"
        case .lapis: "Lapis"
        case .newsprint: "Newsprint"
        case .matcha: "Matcha"
        case .system: "System"
        case .paper: "Paper"
        case .warm: "Warm"
        case .midnight: "Midnight"
        case .graphite: "Graphite"
        case .nord: "Nord"
        case .catppuccin: "Catppuccin"
        case .tokyoNight: "Tokyo Night"
        case .obsidian: "Obsidian"
        case .solarized: "Solarized"
        case .community(let package): package.name
        }
    }

    var symbol: String {
        switch self {
        case .leafspan: "leaf"
        case .lapis: "book.pages"
        case .newsprint: "newspaper"
        case .matcha: "cup.and.heat.waves"
        case .system: "laptopcomputer"
        case .paper: "doc.text"
        case .warm: "sun.max"
        case .midnight: "moon.stars"
        case .graphite: "circle.lefthalf.filled"
        case .nord: "snowflake"
        case .catppuccin: "cup.and.saucer"
        case .tokyoNight: "sparkles"
        case .obsidian: "cube"
        case .solarized: "sun.horizon"
        case .community: "paintpalette"
        }
    }

    /// App appearance owns light/dark. Themes adapt cleanly across both modes.
    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    private static func hex(_ value: String) -> NSColor {
        CommunityReadingTheme.ColorPair.nsColor(value)
    }

    private static func pair(_ light: String, _ dark: String) -> Color {
        adaptive(light: hex(light), dark: hex(dark))
    }

    private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    var canvas: Color {
        switch self {
        case .leafspan: Self.pair("#F7F3EE", "#1F1B18")
        case .lapis: Self.pair("#FAFBFD", "#151A22")
        case .newsprint: Self.pair("#F4F0E6", "#1D1B18")
        case .matcha: Self.pair("#F5F7F0", "#181F1A")
        case .system: Color(nsColor: .textBackgroundColor)
        case .paper: Self.pair("#FFFEFD", "#1B1D20")
        case .warm: Self.pair("#F8F2E6", "#221D17")
        case .midnight: Self.pair("#F6F8FA", "#1C2024")
        case .graphite: Self.pair("#F5F6F4", "#202123")
        case .nord: Self.pair("#ECEFF4", "#2E3440")
        case .catppuccin: Self.pair("#EFF1F5", "#1E1E2E")
        case .tokyoNight: Self.pair("#F0F2F8", "#1A1B26")
        case .obsidian: Self.pair("#FAFAFC", "#141418")
        case .solarized: Self.pair("#FDF6E3", "#002B36")
        case .community(let package): package.colors.canvas.color()
        }
    }

    var ink: Color {
        switch self {
        case .leafspan: Self.pair("#2E2620", "#EFE7DF")
        case .lapis: Self.pair("#263242", "#DFE6F0")
        case .newsprint: Self.pair("#2B2723", "#EAE3D5")
        case .matcha: Self.pair("#273329", "#E1ECE2")
        case .system: .primary
        case .paper: Self.pair("#29303B", "#E8EBF0")
        case .warm: Self.pair("#474036", "#EDE0C9")
        case .midnight: Self.pair("#212E38", "#E0E6E8")
        case .graphite: Self.pair("#262926", "#E9EAE6")
        case .nord: Self.pair("#2E3440", "#ECEFF4")
        case .catppuccin: Self.pair("#4C4F69", "#CDD6F4")
        case .tokyoNight: Self.pair("#24283B", "#C0CAF5")
        case .obsidian: Self.pair("#1E1E24", "#E6E6EE")
        case .solarized: Self.pair("#3B525A", "#C8D4D4")
        case .community(let package): package.colors.ink.color()
        }
    }

    var codeBackground: Color {
        switch self {
        case .leafspan: Self.pair("#EFE7DF", "#2A241F")
        case .lapis: Self.pair("#EEF2F7", "#1E2633")
        case .newsprint: Self.pair("#EAE4D6", "#28241F")
        case .matcha: Self.pair("#E8EFE6", "#222D24")
        case .system: Color(nsColor: .controlBackgroundColor)
        case .paper: Self.pair("#F3F5F7", "#272B30")
        case .warm: Self.pair("#EBE2D3", "#342B22")
        case .midnight: Self.pair("#E6EBF0", "#2B3038")
        case .graphite: Self.pair("#E6E8E3", "#2C2E31")
        case .nord: Self.pair("#E5E9F0", "#3B4252")
        case .catppuccin: Self.pair("#E6E9EF", "#262637")
        case .tokyoNight: Self.pair("#E4E8F3", "#24283B")
        case .obsidian: Self.pair("#F0F0F5", "#1E1E24")
        case .solarized: Self.pair("#EEE8D5", "#073642")
        case .community(let package): package.colors.codeBackground.color()
        }
    }

    var linkColor: Color {
        switch self {
        case .leafspan: Self.pair("#A65E33", "#E8B18C")
        case .lapis: Self.pair("#2F5F98", "#7FB2F0")
        case .newsprint: Self.pair("#6E4F3A", "#D9B48F")
        case .matcha: Self.pair("#3A6B4C", "#8BC49E")
        case .system: .accentColor
        case .paper: Self.pair("#2E5C94", "#78B3F5")
        case .warm: Self.pair("#7A4A24", "#D99952")
        case .midnight: Self.pair("#1A6B8F", "#78BAD1")
        case .graphite: Self.pair("#7D5417", "#EBB863")
        case .nord: Self.pair("#5E81AC", "#88C0D0")
        case .catppuccin: Self.pair("#1E66F5", "#89B4FA")
        case .tokyoNight: Self.pair("#2E7DE9", "#7AA2F7")
        case .obsidian: Self.pair("#6C47FF", "#A78BFA")
        case .solarized: Self.pair("#268BD2", "#2AA198")
        case .community(let package): package.colors.link.color()
        }
    }

    static let tintChromeDefaultsKey = "PKSNotesThemeTintsChrome"

    static var tintsChrome: Bool {
        if UserDefaults.standard.object(forKey: tintChromeDefaultsKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: tintChromeDefaultsKey)
    }

    /// Unified opaque secondary toolbar surface harmonized with the active theme's color temperature.
    /// Returns the neutral macOS toolbar surface when the user disables chrome tinting.
    func chromeToolbarSurface(for colorScheme: ColorScheme, tintsChrome: Bool? = nil) -> Color {
        guard tintsChrome ?? Self.tintsChrome else {
            return NotesGeometry.secondaryToolbarSurface(for: colorScheme)
        }
        if case .community(let package) = self, let chrome = package.chrome {
            return chrome.toolbarSurface.color()
        }
        switch self {
        case .leafspan:
            return colorScheme == .dark ? Color(red: 0.153, green: 0.133, blue: 0.118) : Color(red: 0.937, green: 0.914, blue: 0.886)
        case .lapis:
            return colorScheme == .dark ? Color(red: 0.106, green: 0.129, blue: 0.169) : Color(red: 0.945, green: 0.957, blue: 0.976)
        case .newsprint:
            return colorScheme == .dark ? Color(red: 0.137, green: 0.125, blue: 0.110) : Color(red: 0.925, green: 0.906, blue: 0.863)
        case .matcha:
            return colorScheme == .dark ? Color(red: 0.114, green: 0.149, blue: 0.122) : Color(red: 0.918, green: 0.937, blue: 0.906)
        case .system, .paper:
            return colorScheme == .dark ? Color(red: 0.145, green: 0.148, blue: 0.155) : Color(red: 0.969, green: 0.970, blue: 0.974)
        case .warm:
            return colorScheme == .dark ? Color(red: 0.172, green: 0.148, blue: 0.118) : Color(red: 0.955, green: 0.935, blue: 0.896)
        case .midnight:
            return colorScheme == .dark ? Color(red: 0.135, green: 0.152, blue: 0.172) : Color(red: 0.945, green: 0.958, blue: 0.970)
        case .graphite:
            return colorScheme == .dark ? Color(red: 0.152, green: 0.156, blue: 0.164) : Color(red: 0.946, green: 0.949, blue: 0.944)
        case .nord:
            return colorScheme == .dark ? Color(red: 0.212, green: 0.239, blue: 0.294) : Color(red: 0.902, green: 0.918, blue: 0.945)
        case .catppuccin:
            return colorScheme == .dark ? Color(red: 0.149, green: 0.149, blue: 0.220) : Color(red: 0.918, green: 0.925, blue: 0.949)
        case .tokyoNight:
            return colorScheme == .dark ? Color(red: 0.125, green: 0.137, blue: 0.196) : Color(red: 0.918, green: 0.929, blue: 0.960)
        case .obsidian:
            return colorScheme == .dark ? Color(red: 0.106, green: 0.106, blue: 0.129) : Color(red: 0.960, green: 0.960, blue: 0.972)
        case .solarized:
            return colorScheme == .dark ? Color(red: 0.024, green: 0.204, blue: 0.251) : Color(red: 0.949, green: 0.922, blue: 0.847)
        case .community:
            return NotesGeometry.secondaryToolbarSurface(for: colorScheme)
        }
    }

    /// Whisper-light translucent tint over `.ultraThinMaterial` for non-content chrome (sidebar/outer frame).
    func chromeGlassTint(for colorScheme: ColorScheme, tintsChrome: Bool? = nil) -> Color {
        guard tintsChrome ?? Self.tintsChrome else {
            return colorScheme == .dark ? Color.black.opacity(0.08) : Color.white.opacity(0.10)
        }
        if case .community(let package) = self, let chrome = package.chrome {
            return chrome.glassTint.color().opacity(colorScheme == .dark ? 0.12 : 0.10)
        }
        switch self {
        case .leafspan:
            return colorScheme == .dark ? Color(red: 0.302, green: 0.208, blue: 0.149).opacity(0.16) : Color(red: 0.910, green: 0.776, blue: 0.682).opacity(0.16)
        case .lapis:
            return colorScheme == .dark ? Color(red: 0.18, green: 0.28, blue: 0.44).opacity(0.16) : Color(red: 0.76, green: 0.84, blue: 0.94).opacity(0.14)
        case .newsprint:
            return colorScheme == .dark ? Color(red: 0.24, green: 0.20, blue: 0.15).opacity(0.14) : Color(red: 0.85, green: 0.80, blue: 0.70).opacity(0.14)
        case .matcha:
            return colorScheme == .dark ? Color(red: 0.17, green: 0.29, blue: 0.21).opacity(0.16) : Color(red: 0.76, green: 0.86, blue: 0.77).opacity(0.14)
        case .system, .paper:
            return colorScheme == .dark ? Color.black.opacity(0.08) : Color.white.opacity(0.10)
        case .warm:
            return colorScheme == .dark ? Color(red: 0.35, green: 0.26, blue: 0.15).opacity(0.14) : Color(red: 0.88, green: 0.80, blue: 0.65).opacity(0.14)
        case .nord:
            return colorScheme == .dark ? Color(red: 0.23, green: 0.30, blue: 0.42).opacity(0.16) : Color(red: 0.72, green: 0.80, blue: 0.90).opacity(0.14)
        case .catppuccin:
            return colorScheme == .dark ? Color(red: 0.24, green: 0.22, blue: 0.38).opacity(0.16) : Color(red: 0.78, green: 0.80, blue: 0.92).opacity(0.14)
        case .tokyoNight:
            return colorScheme == .dark ? Color(red: 0.16, green: 0.20, blue: 0.36).opacity(0.18) : Color(red: 0.74, green: 0.78, blue: 0.92).opacity(0.14)
        case .obsidian:
            return colorScheme == .dark ? Color(red: 0.16, green: 0.14, blue: 0.24).opacity(0.16) : Color(red: 0.82, green: 0.80, blue: 0.92).opacity(0.10)
        case .solarized:
            return colorScheme == .dark ? Color(red: 0.02, green: 0.25, blue: 0.31).opacity(0.18) : Color(red: 0.90, green: 0.84, blue: 0.68).opacity(0.16)
        case .midnight, .graphite, .community:
            return colorScheme == .dark ? Color.black.opacity(0.10) : Color.white.opacity(0.10)
        }
    }

    var chromeAccent: Color {
        if case .community(let package) = self, let chrome = package.chrome {
            return chrome.accent.color()
        }
        return linkColor
    }

    var syntaxPalette: SyntaxColorPalette {
        if case .community(let package) = self, let syntax = package.syntax {
            return syntax.resolved(plain: ink)
        }
        switch self {
        case .leafspan:
            return SyntaxColorPalette(
                keyword: Self.pair("#9E4F28", "#F1BD99"),
                string: Self.pair("#4F7345", "#9EC28E"),
                comment: Self.pair("#8E7F74", "#8C7E73"),
                type: Self.pair("#3A6B78", "#8AC0CC"),
                number: Self.pair("#A35762", "#E5A0AA"),
                function: Self.pair("#7A5638", "#DFB37A"),
                plain: ink
            )
        case .lapis:
            return SyntaxColorPalette(
                keyword: Self.pair("#2F5F98", "#7FB2F0"),
                string: Self.pair("#2E7D6B", "#7FD1B9"),
                comment: Self.pair("#7B8A9C", "#6F8196"),
                type: Self.pair("#5863A8", "#A5AEEC"),
                number: Self.pair("#B45309", "#FBBF24"),
                function: Self.pair("#2563EB", "#93C5FD"),
                plain: ink
            )
        case .matcha:
            return SyntaxColorPalette(
                keyword: Self.pair("#3A6B4C", "#8BC49E"),
                string: Self.pair("#6D7A33", "#B9C97B"),
                comment: Self.pair("#7D8A7E", "#718073"),
                type: Self.pair("#356D78", "#85C3CC"),
                number: Self.pair("#9E5D47", "#E0A28A"),
                function: Self.pair("#4D7A5E", "#95D1AB"),
                plain: ink
            )
        case .newsprint:
            return SyntaxColorPalette(
                keyword: Self.pair("#6E4F3A", "#D9B48F"),
                string: Self.pair("#4A6B4E", "#9AC49F"),
                comment: Self.pair("#857E74", "#8A8378"),
                type: Self.pair("#4C6073", "#9EB5CC"),
                number: Self.pair("#8C4A42", "#D9968E"),
                function: Self.pair("#5C5242", "#C4B69F"),
                plain: ink
            )
        case .nord:
            return SyntaxColorPalette(
                keyword: Self.pair("#5E81AC", "#81A1C1"),
                string: Self.pair("#6E9454", "#A3BE8C"),
                comment: Self.pair("#7B88A1", "#616E88"),
                type: Self.pair("#4C7A8A", "#8FBCBB"),
                number: Self.pair("#9B638E", "#B48EAD"),
                function: Self.pair("#3B6B8C", "#88C0D0"),
                plain: ink
            )
        case .catppuccin:
            return SyntaxColorPalette(
                keyword: Self.pair("#8839EF", "#CBA6F7"),
                string: Self.pair("#40A02B", "#A6E3A1"),
                comment: Self.pair("#8C8FA1", "#6C7086"),
                type: Self.pair("#DF8E1D", "#F9E2AF"),
                number: Self.pair("#FE640B", "#FAB387"),
                function: Self.pair("#1E66F5", "#89B4FA"),
                plain: ink
            )
        case .tokyoNight:
            return SyntaxColorPalette(
                keyword: Self.pair("#7847BD", "#BB9AF7"),
                string: Self.pair("#587539", "#9ECE6A"),
                comment: Self.pair("#848CB5", "#565F89"),
                type: Self.pair("#188092", "#2AC3DE"),
                number: Self.pair("#B15C00", "#FF9E64"),
                function: Self.pair("#2E7DE9", "#7AA2F7"),
                plain: ink
            )
        case .obsidian:
            return SyntaxColorPalette(
                keyword: Self.pair("#7C3AED", "#C4B5FD"),
                string: Self.pair("#059669", "#6EE7B7"),
                comment: Self.pair("#71717A", "#71717A"),
                type: Self.pair("#0284C7", "#7DD3FC"),
                number: Self.pair("#D97706", "#FCD34D"),
                function: Self.pair("#2563EB", "#93C5FD"),
                plain: ink
            )
        case .solarized:
            return SyntaxColorPalette(
                keyword: Self.pair("#859900", "#859900"),
                string: Self.pair("#2AA198", "#2AA198"),
                comment: Self.pair("#93A1A1", "#586E75"),
                type: Self.pair("#B58900", "#B58900"),
                number: Self.pair("#D33682", "#D33682"),
                function: Self.pair("#268BD2", "#268BD2"),
                plain: ink
            )
        case .warm:
            return SyntaxColorPalette(
                keyword: Self.pair("#8F3F71", "#D3869B"),
                string: Self.pair("#5E7A32", "#B8BB26"),
                comment: Self.pair("#928374", "#928374"),
                type: Self.pair("#B57614", "#FABD2F"),
                number: Self.pair("#AF3A03", "#FE8019"),
                function: Self.pair("#076678", "#83A598"),
                plain: ink
            )
        case .system, .paper, .midnight, .graphite, .community:
            return SyntaxColorPalette(
                keyword: Self.pair("#9B2393", "#FC5FA3"),
                string: Self.pair("#C41A16", "#FC6A5D"),
                comment: Self.pair("#6C7986", "#7F8C98"),
                type: Self.pair("#1C464A", "#5DD8FF"),
                number: Self.pair("#1C00CF", "#D0BF69"),
                function: Self.pair("#326D74", "#67B7A4"),
                plain: ink
            )
        }
    }

    var readingFont: Font.Design {
        switch self {
        case .warm, .solarized, .newsprint: .serif
        case .leafspan, .lapis, .matcha, .system, .paper, .midnight, .graphite, .nord, .catppuccin, .tokyoNight, .obsidian: .default
        case .community(let package): package.typography.design
        }
    }

    var brandAccent: Color {
        Self.adaptive(
            light: Self.rgb(0.722, 0.475, 0.310),
            dark: Self.rgb(0.910, 0.694, 0.549)
        )
    }

    var brandAccentFill: Color {
        Self.adaptive(
            light: NSColor(srgbRed: 0.910, green: 0.694, blue: 0.549, alpha: 0.16),
            dark: NSColor(srgbRed: 0.910, green: 0.694, blue: 0.549, alpha: 0.20)
        )
    }

    var splitPreviewWash: Color {
        Self.adaptive(
            light: NSColor(srgbRed: 0.15, green: 0.13, blue: 0.11, alpha: 0.018),
            dark: NSColor(srgbRed: 1.0, green: 0.98, blue: 0.95, alpha: 0.022)
        )
    }

    static func restored(_ value: String) -> NotesTheme {
        NotesTheme(rawValue: value) ?? .leafspan
    }

    /// Exports any built-in or community theme as a valid v2 `.leafspan-theme` JSON package
    /// so developers and users have an immediately editable starter template.
    func exportStarterPackage() -> CommunityReadingTheme {
        NotesThemeStarterPackageBuilder.build(for: self)
    }

    var sharedExportTheme: LeafspanCommunityTheme {
        NotesThemeStarterPackageBuilder.buildSharedExportTheme(for: self)
    }
}

/// Complete typography decisions live with the preset, independent of its color scheme.
/// Users adjust relative offsets rather than creating another persistent style authority.
struct ReadingTypography {
    let design: Font.Design
    let bodySize: Double
    let heading1: Double
    let heading2: Double
    let heading3: Double
    let headingWeight: Font.Weight
    let lineSpacing: Double
    let paragraphSpacing: Double
    let headingSpacing: Double
    let pageWidth: CGFloat
    let quoteInset: CGFloat
    let codePadding: CGFloat
    let codeCorner: CGFloat
    let listSpacing: Double
}

extension NotesTheme {
    var typography: ReadingTypography {
        switch self {
        case .leafspan, .lapis, .matcha:
            ReadingTypography(
                design: .default, bodySize: 17,
                heading1: 2.16, heading2: 1.52, heading3: 1.17,
                headingWeight: .semibold, lineSpacing: 0.40,
                paragraphSpacing: 1.30, headingSpacing: 1.72,
                pageWidth: 725, quoteInset: 14, codePadding: 16,
                codeCorner: 9, listSpacing: 0.34
            )
        case .newsprint:
            ReadingTypography(
                design: .serif, bodySize: 17.5,
                heading1: 2.12, heading2: 1.48, heading3: 1.20,
                headingWeight: .semibold, lineSpacing: 0.44,
                paragraphSpacing: 1.42, headingSpacing: 1.82,
                pageWidth: 690, quoteInset: 16, codePadding: 18,
                codeCorner: 6, listSpacing: 0.36
            )
        case .system:
            ReadingTypography(
                design: .default, bodySize: 17,
                heading1: 2.16, heading2: 1.52, heading3: 1.17,
                headingWeight: .medium, lineSpacing: 0.38,
                paragraphSpacing: 1.24, headingSpacing: 1.72,
                pageWidth: 735, quoteInset: 12, codePadding: 16,
                codeCorner: 8, listSpacing: 0.34
            )
        case .paper:
            ReadingTypography(
                design: .rounded, bodySize: 16.5,
                heading1: 2.22, heading2: 1.58, heading3: 1.24,
                headingWeight: .bold, lineSpacing: 0.40,
                paragraphSpacing: 1.35, headingSpacing: 1.65,
                pageWidth: 715, quoteInset: 14, codePadding: 18,
                codeCorner: 8, listSpacing: 0.34
            )
        case .warm, .solarized:
            ReadingTypography(
                design: .serif, bodySize: 17.5,
                heading1: 2.08, heading2: 1.47, heading3: 1.20,
                headingWeight: .medium, lineSpacing: 0.43,
                paragraphSpacing: 1.44, headingSpacing: 1.85,
                pageWidth: 685, quoteInset: 16, codePadding: 18,
                codeCorner: 8, listSpacing: 0.36
            )
        case .midnight:
            ReadingTypography(
                design: .monospaced, bodySize: 15.5,
                heading1: 1.80, heading2: 1.36, heading3: 1.12,
                headingWeight: .semibold, lineSpacing: 0.26,
                paragraphSpacing: 1.02, headingSpacing: 1.30,
                pageWidth: 790, quoteInset: 12, codePadding: 14,
                codeCorner: 8, listSpacing: 0.24
            )
        case .graphite, .nord, .catppuccin, .tokyoNight, .obsidian:
            ReadingTypography(
                design: .default, bodySize: 16.5,
                heading1: 2.04, heading2: 1.46, heading3: 1.18,
                headingWeight: .semibold, lineSpacing: 0.36,
                paragraphSpacing: 1.28, headingSpacing: 1.60,
                pageWidth: 745, quoteInset: 14, codePadding: 16,
                codeCorner: 9, listSpacing: 0.30
            )
        case .community(let package): package.typography.reading
        }
    }

    /// Returns the trimmed font name only when installed on this Mac; otherwise nil so callers fall back to `fontDesign`.
    static func resolvedCustomFontName(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return NSFont(name: trimmed, size: 14) != nil ? trimmed : nil
    }

    var headingFontName: String? {
        if case .community(let package) = self {
            return Self.resolvedCustomFontName(package.typography.headingFontName)
        }
        return nil
    }
    var bodyFontName: String? {
        if case .community(let package) = self {
            return Self.resolvedCustomFontName(package.typography.bodyFontName)
        }
        return nil
    }
    var codeFontName: String? {
        if case .community(let package) = self {
            return Self.resolvedCustomFontName(package.typography.codeFontName)
        }
        return nil
    }
    var headingLetterSpacing: Double {
        if case .community(let package) = self {
            return package.typography.headingLetterSpacing ?? 0
        }
        switch self {
        case .newsprint: return -0.01
        case .lapis: return -0.005
        default: return 0
        }
    }
    var headingTransform: ReadingHeadingTransform {
        if case .community(let package) = self,
           package.typography.headingTransform == "uppercase" {
            return .uppercase
        }
        return .none
    }
    var headingDesign: Font.Design {
        if case .community(let package) = self { return package.typography.design }
        return self == .system || self == .leafspan ? .serif : typography.design
    }
    var heading1Alignment: ReadingHeadingAlignment {
        if case .community(let package) = self,
           package.typography.heading1Alignment == "center" {
            return .center
        }
        return .leading
    }
    var heading1Weight: Font.Weight {
        if case .community(let package) = self,
           let raw = package.typography.heading1Weight {
            return CommunityReadingTheme.Typography.resolvedWeight(raw)
        }
        return typography.headingWeight
    }
    var heading2Weight: Font.Weight {
        if case .community(let package) = self,
           let raw = package.typography.heading2Weight {
            return CommunityReadingTheme.Typography.resolvedWeight(raw)
        }
        return typography.headingWeight
    }
    var heading3Weight: Font.Weight {
        if case .community(let package) = self,
           let raw = package.typography.heading3Weight {
            return CommunityReadingTheme.Typography.resolvedWeight(raw)
        }
        return .semibold
    }
    var headingColor: Color {
        if case .community(let package) = self,
           let headingColor = package.blocks.headingColor {
            return headingColor.color()
        }
        switch self {
        case .lapis: return Self.pair("#214A7B", "#9AC2F5")
        case .matcha: return Self.pair("#2B5239", "#9ED1AF")
        case .newsprint: return Self.pair("#221E1A", "#F0E8D8")
        case .leafspan: return Self.pair("#2E2219", "#F5EBDF")
        case .nord: return Self.pair("#3B526E", "#88C0D0")
        case .catppuccin: return Self.pair("#4C4F69", "#CBA6F7")
        case .tokyoNight: return Self.pair("#24283B", "#7AA2F7")
        case .obsidian: return Self.pair("#2D235A", "#C4B5FD")
        case .solarized: return Self.pair("#073642", "#93A1A1")
        default: return ink
        }
    }
    var heading1RuleStyle: ReadingHeadingStyle {
        if case .community(let package) = self,
           package.blocks.heading1RuleStyle == "underlined" {
            return .underlined
        }
        if self == .newsprint { return .underlined }
        return .none
    }
    var heading2RuleStyle: ReadingHeadingStyle {
        if case .community(let package) = self,
           let rule = package.blocks.heading2RuleStyle {
            switch rule {
            case "underlined": return .underlined
            case "accentBar": return .accentBar
            default: return .none
            }
        }
        switch self {
        case .lapis, .nord: return .accentBar
        case .newsprint, .leafspan, .matcha: return .underlined
        default: return .none
        }
    }
    var headingRuleColor: Color {
        if case .community(let package) = self,
           let ruleColor = package.blocks.headingRuleColor {
            return ruleColor.color()
        }
        return chromeAccent.opacity(0.22)
    }
    var inlineCodeColor: Color {
        if case .community(let package) = self,
           let color = package.blocks.inlineCodeColor {
            return color.color()
        }
        switch self {
        case .leafspan: return Self.pair("#9E4F28", "#F1BD99")
        case .lapis: return Self.pair("#245085", "#93C5FD")
        case .matcha: return Self.pair("#2F5E42", "#96D1AA")
        case .newsprint: return Self.pair("#5E4230", "#E0BD99")
        case .nord: return Self.pair("#4C6B94", "#88C0D0")
        case .tokyoNight: return Self.pair("#6D40B5", "#BB9AF7")
        case .warm: return Self.pair("#7A4A24", "#E0A45A")
        default: return ink
        }
    }
    var tableHeaderBackground: Color {
        if case .community(let package) = self,
           let bg = package.blocks.tableHeaderBackground {
            return bg.color()
        }
        switch self {
        case .lapis, .matcha, .nord: return chromeAccent.opacity(0.08)
        default: return codeBackground.opacity(0.88)
        }
    }
    var tableStripeBackground: Color {
        if case .community(let package) = self,
           let bg = package.blocks.tableStripeBackground {
            return bg.color()
        }
        return ink.opacity(0.028)
    }
    var tableBorderColor: Color {
        if case .community(let package) = self,
           let color = package.blocks.tableBorderColor {
            return color.color()
        }
        return ink.opacity(0.14)
    }
    var horizontalRuleColor: Color {
        if case .community(let package) = self,
           let color = package.blocks.horizontalRuleColor {
            return color.color()
        }
        return headingRuleColor
    }
    var blockquoteBackground: Color {
        if case .community(let package) = self,
           let bg = package.blocks.blockquoteBackground {
            return bg.color()
        }
        switch self {
        case .lapis: return chromeAccent.opacity(0.065)
        case .matcha: return chromeAccent.opacity(0.070)
        case .newsprint: return ink.opacity(0.038)
        case .leafspan: return chromeAccent.opacity(0.055)
        default: return ink.opacity(0.032)
        }
    }
    var blockquoteBorderColor: Color {
        if case .community(let package) = self,
           let border = package.blocks.blockquoteBorderColor {
            return border.color()
        }
        switch self {
        case .lapis, .matcha, .leafspan, .newsprint, .nord, .catppuccin, .tokyoNight, .obsidian, .solarized:
            return chromeAccent.opacity(0.62)
        default:
            return chromeAccent.opacity(0.48)
        }
    }
    var quoteCornerRadius: CGFloat {
        if case .community(let package) = self,
           let radius = package.blocks.blockquoteCornerRadius {
            return CGFloat(radius)
        }
        return 8
    }
    var listMarkerColor: Color {
        if case .community(let package) = self,
           let color = package.blocks.listMarkerColor {
            return color.color()
        }
        return ink.opacity(0.45)
    }
    var quoteRuleWidth: CGFloat {
        if case .community(let package) = self { return CGFloat(package.blocks.quoteRuleWidth) }
        return self == .warm || self == .newsprint ? 2 : 2.5
    }
    var quoteRuleOpacity: Double {
        if case .community = self { return 0.30 }
        return self == .midnight || self == .graphite ? 0.42 : 0.28
    }
    var quoteTextOpacity: Double {
        if case .community(let package) = self { return package.blocks.quoteOpacity }
        return self == .warm || self == .newsprint ? 0.84 : 0.80
    }
    var quoteItalic: Bool {
        if case .community(let package) = self { return package.blocks.quoteItalic }
        return self == .warm || self == .newsprint
    }
    var inlineCodeScale: Double {
        if case .community(let package) = self { return package.blocks.inlineCodeScale }
        return self == .midnight || self == .graphite ? 0.94 : 0.88
    }
    var codeBlockScale: Double {
        if case .community(let package) = self { return package.blocks.codeBlockScale }
        return self == .midnight || self == .graphite ? 0.92 : 0.86
    }
}

enum ReadingHeadingStyle: Equatable {
    case none
    case underlined
    case accentBar
}

enum ReadingHeadingAlignment: Equatable {
    case leading
    case center
}

enum ReadingHeadingTransform: Equatable {
    case none
    case uppercase
}
