import LeafspanShared
import SwiftUI
import UIKit
import XCTest
@testable import Leafspan

final class LeafspanIPadThemeParityTests: XCTestCase {
    func testBuiltInPresetsIncludeEditorialTrio() {
        let presets = IPadThemePreset.allCases
        XCTAssertTrue(presets.contains(.lapis))
        XCTAssertTrue(presets.contains(.newsprint))
        XCTAssertTrue(presets.contains(.matcha))
        XCTAssertEqual(presets.count, 14)
    }

    func testHeadingOrnamentRulesMatchMacOSParity() {
        XCTAssertEqual(IPadThemePreset.newsprint.heading1RuleStyle, .underlined)
        XCTAssertEqual(IPadThemePreset.leafspan.heading1RuleStyle, .none)
        XCTAssertEqual(IPadThemePreset.lapis.heading2RuleStyle, .accentBar)
        XCTAssertEqual(IPadThemePreset.nord.heading2RuleStyle, .accentBar)
        XCTAssertEqual(IPadThemePreset.leafspan.heading2RuleStyle, .underlined)
        XCTAssertEqual(IPadThemePreset.newsprint.heading2RuleStyle, .underlined)
        XCTAssertEqual(IPadThemePreset.matcha.heading2RuleStyle, .underlined)
        XCTAssertEqual(IPadThemePreset.system.heading2RuleStyle, .none)
    }

    func testBlockquoteItalicAndHeadingScalesAreOrdered() {
        XCTAssertTrue(IPadThemePreset.newsprint.blockquoteItalic)
        XCTAssertTrue(IPadThemePreset.warm.blockquoteItalic)
        XCTAssertFalse(IPadThemePreset.lapis.blockquoteItalic)
        XCTAssertFalse(IPadThemePreset.matcha.blockquoteItalic)

        for preset in IPadThemePreset.allCases {
            let active = IPadActiveTheme.from(preset: preset)
            XCTAssertGreaterThan(active.heading1Scale, active.heading2Scale)
            XCTAssertGreaterThan(active.heading2Scale, active.heading3Scale)
            XCTAssertGreaterThan(active.heading3Scale, 1.0)
            XCTAssertEqual(active.heading1RuleStyle, preset.heading1RuleStyle)
            XCTAssertEqual(active.heading2RuleStyle, preset.heading2RuleStyle)
        }
    }

    func testCommunityThemePropagatesBodyDesignAndInlineCodeColor() throws {
        let base = LeafspanCommunityTheme.starterTemplate()
        let roundedTheme = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "rounded-inline-code-test",
            name: "Rounded Inline Code",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(fontDesign: "rounded"),
            blocks: LeafspanCommunityTheme.Blocks(
                inlineCodeColor: .init(light: "#9E4F28", dark: "#F1BD99")
            )
        )
        let active = IPadActiveTheme.from(community: roundedTheme, fallback: .leafspan)
        XCTAssertEqual(active.bodyDesign, .rounded)
        XCTAssertEqual(active.headingDesign, .rounded)
        assertResolvedColorPair(active.inlineCodeColor, lightHex: "#9E4F28", darkHex: "#F1BD99")

        let presetActive = IPadActiveTheme.from(preset: .leafspan)
        assertResolvedColorPair(presetActive.inlineCodeColor, lightHex: "#9E4F28", darkHex: "#F1BD99")
    }

    func testCommunityThemeV3TokensOverrideFallbackAndDefaultRuleToNone() {
        let base = LeafspanCommunityTheme.starterTemplate()
        let v3Theme = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "typora-lapis-test",
            name: "Typora Lapis Test",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(
                fontDesign: "default",
                heading1Alignment: "center",
                heading1Weight: "bold",
                heading2Weight: "semibold",
                heading3Weight: "medium",
                heading4: 1.12,
                heading5: 1.04,
                heading6: 0.98
            ),
            blocks: LeafspanCommunityTheme.Blocks(
                headingColor: .init(light: "#214A7B", dark: "#9AC2F5"),
                heading1RuleStyle: "underlined",
                heading2RuleStyle: "accentBar",
                headingRuleColor: .init(light: "#C9D6E6", dark: "#2F3D52"),
                blockquoteBackground: .init(light: "#EEF2F7", dark: "#1D2430"),
                blockquoteBorderColor: .init(light: "#2F5F98", dark: "#7FB2F0"),
                blockquoteCornerRadius: 6,
                tableHeaderBackground: .init(light: "#E4EBF4", dark: "#222B38"),
                tableStripeBackground: .init(light: "#F5F8FC", dark: "#19202B"),
                tableBorderColor: .init(light: "#D2DCE8", dark: "#2C384B"),
                horizontalRuleColor: .init(light: "#CCD6E3", dark: "#324054"),
                listMarkerColor: .init(light: "#2F5F98", dark: "#7FB2F0"),
                linkUnderlinePolicy: "hoverOnly"
            )
        )

        let activeV3 = IPadActiveTheme.from(community: v3Theme, fallback: .leafspan)
        XCTAssertEqual(activeV3.heading1Alignment, .center)
        XCTAssertEqual(activeV3.heading1RuleStyle, .underlined)
        XCTAssertEqual(activeV3.heading2RuleStyle, .accentBar)
        XCTAssertEqual(activeV3.headingDesign, .default)
        XCTAssertEqual(activeV3.heading1Weight, .bold)
        XCTAssertEqual(activeV3.heading2Weight, .semibold)
        XCTAssertEqual(activeV3.heading3Weight, .medium)
        XCTAssertEqual(activeV3.heading4Scale, 1.12, accuracy: 0.001)
        XCTAssertEqual(activeV3.heading5Scale, 1.04, accuracy: 0.001)
        XCTAssertEqual(activeV3.heading6Scale, 0.98, accuracy: 0.001)
        XCTAssertEqual(activeV3.blockquoteCornerRadius, 6, accuracy: 0.001)
        XCTAssertEqual(activeV3.linkUnderlinePolicy, .hoverOnly)
        assertResolvedColorPair(activeV3.headingColor, lightHex: "#214A7B", darkHex: "#9AC2F5")
        assertResolvedColorPair(activeV3.headingRuleColor, lightHex: "#C9D6E6", darkHex: "#2F3D52")
        assertResolvedColorPair(activeV3.blockquoteBackground, lightHex: "#EEF2F7", darkHex: "#1D2430")
        assertResolvedColorPair(activeV3.quoteBar, lightHex: "#2F5F98", darkHex: "#7FB2F0")
        assertResolvedColorPair(activeV3.tableHeaderBackground, lightHex: "#E4EBF4", darkHex: "#222B38")
        assertResolvedColorPair(activeV3.tableStripeBackground, lightHex: "#F5F8FC", darkHex: "#19202B")
        assertResolvedColorPair(activeV3.tableBorderColor, lightHex: "#D2DCE8", darkHex: "#2C384B")
        assertResolvedColorPair(activeV3.horizontalRuleColor, lightHex: "#CCD6E3", darkHex: "#324054")
        assertResolvedColorPair(activeV3.listMarkerColor, lightHex: "#2F5F98", darkHex: "#7FB2F0")
        assertResolvedColorPair(activeV3.linkColor, lightHex: base.colors.link.light, darkHex: base.colors.link.dark)

        let minimalV2Theme = LeafspanCommunityTheme(
            formatVersion: 2,
            id: "minimal-v2",
            name: "Minimal V2",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(fontDesign: "default"),
            blocks: LeafspanCommunityTheme.Blocks()
        )
        let activeV2 = IPadActiveTheme.from(community: minimalV2Theme, fallback: .leafspan)
        XCTAssertEqual(activeV2.heading1Alignment, .leading)
        XCTAssertEqual(activeV2.heading1RuleStyle, .none)
        XCTAssertEqual(activeV2.heading2RuleStyle, .none)
        XCTAssertEqual(activeV2.headingDesign, .default)
        XCTAssertEqual(activeV2.linkUnderlinePolicy, .subtle)
        XCTAssertEqual(activeV2.blockquoteCornerRadius, 12, accuracy: 0.001)
        assertResolvedColorPair(
            activeV2.headingColor,
            lightHex: base.colors.ink.light,
            darkHex: base.colors.ink.dark
        )
    }

    private func assertResolvedColorPair(
        _ color: Color,
        lightHex: String,
        darkHex: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let lightResolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let darkResolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        XCTAssertEqual(lightResolved, IPadThemePreset.hexColor(lightHex), file: file, line: line)
        XCTAssertEqual(darkResolved, IPadThemePreset.hexColor(darkHex), file: file, line: line)
    }
}
