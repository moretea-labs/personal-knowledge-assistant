import LeafspanShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum IPadThemePreset: String, CaseIterable, Identifiable, Equatable {
    case leafspan
    case lapis
    case newsprint
    case matcha
    case paper
    case warm
    case system
    case midnight
    case graphite
    case nord
    case catppuccin
    case tokyoNight = "tokyo-night"
    case obsidian
    case solarized

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .leafspan: String(localized: "Leafspan")
        case .lapis: String(localized: "Lapis")
        case .newsprint: String(localized: "Newsprint")
        case .matcha: String(localized: "Matcha")
        case .paper: String(localized: "Paper")
        case .warm: String(localized: "Warm")
        case .system: String(localized: "System")
        case .midnight: String(localized: "Midnight")
        case .graphite: String(localized: "Graphite")
        case .nord: String(localized: "Nord")
        case .catppuccin: String(localized: "Catppuccin")
        case .tokyoNight: String(localized: "Tokyo Night")
        case .obsidian: String(localized: "Obsidian")
        case .solarized: String(localized: "Solarized")
        }
    }

    var symbolName: String {
        switch self {
        case .leafspan: "leaf"
        case .lapis: "book.pages"
        case .newsprint: "newspaper"
        case .matcha: "cup.and.heat.waves"
        case .paper: "doc.text"
        case .warm: "sun.max"
        case .system: "ipad"
        case .midnight: "moon.stars"
        case .graphite: "circle.lefthalf.filled"
        case .nord: "snowflake"
        case .catppuccin: "cup.and.saucer"
        case .tokyoNight: "sparkles"
        case .obsidian: "cube"
        case .solarized: "sun.horizon"
        }
    }

    private struct Palette {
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
        let mindMapBranchPalette: [Color]
    }

    static func hexColor(_ hex: String) -> UIColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    static func pair(_ lightHex: String, _ darkHex: String) -> Color {
        let light = hexColor(lightHex)
        let dark = hexColor(darkHex)
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    private static func makePalette(
        canvas: Color,
        sidebarCanvas: Color,
        surface: Color,
        codeBackground: Color,
        ink: Color,
        accent: Color
    ) -> Palette {
        Palette(
            canvas: canvas,
            sidebarCanvas: sidebarCanvas,
            surface: surface,
            codeBackground: codeBackground,
            ink: ink,
            secondaryInk: ink.opacity(0.62),
            mutedInk: ink.opacity(0.42),
            accent: accent,
            hairline: ink.opacity(0.09),
            selectionFill: accent.opacity(0.12),
            quoteBar: accent.opacity(0.65),
            mindMapBranchPalette: [
                accent,
                pair("#2E7D63", "#64C5A3"),
                pair("#A85B2A", "#E39B66"),
                pair("#6853A6", "#A994EA"),
                pair("#B14B5C", "#E88B9A"),
                pair("#3A748A", "#7ABFD6"),
            ]
        )
    }

    private static let palettes: [IPadThemePreset: Palette] = [
        .leafspan: makePalette(
            canvas: pair("#F7F3EE", "#1F1B18"),
            sidebarCanvas: pair("#EFE9E2", "#181512"),
            surface: pair("#ECE4DC", "#2A2420"),
            codeBackground: pair("#EFE7DF", "#2A241F"),
            ink: pair("#2E2620", "#EFE7DF"),
            accent: pair("#A65E33", "#E8B18C")
        ),
        .lapis: makePalette(
            canvas: pair("#FAFBFD", "#151A22"),
            sidebarCanvas: pair("#F1F4F9", "#10141B"),
            surface: pair("#EDF1F7", "#1D2430"),
            codeBackground: pair("#EEF2F7", "#1F2633"),
            ink: pair("#263242", "#DFE6F0"),
            accent: pair("#2F5F98", "#7FB2F0")
        ),
        .newsprint: makePalette(
            canvas: pair("#F4F0E6", "#1D1B18"),
            sidebarCanvas: pair("#ECE6D9", "#171513"),
            surface: pair("#E9E2D4", "#272420"),
            codeBackground: pair("#EAE3D6", "#292521"),
            ink: pair("#2B2723", "#EAE3D5"),
            accent: pair("#6E4F3A", "#D9B48F")
        ),
        .matcha: makePalette(
            canvas: pair("#F5F7F0", "#181F1A"),
            sidebarCanvas: pair("#ECEFE5", "#131815"),
            surface: pair("#E7ECE0", "#222B24"),
            codeBackground: pair("#E8EDE2", "#242D26"),
            ink: pair("#273329", "#E1ECE2"),
            accent: pair("#3A6B4C", "#8BC49E")
        ),
        .system: makePalette(
            canvas: Color(uiColor: .systemBackground),
            sidebarCanvas: Color(uiColor: .secondarySystemBackground),
            surface: Color(uiColor: .secondarySystemBackground),
            codeBackground: Color(uiColor: .tertiarySystemBackground),
            ink: .primary,
            accent: .accentColor
        ),
        .paper: makePalette(
            canvas: pair("#FFFEFD", "#1B1D20"),
            sidebarCanvas: pair("#F6F6F4", "#151719"),
            surface: pair("#F5F5F2", "#23262A"),
            codeBackground: pair("#F2F4F6", "#25292E"),
            ink: pair("#232933", "#E8EBF0"),
            accent: pair("#2E5C94", "#78B3F5")
        ),
        .warm: makePalette(
            canvas: pair("#F8F2E6", "#221D17"),
            sidebarCanvas: pair("#F1E9D9", "#1B1712"),
            surface: pair("#EFE7D6", "#2B241C"),
            codeBackground: pair("#EBE2D3", "#30281F"),
            ink: pair("#3F372E", "#EDE0C9"),
            accent: pair("#8C5123", "#DF9E58")
        ),
        .midnight: makePalette(
            canvas: pair("#F6F8FA", "#1C2024"),
            sidebarCanvas: pair("#EDF2F6", "#161A1E"),
            surface: pair("#EBF0F5", "#242930"),
            codeBackground: pair("#E6EBF0", "#262C34"),
            ink: pair("#1E2A34", "#E0E6E8"),
            accent: pair("#1A6B8F", "#78BAD1")
        ),
        .graphite: makePalette(
            canvas: pair("#F5F6F4", "#202123"),
            sidebarCanvas: pair("#ECEDE9", "#191A1C"),
            surface: pair("#EAECE7", "#282A2D"),
            codeBackground: pair("#E6E8E3", "#2A2C2F"),
            ink: pair("#242724", "#E9EAE6"),
            accent: pair("#7D5417", "#EBB863")
        ),
        .nord: makePalette(
            canvas: pair("#ECEFF4", "#2E3440"),
            sidebarCanvas: pair("#E3E8F0", "#262B36"),
            surface: pair("#E2E7F0", "#353C4A"),
            codeBackground: pair("#E5E9F0", "#3B4252"),
            ink: pair("#2E3440", "#ECEFF4"),
            accent: pair("#5E81AC", "#88C0D0")
        ),
        .catppuccin: makePalette(
            canvas: pair("#EFF1F5", "#1E1E2E"),
            sidebarCanvas: pair("#E6E9EF", "#181825"),
            surface: pair("#E5E8F0", "#262637"),
            codeBackground: pair("#E6E9EF", "#262637"),
            ink: pair("#4C4F69", "#CDD6F4"),
            accent: pair("#1E66F5", "#89B4FA")
        ),
        .tokyoNight: makePalette(
            canvas: pair("#F0F2F8", "#1A1B26"),
            sidebarCanvas: pair("#E6E9F2", "#14151E"),
            surface: pair("#E4E8F3", "#232638"),
            codeBackground: pair("#E4E8F3", "#24283B"),
            ink: pair("#24283B", "#C0CAF5"),
            accent: pair("#2E7DE9", "#7AA2F7")
        ),
        .obsidian: makePalette(
            canvas: pair("#FAFAFC", "#141418"),
            sidebarCanvas: pair("#F2F2F6", "#0F0F13"),
            surface: pair("#F0F0F5", "#1D1D24"),
            codeBackground: pair("#F0F0F5", "#1E1E24"),
            ink: pair("#1E1E24", "#E6E6EE"),
            accent: pair("#6C47FF", "#A78BFA")
        ),
        .solarized: makePalette(
            canvas: pair("#FDF6E3", "#002B36"),
            sidebarCanvas: pair("#F5EDD6", "#00222B"),
            surface: pair("#F3EBD3", "#073642"),
            codeBackground: pair("#EEE8D5", "#073642"),
            ink: pair("#334950", "#C8D4D4"),
            accent: pair("#268BD2", "#2AA198")
        ),
    ]

    private var palette: Palette {
        Self.palettes[self] ?? Self.palettes[.leafspan]!
    }

    var canvas: Color { palette.canvas }
    var sidebarCanvas: Color { palette.sidebarCanvas }
    var surface: Color { palette.surface }
    var codeBackground: Color { palette.codeBackground }
    var ink: Color { palette.ink }
    var secondaryInk: Color { palette.secondaryInk }
    var mutedInk: Color { palette.mutedInk }
    var accent: Color { palette.accent }
    var hairline: Color { palette.hairline }
    var selectionFill: Color { palette.selectionFill }
    var quoteBar: Color { palette.quoteBar }
    var mindMapBranchPalette: [Color] { palette.mindMapBranchPalette }

    var headingColor: Color {
        switch self {
        case .lapis: Self.pair("#214A7B", "#9AC2F5")
        case .matcha: Self.pair("#2B5239", "#9ED1AF")
        case .newsprint: Self.pair("#221E1A", "#F0E8D8")
        case .leafspan: Self.pair("#2E2219", "#F5EBDF")
        case .nord: Self.pair("#3B526E", "#88C0D0")
        case .catppuccin: Self.pair("#4C4F69", "#CBA6F7")
        case .tokyoNight: Self.pair("#24283B", "#7AA2F7")
        case .obsidian: Self.pair("#2D235A", "#C4B5FD")
        case .solarized: Self.pair("#073642", "#93A1A1")
        default: ink
        }
    }

    var headingDesign: Font.Design {
        switch self {
        case .leafspan, .system, .newsprint, .warm, .solarized: .serif
        case .paper: .rounded
        case .midnight: .monospaced
        default: .default
        }
    }

    var heading1Scale: CGFloat {
        switch self {
        case .paper: 1.88
        case .leafspan, .lapis, .matcha, .newsprint: 1.80
        case .midnight: 1.56
        default: 1.72
        }
    }

    var heading2Scale: CGFloat {
        switch self {
        case .paper: 1.48
        case .leafspan, .lapis, .matcha, .newsprint: 1.44
        case .midnight: 1.30
        default: 1.38
        }
    }

    var heading3Scale: CGFloat {
        switch self {
        case .paper: 1.22
        case .leafspan, .lapis, .matcha, .newsprint: 1.18
        case .midnight: 1.12
        default: 1.16
        }
    }

    var headingWeight: Font.Weight {
        switch self {
        case .paper: .bold
        case .system, .warm, .solarized: .medium
        default: .semibold
        }
    }

    var heading1RuleStyle: IPadHeadingRuleStyle {
        self == .newsprint ? .underlined : .none
    }

    var heading2RuleStyle: IPadHeadingRuleStyle {
        switch self {
        case .lapis, .nord: .accentBar
        case .leafspan, .newsprint, .matcha: .underlined
        default: .none
        }
    }

    var inlineCodeColor: Color {
        switch self {
        case .leafspan: Self.pair("#9E4F28", "#F1BD99")
        case .lapis: Self.pair("#245085", "#93C5FD")
        case .matcha: Self.pair("#2F5E42", "#96D1AA")
        case .newsprint: Self.pair("#5E4230", "#E0BD99")
        case .nord: Self.pair("#4C6B94", "#88C0D0")
        case .tokyoNight: Self.pair("#6D40B5", "#BB9AF7")
        case .warm: Self.pair("#7A4A24", "#E0A45A")
        default: ink
        }
    }

    var linkColor: Color {
        switch self {
        case .leafspan: Self.pair("#9E542B", "#E8B18C")
        case .lapis: Self.pair("#2B5C99", "#8AB8F0")
        case .newsprint: Self.pair("#5C4634", "#D8B998")
        case .matcha: Self.pair("#2F6444", "#8CCEA4")
        case .warm: Self.pair("#8C5523", "#E2AA66")
        case .nord: Self.pair("#4C6B94", "#88C0D0")
        case .catppuccin: Self.pair("#6E48B8", "#B4BEFE")
        case .tokyoNight: Self.pair("#3B5FC8", "#7AA2F7")
        case .obsidian: Self.pair("#6D4AFF", "#B4A0FF")
        case .solarized: Self.pair("#268BD2", "#58A6FF")
        case .system: Color(uiColor: .link)
        default: accent
        }
    }

    var blockquoteBackground: Color {
        switch self {
        case .lapis: accent.opacity(0.065)
        case .matcha: accent.opacity(0.070)
        case .newsprint: ink.opacity(0.042)
        case .leafspan: accent.opacity(0.055)
        default: surface
        }
    }

    var blockquoteItalic: Bool {
        self == .warm || self == .newsprint
    }

    var codeBlockScale: CGFloat {
        (self == .midnight || self == .graphite) ? 0.92 : 0.86
    }

    var codePadding: CGFloat {
        switch self {
        case .newsprint, .paper, .warm, .solarized: 18
        case .midnight: 14
        default: 16
        }
    }

    var codeCorner: CGFloat {
        switch self {
        case .newsprint: 6
        case .leafspan, .lapis, .matcha, .graphite, .nord, .catppuccin, .tokyoNight, .obsidian: 9
        default: 8
        }
    }

    var quoteRuleWidth: CGFloat {
        (self == .warm || self == .newsprint) ? 2.0 : 2.5
    }

    var quoteOpacity: Double {
        (self == .warm || self == .newsprint) ? 0.84 : 0.80
    }

    var paragraphSpacing: Double {
        switch self {
        case .leafspan, .lapis, .matcha: 1.30
        case .newsprint: 1.42
        case .system: 1.24
        case .paper: 1.35
        case .warm, .solarized: 1.44
        case .midnight: 1.02
        case .graphite, .nord, .catppuccin, .tokyoNight, .obsidian: 1.28
        }
    }

    var headingSpacing: Double {
        switch self {
        case .leafspan, .lapis, .matcha: 1.72
        case .newsprint: 1.82
        case .system: 1.72
        case .paper: 1.65
        case .warm, .solarized: 1.85
        case .midnight: 1.30
        case .graphite, .nord, .catppuccin, .tokyoNight, .obsidian: 1.60
        }
    }
}

enum IPadReadingFontStyle: String, CaseIterable, Identifiable {
    case sans
    case serif
    case rounded

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sans: String(localized: "Sans")
        case .serif: String(localized: "Serif")
        case .rounded: String(localized: "Rounded")
        }
    }

    var fontDesign: Font.Design {
        switch self {
        case .sans: .default
        case .serif: .serif
        case .rounded: .rounded
        }
    }
}

enum IPadReadingScale: String, CaseIterable, Identifiable {
    case small
    case compact
    case comfortable
    case large

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .small: String(localized: "Small")
        case .compact: String(localized: "Compact")
        case .comfortable: String(localized: "Comfortable")
        case .large: String(localized: "Large")
        }
    }

    var bodyPointSize: CGFloat {
        switch self {
        case .small: 13.5
        case .compact: 15.0
        case .comfortable: 17.0
        case .large: 19.0
        }
    }

    var lineSpacing: CGFloat {
        switch self {
        case .small: 4.5
        case .compact: 5.5
        case .comfortable: 7.0
        case .large: 8.5
        }
    }

    var maxReadingWidth: CGFloat {
        switch self {
        case .small: 700
        case .compact: 720
        case .comfortable: 740
        case .large: 780
        }
    }
}

enum IPadColorSchemePreference: String, CaseIterable, Identifiable, Equatable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum IPadThemeSelection: Hashable {
    case preset(IPadThemePreset)
    case community(String)
}

@MainActor
final class IPadAppearanceStore: ObservableObject {
    @AppStorage("leafspan.ipad.themePreset") private var storedTheme = IPadThemePreset.leafspan.rawValue {
        didSet { objectWillChange.send() }
    }
    @AppStorage("leafspan.ipad.communityThemeID") private var storedCommunityThemeID = "" {
        didSet { objectWillChange.send() }
    }
    @AppStorage("leafspan.ipad.colorSchemePreference") private var storedColorScheme = IPadColorSchemePreference.system.rawValue {
        didSet { objectWillChange.send() }
    }
    @AppStorage("leafspan.ipad.fontStyle") private var storedFontStyle = IPadReadingFontStyle.sans.rawValue {
        didSet { objectWillChange.send() }
    }
    @AppStorage("leafspan.ipad.readingScale") private var storedReadingScale = IPadReadingScale.comfortable.rawValue {
        didSet { objectWillChange.send() }
    }

    @Published private(set) var installedCommunityThemes: [LeafspanCommunityTheme] = []
    private let communityStore: LeafspanCommunityThemeStore

    init(
        userDefaults: UserDefaults = .standard,
        communityStore: LeafspanCommunityThemeStore = .applicationDefault,
        loadInstalledAsync: Bool = true
    ) {
        self.communityStore = communityStore
        _storedTheme = AppStorage(wrappedValue: IPadThemePreset.leafspan.rawValue, "leafspan.ipad.themePreset", store: userDefaults)
        _storedCommunityThemeID = AppStorage(wrappedValue: "", "leafspan.ipad.communityThemeID", store: userDefaults)
        _storedColorScheme = AppStorage(wrappedValue: IPadColorSchemePreference.system.rawValue, "leafspan.ipad.colorSchemePreference", store: userDefaults)
        _storedFontStyle = AppStorage(wrappedValue: IPadReadingFontStyle.sans.rawValue, "leafspan.ipad.fontStyle", store: userDefaults)
        _storedReadingScale = AppStorage(wrappedValue: IPadReadingScale.comfortable.rawValue, "leafspan.ipad.readingScale", store: userDefaults)

        if loadInstalledAsync {
            Task { @MainActor [weak self] in
                let loaded = await Task.detached(priority: .utility) {
                    communityStore.installed()
                }.value
                self?.installedCommunityThemes = loaded
            }
        }
    }

    var colorSchemePreference: IPadColorSchemePreference {
        get { IPadColorSchemePreference(rawValue: storedColorScheme) ?? .system }
        set { storedColorScheme = newValue.rawValue }
    }

    var preferredColorScheme: ColorScheme? { colorSchemePreference.colorScheme }

    var themePreset: IPadThemePreset {
        get { IPadThemePreset(rawValue: storedTheme) ?? .leafspan }
        set {
            storedTheme = newValue.rawValue
            storedCommunityThemeID = ""
        }
    }

    var activeCommunityTheme: LeafspanCommunityTheme? {
        guard !storedCommunityThemeID.isEmpty else { return nil }
        return installedCommunityThemes.first(where: { $0.id == storedCommunityThemeID })
            ?? communityStore.load(id: storedCommunityThemeID)
    }

    var themeSelection: IPadThemeSelection {
        get {
            if let community = activeCommunityTheme {
                return .community(community.id)
            }
            return .preset(themePreset)
        }
        set {
            switch newValue {
            case .preset(let preset):
                selectPreset(preset)
            case .community(let id):
                if let match = installedCommunityThemes.first(where: { $0.id == id })
                    ?? communityStore.load(id: id) {
                    selectCommunityTheme(match)
                }
            }
        }
    }

    /// Installed community themes plus the currently active community theme (even before async reload completes)
    /// so SwiftUI Pickers always have a matching tag for `themeSelection`.
    var pickerCommunityThemes: [LeafspanCommunityTheme] {
        var items = installedCommunityThemes
        if let active = activeCommunityTheme,
           !items.contains(where: { $0.id == active.id }) {
            items.append(active)
        }
        return items
    }

    var theme: IPadActiveTheme {
        if let community = activeCommunityTheme {
            return .from(community: community, fallback: themePreset)
        }
        return .from(preset: themePreset)
    }

    func selectPreset(_ preset: IPadThemePreset) {
        storedTheme = preset.rawValue
        storedCommunityThemeID = ""
    }

    func selectCommunityTheme(_ community: LeafspanCommunityTheme) {
        storedCommunityThemeID = community.id
    }

    func reloadCommunityThemes() {
        installedCommunityThemes = communityStore.installed()
        if !storedCommunityThemeID.isEmpty,
           !installedCommunityThemes.contains(where: { $0.id == storedCommunityThemeID }) {
            storedCommunityThemeID = ""
        }
    }

    @discardableResult
    func importCommunityTheme(from url: URL) throws -> LeafspanCommunityTheme {
        let imported = try communityStore.importFile(url)
        installedCommunityThemes = communityStore.installed()
        storedCommunityThemeID = imported.id
        return imported
    }

    @discardableResult
    func importTyporaCSS(from url: URL) throws -> TyporaThemeConversionResult {
        let result = try communityStore.importTyporaCSS(url)
        installedCommunityThemes = communityStore.installed()
        storedCommunityThemeID = result.theme.id
        return result
    }

    func localizedThemeError(_ error: Error, locale: Locale) -> String {
        let language = LeafspanStudyLanguage.resolve(locale: locale)
        return LeafspanCommunityThemeStore.localizedErrorMessage(for: error, language: language)
            ?? error.localizedDescription
    }

    func deleteCommunityTheme(id: String) throws {
        try communityStore.delete(id: id)
        if storedCommunityThemeID == id { storedCommunityThemeID = "" }
        installedCommunityThemes = communityStore.installed()
    }

    var sharedExportTheme: LeafspanCommunityTheme {
        if let community = activeCommunityTheme {
            return community
        }
        return theme.sharedExportTheme(fontStyle: fontStyle, readingScale: readingScale)
    }

    func exportStarterThemeTempURL() throws -> URL {
        let candidate = activeCommunityTheme
            ?? theme.sharedExportTheme(fontStyle: fontStyle, readingScale: readingScale, idPrefix: "starter")
        let starter = candidate.validationError() == nil ? candidate : LeafspanCommunityTheme.starterTemplate()
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(starter.id).\(LeafspanCommunityTheme.fileExtension)")
        try communityStore.export(starter, to: outURL)
        return outURL
    }

    var fontStyle: IPadReadingFontStyle {
        get { IPadReadingFontStyle(rawValue: storedFontStyle) ?? .sans }
        set { storedFontStyle = newValue.rawValue }
    }

    var readingScale: IPadReadingScale {
        get { IPadReadingScale(rawValue: storedReadingScale) ?? .comfortable }
        set { storedReadingScale = newValue.rawValue }
    }

    func bodyFont(weight: Font.Weight = .regular) -> Font {
        if fontStyle == .sans, let customName = theme.bodyFontName {
            return .custom(customName, size: readingScale.bodyPointSize).weight(weight)
        }
        let design = fontStyle == .sans ? theme.bodyDesign : fontStyle.fontDesign
        return .system(size: readingScale.bodyPointSize, weight: weight, design: design)
    }

    func headingFont(level: Int) -> Font {
        let base = readingScale.bodyPointSize
        let scale: CGFloat
        let weight: Font.Weight
        switch level {
        case 1:
            scale = theme.heading1Scale
            weight = theme.heading1Weight
        case 2:
            scale = theme.heading2Scale
            weight = theme.heading2Weight
        case 3:
            scale = theme.heading3Scale
            weight = theme.heading3Weight
        case 4:
            scale = theme.heading4Scale
            weight = .medium
        case 5:
            scale = theme.heading5Scale
            weight = .medium
        default:
            scale = theme.heading6Scale
            weight = .medium
        }
        let size = (base * scale).rounded()
        if fontStyle == .sans, let customName = theme.headingFontName {
            return .custom(customName, size: size).weight(weight)
        }
        let design = fontStyle == .sans ? theme.headingDesign : fontStyle.fontDesign
        return .system(size: size, weight: weight, design: design)
    }
}

struct IPadFloatingGlassPill<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var appearance: IPadAppearanceStore
    let cornerRadius: CGFloat
    @ViewBuilder let content: Content

    init(cornerRadius: CGFloat = 18, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(appearance.theme.canvas.opacity(colorScheme == .dark ? 0.30 : 0.45))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                    )
            }
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.08), radius: colorScheme == .dark ? 10 : 12, y: 4)
    }
}

extension LeafspanDocumentKind {
    func iPadTint(theme: IPadThemePreset) -> Color {
        iPadTint(theme: .from(preset: theme))
    }

    func iPadTint(theme: IPadActiveTheme) -> Color {
        switch self {
        case .folder:
            return theme.secondaryInk
        case .markdown:
            return theme.accent
        case .pdf:
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.90, green: 0.50, blue: 0.45, alpha: 1)
                    : UIColor(red: 0.74, green: 0.28, blue: 0.24, alpha: 1)
            })
        case .mindMap:
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.44, green: 0.78, blue: 0.66, alpha: 1)
                    : UIColor(red: 0.16, green: 0.52, blue: 0.41, alpha: 1)
            })
        case .handwritten:
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.72, green: 0.58, blue: 0.94, alpha: 1)
                    : UIColor(red: 0.44, green: 0.28, blue: 0.74, alpha: 1)
            })
        case .image:
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.88, green: 0.68, blue: 0.36, alpha: 1)
                    : UIColor(red: 0.72, green: 0.49, blue: 0.15, alpha: 1)
            })
        case .other:
            return theme.mutedInk
        }
    }

    var iPadSymbolName: String {
        switch self {
        case .folder: "folder.fill"
        case .markdown: "doc.text"
        case .pdf: "doc.richtext"
        case .image: "photo"
        case .mindMap: "point.3.connected.trianglepath.dotted"
        case .handwritten: "pencil.and.scribble"
        case .other: "doc"
        }
    }
}



private struct AdaptivePopoverFrameModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let width: CGFloat
    let height: CGFloat

    func body(content: Content) -> some View {
        if horizontalSizeClass == .compact {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        } else {
            content
                .frame(width: width, height: height)
        }
    }
}

extension View {
    func adaptivePopoverFrame(width: CGFloat, height: CGFloat) -> some View {
        modifier(AdaptivePopoverFrameModifier(width: width, height: height))
    }
}
