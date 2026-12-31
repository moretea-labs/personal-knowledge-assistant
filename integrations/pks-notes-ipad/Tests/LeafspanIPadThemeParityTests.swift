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

    @MainActor
    func testAppearanceStoreThemeSelectionSupportsCommunityRevertToSamePresetAndDeletion() throws {
        let suiteName = "leafspan.test.appearance.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-theme-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let communityStore = LeafspanCommunityThemeStore(directoryURL: tempDir)
        let appearance = IPadAppearanceStore(
            userDefaults: defaults,
            communityStore: communityStore,
            loadInstalledAsync: false
        )

        XCTAssertEqual(appearance.themeSelection, .preset(.leafspan))

        let starter = LeafspanCommunityTheme.starterTemplate()
        let customTheme = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "custom-settings-revert",
            name: "Custom Revert Test",
            colors: starter.colors,
            chrome: starter.chrome,
            syntax: nil,
            typography: starter.typography,
            blocks: starter.blocks
        )
        let tempFile = tempDir.appendingPathComponent("\(customTheme.id).\(LeafspanCommunityTheme.fileExtension)")
        try communityStore.export(customTheme, to: tempFile)

        let imported = try appearance.importCommunityTheme(from: tempFile)
        XCTAssertEqual(appearance.themeSelection, .community(imported.id))
        XCTAssertEqual(appearance.activeCommunityTheme?.id, imported.id)
        XCTAssertTrue(appearance.pickerCommunityThemes.contains(where: { $0.id == imported.id }))

        // Selecting the underlying default preset (.leafspan) via themeSelection must clear community override.
        appearance.themeSelection = .preset(.leafspan)
        XCTAssertEqual(appearance.themeSelection, .preset(.leafspan))
        XCTAssertNil(appearance.activeCommunityTheme)
        XCTAssertEqual(appearance.theme.preset, .leafspan)

        // Switching back to the community theme via themeSelection works, and deleting it falls back to preset.
        appearance.themeSelection = .community(imported.id)
        XCTAssertEqual(appearance.themeSelection, .community(imported.id))
        try appearance.deleteCommunityTheme(id: imported.id)
        XCTAssertEqual(appearance.themeSelection, .preset(.leafspan))
        XCTAssertNil(appearance.activeCommunityTheme)
    }

    @MainActor
    func testPickerCommunityThemesIncludesActiveCommunityThemeBeforeAsyncLoadCompletes() throws {
        let suiteName = "leafspan.test.appearance.preload.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-theme-preload-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let communityStore = LeafspanCommunityThemeStore(directoryURL: tempDir)
        let starter = LeafspanCommunityTheme.starterTemplate()
        let customTheme = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "preloaded-community",
            name: "Preloaded Community",
            colors: starter.colors,
            chrome: starter.chrome,
            syntax: nil,
            typography: starter.typography,
            blocks: starter.blocks
        )
        let tempFile = tempDir.appendingPathComponent("\(customTheme.id).\(LeafspanCommunityTheme.fileExtension)")
        try communityStore.export(customTheme, to: tempFile)
        _ = try communityStore.importFile(tempFile)
        defaults.set(customTheme.id, forKey: "leafspan.ipad.communityThemeID")

        // Simulate store creation before async `installed()` finishes loading `installedCommunityThemes`.
        let appearance = IPadAppearanceStore(
            userDefaults: defaults,
            communityStore: communityStore,
            loadInstalledAsync: false
        )
        XCTAssertTrue(appearance.installedCommunityThemes.isEmpty)
        XCTAssertEqual(appearance.themeSelection, .community(customTheme.id))
        XCTAssertEqual(appearance.pickerCommunityThemes.map(\.id), [customTheme.id])
    }

    func testBuiltInPresetsUseThemeLinkColorAndCommunityConsumesAllV3Tokens() throws {
        // Built-in presets must not all collapse to system blue .link
        let lapis = IPadActiveTheme.from(preset: .lapis)
        assertResolvedColorPair(lapis.linkColor, lightHex: "#2B5C99", darkHex: "#8AB8F0")
        XCTAssertEqual(lapis.headingLetterSpacing, -0.005, accuracy: 0.0001)

        let newsprint = IPadActiveTheme.from(preset: .newsprint)
        assertResolvedColorPair(newsprint.linkColor, lightHex: "#5C4634", darkHex: "#D8B998")
        XCTAssertEqual(newsprint.headingLetterSpacing, -0.01, accuracy: 0.0001)

        let starter = LeafspanCommunityTheme.starterTemplate()
        let raw = try JSONEncoder().encode(starter)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        json["id"] = "v3-full-tokens"
        json["name"] = "V3 Full Tokens"
        var typo = try XCTUnwrap(json["typography"] as? [String: Any])
        typo["headingFontName"] = "Georgia"
        typo["bodyFontName"] = "Helvetica"
        typo["codeFontName"] = "Menlo"
        typo["headingLetterSpacing"] = 0.04
        typo["bodyLetterSpacing"] = 0.02
        json["typography"] = typo

        var blocks = try XCTUnwrap(json["blocks"] as? [String: Any])
        blocks["inlineCodeBorder"] = ["light": "#C9D4E2", "dark": "#3A495C"]
        blocks["linkUnderlinePolicy"] = "always"
        json["blocks"] = blocks

        let v3Data = try JSONSerialization.data(withJSONObject: json)
        let v3Theme = try JSONDecoder().decode(LeafspanCommunityTheme.self, from: v3Data)
        let active = IPadActiveTheme.from(community: v3Theme)
        XCTAssertEqual(active.headingFontName, "Georgia")
        XCTAssertEqual(active.bodyFontName, "Helvetica")
        XCTAssertEqual(active.codeFontName, "Menlo")
        XCTAssertEqual(active.headingLetterSpacing, 0.04, accuracy: 0.0001)
        XCTAssertEqual(active.bodyLetterSpacing, 0.02, accuracy: 0.0001)
        XCTAssertEqual(active.linkUnderlinePolicy, .always)
        let border = try XCTUnwrap(active.inlineCodeBorder)
        assertResolvedColorPair(border, lightHex: "#C9D4E2", darkHex: "#3A495C")

        let liveTheme = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: active,
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false
        )
        XCTAssertEqual(liveTheme.headingFontName, "Georgia")
        XCTAssertEqual(liveTheme.bodyFontName, "Helvetica")
        XCTAssertEqual(liveTheme.codeFontName, "Menlo")
        XCTAssertEqual(liveTheme.headingLetterSpacing, 0.04, accuracy: 0.0001)
        XCTAssertEqual(liveTheme.bodyLetterSpacing, 0.02, accuracy: 0.0001)
        XCTAssertNotNil(liveTheme.inlineCodeBorderColor)

        let storage = NSTextStorage(string: "# Heading\nBody with `code`")
        IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: storage.length, length: 0),
            theme: liveTheme,
            isFocused: false
        )
        let headingKern = storage.attribute(.kern, at: 2, effectiveRange: nil) as? CGFloat
        XCTAssertNotNil(headingKern)
        XCTAssertGreaterThan(headingKern ?? 0, 0.5)

        let bodyIndex = (storage.string as NSString).range(of: "Body").location
        let bodyKern = storage.attribute(.kern, at: bodyIndex, effectiveRange: nil) as? CGFloat
        XCTAssertNotNil(bodyKern)
        XCTAssertEqual(bodyKern ?? 0, 0.02 * 16, accuracy: 0.01)

        let codeIndex = (storage.string as NSString).range(of: "code").location
        XCTAssertNotNil(storage.attribute(.leafspanIPadInlineCodeBorder, at: codeIndex, effectiveRange: nil))

        // Verify custom bodyFontName, codeFontName, and kern isolation across blockquote, footnote, heading, and code.
        let richSource = """
        # Top `codeInHeading` ***BoldItalic***
        > Quoted Helvetica text
        Body prose with `inlineCode`
        ```swift
        let a = 1
        ```
        [^1]: Footnote Helvetica text
        """
        let richNS = richSource as NSString
        let richStorage = NSTextStorage(string: richSource)
        let richDoc = IPadLiveMarkdownStyler.applyLiveStyling(
            to: richStorage,
            selection: NSRange(location: richStorage.length, length: 0),
            theme: liveTheme,
            isFocused: false
        )
        XCTAssertNotNil(richDoc)

        let quoteFont = richStorage.attribute(.font, at: richNS.range(of: "Quoted").location, effectiveRange: nil) as? UIFont
        XCTAssertEqual(quoteFont?.familyName, "Helvetica")
        let fnFont = richStorage.attribute(.font, at: richNS.range(of: "Footnote").location, effectiveRange: nil) as? UIFont
        XCTAssertEqual(fnFont?.familyName, "Helvetica")
        let headingMonoFont = richStorage.attribute(.font, at: richNS.range(of: "codeInHeading").location, effectiveRange: nil) as? UIFont
        XCTAssertEqual(headingMonoFont?.familyName, "Menlo")
        let boldItalicFont = richStorage.attribute(.font, at: richNS.range(of: "BoldItalic").location, effectiveRange: nil) as? UIFont
        XCTAssertEqual(boldItalicFont?.familyName, "Georgia")

        let inlineCodeKern = richStorage.attribute(.kern, at: richNS.range(of: "inlineCode").location, effectiveRange: nil) as? CGFloat
        XCTAssertEqual(inlineCodeKern ?? 0, 0, accuracy: 0.001)
        let codeBlockKern = richStorage.attribute(.kern, at: richNS.range(of: "let a = 1").location, effectiveRange: nil) as? CGFloat
        XCTAssertEqual(codeBlockKern ?? 0, 0, accuracy: 0.001)
    }

    func testHeadingTransformAndInlineCodeScalePropagateThroughLiveEditorAndExport() throws {
        let leafspanPreset = IPadActiveTheme.from(preset: .leafspan)
        XCTAssertEqual(leafspanPreset.headingTransform, .none)
        XCTAssertEqual(leafspanPreset.inlineCodeScale, 0.88, accuracy: 0.001)

        let midnightPreset = IPadActiveTheme.from(preset: .midnight)
        XCTAssertEqual(midnightPreset.inlineCodeScale, 0.94, accuracy: 0.001)

        let base = LeafspanCommunityTheme.starterTemplate()
        let raw = try JSONEncoder().encode(base)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        json["id"] = "v3-transform-scale-test"
        json["name"] = "V3 Transform & Scale"
        var typo = try XCTUnwrap(json["typography"] as? [String: Any])
        typo["headingTransform"] = "uppercase"
        json["typography"] = typo
        var blocks = try XCTUnwrap(json["blocks"] as? [String: Any])
        blocks["inlineCodeScale"] = 0.78
        json["blocks"] = blocks

        let decoded = try JSONDecoder().decode(LeafspanCommunityTheme.self, from: JSONSerialization.data(withJSONObject: json))
        let active = IPadActiveTheme.from(community: decoded)
        XCTAssertEqual(active.headingTransform, .uppercase)
        XCTAssertEqual(active.inlineCodeScale, 0.78, accuracy: 0.001)

        let exported = active.sharedExportTheme()
        XCTAssertEqual(exported.typography.headingTransform, "uppercase")
        XCTAssertEqual(exported.blocks.inlineCodeScale, 0.78, accuracy: 0.001)
        XCTAssertNil(exported.validationError())

        let liveTheme = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: active,
            fontSize: 20,
            lineSpacing: 6,
            useSerifFont: false
        )
        XCTAssertEqual(liveTheme.inlineCodeScale, 0.78, accuracy: 0.001)

        let sample = "# Title `hdrCode`\nBody `bodyCode`"
        let ns = sample as NSString
        let storage = NSTextStorage(string: sample)
        IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: storage.length, length: 0),
            theme: liveTheme,
            isFocused: false
        )
        let bodyCodeFont = storage.attribute(.font, at: ns.range(of: "bodyCode").location, effectiveRange: nil) as? UIFont
        XCTAssertEqual(bodyCodeFont?.pointSize ?? 0, (20 * 0.78).rounded(), accuracy: 0.1)

        let h1Size = (20 * liveTheme.heading1Scale).rounded()
        let hdrCodeFont = storage.attribute(.font, at: ns.range(of: "hdrCode").location, effectiveRange: nil) as? UIFont
        XCTAssertEqual(hdrCodeFont?.pointSize ?? 0, (h1Size * 0.78).rounded(), accuracy: 0.1)
    }


    func testThemeSwatchPreviewSpecReflectsOrnamentsAndV3Tokens() {
        let lapisSpec = IPadThemeSwatchPreviewSpec(theme: IPadActiveTheme.from(preset: .lapis))
        XCTAssertEqual(lapisSpec.headingOrnament, .accentBar)
        XCTAssertFalse(lapisSpec.isCenteredHeading)
        XCTAssertFalse(lapisSpec.showsBlockquoteItalicAccent)

        let newsprintSpec = IPadThemeSwatchPreviewSpec(theme: IPadActiveTheme.from(preset: .newsprint))
        XCTAssertEqual(newsprintSpec.headingOrnament, .underlined)
        XCTAssertTrue(newsprintSpec.showsBlockquoteItalicAccent)

        let systemSpec = IPadThemeSwatchPreviewSpec(theme: IPadActiveTheme.from(preset: .system))
        XCTAssertEqual(systemSpec.headingOrnament, .clean)

        let base = LeafspanCommunityTheme.starterTemplate()
        let v3Theme = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "swatch-v3-test",
            name: "Swatch V3",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(
                fontDesign: "serif",
                heading1Alignment: "center"
            ),
            blocks: LeafspanCommunityTheme.Blocks(
                heading2RuleStyle: "accentBar",
                blockquoteCornerRadius: 10,
                inlineCodeBorder: .init(light: "#CBD5E1", dark: "#334155")
            )
        )
        let v3Spec = IPadThemeSwatchPreviewSpec(theme: IPadActiveTheme.from(community: v3Theme))
        XCTAssertTrue(v3Spec.isCenteredHeading)
        XCTAssertEqual(v3Spec.headingOrnament, .accentBar)
        XCTAssertTrue(v3Spec.hasInlineCodeBorder)
        XCTAssertEqual(v3Spec.quoteCornerRadius, 2.5, accuracy: 0.001)
    }

    func testCodeBlockAndBlockquoteTokensPropagateThroughLiveEditorAndExport() throws {
        let midnight = IPadActiveTheme.from(preset: .midnight)
        XCTAssertEqual(midnight.codeBlockScale, 0.92, accuracy: 0.001)
        XCTAssertEqual(midnight.codePadding, 14, accuracy: 0.001)
        XCTAssertEqual(midnight.codeCorner, 8, accuracy: 0.001)
        XCTAssertEqual(midnight.quoteRuleWidth, 2.5, accuracy: 0.001)
        XCTAssertEqual(midnight.quoteOpacity, 0.80, accuracy: 0.001)

        let newsprint = IPadActiveTheme.from(preset: .newsprint)
        XCTAssertEqual(newsprint.codeBlockScale, 0.86, accuracy: 0.001)
        XCTAssertEqual(newsprint.codePadding, 18, accuracy: 0.001)
        XCTAssertEqual(newsprint.codeCorner, 6, accuracy: 0.001)
        XCTAssertEqual(newsprint.quoteRuleWidth, 2.0, accuracy: 0.001)
        XCTAssertEqual(newsprint.quoteOpacity, 0.84, accuracy: 0.001)

        let base = LeafspanCommunityTheme.starterTemplate()
        let custom = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "code-quote-parity-test",
            name: "Code Quote Parity",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(
                codePadding: 22,
                codeCorner: 4
            ),
            blocks: LeafspanCommunityTheme.Blocks(
                quoteRuleWidth: 4.0,
                quoteOpacity: 0.92,
                codeBlockScale: 1.05
            )
        )
        let active = IPadActiveTheme.from(community: custom)
        XCTAssertEqual(active.codeBlockScale, 1.05, accuracy: 0.001)
        XCTAssertEqual(active.codePadding, 22, accuracy: 0.001)
        XCTAssertEqual(active.codeCorner, 4, accuracy: 0.001)
        XCTAssertEqual(active.quoteRuleWidth, 4.0, accuracy: 0.001)
        XCTAssertEqual(active.quoteOpacity, 0.92, accuracy: 0.001)

        let exported = active.sharedExportTheme()
        XCTAssertEqual(exported.typography.codePadding, 22, accuracy: 0.001)
        XCTAssertEqual(exported.typography.codeCorner, 4, accuracy: 0.001)
        XCTAssertEqual(exported.blocks.quoteRuleWidth, 4.0, accuracy: 0.001)
        XCTAssertEqual(exported.blocks.quoteOpacity, 0.92, accuracy: 0.001)
        XCTAssertEqual(exported.blocks.codeBlockScale, 1.05, accuracy: 0.001)
        XCTAssertNil(exported.validationError())

        let liveTheme = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: active,
            fontSize: 20,
            lineSpacing: 6,
            useSerifFont: false
        )
        XCTAssertEqual(liveTheme.codeBlockScale, 1.05, accuracy: 0.001)
        XCTAssertEqual(liveTheme.codePadding, 22, accuracy: 0.001)
        XCTAssertEqual(liveTheme.codeCorner, 4, accuracy: 0.001)
        XCTAssertEqual(liveTheme.blockquoteRuleWidth, 4.0, accuracy: 0.001)

        let sample = "> Quote body\n\n```swift\nlet x = 1\n```\n"
        let ns = sample as NSString
        let storage = NSTextStorage(string: sample)
        IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: storage.length, length: 0),
            theme: liveTheme,
            isFocused: false
        )

        let quoteLoc = ns.range(of: "Quote body").location
        let bar = try XCTUnwrap(storage.attribute(.leafspanIPadBlockquoteBar, at: quoteLoc, effectiveRange: nil) as? IPadLiveMarkdownBlockquoteBar)
        XCTAssertEqual(bar.width, 4.0, accuracy: 0.001)

        let codeLoc = ns.range(of: "let x = 1").location
        let codeFont = try XCTUnwrap(storage.attribute(.font, at: codeLoc, effectiveRange: nil) as? UIFont)
        XCTAssertEqual(codeFont.pointSize, (20 * 1.05).rounded(), accuracy: 0.1)
        let codeCornerAttr = try XCTUnwrap(storage.attribute(.leafspanIPadCodeBlockCornerRadius, at: codeLoc, effectiveRange: nil) as? CGFloat)
        XCTAssertEqual(codeCornerAttr, 4, accuracy: 0.001)
        let codeParagraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: codeLoc, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(codeParagraph.firstLineHeadIndent, 22, accuracy: 0.01)
        XCTAssertEqual(codeParagraph.headIndent, 22, accuracy: 0.01)
        XCTAssertEqual(codeParagraph.tailIndent, -22, accuracy: 0.01)

        let activeFenceLoc = ns.range(of: "```swift").location
        let activeStorage = NSTextStorage(string: sample)
        IPadLiveMarkdownStyler.applyLiveStyling(
            to: activeStorage,
            selection: NSRange(location: activeFenceLoc, length: 0),
            theme: liveTheme,
            isFocused: true
        )
        let activeFenceParagraph = try XCTUnwrap(activeStorage.attribute(.paragraphStyle, at: activeFenceLoc, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(activeFenceParagraph.firstLineHeadIndent, 22, accuracy: 0.01)
        XCTAssertEqual(activeFenceParagraph.headIndent, 22, accuracy: 0.01)
        XCTAssertEqual(activeFenceParagraph.tailIndent, -22, accuracy: 0.01)
    }

    func testQuoteInsetOpacityListSpacingAndPageWidthPropagateThroughEditorReaderAndExport() throws {
        let base = LeafspanCommunityTheme.starterTemplate()
        let custom = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "spacing-measure-parity-test",
            name: "Spacing Measure Parity",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(
                pageWidth: 920,
                quoteInset: 24,
                listSpacing: 0.75
            ),
            blocks: LeafspanCommunityTheme.Blocks(
                quoteOpacity: 0.91
            )
        )

        let active = IPadActiveTheme.from(community: custom)
        XCTAssertEqual(active.quoteInset, 24, accuracy: 0.001)
        XCTAssertEqual(active.listSpacing, 0.75, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(active.pageWidth), 920, accuracy: 0.001)

        // Editorial Reader helpers honor community pageWidth and listSpacing while presets defer to readingScale.
        XCTAssertEqual(
            IPadEditorialMarkdownReader.resolvedMaxReadingWidth(theme: active, readingScale: .compact),
            920,
            accuracy: 0.001
        )
        let presetTheme = IPadActiveTheme.from(preset: .leafspan)
        XCTAssertNil(presetTheme.pageWidth)
        XCTAssertEqual(
            IPadEditorialMarkdownReader.resolvedMaxReadingWidth(theme: presetTheme, readingScale: .comfortable),
            IPadReadingScale.comfortable.maxReadingWidth,
            accuracy: 0.001
        )
        XCTAssertEqual(
            IPadEditorialMarkdownReader.listItemVerticalPadding(theme: active, bodyPointSize: 20),
            8,
            accuracy: 0.001
        )

        // Export preserves quoteInset, listSpacing, and community pageWidth.
        let exported = active.sharedExportTheme()
        XCTAssertEqual(exported.typography.pageWidth, 920, accuracy: 0.001)
        XCTAssertEqual(exported.typography.quoteInset, 24, accuracy: 0.001)
        XCTAssertEqual(exported.typography.listSpacing, 0.75, accuracy: 0.001)
        XCTAssertNil(exported.validationError())

        // Live Editor applies quoteInset, quoteOpacity, and listSpacing across quotes, bullets, and tasks.
        let liveTheme = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: active,
            fontSize: 20,
            lineSpacing: 6,
            useSerifFont: false
        )
        XCTAssertEqual(liveTheme.blockquoteInset, 24, accuracy: 0.001)
        XCTAssertEqual(liveTheme.blockquoteOpacity, 0.91, accuracy: 0.001)
        XCTAssertEqual(liveTheme.listSpacing, 0.75, accuracy: 0.001)

        let sample = "> > Nested quote\n\n- Bullet item\n- [x] Task item\n"
        let ns = sample as NSString
        let storage = NSTextStorage(string: sample)
        IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: storage.length, length: 0),
            theme: liveTheme,
            isFocused: false
        )

        let quoteLoc = ns.range(of: "Nested quote").location
        let quoteParagraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: quoteLoc, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(quoteParagraph.firstLineHeadIndent, 48, accuracy: 0.01)
        XCTAssertEqual(quoteParagraph.headIndent, 48, accuracy: 0.01)
        let quoteBar = try XCTUnwrap(storage.attribute(.leafspanIPadBlockquoteBar, at: quoteLoc, effectiveRange: nil) as? IPadLiveMarkdownBlockquoteBar)
        XCTAssertEqual(quoteBar.inset, 24, accuracy: 0.001)
        let quoteColor = try XCTUnwrap(storage.attribute(.foregroundColor, at: quoteLoc, effectiveRange: nil) as? UIColor)
        var alpha: CGFloat = 0
        quoteColor.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 0.91, accuracy: 0.01)

        let bulletLoc = ns.range(of: "Bullet item").location
        let bulletParagraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: bulletLoc, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(bulletParagraph.paragraphSpacing, 15, accuracy: 0.01)

        let taskLoc = ns.range(of: "Task item").location
        let taskParagraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: taskLoc, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(taskParagraph.paragraphSpacing, 15, accuracy: 0.01)

        // Editor reading column layout resolves community pageWidth and built-in readingScale parity.
        XCTAssertEqual(
            IPadMarkdownReadingColumnLayout.resolvedMaxWidth(theme: active, readingScale: .compact),
            920,
            accuracy: 0.001
        )
        for scale in IPadReadingScale.allCases {
            XCTAssertEqual(
                IPadMarkdownReadingColumnLayout.resolvedMaxWidth(theme: presetTheme, readingScale: scale),
                scale.maxReadingWidth,
                accuracy: 0.001
            )
            XCTAssertEqual(
                IPadEditorialMarkdownReader.resolvedMaxReadingWidth(theme: presetTheme, readingScale: scale),
                IPadMarkdownReadingColumnLayout.resolvedMaxWidth(theme: presetTheme, readingScale: scale),
                accuracy: 0.001
            )
        }

        let wideBaseInset = UIEdgeInsets(top: 20, left: 0, bottom: 100, right: 0)
        XCTAssertEqual(
            IPadMarkdownReadingColumnLayout.textContainerInset(
                viewportWidth: 1366,
                maxColumnWidth: IPadMarkdownReadingColumnLayout.resolvedMaxWidth(theme: active, readingScale: .comfortable),
                minimumPadding: 24,
                baseInset: wideBaseInset
            ),
            UIEdgeInsets(top: 20, left: 223, bottom: 100, right: 223)
        )
        XCTAssertEqual(
            IPadMarkdownReadingColumnLayout.textContainerInset(
                viewportWidth: 500,
                maxColumnWidth: IPadMarkdownReadingColumnLayout.resolvedMaxWidth(theme: active, readingScale: .comfortable),
                minimumPadding: 24,
                baseInset: wideBaseInset
            ),
            UIEdgeInsets(top: 20, left: 24, bottom: 100, right: 24)
        )
        XCTAssertEqual(
            IPadMarkdownReadingColumnLayout.textContainerInset(
                viewportWidth: 393,
                maxColumnWidth: IPadMarkdownReadingColumnLayout.resolvedMaxWidth(theme: active, readingScale: .comfortable),
                minimumPadding: 16,
                baseInset: wideBaseInset
            ),
            UIEdgeInsets(top: 20, left: 16, bottom: 100, right: 16)
        )

        // LiveMarkdownUITextView dynamically updates centered textContainerInset when theme pageWidth changes.
        let textView = LiveMarkdownUITextView.makeConfigured()
        textView.minimumHorizontalPadding = 24
        textView.baseContentInset = wideBaseInset
        textView.frame = CGRect(x: 0, y: 0, width: 1200, height: 600)
        textView.text = "Column width test\n"
        textView.centeredColumnMaxWidth = IPadMarkdownReadingColumnLayout.resolvedMaxWidth(theme: presetTheme, readingScale: .comfortable)
        textView.layoutIfNeeded()
        XCTAssertEqual(textView.textContainerInset.left, 230, accuracy: 0.5)
        XCTAssertEqual(textView.textContainer.size.width, 740, accuracy: 0.5)

        textView.centeredColumnMaxWidth = IPadMarkdownReadingColumnLayout.resolvedMaxWidth(theme: active, readingScale: .comfortable)
        textView.layoutIfNeeded()
        XCTAssertEqual(textView.textContainerInset.left, 140, accuracy: 0.5)
        XCTAssertEqual(textView.textContainer.size.width, 920, accuracy: 0.5)
        XCTAssertEqual(textView.text, "Column width test\n")
    }

    func testParagraphSpacingAndHeadingSpacingPropagateThroughReaderEditorAndExport() throws {
        // Built-in presets align with macOS typography rhythm and preserve comfortable defaults.
        let leafspanPreset = IPadActiveTheme.from(preset: .leafspan)
        XCTAssertEqual(leafspanPreset.paragraphSpacing, 1.30, accuracy: 0.001)
        XCTAssertEqual(leafspanPreset.headingSpacing, 1.72, accuracy: 0.001)
        XCTAssertEqual(
            IPadEditorialMarkdownReader.stackBlockSpacing(theme: leafspanPreset, bodyPointSize: 17),
            18,
            accuracy: 0.001
        )
        XCTAssertEqual(
            IPadEditorialMarkdownReader.headingTopPadding(for: 1, theme: leafspanPreset, bodyPointSize: 17),
            8,
            accuracy: 0.001
        )
        XCTAssertEqual(
            IPadEditorialMarkdownReader.headingTopPadding(for: 2, theme: leafspanPreset, bodyPointSize: 17),
            14,
            accuracy: 0.001
        )

        let midnightPreset = IPadActiveTheme.from(preset: .midnight)
        XCTAssertEqual(midnightPreset.paragraphSpacing, 1.02, accuracy: 0.001)
        XCTAssertEqual(midnightPreset.headingSpacing, 1.30, accuracy: 0.001)
        XCTAssertLessThan(
            IPadEditorialMarkdownReader.stackBlockSpacing(theme: midnightPreset, bodyPointSize: 17),
            IPadEditorialMarkdownReader.stackBlockSpacing(theme: leafspanPreset, bodyPointSize: 17)
        )

        // Community themes propagate paragraphSpacing & headingSpacing and invalidate cacheKey on change.
        let base = LeafspanCommunityTheme.starterTemplate()
        let airy = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "vertical-rhythm-test",
            name: "Vertical Rhythm",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(
                paragraphSpacing: 2.3,
                headingSpacing: 2.8
            ),
            blocks: LeafspanCommunityTheme.Blocks()
        )
        let tighterSameID = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "vertical-rhythm-test",
            name: "Vertical Rhythm",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(
                paragraphSpacing: 0.7,
                headingSpacing: 0.8
            ),
            blocks: LeafspanCommunityTheme.Blocks()
        )

        let activeAiry = IPadActiveTheme.from(community: airy)
        let activeTighter = IPadActiveTheme.from(community: tighterSameID)
        XCTAssertEqual(activeAiry.paragraphSpacing, 2.3, accuracy: 0.001)
        XCTAssertEqual(activeAiry.headingSpacing, 2.8, accuracy: 0.001)
        XCTAssertNotEqual(activeAiry.cacheKey, activeTighter.cacheKey)

        XCTAssertEqual(
            IPadEditorialMarkdownReader.stackBlockSpacing(theme: activeAiry, bodyPointSize: 20),
            37,
            accuracy: 0.001
        )
        XCTAssertEqual(
            IPadEditorialMarkdownReader.headingTopPadding(for: 1, theme: activeAiry, bodyPointSize: 20),
            16,
            accuracy: 0.001
        )
        XCTAssertEqual(
            IPadEditorialMarkdownReader.headingTopPadding(for: 2, theme: activeAiry, bodyPointSize: 20),
            27,
            accuracy: 0.001
        )

        // Export preserves paragraphSpacing & headingSpacing for both community themes and presets.
        let exportedCommunity = activeAiry.sharedExportTheme()
        XCTAssertNil(exportedCommunity.validationError())
        XCTAssertEqual(exportedCommunity.typography.paragraphSpacing, 2.3, accuracy: 0.001)
        XCTAssertEqual(exportedCommunity.typography.headingSpacing, 2.8, accuracy: 0.001)
        let roundTripped = IPadActiveTheme.from(community: exportedCommunity)
        XCTAssertEqual(roundTripped.paragraphSpacing, 2.3, accuracy: 0.001)
        XCTAssertEqual(roundTripped.headingSpacing, 2.8, accuracy: 0.001)

        let exportedNewsprint = IPadActiveTheme.from(preset: .newsprint).sharedExportTheme()
        XCTAssertNil(exportedNewsprint.validationError())
        XCTAssertEqual(exportedNewsprint.typography.paragraphSpacing, 1.42, accuracy: 0.001)
        XCTAssertEqual(exportedNewsprint.typography.headingSpacing, 1.82, accuracy: 0.001)

        // Live Editor applies paragraphSpacing & headingSpacing to H1, H2, body paragraphs, and blockquotes.
        let liveAiry = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: activeAiry,
            fontSize: 20,
            lineSpacing: 6,
            useSerifFont: false
        )
        XCTAssertEqual(liveAiry.paragraphSpacing, 16, accuracy: 0.001)
        XCTAssertEqual(liveAiry.headingSpacingBeforeH1, 35, accuracy: 0.001)
        XCTAssertEqual(liveAiry.headingSpacingBeforeH2, 28, accuracy: 0.001)
        XCTAssertEqual(liveAiry.headingSpacingAfter, 13, accuracy: 0.001)

        let sample = "# Heading One\n\n## Heading Two\n\nBody paragraph text.\n\n> Quoted line\n"
        let ns = sample as NSString
        let storage = NSTextStorage(string: sample)
        IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: storage.length, length: 0),
            theme: liveAiry,
            isFocused: false
        )

        let h1Paragraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: ns.range(of: "Heading One").location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(h1Paragraph.paragraphSpacingBefore, 35, accuracy: 0.01)
        XCTAssertEqual(h1Paragraph.paragraphSpacing, 13, accuracy: 0.01)

        let h2Paragraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: ns.range(of: "Heading Two").location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(h2Paragraph.paragraphSpacingBefore, 28, accuracy: 0.01)
        XCTAssertEqual(h2Paragraph.paragraphSpacing, 13, accuracy: 0.01)

        let bodyParagraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: ns.range(of: "Body paragraph").location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(bodyParagraph.paragraphSpacing, 16, accuracy: 0.01)

        let quoteParagraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: ns.range(of: "Quoted line").location, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(quoteParagraph.paragraphSpacing, 16, accuracy: 0.01)
    }

    func testFontStyleOverrideClearsCustomBodyAndHeadingFontsInExportAndLiveTyping() throws {
        let base = LeafspanCommunityTheme.starterTemplate()
        let customFontTheme = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "custom-font-override-test",
            name: "Custom Font Override",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(
                fontDesign: "default",
                headingFontName: "Georgia",
                bodyFontName: "Helvetica Neue",
                codeFontName: "Menlo",
                bodyLetterSpacing: 0.05
            ),
            blocks: LeafspanCommunityTheme.Blocks()
        )
        let active = IPadActiveTheme.from(community: customFontTheme)
        XCTAssertEqual(active.headingFontName, "Georgia")
        XCTAssertEqual(active.bodyFontName, "Helvetica Neue")
        XCTAssertEqual(active.codeFontName, "Menlo")

        // Theme Default (.sans) keeps custom font names in export.
        let defaultExport = active.sharedExportTheme(fontStyle: .sans, readingScale: .comfortable)
        XCTAssertEqual(defaultExport.typography.fontDesign, "default")
        XCTAssertEqual(defaultExport.typography.headingFontName, "Georgia")
        XCTAssertEqual(defaultExport.typography.bodyFontName, "Helvetica Neue")
        XCTAssertEqual(defaultExport.typography.codeFontName, "Menlo")

        // Explicit Serif / Monospace fontStyle overrides clear custom body/heading font names
        // while keeping codeFontName intact so exported HTML matches on-screen rendering.
        let serifExport = active.sharedExportTheme(fontStyle: .serif, readingScale: .comfortable)
        XCTAssertEqual(serifExport.typography.fontDesign, "serif")
        XCTAssertNil(serifExport.typography.headingFontName)
        XCTAssertNil(serifExport.typography.bodyFontName)
        XCTAssertEqual(serifExport.typography.codeFontName, "Menlo")

        let roundedExport = active.sharedExportTheme(fontStyle: .rounded, readingScale: .comfortable)
        XCTAssertEqual(roundedExport.typography.fontDesign, "rounded")
        XCTAssertNil(roundedExport.typography.headingFontName)
        XCTAssertNil(roundedExport.typography.bodyFontName)
        XCTAssertEqual(roundedExport.typography.codeFontName, "Menlo")

        // Live Editor base typing attributes preserve custom bodyFontName + bodyLetterSpacing on blank lines
        // when no fontStyle override is active, and respect explicit Serif override.
        let defaultTyping = IPadLiveMarkdownUITextViewRepresentable.baseTypingAttributes(
            theme: active,
            fontSize: 18,
            lineSpacing: 5,
            useSerifFont: false,
            bodyDesignOverride: nil
        )
        let defaultTypingFont = try XCTUnwrap(defaultTyping[.font] as? UIFont)
        XCTAssertTrue(
            defaultTypingFont.familyName.localizedCaseInsensitiveContains("Helvetica Neue")
                || defaultTypingFont.fontName.localizedCaseInsensitiveContains("HelveticaNeue"),
            "Expected custom bodyFontName in typing attributes, got \(defaultTypingFont.fontName)"
        )
        let defaultKern = try XCTUnwrap(defaultTyping[.kern] as? CGFloat)
        XCTAssertEqual(defaultKern, 0.9, accuracy: 0.01)

        let serifTyping = IPadLiveMarkdownUITextViewRepresentable.baseTypingAttributes(
            theme: active,
            fontSize: 18,
            lineSpacing: 5,
            useSerifFont: true,
            bodyDesignOverride: .serif
        )
        let serifTypingFont = try XCTUnwrap(serifTyping[.font] as? UIFont)
        XCTAssertFalse(
            serifTypingFont.familyName.localizedCaseInsensitiveContains("Helvetica Neue"),
            "Explicit Serif override should suppress custom sans bodyFontName"
        )
        let serifKern = try XCTUnwrap(serifTyping[.kern] as? CGFloat)
        XCTAssertEqual(serifKern, 0.9, accuracy: 0.01)
    }

    @MainActor
    func testTyporaCSSImportErrorsLocalizeAndReport128KBLimit() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-ipad-typora-err-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = LeafspanCommunityThemeStore(directoryURL: root.appendingPathComponent("Themes", isDirectory: true))
        let appearance = IPadAppearanceStore(communityStore: store)

        let hugeCSS = root.appendingPathComponent("oversized.css")
        try Data(repeating: 0x20, count: TyporaThemeConverter.maxCSSBytes + 1).write(to: hugeCSS)
        do {
            _ = try appearance.importTyporaCSS(from: hugeCSS)
            XCTFail("Expected oversized Typora CSS import to fail")
        } catch {
            let en = appearance.localizedThemeError(error, locale: Locale(identifier: "en_US"))
            let zh = appearance.localizedThemeError(error, locale: Locale(identifier: "zh_Hans"))
            let ja = appearance.localizedThemeError(error, locale: Locale(identifier: "ja_JP"))
            XCTAssertTrue(en.contains("128 KB"))
            XCTAssertFalse(en.contains("64 KB"))
            XCTAssertTrue(zh.contains("128 KB"))
            XCTAssertTrue(ja.contains("128 KB"))
            XCTAssertNotEqual(en, zh)
            XCTAssertNotEqual(en, ja)
        }

        let blankCSS = root.appendingPathComponent("blank.css")
        try Data("  \n\t ".utf8).write(to: blankCSS)
        do {
            _ = try appearance.importTyporaCSS(from: blankCSS)
            XCTFail("Expected blank Typora CSS import to fail")
        } catch {
            let en = appearance.localizedThemeError(error, locale: Locale(identifier: "en_US"))
            let zh = appearance.localizedThemeError(error, locale: Locale(identifier: "zh_Hans"))
            let ja = appearance.localizedThemeError(error, locale: Locale(identifier: "ja_JP"))
            XCTAssertNotEqual(en, zh)
            XCTAssertNotEqual(en, ja)
        }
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
