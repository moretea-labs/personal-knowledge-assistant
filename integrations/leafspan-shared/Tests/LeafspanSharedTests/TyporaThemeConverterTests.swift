import Foundation
import XCTest
@testable import LeafspanShared

final class TyporaThemeConverterTests: XCTestCase {
    func testConvertsLapisLikeLightTyporaCSSToValidV3Theme() throws {
        let css = """
        /* Lapis-inspired Typora Theme */
        :root {
            --bg-color: #fafbfd;
            --text-color: #263242;
            --primary-color: #2f5f98;
            --code-bg: #eef2f7;
            --side-bar-bg-color: #f1f4f9;
        }
        body {
            background-color: var(--bg-color);
            color: var(--text-color);
            font-family: "LXGW WenKai", sans-serif;
            font-size: 17px;
            line-height: 1.65;
        }
        h1 {
            color: #214a7b;
            font-size: 2.1em;
            font-weight: 700;
            text-align: center;
            border-bottom: 1px solid #d0d9e6;
        }
        h2 {
            color: var(--primary-color);
            font-size: 1.5em;
            font-weight: 600;
            border-left: 4px solid var(--primary-color);
        }
        blockquote {
            background-color: #eef2f7;
            border-left: 3px solid #2f5f98;
            border-radius: 8px;
            font-style: italic;
        }
        a {
            color: var(--primary-color);
            text-decoration: none;
        }
        table th {
            background-color: #e8eef6;
        }
        @font-face {
            font-family: "Custom";
            src: url("custom.woff2");
        }
        h2::before {
            content: "#";
        }
        """

        let result = try TyporaThemeConverter.convert(css: css, id: "lapis-imported", name: "Lapis Imported")
        XCTAssertEqual(result.theme.formatVersion, 3)
        XCTAssertEqual(result.theme.id, "lapis-imported")
        XCTAssertNil(result.theme.validationError(), result.theme.validationError() ?? "")
        XCTAssertEqual(result.theme.colors.canvas.light, "#FAFBFD")
        XCTAssertEqual(result.theme.colors.ink.light, "#263242")
        XCTAssertEqual(result.theme.colors.link.light, "#2F5F98")
        XCTAssertEqual(result.theme.typography.bodyFontName, "LXGW WenKai")
        XCTAssertEqual(result.theme.typography.heading1Alignment, "center")
        XCTAssertEqual(result.theme.blocks.heading1RuleStyle, "underlined")
        XCTAssertEqual(result.theme.blocks.heading2RuleStyle, "accentBar")
        XCTAssertEqual(result.theme.blocks.linkUnderlinePolicy, "hoverOnly")
        XCTAssertTrue(result.theme.blocks.quoteItalic)
        XCTAssertFalse(result.mappedRules.isEmpty)
        XCTAssertTrue(result.skippedRules.contains(where: { $0.contains("@font-face") }))
        XCTAssertTrue(result.skippedRules.contains(where: { $0.contains("::before") }))

        let data = try JSONEncoder().encode(result.theme)
        let decoded = try LeafspanCommunityThemeStore.decode(data)
        XCTAssertEqual(decoded.id, "lapis-imported")
        XCTAssertEqual(decoded.formatVersion, 3)
    }

    func testConvertsDarkTyporaCSSWithSafeLightCompanion() throws {
        let darkCSS = """
        :root {
            --bg-color: #1a1b26;
            --text-color: #c0caf5;
            --primary-color: #7aa2f7;
            --code-bg: #24283b;
        }
        body {
            background-color: var(--bg-color);
            color: var(--text-color);
            font-size: 16px;
        }
        """

        let result = try TyporaThemeConverter.convert(css: darkCSS, name: "Tokyo Night")
        XCTAssertNil(result.theme.validationError(), result.theme.validationError() ?? "")
        XCTAssertEqual(result.theme.colors.canvas.dark, "#1A1B26")
        XCTAssertEqual(result.theme.colors.ink.dark, "#C0CAF5")
        XCTAssertGreaterThan(LeafspanCommunityTheme.ColorPair.luminance(result.theme.colors.canvas.light), 0.6)
        XCTAssertLessThan(LeafspanCommunityTheme.ColorPair.luminance(result.theme.colors.canvas.dark), 0.25)
    }

    func testRejectsEmptyAndOversizedCSS() {
        XCTAssertThrowsError(try TyporaThemeConverter.convert(css: "   \n  ")) { error in
            XCTAssertEqual(error as? TyporaThemeConversionError, .emptyInput)
        }
        let oversized = String(repeating: "a", count: TyporaThemeConverter.maxCSSBytes + 1)
        XCTAssertThrowsError(try TyporaThemeConverter.convert(css: oversized)) { error in
            XCTAssertEqual(error as? TyporaThemeConversionError, .inputTooLarge)
        }
    }

    func testGuardsDarkCodeBlockOnLightCanvasAndResolvesNestedVarFallback() throws {
        let css = """
        body {
            background-color: var(--missing-bg, rgb(250, 251, 253));
            color: #263242;
        }
        pre {
            background-color: #282c34;
        }
        """

        let result = try TyporaThemeConverter.convert(css: css, name: "Light With Dark Pre")
        XCTAssertNil(result.theme.validationError(), result.theme.validationError() ?? "")
        XCTAssertEqual(result.theme.colors.canvas.light, "#FAFBFD")
        XCTAssertEqual(result.theme.colors.ink.light, "#263242")
        XCTAssertGreaterThanOrEqual(
            LeafspanCommunityTheme.ColorPair.contrast(
                result.theme.colors.codeBackground.light,
                result.theme.colors.ink.light
            ),
            4.5
        )
    }

    func testPreservesRootVariablesAfterCharsetImportAndUTF8BOM() throws {
        let css = "\u{FEFF}" + """
        @charset "UTF-8";
        @import url("https://example.com/fonts.css");
        @namespace svg url("http://www.w3.org/2000/svg");
        :root {
            --bg-color: #fafbfd;
            --text-color: #263242;
            --primary-color: #2f5f98;
            --code-bg: #eef2f7;
        }
        body {
            background-color: var(--bg-color);
            color: var(--text-color);
        }
        a { color: var(--primary-color); }
        """

        let result = try TyporaThemeConverter.convert(css: css, id: "bom-atrule", name: "BOM AtRule")
        XCTAssertNil(result.theme.validationError(), result.theme.validationError() ?? "")
        XCTAssertEqual(result.theme.colors.canvas.light, "#FAFBFD")
        XCTAssertEqual(result.theme.colors.ink.light, "#263242")
        XCTAssertEqual(result.theme.colors.link.light, "#2F5F98")
        XCTAssertTrue(result.skippedRules.contains(where: { $0.contains("@import") }))
    }

    func testResolvesMixedCaseCSSVarsRGBABorderShorthandAndIgnoresZeroAlpha() throws {
        let css = """
        :root {
            --BgSurface: #fafbfd;
            --TextInk: #263242;
            --PrimaryAccent: #2f5f98;
        }
        body {
            background-color: var(--BgSurface);
            color: var(--TextInk);
        }
        a {
            color: var(--PrimaryAccent);
        }
        h2 {
            color: var(--PrimaryAccent);
            border-left: 4px solid rgba(47, 95, 152, 0.85);
        }
        blockquote {
            background-color: rgba(0, 0, 0, 0);
            border-left: 3px solid rgb(47, 95, 152);
        }
        """

        let result = try TyporaThemeConverter.convert(css: css, id: "mixed-rgba", name: "Mixed RGBA")
        XCTAssertNil(result.theme.validationError(), result.theme.validationError() ?? "")
        XCTAssertEqual(result.theme.colors.canvas.light, "#FAFBFD")
        XCTAssertEqual(result.theme.colors.ink.light, "#263242")
        XCTAssertEqual(result.theme.colors.link.light, "#2F5F98")
        XCTAssertEqual(result.theme.blocks.heading2RuleStyle, "accentBar")
        XCTAssertEqual(result.theme.blocks.blockquoteBorderColor?.light, "#2F5F98")
        XCTAssertNotEqual(result.theme.blocks.blockquoteBackground?.light, "#000000")
    }

    func testGeneratesDistinctDeterministicIDsForPureCJKFilenames() throws {
        let css = """
        body { background-color: #fafbfd; color: #263242; }
        """
        let first = try TyporaThemeConverter.convert(css: css, id: "typora-青玉", name: "Typora 青玉")
        let second = try TyporaThemeConverter.convert(css: css, id: "typora-墨韵", name: "Typora 墨韵")
        let firstAgain = try TyporaThemeConverter.convert(css: css, id: "typora-青玉", name: "Typora 青玉")

        XCTAssertTrue(LeafspanCommunityThemeStore.isValidIdentifier(first.theme.id))
        XCTAssertTrue(LeafspanCommunityThemeStore.isValidIdentifier(second.theme.id))
        XCTAssertNotEqual(first.theme.id, "typora")
        XCTAssertNotEqual(second.theme.id, "typora")
        XCTAssertNotEqual(first.theme.id, second.theme.id)
        XCTAssertEqual(first.theme.id, firstAgain.theme.id)
    }

    func testParsesNamedColorsHSLPercentHeadingScalesAndSerifStacksWithSansFallback() throws {
        let css = """
        body {
            background-color: white;
            color: black;
            font-family: "Baskerville", serif, sans-serif;
            font-size: 16px;
        }
        h1 {
            font-size: 210%;
            color: hsl(210deg 60% 32% / 0.95);
        }
        a {
            color: hsla(215, 70%, 40%, 0.9);
        }
        code {
            color: #c7254e;
            background-color: hsl(220, 25%, 95%);
        }
        blockquote {
            background-color: hsla(0, 0%, 0%, 0);
            border-left: 3px solid navy;
        }
        hr {
            background-color: #d8dee9;
        }
        """

        let result = try TyporaThemeConverter.convert(css: css, id: "named-hsl-serif", name: "Named HSL Serif")
        XCTAssertNil(result.theme.validationError(), result.theme.validationError() ?? "")
        XCTAssertEqual(result.theme.colors.canvas.light, "#FFFFFF")
        XCTAssertEqual(result.theme.colors.ink.light, "#000000")
        XCTAssertEqual(result.theme.typography.fontDesign, "serif")
        XCTAssertEqual(result.theme.typography.heading1, 2.10, accuracy: 0.01)
        XCTAssertNotNil(result.theme.blocks.headingColor)
        XCTAssertEqual(result.theme.blocks.inlineCodeColor?.light, "#C7254E")
        XCTAssertEqual(result.theme.blocks.horizontalRuleColor?.light, "#D8DEE9")
        XCTAssertEqual(result.theme.blocks.blockquoteBorderColor?.light, "#000080")
        XCTAssertNil(result.theme.blocks.blockquoteBackground)

        let encoded = try JSONEncoder().encode(result.theme)
        let decoded = try LeafspanCommunityThemeStore.decode(encoded)
        XCTAssertEqual(decoded.blocks.inlineCodeColor, result.theme.blocks.inlineCodeColor)
        XCTAssertEqual(decoded.blocks.horizontalRuleColor, result.theme.blocks.horizontalRuleColor)
    }

    func testDoesNotMisclassifySansSerifNameContainingSerifAsSerifDesign() throws {
        let css = """
        body {
            background-color: white;
            color: black;
            font-family: "Microsoft Sans Serif", sans-serif;
        }
        """
        let result = try TyporaThemeConverter.convert(css: css, id: "sans-name", name: "Sans Name")
        XCTAssertEqual(result.theme.typography.fontDesign, "default")

        let monoCSS = """
        body {
            background-color: white;
            color: black;
            font-family: "JetBrains Mono", monospace;
        }
        """
        let monoResult = try TyporaThemeConverter.convert(css: monoCSS, id: "mono-name", name: "Mono Name")
        XCTAssertEqual(monoResult.theme.typography.fontDesign, "monospaced")
    }
}
