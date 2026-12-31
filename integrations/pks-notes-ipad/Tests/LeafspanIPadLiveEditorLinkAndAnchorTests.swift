import LeafspanShared
import SwiftUI
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadLiveEditorLinkAndAnchorTests: XCTestCase {
    func testLiveThemeUsesDistinctSystemLinkColorFromAccentColor() {
        let sepiaTheme = IPadActiveTheme.from(preset: .leafspan)
        let liveTheme = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: sepiaTheme,
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false
        )

        XCTAssertEqual(liveTheme.accentColor, UIColor(sepiaTheme.accent))
        XCTAssertEqual(liveTheme.linkColor, UIColor(sepiaTheme.linkColor))
        XCTAssertNotEqual(liveTheme.linkColor, liveTheme.accentColor)
        XCTAssertNotEqual(liveTheme.linkColor, UIColor.link)

        let systemLiveTheme = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: IPadActiveTheme.from(preset: .system),
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false
        )
        XCTAssertEqual(systemLiveTheme.linkColor, UIColor.link)

        let externalAttrs = IPadLiveMarkdownStyler.linkAttributes(
            forURLString: "https://moretea-lab.tech",
            theme: liveTheme
        )
        let anchorAttrs = IPadLiveMarkdownStyler.linkAttributes(
            forURLString: "#5-wide-aligned-table--nested-checklists",
            theme: liveTheme
        )
        let internalAttrs = IPadLiveMarkdownStyler.linkAttributes(
            forURLString: "01-Welcome.md",
            theme: liveTheme
        )

        XCTAssertEqual(externalAttrs[.foregroundColor] as? UIColor, UIColor(sepiaTheme.linkColor))
        XCTAssertEqual(
            anchorAttrs[.foregroundColor] as? UIColor,
            liveTheme.accentColor.withAlphaComponent(0.9)
        )
        XCTAssertEqual(internalAttrs[.foregroundColor] as? UIColor, liveTheme.accentColor)
        XCTAssertNil(externalAttrs[.leafspanIPadInlineCodeBackground])
        XCTAssertNil(anchorAttrs[.leafspanIPadInlineCodeBackground])
        XCTAssertNotNil(internalAttrs[.leafspanIPadInlineCodeBackground])
    }

    func testResolvedHeadingJumpRangeFallsBackWhenCachedHeadingsEmpty() {
        let markdown = "# Title\n\n## 5. 对齐宽表格与嵌套清单\n\nBody\n"
        let parsed = LeafspanMarkdownParser.headings(in: markdown)
        let targetID = parsed[1].id

        let fromFallback = IPadLiveMarkdownEditor.resolvedHeadingJumpRange(
            for: targetID,
            in: [],
            fallbackText: markdown
        )
        XCTAssertEqual(fromFallback, NSRange(location: parsed[1].utf16Offset, length: 0))

        XCTAssertNil(
            IPadLiveMarkdownEditor.resolvedHeadingJumpRange(
                for: 999,
                in: parsed,
                fallbackText: markdown
            )
        )
    }

    func testSegmentedScrollAnchorTracksRelativeHeadingOffsetWithinTextSegment() {
        let segment = LeafspanLiveDocumentSegment.text(
            id: "seg-0",
            range: NSRange(location: 100, length: 200),
            content: String(repeating: "a", count: 200)
        )

        let topAnchor = IPadLiveMarkdownEditor.segmentedScrollAnchor(
            for: NSRange(location: 100, length: 0),
            in: segment,
            defaultAnchor: .top
        )
        XCTAssertEqual(topAnchor.y, 0.06, accuracy: 0.001)

        let midAnchor = IPadLiveMarkdownEditor.segmentedScrollAnchor(
            for: NSRange(location: 200, length: 0),
            in: segment,
            defaultAnchor: .top
        )
        XCTAssertEqual(midAnchor.y, 0.50, accuracy: 0.001)

        let bottomAnchor = IPadLiveMarkdownEditor.segmentedScrollAnchor(
            for: NSRange(location: 300, length: 0),
            in: segment,
            defaultAnchor: .top
        )
        XCTAssertEqual(bottomAnchor.y, 0.92, accuracy: 0.001)
    }

    func testReadingColumnLayoutCentersColumnAcrossViewportWidths() {
        let base = UIEdgeInsets(top: 20, left: 0, bottom: 100, right: 0)

        let ipadLandscape = IPadMarkdownReadingColumnLayout.textContainerInset(
            viewportWidth: 1366,
            maxColumnWidth: IPadMarkdownReadingColumnLayout.maxWidth,
            minimumPadding: 24,
            baseInset: base
        )
        XCTAssertEqual(ipadLandscape, UIEdgeInsets(top: 20, left: 303, bottom: 100, right: 303))

        let ipadPortrait = IPadMarkdownReadingColumnLayout.textContainerInset(
            viewportWidth: 834,
            maxColumnWidth: IPadMarkdownReadingColumnLayout.maxWidth,
            minimumPadding: 24,
            baseInset: base
        )
        XCTAssertEqual(ipadPortrait, UIEdgeInsets(top: 20, left: 37, bottom: 100, right: 37))

        let splitPane = IPadMarkdownReadingColumnLayout.textContainerInset(
            viewportWidth: 500,
            maxColumnWidth: IPadMarkdownReadingColumnLayout.maxWidth,
            minimumPadding: 24,
            baseInset: base
        )
        XCTAssertEqual(splitPane, UIEdgeInsets(top: 20, left: 24, bottom: 100, right: 24))

        let compactPhone = IPadMarkdownReadingColumnLayout.textContainerInset(
            viewportWidth: 393,
            maxColumnWidth: IPadMarkdownReadingColumnLayout.maxWidth,
            minimumPadding: 16,
            baseInset: base
        )
        XCTAssertEqual(compactPhone, UIEdgeInsets(top: 20, left: 16, bottom: 100, right: 16))

        let segmentedChild = IPadMarkdownReadingColumnLayout.textContainerInset(
            viewportWidth: 760,
            maxColumnWidth: nil,
            minimumPadding: 0,
            baseInset: UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        )
        XCTAssertEqual(segmentedChild, UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0))
    }

    func testLiveMarkdownUITextViewCentersColumnWithFullWidthBoundsAndCheckboxHitTarget() {
        var text = "- [ ] Centered task\n"
        var selectionBox: Any? = nil
        var selectionRange = NSRange(location: 0, length: 0)
        var requestedFocus: NSRange? = nil
        let rep = IPadLiveMarkdownUITextViewRepresentable(
            text: .init(get: { text }, set: { text = $0 }),
            selectionBox: .init(get: { selectionBox }, set: { selectionBox = $0 }),
            selectionRange: .init(get: { selectionRange }, set: { selectionRange = $0 }),
            requestedFocusRange: .init(get: { requestedFocus }, set: { requestedFocus = $0 }),
            theme: IPadActiveTheme.from(preset: .leafspan),
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            onOpenLink: nil,
            isScrollEnabled: true,
            centeredColumnMaxWidth: 760,
            minimumHorizontalPadding: 24,
            baseContentInset: UIEdgeInsets(top: 20, left: 0, bottom: 100, right: 0)
        )
        let coordinator = rep.makeCoordinator()
        let textView = LiveMarkdownUITextView.makeConfigured()
        textView.centeredColumnMaxWidth = 760
        textView.minimumHorizontalPadding = 24
        textView.baseContentInset = UIEdgeInsets(top: 20, left: 0, bottom: 100, right: 0)
        textView.frame = CGRect(x: 0, y: 0, width: 1200, height: 600)
        textView.text = text
        textView.layoutIfNeeded()
        coordinator.restyle(textView, focusedOverride: true)
        textView.layoutManager.ensureLayout(for: textView.textContainer)

        XCTAssertEqual(textView.bounds.width, 1200, accuracy: 0.5)
        XCTAssertEqual(textView.textContainerInset.left, 220, accuracy: 0.5)
        XCTAssertEqual(textView.textContainerInset.right, 220, accuracy: 0.5)
        XCTAssertEqual(textView.textContainer.size.width, 760, accuracy: 0.5)

        // Left margin outside the 760pt reading column must not trigger checkbox toggle.
        XCTAssertNil(textView.taskCheckboxHitCharacterIndex(at: CGPoint(x: 10, y: 28)))
        // Checkbox inside the centered 760pt column (offset by 220pt left inset) must hit.
        XCTAssertNotNil(textView.taskCheckboxHitCharacterIndex(at: CGPoint(x: 230, y: 28)))
    }

    @MainActor
    func testScribbleSessionDefersSyncWhileWritingAndCommitsOnFinishWithoutReverting() {
        var text = "# Title\n"
        var selectionBox: Any? = nil
        var selectionRange = NSRange(location: 0, length: 0)
        var requestedFocus: NSRange? = nil
        let rep = IPadLiveMarkdownUITextViewRepresentable(
            text: .init(get: { text }, set: { text = $0 }),
            selectionBox: .init(get: { selectionBox }, set: { selectionBox = $0 }),
            selectionRange: .init(get: { selectionRange }, set: { selectionRange = $0 }),
            requestedFocusRange: .init(get: { requestedFocus }, set: { requestedFocus = $0 }),
            theme: IPadActiveTheme.from(preset: .leafspan),
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            onOpenLink: nil,
            isScrollEnabled: true
        )
        let coordinator = rep.makeCoordinator()
        let textView = LiveMarkdownUITextView.makeConfigured()
        textView.delegate = coordinator
        let scribble = UIScribbleInteraction(delegate: coordinator)
        textView.addInteraction(scribble)
        textView.text = text
        coordinator.lastSyncedText = text
        coordinator.restyle(textView, focusedOverride: true)

        coordinator.scribbleInteractionWillBeginWriting(scribble)
        XCTAssertTrue(textView.isScribbleWriting)

        textView.text = "# Title\n**hello**"
        textView.selectedRange = NSRange(location: 17, length: 0)
        coordinator.textViewDidChange(textView)
        XCTAssertEqual(text, "# Title\n", "Binding must defer during active Scribble strokes")

        coordinator.scribbleInteractionDidFinishWriting(scribble)
        XCTAssertFalse(textView.isScribbleWriting)
        XCTAssertEqual(text, "# Title\n**hello**")
        XCTAssertEqual(coordinator.lastSyncedText, "# Title\n**hello**")
        XCTAssertEqual(textView.text, "# Title\n**hello**")

        // Verify a follow-up selection/update check does not revert the scribbled text.
        XCTAssertFalse(coordinator.lastSyncedText != text)
    }

    @MainActor
    func testEndEditingCommitsUnflushedTextAndClearsScribbleFlag() {
        var text = "# Title\n"
        var selectionBox: Any? = nil
        var selectionRange = NSRange(location: 0, length: 0)
        var requestedFocus: NSRange? = nil
        let rep = IPadLiveMarkdownUITextViewRepresentable(
            text: .init(get: { text }, set: { text = $0 }),
            selectionBox: .init(get: { selectionBox }, set: { selectionBox = $0 }),
            selectionRange: .init(get: { selectionRange }, set: { selectionRange = $0 }),
            requestedFocusRange: .init(get: { requestedFocus }, set: { requestedFocus = $0 }),
            theme: IPadActiveTheme.from(preset: .leafspan),
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            onOpenLink: nil,
            isScrollEnabled: true
        )
        let coordinator = rep.makeCoordinator()
        let textView = LiveMarkdownUITextView.makeConfigured()
        textView.delegate = coordinator
        textView.text = "# Title\nEnding"
        textView.isScribbleWriting = true

        coordinator.textViewDidEndEditing(textView)

        XCTAssertFalse(textView.isScribbleWriting)
        XCTAssertEqual(text, "# Title\nEnding")
        XCTAssertEqual(coordinator.lastSyncedText, "# Title\nEnding")
    }

    @MainActor
    func testMarkedTextCompositionDefersSyncUntilCommitted() {
        var text = "# Title\n"
        var selectionBox: Any? = nil
        var selectionRange = NSRange(location: 0, length: 0)
        var requestedFocus: NSRange? = nil
        let rep = IPadLiveMarkdownUITextViewRepresentable(
            text: .init(get: { text }, set: { text = $0 }),
            selectionBox: .init(get: { selectionBox }, set: { selectionBox = $0 }),
            selectionRange: .init(get: { selectionRange }, set: { selectionRange = $0 }),
            requestedFocusRange: .init(get: { requestedFocus }, set: { requestedFocus = $0 }),
            theme: IPadActiveTheme.from(preset: .leafspan),
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            onOpenLink: nil,
            isScrollEnabled: true
        )
        let coordinator = rep.makeCoordinator()
        let textView = LiveMarkdownUITextView.makeConfigured()
        textView.delegate = coordinator
        textView.text = text
        coordinator.lastSyncedText = text

        textView.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0))
        coordinator.textViewDidChange(textView)
        XCTAssertEqual(text, "# Title\n")

        textView.unmarkText()
        textView.text = "# Title\n你好"
        coordinator.textViewDidChange(textView)
        XCTAssertEqual(text, "# Title\n你好")
    }

    @MainActor
    func testLiveThemePropagatesPresetHeadingOrnamentsBlockquoteAndCalmLinks() throws {
        let lapis = IPadActiveTheme.from(preset: .lapis)
        let lapisLive = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: lapis,
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false
        )
        XCTAssertEqual(lapisLive.heading2RuleStyle, .accentBar)
        XCTAssertEqual(lapisLive.headingColor, UIColor(lapis.headingColor))
        XCTAssertEqual(lapisLive.blockquoteBackgroundColor, UIColor(lapis.blockquoteBackground))
        XCTAssertEqual(lapisLive.blockquoteBorderColor, UIColor(lapis.quoteBar))
        XCTAssertFalse(lapisLive.blockquoteItalic)
        XCTAssertTrue(lapisLive.calmInternalLinks)

        let sample = "# Title\n\n## Section\n\n> Quoted line 1\n> Quoted line 2\n\nSee [[Welcome]] and [Note](Other.md).\n"
        let storage = NSTextStorage(string: sample)
        IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: 0, length: 0),
            theme: lapisLive,
            isFocused: false
        )

        let ns = sample as NSString
        let h1Range = ns.range(of: "Title")
        let h1Font = try XCTUnwrap(storage.attribute(.font, at: h1Range.location, effectiveRange: nil) as? UIFont)
        XCTAssertEqual(h1Font.pointSize, (16 * lapisLive.heading1Scale).rounded())
        XCTAssertEqual(storage.attribute(.foregroundColor, at: h1Range.location, effectiveRange: nil) as? UIColor, lapisLive.headingColor)

        let h2Range = ns.range(of: "Section")
        let h2Deco = try XCTUnwrap(storage.attribute(.leafspanIPadHeadingDecoration, at: h2Range.location, effectiveRange: nil) as? IPadLiveMarkdownHeadingDecoration)
        XCTAssertEqual(h2Deco.style, .accentBar)

        let q1Range = ns.range(of: "Quoted line 1")
        let q2Range = ns.range(of: "Quoted line 2")
        let bar1 = try XCTUnwrap(storage.attribute(.leafspanIPadBlockquoteBar, at: q1Range.location, effectiveRange: nil) as? IPadLiveMarkdownBlockquoteBar)
        let bar2 = try XCTUnwrap(storage.attribute(.leafspanIPadBlockquoteBar, at: q2Range.location, effectiveRange: nil) as? IPadLiveMarkdownBlockquoteBar)
        XCTAssertEqual(bar1, bar2)
        XCTAssertEqual(bar1.backgroundColor, lapisLive.blockquoteBackgroundColor)

        let wikiRange = ns.range(of: "Welcome")
        XCTAssertNil(storage.attribute(.underlineStyle, at: wikiRange.location, effectiveRange: nil))
        XCTAssertNotNil(storage.attribute(.leafspanIPadInlineCodeBackground, at: wikiRange.location, effectiveRange: nil))

        let noteRange = ns.range(of: "Note")
        XCTAssertNil(storage.attribute(.underlineStyle, at: noteRange.location, effectiveRange: nil))

        let newsprint = IPadActiveTheme.from(preset: .newsprint)
        let newsprintLive = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: newsprint,
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false
        )
        XCTAssertEqual(newsprintLive.heading2RuleStyle, .underlined)
        XCTAssertTrue(newsprintLive.blockquoteItalic)
        XCTAssertEqual(newsprintLive.headingDesign, .serif)

        let newsprintStorage = NSTextStorage(string: sample)
        IPadLiveMarkdownStyler.applyLiveStyling(
            to: newsprintStorage,
            selection: NSRange(location: 0, length: 0),
            theme: newsprintLive,
            isFocused: false
        )
        let nH2Deco = try XCTUnwrap(newsprintStorage.attribute(.leafspanIPadHeadingDecoration, at: h2Range.location, effectiveRange: nil) as? IPadLiveMarkdownHeadingDecoration)
        XCTAssertEqual(nH2Deco.style, .underlined)
        let nQuoteFont = try XCTUnwrap(newsprintStorage.attribute(.font, at: q1Range.location, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(nQuoteFont.fontDescriptor.symbolicTraits.contains(.traitItalic))
    }

    @MainActor
    func testLiveThemePropagatesCommunityV3HeadingRuleAlignmentAndUnderlinePolicy() throws {
        let base = LeafspanCommunityTheme.starterTemplate()
        let v3 = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "typora-center-test",
            name: "Typora Center",
            colors: base.colors,
            chrome: base.chrome,
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(
                fontDesign: "serif",
                heading1Alignment: "center"
            ),
            blocks: LeafspanCommunityTheme.Blocks(
                heading1RuleStyle: "underlined",
                heading2RuleStyle: "none",
                headingRuleColor: .init(light: "#C9D6E6", dark: "#2F3D52"),
                blockquoteCornerRadius: 5,
                listMarkerColor: .init(light: "#2F5F98", dark: "#7FB2F0"),
                linkUnderlinePolicy: "none"
            )
        )
        let active = IPadActiveTheme.from(community: v3, fallback: .leafspan)
        let live = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: active,
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false
        )
        XCTAssertEqual(live.heading1Alignment, .center)
        XCTAssertEqual(live.heading1RuleStyle, .underlined)
        XCTAssertEqual(live.blockquoteCornerRadius, 5, accuracy: 0.001)
        XCTAssertEqual(live.linkUnderlinePolicy, .none)
        XCTAssertEqual(live.linkColor, UIColor(active.linkColor))

        let sample = "# Centered Title\n\n> Quoted\n\n- Bullet\n\n[Web](https://example.com)\n"
        let storage = NSTextStorage(string: sample)
        IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: 0, length: 0),
            theme: live,
            isFocused: false
        )
        let ns = sample as NSString
        let h1Loc = ns.range(of: "Centered Title").location
        let h1Para = try XCTUnwrap(storage.attribute(.paragraphStyle, at: h1Loc, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(h1Para.alignment, .center)
        let h1Deco = try XCTUnwrap(storage.attribute(.leafspanIPadHeadingDecoration, at: h1Loc, effectiveRange: nil) as? IPadLiveMarkdownHeadingDecoration)
        XCTAssertEqual(h1Deco.style, .underlined)

        let quoteLoc = ns.range(of: "Quoted").location
        let bar = try XCTUnwrap(storage.attribute(.leafspanIPadBlockquoteBar, at: quoteLoc, effectiveRange: nil) as? IPadLiveMarkdownBlockquoteBar)
        XCTAssertEqual(bar.cornerRadius, 5, accuracy: 0.001)

        let webLoc = ns.range(of: "Web").location
        XCTAssertNil(storage.attribute(.underlineStyle, at: webLoc, effectiveRange: nil))
    }

    @MainActor
    func testLiveThemePropagatesBodyDesignOverrideInlineCodeColorAndNewsprintH1Rule() throws {
        let newsprint = IPadActiveTheme.from(preset: .newsprint)
        let roundedLive = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: newsprint,
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            bodyDesignOverride: .rounded
        )
        XCTAssertEqual(roundedLive.bodyDesign, .rounded)
        XCTAssertEqual(roundedLive.headingDesign, .rounded)
        XCTAssertEqual(roundedLive.heading1RuleStyle, .underlined)
        XCTAssertEqual(roundedLive.codeTextColor, UIColor(newsprint.inlineCodeColor))

        let leafspan = IPadActiveTheme.from(preset: .leafspan)
        let leafspanLive = IPadLiveMarkdownUITextViewRepresentable.makeLiveTheme(
            theme: leafspan,
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false
        )
        XCTAssertEqual(leafspanLive.heading1RuleStyle, .none)

        let autoSig = IPadLiveMarkdownUITextViewRepresentable.styleSignature(
            themeRawValue: newsprint.rawValue,
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            externalReferenceDefinitions: [:]
        )
        let roundedSig = IPadLiveMarkdownUITextViewRepresentable.styleSignature(
            themeRawValue: newsprint.rawValue,
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            externalReferenceDefinitions: [:],
            bodyDesignOverride: .rounded
        )
        XCTAssertNotEqual(autoSig, roundedSig)

        let sample = "# Heading\n\nBody text\n\n- Bullet item\n\n[^1]: Footnote body\n"
        let storage = NSTextStorage(string: sample)
        IPadLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: 0, length: 0),
            theme: roundedLive,
            isFocused: false
        )
        let ns = sample as NSString
        let h1Deco = try XCTUnwrap(storage.attribute(.leafspanIPadHeadingDecoration, at: ns.range(of: "Heading").location, effectiveRange: nil) as? IPadLiveMarkdownHeadingDecoration)
        XCTAssertEqual(h1Deco.style, .underlined)

        let bodyFont = try XCTUnwrap(storage.attribute(.font, at: ns.range(of: "Body text").location, effectiveRange: nil) as? UIFont)
        let expectedRounded = IPadLiveMarkdownFontCache.makeFont(size: 16, design: .rounded, weight: .regular, italic: false)
        XCTAssertEqual(bodyFont.fontName, expectedRounded.fontName)

        let fnFont = try XCTUnwrap(storage.attribute(.font, at: ns.range(of: "Footnote body").location, effectiveRange: nil) as? UIFont)
        let expectedFnRounded = IPadLiveMarkdownFontCache.makeFont(size: 14.5, design: .rounded, weight: .regular, italic: false)
        XCTAssertEqual(fnFont.fontName, expectedFnRounded.fontName)
    }

    @MainActor
    func testLiveEditorRestylesImmediatelyOnPresetChangeAndSameIDCommunityReimport() throws {
        var text = "# Heading\n\nBody with `code` and [Link](https://example.com)\n"
        var selectionBox: Any? = nil
        var selectionRange = NSRange(location: 0, length: 0)
        var requestedFocus: NSRange? = nil

        let base = LeafspanCommunityTheme.starterTemplate()
        let themeV1 = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "reimport-live-test",
            name: "Reimport V1",
            colors: LeafspanCommunityTheme.Palette(
                canvas: base.colors.canvas,
                ink: base.colors.ink,
                codeBackground: base.colors.codeBackground,
                link: .init(light: "#1E5AA8", dark: "#7AB3F5")
            ),
            chrome: LeafspanCommunityTheme.ChromePalette(
                toolbarSurface: base.chrome?.toolbarSurface ?? base.colors.codeBackground,
                glassTint: base.chrome?.glassTint ?? base.colors.codeBackground,
                accent: .init(light: "#2F5F98", dark: "#7FB2F0")
            ),
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(fontDesign: "default", codeFontName: "Menlo"),
            blocks: LeafspanCommunityTheme.Blocks(
                headingColor: .init(light: "#1E5AA8", dark: "#7AB3F5"),
                inlineCodeColor: .init(light: "#1E5AA8", dark: "#7AB3F5")
            )
        )
        let themeV2 = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "reimport-live-test",
            name: "Reimport V2",
            colors: LeafspanCommunityTheme.Palette(
                canvas: base.colors.canvas,
                ink: base.colors.ink,
                codeBackground: base.colors.codeBackground,
                link: .init(light: "#8C3B2B", dark: "#F09B8A")
            ),
            chrome: LeafspanCommunityTheme.ChromePalette(
                toolbarSurface: base.chrome?.toolbarSurface ?? base.colors.codeBackground,
                glassTint: base.chrome?.glassTint ?? base.colors.codeBackground,
                accent: .init(light: "#8C3B2B", dark: "#F09B8A")
            ),
            syntax: nil,
            typography: LeafspanCommunityTheme.Typography(fontDesign: "serif", codeFontName: "Courier"),
            blocks: LeafspanCommunityTheme.Blocks(
                headingColor: .init(light: "#8C3B2B", dark: "#F09B8A"),
                inlineCodeColor: .init(light: "#8C3B2B", dark: "#F09B8A")
            )
        )

        let activeV1 = IPadActiveTheme.from(community: themeV1, fallback: .leafspan)
        let activeV2 = IPadActiveTheme.from(community: themeV2, fallback: .leafspan)
        XCTAssertEqual(activeV1.rawValue, activeV2.rawValue)
        XCTAssertNotEqual(activeV1.cacheKey, activeV2.cacheKey)

        let repV1 = IPadLiveMarkdownUITextViewRepresentable(
            text: .init(get: { text }, set: { text = $0 }),
            selectionBox: .init(get: { selectionBox }, set: { selectionBox = $0 }),
            selectionRange: .init(get: { selectionRange }, set: { selectionRange = $0 }),
            requestedFocusRange: .init(get: { requestedFocus }, set: { requestedFocus = $0 }),
            theme: activeV1,
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            onOpenLink: nil,
            isScrollEnabled: true
        )
        let coordinator = repV1.makeCoordinator()
        let textView = LiveMarkdownUITextView.makeConfigured()
        textView.delegate = coordinator
        textView.text = text
        coordinator.lastSyncedText = text
        coordinator.lastTintColorRawValue = activeV1.cacheKey
        textView.tintColor = UIColor(activeV1.accent)
        coordinator.restyle(textView, focusedOverride: false)

        let ns = text as NSString
        let h1Loc = ns.range(of: "Heading").location
        let codeLoc = ns.range(of: "code").location
        let initialHeadingColor = textView.textStorage.attribute(.foregroundColor, at: h1Loc, effectiveRange: nil) as? UIColor
        let initialCodeFont = textView.textStorage.attribute(.font, at: codeLoc, effectiveRange: nil) as? UIFont
        XCTAssertEqual(initialHeadingColor, UIColor(activeV1.headingColor))
        XCTAssertEqual(initialCodeFont?.familyName, "Menlo")

        // Simulate same-ID community theme re-import while editor stays open on the same note.
        let repV2 = IPadLiveMarkdownUITextViewRepresentable(
            text: .init(get: { text }, set: { text = $0 }),
            selectionBox: .init(get: { selectionBox }, set: { selectionBox = $0 }),
            selectionRange: .init(get: { selectionRange }, set: { selectionRange = $0 }),
            requestedFocusRange: .init(get: { requestedFocus }, set: { requestedFocus = $0 }),
            theme: activeV2,
            fontSize: 18,
            lineSpacing: 7,
            useSerifFont: false,
            onOpenLink: nil,
            isScrollEnabled: true
        )
        coordinator.parent = repV2
        if coordinator.lastTintColorRawValue != activeV2.cacheKey {
            coordinator.lastTintColorRawValue = activeV2.cacheKey
            textView.tintColor = UIColor(activeV2.accent)
        }
        coordinator.restyleIfThemeChanged(textView)

        let updatedHeadingColor = textView.textStorage.attribute(.foregroundColor, at: h1Loc, effectiveRange: nil) as? UIColor
        let updatedCodeColor = textView.textStorage.attribute(.foregroundColor, at: codeLoc, effectiveRange: nil) as? UIColor
        let updatedCodeFont = textView.textStorage.attribute(.font, at: codeLoc, effectiveRange: nil) as? UIFont
        let updatedBodyFont = textView.textStorage.attribute(.font, at: ns.range(of: "Body").location, effectiveRange: nil) as? UIFont
        XCTAssertEqual(textView.tintColor, UIColor(activeV2.accent))
        XCTAssertEqual(updatedHeadingColor, UIColor(activeV2.headingColor))
        XCTAssertEqual(updatedCodeColor, UIColor(activeV2.inlineCodeColor))
        XCTAssertEqual(updatedCodeFont?.familyName, "Courier")
        XCTAssertEqual(updatedBodyFont?.pointSize ?? 0, 18, accuracy: 0.1)
    }
}
