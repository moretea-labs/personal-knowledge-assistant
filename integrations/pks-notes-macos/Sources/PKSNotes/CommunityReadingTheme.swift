import Foundation
import LeafspanShared
import AppKit
import SwiftUI

/// A community reading theme is data, not executable code or a second Markdown renderer.
struct CommunityReadingTheme: Codable, Hashable, Identifiable {
    static let currentFormatVersion = 2
    static let supportedFormatVersions: Set<Int> = [2, 3]

    let formatVersion: Int
    let id: String
    let name: String
    let colors: Palette
    let chrome: ChromePalette?
    let syntax: SyntaxPalette?
    let typography: Typography
    let blocks: Blocks

    struct ChromePalette: Codable, Hashable {
        let toolbarSurface: ColorPair
        let glassTint: ColorPair
        let accent: ColorPair

        var isValid: Bool {
            [toolbarSurface, glassTint, accent].allSatisfy(\.isValid)
        }
    }

    struct SyntaxPalette: Codable, Hashable {
        let keyword: ColorPair
        let string: ColorPair
        let comment: ColorPair
        let type: ColorPair
        let number: ColorPair
        let function: ColorPair

        var isValid: Bool {
            [keyword, string, comment, type, number, function].allSatisfy(\.isValid)
        }

        func resolved(plain: Color) -> SyntaxColorPalette {
            SyntaxColorPalette(
                keyword: keyword.color(),
                string: string.color(),
                comment: comment.color(),
                type: type.color(),
                number: number.color(),
                function: function.color(),
                plain: plain
            )
        }
    }

    struct ColorPair: Codable, Hashable {
        let light: String
        let dark: String

        func color() -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
                return Self.nsColor(hex)
            })
        }

        static func nsColor(_ hex: String) -> NSColor {
            let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
            return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        }

        static func luminance(_ hex: String) -> Double {
            let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
            let channels = [Double((value >> 16) & 255),
                            Double((value >> 8) & 255), Double(value & 255)]
            let linear = channels.map { raw -> Double in
                let unit = raw / 255
                return unit <= 0.04045 ? unit / 12.92 : pow((unit + 0.055) / 1.055, 2.4)
            }
            return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
        }

        static func contrast(_ a: String, _ b: String) -> Double {
            let light = max(luminance(a), luminance(b))
            let dark = min(luminance(a), luminance(b))
            return (light + 0.05) / (dark + 0.05)
        }

        var isValid: Bool {
            [light, dark].allSatisfy {
                $0.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil
            }
        }
    }

    struct Palette: Codable, Hashable {
        let canvas: ColorPair
        let ink: ColorPair
        let codeBackground: ColorPair
        let link: ColorPair

        var isValid: Bool {
            guard [canvas, ink, codeBackground, link].allSatisfy(\.isValid),
                  ColorPair.luminance(canvas.light) > 0.6,
                  ColorPair.luminance(canvas.dark) < 0.25 else { return false }
            for dark in [false, true] {
                let canvasColor = dark ? canvas.dark : canvas.light
                let inkColor = dark ? ink.dark : ink.light
                let codeColor = dark ? codeBackground.dark : codeBackground.light
                let linkColor = dark ? link.dark : link.light
                guard ColorPair.contrast(canvasColor, inkColor) >= 4.5,
                      ColorPair.contrast(codeColor, inkColor) >= 4.5,
                      ColorPair.contrast(canvasColor, linkColor) >= 3 else { return false }
            }
            return true
        }
    }

    struct Typography: Codable, Hashable {
        static let allowedDesigns: Set<String> = ["default", "serif", "rounded", "monospaced"]
        static let allowedWeights: Set<String> = ["regular", "medium", "semibold", "bold"]
        static let allowedAlignments: Set<String> = ["leading", "center"]
        static let allowedTransforms: Set<String> = ["none", "uppercase"]

        let fontDesign: String
        let bodySize: Double
        let heading1: Double
        let heading2: Double
        let heading3: Double
        let headingWeight: String
        let lineSpacing: Double
        let paragraphSpacing: Double
        let headingSpacing: Double
        let pageWidth: Double
        let quoteInset: Double
        let codePadding: Double
        let codeCorner: Double
        let listSpacing: Double
        // Optional v3 Typora-parity typography tokens.
        var headingFontName: String? = nil
        var bodyFontName: String? = nil
        var codeFontName: String? = nil
        var headingLetterSpacing: Double? = nil
        var bodyLetterSpacing: Double? = nil
        var heading1Alignment: String? = nil
        var headingTransform: String? = nil
        var heading1Weight: String? = nil
        var heading2Weight: String? = nil
        var heading3Weight: String? = nil
        var heading4: Double? = nil
        var heading5: Double? = nil
        var heading6: Double? = nil

        private static func isValidOptionalFontName(_ value: String?) -> Bool {
            guard let value else { return true }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty
                && value.count <= 80
                && value.rangeOfCharacter(from: .controlCharacters) == nil
        }

        var isValid: Bool {
            guard Self.allowedDesigns.contains(fontDesign),
                  Self.allowedWeights.contains(headingWeight),
                  (14...24).contains(bodySize),
                  (1.5...3.0).contains(heading1),
                  (1.2...2.3).contains(heading2),
                  (1.05...1.8).contains(heading3),
                  heading1 > heading2 && heading2 > heading3,
                  (0.08...0.8).contains(lineSpacing),
                  (0.6...2.5).contains(paragraphSpacing),
                  (0.6...3.0).contains(headingSpacing),
                  (560...1100).contains(pageWidth),
                  (4...28).contains(quoteInset),
                  (6...30).contains(codePadding),
                  (0...16).contains(codeCorner),
                  (0.08...0.8).contains(listSpacing) else {
                return false
            }
            guard Self.isValidOptionalFontName(headingFontName),
                  Self.isValidOptionalFontName(bodyFontName),
                  Self.isValidOptionalFontName(codeFontName) else {
                return false
            }
            if let headingLetterSpacing, !(-0.08...0.20).contains(headingLetterSpacing) { return false }
            if let bodyLetterSpacing, !(-0.05...0.15).contains(bodyLetterSpacing) { return false }
            if let heading1Alignment, !Self.allowedAlignments.contains(heading1Alignment) { return false }
            if let headingTransform, !Self.allowedTransforms.contains(headingTransform) { return false }
            if let heading1Weight, !Self.allowedWeights.contains(heading1Weight) { return false }
            if let heading2Weight, !Self.allowedWeights.contains(heading2Weight) { return false }
            if let heading3Weight, !Self.allowedWeights.contains(heading3Weight) { return false }
            if let heading4, !(1.0...1.6).contains(heading4) { return false }
            if let heading5, !(0.95...1.4).contains(heading5) { return false }
            if let heading6, !(0.9...1.3).contains(heading6) { return false }
            return true
        }

        var design: Font.Design {
            switch fontDesign {
            case "serif": .serif
            case "rounded": .rounded
            case "monospaced": .monospaced
            default: .default
            }
        }

        static func resolvedWeight(_ value: String) -> Font.Weight {
            switch value {
            case "bold": .bold
            case "semibold": .semibold
            case "regular": .regular
            default: .medium
            }
        }

        var weight: Font.Weight {
            Self.resolvedWeight(headingWeight)
        }

        var reading: ReadingTypography {
            ReadingTypography(
                design: design, bodySize: bodySize,
                heading1: heading1, heading2: heading2, heading3: heading3,
                headingWeight: weight, lineSpacing: lineSpacing,
                paragraphSpacing: paragraphSpacing, headingSpacing: headingSpacing,
                pageWidth: CGFloat(pageWidth), quoteInset: CGFloat(quoteInset),
                codePadding: CGFloat(codePadding), codeCorner: CGFloat(codeCorner),
                listSpacing: listSpacing
            )
        }
    }

    struct Blocks: Codable, Hashable {
        static let allowedHeading1Rules: Set<String> = ["none", "underlined"]
        static let allowedHeading2Rules: Set<String> = ["none", "underlined", "accentBar"]
        static let allowedLinkUnderlinePolicies: Set<String> = ["none", "hoverOnly", "subtle", "always"]

        let quoteRuleWidth: Double
        let quoteOpacity: Double
        let quoteItalic: Bool
        let inlineCodeScale: Double
        let codeBlockScale: Double
        // Optional v3 Typora-parity surface & ornament tokens.
        var headingColor: ColorPair? = nil
        var heading1RuleStyle: String? = nil
        var heading2RuleStyle: String? = nil
        var headingRuleColor: ColorPair? = nil
        var blockquoteBackground: ColorPair? = nil
        var blockquoteBorderColor: ColorPair? = nil
        var blockquoteCornerRadius: Double? = nil
        var inlineCodeColor: ColorPair? = nil
        var inlineCodeBorder: ColorPair? = nil
        var tableHeaderBackground: ColorPair? = nil
        var tableStripeBackground: ColorPair? = nil
        var tableBorderColor: ColorPair? = nil
        var horizontalRuleColor: ColorPair? = nil
        var listMarkerColor: ColorPair? = nil
        var linkUnderlinePolicy: String? = nil

        var isValid: Bool {
            guard (1...5).contains(quoteRuleWidth),
                  (0.55...1).contains(quoteOpacity),
                  (0.75...1.1).contains(inlineCodeScale),
                  (0.75...1.1).contains(codeBlockScale) else {
                return false
            }
            if let heading1RuleStyle, !Self.allowedHeading1Rules.contains(heading1RuleStyle) { return false }
            if let heading2RuleStyle, !Self.allowedHeading2Rules.contains(heading2RuleStyle) { return false }
            if let linkUnderlinePolicy, !Self.allowedLinkUnderlinePolicies.contains(linkUnderlinePolicy) { return false }
            if let blockquoteCornerRadius, !(0...24).contains(blockquoteCornerRadius) { return false }
            let optionalPairs = [
                headingColor,
                headingRuleColor,
                blockquoteBackground,
                blockquoteBorderColor,
                inlineCodeColor,
                inlineCodeBorder,
                tableHeaderBackground,
                tableStripeBackground,
                tableBorderColor,
                horizontalRuleColor,
                listMarkerColor
            ]
            for pair in optionalPairs {
                if let pair, !pair.isValid { return false }
            }
            return true
        }
    }

    var isValid: Bool {
        validationError() == nil
    }

    func validationError() -> String? {
        guard Self.supportedFormatVersions.contains(formatVersion) else {
            return "Unsupported formatVersion \(formatVersion). Expected formatVersion: 2 or 3."
        }
        guard id.range(of: "^[a-z][a-z0-9-]{0,39}$", options: .regularExpression) != nil else {
            return "Invalid id '\(id)'. Use lowercase letters, digits, and hyphens (1-40 chars, starting with a-z)."
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, name.count <= 50, name.rangeOfCharacter(from: .controlCharacters) == nil else {
            return "Invalid name. Must be 1-50 visible characters."
        }
        if !colors.isValid {
            return "Invalid colors: ensure #RRGGBB hex, light canvas luminance > 0.6, dark canvas luminance < 0.25, ink contrast >= 4.5, and link contrast >= 3.0."
        }
        if let chrome, !chrome.isValid {
            return "Invalid chrome colors: toolbarSurface, glassTint, and accent must be valid #RRGGBB pairs."
        }
        if let syntax, !syntax.isValid {
            return "Invalid syntax colors: keyword, string, comment, type, number, and function must be valid #RRGGBB pairs."
        }
        if !typography.isValid {
            return "Invalid typography: check fontDesign, headingWeight, heading1 > heading2 > heading3, and numeric bounds."
        }
        if !blocks.isValid {
            return "Invalid blocks: check quoteRuleWidth (1..5), quoteOpacity (0.55..1), code scales (0.75..1.1), and optional v3 tokens."
        }
        if let headingColor = blocks.headingColor {
            for dark in [false, true] {
                let canvasColor = dark ? colors.canvas.dark : colors.canvas.light
                let heading = dark ? headingColor.dark : headingColor.light
                guard ColorPair.contrast(canvasColor, heading) >= 3.0 else {
                    return "Invalid headingColor: must maintain at least 3.0:1 contrast against canvas."
                }
            }
        }
        return nil
    }

    func toSharedCommunityTheme() -> LeafspanCommunityTheme {
        LeafspanCommunityTheme(
            formatVersion: formatVersion,
            id: id,
            name: name,
            colors: LeafspanCommunityTheme.Palette(
                canvas: colors.canvas.toShared(),
                ink: colors.ink.toShared(),
                codeBackground: colors.codeBackground.toShared(),
                link: colors.link.toShared()
            ),
            chrome: chrome.map {
                LeafspanCommunityTheme.ChromePalette(
                    toolbarSurface: $0.toolbarSurface.toShared(),
                    glassTint: $0.glassTint.toShared(),
                    accent: $0.accent.toShared()
                )
            },
            syntax: syntax.map {
                LeafspanCommunityTheme.SyntaxPalette(
                    keyword: $0.keyword.toShared(),
                    string: $0.string.toShared(),
                    comment: $0.comment.toShared(),
                    type: $0.type.toShared(),
                    number: $0.number.toShared(),
                    function: $0.function.toShared()
                )
            },
            typography: LeafspanCommunityTheme.Typography(
                fontDesign: typography.fontDesign,
                bodySize: typography.bodySize,
                heading1: typography.heading1,
                heading2: typography.heading2,
                heading3: typography.heading3,
                headingWeight: typography.headingWeight,
                lineSpacing: typography.lineSpacing,
                paragraphSpacing: typography.paragraphSpacing,
                headingSpacing: typography.headingSpacing,
                pageWidth: typography.pageWidth,
                quoteInset: typography.quoteInset,
                codePadding: typography.codePadding,
                codeCorner: typography.codeCorner,
                listSpacing: typography.listSpacing,
                headingFontName: typography.headingFontName,
                bodyFontName: typography.bodyFontName,
                codeFontName: typography.codeFontName,
                headingLetterSpacing: typography.headingLetterSpacing,
                bodyLetterSpacing: typography.bodyLetterSpacing,
                heading1Alignment: typography.heading1Alignment,
                headingTransform: typography.headingTransform,
                heading1Weight: typography.heading1Weight,
                heading2Weight: typography.heading2Weight,
                heading3Weight: typography.heading3Weight,
                heading4: typography.heading4,
                heading5: typography.heading5,
                heading6: typography.heading6
            ),
            blocks: LeafspanCommunityTheme.Blocks(
                quoteRuleWidth: blocks.quoteRuleWidth,
                quoteOpacity: blocks.quoteOpacity,
                quoteItalic: blocks.quoteItalic,
                inlineCodeScale: blocks.inlineCodeScale,
                codeBlockScale: blocks.codeBlockScale,
                headingColor: blocks.headingColor?.toShared(),
                heading1RuleStyle: blocks.heading1RuleStyle,
                heading2RuleStyle: blocks.heading2RuleStyle,
                headingRuleColor: blocks.headingRuleColor?.toShared(),
                blockquoteBackground: blocks.blockquoteBackground?.toShared(),
                blockquoteBorderColor: blocks.blockquoteBorderColor?.toShared(),
                blockquoteCornerRadius: blocks.blockquoteCornerRadius,
                inlineCodeColor: blocks.inlineCodeColor?.toShared(),
                inlineCodeBorder: blocks.inlineCodeBorder?.toShared(),
                tableHeaderBackground: blocks.tableHeaderBackground?.toShared(),
                tableStripeBackground: blocks.tableStripeBackground?.toShared(),
                tableBorderColor: blocks.tableBorderColor?.toShared(),
                horizontalRuleColor: blocks.horizontalRuleColor?.toShared(),
                listMarkerColor: blocks.listMarkerColor?.toShared(),
                linkUnderlinePolicy: blocks.linkUnderlinePolicy
            )
        )
    }
}

private extension CommunityReadingTheme.ColorPair {
    func toShared() -> LeafspanCommunityTheme.ColorPair {
        LeafspanCommunityTheme.ColorPair(light: light, dark: dark)
    }
}

enum CommunityThemeError: LocalizedError, Equatable {
    case invalidFile
    case invalidCSSFile
    case invalidTheme
    case validationFailed(String)
    case duplicate
    case missing

    var errorDescription: String? {
        localizedDescription(for: AppLanguage.current)
    }

    func localizedDescription(for language: AppLanguage) -> String {
        switch self {
        case .invalidFile:
            return language.localized(
                en: "Choose a regular .leafspan-theme or .json file smaller than 64 KB.",
                zh: "请选择小于 64 KB 的常规 .leafspan-theme 或 .json 文件。",
                ja: "64 KB 未満の通常の .leafspan-theme または .json ファイルを選択してください。"
            )
        case .invalidCSSFile:
            return language.localized(
                en: "Choose a regular Typora .css file smaller than 128 KB.",
                zh: "请选择小于 128 KB 的常规 Typora .css 文件。",
                ja: "128 KB 未満の通常の Typora .css ファイルを選択してください。"
            )
        case .invalidTheme:
            return language.localized(
                en: "This theme package is invalid, incompatible or has unreadable colors.",
                zh: "此主题包无效、不兼容或包含无法读取的颜色。",
                ja: "このテーマパッケージは無効、非互換、または読み取れない色を含んでいます。"
            )
        case .validationFailed(let detail):
            return detail
        case .duplicate:
            return language.localized(
                en: "A theme with this identifier is already imported.",
                zh: "具有相同标识符的主题已导入。",
                ja: "同じ識別子のテーマはすでに読み込まれています。"
            )
        case .missing:
            return language.localized(
                en: "This theme is no longer available.",
                zh: "此主题已不可用。",
                ja: "このテーマは利用できません。"
            )
        }
    }
}

/// Application Support package files are the only imported-token authority.
/// The existing PKSNotesReadingTheme key is still the only selection preference.
struct CommunityThemeStore {
    static let importableExtensions: Set<String> = ["leafspan-theme", "json"]
    static let revisionDefaultsKey = "PKSNotesCommunityThemeRevision"
    let directory: URL
    private let revisionDefaults: UserDefaults?

    init(directory: URL, revisionDefaults: UserDefaults? = nil) {
        self.directory = directory
        self.revisionDefaults = revisionDefaults
    }

    static var application: Self {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(
            directory: root.appendingPathComponent("Leafspan/Themes", isDirectory: true),
            revisionDefaults: .standard
        )
    }

    private func bumpRevision() {
        guard let revisionDefaults else { return }
        let next = revisionDefaults.integer(forKey: Self.revisionDefaultsKey) + 1
        revisionDefaults.set(next, forKey: Self.revisionDefaultsKey)
    }

    static func validIdentifier(_ id: String) -> Bool {
        id.range(of: "^[a-z][a-z0-9-]{0,39}$", options: .regularExpression) != nil
    }

    static func decode(_ data: Data) throws -> CommunityReadingTheme {
        guard !data.isEmpty, data.count <= 65_536 else {
            throw CommunityThemeError.invalidTheme
        }
        let jsonData = try normalizedJSONData(from: data)
        guard let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              Set(object.keys).isSubset(of: ["formatVersion", "id", "name", "colors", "chrome", "syntax", "typography", "blocks"]),
              let theme = try? JSONDecoder().decode(CommunityReadingTheme.self, from: jsonData) else {
            throw CommunityThemeError.invalidTheme
        }
        if let reason = theme.validationError() {
            throw CommunityThemeError.validationFailed(reason)
        }
        return theme
    }

    private static func normalizedJSONData(from data: Data) throws -> Data {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            let stripped = Data(data.dropFirst(3))
            guard !stripped.isEmpty, !stripped.contains(0x00) else {
                throw CommunityThemeError.invalidTheme
            }
            return stripped
        }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            guard case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
                throw CommunityThemeError.invalidTheme
            }
            return Data(decoded.textNormalizedLF.utf8)
        }
        if data.contains(0x00) {
            throw CommunityThemeError.invalidTheme
        }
        return data
    }

    private func file(for id: String) -> URL? {
        guard Self.validIdentifier(id) else { return nil }
        return directory.appendingPathComponent(id, isDirectory: false)
            .appendingPathExtension("leafspan-theme")
    }

    private func read(_ url: URL, allowedExtensions: Set<String> = ["leafspan-theme"]) throws -> Data {
        guard allowedExtensions.contains(url.pathExtension.lowercased()),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true,
              !WorkspaceFiles.isDataless(url),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url),
              let size = values.fileSize, size > 0, size <= 65_536
        else { throw CommunityThemeError.invalidFile }
        return try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
    }

    func installed() -> [CommunityReadingTheme] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )) ?? []
        return urls.compactMap { url -> CommunityReadingTheme? in
            guard let data = try? read(url),
                  let theme = try? Self.decode(data),
                  url.deletingPathExtension().lastPathComponent == theme.id
            else { return nil }
            return theme
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func load(id: String) -> CommunityReadingTheme? {
        guard let url = file(for: id),
              let data = try? read(url),
              let theme = try? Self.decode(data), theme.id == id else { return nil }
        return theme
    }

    @discardableResult
    func importFile(_ url: URL) throws -> CommunityReadingTheme {
        let rawData = try read(url, allowedExtensions: Self.importableExtensions)
        let normalizedData = try Self.normalizedJSONData(from: rawData)
        let theme = try Self.decode(normalizedData)
        guard let target = file(for: theme.id) else { throw CommunityThemeError.invalidTheme }
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: directory, withIntermediateDirectories: true)
        guard !LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: target) else { throw CommunityThemeError.duplicate }
        try LeafspanCoordinatedFileIO.coordinatedWrite(normalizedData, to: target)
        bumpRevision()
        return theme
    }

    @discardableResult
    func importTyporaCSS(_ url: URL) throws -> (theme: CommunityReadingTheme, mappedRules: [String], skippedRules: [String]) {
        guard url.pathExtension.lowercased() == "css",
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true,
              !WorkspaceFiles.isDataless(url),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url),
              let size = values.fileSize, size > 0, size <= TyporaThemeConverter.maxCSSBytes
        else { throw CommunityThemeError.invalidCSSFile }
        let cssData = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
        guard case .success(let decodedCSS) = LeafspanTextEncodingPolicy.decode(cssData) else {
            throw CommunityThemeError.invalidTheme
        }
        let stem = url.deletingPathExtension().lastPathComponent
        let cleanedStem = stem
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = cleanedStem.isEmpty ? "Typora Imported" : "Typora " + cleanedStem.capitalized
        let converted = try TyporaThemeConverter.convert(
            css: decodedCSS.textNormalizedLF,
            id: "typora-" + stem,
            name: displayName
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let jsonData = try encoder.encode(converted.theme)
        let decoded = try Self.decode(jsonData)
        guard let target = file(for: decoded.id) else { throw CommunityThemeError.invalidTheme }
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: directory, withIntermediateDirectories: true)
        try LeafspanCoordinatedFileIO.coordinatedWrite(jsonData, to: target)
        bumpRevision()
        return (decoded, converted.mappedRules, converted.skippedRules)
    }

    func export(_ theme: CommunityReadingTheme, to url: URL) throws {
        guard let source = file(for: theme.id),
              let data = try? read(source),
              let verified = try? Self.decode(data),
              verified.id == theme.id else { throw CommunityThemeError.missing }
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: url)
    }

    /// Encodes and exports a validated starter or in-memory theme package directly without requiring
    /// an installed copy in the application theme store.
    func exportStarter(_ theme: CommunityReadingTheme, to url: URL) throws {
        if let reason = theme.validationError() {
            throw CommunityThemeError.validationFailed(reason)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(theme)
        let decoded = try Self.decode(data)
        guard decoded.id == theme.id else { throw CommunityThemeError.invalidTheme }
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: url)
    }

    func delete(id: String) throws {
        guard let url = file(for: id),
              LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: url) else { throw CommunityThemeError.missing }
        try LeafspanCoordinatedFileIO.coordinatedRemove(at: url)
        bumpRevision()
    }
}
