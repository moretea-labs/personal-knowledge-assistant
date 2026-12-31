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
}
