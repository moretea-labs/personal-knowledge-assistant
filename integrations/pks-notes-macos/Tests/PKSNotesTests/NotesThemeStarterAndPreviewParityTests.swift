import Foundation
import MarkdownUI
@testable import PKSNotes
import XCTest

final class NotesThemeStarterAndPreviewParityTests: XCTestCase {
    func testStarterPackagesPreserveV3TokensAndRoundTripCleanly() throws {
        for preset in NotesTheme.allCases {
            let starter = preset.exportStarterPackage()
            XCTAssertNil(
                starter.validationError(),
                "Starter package for \(preset.rawValue) failed validation: \(starter.validationError() ?? "")"
            )
            let data = try JSONEncoder().encode(starter)
            let decoded = try CommunityThemeStore.decode(data)
            XCTAssertEqual(decoded.typography.heading4 ?? 0, preset.heading4Scale, accuracy: 0.0001)
            XCTAssertEqual(decoded.typography.heading5 ?? 0, preset.heading5Scale, accuracy: 0.0001)
            XCTAssertEqual(decoded.typography.heading6 ?? 0, preset.heading6Scale, accuracy: 0.0001)
            XCTAssertNotNil(decoded.blocks.headingColor)
            XCTAssertNotNil(decoded.blocks.blockquoteBackground)
            XCTAssertNotNil(decoded.blocks.blockquoteBorderColor)
            XCTAssertNotNil(decoded.blocks.tableHeaderBackground)
            XCTAssertNotNil(decoded.blocks.tableStripeBackground)
            XCTAssertNotNil(decoded.blocks.tableBorderColor)
            XCTAssertNotNil(decoded.blocks.horizontalRuleColor)
            XCTAssertNotNil(decoded.blocks.listMarkerColor)
            XCTAssertEqual(decoded.blocks.linkUnderlinePolicy, preset.linkUnderlinePolicy.rawValue)
        }

        let lapisStarter = NotesTheme.lapis.exportStarterPackage()
        XCTAssertEqual(lapisStarter.blocks.heading2RuleStyle, "accentBar")
        XCTAssertEqual(lapisStarter.blocks.headingColor?.light, "#214A7B")
        XCTAssertEqual(lapisStarter.blocks.inlineCodeColor?.light, "#245085")
        XCTAssertEqual(lapisStarter.typography.headingLetterSpacing ?? 0, -0.005, accuracy: 0.0001)

        let newsprintStarter = NotesTheme.newsprint.exportStarterPackage()
        XCTAssertEqual(newsprintStarter.typography.fontDesign, "serif")
        XCTAssertEqual(newsprintStarter.blocks.heading1RuleStyle, "underlined")
        XCTAssertEqual(newsprintStarter.blocks.heading2RuleStyle, "underlined")
        XCTAssertTrue(newsprintStarter.blocks.quoteItalic)
        XCTAssertEqual(newsprintStarter.typography.headingLetterSpacing ?? 0, -0.01, accuracy: 0.0001)

        let leafspanStarter = NotesTheme.leafspan.exportStarterPackage()
        XCTAssertEqual(leafspanStarter.blocks.heading2RuleStyle, "underlined")
        XCTAssertEqual(leafspanStarter.blocks.headingColor?.light, "#2E2219")
        XCTAssertEqual(leafspanStarter.blocks.inlineCodeColor?.light, "#9E4F28")
    }

    func testReadPreviewMarkdownBodyFontFamilyHonorsCustomBodyFontAndPresetDesigns() throws {
        XCTAssertEqual(NotesThemeInlineStyling.markdownBodyFontFamily(.newsprint), .system(.serif))
        XCTAssertEqual(NotesThemeInlineStyling.markdownBodyFontFamily(.warm), .system(.serif))
        XCTAssertEqual(NotesThemeInlineStyling.markdownBodyFontFamily(.paper), .system(.rounded))
        XCTAssertEqual(NotesThemeInlineStyling.markdownBodyFontFamily(.midnight), .system(.monospaced))
        XCTAssertEqual(NotesThemeInlineStyling.markdownBodyFontFamily(.lapis), .system(.default))

        let base = NotesTheme.newsprint.exportStarterPackage()
        var customTypo = base.typography
        customTypo.bodyFontName = "Helvetica"
        let withHelvetica = CommunityReadingTheme(
            formatVersion: base.formatVersion,
            id: base.id,
            name: base.name,
            colors: base.colors,
            chrome: base.chrome,
            syntax: base.syntax,
            typography: customTypo,
            blocks: base.blocks
        )
        XCTAssertEqual(NotesThemeInlineStyling.markdownBodyFontFamily(.community(withHelvetica)), .custom("Helvetica"))

        customTypo.bodyFontName = "NonExistentLeafspanBodyFontXYZ"
        let withUnknown = CommunityReadingTheme(
            formatVersion: base.formatVersion,
            id: base.id,
            name: base.name,
            colors: base.colors,
            chrome: base.chrome,
            syntax: base.syntax,
            typography: customTypo,
            blocks: base.blocks
        )
        XCTAssertEqual(NotesThemeInlineStyling.markdownBodyFontFamily(.community(withUnknown)), .system(.serif))
    }

    @MainActor
    func testMarkdownReadingThemeCacheKeyDistinguishesReimportedCommunityThemeWithSameID() throws {
        var first = NotesTheme.lapis.exportStarterPackage()
        first = CommunityReadingTheme(
            formatVersion: 3,
            id: "reimport-parity",
            name: first.name,
            colors: first.colors,
            chrome: first.chrome,
            syntax: first.syntax,
            typography: CommunityReadingTheme.Typography(
                fontDesign: "default",
                bodySize: 16,
                heading1: 2.0,
                heading2: 1.5,
                heading3: 1.2,
                headingWeight: "semibold",
                lineSpacing: 0.35,
                paragraphSpacing: 1.0,
                headingSpacing: 1.4,
                pageWidth: 740,
                quoteInset: 14,
                codePadding: 14,
                codeCorner: 8,
                listSpacing: 0.25,
                bodyFontName: "Helvetica"
            ),
            blocks: first.blocks
        )

        var secondTypography = first.typography
        secondTypography.bodyFontName = "Georgia"
        let second = CommunityReadingTheme(
            formatVersion: 3,
            id: "reimport-parity",
            name: first.name,
            colors: first.colors,
            chrome: first.chrome,
            syntax: first.syntax,
            typography: secondTypography,
            blocks: first.blocks
        )

        let key1 = MarkdownReadingThemeCache.Key(
            theme: .community(first),
            fontAdjustment: 0,
            lineAdjustment: 0,
            centerDocumentTitle: false,
            headingSectionID: nil,
            trackedHeadingLevels: [1, 2]
        )
        let key2 = MarkdownReadingThemeCache.Key(
            theme: .community(second),
            fontAdjustment: 0,
            lineAdjustment: 0,
            centerDocumentTitle: false,
            headingSectionID: nil,
            trackedHeadingLevels: [1, 2]
        )
        XCTAssertNotEqual(key1, key2)

        _ = MarkdownReadingThemeCache.theme(
            for: .community(first),
            fontAdjustment: 0,
            lineAdjustment: 0,
            centerDocumentTitle: false,
            headingSectionID: nil,
            trackedHeadingLevels: [1, 2]
        )
        _ = MarkdownReadingThemeCache.theme(
            for: .community(second),
            fontAdjustment: 0,
            lineAdjustment: 0,
            centerDocumentTitle: false,
            headingSectionID: nil,
            trackedHeadingLevels: [1, 2]
        )
    }
}
