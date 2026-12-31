import Foundation
import MarkdownUI
@testable import PKSNotes
import SwiftUI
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

    @MainActor
    func testMacLiveEditorAndRichBlockCachesRestyleOnCommunityThemeReimportWithSameID() throws {
        let base = NotesTheme.lapis.exportStarterPackage()
        let first = CommunityReadingTheme(
            formatVersion: 3,
            id: "reimport-live-editor",
            name: "Reimport Live",
            colors: CommunityReadingTheme.Palette(
                canvas: .init(light: "#FAFBFD", dark: "#151A22"),
                ink: .init(light: "#202833", dark: "#DFE6F0"),
                codeBackground: .init(light: "#EEF2F7", dark: "#1E2633"),
                link: .init(light: "#2F5F98", dark: "#7FB2F0")
            ),
            chrome: base.chrome,
            syntax: base.syntax,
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
            blocks: CommunityReadingTheme.Blocks(
                quoteRuleWidth: 2.5,
                quoteOpacity: 0.85,
                quoteItalic: false,
                inlineCodeScale: 0.9,
                codeBlockScale: 0.88,
                headingColor: .init(light: "#1E4B85", dark: "#8BB8F8")
            )
        )

        var updatedTypo = first.typography
        updatedTypo.bodyFontName = "Georgia"
        var updatedBlocks = first.blocks
        updatedBlocks.headingColor = .init(light: "#8C2F1B", dark: "#F29D85")
        let second = CommunityReadingTheme(
            formatVersion: 3,
            id: "reimport-live-editor",
            name: "Reimport Live",
            colors: CommunityReadingTheme.Palette(
                canvas: .init(light: "#FAF7F2", dark: "#1F1A16"),
                ink: .init(light: "#36261E", dark: "#EFE2D6"),
                codeBackground: .init(light: "#EFE6DC", dark: "#2A231E"),
                link: .init(light: "#9E4F28", dark: "#E8B18C")
            ),
            chrome: CommunityReadingTheme.ChromePalette(
                toolbarSurface: .init(light: "#EFE9E2", dark: "#27221E"),
                glassTint: .init(light: "#E8C6AE", dark: "#4D3526"),
                accent: .init(light: "#9E4F28", dark: "#E8B18C")
            ),
            syntax: first.syntax,
            typography: updatedTypo,
            blocks: updatedBlocks
        )

        XCTAssertNotEqual(NotesTheme.community(first).cacheKey, NotesTheme.community(second).cacheKey)
        XCTAssertNotEqual(
            NotesThemeInlineStyling.cacheKey(for: .community(first)),
            NotesThemeInlineStyling.cacheKey(for: .community(second))
        )

        let palette1 = LeafspanRichWebBlockView.resolvedPaletteHex(theme: .community(first), dark: false)
        let palette2 = LeafspanRichWebBlockView.resolvedPaletteHex(theme: .community(second), dark: false)
        XCTAssertNotEqual(palette1, palette2)
        XCTAssertEqual(palette1.ink, "#202833")
        XCTAssertEqual(palette2.ink, "#36261E")

        var draft = "# Heading\n\nBody paragraph"
        let binding = Binding(get: { draft }, set: { draft = $0 })
        let focusBinding = Binding<NSRange?>(get: { nil }, set: { _ in })

        let fullRepresentable1 = LiveMarkdownNSTextViewRepresentable(
            text: binding,
            requestedFocusRange: focusBinding,
            theme: .community(first),
            fontSize: 16,
            lineSpacing: 5,
            language: .english,
            onOpenLink: nil,
            onConfigureTextView: nil
        )
        let fullCoordinator = fullRepresentable1.makeCoordinator()
        let fullTextView = LiveMarkdownNSTextView()
        fullTextView.string = draft
        fullCoordinator.applyInitialStyling(fullTextView)
        let firstHeadingColor = (fullTextView.textStorage?.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor)?
            .usingColorSpace(.sRGB)

        fullCoordinator.parent = LiveMarkdownNSTextViewRepresentable(
            text: binding,
            requestedFocusRange: focusBinding,
            theme: .community(second),
            fontSize: 16,
            lineSpacing: 5,
            language: .english,
            onOpenLink: nil,
            onConfigureTextView: nil
        )
        fullCoordinator.restyleIfThemeChanged(fullTextView)
        let secondHeadingColor = (fullTextView.textStorage?.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor)?
            .usingColorSpace(.sRGB)
        XCTAssertNotNil(firstHeadingColor)
        XCTAssertNotNil(secondHeadingColor)
        XCTAssertNotEqual(firstHeadingColor, secondHeadingColor)

        let inlineRepresentable1 = LiveMarkdownInlineNSTextViewRepresentable(
            text: binding,
            theme: .community(first),
            fontSize: 16,
            lineSpacing: 5,
            language: .english,
            externalReferenceDefinitions: [:],
            onOpenLink: nil
        )
        let inlineCoordinator = inlineRepresentable1.makeCoordinator()
        let inlineTextView = LiveMarkdownNSTextView()
        inlineTextView.string = draft
        inlineCoordinator.applyInitialStyling(inlineTextView)
        let sig1 = inlineCoordinator.themeSignature()

        inlineCoordinator.parent = LiveMarkdownInlineNSTextViewRepresentable(
            text: binding,
            theme: .community(second),
            fontSize: 16,
            lineSpacing: 5,
            language: .english,
            externalReferenceDefinitions: [:],
            onOpenLink: nil
        )
        inlineCoordinator.restyleIfThemeChanged(inlineTextView)
        let sig2 = inlineCoordinator.themeSignature()
        XCTAssertNotEqual(sig1, sig2)
        let inlineHeadingColor = (inlineTextView.textStorage?.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor)?
            .usingColorSpace(.sRGB)
        XCTAssertEqual(inlineHeadingColor, secondHeadingColor)
    }

    func testCommunityThemeStoreTyporaReimportBumpsRevisionDefaultsWithoutChangingSelectionKey() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pks-theme-rev-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let suiteName = "leafspan.test.theme.rev.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CommunityThemeStore(directory: root, revisionDefaults: defaults)
        let cssURL = root.appendingPathComponent("lapis.css")
        try """
        :root { --bg-color: #FAFBFD; --text-color: #263242; --primary-color: #2F5F98; }
        """.write(to: cssURL, atomically: true, encoding: .utf8)

        _ = try store.importTyporaCSS(cssURL)
        let rev1 = defaults.integer(forKey: CommunityThemeStore.revisionDefaultsKey)
        XCTAssertEqual(rev1, 1)

        try """
        :root { --bg-color: #FAF7F2; --text-color: #36261E; --primary-color: #9E4F28; }
        """.write(to: cssURL, atomically: true, encoding: .utf8)
        let result2 = try store.importTyporaCSS(cssURL)
        let rev2 = defaults.integer(forKey: CommunityThemeStore.revisionDefaultsKey)
        XCTAssertEqual(rev2, 2)
        XCTAssertEqual(result2.theme.colors.ink.light, "#36261E")
    }

    @MainActor
    func testLiveEditorConsumesV3QuoteInsetAndListSpacing() throws {
        let community = CommunityReadingTheme(
            formatVersion: 3,
            id: "live-quote-list-spacing",
            name: "Live Quote & List Spacing",
            colors: CommunityReadingTheme.Palette(
                canvas: .init(light: "#FAFBFD", dark: "#171B22"),
                ink: .init(light: "#202833", dark: "#E6EDF5"),
                codeBackground: .init(light: "#EEF2F7", dark: "#222936"),
                link: .init(light: "#2D5F9A", dark: "#7DB1EE")
            ),
            chrome: nil,
            syntax: nil,
            typography: CommunityReadingTheme.Typography(
                fontDesign: "default",
                bodySize: 16,
                heading1: 1.9,
                heading2: 1.45,
                heading3: 1.2,
                headingWeight: "semibold",
                lineSpacing: 0.35,
                paragraphSpacing: 1.0,
                headingSpacing: 1.4,
                pageWidth: 740,
                quoteInset: 24,
                codePadding: 14,
                codeCorner: 8,
                listSpacing: 0.75
            ),
            blocks: CommunityReadingTheme.Blocks(
                quoteRuleWidth: 3.0,
                quoteOpacity: 0.85,
                quoteItalic: false,
                inlineCodeScale: 0.9,
                codeBlockScale: 0.88
            )
        )

        let liveTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(
            .community(community),
            fontSize: 20,
            lineSpacing: 6
        )
        XCTAssertEqual(liveTheme.blockquoteInset, 24, accuracy: 0.001)
        XCTAssertEqual(liveTheme.listSpacing, 0.75, accuracy: 0.001)

        let sample = "> > Nested quote\n\n- Bullet item\n- [x] Task item\n"
        let ns = sample as NSString
        let storage = NSTextStorage(string: sample)
        _ = MacLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: storage.length, length: 0),
            theme: liveTheme,
            isFocused: false
        )

        let quoteLoc = ns.range(of: "Nested quote").location
        let quoteParagraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: quoteLoc, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(quoteParagraph.firstLineHeadIndent, 48, accuracy: 0.01)
        XCTAssertEqual(quoteParagraph.headIndent, 48, accuracy: 0.01)
        let quoteBar = try XCTUnwrap(storage.attribute(.leafspanBlockquoteBar, at: quoteLoc, effectiveRange: nil) as? LiveMarkdownBlockquoteBar)
        XCTAssertEqual(quoteBar.inset, 24, accuracy: 0.001)

        let bulletLoc = ns.range(of: "Bullet item").location
        let bulletParagraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: bulletLoc, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(bulletParagraph.paragraphSpacing, 15, accuracy: 0.01)

        let taskLoc = ns.range(of: "Task item").location
        let taskParagraph = try XCTUnwrap(storage.attribute(.paragraphStyle, at: taskLoc, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(taskParagraph.paragraphSpacing, 15, accuracy: 0.01)
    }

    @MainActor
    func testMacLiveEditorHonorsV3ParagraphSpacingInBaseAndBlockquoteParagraphs() throws {
        let base = NotesTheme.lapis.exportStarterPackage()
        let compact = CommunityReadingTheme(
            formatVersion: 3,
            id: "mac-paragraph-spacing-compact",
            name: "Compact Spacing",
            colors: base.colors,
            chrome: base.chrome,
            syntax: base.syntax,
            typography: CommunityReadingTheme.Typography(
                fontDesign: "default",
                bodySize: 20,
                heading1: 1.9,
                heading2: 1.45,
                heading3: 1.2,
                headingWeight: "semibold",
                lineSpacing: 0.35,
                paragraphSpacing: 0.8,
                headingSpacing: 1.2,
                pageWidth: 740,
                quoteInset: 14,
                codePadding: 14,
                codeCorner: 8,
                listSpacing: 0.25
            ),
            blocks: base.blocks
        )
        let airy = CommunityReadingTheme(
            formatVersion: 3,
            id: "mac-paragraph-spacing-airy",
            name: "Airy Spacing",
            colors: base.colors,
            chrome: base.chrome,
            syntax: base.syntax,
            typography: CommunityReadingTheme.Typography(
                fontDesign: "default",
                bodySize: 20,
                heading1: 1.9,
                heading2: 1.45,
                heading3: 1.2,
                headingWeight: "semibold",
                lineSpacing: 0.35,
                paragraphSpacing: 2.2,
                headingSpacing: 2.4,
                pageWidth: 740,
                quoteInset: 14,
                codePadding: 14,
                codeCorner: 8,
                listSpacing: 0.25
            ),
            blocks: base.blocks
        )

        let compactTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(.community(compact), fontSize: 20, lineSpacing: 6)
        let airyTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(.community(airy), fontSize: 20, lineSpacing: 6)
        XCTAssertEqual(compactTheme.paragraphSpacing, 6, accuracy: 0.01)
        XCTAssertEqual(airyTheme.paragraphSpacing, 15, accuracy: 0.01)
        XCTAssertGreaterThan(airyTheme.paragraphSpacing, compactTheme.paragraphSpacing)

        let sample = "Body paragraph line.\n\n> Quoted paragraph line.\n"
        let ns = sample as NSString

        let compactStorage = NSTextStorage(string: sample)
        _ = MacLiveMarkdownStyler.applyLiveStyling(
            to: compactStorage,
            selection: NSRange(location: compactStorage.length, length: 0),
            theme: compactTheme,
            isFocused: false
        )
        let airyStorage = NSTextStorage(string: sample)
        _ = MacLiveMarkdownStyler.applyLiveStyling(
            to: airyStorage,
            selection: NSRange(location: airyStorage.length, length: 0),
            theme: airyTheme,
            isFocused: false
        )

        let bodyLoc = ns.range(of: "Body paragraph").location
        let quoteLoc = ns.range(of: "Quoted paragraph").location
        let compactBodyP = try XCTUnwrap(compactStorage.attribute(.paragraphStyle, at: bodyLoc, effectiveRange: nil) as? NSParagraphStyle)
        let airyBodyP = try XCTUnwrap(airyStorage.attribute(.paragraphStyle, at: bodyLoc, effectiveRange: nil) as? NSParagraphStyle)
        let compactQuoteP = try XCTUnwrap(compactStorage.attribute(.paragraphStyle, at: quoteLoc, effectiveRange: nil) as? NSParagraphStyle)
        let airyQuoteP = try XCTUnwrap(airyStorage.attribute(.paragraphStyle, at: quoteLoc, effectiveRange: nil) as? NSParagraphStyle)

        XCTAssertEqual(compactBodyP.paragraphSpacing, 6, accuracy: 0.01)
        XCTAssertEqual(airyBodyP.paragraphSpacing, 15, accuracy: 0.01)
        XCTAssertEqual(compactQuoteP.paragraphSpacing, 6, accuracy: 0.01)
        XCTAssertEqual(airyQuoteP.paragraphSpacing, 15, accuracy: 0.01)
    }

    @MainActor
    func testMacLiveTypingAttributesPreserveBodyFontKernAndIsolateLineStarts() throws {
        let base = NotesTheme.lapis.exportStarterPackage()
        let customTheme = CommunityReadingTheme(
            formatVersion: 3,
            id: "mac-live-typing-kern-isolation",
            name: "Mac Typing Kern & Isolation",
            colors: base.colors,
            chrome: base.chrome,
            syntax: base.syntax,
            typography: CommunityReadingTheme.Typography(
                fontDesign: "default",
                bodySize: 18,
                heading1: 1.9,
                heading2: 1.45,
                heading3: 1.2,
                headingWeight: "semibold",
                lineSpacing: 0.35,
                paragraphSpacing: 1.2,
                headingSpacing: 1.4,
                pageWidth: 740,
                quoteInset: 14,
                codePadding: 14,
                codeCorner: 8,
                listSpacing: 0.25,
                headingFontName: "Georgia",
                bodyFontName: "Helvetica",
                codeFontName: "Menlo",
                headingLetterSpacing: 0.04,
                bodyLetterSpacing: 0.05
            ),
            blocks: base.blocks
        )
        let theme: NotesTheme = .community(customTheme)

        // 1. Empty document preserves custom bodyFontName, bodyLetterSpacing kern, and ink.
        let textView = LiveMarkdownNSTextView()
        let storage = try XCTUnwrap(textView.textStorage)
        LiveMarkdownCoordinatorSupport.applyTypingAttributes(
            to: textView,
            storage: storage,
            savedSelection: NSRange(location: 0, length: 0),
            theme: theme,
            fontSize: 18,
            lineSpacing: 5
        )
        let emptyFont = try XCTUnwrap(textView.typingAttributes[.font] as? NSFont)
        XCTAssertTrue(
            emptyFont.familyName?.localizedCaseInsensitiveContains("Helvetica") == true
                || emptyFont.fontName.localizedCaseInsensitiveContains("Helvetica"),
            "Expected Helvetica bodyFontName in empty typingAttributes, got \(emptyFont.fontName)"
        )
        let emptyKern = try XCTUnwrap(textView.typingAttributes[.kern] as? CGFloat)
        XCTAssertEqual(emptyKern, 0.9, accuracy: 0.01)

        // 2. Populated document: line-start caret (index 0 and after newline) must not leak syntaxRevealColor or heading kern/font.
        let doc = "# Title\n\nBody"
        textView.string = doc
        let liveTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(theme, fontSize: 18, lineSpacing: 5)
        _ = MacLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: 0, length: 0),
            theme: liveTheme,
            isFocused: true
        )

        LiveMarkdownCoordinatorSupport.applyTypingAttributes(
            to: textView,
            storage: storage,
            savedSelection: NSRange(location: 0, length: 0),
            theme: theme,
            fontSize: 18,
            lineSpacing: 5
        )
        let startColor = (textView.typingAttributes[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB)
        let expectedInk = NSColor(theme.ink).usingColorSpace(.sRGB)
        XCTAssertEqual(startColor, expectedInk)
        XCTAssertEqual((textView.typingAttributes[.kern] as? CGFloat) ?? 0, 0.9, accuracy: 0.01)

        let afterHeadingNewline = (doc as NSString).range(of: "\n\nBody").location + 1
        LiveMarkdownCoordinatorSupport.applyTypingAttributes(
            to: textView,
            storage: storage,
            savedSelection: NSRange(location: afterHeadingNewline, length: 0),
            theme: theme,
            fontSize: 18,
            lineSpacing: 5
        )
        let blankLineFont = try XCTUnwrap(textView.typingAttributes[.font] as? NSFont)
        XCTAssertEqual(blankLineFont.pointSize, 18, accuracy: 0.01)
        XCTAssertEqual((textView.typingAttributes[.kern] as? CGFloat) ?? 0, 0.9, accuracy: 0.01)

        // 3. Mid-heading caret preserves heading font + headingLetterSpacing kern.
        let midHeading = (doc as NSString).range(of: "Title").location + 2
        LiveMarkdownCoordinatorSupport.applyTypingAttributes(
            to: textView,
            storage: storage,
            savedSelection: NSRange(location: midHeading, length: 0),
            theme: theme,
            fontSize: 18,
            lineSpacing: 5
        )
        let headingFont = try XCTUnwrap(textView.typingAttributes[.font] as? NSFont)
        XCTAssertGreaterThan(headingFont.pointSize, 20)
        let expectedHeadingKern = 0.04 * headingFont.pointSize
        let actualHeadingKern = try XCTUnwrap(textView.typingAttributes[.kern] as? CGFloat)
        XCTAssertEqual(actualHeadingKern, expectedHeadingKern, accuracy: 0.02)
    }
}
