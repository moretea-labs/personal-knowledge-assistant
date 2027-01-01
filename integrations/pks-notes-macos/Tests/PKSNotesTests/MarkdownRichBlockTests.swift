import XCTest
import WebKit
import LeafspanShared
@testable import PKSNotes

final class MarkdownRichBlockTests: XCTestCase {
    func testDisplayMathBlocksTransformIntoLeafspanMathFencesWhileSkippingCodeFences() {
        let md = """
        # Physics

        $$E = mc^2$$

        $$
        \\int_0^\\infty e^{-x^2} dx = \\frac{\\sqrt{\\pi}}{2}
        $$

        ```bash
        echo "$$not_math$$"
        ```
        """
        let out = MarkdownMathPreprocessor.transformForPreview(md)
        XCTAssertTrue(out.contains("```leafspan-math\nE = mc^2\n```"))
        XCTAssertTrue(out.contains("```leafspan-math\n\\int_0^\\infty e^{-x^2} dx = \\frac{\\sqrt{\\pi}}{2}\n```"))
        XCTAssertTrue(out.contains("echo \"$$not_math$$\""))
    }

    func testInlineMathRendersUnicodeSymbolsWhilePreservingCurrencyAndInlineCode() {
        let line = "Price is $100 to $200, formula is $\\alpha^2 + \\beta_1 \\le \\infty$, code is `$x^2$`."
        let out = MarkdownMathPreprocessor.transformInlineMath(in: line)
        XCTAssertTrue(out.contains("Price is $100 to $200"))
        XCTAssertTrue(out.contains("*α² + β₁ ≤ ∞*"))
        XCTAssertTrue(out.contains("`$x^2$`"))
    }

    func testOfflineRichRenderAssetsBundleExists() throws {
        let dir = try XCTUnwrap(LeafspanRichRenderAssets.directoryURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("mermaid.min.js").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("katex.min.js").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("katex.min.css").path))
    }

    func testMermaidDisplayAndSVGExportShareVisualStyleAuthority() throws {
        let palette = LeafspanRichRenderPalette(
            isDark: false,
            inkHex: "#123456",
            accentHex: "#2E7DE9",
            backgroundHex: "#F3F5F7",
            canvasHex: "#FAFAFA"
        )
        let displayStyle = LeafspanDiagramStyle.css(
            scope: "#root",
            inkColor: palette.inkHex
        )
        let html = LeafspanRichRenderHTML.document(
            kind: .mermaid,
            source: "flowchart TD\nA[Alpha] --> B[Beta]",
            palette: palette
        )
        XCTAssertTrue(html.contains(displayStyle))
        XCTAssertTrue(html.contains("width: 100%;"))
        XCTAssertFalse(html.contains("width: max-content;"))
        XCTAssertTrue(html.contains("justify-content: safe center;"))
        XCTAssertTrue(html.contains("flex: 0 0 auto;"))

        let interactiveHTML = LeafspanRichRenderHTML.document(
            kind: .mermaid,
            source: "sequenceDiagram\nA->>B: ping",
            palette: palette,
            interactionMode: .interactive
        )
        XCTAssertTrue(interactiveHTML.contains("window.__leafspanCanvas"))
        XCTAssertTrue(interactiveHTML.contains("fitToViewport"))
        XCTAssertTrue(interactiveHTML.contains("max-width: none;"))

        let svg = """
        <svg viewBox="0 0 240 120">
          <g class="node"><rect x="10" y="10" width="80" height="36"/></g>
          <text class="nodeLabel">Alpha</text>
        </svg>
        """
        let data = try XCTUnwrap(LeafspanDiagramExport.selfContainedSVGData(
            svg: svg,
            background: "#FAFAFA",
            inkColor: palette.inkHex
        ))
        let exported = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(exported.contains(
            LeafspanDiagramStyle.css(inkColor: palette.inkHex)
        ))
        XCTAssertTrue(exported.contains("fill=\"#FAFAFA\""))
        XCTAssertTrue(exported.contains("fill: #123456 !important"))
        XCTAssertTrue(exported.contains("font-family: -apple-system"))
        XCTAssertTrue(exported.contains("Alpha"))
    }

    func testRichBlockKindDetection() {
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "mermaid"), .mermaid)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "MERMAID"), .mermaid)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "math"), .math)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "latex"), .math)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "leafspan-math"), .math)
        XCTAssertNil(LeafspanRichBlockKind.detect(language: "swift"))
    }

    @MainActor
    func testMacRichWebViewPoolReusesIdleInstances() {
        let pool = MacRichWebViewPool.shared
        pool.drain()
        XCTAssertEqual(pool.idleCount, 0)
        final class DummyHandler: NSObject, WKScriptMessageHandler {
            func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {}
        }
        let handler = DummyHandler()
        let first = pool.acquire(handler: handler, interactionMode: .embedded)
        let firstWV = first.webView
        pool.release(first)
        XCTAssertEqual(pool.idleCount, 1)
        let second = pool.acquire(handler: handler, interactionMode: .interactive)
        XCTAssertTrue(second.webView === firstWV)
        XCTAssertTrue(second.webView.allowsMagnification)
        XCTAssertFalse(second.webView.passesScrollWheelToNextResponder)
        pool.release(second)
        pool.drain()
        XCTAssertEqual(pool.idleCount, 0)
    }

    func testReadPreviewLinkRendererDifferentiatesAllThreeKinds() throws {
        let md = "Web [Site](https://moretea-lab.tech), Internal [欢迎](01-欢迎使用%20Leafspan), Anchor [第5节](#5-对齐宽表格与嵌套清单)."
        let styled = try XCTUnwrap(
            MarkdownPreviewLinkRenderer.attributedString(
                fromMarkdown: md,
                theme: .leafspan,
                bodySize: 15
            )
        )

        var seenKinds: [LeafspanLinkKind: (hasUnderline: Bool, hasBackground: Bool)] = [:]
        for run in styled.runs {
            guard let link = run.link else { continue }
            let kind = LeafspanLinkKind.classify(url: link, rawString: link.absoluteString)
            seenKinds[kind] = (
                hasUnderline: run.underlineStyle != nil,
                hasBackground: run.backgroundColor != nil
            )
        }

        XCTAssertEqual(seenKinds.count, 3)
        XCTAssertEqual(seenKinds[.externalWeb]?.hasUnderline, true)
        XCTAssertEqual(seenKinds[.externalWeb]?.hasBackground, false)
        XCTAssertEqual(seenKinds[.sameDocumentAnchor]?.hasUnderline, false)
        XCTAssertEqual(seenKinds[.sameDocumentAnchor]?.hasBackground, false)
        XCTAssertEqual(seenKinds[.internalWorkspace]?.hasUnderline, false)
        XCTAssertEqual(seenKinds[.internalWorkspace]?.hasBackground, false)
    }

    func testReadPreviewLinkRendererSkipsImagesAndPreservesCodeSpans() {
        XCTAssertFalse(MarkdownPreviewLinkRenderer.canRender("Just plain prose without links."))
        XCTAssertFalse(MarkdownPreviewLinkRenderer.canRender("![diagram](assets/flow.png)"))
        let normalized = MarkdownPreviewLinkRenderer.normalizeLinkDestinations(
            in: "Keep `[not a link](foo bar)` and encode [anchor](#5-中文标题)"
        )
        XCTAssertTrue(normalized.contains("`[not a link](foo bar)`"))
        XCTAssertTrue(normalized.contains("[anchor](#5-%E4%B8%AD%E6%96%87%E6%A0%87%E9%A2%98)"))
    }

    func testLiveMarkdownLinkClickHandlerResolvesWikiAnchorAndExternalLinks() {
        let wikiURL = LeafspanWikiLinkCodec.wikiLinkURL(for: "Guide#section-2")!
        var opened: [URL] = []
        let handler: (URL) -> Bool = { url in
            opened.append(url)
            return true
        }

        XCTAssertTrue(LiveMarkdownLinkClickHandler.handle(link: wikiURL, onOpenLink: handler))
        XCTAssertTrue(LiveMarkdownLinkClickHandler.handle(link: URL(string: "https://moretea-lab.tech")!, onOpenLink: handler))
        XCTAssertTrue(LiveMarkdownLinkClickHandler.handle(link: "#5-table", onOpenLink: handler))
        XCTAssertFalse(LiveMarkdownLinkClickHandler.handle(link: "   ", onOpenLink: handler))
        XCTAssertFalse(LiveMarkdownLinkClickHandler.handle(link: URL(string: "https://moretea-lab.tech")!, onOpenLink: nil))

        XCTAssertEqual(opened.count, 3)
        XCTAssertEqual(opened[0].relativeString, "Guide#section-2")
        XCTAssertEqual(opened[1].absoluteString, "https://moretea-lab.tech")
        XCTAssertEqual(opened[2].relativeString, "#5-table")
    }

    func testExpandedRichBlockZoomPolicyAndIdentifiers() {
        XCTAssertEqual(LeafspanExpandedRichBlock.mermaid(source: "graph TD").accessibilityIdentifier, "pks-diagram-content-expanded")
        XCTAssertEqual(LeafspanExpandedRichBlock.math(source: "x^2").accessibilityIdentifier, "pks-rich-block-content-expanded")
        XCTAssertEqual(LeafspanExpandedRichBlock.table(markdown: "| A | B |").accessibilityIdentifier, "pks-rich-block-content-expanded")
        XCTAssertEqual(LeafspanExpandedRichBlock.image(url: URL(fileURLWithPath: "/tmp/a.png"), title: "a.png").accessibilityIdentifier, "pks-rich-block-content-expanded")

        XCTAssertEqual(LeafspanRichBlockZoomPolicy.zoomIn(2.4, max: LeafspanRichBlockZoomPolicy.tableMaxZoom), LeafspanRichBlockZoomPolicy.tableMaxZoom)
        XCTAssertEqual(LeafspanRichBlockZoomPolicy.zoomOut(0.52, min: LeafspanRichBlockZoomPolicy.tableMinZoom), LeafspanRichBlockZoomPolicy.tableMinZoom)
        let fit = LeafspanRichBlockZoomPolicy.fitScale(content: CGSize(width: 2000, height: 1000), viewport: CGSize(width: 1072, height: 672))
        XCTAssertEqual(fit, 0.5, accuracy: 0.001)

        // Multi-tick pinch zoom from a captured base scale must not exponentially compound
        // and must preserve prior zoom levels across sequential gestures.
        let baseAfterFirstPinch = LeafspanRichBlockZoomPolicy.pinchZoom(
            baseScale: 1.0,
            magnification: 1.5,
            min: LeafspanRichBlockZoomPolicy.tableMinZoom,
            max: LeafspanRichBlockZoomPolicy.tableMaxZoom
        )
        XCTAssertEqual(baseAfterFirstPinch, 1.5, accuracy: 0.001)
        let secondPinchTick = LeafspanRichBlockZoomPolicy.pinchZoom(
            baseScale: baseAfterFirstPinch,
            magnification: 1.2,
            min: LeafspanRichBlockZoomPolicy.tableMinZoom,
            max: LeafspanRichBlockZoomPolicy.tableMaxZoom
        )
        XCTAssertEqual(secondPinchTick, 1.8, accuracy: 0.001)
        let invalidPinch = LeafspanRichBlockZoomPolicy.pinchZoom(
            baseScale: 1.4,
            magnification: .nan,
            min: LeafspanRichBlockZoomPolicy.imageMinZoom,
            max: LeafspanRichBlockZoomPolicy.imageMaxZoom
        )
        XCTAssertEqual(invalidPinch, 1.4, accuracy: 0.001)
    }

    @MainActor
    func testMacRichBlockLoadQueueRespectsCancellationAndCapacity() async {
        let queue = MacRichBlockLoadQueue()

        // Fill both concurrent slots.
        let slot1 = await queue.acquire()
        let slot2 = await queue.acquire()
        XCTAssertTrue(slot1)
        XCTAssertTrue(slot2)

        // Pre-cancelled task must return false immediately without enqueueing or stalling.
        let preCancelled = Task { () -> Bool in
            await withTaskCancellationHandler {
                await queue.acquire()
            } onCancel: {}
        }
        preCancelled.cancel()
        let preCancelledResult = await preCancelled.value
        XCTAssertFalse(preCancelledResult)

        // Queued waiter cancelled while waiting must resume false without consuming a slot.
        let queued = Task { await queue.acquire() }
        await Task.yield()
        queued.cancel()
        let queuedResult = await queued.value
        XCTAssertFalse(queuedResult)

        // Releasing one slot must immediately allow a fresh waiter to acquire.
        let next = Task { await queue.acquire() }
        await Task.yield()
        queue.release()
        let nextResult = await next.value
        XCTAssertTrue(nextResult)

        // Drain acquired slots cleanly.
        queue.release()
        queue.release()
    }

    @MainActor
    func testMacLiveMarkdownCoordinatorsFlushTextOnEndEditingWhenNoMarkedText() {
        var fullText = "Initial"
        var focusRange: NSRange? = nil
        let fullRep = LiveMarkdownNSTextViewRepresentable(
            text: .init(get: { fullText }, set: { fullText = $0 }),
            requestedFocusRange: .init(get: { focusRange }, set: { focusRange = $0 }),
            theme: .leafspan,
            fontSize: 15,
            lineSpacing: 5,
            language: .english,
            onOpenLink: nil,
            onConfigureTextView: nil
        )
        let fullCoordinator = fullRep.makeCoordinator()
        let fullTV = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 320))
        fullTV.delegate = fullCoordinator
        fullTV.string = fullText
        fullCoordinator.restyle(fullTV)

        // While IME marked text is active, textDidEndEditing must not commit unfinished preedit text.
        fullTV.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 7, length: 0))
        fullCoordinator.textDidEndEditing(Notification(name: NSText.didEndEditingNotification, object: fullTV))
        XCTAssertEqual(fullText, "Initial")

        // Once committed (no marked text), textDidEndEditing flushes the updated buffer.
        fullTV.unmarkText()
        fullTV.string = "Initial 你好"
        fullCoordinator.textDidEndEditing(Notification(name: NSText.didEndEditingNotification, object: fullTV))
        XCTAssertEqual(fullText, "Initial 你好")

        var inlineText = "Segment"
        let inlineRep = LiveMarkdownInlineNSTextViewRepresentable(
            text: .init(get: { inlineText }, set: { inlineText = $0 }),
            theme: .leafspan,
            fontSize: 15,
            lineSpacing: 5,
            language: .english,
            externalReferenceDefinitions: [:],
            onOpenLink: nil
        )
        let inlineCoordinator = inlineRep.makeCoordinator()
        let inlineTV = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 120))
        inlineTV.delegate = inlineCoordinator
        inlineTV.string = inlineText
        inlineCoordinator.restyle(inlineTV)

        inlineTV.string = "Segment 完了"
        inlineCoordinator.textDidEndEditing(Notification(name: NSText.didEndEditingNotification, object: inlineTV))
        XCTAssertEqual(inlineText, "Segment 完了")
    }

    func testLiveRichBlockDuplicateSyncInsertsDuplicateAndLocalizedCopyExists() throws {
        let initial = """
        # Notes

        ```mermaid
        flowchart LR
            A --> B
        ```

        Tail
        """
        let blocks = LeafspanLiveMarkdownEngine.parse(initial).richBlocks
        let mermaid = try XCTUnwrap(blocks.first)
        let sync = try XCTUnwrap(
            LiveMarkdownStructureSyncSupport.computeRichBlockDuplicateSync(
                in: initial,
                block: mermaid,
                previousBlocks: blocks,
                editingBlockIDs: []
            )
        )
        XCTAssertEqual(sync.richBlocks.count, 2)
        XCTAssertTrue(sync.updatedText.contains("Tail"))
        for lang in AppLanguage.allCases {
            XCTAssertFalse(MacLiveRichBlockCopy.copySource(lang).isEmpty)
            XCTAssertFalse(MacLiveRichBlockCopy.duplicateBlock(lang).isEmpty)
            XCTAssertFalse(MacLiveRichBlockCopy.collapseBlock(lang).isEmpty)
            XCTAssertFalse(MacLiveRichBlockCopy.expandBlock(lang).isEmpty)
        }
    }
}
