import Foundation

/// Portable `.leafspan-theme` v2 community reading theme shared across macOS and iPadOS.
public struct LeafspanCommunityTheme: Codable, Hashable, Identifiable, Sendable {
    public static let currentFormatVersion = 2
    public static let fileExtension = "leafspan-theme"

    public let formatVersion: Int
    public let id: String
    public let name: String
    public let colors: Palette
    public let chrome: ChromePalette?
    public let syntax: SyntaxPalette?
    public let typography: Typography
    public let blocks: Blocks

    public init(
        formatVersion: Int = Self.currentFormatVersion,
        id: String,
        name: String,
        colors: Palette,
        chrome: ChromePalette? = nil,
        syntax: SyntaxPalette? = nil,
        typography: Typography,
        blocks: Blocks
    ) {
        self.formatVersion = formatVersion
        self.id = id
        self.name = name
        self.colors = colors
        self.chrome = chrome
        self.syntax = syntax
        self.typography = typography
        self.blocks = blocks
    }

    public struct ColorPair: Codable, Hashable, Sendable {
        public let light: String
        public let dark: String

        public init(light: String, dark: String) {
            self.light = light
            self.dark = dark
        }

        public static func luminance(_ hex: String) -> Double {
            let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
            let channels = [
                Double((value >> 16) & 255),
                Double((value >> 8) & 255),
                Double(value & 255),
            ]
            let linear = channels.map { raw -> Double in
                let unit = raw / 255.0
                return unit <= 0.04045 ? unit / 12.92 : pow((unit + 0.055) / 1.055, 2.4)
            }
            return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
        }

        public static func contrast(_ a: String, _ b: String) -> Double {
            let light = max(luminance(a), luminance(b))
            let dark = min(luminance(a), luminance(b))
            return (light + 0.05) / (dark + 0.05)
        }

        public var isValid: Bool {
            [light, dark].allSatisfy {
                $0.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil
            }
        }
    }

    public struct ChromePalette: Codable, Hashable, Sendable {
        public let toolbarSurface: ColorPair
        public let glassTint: ColorPair
        public let accent: ColorPair

        public init(toolbarSurface: ColorPair, glassTint: ColorPair, accent: ColorPair) {
            self.toolbarSurface = toolbarSurface
            self.glassTint = glassTint
            self.accent = accent
        }

        public var isValid: Bool {
            [toolbarSurface, glassTint, accent].allSatisfy(\.isValid)
        }
    }

    public struct SyntaxPalette: Codable, Hashable, Sendable {
        public let keyword: ColorPair
        public let string: ColorPair
        public let comment: ColorPair
        public let type: ColorPair
        public let number: ColorPair
        public let function: ColorPair

        public init(
            keyword: ColorPair,
            string: ColorPair,
            comment: ColorPair,
            type: ColorPair,
            number: ColorPair,
            function: ColorPair
        ) {
            self.keyword = keyword
            self.string = string
            self.comment = comment
            self.type = type
            self.number = number
            self.function = function
        }

        public var isValid: Bool {
            [keyword, string, comment, type, number, function].allSatisfy(\.isValid)
        }
    }

    public struct Palette: Codable, Hashable, Sendable {
        public let canvas: ColorPair
        public let ink: ColorPair
        public let codeBackground: ColorPair
        public let link: ColorPair

        public init(canvas: ColorPair, ink: ColorPair, codeBackground: ColorPair, link: ColorPair) {
            self.canvas = canvas
            self.ink = ink
            self.codeBackground = codeBackground
            self.link = link
        }

        public var isValid: Bool {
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

    public struct Typography: Codable, Hashable, Sendable {
        public let fontDesign: String
        public let bodySize: Double
        public let heading1: Double
        public let heading2: Double
        public let heading3: Double
        public let headingWeight: String
        public let lineSpacing: Double
        public let paragraphSpacing: Double
        public let headingSpacing: Double
        public let pageWidth: Double
        public let quoteInset: Double
        public let codePadding: Double
        public let codeCorner: Double
        public let listSpacing: Double

        public init(
            fontDesign: String = "default",
            bodySize: Double = 16,
            heading1: Double = 1.9,
            heading2: Double = 1.45,
            heading3: Double = 1.2,
            headingWeight: String = "semibold",
            lineSpacing: Double = 0.35,
            paragraphSpacing: Double = 1.0,
            headingSpacing: Double = 1.4,
            pageWidth: Double = 740,
            quoteInset: Double = 14,
            codePadding: Double = 14,
            codeCorner: Double = 8,
            listSpacing: Double = 0.25
        ) {
            self.fontDesign = fontDesign
            self.bodySize = bodySize
            self.heading1 = heading1
            self.heading2 = heading2
            self.heading3 = heading3
            self.headingWeight = headingWeight
            self.lineSpacing = lineSpacing
            self.paragraphSpacing = paragraphSpacing
            self.headingSpacing = headingSpacing
            self.pageWidth = pageWidth
            self.quoteInset = quoteInset
            self.codePadding = codePadding
            self.codeCorner = codeCorner
            self.listSpacing = listSpacing
        }

        public var isValid: Bool {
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
    }

    public struct Blocks: Codable, Hashable, Sendable {
        public let quoteRuleWidth: Double
        public let quoteOpacity: Double
        public let quoteItalic: Bool
        public let inlineCodeScale: Double
        public let codeBlockScale: Double

        public init(
            quoteRuleWidth: Double = 3,
            quoteOpacity: Double = 0.82,
            quoteItalic: Bool = false,
            inlineCodeScale: Double = 0.9,
            codeBlockScale: Double = 0.88
        ) {
            self.quoteRuleWidth = quoteRuleWidth
            self.quoteOpacity = quoteOpacity
            self.quoteItalic = quoteItalic
            self.inlineCodeScale = inlineCodeScale
            self.codeBlockScale = codeBlockScale
        }

        public var isValid: Bool {
            (1...5).contains(quoteRuleWidth)
                && (0.55...1).contains(quoteOpacity)
                && (0.75...1.1).contains(inlineCodeScale)
                && (0.75...1.1).contains(codeBlockScale)
        }
    }

    public var isValid: Bool {
        validationError() == nil
    }

    public func validationError() -> String? {
        guard formatVersion == Self.currentFormatVersion else {
            return "Unsupported formatVersion \(formatVersion). Expected formatVersion: \(Self.currentFormatVersion)."
        }
        guard id.range(of: "^[a-z][a-z0-9-]{0,39}$", options: .regularExpression) != nil else {
            return "Invalid id '\(id)'. Use lowercase letters, digits, and hyphens (1-40 chars, starting with a-z)."
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, name.count <= 50, name.rangeOfCharacter(from: .controlCharacters) == nil else {
            return "Theme name must be 1-50 non-control characters."
        }
        guard colors.isValid else {
            return "Theme colors failed contrast or hex validation."
        }
        if let chrome, !chrome.isValid {
            return "Theme chrome colors must be valid 6-digit hex pairs."
        }
        if let syntax, !syntax.isValid {
            return "Theme syntax colors must be valid 6-digit hex pairs."
        }
        guard typography.isValid else {
            return "Theme typography values are outside supported bounds."
        }
        guard blocks.isValid else {
            return "Theme block values are outside supported bounds."
        }
        return nil
    }

    public static func starterTemplate() -> LeafspanCommunityTheme {
        LeafspanCommunityTheme(
            id: "leafspan-studio-custom",
            name: "Studio Custom",
            colors: Palette(
                canvas: ColorPair(light: "#FBF9F5", dark: "#191C20"),
                ink: ColorPair(light: "#232933", dark: "#E8EBF0"),
                codeBackground: ColorPair(light: "#F1EFE9", dark: "#242930"),
                link: ColorPair(light: "#2E5C94", dark: "#78B3F5")
            ),
            chrome: ChromePalette(
                toolbarSurface: ColorPair(light: "#F4F1EA", dark: "#15181C"),
                glassTint: ColorPair(light: "#FBF9F5", dark: "#22262C"),
                accent: ColorPair(light: "#2E5C94", dark: "#78B3F5")
            ),
            syntax: nil,
            typography: Typography(),
            blocks: Blocks()
        )
    }
}

public enum LeafspanCommunityThemeError: LocalizedError, Equatable, Sendable {
    case invalidFile
    case invalidIdentifier
    case fileTooLarge
    case invalidJSON
    case validationFailed(String)

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .invalidFile:
            return language.localized(
                en: "Choose a regular .leafspan-theme or .json file smaller than 64 KB.",
                zh: "请选择小于 64 KB 的常规 .leafspan-theme 或 .json 文件。",
                ja: "64 KB 未満の通常の .leafspan-theme または .json ファイルを選択してください。"
            )
        case .invalidIdentifier:
            return language.localized(
                en: "Invalid theme identifier.",
                zh: "主题标识符无效。",
                ja: "テーマ識別子が無効です。"
            )
        case .fileTooLarge:
            return language.localized(
                en: "Theme file exceeds the 64 KB limit.",
                zh: "主题文件超出 64 KB 上限。",
                ja: "テーマファイルが 64 KB の上限を超えています。"
            )
        case .invalidJSON:
            return language.localized(
                en: "Could not decode .leafspan-theme JSON.",
                zh: "无法解析 .leafspan-theme JSON 文件。",
                ja: ".leafspan-theme の JSON をデコードできませんでした。"
            )
        case .validationFailed(let reason):
            return reason
        }
    }
}

/// File-backed store for `.leafspan-theme` packages.
public struct LeafspanCommunityThemeStore: Sendable {
    public static let maxBytes = 65_536
    public static let allowedTopLevelKeys: Set<String> = [
        "formatVersion", "id", "name", "colors", "chrome", "syntax", "typography", "blocks",
    ]
    public static let importableExtensions: Set<String> = [
        LeafspanCommunityTheme.fileExtension, "json",
    ]

    public let directoryURL: URL

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    public static var applicationDefault: LeafspanCommunityThemeStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return LeafspanCommunityThemeStore(
            directoryURL: base
                .appendingPathComponent("Leafspan", isDirectory: true)
                .appendingPathComponent("Themes", isDirectory: true)
        )
    }

    public static func isValidIdentifier(_ id: String) -> Bool {
        id.range(of: "^[a-z][a-z0-9-]{0,39}$", options: .regularExpression) != nil
    }

    public static func decode(_ data: Data) throws -> LeafspanCommunityTheme {
        guard !data.isEmpty else {
            throw LeafspanCommunityThemeError.invalidJSON
        }
        guard data.count <= maxBytes else {
            throw LeafspanCommunityThemeError.fileTooLarge
        }
        let jsonData = try normalizedJSONData(from: data)
        guard let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              Set(object.keys).isSubset(of: allowedTopLevelKeys),
              let theme = try? JSONDecoder().decode(LeafspanCommunityTheme.self, from: jsonData) else {
            throw LeafspanCommunityThemeError.invalidJSON
        }
        if let error = theme.validationError() {
            throw LeafspanCommunityThemeError.validationFailed(error)
        }
        return theme
    }

    private static func normalizedJSONData(from data: Data) throws -> Data {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            let stripped = Data(data.dropFirst(3))
            guard !stripped.isEmpty, !stripped.contains(0x00) else {
                throw LeafspanCommunityThemeError.invalidJSON
            }
            return stripped
        }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            guard case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
                throw LeafspanCommunityThemeError.invalidJSON
            }
            return Data(decoded.textNormalizedLF.utf8)
        }
        if data.contains(0x00) {
            throw LeafspanCommunityThemeError.invalidJSON
        }
        return data
    }

    private func fileURL(for id: String) -> URL? {
        guard Self.isValidIdentifier(id) else { return nil }
        return directoryURL
            .appendingPathComponent(id, isDirectory: false)
            .appendingPathExtension(LeafspanCommunityTheme.fileExtension)
    }

    private static func isSymbolicLink(at url: URL, fileManager: FileManager = .default) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            return true
        }
        if let attrs = try? fileManager.attributesOfItem(atPath: url.path),
           let type = attrs[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            return true
        }
        return false
    }

    private func validatedStoredFileURL(for id: String) throws -> URL {
        guard !Self.isSymbolicLink(at: directoryURL) else {
            throw LeafspanCommunityThemeError.invalidFile
        }
        guard let targetURL = fileURL(for: id) else {
            throw LeafspanCommunityThemeError.invalidIdentifier
        }
        guard !Self.isSymbolicLink(at: targetURL) else {
            throw LeafspanCommunityThemeError.invalidFile
        }
        if FileManager.default.fileExists(atPath: directoryURL.path) {
            guard case .success(let contained) = LeafspanPathSecurity.validateContainedURL(
                targetURL,
                in: directoryURL,
                allowSymlinks: false
            ) else {
                throw LeafspanCommunityThemeError.invalidFile
            }
            return contained
        }
        return targetURL.standardizedFileURL
    }

    private func readBoundedRegularFile(_ url: URL, allowedExtensions: Set<String>) throws -> Data {
        guard allowedExtensions.contains(url.pathExtension.lowercased()),
              !Self.isSymbolicLink(at: url),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url) else {
            throw LeafspanCommunityThemeError.invalidFile
        }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true,
              let size = values.fileSize,
              size > 0 else {
            throw LeafspanCommunityThemeError.invalidFile
        }
        guard size <= Self.maxBytes else {
            throw LeafspanCommunityThemeError.fileTooLarge
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
        guard !data.isEmpty else {
            throw LeafspanCommunityThemeError.invalidFile
        }
        guard data.count <= Self.maxBytes else {
            throw LeafspanCommunityThemeError.fileTooLarge
        }
        return data
    }

    public func installed() -> [LeafspanCommunityTheme] {
        guard !Self.isSymbolicLink(at: directoryURL),
              let urls = try? FileManager.default.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        let storedExtensions: Set<String> = [LeafspanCommunityTheme.fileExtension]
        return urls
            .compactMap { url -> LeafspanCommunityTheme? in
                guard case .success(let contained) = LeafspanPathSecurity.validateContainedURL(
                    url,
                    in: directoryURL,
                    allowSymlinks: false
                ),
                      let data = try? readBoundedRegularFile(contained, allowedExtensions: storedExtensions),
                      let theme = try? Self.decode(data),
                      contained.deletingPathExtension().lastPathComponent == theme.id else {
                    return nil
                }
                return theme
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func load(id: String) -> LeafspanCommunityTheme? {
        guard let fileURL = try? validatedStoredFileURL(for: id),
              let data = try? readBoundedRegularFile(fileURL, allowedExtensions: [LeafspanCommunityTheme.fileExtension]),
              let theme = try? Self.decode(data),
              theme.id == id else {
            return nil
        }
        return theme
    }

    @discardableResult
    public func importFile(_ url: URL) throws -> LeafspanCommunityTheme {
        let needsAccess = url.startAccessingSecurityScopedResource()
        defer {
            if needsAccess { url.stopAccessingSecurityScopedResource() }
        }
        let data = try readBoundedRegularFile(url, allowedExtensions: Self.importableExtensions)
        let theme = try Self.decode(data)
        guard !Self.isSymbolicLink(at: directoryURL) else {
            throw LeafspanCommunityThemeError.invalidFile
        }
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: directoryURL, withIntermediateDirectories: true)
        let targetURL = try validatedStoredFileURL(for: theme.id)
        try LeafspanCoordinatedFileIO.coordinatedWrite(encode(theme), to: targetURL)
        return theme
    }

    public func export(_ theme: LeafspanCommunityTheme, to url: URL) throws {
        if let error = theme.validationError() {
            throw LeafspanCommunityThemeError.validationFailed(error)
        }
        let target = url.standardizedFileURL
        guard !Self.isSymbolicLink(at: target) else {
            throw LeafspanCommunityThemeError.invalidFile
        }
        let needsAccess = target.startAccessingSecurityScopedResource()
        defer {
            if needsAccess { target.stopAccessingSecurityScopedResource() }
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(encode(theme), to: target)
    }

    public func delete(id: String) throws {
        let fileURL = try validatedStoredFileURL(for: id)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return
        }
        var coordinatorError: NSError?
        var removeError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: fileURL, options: [.forDeleting], error: &coordinatorError) { coordinatedURL in
            do {
                if Self.isSymbolicLink(at: coordinatedURL) {
                    throw LeafspanCommunityThemeError.invalidFile
                }
                if FileManager.default.fileExists(atPath: coordinatedURL.path) {
                    try FileManager.default.removeItem(at: coordinatedURL)
                }
            } catch {
                removeError = error
            }
        }
        if let removeError { throw removeError }
        if let coordinatorError { throw coordinatorError }
    }

    private func encode(_ theme: LeafspanCommunityTheme) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(theme)
    }
}
