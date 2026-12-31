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
        XCTAssertEqual(IPadThemePreset.lapis.heading2RuleStyle, .accentBar)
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
            XCTAssertEqual(active.heading2RuleStyle, preset.heading2RuleStyle)
        }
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
            typography: LeafspanCommunityTheme.Typography(fontDesign: "default"),
            blocks: LeafspanCommunityTheme.Blocks(
                headingColor: .init(light: "#214A7B", dark: "#9AC2F5"),
                heading2RuleStyle: "accentBar",
                blockquoteBackground: .init(light: "#EEF2F7", dark: "#1D2430"),
                blockquoteBorderColor: .init(light: "#2F5F98", dark: "#7FB2F0")
            )
        )

        let activeV3 = IPadActiveTheme.from(community: v3Theme, fallback: .leafspan)
        XCTAssertEqual(activeV3.heading2RuleStyle, .accentBar)
        XCTAssertEqual(activeV3.headingDesign, .default)
        assertResolvedColorPair(activeV3.headingColor, lightHex: "#214A7B", darkHex: "#9AC2F5")
        assertResolvedColorPair(activeV3.blockquoteBackground, lightHex: "#EEF2F7", darkHex: "#1D2430")
        assertResolvedColorPair(activeV3.quoteBar, lightHex: "#2F5F98", darkHex: "#7FB2F0")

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
        XCTAssertEqual(activeV2.heading2RuleStyle, .none)
        XCTAssertEqual(activeV2.headingDesign, .default)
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
