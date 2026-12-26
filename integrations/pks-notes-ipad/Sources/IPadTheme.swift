import LeafspanShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum IPadThemePreset: String, CaseIterable, Identifiable, Equatable {
    case leafspan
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
    let mindMapBranchPalette: [Color]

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
            mindMapBranchPalette: preset.mindMapBranchPalette
        )
    }

    static func from(community: LeafspanCommunityTheme, fallback: IPadThemePreset = .leafspan) -> IPadActiveTheme {
        let canvas = IPadThemePreset.pair(community.colors.canvas.light, community.colors.canvas.dark)
        let ink = IPadThemePreset.pair(community.colors.ink.light, community.colors.ink.dark)
        let codeBackground = IPadThemePreset.pair(community.colors.codeBackground.light, community.colors.codeBackground.dark)
        let accentPair = community.chrome?.accent ?? community.colors.link
        let accent = IPadThemePreset.pair(accentPair.light, accentPair.dark)
        let sidebarCanvas = community.chrome.map { IPadThemePreset.pair($0.toolbarSurface.light, $0.toolbarSurface.dark) } ?? codeBackground
        let surface = community.chrome.map { IPadThemePreset.pair($0.glassTint.light, $0.glassTint.dark) } ?? codeBackground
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
            hairline: ink.opacity(0.09),
            selectionFill: accent.opacity(0.12),
            quoteBar: accent.opacity(0.65),
            mindMapBranchPalette: [
                accent,
                IPadThemePreset.pair("#2E7D63", "#64C5A3"),
                IPadThemePreset.pair("#A85B2A", "#E39B66"),
                IPadThemePreset.pair("#6853A6", "#A994EA"),
                IPadThemePreset.pair("#B14B5C", "#E88B9A"),
                IPadThemePreset.pair("#3A748A", "#7ABFD6"),
            ]
        )
    }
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
    private let communityStore = LeafspanCommunityThemeStore.applicationDefault

    init() {
        let store = communityStore
        Task { @MainActor [weak self] in
            let loaded = await Task.detached(priority: .utility) {
                store.installed()
            }.value
            self?.installedCommunityThemes = loaded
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

    func deleteCommunityTheme(id: String) throws {
        try communityStore.delete(id: id)
        if storedCommunityThemeID == id { storedCommunityThemeID = "" }
        installedCommunityThemes = communityStore.installed()
    }

    func exportStarterThemeTempURL() throws -> URL {
        let starter = LeafspanCommunityTheme.starterTemplate()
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
        .system(size: readingScale.bodyPointSize, weight: weight, design: fontStyle.fontDesign)
    }

    func headingFont(level: Int) -> Font {
        let base = readingScale.bodyPointSize
        let size: CGFloat
        let weight: Font.Weight
        switch level {
        case 1: size = base + 12; weight = .bold
        case 2: size = base + 6.5; weight = .semibold
        case 3: size = base + 3; weight = .semibold
        default: size = base + 1; weight = .medium
        }
        return .system(size: size, weight: weight, design: fontStyle.fontDesign)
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

struct IPadAppearancePopover: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var platform: IPadPlatformServices
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "Appearance Mode"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(appearance.theme.secondaryInk)
                    Picker(
                        String(localized: "Appearance Mode"),
                        selection: Binding(get: { appearance.colorSchemePreference }, set: { appearance.colorSchemePreference = $0 })
                    ) {
                        ForEach(IPadColorSchemePreference.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "Typography"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(appearance.theme.secondaryInk)
                    Picker(
                        String(localized: "Font Style"),
                        selection: Binding(get: { appearance.fontStyle }, set: { appearance.fontStyle = $0 })
                    ) {
                        ForEach(IPadReadingFontStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    HStack(spacing: 4) {
                        ForEach(IPadReadingScale.allCases) { scale in
                            let selected = appearance.readingScale == scale
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    appearance.readingScale = scale
                                }
                            } label: {
                                Text(scale.displayName)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? appearance.theme.ink : appearance.theme.secondaryInk)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .frame(maxWidth: .infinity)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(selected ? appearance.theme.canvas : Color.clear)
                                            .shadow(color: selected ? Color.black.opacity(0.06) : .clear, radius: 2, y: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(scale.displayName)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityRemoveTraits(selected ? [] : .isSelected)
                            .accessibilityIdentifier("leafspan.appearance.readingScale.\(scale.rawValue)")
                        }
                    }
                    .padding(3)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(appearance.theme.surface)
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(String(localized: "Text Size"))
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "Reading Theme"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(appearance.theme.secondaryInk)
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(IPadThemePreset.allCases) { preset in
                            themeSwatchCard(preset)
                        }
                    }
                }

                if !appearance.installedCommunityThemes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "Community Themes"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(appearance.theme.secondaryInk)
                        ForEach(appearance.installedCommunityThemes) { community in
                            let selected = appearance.activeCommunityTheme?.id == community.id
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    appearance.selectCommunityTheme(community)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(IPadThemePreset.pair(community.colors.canvas.light, community.colors.canvas.dark))
                                        .frame(width: 22, height: 22)
                                        .overlay(Circle().strokeBorder(appearance.theme.hairline, lineWidth: 1))
                                    Text(community.name)
                                        .font(.subheadline.weight(selected ? .semibold : .medium))
                                        .foregroundStyle(appearance.theme.ink)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.subheadline)
                                            .foregroundStyle(appearance.theme.accent)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? appearance.theme.selectionFill : appearance.theme.surface))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("leafspan.appearance.communityTheme.\(community.id)")
                        }
                    }
                }

                Button {
                    dismiss()
                    Task { @MainActor in platform.requestSettings() }
                } label: {
                    HStack {
                        Label(String(localized: "All Settings…"), systemImage: "gearshape")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.theme.mutedInk)
                    }
                    .foregroundStyle(appearance.theme.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appearance.theme.surface))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.appearance.openSettings")
            }
            .padding(18)
        }
        .adaptivePopoverFrame(width: 340, height: 520)
        .background(appearance.theme.canvas)
    }

    private func themeSwatchCard(_ preset: IPadThemePreset) -> some View {
        let selected = appearance.activeCommunityTheme == nil && appearance.themePreset == preset
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { appearance.selectPreset(preset) }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(preset.canvas)
                        .frame(width: 32, height: 32)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(preset.hairline, lineWidth: 1))
                    VStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 1.5).fill(preset.ink).frame(width: 16, height: 2.5)
                        HStack(spacing: 3) {
                            Circle().fill(preset.accent).frame(width: 5, height: 5)
                            RoundedRectangle(cornerRadius: 1.5).fill(preset.ink.opacity(0.45)).frame(width: 9, height: 2)
                        }
                    }
                }
                Text(preset.displayName)
                    .font(.subheadline.weight(selected ? .semibold : .medium))
                    .foregroundStyle(appearance.theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(appearance.theme.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? appearance.theme.selectionFill : appearance.theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(selected ? appearance.theme.accent.opacity(0.55) : Color.clear, lineWidth: 1.2))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("leafspan.appearance.themePreset.\(preset.rawValue)")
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
