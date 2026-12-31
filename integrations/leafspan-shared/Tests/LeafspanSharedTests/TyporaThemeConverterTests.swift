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
}
