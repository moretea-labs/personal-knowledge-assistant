import AppKit
import SwiftUI
import XCTest
import LeafspanShared
@testable import PKSNotes

final class LiveMarkdownInlineAndCopyTests: XCTestCase {
    func testSegmentedSplitPreservesExactRoundTripWithMermaidAndTable() {
        let source = """
        # 调度模型

        ```mermaid
        flowchart TD
          A[Start] --> B[End]
        ```

        说明段落。

        | 模式 | 调用返回时 | 风险 |
        |---|---|---|
        | 同步 | 结束返回 | 超时 |
        | 异步 | 立即返回 | 锁早释放 |

        尾段内容。
        """

        let doc = LeafspanLiveMarkdownEngine.parse(source)
        XCTAssertEqual(doc.richBlocks.count, 2)

        let segments = MacLiveDocumentSegment.split(text: source, richBlocks: doc.richBlocks)
        XCTAssertEqual(segments.count, 5)

        let ns = source as NSString
        var reconstructed = ""
        for segment in segments {
            switch segment {
            case .text(_, _, let slice):
                reconstructed += slice
            case .rich(let block):
                reconstructed += ns.substring(with: block.range)
            }
        }
        XCTAssertEqual(reconstructed, source)
    }

    func testCodeBlockExtractorReturnsCleanCodeBodyWithoutFences() {
        let source = """
        正文前

        ```java
        public class Demo {

            public void run() {}
        }
        ```

        正文后
        """

        let blocks = LiveMarkdownCodeBlockExtractor.extract(from: source)
        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(blocks[0].language, "java")
        XCTAssertEqual(
            blocks[0].codeBody,
            "public class Demo {\n\n    public void run() {}\n}"
        )
    }

    func testUnfocusedBulletListTaskBlockquoteAndRuleUseVisualMarkers() {
        let source = """
        - 第一项
          - 嵌套项
        - [x] 已完成任务
        > 引用内容
        ---
        - [Migration Guide](https://example.com/guide)
        """
        let storage = NSTextStorage(string: source)
        let theme = LeafspanLiveMarkdownTheme(
            bodyFontSize: 15,
            lineSpacing: 4,
            useSerifFont: false,
            inkColor: .labelColor,
            mutedInkColor: .secondaryLabelColor,
            syntaxRevealColor: .tertiaryLabelColor,
            accentColor: .controlAccentColor,
            linkColor: .linkColor,
            codeBackgroundColor: .textBackgroundColor,
            codeTextColor: .labelColor,
            highlightBackgroundColor: .systemYellow
        )

        // Even when selection sits at the very end of the segment, unfocused views must not reveal raw syntax.
        MacLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: (source as NSString).length, length: 0),
            theme: theme,
            isFocused: false
        )

        let ns = source as NSString
        let topBulletRange = ns.range(of: "- 第一项")
        let topMarker = storage.attribute(.leafspanBulletMarker, at: topBulletRange.location, effectiveRange: nil) as? LiveMarkdownBulletMarker
        XCTAssertEqual(topMarker?.level, 0)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: topBulletRange.location, effectiveRange: nil) as? NSColor, .clear)

        let nestedBulletRange = ns.range(of: "- 嵌套项")
        let nestedMarker = storage.attribute(.leafspanBulletMarker, at: nestedBulletRange.location, effectiveRange: nil) as? LiveMarkdownBulletMarker
        XCTAssertEqual(nestedMarker?.level, 1)

        let taskBoxRange = ns.range(of: "[x]")
        let taskAttr = storage.attribute(.leafspanTaskCheckbox, at: taskBoxRange.location, effectiveRange: nil) as? LiveMarkdownTaskCheckbox
        XCTAssertEqual(taskAttr?.checked, true)

        let quoteRange = ns.range(of: "引用内容")
        let barAttr = storage.attribute(.leafspanBlockquoteBar, at: quoteRange.location, effectiveRange: nil) as? LiveMarkdownBlockquoteBar
        XCTAssertEqual(barAttr?.depth, 1)

        let hrRange = ns.range(of: "---")
        XCTAssertNotNil(storage.attribute(.leafspanHorizontalRule, at: hrRange.location, effectiveRange: nil))

        let linkBracketRange = ns.range(of: "[Migration Guide]")
        XCTAssertEqual(storage.attribute(.foregroundColor, at: linkBracketRange.location, effectiveRange: nil) as? NSColor, .clear)
    }

    func testInlineCodeUsesCustomPillAttributeWithoutSmearingInterveningText() {
        let source = "5. **Batch JDBC 能力**：Boot 4 需要区分 `spring-boot-starter-batch` 与 `spring-boot-starter-batch-jdbc`。如果需要持久化 JobRepository，不能只靠 `spring-boot-starter-jdbc` 和 DataSource 推断。"
        let storage = NSTextStorage(string: source)
        let theme = LeafspanLiveMarkdownTheme(
            bodyFontSize: 15,
            lineSpacing: 4,
            useSerifFont: false,
            inkColor: .labelColor,
            mutedInkColor: .secondaryLabelColor,
            syntaxRevealColor: .tertiaryLabelColor,
            accentColor: .controlAccentColor,
            linkColor: .linkColor,
            codeBackgroundColor: .textBackgroundColor,
            codeTextColor: .labelColor,
            highlightBackgroundColor: .systemYellow
        )

        MacLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )

        let ns = source as NSString
        let firstCode = ns.range(of: "spring-boot-starter-batch")
        XCTAssertNotNil(storage.attribute(.leafspanInlineCodeBackground, at: firstCode.location, effectiveRange: nil))
        XCTAssertNil(storage.attribute(.backgroundColor, at: firstCode.location, effectiveRange: nil))

        let plainMiddle = ns.range(of: "JobRepository")
        XCTAssertNil(storage.attribute(.leafspanInlineCodeBackground, at: plainMiddle.location, effectiveRange: nil))
        XCTAssertNil(storage.attribute(.backgroundColor, at: plainMiddle.location, effectiveRange: nil))
    }

    func testInlineTableFormatterRendersBoldCodeAndProportionalColumnWidths() {
        let attributed = MacLiveInlineTableFormatter.attributedCell(
            "**需要调整版本**，使用 `spring-boot-starter-batch-jdbc`",
            isHeader: false,
            theme: .paper
        )
        let plain = String(attributed.characters)
        XCTAssertFalse(plain.contains("**"))
        XCTAssertFalse(plain.contains("`"))
        XCTAssertTrue(plain.contains("需要调整版本"))
        XCTAssertTrue(plain.contains("spring-boot-starter-batch-jdbc"))

        let weights = MacLiveInlineTableFormatter.columnWeights(
            headers: ["#", "项目", "截图现状", "结论"],
            rows: [
                ["1", "Java 版本", "`maven.compiler.release=21`", "**符合要求**，Spring Boot 4 支持 Java 21"],
                ["5", "Batch", "`spring-boot-starter-batch`", "**不能证明 Batch metadata 使用 JDBC**，需补 starter"]
            ]
        )
        XCTAssertEqual(weights.count, 4)
        XCTAssertLessThan(weights[0], 0.12)
        XCTAssertGreaterThan(weights[3], weights[0] * 3)
    }

    func testSegmentedTargetSegmentResolvesHeadingOffsetsAcrossRichBlocks() {
        let source = """
        # 顶层标题

        | # | 结论 |
        |---|---|
        | 1 | 正常 |

        ## 固定判断顺序

        1. 先看版本
        """
        let doc = LeafspanLiveMarkdownEngine.parse(source)
        let segments = MacLiveDocumentSegment.split(text: source, richBlocks: doc.richBlocks)
        let headingOffset = (source as NSString).range(of: "## 固定判断顺序").location

        let target = MacLiveDocumentSegment.targetSegment(forUTF16Offset: headingOffset, in: segments)
        XCTAssertNotNil(target)
        XCTAssertEqual(target?.stableID, "mac-text-seg-2")
        XCTAssertNotNil(target?.localOffset)
    }

    @MainActor
    func testWrappedInlineCodePillRectsStayTightPerLineFragment() {
        let text = "Prefix spring-boot-starter-batch-jdbc suffix"
        let codeRange = (text as NSString).range(of: "spring-boot-starter-batch-jdbc")
        let storage = NSTextStorage(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        ])
        let layoutManager = NSLayoutManager()
        let textContainer = NSTextContainer(containerSize: NSSize(width: 220, height: 400))
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)
        storage.addLayoutManager(layoutManager)

        let glyphRange = layoutManager.glyphRange(forCharacterRange: codeRange, actualCharacterRange: nil)
        layoutManager.ensureLayout(for: textContainer)
        let pills = LiveMarkdownNSTextView.inlineCodePillRects(
            forGlyphRange: glyphRange,
            layoutManager: layoutManager,
            textContainer: textContainer,
            origin: .zero
        )

        XCTAssertGreaterThanOrEqual(pills.count, 2)
        // First wrapped line pill should stop near the used text width, not extend past the container width.
        XCTAssertLessThan(pills[0].maxX, textContainer.containerSize.width + 4)
        // Second line pill should start near the left edge of the wrapped line.
        XCTAssertLessThan(pills[1].minX, 10)
    }

    @MainActor
    func testCopyButtonInkColorAdaptsToDarkAndLightCardFills() {
        let darkFill = NSColor(srgbRed: 0.12, green: 0.14, blue: 0.18, alpha: 1.0)
        let lightFill = NSColor(srgbRed: 0.94, green: 0.95, blue: 0.96, alpha: 1.0)

        let darkInk = LiveMarkdownNSTextView.copyButtonInkColor(forCardFill: darkFill).usingColorSpace(.sRGB)!
        let lightInk = LiveMarkdownNSTextView.copyButtonInkColor(forCardFill: lightFill).usingColorSpace(.sRGB)!

        XCTAssertGreaterThan(darkInk.redComponent, 0.85)
        XCTAssertLessThan(lightInk.redComponent, 0.30)
    }

    func testFullDocumentFindMatcherFindsMatchesAcrossMermaidSegmentsCaseInsensitively() {
        let doc = """
        # StepScope Intro

        ```mermaid
        flowchart TD
          A[Step] --> B[Scope]
        ```

        ## stepscope Details

        Using `@StepScope` keeps beans scoped per step.
        """
        let matches = LiveMarkdownFindMatcher.matchRanges(for: "StepScope", in: doc)
        XCTAssertEqual(matches.count, 3)
        let ns = doc as NSString
        XCTAssertEqual(ns.substring(with: matches[0]), "StepScope")
        XCTAssertEqual(ns.substring(with: matches[1]), "stepscope")
        XCTAssertEqual(ns.substring(with: matches[2]), "StepScope")
        XCTAssertTrue(LiveMarkdownFindMatcher.matchRanges(for: "", in: doc).isEmpty)
    }

    func testFindMatcherCaseSensitiveAndWholeWordOptions() {
        let doc = "foo Foo foobar _foo bar_foo foo. (Foo) [foo] a.b[0] aXb[0]"
        let ns = doc as NSString

        let defaultMatches = LiveMarkdownFindMatcher.matchRanges(for: "foo", in: doc)
        XCTAssertEqual(defaultMatches.count, 8)

        let caseSensitiveMatches = LiveMarkdownFindMatcher.matchRanges(
            for: "Foo",
            in: doc,
            caseSensitive: true,
            wholeWord: false
        )
        XCTAssertEqual(caseSensitiveMatches.count, 2)
        XCTAssertEqual(ns.substring(with: caseSensitiveMatches[0]), "Foo")
        XCTAssertEqual(ns.substring(with: caseSensitiveMatches[1]), "Foo")

        let wholeWordMatches = LiveMarkdownFindMatcher.matchRanges(
            for: "foo",
            in: doc,
            caseSensitive: false,
            wholeWord: true
        )
        XCTAssertEqual(wholeWordMatches.count, 5)
        XCTAssertEqual(wholeWordMatches.map { ns.substring(with: $0) }, ["foo", "Foo", "foo", "Foo", "foo"])

        let exactWordMatches = LiveMarkdownFindMatcher.matchRanges(
            for: "foo",
            in: doc,
            caseSensitive: true,
            wholeWord: true
        )
        XCTAssertEqual(exactWordMatches.count, 3)
        XCTAssertEqual(exactWordMatches.map { ns.substring(with: $0) }, ["foo", "foo", "foo"])

        let literalRegexMeta = LiveMarkdownFindMatcher.matchRanges(
            for: "a.b[0]",
            in: doc,
            caseSensitive: true,
            wholeWord: false
        )
        XCTAssertEqual(literalRegexMeta.count, 1)
        XCTAssertEqual(ns.substring(with: literalRegexMeta[0]), "a.b[0]")
    }

    func testFindMatcherReplaceCurrentAndReplaceAll() {
        let doc = "foo Foo foobar foo"
        let single = LiveMarkdownFindMatcher.replacingMatch(
            at: 1,
            in: doc,
            query: "foo",
            replacement: "BAZ",
            caseSensitive: false,
            wholeWord: true
        )
        XCTAssertEqual(single?.updated, "foo BAZ foobar foo")
        XCTAssertEqual(single?.matches.count, 2)
        XCTAssertEqual(single?.nextIndex, 1)

        let all = LiveMarkdownFindMatcher.replacingAll(
            in: doc,
            query: "foo",
            replacement: "qux",
            caseSensitive: false,
            wholeWord: true
        )
        XCTAssertEqual(all?.replacedCount, 3)
        XCTAssertEqual(all?.updated, "qux qux foobar qux")

        let noOp = LiveMarkdownFindMatcher.replacingAll(
            in: doc,
            query: "missing",
            replacement: "x",
            caseSensitive: true,
            wholeWord: true
        )
        XCTAssertNil(noOp)
    }

    func testFindMatcherRegexValidationCaptureReplaceAndHistory() {
        let doc = "item-12 ITEM-34 item-567 extra"
        let ns = doc as NSString

        XCTAssertNil(LiveMarkdownFindMatcher.validatePattern("item-\\d+", caseSensitive: false, useRegex: true))
        XCTAssertNotNil(LiveMarkdownFindMatcher.validatePattern("[unclosed", caseSensitive: false, useRegex: true))
        XCTAssertTrue(LiveMarkdownFindMatcher.matchRanges(for: "[unclosed", in: doc, useRegex: true).isEmpty)

        let ciMatches = LiveMarkdownFindMatcher.matchRanges(
            for: "item-(\\d+)",
            in: doc,
            caseSensitive: false,
            useRegex: true
        )
        XCTAssertEqual(ciMatches.map { ns.substring(with: $0) }, ["item-12", "ITEM-34", "item-567"])

        let csMatches = LiveMarkdownFindMatcher.matchRanges(
            for: "item-(\\d+)",
            in: doc,
            caseSensitive: true,
            useRegex: true
        )
        XCTAssertEqual(csMatches.map { ns.substring(with: $0) }, ["item-12", "item-567"])

        let zeroLen = LiveMarkdownFindMatcher.matchRanges(for: "^", in: "abc", useRegex: true)
        XCTAssertEqual(zeroLen.count, 1)

        let single = LiveMarkdownFindMatcher.replacingMatch(
            at: 1,
            in: doc,
            query: "item-(\\d+)",
            replacement: "#$1",
            caseSensitive: false,
            useRegex: true
        )
        XCTAssertEqual(single?.updated, "item-12 #34 item-567 extra")

        let all = LiveMarkdownFindMatcher.replacingAll(
            in: doc,
            query: "item-(\\d+)",
            replacement: "#$1",
            caseSensitive: false,
            useRegex: true
        )
        XCTAssertEqual(all?.replacedCount, 3)
        XCTAssertEqual(all?.updated, "#12 #34 #567 extra")

        let suiteName = "leafspan.find.history.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var history: [String] = []
        history = LiveMarkdownFindHistory.record("   ", into: history, defaults: defaults)
        XCTAssertTrue(history.isEmpty)

        for i in 1...10 {
            history = LiveMarkdownFindHistory.record("q\(i)", into: history, defaults: defaults)
        }
        XCTAssertEqual(history.count, LiveMarkdownFindHistory.maxEntries)
        XCTAssertEqual(history.first, "q10")

        history = LiveMarkdownFindHistory.record("q5", into: history, defaults: defaults)
        XCTAssertEqual(history.first, "q5")
        XCTAssertEqual(history.filter { $0 == "q5" }.count, 1)
        XCTAssertEqual(LiveMarkdownFindHistory.load(defaults: defaults), history)
        XCTAssertTrue(LiveMarkdownFindHistory.clear(defaults: defaults).isEmpty)
    }

    func testIncrementalSelectionChangeRestyleMatchesFullRestyle() {
        let source = """
        # Title Heading
        Regular **bold** paragraph
        - First bullet item
        ```swift
        let x = 42
        ```
        """
        let theme = LeafspanLiveMarkdownTheme(
            bodyFontSize: 15,
            lineSpacing: 4,
            useSerifFont: false,
            inkColor: .labelColor,
            mutedInkColor: .secondaryLabelColor,
            syntaxRevealColor: .tertiaryLabelColor,
            accentColor: .controlAccentColor,
            linkColor: .linkColor,
            codeBackgroundColor: .textBackgroundColor,
            codeTextColor: .labelColor,
            highlightBackgroundColor: .systemYellow
        )
        let ns = source as NSString
        let line1Sel = NSRange(location: 2, length: 0)
        let line2Sel = NSRange(location: ns.range(of: "bold").location, length: 0)

        let incrementalStorage = NSTextStorage(string: source)
        let result = MacLiveMarkdownStyler.applyLiveStyling(
            to: incrementalStorage,
            selection: line1Sel,
            theme: theme,
            isFocused: true
        )
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.fencedCodeBlocks.count, 1)
        XCTAssertEqual(result?.fencedCodeBlocks.first?.language, "swift")

        let handled = MacLiveMarkdownStyler.applySelectionChangeStyling(
            to: incrementalStorage,
            document: result!.document,
            oldSelection: line1Sel,
            oldIsFocused: true,
            newSelection: line2Sel,
            newIsFocused: true,
            theme: theme
        )
        XCTAssertTrue(handled)

        let hashColor = incrementalStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        XCTAssertEqual(hashColor, .clear)
        let boldMarkerLoc = ns.range(of: "**bold**").location
        let markerColor = incrementalStorage.attribute(.foregroundColor, at: boldMarkerLoc, effectiveRange: nil) as? NSColor
        XCTAssertEqual(markerColor, theme.syntaxRevealColor)
    }

    @MainActor
    func testVisibleCharacterRangeBoundsDrawingToViewportRect() {
        let longText = (1...120).map { "Line \($0): some markdown text with `code_\($0)` inside." }.joined(separator: "\n")
        let tv = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 2600))
        tv.textContainer?.containerSize = NSSize(width: 520, height: CGFloat.greatestFiniteMagnitude)
        tv.string = longText
        tv.layoutManager?.ensureLayout(for: tv.textContainer!)

        let topRect = NSRect(x: 0, y: 0, width: 520, height: 200)
        let visible = LiveMarkdownNSTextView.visibleCharacterRange(for: topRect, in: tv)
        XCTAssertNotNil(visible)
        let totalLength = (longText as NSString).length
        XCTAssertGreaterThan(visible!.length, 0)
        XCTAssertLessThan(visible!.length, totalLength / 2)
    }

    @MainActor
    func testEmbeddedRichBlockWebViewPassesHitTestThroughForSmoothScrolling() {
        let webView = RichBlockWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        webView.passesScrollWheelToNextResponder = true
        XCTAssertNil(webView.hitTest(NSPoint(x: 120, y: 120)))

        webView.passesScrollWheelToNextResponder = false
        XCTAssertNotNil(webView.hitTest(NSPoint(x: 120, y: 120)))
    }

    func testRichBlockHeightCachePersistsAndIgnoresInvalidValues() {
        let key = "mermaid-embedded-test-\(UUID().uuidString)"
        XCTAssertNil(LeafspanRichBlockHeightCache.height(for: key))
        LeafspanRichBlockHeightCache.set(0, for: key)
        XCTAssertNil(LeafspanRichBlockHeightCache.height(for: key))
        LeafspanRichBlockHeightCache.set(428, for: key)
        XCTAssertEqual(LeafspanRichBlockHeightCache.height(for: key), 428)
    }

    func testStylerReportsMinimalDecorationFlagsForPlainProse() {
        let theme = LeafspanLiveMarkdownTheme(
            bodyFontSize: 15,
            lineSpacing: 4,
            useSerifFont: false,
            inkColor: .labelColor,
            mutedInkColor: .secondaryLabelColor,
            syntaxRevealColor: .tertiaryLabelColor,
            accentColor: .controlAccentColor,
            linkColor: .linkColor,
            codeBackgroundColor: .textBackgroundColor,
            codeTextColor: .labelColor,
            highlightBackgroundColor: .systemYellow
        )
        let plainStorage = NSTextStorage(string: "# Heading\n\nJust a regular paragraph with **bold** text.")
        let plainResult = MacLiveMarkdownStyler.applyLiveStyling(
            to: plainStorage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        XCTAssertEqual(plainResult?.presentDecorations, [])

        let richStorage = NSTextStorage(string: "- item with `code`\n> quote\n---\n- [x] done")
        let richResult = MacLiveMarkdownStyler.applyLiveStyling(
            to: richStorage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        XCTAssertEqual(
            richResult?.presentDecorations,
            [.bulletMarkers, .inlineCodePills, .blockquoteBars, .horizontalRules, .taskCheckboxes]
        )
    }

    @MainActor
    func testInlineSegmentHeightTrimsTrailingSeparatorNewlinesAndRecomputesOnWidthChange() {
        let tv = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 720, height: 100))
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.font = .systemFont(ofSize: 15)
        tv.string = "## Heading\n\nThis is a moderately long paragraph that should wrap onto multiple lines when the pane narrows in split view.\n\n"

        let untrimmedWide = tv.measureInlineContentHeight(
            targetWidth: 720,
            trimTrailingSeparatorBlankLines: false
        )
        let trimmedWide = tv.measureInlineContentHeight(
            targetWidth: 720,
            trimTrailingSeparatorBlankLines: true
        )
        XCTAssertLessThan(trimmedWide, untrimmedWide - 10)

        let trimmedNarrow = tv.measureInlineContentHeight(
            targetWidth: 260,
            trimTrailingSeparatorBlankLines: true
        )
        XCTAssertGreaterThan(trimmedNarrow, trimmedWide)

        let rewidened = tv.measureInlineContentHeight(
            targetWidth: 720,
            trimTrailingSeparatorBlankLines: true
        )
        XCTAssertEqual(rewidened, trimmedWide, accuracy: 1.0)
    }

    @MainActor
    func testInlineSegmentExpandsWhenFocusedCaretEntersTrailingBlankLines() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let tv = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 720, height: 100))
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.font = .systemFont(ofSize: 15)
        tv.string = "Paragraph line\n\n"
        window.contentView?.addSubview(tv)
        window.makeFirstResponder(tv)

        tv.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertFalse(tv.isCaretInTrailingSeparatorBlankLines)
        let collapsedHeight = tv.measureInlineContentHeight(targetWidth: 720, trimTrailingSeparatorBlankLines: true)

        let endLocation = (tv.string as NSString).length
        tv.setSelectedRange(NSRange(location: endLocation, length: 0))
        XCTAssertTrue(tv.isCaretInTrailingSeparatorBlankLines)
        let expandedHeight = tv.measureInlineContentHeight(targetWidth: 720, trimTrailingSeparatorBlankLines: true)
        XCTAssertGreaterThan(expandedHeight, collapsedHeight + 10)

        window.makeFirstResponder(nil)
        XCTAssertFalse(tv.isCaretInTrailingSeparatorBlankLines)
        let unfocusedHeight = tv.measureInlineContentHeight(targetWidth: 720, trimTrailingSeparatorBlankLines: true)
        XCTAssertEqual(unfocusedHeight, collapsedHeight, accuracy: 1.0)
    }

    @MainActor
    func testApplyNoteSwitchTextClearsUndoStackAndResetsSelection() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let tv = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 200))
        tv.allowsUndo = true
        window.contentView?.addSubview(tv)
        tv.string = "Note A initial"
        tv.applyExternalTextPreservingUndo("Note A edited", selection: NSRange(location: 13, length: 0))
        XCTAssertTrue(tv.undoManager?.canUndo == true)

        tv.applyNoteSwitchText("Note B fresh")
        XCTAssertEqual(tv.string, "Note B fresh")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 0, length: 0))
        XCTAssertFalse(tv.undoManager?.canUndo == true)
    }

    @MainActor
    func testRevalidateTrailingBlankHeightInvalidatesSizeThatFitsCache() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let tv = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 720, height: 100))
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.font = .systemFont(ofSize: 15)
        tv.string = "Paragraph line\n\n"
        window.contentView?.addSubview(tv)
        window.makeFirstResponder(tv)

        let representable = LiveMarkdownInlineNSTextViewRepresentable(
            text: .constant(tv.string),
            theme: .paper,
            fontSize: 15,
            lineSpacing: 4,
            language: .english,
            externalReferenceDefinitions: [:],
            hasFollowingRichBlock: true,
            onOpenLink: nil
        )
        let coordinator = representable.makeCoordinator()
        coordinator.lastMeasuredTextLength = (tv.string as NSString).length
        coordinator.lastMeasuredCaretInTrailingBlank = false

        let endLocation = (tv.string as NSString).length
        tv.setSelectedRange(NSRange(location: endLocation, length: 0))
        XCTAssertTrue(tv.isCaretInTrailingSeparatorBlankLines)

        coordinator.revalidateTrailingBlankHeightIfNeeded(tv)
        XCTAssertEqual(coordinator.lastMeasuredTextLength, -1)
        XCTAssertFalse(coordinator.lastMeasuredCaretInTrailingBlank)
    }

    @MainActor
    func testApplyNoteSwitchTextUnmarksActiveIMECompositionAndClearsUndo() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let tv = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 200))
        tv.allowsUndo = true
        window.contentView?.addSubview(tv)
        window.makeFirstResponder(tv)
        tv.string = "Note A "
        tv.setSelectedRange(NSRange(location: 7, length: 0))
        tv.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(tv.hasMarkedText())

        tv.applyNoteSwitchText("Note B clean")
        XCTAssertFalse(tv.hasMarkedText())
        XCTAssertEqual(tv.string, "Note B clean")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 0, length: 0))
        XCTAssertFalse(tv.undoManager?.canUndo == true)
    }

    @MainActor
    func testApplyExternalTextPreservingUndoRecordsUndoFromEmptyText() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let tv = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 200))
        tv.allowsUndo = true
        window.contentView?.addSubview(tv)
        tv.string = ""
        tv.undoManager?.removeAllActions()

        tv.applyExternalTextPreservingUndo("# Inserted", selection: NSRange(location: 10, length: 0))
        XCTAssertEqual(tv.string, "# Inserted")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 10, length: 0))
        XCTAssertTrue(tv.undoManager?.canUndo == true)

        tv.undoManager?.undo()
        XCTAssertEqual(tv.string, "")
    }

    func testDeferredSegmentFocusRejectsSupersededSequenceOrNoteSwitch() {
        let noteA = URL(fileURLWithPath: "/tmp/NoteA.md")
        let noteB = URL(fileURLWithPath: "/tmp/NoteB.md")

        XCTAssertTrue(
            LiveMarkdownInlineNSTextViewRepresentable.Coordinator.shouldApplyDeferredSegmentFocus(
                scheduledSequence: 3,
                currentSequence: 3,
                scheduledNoteURL: noteA,
                currentNoteURL: noteA
            )
        )
        XCTAssertFalse(
            LiveMarkdownInlineNSTextViewRepresentable.Coordinator.shouldApplyDeferredSegmentFocus(
                scheduledSequence: 3,
                currentSequence: 4,
                scheduledNoteURL: noteA,
                currentNoteURL: noteA
            )
        )
        XCTAssertFalse(
            LiveMarkdownInlineNSTextViewRepresentable.Coordinator.shouldApplyDeferredSegmentFocus(
                scheduledSequence: 3,
                currentSequence: 3,
                scheduledNoteURL: noteA,
                currentNoteURL: noteB
            )
        )
    }

    func testItalicWrappingBoldPreservesBoldTraitOnInnerSpan() {
        let source = "_hello **world** end_"
        let storage = NSTextStorage(string: source)
        let theme = LeafspanLiveMarkdownTheme(
            bodyFontSize: 15,
            lineSpacing: 4,
            useSerifFont: false,
            inkColor: .labelColor,
            mutedInkColor: .secondaryLabelColor,
            syntaxRevealColor: .tertiaryLabelColor,
            accentColor: .controlAccentColor,
            linkColor: .linkColor,
            codeBackgroundColor: .textBackgroundColor,
            codeTextColor: .labelColor,
            highlightBackgroundColor: .systemYellow
        )
        MacLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )

        let ns = source as NSString
        let helloFont = storage.attribute(.font, at: ns.range(of: "hello").location, effectiveRange: nil) as? NSFont
        let worldFont = storage.attribute(.font, at: ns.range(of: "world").location, effectiveRange: nil) as? NSFont
        let helloTraits = helloFont.map { NSFontManager.shared.traits(of: $0) } ?? []
        let worldTraits = worldFont.map { NSFontManager.shared.traits(of: $0) } ?? []
        XCTAssertTrue(helloTraits.contains(.italicFontMask), "Expected italic on hello for \(source)")
        XCTAssertFalse(helloTraits.contains(.boldFontMask), "Expected non-bold on hello for \(source)")
        XCTAssertTrue(worldTraits.contains(.italicFontMask), "Expected italic on world for \(source)")
        XCTAssertTrue(worldTraits.contains(.boldFontMask), "Expected bold on world for \(source)")
    }

    func testTableSaveSyncReparsesUpdatedTextAndRemapsShiftedEditingBlockIDs() throws {
        let source = """
        # Plan

        | Col1 | Col2 |
        | --- | --- |
        | A | B |

        ```mermaid
        flowchart TD
          A --> B
        ```
        """
        let initialBlocks = LeafspanLiveMarkdownEngine.parse(source).richBlocks
        XCTAssertEqual(initialBlocks.count, 2)
        let tableBlock = initialBlocks[0]
        let mermaidBlock = initialBlocks[1]
        guard case .table(let initialTable) = tableBlock.kind else {
            XCTFail("Expected first rich block to be a table")
            return
        }
        let updatedTable = initialTable
            .addingRow()
            .updatingCell(row: 1, column: 0, to: "Longer Row Value")
            .updatingCell(row: 1, column: 1, to: "Expanded Cell Content")

        let result = LiveMarkdownTextEditor.computeTableSaveSync(
            in: source,
            table: initialTable,
            updatedTable: updatedTable,
            previousBlocks: initialBlocks,
            editingBlockIDs: [mermaidBlock.id]
        )

        XCTAssertNotEqual(result.updatedText, source)
        XCTAssertTrue(result.updatedText.contains("Expanded Cell Content"))
        XCTAssertEqual(result.richBlocks.count, 2)
        let shiftedMermaid = result.richBlocks[1]
        XCTAssertGreaterThan(shiftedMermaid.range.location, mermaidBlock.range.location)
        XCTAssertEqual(result.editingBlockIDs, [shiftedMermaid.id])
        XCTAssertEqual(result.lastSplicedTextHash, result.updatedText.hashValue)
        XCTAssertEqual(result.lastSplicedTextLength, (result.updatedText as NSString).length)
    }

    func testRichBlockSourceUpdateSyncReparsesUpdatedTextAndRemapsRemainingEditingBlockIDs() throws {
        let source = """
        Intro

        $$
        x = 1
        $$

        ```mermaid
        flowchart TD
          X --> Y
        ```
        """
        let initialBlocks = LeafspanLiveMarkdownEngine.parse(source).richBlocks
        XCTAssertEqual(initialBlocks.count, 2)
        let mathBlock = initialBlocks[0]
        let mermaidBlock = initialBlocks[1]
        let updatedMath = """
        $$
        x = 1 + 2 + 3 + 4 + 5
        $$
        """

        let result = try XCTUnwrap(
            LiveMarkdownTextEditor.computeRichBlockSourceUpdateSync(
                in: source,
                block: mathBlock,
                updatedBlockSource: updatedMath,
                previousBlocks: initialBlocks,
                editingBlockIDs: [mathBlock.id, mermaidBlock.id]
            )
        )

        XCTAssertTrue(result.updatedText.contains("1 + 2 + 3 + 4 + 5"))
        XCTAssertEqual(result.richBlocks.count, 2)
        let shiftedMermaid = result.richBlocks[1]
        XCTAssertGreaterThan(shiftedMermaid.range.location, mermaidBlock.range.location)
        XCTAssertEqual(result.editingBlockIDs, [shiftedMermaid.id])
        XCTAssertEqual(result.lastSplicedTextHash, result.updatedText.hashValue)
        XCTAssertEqual(result.lastSplicedTextLength, (result.updatedText as NSString).length)

        // No-op commit closes edited block without arming a stale splice sentinel.
        let unchangedSlice = (source as NSString).substring(with: mathBlock.range)
        let noOp = try XCTUnwrap(
            LiveMarkdownTextEditor.computeRichBlockSourceUpdateSync(
                in: source,
                block: mathBlock,
                updatedBlockSource: unchangedSlice,
                previousBlocks: initialBlocks,
                editingBlockIDs: [mathBlock.id, mermaidBlock.id]
            )
        )
        XCTAssertEqual(noOp.updatedText, source)
        XCTAssertEqual(noOp.editingBlockIDs, [mermaidBlock.id])
        XCTAssertEqual(noOp.lastSplicedTextLength, -1)
    }

    func testNoteSwitchResetsSpliceDedupSentinelSoMatchingNoteIsNotSkipped() {
        let noteBody = "# Same Template\n\n```swift\nprint(1)\n```"
        var hash = noteBody.hashValue
        var length = (noteBody as NSString).length

        // Normal splice consumes sentinel once.
        XCTAssertTrue(LiveMarkdownTextEditor.consumeSpliceDedupSentinel(for: noteBody, hash: hash, length: &length))
        XCTAssertEqual(length, -1)
        XCTAssertFalse(LiveMarkdownTextEditor.consumeSpliceDedupSentinel(for: noteBody, hash: hash, length: &length))

        // Arm sentinel again, then simulate switching to another note with identical content.
        hash = noteBody.hashValue
        length = (noteBody as NSString).length
        LiveMarkdownTextEditor.resetSpliceDedupSentinel(hash: &hash, length: &length)
        XCTAssertEqual(hash, 0)
        XCTAssertEqual(length, -1)
        XCTAssertFalse(LiveMarkdownTextEditor.consumeSpliceDedupSentinel(for: noteBody, hash: hash, length: &length))
    }

    func testSpliceSegmentRemapsEditingBlockIDsAcrossShiftAndSubsequentReparse() throws {
        let source = """
        Intro

        $$
        x = 1
        $$

        ```mermaid
        flowchart TD
          A --> B
        ```
        """
        let initialBlocks = LeafspanLiveMarkdownEngine.parse(source).richBlocks
        XCTAssertEqual(initialBlocks.count, 2)
        let mermaidBlock = initialBlocks[1]
        let insertion = "Expanded header line\n\n"
        let insertDelta = (insertion as NSString).length

        let result = try XCTUnwrap(
            LiveMarkdownTextEditor.computeSpliceSegmentSync(
                in: source,
                range: NSRange(location: 0, length: 0),
                replacement: insertion,
                previousBlocks: initialBlocks,
                editingBlockIDs: [mermaidBlock.id]
            )
        )

        XCTAssertEqual(result.updatedText, insertion + source)
        XCTAssertEqual(result.richBlocks.count, 2)
        let shiftedMermaid = result.richBlocks[1]
        XCTAssertEqual(shiftedMermaid.range.location, mermaidBlock.range.location + insertDelta)
        XCTAssertEqual(result.editingBlockIDs, [shiftedMermaid.id])
        XCTAssertEqual(result.lastSplicedTextHash, result.updatedText.hashValue)
        XCTAssertEqual(result.lastSplicedTextLength, (result.updatedText as NSString).length)
        XCTAssertFalse(result.shouldScheduleStructureRefresh)

        // Subsequent full reparse (e.g. debounced structure refresh) remaps editingBlockIDs
        // to the newly parsed block's range-encoded ID via the shifted ranges.
        let reparsedBlocks = LeafspanLiveMarkdownEngine.parse(result.updatedText).richBlocks
        XCTAssertEqual(reparsedBlocks.count, 2)
        let reparsedMermaid = reparsedBlocks[1]
        let remappedAfterReparse = LeafspanLiveRichBlock.remappingShiftedEditingIDs(
            result.editingBlockIDs,
            previousBlocks: result.richBlocks,
            updatedBlocks: reparsedBlocks
        )
        XCTAssertEqual(remappedAfterReparse, [reparsedMermaid.id])

        // No-op splice returns nil so caller does not arm a stale sentinel.
        XCTAssertNil(
            LiveMarkdownTextEditor.computeSpliceSegmentSync(
                in: source,
                range: NSRange(location: 0, length: 5),
                replacement: "Intro",
                previousBlocks: initialBlocks,
                editingBlockIDs: [mermaidBlock.id]
            )
        )

        // Rich-block marker insertion flags debounced structure refresh.
        let richResult = try XCTUnwrap(
            LiveMarkdownTextEditor.computeSpliceSegmentSync(
                in: source,
                range: NSRange(location: 0, length: 0),
                replacement: "$$\ny = 2\n$$\n\n",
                previousBlocks: initialBlocks,
                editingBlockIDs: [mermaidBlock.id]
            )
        )
        XCTAssertTrue(richResult.shouldScheduleStructureRefresh)
        XCTAssertEqual(richResult.editingBlockIDs, [mermaidBlock.id])
    }

    func testEmptyDocumentPlaceholderHandlesHeadingStubEmptyBodyAndIME() {
        XCTAssertNil(
            LiveMarkdownNSTextView.emptyDocumentPlaceholder(
                for: "# ",
                hasMarkedText: false,
                showsPlaceholder: false,
                language: .simplifiedChinese
            )
        )
        XCTAssertNil(
            LiveMarkdownNSTextView.emptyDocumentPlaceholder(
                for: "# ",
                hasMarkedText: true,
                showsPlaceholder: true,
                language: .simplifiedChinese
            )
        )

        let zhHeading = LiveMarkdownNSTextView.emptyDocumentPlaceholder(
            for: "# ",
            hasMarkedText: false,
            showsPlaceholder: true,
            language: .simplifiedChinese
        )
        XCTAssertEqual(
            zhHeading,
            LiveMarkdownNSTextView.EmptyDocumentPlaceholder(text: "输入笔记标题…", isHeadingStub: true)
        )

        let jaHeading = LiveMarkdownNSTextView.emptyDocumentPlaceholder(
            for: "# ",
            hasMarkedText: false,
            showsPlaceholder: true,
            language: .japanese
        )
        XCTAssertEqual(
            jaHeading,
            LiveMarkdownNSTextView.EmptyDocumentPlaceholder(text: "ノートのタイトル…", isHeadingStub: true)
        )

        let enHeading = LiveMarkdownNSTextView.emptyDocumentPlaceholder(
            for: "# ",
            hasMarkedText: false,
            showsPlaceholder: true,
            language: .english
        )
        XCTAssertEqual(
            enHeading,
            LiveMarkdownNSTextView.EmptyDocumentPlaceholder(text: "Note title…", isHeadingStub: true)
        )

        let zhEmpty = LiveMarkdownNSTextView.emptyDocumentPlaceholder(
            for: "",
            hasMarkedText: false,
            showsPlaceholder: true,
            language: .simplifiedChinese
        )
        XCTAssertEqual(
            zhEmpty,
            LiveMarkdownNSTextView.EmptyDocumentPlaceholder(text: "输入标题或正文，键入 # 可设标题…", isHeadingStub: false)
        )

        let jaEmpty = LiveMarkdownNSTextView.emptyDocumentPlaceholder(
            for: "",
            hasMarkedText: false,
            showsPlaceholder: true,
            language: .japanese
        )
        XCTAssertEqual(
            jaEmpty,
            LiveMarkdownNSTextView.EmptyDocumentPlaceholder(text: "タイトルを入力するか書き始める（# で見出し）…", isHeadingStub: false)
        )

        let enEmpty = LiveMarkdownNSTextView.emptyDocumentPlaceholder(
            for: "",
            hasMarkedText: false,
            showsPlaceholder: true,
            language: .english
        )
        XCTAssertEqual(
            enEmpty,
            LiveMarkdownNSTextView.EmptyDocumentPlaceholder(text: "Title or start writing…", isHeadingStub: false)
        )

        XCTAssertNil(
            LiveMarkdownNSTextView.emptyDocumentPlaceholder(
                for: "# 测试输入",
                hasMarkedText: false,
                showsPlaceholder: true,
                language: .simplifiedChinese
            )
        )
    }

    @MainActor
    func testRepresentableClaimsFirstResponderFromSearchFieldWhenWindowAttaches() throws {
        var text = "# "
        var requestedFocus: NSRange? = NSRange(location: 2, length: 0)
        var didBeginFocus = false

        let representable = LiveMarkdownNSTextViewRepresentable(
            text: Binding(get: { text }, set: { text = $0 }),
            requestedFocusRange: Binding(get: { requestedFocus }, set: { requestedFocus = $0 }),
            requestedFocusClaimsFirstResponder: true,
            theme: .leafspan,
            fontSize: 15,
            lineSpacing: 5,
            language: .simplifiedChinese,
            currentNoteURL: nil,
            onOpenLink: nil,
            onConfigureTextView: nil,
            onResolveDroppedFileURLs: nil,
            onFocusDidBegin: { didBeginFocus = true }
        )

        let coordinator = representable.makeCoordinator()
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        let textView = LiveMarkdownNSTextView(frame: scrollView.bounds)
        textView.delegate = coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.showsEmptyDocumentPlaceholder = true
        textView.language = .simplifiedChinese
        textView.string = text
        textView.onFocusChanged = { [weak coordinator] focused in
            coordinator?.restyleIfNeeded(textView, isFocusedOverride: focused)
            if focused { coordinator?.parent.onFocusDidBegin?() }
        }
        textView.onDidMoveToWindow = { [weak coordinator, weak textView] in
            guard let coordinator, let textView else { return }
            coordinator.applyPendingFocusOnWindowAttachIfNeeded(in: textView)
        }
        scrollView.documentView = textView
        coordinator.textView = textView
        coordinator.lastNoteURL = nil
        coordinator.applyInitialStyling(textView)

        // Simulate SwiftUI's initial updateNSView before the representable enters a window.
        coordinator.scheduleFocusRequest(requestedFocus!, claimFocus: true, noteURL: nil, in: textView)
        XCTAssertNotNil(coordinator.pendingWindowFocus)
        XCTAssertNil(textView.window)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let container = NSView(frame: window.contentView!.bounds)
        let searchField = NSTextField(frame: NSRect(x: 12, y: 360, width: 180, height: 24))
        container.addSubview(searchField)
        window.contentView = container
        XCTAssertTrue(window.makeFirstResponder(searchField))

        scrollView.frame = NSRect(x: 200, y: 0, width: 440, height: 420)
        container.addSubview(scrollView)

        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertTrue(window.firstResponder === textView)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 2, length: 0))
        XCTAssertTrue(didBeginFocus)
        XCTAssertNil(coordinator.pendingWindowFocus)
        XCTAssertNil(requestedFocus)
    }

    func testSearchMatchLocatorResolvesChineseBodyMatchAndDisambiguatesLongDocument() throws {
        let shortDoc = "# 会议记录\n\n这是一条临时笔记，用于记录今天的待办事项。"
        let shortRange = try XCTUnwrap(
            MarkdownSearchMatchLocator.matchRange(
                in: shortDoc,
                headingPath: nil,
                snippet: "这是一条临时笔记，用于记录",
                query: "临时笔记"
            )
        )
        XCTAssertEqual((shortDoc as NSString).substring(with: shortRange), "临时笔记")

        let filler = String(repeating: "普通正文内容占位段落。\n", count: 80)
        let longDoc = """
        # 概览
        这里也有一个临时笔记，但不是本次命中的段落。
        \(filler)
        ## 归档计划
        目标段落包含关键字：这里是一条临时笔记，需要高亮定位。
        """
        let longRange = try XCTUnwrap(
            MarkdownSearchMatchLocator.matchRange(
                in: longDoc,
                headingPath: "概览 > 归档计划",
                snippet: "…目标段落包含关键字：这里是一条临时笔记，需要高亮定位。…",
                query: "临时笔记"
            )
        )
        let expected = (longDoc as NSString).range(of: "这里是一条临时笔记").location
        let expectedTermLoc = (longDoc as NSString).range(
            of: "临时笔记",
            range: NSRange(location: expected, length: ("这里是一条临时笔记" as NSString).length)
        ).location
        XCTAssertEqual(longRange.location, expectedTermLoc)
        XCTAssertEqual((longDoc as NSString).substring(with: longRange), "临时笔记")
    }

    func testSearchMatchLocatorHandlesSnippetFallbackAndStaleMissingHit() throws {
        let doc = "# Note\n\nAlpha beta gamma\nSecond line with emoji 😀 and token"
        let snippetOnlyRange = try XCTUnwrap(
            MarkdownSearchMatchLocator.matchRange(
                in: doc,
                headingPath: nil,
                snippet: "…Second line with emoji 😀 and token…",
                query: ""
            )
        )
        XCTAssertEqual((doc as NSString).substring(with: snippetOnlyRange), "Second line with emoji 😀 and token")

        let staleRange = MarkdownSearchMatchLocator.matchRange(
            in: doc,
            headingPath: "Missing Heading",
            snippet: "nonexistent excerpt",
            query: "absent_keyword"
        )
        XCTAssertNil(staleRange)

        let note = URL(fileURLWithPath: "/tmp/SearchHit.md")
        let reveal = MarkdownEditorRevealRequest(
            note: note,
            target: .range(snippetOnlyRange),
            keepsMindMapVisible: false
        )
        XCTAssertEqual(
            reveal.selectionRange(in: doc, selectedNote: note, selectedNodeLine: nil),
            snippetOnlyRange
        )
        let liveJump = try XCTUnwrap(
            reveal.liveJumpRequest(in: doc, selectedNote: note, selectedNodeLine: nil, nextSequence: 7)
        )
        XCTAssertEqual(liveJump.utf16Offset, snippetOnlyRange.location)
        XCTAssertEqual(liveJump.length, snippetOnlyRange.length)
        XCTAssertTrue(liveJump.claimFocus)
    }

    @MainActor
    func testRepresentableSelectsAndScrollsLongDocumentToSearchMatchRange() async throws {
        let padding = String(repeating: "普通正文内容段落占行。\n", count: 90)
        let text = "# 标题\n\n\(padding)\n这里是目标临时笔记所在位置。\n"
        let matchRange = try XCTUnwrap(
            MarkdownSearchMatchLocator.matchRange(
                in: text,
                headingPath: nil,
                snippet: "这里是目标临时笔记所在位置",
                query: "临时笔记"
            )
        )
        var requestedFocus: NSRange? = matchRange
        var boundText = text

        let representable = LiveMarkdownNSTextViewRepresentable(
            text: Binding(get: { boundText }, set: { boundText = $0 }),
            requestedFocusRange: Binding(get: { requestedFocus }, set: { requestedFocus = $0 }),
            requestedFocusClaimsFirstResponder: true,
            theme: .leafspan,
            fontSize: 15,
            lineSpacing: 5,
            language: .simplifiedChinese,
            currentNoteURL: URL(fileURLWithPath: "/tmp/LongSearch.md"),
            onOpenLink: nil,
            onConfigureTextView: nil,
            onResolveDroppedFileURLs: nil,
            onFocusDidBegin: nil
        )

        let coordinator = representable.makeCoordinator()
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 220))
        scrollView.hasVerticalScroller = true
        let textView = LiveMarkdownNSTextView(frame: scrollView.bounds)
        textView.delegate = coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 480, height: CGFloat.greatestFiniteMagnitude)
        textView.string = text
        scrollView.documentView = textView

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(scrollView)
        window.layoutIfNeeded()
        coordinator.textView = textView
        coordinator.lastNoteURL = representable.currentNoteURL
        coordinator.applyInitialStyling(textView)

        coordinator.scheduleFocusRequest(
            matchRange,
            claimFocus: true,
            noteURL: representable.currentNoteURL,
            in: textView
        )
        try await Task.sleep(for: .milliseconds(80))

        XCTAssertTrue(window.firstResponder === textView)
        XCTAssertEqual(textView.selectedRange(), matchRange)
        XCTAssertGreaterThan(scrollView.contentView.bounds.minY, 0)
        XCTAssertNil(requestedFocus)
    }

    @MainActor
    func testAnonymousDraftSwitchCancelsStaleFocusAndIsolatesDocumentIdentity() async throws {
        var requestedFocus: NSRange? = NSRange(location: 2, length: 0)
        var boundText = "# Draft 1"

        let draft1Representable = LiveMarkdownNSTextViewRepresentable(
            text: Binding(get: { boundText }, set: { boundText = $0 }),
            requestedFocusRange: Binding(get: { requestedFocus }, set: { requestedFocus = $0 }),
            requestedFocusClaimsFirstResponder: true,
            theme: .leafspan,
            fontSize: 15,
            lineSpacing: 5,
            language: .simplifiedChinese,
            currentNoteURL: nil,
            documentIdentity: "draft:first",
            onOpenLink: nil,
            onConfigureTextView: nil,
            onResolveDroppedFileURLs: nil,
            onFocusDidBegin: nil
        )
        let coordinator = draft1Representable.makeCoordinator()
        let textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
        textView.string = "# Draft 1"
        coordinator.textView = textView
        coordinator.lastNoteURL = nil
        coordinator.lastDocumentIdentity = "draft:first"

        // Schedule focus for draft:first while detached from window.
        coordinator.scheduleFocusRequest(
            NSRange(location: 2, length: 0),
            claimFocus: true,
            noteURL: nil,
            documentIdentity: "draft:first",
            in: textView
        )
        XCTAssertEqual(coordinator.pendingWindowFocus?.documentIdentity, "draft:first")

        // Switch to a second anonymous draft (currentNoteURL stays nil, only documentIdentity changes).
        let draft2Representable = LiveMarkdownNSTextViewRepresentable(
            text: Binding(get: { boundText }, set: { boundText = $0 }),
            requestedFocusRange: Binding(get: { requestedFocus }, set: { requestedFocus = $0 }),
            requestedFocusClaimsFirstResponder: true,
            theme: .leafspan,
            fontSize: 15,
            lineSpacing: 5,
            language: .simplifiedChinese,
            currentNoteURL: nil,
            documentIdentity: "draft:second",
            onOpenLink: nil,
            onConfigureTextView: nil,
            onResolveDroppedFileURLs: nil,
            onFocusDidBegin: nil
        )
        coordinator.parent = draft2Representable

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let searchField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        window.contentView?.addSubview(searchField)
        window.contentView?.addSubview(textView)
        window.makeFirstResponder(searchField)

        // Stale pending focus from draft:first must NOT steal focus after switching to draft:second.
        coordinator.applyPendingFocusOnWindowAttachIfNeeded(in: textView)
        XCTAssertFalse(window.firstResponder === textView)

        // Deferred inline segment focus must also reject anonymous-draft identity mismatches when URL is nil.
        XCTAssertFalse(
            LiveMarkdownInlineNSTextViewRepresentable.Coordinator.shouldApplyDeferredSegmentFocus(
                scheduledSequence: 7,
                currentSequence: 7,
                scheduledNoteURL: nil,
                currentNoteURL: nil,
                scheduledDocumentIdentity: "draft:first",
                currentDocumentIdentity: "draft:second"
            )
        )
        XCTAssertTrue(
            LiveMarkdownInlineNSTextViewRepresentable.Coordinator.shouldApplyDeferredSegmentFocus(
                scheduledSequence: 7,
                currentSequence: 7,
                scheduledNoteURL: nil,
                currentNoteURL: nil,
                scheduledDocumentIdentity: "draft:second",
                currentDocumentIdentity: "draft:second"
            )
        )
    }

    @MainActor
    func testNewAnonymousDraftStealsFocusFromSearchFieldOnWindowAttach() async throws {
        var requestedFocus: NSRange? = NSRange(location: 2, length: 0)
        var boundText = "# "

        let representable = LiveMarkdownNSTextViewRepresentable(
            text: Binding(get: { boundText }, set: { boundText = $0 }),
            requestedFocusRange: Binding(get: { requestedFocus }, set: { requestedFocus = $0 }),
            requestedFocusClaimsFirstResponder: true,
            theme: .leafspan,
            fontSize: 15,
            lineSpacing: 5,
            language: .simplifiedChinese,
            currentNoteURL: nil,
            documentIdentity: "draft:new-note",
            onOpenLink: nil,
            onConfigureTextView: nil,
            onResolveDroppedFileURLs: nil,
            onFocusDidBegin: nil
        )
        let coordinator = representable.makeCoordinator()
        let textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
        textView.isEditable = true
        textView.isSelectable = true
        textView.string = "# "
        textView.showsEmptyDocumentPlaceholder = true
        coordinator.textView = textView
        coordinator.lastDocumentIdentity = "draft:new-note"

        coordinator.scheduleFocusRequest(
            NSRange(location: 2, length: 0),
            claimFocus: true,
            noteURL: nil,
            documentIdentity: "draft:new-note",
            in: textView
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let searchField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        window.contentView?.addSubview(searchField)
        window.contentView?.addSubview(textView)
        window.makeFirstResponder(searchField)

        coordinator.applyPendingFocusOnWindowAttachIfNeeded(in: textView)
        try await Task.sleep(for: .milliseconds(60))

        XCTAssertTrue(window.firstResponder === textView)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 2, length: 0))
        XCTAssertNil(requestedFocus)
    }

    @MainActor
    func testSupersededFocusRequestDoesNotStealFocusFromNewerNonClaimingRequest() async throws {
        var requestedFocus: NSRange? = NSRange(location: 5, length: 3)
        var boundText = "# Hello world"

        let representable = LiveMarkdownNSTextViewRepresentable(
            text: Binding(get: { boundText }, set: { boundText = $0 }),
            requestedFocusRange: Binding(get: { requestedFocus }, set: { requestedFocus = $0 }),
            requestedFocusClaimsFirstResponder: false,
            theme: .leafspan,
            fontSize: 15,
            lineSpacing: 5,
            language: .english,
            currentNoteURL: nil,
            documentIdentity: "draft:find-race",
            onOpenLink: nil,
            onConfigureTextView: nil,
            onResolveDroppedFileURLs: nil,
            onFocusDidBegin: nil
        )
        let coordinator = representable.makeCoordinator()
        let textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
        textView.isEditable = true
        textView.isSelectable = true
        textView.string = boundText
        coordinator.textView = textView
        coordinator.lastDocumentIdentity = "draft:find-race"

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let findField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        window.contentView?.addSubview(findField)
        window.contentView?.addSubview(textView)

        // First schedule a focus-claiming request, then immediately supersede it with a non-claiming find jump.
        coordinator.scheduleFocusRequest(
            NSRange(location: 2, length: 0),
            claimFocus: true,
            noteURL: nil,
            documentIdentity: "draft:find-race",
            in: textView
        )
        window.makeFirstResponder(findField)
        coordinator.scheduleFocusRequest(
            NSRange(location: 5, length: 3),
            claimFocus: false,
            noteURL: nil,
            documentIdentity: "draft:find-race",
            in: textView
        )

        try await Task.sleep(for: .milliseconds(60))

        XCTAssertFalse(window.firstResponder === textView)
        XCTAssertTrue(window.firstResponder === findField || window.firstResponder === findField.currentEditor())
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 5, length: 3))
        XCTAssertNil(requestedFocus)
    }

    func testJumpRequestIdentityMatchingRejectsAnonymousDraftNilURLCollision() {
        let draft1Jump = LiveMarkdownJumpRequest(
            utf16Offset: 12,
            length: 0,
            claimFocus: true,
            noteURL: nil,
            documentIdentity: "draft:first",
            sequence: 1
        )
        XCTAssertTrue(draft1Jump.matchesTarget(noteURL: nil, documentIdentity: "draft:first"))
        XCTAssertFalse(draft1Jump.matchesTarget(noteURL: nil, documentIdentity: "draft:second"))
        XCTAssertTrue(draft1Jump.shouldPreserveAcrossIdentityChange(noteURL: nil, documentIdentity: "draft:first"))
        XCTAssertFalse(draft1Jump.shouldPreserveAcrossIdentityChange(noteURL: nil, documentIdentity: "draft:second"))

        // Legacy unscoped request (both noteURL and documentIdentity nil) must never preserve across draft switches.
        let unscopedJump = LiveMarkdownJumpRequest(utf16Offset: 4, sequence: 2)
        XCTAssertTrue(unscopedJump.matchesTarget(noteURL: nil, documentIdentity: "draft:second"))
        XCTAssertFalse(unscopedJump.shouldPreserveAcrossIdentityChange(noteURL: nil, documentIdentity: "draft:second"))

        let fileA = URL(fileURLWithPath: "/tmp/a.md")
        let fileB = URL(fileURLWithPath: "/tmp/b.md")
        let fileAJump = LiveMarkdownJumpRequest(utf16Offset: 8, noteURL: fileA, sequence: 3)
        XCTAssertTrue(fileAJump.shouldPreserveAcrossIdentityChange(noteURL: fileA, documentIdentity: fileA.path))
        XCTAssertFalse(fileAJump.shouldPreserveAcrossIdentityChange(noteURL: fileB, documentIdentity: fileB.path))
    }

    @MainActor
    func testWindowAttachFocusReclaimDoesNotStealFocusWhenSupersededByNewerRequest() async throws {
        let sameRange = NSRange(location: 2, length: 5)
        var requestedFocus: NSRange? = sameRange
        var boundText = "# Hello world"

        let representable = LiveMarkdownNSTextViewRepresentable(
            text: Binding(get: { boundText }, set: { boundText = $0 }),
            requestedFocusRange: Binding(get: { requestedFocus }, set: { requestedFocus = $0 }),
            requestedFocusClaimsFirstResponder: false,
            theme: .leafspan,
            fontSize: 15,
            lineSpacing: 5,
            language: .english,
            currentNoteURL: nil,
            documentIdentity: "draft:window-attach-race",
            onOpenLink: nil,
            onConfigureTextView: nil,
            onResolveDroppedFileURLs: nil,
            onFocusDidBegin: nil
        )
        let coordinator = representable.makeCoordinator()
        let textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
        textView.isEditable = true
        textView.isSelectable = true
        textView.string = boundText
        coordinator.textView = textView
        coordinator.lastDocumentIdentity = "draft:window-attach-race"

        // Schedule a focus-claiming request while detached from any window.
        coordinator.scheduleFocusRequest(
            sameRange,
            claimFocus: true,
            noteURL: nil,
            documentIdentity: "draft:window-attach-race",
            in: textView
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let findField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        window.contentView?.addSubview(findField)
        window.contentView?.addSubview(textView)

        // Window attach queues an async focus reclaim; immediately supersede it with a non-claiming request for the same range.
        coordinator.applyPendingFocusOnWindowAttachIfNeeded(in: textView)
        window.makeFirstResponder(findField)
        coordinator.scheduleFocusRequest(
            sameRange,
            claimFocus: false,
            noteURL: nil,
            documentIdentity: "draft:window-attach-race",
            in: textView
        )

        try await Task.sleep(for: .milliseconds(60))

        XCTAssertFalse(window.firstResponder === textView)
        XCTAssertTrue(window.firstResponder === findField || window.firstResponder === findField.currentEditor())
        XCTAssertEqual(textView.selectedRange(), sameRange)
        XCTAssertNil(requestedFocus)
    }

    @MainActor
    func testInvalidatePendingFocusBlocksStaleAsyncCallbackAcrossABANoteSwitch() async throws {
        let noteA = URL(fileURLWithPath: "/tmp/aba-note-a.md")
        var requestedFocus: NSRange? = NSRange(location: 4, length: 0)
        var boundText = "# Note A body"

        let representable = LiveMarkdownNSTextViewRepresentable(
            text: Binding(get: { boundText }, set: { boundText = $0 }),
            requestedFocusRange: Binding(get: { requestedFocus }, set: { requestedFocus = $0 }),
            requestedFocusClaimsFirstResponder: true,
            theme: .leafspan,
            fontSize: 15,
            lineSpacing: 5,
            language: .english,
            currentNoteURL: noteA,
            documentIdentity: noteA.path,
            onOpenLink: nil,
            onConfigureTextView: nil,
            onResolveDroppedFileURLs: nil,
            onFocusDidBegin: nil
        )
        let coordinator = representable.makeCoordinator()
        let textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
        textView.isEditable = true
        textView.isSelectable = true
        textView.string = boundText
        coordinator.textView = textView
        coordinator.lastNoteURL = noteA
        coordinator.lastDocumentIdentity = noteA.path

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let findField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        window.contentView?.addSubview(findField)
        window.contentView?.addSubview(textView)

        coordinator.scheduleFocusRequest(
            NSRange(location: 4, length: 0),
            claimFocus: true,
            noteURL: noteA,
            documentIdentity: noteA.path,
            in: textView
        )
        // Simulate rapid A -> B -> A switch invalidating pending focus while parent ends back on noteA.
        coordinator.invalidatePendingFocus()
        window.makeFirstResponder(findField)

        try await Task.sleep(for: .milliseconds(60))

        XCTAssertFalse(window.firstResponder === textView)
        XCTAssertTrue(window.firstResponder === findField || window.firstResponder === findField.currentEditor())
        XCTAssertEqual(requestedFocus, NSRange(location: 4, length: 0))
    }

    func testDeferredSegmentFocusRejectsStaleCallbackAcrossABANoteSwitchGeneration() {
        let noteA = URL(fileURLWithPath: "/tmp/aba-seg-a.md")
        XCTAssertTrue(
            LiveMarkdownInlineNSTextViewRepresentable.Coordinator.shouldApplyDeferredSegmentFocus(
                scheduledSequence: 3,
                currentSequence: 3,
                scheduledNoteURL: noteA,
                currentNoteURL: noteA,
                scheduledDocumentIdentity: noteA.path,
                currentDocumentIdentity: noteA.path,
                scheduledNoteSwitchGeneration: 1,
                currentNoteSwitchGeneration: 1
            )
        )
        XCTAssertFalse(
            LiveMarkdownInlineNSTextViewRepresentable.Coordinator.shouldApplyDeferredSegmentFocus(
                scheduledSequence: 3,
                currentSequence: 3,
                scheduledNoteURL: noteA,
                currentNoteURL: noteA,
                scheduledDocumentIdentity: noteA.path,
                currentDocumentIdentity: noteA.path,
                scheduledNoteSwitchGeneration: 1,
                currentNoteSwitchGeneration: 2
            )
        )
    }

    func testMarkdownEditorRevealRequestPropagatesNoteURLAndDocumentIdentity() {
        let noteURL = URL(fileURLWithPath: "/tmp/reveal-target.md")
        let request = MarkdownEditorRevealRequest(
            note: noteURL,
            target: .range(NSRange(location: 2, length: 5)),
            keepsMindMapVisible: false
        )
        let jump = request.liveJumpRequest(
            in: "# Title\nBody text",
            selectedNote: noteURL,
            selectedNodeLine: nil,
            documentIdentity: noteURL.standardizedFileURL.path,
            nextSequence: 7
        )
        XCTAssertNotNil(jump)
        XCTAssertEqual(jump?.noteURL, noteURL.standardizedFileURL)
        XCTAssertEqual(jump?.documentIdentity, noteURL.standardizedFileURL.path)
        XCTAssertTrue(jump?.matchesTarget(noteURL: noteURL, documentIdentity: noteURL.standardizedFileURL.path) == true)
        XCTAssertFalse(jump?.matchesTarget(noteURL: nil, documentIdentity: "draft:new-anonymous") == true)
        XCTAssertFalse(jump?.matchesTarget(noteURL: URL(fileURLWithPath: "/tmp/other.md"), documentIdentity: "/tmp/other.md") == true)
    }

    func testFindJumpRequestPropagatesNoteURLAndDocumentIdentity() {
        let noteURL = URL(fileURLWithPath: "/tmp/find-target.md")
        let req = LiveMarkdownTextEditor.makeFindJumpRequest(
            match: NSRange(location: 4, length: 6),
            sequence: 9,
            noteURL: noteURL,
            documentIdentity: noteURL.standardizedFileURL.path
        )
        XCTAssertEqual(req.noteURL, noteURL.standardizedFileURL)
        XCTAssertEqual(req.documentIdentity, noteURL.standardizedFileURL.path)
        XCTAssertFalse(req.claimFocus)
        XCTAssertTrue(req.matchesTarget(noteURL: noteURL, documentIdentity: noteURL.standardizedFileURL.path))
        XCTAssertFalse(req.matchesTarget(noteURL: URL(fileURLWithPath: "/tmp/other.md"), documentIdentity: "/tmp/other.md"))
        XCTAssertFalse(req.matchesTarget(noteURL: nil, documentIdentity: "draft:anon"))

        let anonReq = LiveMarkdownTextEditor.makeFindJumpRequest(
            match: NSRange(location: 0, length: 3),
            sequence: 10,
            noteURL: nil,
            documentIdentity: "draft:anon-1"
        )
        XCTAssertNil(anonReq.noteURL)
        XCTAssertEqual(anonReq.documentIdentity, "draft:anon-1")
        XCTAssertTrue(anonReq.matchesTarget(noteURL: nil, documentIdentity: "draft:anon-1"))
        XCTAssertFalse(anonReq.matchesTarget(noteURL: nil, documentIdentity: "draft:anon-2"))
    }

    @MainActor
    func testScrollJumpGuardRejectsStaleCrossNoteABASupersededAndDisappearedTokens() {
        let guardState = LiveMarkdownScrollJumpGuard()
        let noteA = "/tmp/note-a.md"
        let noteB = "/tmp/note-b.md"

        let tokenA1 = guardState.issueToken(for: noteA)
        XCTAssertTrue(guardState.isValid(token: tokenA1, documentIdentity: noteA))
        XCTAssertFalse(guardState.isValid(token: tokenA1, documentIdentity: noteB))

        // Superseding jump on the same note invalidates the prior token.
        let tokenA2 = guardState.issueToken(for: noteA)
        XCTAssertFalse(guardState.isValid(token: tokenA1, documentIdentity: noteA))
        XCTAssertTrue(guardState.isValid(token: tokenA2, documentIdentity: noteA))

        // Switching to note B and back to note A (ABA) invalidates tokenA2.
        guardState.updateDocumentIdentity(noteB)
        XCTAssertFalse(guardState.isValid(token: tokenA2, documentIdentity: noteA))
        guardState.updateDocumentIdentity(noteA)
        XCTAssertFalse(guardState.isValid(token: tokenA2, documentIdentity: noteA))

        // Issuing a new token after returning works until invalidated on disappear.
        let tokenA3 = guardState.issueToken(for: noteA)
        XCTAssertTrue(guardState.isValid(token: tokenA3, documentIdentity: noteA))
        guardState.invalidate()
        XCTAssertFalse(guardState.isValid(token: tokenA3, documentIdentity: noteA))
    }

    @MainActor
    func testDeferredSegmentFocusRejectsDetachedWindowAndDismantleInvalidatesFocusGeneration() {
        let noteURL = URL(fileURLWithPath: "/tmp/note-a.md")
        XCTAssertTrue(
            LiveMarkdownInlineNSTextViewRepresentable.Coordinator.shouldApplyDeferredSegmentFocus(
                scheduledSequence: 3,
                currentSequence: 3,
                scheduledNoteURL: noteURL,
                currentNoteURL: noteURL,
                scheduledDocumentIdentity: noteURL.path,
                currentDocumentIdentity: noteURL.path,
                scheduledNoteSwitchGeneration: 1,
                currentNoteSwitchGeneration: 1,
                isAttachedToWindow: true
            )
        )
        XCTAssertFalse(
            LiveMarkdownInlineNSTextViewRepresentable.Coordinator.shouldApplyDeferredSegmentFocus(
                scheduledSequence: 3,
                currentSequence: 3,
                scheduledNoteURL: noteURL,
                currentNoteURL: noteURL,
                scheduledDocumentIdentity: noteURL.path,
                currentDocumentIdentity: noteURL.path,
                scheduledNoteSwitchGeneration: 1,
                currentNoteSwitchGeneration: 1,
                isAttachedToWindow: false
            )
        )

        var text = "hello"
        let inlineRep = LiveMarkdownInlineNSTextViewRepresentable(
            text: .init(get: { text }, set: { text = $0 }),
            theme: .paper,
            fontSize: 15,
            lineSpacing: 1.4,
            language: .english,
            externalReferenceDefinitions: [:],
            currentNoteURL: noteURL,
            documentIdentity: noteURL.path,
            onOpenLink: nil
        )
        let inlineCoord = inlineRep.makeCoordinator()
        let initialGen = inlineCoord.noteSwitchGeneration
        LiveMarkdownInlineNSTextViewRepresentable.dismantleNSView(LiveMarkdownNSTextView(), coordinator: inlineCoord)
        XCTAssertNotEqual(inlineCoord.noteSwitchGeneration, initialGen)

        var focusRange: NSRange? = NSRange(location: 0, length: 2)
        let rep = LiveMarkdownNSTextViewRepresentable(
            text: .init(get: { text }, set: { text = $0 }),
            requestedFocusRange: .init(get: { focusRange }, set: { focusRange = $0 }),
            theme: .paper,
            fontSize: 15,
            lineSpacing: 1.4,
            language: .english,
            currentNoteURL: noteURL,
            documentIdentity: noteURL.path,
            onOpenLink: nil,
            onConfigureTextView: nil
        )
        let coord = rep.makeCoordinator()
        let tv = LiveMarkdownNSTextView()
        tv.string = text
        coord.scheduleFocusRequest(
            NSRange(location: 0, length: 2),
            claimFocus: true,
            noteURL: noteURL,
            documentIdentity: noteURL.path,
            in: tv
        )
        XCTAssertNotNil(coord.pendingWindowFocus)
        LiveMarkdownNSTextViewRepresentable.dismantleNSView(NSScrollView(), coordinator: coord)
        XCTAssertNil(coord.pendingWindowFocus)
    }

    func testSegmentedJumpRejectsStaleSegmentsFromPreviousDocumentIdentity() {
        XCTAssertFalse(
            LiveMarkdownTextEditor.shouldApplySegmentedJump(
                segmentsDocumentIdentity: "/tmp/note-a.md",
                currentDocumentIdentity: "/tmp/note-b.md"
            )
        )
        XCTAssertFalse(
            LiveMarkdownTextEditor.shouldApplySegmentedJump(
                segmentsDocumentIdentity: "",
                currentDocumentIdentity: "draft:new-note-1"
            )
        )
        XCTAssertTrue(
            LiveMarkdownTextEditor.shouldApplySegmentedJump(
                segmentsDocumentIdentity: "/tmp/note-b.md",
                currentDocumentIdentity: "/tmp/note-b.md"
            )
        )
    }

    func testResolveSegmentedJumpTargetDoesNotConsumeOnEmptyOrStaleSegments() {
        let noteURL = URL(fileURLWithPath: "/tmp/note-b.md")
        let req = LiveMarkdownJumpRequest(
            utf16Offset: 4,
            length: 2,
            claimFocus: false,
            noteURL: noteURL,
            documentIdentity: noteURL.path,
            sequence: 7
        )
        let text = "Hello world"
        let segments = [MacLiveDocumentSegment.text(id: "text-0", range: NSRange(location: 0, length: text.utf16.count), content: text)]

        // Empty segments must return nil so lastHandledJumpSequence is not prematurely advanced.
        XCTAssertNil(
            LiveMarkdownTextEditor.resolveSegmentedJumpTarget(
                req,
                segments: [],
                segmentsDocumentIdentity: noteURL.path,
                currentNoteURL: noteURL,
                currentDocumentIdentity: noteURL.path
            )
        )
        // Stale segments from a previous documentIdentity must return nil.
        XCTAssertNil(
            LiveMarkdownTextEditor.resolveSegmentedJumpTarget(
                req,
                segments: segments,
                segmentsDocumentIdentity: "/tmp/note-a.md",
                currentNoteURL: noteURL,
                currentDocumentIdentity: noteURL.path
            )
        )
        // Matching identity and non-empty segments resolve the target.
        let resolved = LiveMarkdownTextEditor.resolveSegmentedJumpTarget(
            req,
            segments: segments,
            segmentsDocumentIdentity: noteURL.path,
            currentNoteURL: noteURL,
            currentDocumentIdentity: noteURL.path
        )
        XCTAssertNotNil(resolved)
        XCTAssertEqual(resolved?.localOffset, 4)
    }

    func testResolveSegmentedJumpTargetRetriesAfterSameIdentitySegmentsRefresh() {
        let noteURL = URL(fileURLWithPath: "/tmp/note-refresh.md")
        let targetOffset = 32
        let req = LiveMarkdownJumpRequest(
            utf16Offset: targetOffset,
            length: 4,
            claimFocus: false,
            noteURL: noteURL,
            documentIdentity: noteURL.path,
            sequence: 11
        )
        // Before refresh on the same documentIdentity, empty segments return nil so sequence stays unconsumed.
        XCTAssertNil(
            LiveMarkdownTextEditor.resolveSegmentedJumpTarget(
                req,
                segments: [],
                segmentsDocumentIdentity: noteURL.path,
                currentNoteURL: noteURL,
                currentDocumentIdentity: noteURL.path
            )
        )
        let fullText = "Short header\n\nParagraph with a target word further down in the document."
        let fullSegments = [MacLiveDocumentSegment.text(id: "text-0", range: NSRange(location: 0, length: fullText.utf16.count), content: fullText)]
        // Once cachedSegments refreshes on the same identity, the pending request resolves cleanly.
        let afterRefresh = LiveMarkdownTextEditor.resolveSegmentedJumpTarget(
            req,
            segments: fullSegments,
            segmentsDocumentIdentity: noteURL.path,
            currentNoteURL: noteURL,
            currentDocumentIdentity: noteURL.path
        )
        XCTAssertEqual(afterRefresh?.localOffset, targetOffset)
    }

    func testShouldApplyPlainTextJumpRetriesWhenSwitchingFromSegmentedToPlainTextMode() {
        let noteURL = URL(fileURLWithPath: "/tmp/note-mode-switch.md")
        let req = LiveMarkdownJumpRequest(
            utf16Offset: 18,
            length: 5,
            claimFocus: false,
            noteURL: noteURL,
            documentIdentity: noteURL.path,
            sequence: 21
        )
        // Still in segmented mode -> must not apply plain-text jump yet.
        XCTAssertFalse(
            LiveMarkdownTextEditor.shouldApplyPlainTextJump(
                req,
                isPlainTextMode: false,
                lastHandledSequence: 0,
                currentNoteURL: noteURL,
                currentDocumentIdentity: noteURL.path
            )
        )
        // Transitioned to plain-text mode on matching identity -> applies.
        XCTAssertTrue(
            LiveMarkdownTextEditor.shouldApplyPlainTextJump(
                req,
                isPlainTextMode: true,
                lastHandledSequence: 0,
                currentNoteURL: noteURL,
                currentDocumentIdentity: noteURL.path
            )
        )
        // Already consumed -> must not re-apply.
        XCTAssertFalse(
            LiveMarkdownTextEditor.shouldApplyPlainTextJump(
                req,
                isPlainTextMode: true,
                lastHandledSequence: 21,
                currentNoteURL: noteURL,
                currentDocumentIdentity: noteURL.path
            )
        )
        // Mismatched documentIdentity -> rejected.
        XCTAssertFalse(
            LiveMarkdownTextEditor.shouldApplyPlainTextJump(
                req,
                isPlainTextMode: true,
                lastHandledSequence: 0,
                currentNoteURL: noteURL,
                currentDocumentIdentity: "/tmp/other-note.md"
            )
        )
    }

    @MainActor
    func testInlineSegmentCoordinatorRecoversPendingFocusOnWindowAttachAndInvalidatesOnDismantle() {
        let noteURL = URL(fileURLWithPath: "/tmp/inline-window-attach.md")
        var text = "Hello inline world"
        let binding = Binding(get: { text }, set: { text = $0 })
        let representable = LiveMarkdownInlineNSTextViewRepresentable(
            text: binding,
            theme: .paper,
            fontSize: 15,
            lineSpacing: 4,
            language: .english,
            externalReferenceDefinitions: [:],
            currentNoteURL: noteURL,
            documentIdentity: noteURL.path,
            onOpenLink: nil
        )
        let coord = representable.makeCoordinator()
        let detachedTV = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        detachedTV.string = text
        let focus = LiveMarkdownSegmentFocus(
            stableID: "mac-text-seg-0",
            localOffset: 6,
            length: 6,
            claimFocus: false,
            sequence: 1
        )
        coord.applyPendingFocusIfNeeded(focus, in: detachedTV)
        XCTAssertEqual(coord.pendingWindowFocus?.focus.sequence, 1)

        // Calling window-attach handler while still detached must preserve pendingWindowFocus.
        coord.applyPendingFocusOnWindowAttachIfNeeded(in: detachedTV)
        XCTAssertEqual(coord.pendingWindowFocus?.focus.sequence, 1)

        // Dismantle clears pendingWindowFocus and bumps noteSwitchGeneration.
        let genBeforeDismantle = coord.noteSwitchGeneration
        LiveMarkdownInlineNSTextViewRepresentable.dismantleNSView(detachedTV, coordinator: coord)
        XCTAssertNil(coord.pendingWindowFocus)
        XCTAssertNotEqual(coord.noteSwitchGeneration, genBeforeDismantle)

        // When attached to a window, applyPendingFocusOnWindowAttachIfNeeded applies selection and clears pending state.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let attachedTV = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        attachedTV.string = text
        window.contentView?.addSubview(attachedTV)
        let focus2 = LiveMarkdownSegmentFocus(
            stableID: "mac-text-seg-0",
            localOffset: 6,
            length: 6,
            claimFocus: false,
            sequence: 2
        )
        coord.applyPendingFocusIfNeeded(focus2, in: attachedTV)
        XCTAssertEqual(coord.pendingWindowFocus?.focus.sequence, 2)
        coord.applyPendingFocusOnWindowAttachIfNeeded(in: attachedTV)
        XCTAssertNil(coord.pendingWindowFocus)
        XCTAssertEqual(attachedTV.selectedRange(), NSRange(location: 6, length: 6))
    }

    @MainActor
    func testInlineSegmentCoordinatorReclaimsFirstResponderAfterWindowAttachUnlessInvalidated() {
        let noteURL = URL(fileURLWithPath: "/tmp/inline-window-reclaim.md")
        var text = "Hello reclaim world"
        let binding = Binding(get: { text }, set: { text = $0 })
        let representable = LiveMarkdownInlineNSTextViewRepresentable(
            text: binding,
            theme: .paper,
            fontSize: 15,
            lineSpacing: 4,
            language: .english,
            externalReferenceDefinitions: [:],
            currentNoteURL: noteURL,
            documentIdentity: noteURL.path,
            onOpenLink: nil
        )
        let coord = representable.makeCoordinator()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let attachedTV = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        attachedTV.string = text
        let competingField = NSTextField(frame: NSRect(x: 0, y: 140, width: 200, height: 24))
        window.contentView?.addSubview(attachedTV)
        window.contentView?.addSubview(competingField)

        // Scenario 1: claimFocus == true reclaims firstResponder on next main-queue turn if stolen during attach.
        let focus = LiveMarkdownSegmentFocus(
            stableID: "mac-text-seg-0",
            localOffset: 6,
            length: 0,
            claimFocus: true,
            sequence: 1
        )
        coord.applyPendingFocusIfNeeded(focus, in: attachedTV)
        coord.applyPendingFocusOnWindowAttachIfNeeded(in: attachedTV)
        window.makeFirstResponder(competingField)
        XCTAssertTrue(window.firstResponder !== attachedTV)

        let reclaimExp = expectation(description: "reclaims first responder on next main turn")
        DispatchQueue.main.async { reclaimExp.fulfill() }
        wait(for: [reclaimExp], timeout: 1.0)
        XCTAssertTrue(window.firstResponder === attachedTV)
        XCTAssertEqual(attachedTV.selectedRange(), NSRange(location: 6, length: 0))

        // Scenario 2: if invalidated (note switch / dismantle) before next main turn, must NOT steal focus back.
        let focus2 = LiveMarkdownSegmentFocus(
            stableID: "mac-text-seg-0",
            localOffset: 0,
            length: 0,
            claimFocus: true,
            sequence: 2
        )
        coord.applyPendingFocusIfNeeded(focus2, in: attachedTV)
        coord.applyPendingFocusOnWindowAttachIfNeeded(in: attachedTV)
        window.makeFirstResponder(competingField)
        coord.invalidatePendingFocus()

        let skipExp = expectation(description: "invalidated reclaim does not steal focus")
        DispatchQueue.main.async { skipExp.fulfill() }
        wait(for: [skipExp], timeout: 1.0)
        XCTAssertTrue(window.firstResponder !== attachedTV)
    }

    func testFindJumpRequestPlainTextFallbackUsesFindSequenceAndMatchesIdentity() {
        let noteURL = URL(fileURLWithPath: "/tmp/note-find-mode-switch.md")
        let req = LiveMarkdownTextEditor.makeFindJumpRequest(
            match: NSRange(location: 12, length: 4),
            sequence: 7,
            noteURL: noteURL,
            documentIdentity: noteURL.path
        )
        XCTAssertFalse(req.claimFocus)
        XCTAssertFalse(
            LiveMarkdownTextEditor.shouldApplyPlainTextJump(
                req,
                isPlainTextMode: false,
                lastHandledSequence: 0,
                currentNoteURL: noteURL,
                currentDocumentIdentity: noteURL.path
            )
        )
        XCTAssertTrue(
            LiveMarkdownTextEditor.shouldApplyPlainTextJump(
                req,
                isPlainTextMode: true,
                lastHandledSequence: 6,
                currentNoteURL: noteURL,
                currentDocumentIdentity: noteURL.path
            )
        )
        XCTAssertFalse(
            LiveMarkdownTextEditor.shouldApplyPlainTextJump(
                req,
                isPlainTextMode: true,
                lastHandledSequence: 7,
                currentNoteURL: noteURL,
                currentDocumentIdentity: noteURL.path
            )
        )
    }

    @MainActor
    func testClassicSourceFocusControllerClaimsFocusReclaimsAndRespectsInvalidation() {
        let controller = ClassicSourceFocusController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let searchField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        let detachedTV = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
        detachedTV.isEditable = true
        detachedTV.isSelectable = true
        detachedTV.string = "# "
        window.contentView?.addSubview(searchField)
        window.makeFirstResponder(searchField)

        let draftIdentity = "draft:classic-new-note-1"
        let req1 = LiveMarkdownJumpRequest(
            utf16Offset: 2,
            length: 0,
            claimFocus: true,
            noteURL: nil,
            documentIdentity: draftIdentity,
            sequence: 1
        )
        // Detached textView must not consume the sequence so probe attach can apply it.
        controller.attach(detachedTV)
        XCTAssertFalse(controller.applyJumpRequestIfNeeded(req1, currentNoteURL: nil, currentDocumentIdentity: draftIdentity))
        XCTAssertEqual(controller.lastHandledJumpSequence, 0)

        // Mismatched document identity must be rejected even when attached.
        window.contentView?.addSubview(detachedTV)
        XCTAssertFalse(controller.applyJumpRequestIfNeeded(req1, currentNoteURL: nil, currentDocumentIdentity: "draft:other"))
        XCTAssertEqual(controller.lastHandledJumpSequence, 0)

        // Matching identity on attached textView claims focus, places caret at end, and reclaims if stolen on same turn.
        XCTAssertTrue(controller.applyJumpRequestIfNeeded(req1, currentNoteURL: nil, currentDocumentIdentity: draftIdentity))
        XCTAssertEqual(controller.lastHandledJumpSequence, 1)
        XCTAssertEqual(detachedTV.selectedRange(), NSRange(location: 2, length: 0))

        window.makeFirstResponder(searchField)
        let reclaimExp = expectation(description: "classic deferred reclaim restores primary editor focus")
        DispatchQueue.main.async { reclaimExp.fulfill() }
        wait(for: [reclaimExp], timeout: 1.0)
        XCTAssertTrue(window.firstResponder === detachedTV)
        XCTAssertEqual(detachedTV.selectedRange(), NSRange(location: 2, length: 0))

        // Invalidated / switched document identity must NOT steal focus back on deferred turn.
        let req2 = LiveMarkdownJumpRequest(
            utf16Offset: 0,
            length: 0,
            claimFocus: true,
            noteURL: nil,
            documentIdentity: draftIdentity,
            sequence: 2
        )
        XCTAssertTrue(controller.applyJumpRequestIfNeeded(req2, currentNoteURL: nil, currentDocumentIdentity: draftIdentity))
        window.makeFirstResponder(searchField)
        controller.updateDocumentIdentity("draft:switched-note-2")

        let skipExp = expectation(description: "stale classic reclaim does not steal focus after identity switch")
        DispatchQueue.main.async { skipExp.fulfill() }
        wait(for: [skipExp], timeout: 1.0)
        XCTAssertTrue(window.firstResponder !== detachedTV)
    }

    @MainActor
    func testEditorTextViewProbeReResolvesOnWindowAttachAndAppliesPendingClassicJump() {
        let controller = ClassicSourceFocusController()
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 260))
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 220))
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 220))
        textView.isEditable = true
        textView.isSelectable = true
        textView.string = "Hello Leafspan Classic Source"
        scrollView.documentView = textView
        let probe = EditorTextViewProbe.ProbeNSView(frame: .zero)
        let draftIdentity = "draft:classic-probe-attach"
        let req = LiveMarkdownJumpRequest(
            utf16Offset: 6,
            length: 8,
            claimFocus: true,
            noteURL: nil,
            documentIdentity: draftIdentity,
            sequence: 1
        )
        var resolveCount = 0
        probe.onResolve = { tv, _ in
            resolveCount += 1
            controller.attach(tv)
            _ = controller.applyJumpRequestIfNeeded(
                req,
                currentNoteURL: nil,
                currentDocumentIdentity: draftIdentity
            )
        }
        host.addSubview(scrollView)
        host.addSubview(probe)

        // Before window attach, probe resolves once on superview attach but jump is not consumed.
        XCTAssertEqual(resolveCount, 1)
        XCTAssertEqual(controller.lastHandledJumpSequence, 0)

        // After moving into a window, probe must re-resolve and apply the pending non-empty jump.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 260),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(host)
        XCTAssertEqual(resolveCount, 2)
        XCTAssertEqual(controller.lastHandledJumpSequence, 1)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 6, length: 8))
    }

    @MainActor
    func testEditorTextViewProbeReResolvesAfterDetachAndReattachToSameWindow() {
        let controller = ClassicSourceFocusController()
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 260))
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 220))
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 220))
        textView.isEditable = true
        textView.isSelectable = true
        textView.string = "Hello Leafspan Reattach Parity"
        scrollView.documentView = textView
        let probe = EditorTextViewProbe.ProbeNSView(frame: .zero)
        let draftIdentity = "draft:classic-probe-reattach"
        var pendingReq = LiveMarkdownJumpRequest(
            utf16Offset: 0,
            length: 5,
            claimFocus: true,
            noteURL: nil,
            documentIdentity: draftIdentity,
            sequence: 1
        )
        var resolveCount = 0
        probe.onResolve = { tv, _ in
            resolveCount += 1
            controller.attach(tv)
            _ = controller.applyJumpRequestIfNeeded(
                pendingReq,
                currentNoteURL: nil,
                currentDocumentIdentity: draftIdentity
            )
        }
        host.addSubview(scrollView)
        host.addSubview(probe)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 260),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(host)
        XCTAssertEqual(resolveCount, 2)
        XCTAssertEqual(controller.lastHandledJumpSequence, 1)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: 5))

        // Detach from window and update pending request, then re-attach to the exact same NSWindow.
        host.removeFromSuperview()
        pendingReq = LiveMarkdownJumpRequest(
            utf16Offset: 15,
            length: 8,
            claimFocus: true,
            noteURL: nil,
            documentIdentity: draftIdentity,
            sequence: 2
        )
        window.contentView?.addSubview(host)
        XCTAssertEqual(resolveCount, 3)
        XCTAssertEqual(controller.lastHandledJumpSequence, 2)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 15, length: 8))
    }

    @MainActor
    func testClassicSourceFocusControllerInvalidateClearsMarkedTextState() {
        let controller = ClassicSourceFocusController()
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        textView.isEditable = true
        textView.isSelectable = true
        var states: [Bool] = []
        controller.onMarkedTextChanged = { states.append($0) }
        controller.attach(textView)
        XCTAssertEqual(states, [false])

        textView.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: 0))
        NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: textView)
        XCTAssertEqual(states, [false, true])

        controller.invalidate()
        XCTAssertEqual(states, [false, true, false])
    }

    @MainActor
    func testClassicSourceFocusControllerSyncsMarkedTextOnSameViewReattachAndTextChange() {
        let controller = ClassicSourceFocusController()
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        textView.isEditable = true
        textView.isSelectable = true
        var states: [Bool] = []
        controller.onMarkedTextChanged = { states.append($0) }
        controller.attach(textView)
        XCTAssertEqual(states, [false])

        textView.setMarkedText("ka", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: 0))
        // Re-attaching the exact same NSTextView must still refresh marked-text state.
        controller.attach(textView)
        XCTAssertEqual(states, [false, true])

        // Clearing marked text via NSText.didChangeNotification must hide/restore placeholder parity.
        textView.unmarkText()
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: textView)
        XCTAssertEqual(states, [false, true, false])
    }

    @MainActor
    func testClassicSourcePlaceholderOverlayMatchesNotesGeometryAndDeferredFindGuard() {
        let overlay = ClassicSourceEmptyPlaceholderOverlay(
            text: "",
            hasMarkedText: false,
            language: .english,
            bodySize: 15,
            design: .default,
            ink: .primary
        )
        XCTAssertEqual(overlay.leadingPadding, NotesGeometry.markdownLineFragmentPadding)
        XCTAssertEqual(overlay.topPadding, NotesGeometry.markdownSectionVerticalInset)

        XCTAssertTrue(
            ClassicSourceFocusController.shouldApplyDeferredFind(
                scheduledGeneration: 2,
                currentGeneration: 2,
                scheduledDocumentIdentity: "note-a",
                currentDocumentIdentity: "note-a",
                isAttachedToWindow: true
            )
        )
        XCTAssertFalse(
            ClassicSourceFocusController.shouldApplyDeferredFind(
                scheduledGeneration: 2,
                currentGeneration: 2,
                scheduledDocumentIdentity: "note-a",
                currentDocumentIdentity: "note-a",
                isAttachedToWindow: false
            )
        )
        XCTAssertFalse(
            ClassicSourceFocusController.shouldApplyDeferredFind(
                scheduledGeneration: 2,
                currentGeneration: 3,
                scheduledDocumentIdentity: "note-a",
                currentDocumentIdentity: "note-a",
                isAttachedToWindow: true
            )
        )
        XCTAssertFalse(
            ClassicSourceFocusController.shouldApplyDeferredFind(
                scheduledGeneration: 2,
                currentGeneration: 2,
                scheduledDocumentIdentity: "note-a",
                currentDocumentIdentity: "note-b",
                isAttachedToWindow: true
            )
        )
    }

    @MainActor
    func testClassicSourceApplyFindRequestDefersUntilWindowAttachedAndConsumesOnce() {
        let controller = ClassicSourceFocusController()
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        controller.attach(textView)

        // Zero sequence is a no-op.
        XCTAssertFalse(controller.applyFindRequestIfNeeded(sequence: 0, currentDocumentIdentity: "note-a"))
        XCTAssertEqual(controller.lastHandledFindSequence, 0)

        // Detached textView does not consume the sequence so probe attach can retry.
        XCTAssertFalse(controller.applyFindRequestIfNeeded(sequence: 1, currentDocumentIdentity: "note-a"))
        XCTAssertEqual(controller.lastHandledFindSequence, 0)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 160),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = textView

        XCTAssertTrue(controller.applyFindRequestIfNeeded(sequence: 1, currentDocumentIdentity: "note-a"))
        XCTAssertEqual(controller.lastHandledFindSequence, 1)
        // Re-evaluating the same sequence must not re-fire.
        XCTAssertFalse(controller.applyFindRequestIfNeeded(sequence: 1, currentDocumentIdentity: "note-a"))
        // Sequence survives invalidate() so returning from Read mode does not re-open Find.
        controller.invalidate()
        XCTAssertEqual(controller.lastHandledFindSequence, 1)
        XCTAssertFalse(controller.applyFindRequestIfNeeded(sequence: 1, currentDocumentIdentity: "note-a"))
    }

    @MainActor
    func testClassicSourceAcknowledgeFindSequencePreventsStaleReplayAfterEngineToggle() {
        let controller = ClassicSourceFocusController()
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 160),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = textView
        controller.attach(textView)

        controller.acknowledgeFindSequence(0)
        XCTAssertEqual(controller.lastHandledFindSequence, 0)

        controller.acknowledgeFindSequence(3)
        XCTAssertEqual(controller.lastHandledFindSequence, 3)
        XCTAssertFalse(controller.applyFindRequestIfNeeded(sequence: 3, currentDocumentIdentity: "note-a"))

        // Older sequences must never regress lastHandledFindSequence.
        controller.acknowledgeFindSequence(2)
        XCTAssertEqual(controller.lastHandledFindSequence, 3)

        // Subsequent Find request after switching to Classic Source still fires.
        XCTAssertTrue(controller.applyFindRequestIfNeeded(sequence: 4, currentDocumentIdentity: "note-a"))
        XCTAssertEqual(controller.lastHandledFindSequence, 4)
    }

    func testUnfocusedBulletHangingIndentAlignsWithWrappedLinesAndClearsBulletDot() {
        let source = "- 划词高亮与批注：长内容自动换行对齐测试\n  - 嵌套列表项"
        let storage = NSTextStorage(string: source)
        let theme = LeafspanLiveMarkdownTheme(
            bodyFontSize: 15,
            lineSpacing: 4,
            useSerifFont: false,
            inkColor: .labelColor,
            mutedInkColor: .secondaryLabelColor,
            syntaxRevealColor: .tertiaryLabelColor,
            accentColor: .controlAccentColor,
            linkColor: .linkColor,
            codeBackgroundColor: .textBackgroundColor,
            codeTextColor: .labelColor,
            highlightBackgroundColor: .systemYellow
        )
        MacLiveMarkdownStyler.applyLiveStyling(
            to: storage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )

        let topStyle = storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertNotNil(topStyle)
        XCTAssertEqual(topStyle?.firstLineHeadIndent, topStyle?.headIndent)
        let contentStart = topStyle?.firstLineHeadIndent ?? 0
        let hiddenPrefixFont = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertLessThan(hiddenPrefixFont?.pointSize ?? 99, 1.0)

        let dotRect = LiveMarkdownBulletGeometry.bulletDotRect(
            firstLineRect: NSRect(x: 0, y: 0, width: 400, height: 22),
            origin: .zero,
            padding: 5,
            level: 0,
            contentLineHeight: 19
        )
        let clearance = (5 + contentStart) - dotRect.maxX
        XCTAssertGreaterThanOrEqual(clearance, 6.0, "Bullet dot must maintain >= 6pt breathing room before first glyph")
    }

    func testLinksUseCleanSolidUnderlineWithoutBackgroundPillsOrDashedPatterns() {
        let theme = LeafspanLiveMarkdownTheme(
            bodyFontSize: 15,
            lineSpacing: 4,
            useSerifFont: false,
            inkColor: .labelColor,
            mutedInkColor: .secondaryLabelColor,
            syntaxRevealColor: .tertiaryLabelColor,
            accentColor: .controlAccentColor,
            linkColor: .linkColor,
            codeBackgroundColor: .textBackgroundColor,
            codeTextColor: .labelColor,
            highlightBackgroundColor: .systemYellow
        )
        let wikiStorage = NSTextStorage(string: "返回总览：[[01-欢迎与核心工作流]]")
        let wikiResult = MacLiveMarkdownStyler.applyLiveStyling(
            to: wikiStorage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        XCTAssertFalse(wikiResult?.presentDecorations.contains(.inlineCodePills) == true)
        let wikiRange = (wikiStorage.string as NSString).range(of: "01-欢迎与核心工作流")
        XCTAssertNil(wikiStorage.attribute(.leafspanInlineCodeBackground, at: wikiRange.location, effectiveRange: nil))
        XCTAssertNil(wikiStorage.attribute(.backgroundColor, at: wikiRange.location, effectiveRange: nil))
        XCTAssertEqual(
            wikiStorage.attribute(.underlineStyle, at: wikiRange.location, effectiveRange: nil) as? Int,
            NSUnderlineStyle.single.rawValue
        )
        XCTAssertNotNil(wikiStorage.attribute(.underlineColor, at: wikiRange.location, effectiveRange: nil) as? NSColor)

        let internalLinkStorage = NSTextStorage(string: "查看 [学习笔记](study-note.md) 与 [外部](https://moretea-lab.tech) 与 [章节](#intro)")
        let internalResult = MacLiveMarkdownStyler.applyLiveStyling(
            to: internalLinkStorage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        XCTAssertFalse(internalResult?.presentDecorations.contains(.inlineCodePills) == true)
        let ns = internalLinkStorage.string as NSString
        for token in ["学习笔记", "外部", "章节"] {
            let range = ns.range(of: token)
            XCTAssertNil(internalLinkStorage.attribute(.leafspanInlineCodeBackground, at: range.location, effectiveRange: nil))
            XCTAssertNil(internalLinkStorage.attribute(.backgroundColor, at: range.location, effectiveRange: nil))
            XCTAssertEqual(
                internalLinkStorage.attribute(.underlineStyle, at: range.location, effectiveRange: nil) as? Int,
                NSUnderlineStyle.single.rawValue,
                "Link '\(token)' should use a clean solid underline without dashed/dotted noise"
            )
        }
    }

    @MainActor
    func testVerticalScrollViewCentersReadingColumnAndLocksHorizontalScroll() {
        let insets = LiveMarkdownEditorLayoutInsets(
            contentWidth: 760,
            horizontalInset: 24,
            trailingMinimumInset: 28,
            topInset: 24,
            bottomInset: 24
        )
        XCTAssertEqual(
            LiveMarkdownEditorLayoutInsets.horizontalContainerInset(
                viewportWidth: 960,
                contentWidth: 760,
                horizontalInset: 24
            ),
            100
        )
        XCTAssertEqual(
            LiveMarkdownEditorLayoutInsets.horizontalContainerInset(
                viewportWidth: 400,
                contentWidth: 352,
                horizontalInset: 20
            ),
            24
        )

        let scrollView = LeafspanVerticalScrollView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        let textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 1120, height: 800))
        scrollView.documentView = textView
        LeafspanScrollChrome.apply(to: scrollView)
        scrollView.layoutInsets = insets
        scrollView.syncDocumentLayout(force: true)

        XCTAssertFalse(scrollView.hasHorizontalScroller)
        XCTAssertEqual(scrollView.horizontalScrollElasticity, .none)
        XCTAssertEqual(textView.textContainerInset.width, 100, accuracy: 0.5)
        XCTAssertEqual(textView.textContainerInset.height, 24, accuracy: 0.5)
        XCTAssertEqual(textView.frame.width, scrollView.contentSize.width, accuracy: 0.5)
        XCTAssertEqual(scrollView.contentView.bounds.origin.x, 0, accuracy: 0.1)
    }

    func testAnchorJumpPolicyResolvesSameDocAndCrossDocFragmentsInLiveAndClassicEditors() throws {
        let noteURL = URL(fileURLWithPath: "/tmp/vault/06-Showcase.md")
        let otherURL = URL(fileURLWithPath: "/tmp/vault/01-Welcome.md")
        let source = """
        # Showcase

        Intro

        ## 5. 对齐宽表格与嵌套清单

        | A | B |
        |---|---|
        | 1 | 2 |

        ## 5. Wide Aligned Table & Nested Checklists

        Done.
        """
        let headings = MarkdownOutline.headings(in: source)
        let zhHeading = try XCTUnwrap(headings.first { $0.title == "5. 对齐宽表格与嵌套清单" })
        let enHeading = try XCTUnwrap(headings.first { $0.title == "5. Wide Aligned Table & Nested Checklists" })

        // 1. Live Preview same-doc CJK anchor link resolves without stealing focus.
        let zhReq = LeafspanMarkdownAnchorRequest(note: noteURL, fragment: "5-对齐宽表格与嵌套清单", sectionID: nil, sequence: 1)
        let zhDecision = LiveMarkdownAnchorJumpPolicy.evaluate(
            request: zhReq,
            lastHandledSequence: 0,
            selectedNote: noteURL,
            documentIdentity: noteURL.path,
            draft: source,
            isLoadingNote: false,
            hasExternalBody: false,
            showingMindMap: false,
            isLivePreviewEngine: true,
            readingMode: .read,
            nextJumpSequence: 10
        )
        XCTAssertEqual(
            zhDecision,
            .jump(
                LiveMarkdownJumpRequest(
                    utf16Offset: zhHeading.utf16Offset,
                    length: 0,
                    claimFocus: false,
                    noteURL: noteURL.standardizedFileURL,
                    documentIdentity: noteURL.path,
                    sequence: 10
                ),
                sequence: 1
            )
        )

        // 2. Cross-doc load defers while loadingNote == true, then resolves EN slug once loaded.
        let enReq = LeafspanMarkdownAnchorRequest(note: noteURL, fragment: "5-wide-aligned-table--nested-checklists", sectionID: nil, sequence: 2)
        let loadingDecision = LiveMarkdownAnchorJumpPolicy.evaluate(
            request: enReq,
            lastHandledSequence: 1,
            selectedNote: otherURL,
            documentIdentity: otherURL.path,
            draft: "",
            isLoadingNote: true,
            hasExternalBody: false,
            showingMindMap: false,
            isLivePreviewEngine: true,
            readingMode: .edit,
            nextJumpSequence: 11
        )
        XCTAssertEqual(loadingDecision, .deferUntilReady)

        let loadedDecision = LiveMarkdownAnchorJumpPolicy.evaluate(
            request: enReq,
            lastHandledSequence: 1,
            selectedNote: noteURL,
            documentIdentity: noteURL.path,
            draft: source,
            isLoadingNote: false,
            hasExternalBody: false,
            showingMindMap: false,
            isLivePreviewEngine: false,
            readingMode: .edit,
            nextJumpSequence: 11
        )
        XCTAssertEqual(
            loadedDecision,
            .jump(
                LiveMarkdownJumpRequest(
                    utf16Offset: enHeading.utf16Offset,
                    length: 0,
                    claimFocus: false,
                    noteURL: noteURL.standardizedFileURL,
                    documentIdentity: noteURL.path,
                    sequence: 11
                ),
                sequence: 2
            )
        )

        // 3. Classic .read mode and outline sectionID requests consume without jumping editor.
        XCTAssertEqual(
            LiveMarkdownAnchorJumpPolicy.evaluate(
                request: enReq,
                lastHandledSequence: 1,
                selectedNote: noteURL,
                documentIdentity: noteURL.path,
                draft: source,
                isLoadingNote: false,
                hasExternalBody: false,
                showingMindMap: false,
                isLivePreviewEngine: false,
                readingMode: .read,
                nextJumpSequence: 12
            ),
            .consumeWithoutJump(sequence: 2)
        )
        let outlineReq = LeafspanMarkdownAnchorRequest(note: noteURL, fragment: "Showcase", sectionID: 0, sequence: 3)
        XCTAssertEqual(
            LiveMarkdownAnchorJumpPolicy.evaluate(
                request: outlineReq,
                lastHandledSequence: 2,
                selectedNote: noteURL,
                documentIdentity: noteURL.path,
                draft: source,
                isLoadingNote: false,
                hasExternalBody: false,
                showingMindMap: false,
                isLivePreviewEngine: true,
                readingMode: .edit,
                nextJumpSequence: 12
            ),
            .consumeWithoutJump(sequence: 3)
        )

        // 4. Unmatched anchor returns .missingHeading and duplicate sequence defers cleanly.
        let missingReq = LeafspanMarkdownAnchorRequest(note: noteURL, fragment: "nonexistent-section", sectionID: nil, sequence: 4)
        XCTAssertEqual(
            LiveMarkdownAnchorJumpPolicy.evaluate(
                request: missingReq,
                lastHandledSequence: 3,
                selectedNote: noteURL,
                documentIdentity: noteURL.path,
                draft: source,
                isLoadingNote: false,
                hasExternalBody: false,
                showingMindMap: false,
                isLivePreviewEngine: true,
                readingMode: .edit,
                nextJumpSequence: 12
            ),
            .missingHeading(sequence: 4)
        )
        XCTAssertEqual(
            LiveMarkdownAnchorJumpPolicy.evaluate(
                request: missingReq,
                lastHandledSequence: 4,
                selectedNote: noteURL,
                documentIdentity: noteURL.path,
                draft: source,
                isLoadingNote: false,
                hasExternalBody: false,
                showingMindMap: false,
                isLivePreviewEngine: true,
                readingMode: .edit,
                nextJumpSequence: 12
            ),
            .deferUntilReady
        )
    }

    private func makeLiveTheme() -> LeafspanLiveMarkdownTheme {
        LeafspanLiveMarkdownTheme(
            bodyFontSize: 15,
            lineSpacing: 4,
            useSerifFont: false,
            inkColor: .labelColor,
            mutedInkColor: .secondaryLabelColor,
            syntaxRevealColor: .tertiaryLabelColor,
            accentColor: .controlAccentColor,
            linkColor: .linkColor,
            codeBackgroundColor: .textBackgroundColor,
            codeTextColor: .labelColor,
            highlightBackgroundColor: .systemYellow
        )
    }

    func testCodeSyntaxHighlighterPreservesStringEscapesCommentsKeywordsAndNumbers() throws {
        let theme = makeLiveTheme()
        let swiftLine = #"let url = "https://a.b\"c" // trailing comment 42"#
        let swiftStorage = NSTextStorage(string: swiftLine)
        LiveMarkdownCodeSyntaxHighlighter.apply(
            in: swiftStorage,
            nsText: swiftLine as NSString,
            lineRange: NSRange(location: 0, length: (swiftLine as NSString).length),
            language: "swift",
            theme: theme
        )
        let nsSwift = swiftLine as NSString
        let letColor = swiftStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        XCTAssertEqual(letColor, theme.accentColor)
        let stringRange = nsSwift.range(of: #""https://a.b\"c""#)
        let insideStringSlash = nsSwift.range(of: "//a.b").location
        let stringColor = swiftStorage.attribute(.foregroundColor, at: stringRange.location, effectiveRange: nil) as? NSColor
        let slashInStringColor = swiftStorage.attribute(.foregroundColor, at: insideStringSlash, effectiveRange: nil) as? NSColor
        XCTAssertNotNil(stringColor)
        XCTAssertEqual(stringColor, slashInStringColor, "// inside string must keep string color rather than comment color")
        let commentIdx = nsSwift.range(of: "// trailing").location
        XCTAssertEqual(swiftStorage.attribute(.foregroundColor, at: commentIdx, effectiveRange: nil) as? NSColor, theme.mutedInkColor)

        let pyLine = "count1 = 3.14 # py comment"
        let pyStorage = NSTextStorage(string: pyLine)
        LiveMarkdownCodeSyntaxHighlighter.apply(
            in: pyStorage,
            nsText: pyLine as NSString,
            lineRange: NSRange(location: 0, length: (pyLine as NSString).length),
            language: "python",
            theme: theme
        )
        let nsPy = pyLine as NSString
        XCTAssertNil(pyStorage.attribute(.foregroundColor, at: nsPy.range(of: "1 =").location, effectiveRange: nil), "Digits inside identifiers must not highlight as numbers")
        let numColor = pyStorage.attribute(.foregroundColor, at: nsPy.range(of: "3.14").location, effectiveRange: nil) as? NSColor
        XCTAssertNotNil(numColor)
        XCTAssertEqual(pyStorage.attribute(.foregroundColor, at: nsPy.range(of: "# py").location, effectiveRange: nil) as? NSColor, theme.mutedInkColor)

        let mermaidLine = "A --> B %% diagram note"
        let mermaidStorage = NSTextStorage(string: mermaidLine)
        LiveMarkdownCodeSyntaxHighlighter.apply(
            in: mermaidStorage,
            nsText: mermaidLine as NSString,
            lineRange: NSRange(location: 0, length: (mermaidLine as NSString).length),
            language: "mermaid",
            theme: theme
        )
        let mmIdx = (mermaidLine as NSString).range(of: "%%").location
        XCTAssertEqual(mermaidStorage.attribute(.foregroundColor, at: mmIdx, effectiveRange: nil) as? NSColor, theme.mutedInkColor)
    }

    func testStylerAppliesTableRowHorizontalRuleAndReferenceDefinitionAttributes() {
        let theme = makeLiveTheme()
        let source = "| Col |\n| --- |\n---\n[ref]: https://example.com"
        let inactiveStorage = NSTextStorage(string: source)
        MacLiveMarkdownStyler.applyLiveStyling(
            to: inactiveStorage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        let ns = source as NSString
        let hrIdx = ns.range(of: "---\n").location
        XCTAssertNotNil(inactiveStorage.attribute(.leafspanHorizontalRule, at: hrIdx, effectiveRange: nil))
        let refIdx = ns.range(of: "[ref]:").location
        let collapsedParagraph = inactiveStorage.attribute(.paragraphStyle, at: refIdx, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(collapsedParagraph?.maximumLineHeight ?? 0, 0.01, accuracy: 0.001)

        let activeStorage = NSTextStorage(string: source)
        MacLiveMarkdownStyler.applyLiveStyling(
            to: activeStorage,
            selection: NSRange(location: refIdx + 2, length: 0),
            theme: theme,
            isFocused: true
        )
        XCTAssertEqual(activeStorage.attribute(.foregroundColor, at: refIdx, effectiveRange: nil) as? NSColor, theme.syntaxRevealColor)
    }

    func testFindMatcherReplaceOneAndReplaceAllSupportRegexTemplatesAndWholeWord() throws {
        let source = "foo_1 foo fooBar foo"
        let replacedOne = try XCTUnwrap(
            LiveMarkdownFindMatcher.replacingMatch(
                at: 0,
                in: source,
                query: "foo",
                replacement: "bar",
                wholeWord: true
            )
        )
        XCTAssertEqual(replacedOne.updated, "foo_1 bar fooBar foo")
        XCTAssertEqual(replacedOne.matches.count, 1)

        let regexSource = "item-12 item-34"
        let replacedAll = try XCTUnwrap(
            LiveMarkdownFindMatcher.replacingAll(
                in: regexSource,
                query: #"item-(\d+)"#,
                replacement: "#$1",
                useRegex: true
            )
        )
        XCTAssertEqual(replacedAll.updated, "#12 #34")
        XCTAssertEqual(replacedAll.replacedCount, 2)
    }

    func testFindBarCopySupportsEnglishSimplifiedChineseAndJapanese() {
        XCTAssertEqual(LiveMarkdownFindCopy.toggleReplaceHelp(showsReplace: false, language: .english), "Show Replace")
        XCTAssertEqual(LiveMarkdownFindCopy.toggleReplaceHelp(showsReplace: false, language: .simplifiedChinese), "显示替换")
        XCTAssertEqual(LiveMarkdownFindCopy.toggleReplaceHelp(showsReplace: false, language: .japanese), "置換を表示")
        XCTAssertEqual(LiveMarkdownFindCopy.toggleReplaceHelp(showsReplace: true, language: .japanese), "置換を隠す")

        XCTAssertEqual(LiveMarkdownFindCopy.findPlaceholder(language: .japanese), "ノート内を検索…")
        XCTAssertEqual(LiveMarkdownFindCopy.replacePlaceholder(language: .japanese), "置換後の文字列…")
        XCTAssertEqual(LiveMarkdownFindCopy.replaceButtonTitle(language: .japanese), "置換")
        XCTAssertEqual(LiveMarkdownFindCopy.replaceAllButtonTitle(language: .japanese), "すべて置換")
        XCTAssertEqual(LiveMarkdownFindCopy.doneButtonTitle(language: .japanese), "完了")
        XCTAssertEqual(LiveMarkdownFindCopy.recentSearchesLabel(language: .japanese), "最近の検索")
        XCTAssertEqual(LiveMarkdownFindCopy.clearRecentSearches(language: .japanese), "最近の検索を消去")
        XCTAssertEqual(LiveMarkdownFindCopy.invalidRegexLabel(language: .japanese), "無効な正規表現")
        XCTAssertEqual(LiveMarkdownFindCopy.clearQueryLabel(language: .japanese), "消去")
        XCTAssertEqual(LiveMarkdownFindCopy.matchCaseLabel(language: .japanese), "大文字と小文字を区別")
        XCTAssertEqual(LiveMarkdownFindCopy.wholeWordLabel(language: .japanese), "単語単位で検索")
        XCTAssertEqual(LiveMarkdownFindCopy.regularExpressionLabel(language: .japanese), "正規表現")
        XCTAssertEqual(LiveMarkdownFindCopy.previousMatchLabel(language: .japanese), "前の一致")
        XCTAssertEqual(LiveMarkdownFindCopy.nextMatchLabel(language: .japanese), "次の一致")
        XCTAssertEqual(LiveMarkdownFindCopy.toggleValue(isOn: true, language: .english), "On")
        XCTAssertEqual(LiveMarkdownFindCopy.toggleValue(isOn: false, language: .english), "Off")
        XCTAssertEqual(LiveMarkdownFindCopy.toggleValue(isOn: true, language: .simplifiedChinese), "已开启")
        XCTAssertEqual(LiveMarkdownFindCopy.toggleValue(isOn: false, language: .simplifiedChinese), "已关闭")
        XCTAssertEqual(LiveMarkdownFindCopy.toggleValue(isOn: true, language: .japanese), "オン")
        XCTAssertEqual(LiveMarkdownFindCopy.toggleValue(isOn: false, language: .japanese), "オフ")
    }

    func testFindStateSyncClearsRichBlockHighlightAndRefreshesReferenceDefinitions() {
        XCTAssertNil(
            LiveMarkdownTextEditor.clearedJumpHighlightAfterFindClear(
                currentHighlightID: "mermaid-10-40",
                hadActiveFindJump: true
            )
        )
        XCTAssertEqual(
            LiveMarkdownTextEditor.clearedJumpHighlightAfterFindClear(
                currentHighlightID: "mermaid-10-40",
                hadActiveFindJump: false
            ),
            "mermaid-10-40"
        )

        let existing = ["ref": "https://old.example.com"]
        XCTAssertNil(
            LiveMarkdownTextEditor.resolveReferenceDefinitionsAfterTextEdit(
                current: [:],
                replacement: "plain",
                updatedText: "plain body"
            )
        )
        let updated = LiveMarkdownTextEditor.resolveReferenceDefinitionsAfterTextEdit(
            current: existing,
            replacement: "https://new.example.com",
            updatedText: "[ref]: https://new.example.com"
        )
        XCTAssertEqual(updated, ["ref": "https://new.example.com"])

        let cleared = LiveMarkdownTextEditor.resolveReferenceDefinitionsAfterTextEdit(
            current: existing,
            replacement: "removed",
            updatedText: "removed"
        )
        XCTAssertEqual(cleared, [:])
    }

    @MainActor
    func testCodeBlockCopyButtonLocalizesAndUpdatesAcrossLanguageSwitch() {
        let codeNote = "```swift\nlet x = 1\n```\n"
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 240))
        let textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 240))
        textView.textContainer?.containerSize = NSSize(width: 520, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.language = .english
        textView.string = codeNote
        scrollView.documentView = textView
        window.contentView?.addSubview(scrollView)

        let liveTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(.paper, fontSize: 15, lineSpacing: 4)
        let styled = MacLiveMarkdownStyler.applyLiveStyling(
            to: textView.textStorage!,
            selection: NSRange(location: 0, length: 0),
            theme: liveTheme,
            isFocused: false
        )
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        textView.refreshCodeBlockCopyButtons(precomputedBlocks: styled?.fencedCodeBlocks ?? [])
        textView.layoutSubtreeIfNeeded()

        func copyButton() -> NSButton? {
            textView.subviews
                .compactMap { $0 as? NSButton }
                .first { $0.accessibilityIdentifier() == "leafspan.liveCodeBlock.copy" }
        }

        XCTAssertEqual(copyButton()?.title.trimmingCharacters(in: .whitespaces), "Copy")
        XCTAssertEqual(copyButton()?.toolTip, "Copy code block")

        textView.language = .japanese
        textView.refreshCodeBlockCopyButtons(precomputedBlocks: styled?.fencedCodeBlocks ?? [])
        XCTAssertEqual(copyButton()?.title.trimmingCharacters(in: .whitespaces), "コピー")
        XCTAssertEqual(copyButton()?.toolTip, "コードブロックをコピー")
        XCTAssertEqual(copyButton()?.accessibilityTitle(), "コードブロックをコピー")

        copyButton()?.performClick(nil)
        XCTAssertEqual(copyButton()?.title.trimmingCharacters(in: .whitespaces), "コピーしました")

        textView.language = .simplifiedChinese
        textView.refreshCodeBlockCopyButtons(precomputedBlocks: styled?.fencedCodeBlocks ?? [])
        XCTAssertEqual(copyButton()?.title.trimmingCharacters(in: .whitespaces), "已复制")
        XCTAssertEqual(copyButton()?.toolTip, "复制代码块")
    }

    func testLiveThemeDrivesHeadingScalesColorsOrnamentsBlockquoteCardsAndCalmLinks() {
        let source = """
        # Title One

        ## Section **Two**

        > Editorial quote line

        See [Internal](note.md), [[Wiki Target]], [Section](#sec), and [Web](https://moretea-lab.tech).
        """

        let lapisStorage = NSTextStorage(string: source)
        let lapisTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(.lapis, fontSize: 17, lineSpacing: 5)
        let lapisResult = MacLiveMarkdownStyler.applyLiveStyling(
            to: lapisStorage,
            selection: NSRange(location: 0, length: 0),
            theme: lapisTheme,
            isFocused: false
        )
        XCTAssertEqual(lapisResult?.presentDecorations.contains(.headingDecorations), true)

        let ns = source as NSString
        let h1Range = ns.range(of: "Title One")
        let h1Font = lapisStorage.attribute(.font, at: h1Range.location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(h1Font?.pointSize, (17 * lapisTheme.heading1Scale).rounded())
        let h1Color = lapisStorage.attribute(.foregroundColor, at: h1Range.location, effectiveRange: nil) as? NSColor
        XCTAssertEqual(h1Color, lapisTheme.headingColor)
        XCTAssertNotEqual(lapisTheme.headingColor, lapisTheme.inkColor)

        let h2Range = ns.range(of: "Section")
        let h2Deco = lapisStorage.attribute(.leafspanHeadingDecoration, at: h2Range.location, effectiveRange: nil) as? LiveMarkdownHeadingDecoration
        XCTAssertEqual(h2Deco?.style, .accentBar)
        let h2Para = lapisStorage.attribute(.paragraphStyle, at: h2Range.location, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(h2Para?.firstLineHeadIndent, 10)

        let quoteRange = ns.range(of: "Editorial quote line")
        let quoteBar = lapisStorage.attribute(.leafspanBlockquoteBar, at: quoteRange.location, effectiveRange: nil) as? LiveMarkdownBlockquoteBar
        XCTAssertNotNil(quoteBar?.backgroundColor)

        for calmToken in ["Internal", "Wiki Target", "Section"] {
            let r = ns.range(of: calmToken)
            XCTAssertNil(lapisStorage.attribute(.underlineStyle, at: r.location, effectiveRange: nil))
        }
        let webRange = ns.range(of: "Web")
        XCTAssertEqual(lapisStorage.attribute(.underlineStyle, at: webRange.location, effectiveRange: nil) as? Int, NSUnderlineStyle.single.rawValue)

        let newsprintStorage = NSTextStorage(string: source)
        let newsprintTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(.newsprint, fontSize: 17, lineSpacing: 5)
        _ = MacLiveMarkdownStyler.applyLiveStyling(
            to: newsprintStorage,
            selection: NSRange(location: 0, length: 0),
            theme: newsprintTheme,
            isFocused: false
        )
        let npH2Deco = newsprintStorage.attribute(.leafspanHeadingDecoration, at: h2Range.location, effectiveRange: nil) as? LiveMarkdownHeadingDecoration
        XCTAssertEqual(npH2Deco?.style, .underlined)
        let npQuoteFont = newsprintStorage.attribute(.font, at: quoteRange.location, effectiveRange: nil) as? NSFont
        XCTAssertTrue(
            npQuoteFont.map { NSFontManager.shared.traits(of: $0).contains(.italicFontMask) } ?? false,
            "Newsprint blockquotes should apply italic voice in Live Editor"
        )
    }
}
