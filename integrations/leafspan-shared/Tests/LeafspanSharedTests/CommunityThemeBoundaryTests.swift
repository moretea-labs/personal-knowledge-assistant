import Foundation
import XCTest
@testable import LeafspanShared

final class CommunityThemeBoundaryTests: XCTestCase {
    private func makeTemporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanCommunityTheme-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTheme(
        formatVersion: Int = LeafspanCommunityTheme.currentFormatVersion,
        id: String = "custom-paper",
        name: String = "Custom Paper",
        colors: LeafspanCommunityTheme.Palette? = nil,
        chrome: LeafspanCommunityTheme.ChromePalette? = nil,
        syntax: LeafspanCommunityTheme.SyntaxPalette? = nil,
        typography: LeafspanCommunityTheme.Typography = .init(),
        blocks: LeafspanCommunityTheme.Blocks = .init()
    ) -> LeafspanCommunityTheme {
        let base = LeafspanCommunityTheme.starterTemplate()
        return LeafspanCommunityTheme(
            formatVersion: formatVersion,
            id: id,
            name: name,
            colors: colors ?? base.colors,
            chrome: chrome,
            syntax: syntax,
            typography: typography,
            blocks: blocks
        )
    }

    private func encodeTheme(_ theme: LeafspanCommunityTheme) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(theme)
    }

    func testStarterTemplateAndColorContrastMath() {
        let starter = LeafspanCommunityTheme.starterTemplate()
        XCTAssertTrue(starter.isValid)
        XCTAssertNil(starter.validationError())

        XCTAssertEqual(LeafspanCommunityTheme.ColorPair.luminance("#000000"), 0.0, accuracy: 0.0001)
        XCTAssertEqual(LeafspanCommunityTheme.ColorPair.luminance("#FFFFFF"), 1.0, accuracy: 0.0001)
        XCTAssertEqual(
            LeafspanCommunityTheme.ColorPair.contrast("#000000", "#FFFFFF"),
            21.0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            LeafspanCommunityTheme.ColorPair.contrast("#ffffff", "#000000"),
            21.0,
            accuracy: 0.001
        )

        XCTAssertTrue(LeafspanCommunityTheme.ColorPair(light: "#a1b2c3", dark: "#0F1E2D").isValid)
        XCTAssertFalse(LeafspanCommunityTheme.ColorPair(light: "FFFFFF", dark: "#000000").isValid)
        XCTAssertFalse(LeafspanCommunityTheme.ColorPair(light: "#FFF", dark: "#000000").isValid)
        XCTAssertFalse(LeafspanCommunityTheme.ColorPair(light: "#12345G", dark: "#000000").isValid)
        XCTAssertFalse(LeafspanCommunityTheme.ColorPair(light: "#12345678", dark: "#000000").isValid)
    }

    func testPaletteRejectsPoorLuminanceOrContrast() {
        let base = LeafspanCommunityTheme.starterTemplate().colors

        let darkLightCanvas = LeafspanCommunityTheme.Palette(
            canvas: .init(light: "#999999", dark: base.canvas.dark),
            ink: base.ink,
            codeBackground: base.codeBackground,
            link: base.link
        )
        XCTAssertFalse(darkLightCanvas.isValid)

        let brightDarkCanvas = LeafspanCommunityTheme.Palette(
            canvas: .init(light: base.canvas.light, dark: "#A0A0A0"),
            ink: base.ink,
            codeBackground: base.codeBackground,
            link: base.link
        )
        XCTAssertFalse(brightDarkCanvas.isValid)

        let lowInkContrast = LeafspanCommunityTheme.Palette(
            canvas: base.canvas,
            ink: .init(light: "#BBBBBB", dark: base.ink.dark),
            codeBackground: base.codeBackground,
            link: base.link
        )
        XCTAssertFalse(lowInkContrast.isValid)

        let lowCodeContrast = LeafspanCommunityTheme.Palette(
            canvas: base.canvas,
            ink: base.ink,
            codeBackground: .init(light: "#222222", dark: base.codeBackground.dark),
            link: base.link
        )
        XCTAssertFalse(lowCodeContrast.isValid)

        let lowLinkContrast = LeafspanCommunityTheme.Palette(
            canvas: base.canvas,
            ink: base.ink,
            codeBackground: base.codeBackground,
            link: .init(light: "#EAEAEA", dark: base.link.dark)
        )
        XCTAssertFalse(lowLinkContrast.isValid)
    }

    func testValidationErrorCoversFormatVersionIdentifierNameAndOptionalPalettes() {
        XCTAssertNotNil(makeTheme(formatVersion: 1).validationError())
        XCTAssertNil(makeTheme(formatVersion: 2).validationError())
        XCTAssertNil(makeTheme(formatVersion: 3).validationError())
        XCTAssertNotNil(makeTheme(formatVersion: 4).validationError())

        XCTAssertTrue(LeafspanCommunityThemeStore.isValidIdentifier("a"))
        XCTAssertTrue(LeafspanCommunityThemeStore.isValidIdentifier("a" + String(repeating: "0", count: 39)))
        XCTAssertFalse(LeafspanCommunityThemeStore.isValidIdentifier(""))
        XCTAssertFalse(LeafspanCommunityThemeStore.isValidIdentifier("1abc"))
        XCTAssertFalse(LeafspanCommunityThemeStore.isValidIdentifier("Upper"))
        XCTAssertFalse(LeafspanCommunityThemeStore.isValidIdentifier("bad_id"))
        XCTAssertFalse(LeafspanCommunityThemeStore.isValidIdentifier("../escape"))
        XCTAssertFalse(LeafspanCommunityThemeStore.isValidIdentifier("a" + String(repeating: "0", count: 40)))

        XCTAssertNotNil(makeTheme(name: "   \n ").validationError())
        XCTAssertNotNil(makeTheme(name: String(repeating: "x", count: 51)).validationError())
        XCTAssertNotNil(makeTheme(name: "Bad\u{0007}Name").validationError())
        XCTAssertNil(makeTheme(name: String(repeating: "x", count: 50)).validationError())

        let badChrome = LeafspanCommunityTheme.ChromePalette(
            toolbarSurface: .init(light: "#GGGGGG", dark: "#111111"),
            glassTint: .init(light: "#FFFFFF", dark: "#111111"),
            accent: .init(light: "#0000FF", dark: "#77AAFF")
        )
        XCTAssertNotNil(makeTheme(chrome: badChrome).validationError())

        let badSyntax = LeafspanCommunityTheme.SyntaxPalette(
            keyword: .init(light: "#112233", dark: "#AABBCC"),
            string: .init(light: "#112233", dark: "#AABBCC"),
            comment: .init(light: "#112233", dark: "bad"),
            type: .init(light: "#112233", dark: "#AABBCC"),
            number: .init(light: "#112233", dark: "#AABBCC"),
            function: .init(light: "#112233", dark: "#AABBCC")
        )
        XCTAssertNotNil(makeTheme(syntax: badSyntax).validationError())
    }

    func testTypographyAndBlocksBoundsValidation() {
        XCTAssertTrue(LeafspanCommunityTheme.Typography().isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(fontDesign: "comic").isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(headingWeight: "ultra").isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(bodySize: 13.9).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(bodySize: 24.1).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(heading1: 1.5, heading2: 1.5, heading3: 1.2).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(heading1: 2.0, heading2: 1.2, heading3: 1.2).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(pageWidth: 559).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(pageWidth: 1101).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(lineSpacing: 0.05).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(codeCorner: 16.5).isValid)

        XCTAssertTrue(LeafspanCommunityTheme.Blocks().isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Blocks(quoteRuleWidth: 0.9).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Blocks(quoteRuleWidth: 5.1).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Blocks(quoteOpacity: 0.54).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Blocks(inlineCodeScale: 0.74).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Blocks(codeBlockScale: 1.11).isValid)
    }

    func testV3TyporaParityTokensValidateRoundTripAndRejectInvalidValues() throws {
        let v3Theme = makeTheme(
            formatVersion: 3,
            id: "lapis-v3",
            name: "Lapis v3",
            typography: .init(
                fontDesign: "default",
                bodySize: 17,
                heading1: 2.1,
                heading2: 1.5,
                heading3: 1.2,
                headingWeight: "semibold",
                headingFontName: "PingFang SC",
                bodyFontName: "SF Pro Text",
                codeFontName: "SF Mono",
                headingLetterSpacing: -0.02,
                bodyLetterSpacing: 0.01,
                heading1Alignment: "center",
                heading1Weight: "bold",
                heading2Weight: "semibold",
                heading3Weight: "medium",
                heading4: 1.1,
                heading5: 1.05,
                heading6: 1.0
            ),
            blocks: .init(
                quoteRuleWidth: 3,
                quoteOpacity: 0.85,
                quoteItalic: false,
                inlineCodeScale: 0.9,
                codeBlockScale: 0.88,
                headingColor: .init(light: "#214A7B", dark: "#9AC2F5"),
                heading1RuleStyle: "underlined",
                heading2RuleStyle: "accentBar",
                headingRuleColor: .init(light: "#2F5F98", dark: "#7FB2F0"),
                blockquoteBackground: .init(light: "#EEF2F7", dark: "#1E2633"),
                blockquoteBorderColor: .init(light: "#2F5F98", dark: "#7FB2F0"),
                blockquoteCornerRadius: 8,
                inlineCodeColor: .init(light: "#214A7B", dark: "#9AC2F5"),
                inlineCodeBorder: .init(light: "#D0D9E6", dark: "#2D394B"),
                tableHeaderBackground: .init(light: "#EEF2F7", dark: "#1E2633"),
                tableStripeBackground: .init(light: "#F5F7FA", dark: "#19202B"),
                tableBorderColor: .init(light: "#D8DFE8", dark: "#2C3545"),
                horizontalRuleColor: .init(light: "#D0D7E2", dark: "#303A4A"),
                listMarkerColor: .init(light: "#2F5F98", dark: "#7FB2F0"),
                linkUnderlinePolicy: "hoverOnly"
            )
        )
        XCTAssertNil(v3Theme.validationError())
        let data = try encodeTheme(v3Theme)
        let decoded = try LeafspanCommunityThemeStore.decode(data)
        XCTAssertEqual(decoded, v3Theme)

        XCTAssertFalse(LeafspanCommunityTheme.Typography(headingFontName: "Bad\u{0007}Font").isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(headingLetterSpacing: 0.5).isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(heading1Alignment: "justify").isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Typography(heading1Weight: "black").isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Blocks(heading2RuleStyle: "doubleLine").isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Blocks(linkUnderlinePolicy: "dotted").isValid)
        XCTAssertFalse(LeafspanCommunityTheme.Blocks(blockquoteCornerRadius: 30).isValid)

        let lowContrastHeading = makeTheme(
            formatVersion: 3,
            blocks: .init(headingColor: .init(light: "#EEEEEE", dark: "#111111"))
        )
        XCTAssertNotNil(lowContrastHeading.validationError())
    }

    func testDecodeHandlesEncodingsRejectsUnknownKeysSizeLimitAndNulBytes() throws {
        let theme = makeTheme(id: "enc-theme", name: "Encoded")
        let utf8 = try encodeTheme(theme)

        XCTAssertEqual(try LeafspanCommunityThemeStore.decode(utf8), theme)

        let utf8BOM = Data([0xEF, 0xBB, 0xBF]) + utf8
        XCTAssertEqual(try LeafspanCommunityThemeStore.decode(utf8BOM), theme)

        let jsonString = try XCTUnwrap(String(data: utf8, encoding: .utf8))
        let utf16LE = Data([0xFF, 0xFE]) + Data(jsonString.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        XCTAssertEqual(try LeafspanCommunityThemeStore.decode(utf16LE), theme)

        let utf16BE = Data([0xFE, 0xFF]) + Data(jsonString.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] })
        XCTAssertEqual(try LeafspanCommunityThemeStore.decode(utf16BE), theme)

        XCTAssertThrowsError(try LeafspanCommunityThemeStore.decode(Data())) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidJSON)
        }
        XCTAssertThrowsError(try LeafspanCommunityThemeStore.decode(Data([0xEF, 0xBB, 0xBF]))) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidJSON)
        }
        XCTAssertThrowsError(try LeafspanCommunityThemeStore.decode(utf8 + Data([0x00]))) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidJSON)
        }
        XCTAssertThrowsError(
            try LeafspanCommunityThemeStore.decode(Data(repeating: 0x20, count: LeafspanCommunityThemeStore.maxBytes + 1))
        ) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .fileTooLarge)
        }

        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: utf8) as? [String: Any])
        dict["unexpectedKey"] = true
        let unknownKeyData = try JSONSerialization.data(withJSONObject: dict)
        XCTAssertThrowsError(try LeafspanCommunityThemeStore.decode(unknownKeyData)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidJSON)
        }
    }

    func testStoreImportInstalledLoadExportAndDeleteEnforceBoundaries() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let storeDir = root.appendingPathComponent("Themes", isDirectory: true)
        let store = LeafspanCommunityThemeStore(directoryURL: storeDir)
        XCTAssertTrue(store.installed().isEmpty)

        let zeta = makeTheme(id: "zeta-theme", name: "Zeta")
        let alpha = makeTheme(id: "alpha-theme", name: "alpha")
        let sourceZeta = root.appendingPathComponent("zeta.json")
        let sourceAlpha = root.appendingPathComponent("alpha.leafspan-theme")
        try encodeTheme(zeta).write(to: sourceZeta)
        try encodeTheme(alpha).write(to: sourceAlpha)

        XCTAssertEqual(try store.importFile(sourceZeta), zeta)
        XCTAssertEqual(try store.importFile(sourceAlpha), alpha)

        // Unsupported extension rejected
        let txtFile = root.appendingPathComponent("bad.txt")
        try encodeTheme(zeta).write(to: txtFile)
        XCTAssertThrowsError(try store.importFile(txtFile)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }

        // Empty file rejected
        let emptyFile = root.appendingPathComponent("empty.leafspan-theme")
        try Data().write(to: emptyFile)
        XCTAssertThrowsError(try store.importFile(emptyFile)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }

        // Oversized file rejected
        let hugeFile = root.appendingPathComponent("huge.leafspan-theme")
        try Data(repeating: 0x20, count: LeafspanCommunityThemeStore.maxBytes + 1).write(to: hugeFile)
        XCTAssertThrowsError(try store.importFile(hugeFile)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .fileTooLarge)
        }

        // Mismatched filename vs theme.id is ignored by installed()
        let mismatchTheme = makeTheme(id: "real-id", name: "Mismatch")
        let mismatchURL = storeDir.appendingPathComponent("wrong-id.leafspan-theme")
        try encodeTheme(mismatchTheme).write(to: mismatchURL)

        // Symlinked file in store is ignored by installed()
        let symlinkInStore = storeDir.appendingPathComponent("linked.leafspan-theme")
        try FileManager.default.createSymbolicLink(at: symlinkInStore, withDestinationURL: sourceAlpha)

        // Installed list sorts case-insensitively by name and filters invalid entries
        XCTAssertEqual(store.installed().map(\.id), ["alpha-theme", "zeta-theme"])
        XCTAssertEqual(store.load(id: "alpha-theme"), alpha)
        XCTAssertNil(store.load(id: "wrong-id"))
        XCTAssertNil(store.load(id: "../alpha-theme"))
        XCTAssertNil(store.load(id: "missing-theme"))

        // Export validates theme and rejects symlink destination
        let exportedURL = root.appendingPathComponent("out.leafspan-theme")
        try store.export(alpha, to: exportedURL)
        XCTAssertEqual(try LeafspanCommunityThemeStore.decode(Data(contentsOf: exportedURL)), alpha)

        let invalidTheme = makeTheme(formatVersion: 99)
        XCTAssertThrowsError(try store.export(invalidTheme, to: root.appendingPathComponent("invalid.leafspan-theme")))

        let symlinkDest = root.appendingPathComponent("symlink-out.leafspan-theme")
        try FileManager.default.createSymbolicLink(at: symlinkDest, withDestinationURL: exportedURL)
        XCTAssertThrowsError(try store.export(alpha, to: symlinkDest)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }

        // Delete removes existing, no-ops missing, rejects invalid identifier
        try store.delete(id: "zeta-theme")
        XCTAssertNil(store.load(id: "zeta-theme"))
        try store.delete(id: "zeta-theme")
        XCTAssertThrowsError(try store.delete(id: "../bad")) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidIdentifier)
        }

        // Symlinked store directory is rejected on import/load/installed
        let symlinkStoreDir = root.appendingPathComponent("LinkedThemes", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkStoreDir, withDestinationURL: storeDir)
        let symlinkStore = LeafspanCommunityThemeStore(directoryURL: symlinkStoreDir)
        XCTAssertTrue(symlinkStore.installed().isEmpty)
        XCTAssertNil(symlinkStore.load(id: "alpha-theme"))
        XCTAssertThrowsError(try symlinkStore.importFile(sourceAlpha)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidFile)
        }
    }

    func testStoreImportTyporaCSSConvertsPersistsAndEnforcesBounds() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let storeDir = root.appendingPathComponent("Themes", isDirectory: true)
        let store = LeafspanCommunityThemeStore(directoryURL: storeDir)

        let cssURL = root.appendingPathComponent("Lapis-Study.css")
        let css = """
        :root {
          --bg-color: #FAFBFD;
          --text-color: #263242;
          --primary-color: #2F5F98;
          --code-bg: #EEF2F7;
        }
        h2 { border-left: 4px solid #2F5F98; color: #214A7B; }
        blockquote { background-color: #F1F4F9; border-left: 3px solid #2F5F98; }
        """
        try Data(css.utf8).write(to: cssURL)

        let result = try store.importTyporaCSS(cssURL)
        XCTAssertEqual(result.theme.formatVersion, 3)
        XCTAssertEqual(result.theme.id, "typora-lapis-study")
        XCTAssertEqual(result.theme.name, "Typora Lapis Study")
        XCTAssertEqual(result.theme.blocks.heading2RuleStyle, "accentBar")
        XCTAssertNotNil(store.load(id: "typora-lapis-study"))
        XCTAssertEqual(store.installed().map(\.id), ["typora-lapis-study"])

        // Rejects symlinked CSS file with CSS-specific error
        let symlinkCSS = root.appendingPathComponent("linked.css")
        try FileManager.default.createSymbolicLink(at: symlinkCSS, withDestinationURL: cssURL)
        XCTAssertThrowsError(try store.importTyporaCSS(symlinkCSS)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidCSSFile)
            XCTAssertTrue((error as? LeafspanCommunityThemeError)?.localizedDescription(for: .english).contains("128 KB") == true)
        }

        // Rejects oversized CSS file (> 128 KB) with CSS-specific limit message
        let hugeCSS = root.appendingPathComponent("huge.css")
        try Data(repeating: 0x20, count: TyporaThemeConverter.maxCSSBytes + 1).write(to: hugeCSS)
        XCTAssertThrowsError(try store.importTyporaCSS(hugeCSS)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .cssFileTooLarge)
            let message = (error as? LeafspanCommunityThemeError)?.localizedDescription(for: .english) ?? ""
            XCTAssertTrue(message.contains("128 KB"))
            XCTAssertFalse(message.contains("64 KB"))
        }

        // Rejects empty CSS file with CSS-specific error
        let emptyCSS = root.appendingPathComponent("empty.css")
        try Data().write(to: emptyCSS)
        XCTAssertThrowsError(try store.importTyporaCSS(emptyCSS)) { error in
            XCTAssertEqual(error as? LeafspanCommunityThemeError, .invalidCSSFile)
        }

        // Rejects whitespace-only CSS file with TyporaThemeConversionError.emptyInput
        let blankCSS = root.appendingPathComponent("blank.css")
        try Data("   \n\t  ".utf8).write(to: blankCSS)
        XCTAssertThrowsError(try store.importTyporaCSS(blankCSS)) { error in
            XCTAssertEqual(error as? TyporaThemeConversionError, .emptyInput)
        }
    }

    func testImportTyporaCSSPreservesDistinctPureCJKThemesAndStripsBOM() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-typora-cjk-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = LeafspanCommunityThemeStore(directoryURL: root.appendingPathComponent("Themes", isDirectory: true))
        let bomPrefix = Data([0xEF, 0xBB, 0xBF])

        let css1 = """
        @charset "UTF-8";
        :root { --bg-color: #FAFBFD; --text-color: #263242; --primary-color: #2F5F98; }
        body { background-color: var(--bg-color); color: var(--text-color); }
        """
        let url1 = root.appendingPathComponent("青玉.css")
        try (bomPrefix + Data(css1.utf8)).write(to: url1)

        let css2 = """
        :root { --bg-color: #FBF8F1; --text-color: #2C2A25; --primary-color: #4A6B53; }
        body { background-color: var(--bg-color); color: var(--text-color); }
        """
        let url2 = root.appendingPathComponent("墨韵.css")
        try Data(css2.utf8).write(to: url2)

        let r1 = try store.importTyporaCSS(url1)
        let r2 = try store.importTyporaCSS(url2)

        XCTAssertNotEqual(r1.theme.id, r2.theme.id)
        XCTAssertEqual(r1.theme.colors.canvas.light, "#FAFBFD")
        XCTAssertEqual(r2.theme.colors.canvas.light, "#FBF8F1")
        XCTAssertEqual(store.installed().count, 2)
    }
}
