import Foundation
import LeafspanShared
import PDFKit
import UIKit
import WebKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadPerformanceTests: XCTestCase {
    private var tempWorkspace: URL!

    override func setUp() async throws {
        try await super.setUp()
        tempWorkspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanIPadPerf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempWorkspace, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tempWorkspace {
            try? FileManager.default.removeItem(at: tempWorkspace)
        }
        try await super.tearDown()
    }

    func testLargeWorkspaceScanPerformanceBudget() async throws {
        let docCount = 300
        for idx in 0..<docCount {
            let folder = tempWorkspace.appendingPathComponent("Folder_\(idx % 10)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let fileURL = folder.appendingPathComponent("Note_\(idx).md")
            try "# Note \(idx)\n\nBody text for performance scan verification #tag\(idx % 5)."
                .write(to: fileURL, atomically: true, encoding: .utf8)
        }

        let coordinator = IPadWorkspaceCoordinator()
        let (_, elapsedMs) = await LeafspanPerfSignpost.measureAsync(.workspaceScan) {
            coordinator.openWorkspaceForUITest(tempWorkspace)
            for _ in 0..<200 {
                if !coordinator.isLoadingWorkspace && !coordinator.documents.isEmpty {
                    break
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        let budgetMs = 1_500.0
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "ipad_workspace_scan_300_docs",
            milliseconds: elapsedMs,
            budgetMilliseconds: budgetMs
        ))
        XCTAssertFalse(coordinator.documents.isEmpty, "Workspace scan should populate documents")
        XCTAssertLessThan(elapsedMs, budgetMs, "300-doc workspace scan exceeded \(budgetMs) ms budget")
    }

    func testComplexSketchDiagramRenderPerformanceBudget() throws {
        let pageID = LeafspanInkPageID(rawValue: "perf-page-1")
        var nodes: [LeafspanCanvasNode] = []
        var connectors: [LeafspanCanvasConnector] = []

        for idx in 0..<40 {
            let col = idx % 4
            let row = idx / 4
            let node = LeafspanCanvasNode(
                id: "n-\(idx)",
                pageID: pageID,
                shape: idx % 3 == 0 ? .diamond : (idx % 2 == 0 ? .rounded : .rectangle),
                title: "Step \(idx)",
                x: Double(120 + col * 190),
                y: Double(90 + row * 105),
                width: 150,
                height: 54
            )
            nodes.append(node)
            if idx > 0 {
                connectors.append(
                    LeafspanCanvasConnector(
                        id: "c-\(idx)",
                        pageID: pageID,
                        fromNodeID: "n-\(idx - 1)",
                        toNodeID: "n-\(idx)",
                        label: idx % 4 == 0 ? "next" : nil
                    )
                )
            }
        }

        let (pngData, elapsedMs) = LeafspanPerfSignpost.measure(.diagramRender) { () -> Data? in
            let image = UIGraphicsImageRenderer(size: CGSize(width: 960, height: 1200)).image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 960, height: 1200))
                LeafspanSketchCGContextRenderer.drawDiagram(
                    nodes: nodes,
                    connectors: connectors,
                    in: ctx.cgContext,
                    scale: 1.0,
                    originOffset: .zero,
                    compactThumbnail: false
                )
            }
            return image.pngData()
        }

        let budgetMs = 500.0
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "ipad_sketch_render_40_nodes",
            milliseconds: elapsedMs,
            budgetMilliseconds: budgetMs
        ))
        XCTAssertGreaterThan(try XCTUnwrap(pngData).count, 1_000)
        XCTAssertLessThan(elapsedMs, budgetMs, "40-node Excalidraw diagram render exceeded \(budgetMs) ms budget")
    }

    func testMultiPagePDFAnnotationRoundTripPerformanceBudget() throws {
        let pdfURL = tempWorkspace.appendingPathComponent("PerfPaper.pdf")
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdfData = UIGraphicsPDFRenderer(bounds: pageBounds).pdfData { ctx in
            for pageIdx in 1...10 {
                ctx.beginPage()
                ("Leafspan Performance Benchmark Page \(pageIdx)" as NSString).draw(
                    at: CGPoint(x: 64, y: 96),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 18)]
                )
            }
        }
        try pdfData.write(to: pdfURL, options: .atomic)

        let (reopenedPageCount, elapsedMs) = try LeafspanPerfSignpost.measure(.pdfPersist) { () -> Int in
            let doc = try XCTUnwrap(PDFDocument(url: pdfURL))
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                let hl = PDFAnnotation(bounds: CGRect(x: 64, y: 660, width: 220, height: 22), forType: .highlight, withProperties: nil)
                hl.color = UIColor.systemYellow.withAlphaComponent(0.45)
                hl.contents = "Highlight p\(i + 1)"
                page.addAnnotation(hl)
            }
            XCTAssertTrue(doc.write(to: pdfURL))
            let reopened = try XCTUnwrap(PDFDocument(url: pdfURL))
            return reopened.pageCount
        }

        let budgetMs = 1_500.0
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "ipad_pdf_roundtrip_10_pages",
            milliseconds: elapsedMs,
            budgetMilliseconds: budgetMs
        ))
        XCTAssertEqual(reopenedPageCount, 10)
        XCTAssertLessThan(elapsedMs, budgetMs, "10-page PDF annotation round-trip exceeded \(budgetMs) ms budget")
    }

    func testLiveMarkdownNonContiguousLayoutAndIncrementalSelectionRestyle() throws {
        let textView = LiveMarkdownUITextView.makeConfigured()
        XCTAssertTrue(textView.layoutManager.allowsNonContiguousLayout, "iPad Live Markdown must enable non-contiguous layout")

        let sample = """
        # Heading One

        Regular line with **bold** and `code`

        - [ ] Task item one
        - Bullet item two

        ```swift
        let count = 42 // comment
        ```
        """
        textView.text = sample
        let theme = IPadLiveMarkdownTheme(
            bodyFontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            inkColor: .label,
            mutedInkColor: .secondaryLabel,
            syntaxRevealColor: .tertiaryLabel,
            accentColor: .systemBlue,
            linkColor: .systemBlue,
            codeBackgroundColor: .secondarySystemBackground,
            codeTextColor: .label,
            highlightBackgroundColor: .systemYellow.withAlphaComponent(0.3)
        )
        let doc = try XCTUnwrap(
            IPadLiveMarkdownStyler.applyLiveStyling(
                to: textView.textStorage,
                selection: NSRange(location: 0, length: 0),
                theme: theme,
                isFocused: true
            )
        )
        // Heading prefix `# ` should be revealed when cursor is on line 1.
        XCTAssertEqual(textView.textStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, theme.syntaxRevealColor)

        // Move cursor to regular bold line via incremental restyle.
        let boldLineLoc = (sample as NSString).range(of: "Regular line").location
        let handled = IPadLiveMarkdownStyler.applySelectionChangeStyling(
            to: textView.textStorage,
            document: doc,
            oldSelection: NSRange(location: 0, length: 0),
            oldIsFocused: true,
            newSelection: NSRange(location: boldLineLoc, length: 0),
            newIsFocused: true,
            theme: theme
        )
        XCTAssertTrue(handled)
        XCTAssertEqual(textView.textStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, .clear)
        let boldMarkerLoc = (sample as NSString).range(of: "**bold**").location
        XCTAssertEqual(textView.textStorage.attribute(.foregroundColor, at: boldMarkerLoc, effectiveRange: nil) as? UIColor, theme.syntaxRevealColor)

        // Moving into opening code fence should still style incrementally without flipping closing fence.
        let openFenceLoc = (sample as NSString).range(of: "```swift").location
        let fenceHandled = IPadLiveMarkdownStyler.applySelectionChangeStyling(
            to: textView.textStorage,
            document: doc,
            oldSelection: NSRange(location: boldLineLoc, length: 0),
            oldIsFocused: true,
            newSelection: NSRange(location: openFenceLoc, length: 0),
            newIsFocused: true,
            theme: theme
        )
        XCTAssertTrue(fenceHandled)
        XCTAssertEqual(textView.textStorage.attribute(.foregroundColor, at: openFenceLoc, effectiveRange: nil) as? UIColor, theme.syntaxRevealColor)
    }

    func testCodeSyntaxHighlighterPerformanceBudget() {
        var lines: [String] = []
        lines.reserveCapacity(300)
        for i in 0..<100 {
            lines.append("func compute\(i)(x: Int) -> String { // line \(i)")
            lines.append("    let value = \(i) + 3.14")
            lines.append("    return \"result // not a comment \(i)\"")
            lines.append("}")
        }
        let code = lines.joined(separator: "\n")
        let theme = IPadActiveTheme.from(preset: IPadThemePreset.allCases[0])
        let (highlighted, elapsedMs) = LeafspanPerfSignpost.measure(.diagramRender) {
            IPadCodeSyntaxHighlighter.highlight(code, language: "swift", theme: theme)
        }
        let budgetMs = 250.0
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "ipad_code_highlight_10kb",
            milliseconds: elapsedMs,
            budgetMilliseconds: budgetMs
        ))
        XCTAssertEqual(String(highlighted.characters), code)
        XCTAssertLessThan(elapsedMs, budgetMs)
    }

    func testRichBlockCacheAndWebViewPoolReuse() {
        IPadRichBlockCache.evictAll()
        let key = IPadRichBlockCache.renderKey(
            kind: .mermaid,
            source: "graph TD; A-->B;",
            palette: .light,
            interactionMode: .embedded
        )
        XCTAssertNil(IPadRichBlockCache.height(for: key))
        IPadRichBlockCache.setHeight(248, for: key)
        XCTAssertEqual(IPadRichBlockCache.height(for: key), 248)
        let img = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        IPadRichBlockCache.setSnapshot(img, for: key)
        XCTAssertNotNil(IPadRichBlockCache.snapshot(for: key))
        IPadRichBlockCache.evictAll()
        XCTAssertNil(IPadRichBlockCache.height(for: key))
        XCTAssertNil(IPadRichBlockCache.snapshot(for: key))

        let pool = IPadRichWebViewPool.shared
        pool.drain()
        XCTAssertEqual(pool.idleCount, 0)
        final class DummyHandler: NSObject, WKScriptMessageHandler {
            func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {}
        }
        let handler = DummyHandler()
        let first = pool.acquire(handler: handler, interactionMode: .embedded, kind: .mermaid)
        let firstWV = first.webView
        pool.release(first)
        XCTAssertEqual(pool.idleCount, 1)
        let second = pool.acquire(handler: handler, interactionMode: .embedded, kind: .math)
        XCTAssertTrue(second.webView === firstWV, "Pool should reuse the idle warm WKWebView instance")
        pool.release(second)
        pool.drain()
        XCTAssertEqual(pool.idleCount, 0)
    }

    func testLiveMarkdownLayoutManagerEmptyTaskBoundsSafety() {
        let textView = LiveMarkdownUITextView.makeConfigured()
        textView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        textView.text = "- [ ] \n- [x] \n- [ ] Valid item"
        let theme = IPadLiveMarkdownTheme(
            bodyFontSize: 17,
            lineSpacing: 6,
            useSerifFont: false,
            inkColor: .label,
            mutedInkColor: .secondaryLabel,
            syntaxRevealColor: .tertiaryLabel,
            accentColor: .systemBlue,
            linkColor: .systemBlue,
            codeBackgroundColor: .secondarySystemBackground,
            codeTextColor: .label,
            highlightBackgroundColor: .systemYellow
        )
        _ = IPadLiveMarkdownStyler.applyLiveStyling(
            to: textView.textStorage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        textView.layoutManager.ensureLayout(for: textView.textContainer)
        let glyphRange = textView.layoutManager.glyphRange(for: textView.textContainer)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 180))
        let image = renderer.image { _ in
            textView.layoutManager.drawBackground(forGlyphRange: glyphRange, at: .zero)
            textView.layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: .zero)
        }
        XCTAssertGreaterThan(image.size.width, 0)
    }

    func testLiveMarkdownStyleSignatureTracksExternalReferenceDefinitions() {
        let emptySig = IPadLiveMarkdownUITextViewRepresentable.styleSignature(
            themeRawValue: "paper",
            fontSize: 17,
            lineSpacing: 6,
            useSerifFont: false,
            externalReferenceDefinitions: [:]
        )
        let refSigA = IPadLiveMarkdownUITextViewRepresentable.styleSignature(
            themeRawValue: "paper",
            fontSize: 17,
            lineSpacing: 6,
            useSerifFont: false,
            externalReferenceDefinitions: ["guide": "https://example.com/a", "docs": "https://example.com/docs"]
        )
        let refSigReordered = IPadLiveMarkdownUITextViewRepresentable.styleSignature(
            themeRawValue: "paper",
            fontSize: 17,
            lineSpacing: 6,
            useSerifFont: false,
            externalReferenceDefinitions: ["docs": "https://example.com/docs", "guide": "https://example.com/a"]
        )
        let refSigUpdated = IPadLiveMarkdownUITextViewRepresentable.styleSignature(
            themeRawValue: "paper",
            fontSize: 17,
            lineSpacing: 6,
            useSerifFont: false,
            externalReferenceDefinitions: ["guide": "https://example.com/b", "docs": "https://example.com/docs"]
        )
        XCTAssertNotEqual(emptySig, refSigA)
        XCTAssertEqual(refSigA, refSigReordered)
        XCTAssertNotEqual(refSigA, refSigUpdated)

        let mono1 = IPadLiveMarkdownFontCache.cachedMonospacedFont(size: 13, weight: .semibold)
        let mono2 = IPadLiveMarkdownFontCache.cachedMonospacedFont(size: 13, weight: .semibold)
        XCTAssertTrue(mono1 === mono2)
        let sys1 = IPadLiveMarkdownFontCache.cachedSystemFont(size: 12, weight: .semibold)
        let sys2 = IPadLiveMarkdownFontCache.cachedSystemFont(size: 12, weight: .semibold)
        XCTAssertTrue(sys1 === sys2)
        let digit1 = IPadLiveMarkdownFontCache.cachedMonospacedDigitFont(size: 16, weight: .semibold)
        let digit2 = IPadLiveMarkdownFontCache.cachedMonospacedDigitFont(size: 16, weight: .semibold)
        XCTAssertTrue(digit1 === digit2)
        XCTAssertFalse(digit1 === IPadLiveMarkdownFontCache.cachedSystemFont(size: 16, weight: .semibold))
        XCTAssertFalse(digit1 === IPadLiveMarkdownFontCache.cachedMonospacedFont(size: 16, weight: .semibold))
    }

    func testLiveMarkdownOpeningCodeFenceOutOfBoundsReturnsFalse() {
        let storage = NSTextStorage(string: "short")
        let staleDoc = LeafspanLiveMarkdownEngine.parse("```swift\nlet value = 42\n```")
        let theme = IPadLiveMarkdownTheme(
            bodyFontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            inkColor: .label,
            mutedInkColor: .secondaryLabel,
            syntaxRevealColor: .tertiaryLabel,
            accentColor: .systemBlue,
            linkColor: .systemBlue,
            codeBackgroundColor: .secondarySystemBackground,
            codeTextColor: .label,
            highlightBackgroundColor: .systemYellow
        )
        let handled = IPadLiveMarkdownStyler.applySelectionChangeStyling(
            to: storage,
            document: staleDoc,
            oldSelection: NSRange(location: 0, length: 0),
            oldIsFocused: true,
            newSelection: NSRange(location: 2, length: 0),
            newIsFocused: true,
            theme: theme
        )
        XCTAssertFalse(handled, "Out-of-bounds opening codeFence must fall back to full restyle instead of throwing NSRangeException")
    }

    func testLiveMarkdownFirstContentSampleFiltersHiddenFontAndStopsAtNewline() throws {
        let textView = LiveMarkdownUITextView.makeConfigured()
        textView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        textView.text = "- [ ] **bold**\n- [ ] \nNext"
        let theme = IPadLiveMarkdownTheme(
            bodyFontSize: 17,
            lineSpacing: 6,
            useSerifFont: false,
            inkColor: .label,
            mutedInkColor: .secondaryLabel,
            syntaxRevealColor: .tertiaryLabel,
            accentColor: .systemBlue,
            linkColor: .systemBlue,
            codeBackgroundColor: .secondarySystemBackground,
            codeTextColor: .label,
            highlightBackgroundColor: .systemYellow
        )
        _ = IPadLiveMarkdownStyler.applyLiveStyling(
            to: textView.textStorage,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        textView.layoutManager.ensureLayout(for: textView.textContainer)
        let lm = try XCTUnwrap(textView.layoutManager as? IPadLiveMarkdownLayoutManager)
        let ns = textView.textStorage.string as NSString

        let boldSample = lm.firstContentSample(after: NSRange(location: 0, length: 6), in: textView.textStorage, ns: ns)
        XCTAssertEqual(boldSample.index, ns.range(of: "bold").location, "Sample must skip hidden ** markers")
        XCTAssertGreaterThanOrEqual(boldSample.font?.pointSize ?? 0, 1.0)

        let emptyTaskRange = ns.range(of: "- [ ] \n")
        let emptySample = lm.firstContentSample(
            after: NSRange(location: emptyTaskRange.location, length: 5),
            in: textView.textStorage,
            ns: ns
        )
        XCTAssertNil(emptySample.font, "Sample must stop at newline instead of sampling next line")
    }

    func testLiveMarkdownRestyleIfNeededFastPathPreservesOffsetAndGuardsReentrancy() {
        var text = "# Heading\n\n" + (1...30).map { "Line \($0) with **bold** text." }.joined(separator: "\n")
        var selectionBox: Any? = nil
        var selectionRange = NSRange(location: 0, length: 0)
        var requestedFocus: NSRange? = nil
        let rep = IPadLiveMarkdownUITextViewRepresentable(
            text: .init(get: { text }, set: { text = $0 }),
            selectionBox: .init(get: { selectionBox }, set: { selectionBox = $0 }),
            selectionRange: .init(get: { selectionRange }, set: { selectionRange = $0 }),
            requestedFocusRange: .init(get: { requestedFocus }, set: { requestedFocus = $0 }),
            theme: IPadActiveTheme.from(preset: IPadThemePreset.allCases[0]),
            fontSize: 16,
            lineSpacing: 6,
            useSerifFont: false,
            onOpenLink: nil,
            isScrollEnabled: true
        )
        let coordinator = rep.makeCoordinator()
        let textView = LiveMarkdownUITextView.makeConfigured()
        textView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        textView.text = text
        textView.selectedRange = NSRange(location: 0, length: 0)
        coordinator.restyle(textView, focusedOverride: true)

        let targetOffset = CGPoint(x: 0, y: 120)
        textView.setContentOffset(targetOffset, animated: false)
        let line10Loc = (text as NSString).range(of: "Line 10").location
        textView.selectedRange = NSRange(location: line10Loc, length: 0)

        coordinator.restyleIfNeeded(textView)
        XCTAssertEqual(textView.contentOffset.y, targetOffset.y, accuracy: 0.5, "Fast-path restyleIfNeeded must preserve contentOffset")
    }
}
