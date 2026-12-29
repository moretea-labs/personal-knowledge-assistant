import Foundation
import LeafspanShared
import AppKit
import SwiftUI

/// A community reading theme is data, not executable code or a second Markdown renderer.
struct CommunityReadingTheme: Codable, Hashable, Identifiable {
    static let currentFormatVersion = 2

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

        var isValid: Bool {
            ["default", "serif", "rounded", "monospaced"].contains(fontDesign)
                && ["regular", "medium", "semibold", "bold"].contains(headingWeight)
                && (14...24).contains(bodySize)
                && (1.5...3.0).contains(heading1)
                && (1.2...2.3).contains(heading2)
                && (1.05...1.8).contains(heading3)
                && heading1 > heading2 && heading2 > heading3
                && (0.08...0.8).contains(lineSpacing)
                && (0.6...2.5).contains(paragraphSpacing)
                && (0.6...3.0).contains(headingSpacing)
                && (560...1100).contains(pageWidth)
                && (4...28).contains(quoteInset)
                && (6...30).contains(codePadding)
                && (0...16).contains(codeCorner)
                && (0.08...0.8).contains(listSpacing)
        }

        var design: Font.Design {
            switch fontDesign {
            case "serif": .serif
            case "rounded": .rounded
            case "monospaced": .monospaced
            default: .default
            }
        }

        var weight: Font.Weight {
            switch headingWeight {
            case "bold": .bold
            case "semibold": .semibold
            case "regular": .regular
            default: .medium
            }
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
        let quoteRuleWidth: Double
        let quoteOpacity: Double
        let quoteItalic: Bool
        let inlineCodeScale: Double
        let codeBlockScale: Double

        var isValid: Bool {
            (1...5).contains(quoteRuleWidth)
                && (0.55...1).contains(quoteOpacity)
                && (0.75...1.1).contains(inlineCodeScale)
                && (0.75...1.1).contains(codeBlockScale)
        }
    }

    var isValid: Bool {
        validationError() == nil
    }

    func validationError() -> String? {
        guard formatVersion == Self.currentFormatVersion else {
            return "Unsupported formatVersion \(formatVersion). Expected formatVersion: \(Self.currentFormatVersion)."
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
            return "Invalid blocks: check quoteRuleWidth (1..5), quoteOpacity (0.55..1), and code scales (0.75..1.1)."
        }
        return nil
    }
}

enum CommunityThemeError: LocalizedError, Equatable {
    case invalidFile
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
    let directory: URL

    static var application: Self {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(directory: root.appendingPathComponent("Leafspan/Themes", isDirectory: true))
    }

    static func validIdentifier(_ id: String) -> Bool {
        id.range(of: "^[a-z][a-z0-9-]{0,39}$", options: .regularExpression) != nil
    }

    static func decode(_ data: Data) throws -> CommunityReadingTheme {
        guard !data.isEmpty, data.count <= 65_536,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys).isSubset(of: ["formatVersion", "id", "name", "colors", "chrome", "syntax", "typography", "blocks"]),
              let theme = try? JSONDecoder().decode(CommunityReadingTheme.self, from: data) else {
            throw CommunityThemeError.invalidTheme
        }
        if let reason = theme.validationError() {
            throw CommunityThemeError.validationFailed(reason)
        }
        return theme
    }

    private func file(for id: String) -> URL? {
        guard Self.validIdentifier(id) else { return nil }
        return directory.appendingPathComponent(id, isDirectory: false)
            .appendingPathExtension("leafspan-theme")
    }

    private func read(_ url: URL) throws -> Data {
        guard url.pathExtension.lowercased() == "leafspan-theme",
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
        let data = try read(url)
        let theme = try Self.decode(data)
        guard let target = file(for: theme.id) else { throw CommunityThemeError.invalidTheme }
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: directory, withIntermediateDirectories: true)
        guard !LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: target) else { throw CommunityThemeError.duplicate }
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: target)
        return theme
    }

    func export(_ theme: CommunityReadingTheme, to url: URL) throws {
        guard let source = file(for: theme.id),
              let data = try? read(source),
              let verified = try? Self.decode(data),
              verified.id == theme.id else { throw CommunityThemeError.missing }
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: url)
    }

    func delete(id: String) throws {
        guard let url = file(for: id),
              LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: url) else { throw CommunityThemeError.missing }
        try LeafspanCoordinatedFileIO.coordinatedRemove(at: url)
    }
}
