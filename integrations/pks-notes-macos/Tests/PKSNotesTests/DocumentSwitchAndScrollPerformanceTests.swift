import AppKit
import Combine
import XCTest
import LeafspanShared
@testable import PKSNotes

private actor NoOpPerfLibraryProvider: LibrarySearchProviding {
    func search(_ query: String, mode: String, limit: Int, excludeURI: String?) async throws -> [SearchHit] {
        []
    }
}

final class DocumentSwitchAndScrollPerformanceTests: XCTestCase {
    @MainActor
    func testPreviewSnapshotStoreSurvivesViewReconstructionAndEnforcesLRUAndValidation() {
        let store = MarkdownPreviewSnapshotStore(maxEntries: 2, registerGovernor: false)
        let sourceA = "# Note A\n\nBody A"
        let sourceB = "# Note B\n\nBody B"
        let sourceC = "# Note C\n\nBody C"

        let snapA = MarkdownPreviewSnapshot(
            identity: "/vault/a.md",
            revision: 1,
            matchID: nil,
            sections: MarkdownPreviewParsing.prepare(sourceA, match: nil),
            sectionedForNavigation: false
        )
        let snapB = MarkdownPreviewSnapshot(
            identity: "/vault/b.md",
            revision: 1,
            matchID: nil,
            sections: MarkdownPreviewParsing.prepare(sourceB, match: nil),
            sectionedForNavigation: true
        )
        let snapC = MarkdownPreviewSnapshot(
            identity: "/vault/c.md",
            revision: 1,
            matchID: nil,
            sections: MarkdownPreviewParsing.prepare(sourceC, match: nil),
            sectionedForNavigation: false
        )

        store.store(snapA, sourceLength: sourceA.utf8.count, sourceHash: sourceA.hashValue)
        store.store(snapB, sourceLength: sourceB.utf8.count, sourceHash: sourceB.hashValue)

        // Touch A so B becomes least-recently-used.
        let hitA = store.snapshot(
            for: "/vault/a.md",
            sourceLength: sourceA.utf8.count,
            sourceHash: sourceA.hashValue,
            matchID: nil
        )
        XCTAssertEqual(hitA?.identity, "/vault/a.md")

        // Modified source must miss even with same identity.
        let editedA = sourceA + " edited"
        XCTAssertNil(store.snapshot(
            for: "/vault/a.md",
            sourceLength: editedA.utf8.count,
            sourceHash: editedA.hashValue,
            matchID: nil
        ))

        // Anchor navigation requires sectioned snapshot.
        XCTAssertNil(store.snapshot(
            for: "/vault/a.md",
            sourceLength: sourceA.utf8.count,
            sourceHash: sourceA.hashValue,
            matchID: nil,
            requiresSectionedNavigation: true
        ))
        XCTAssertNotNil(store.snapshot(
            for: "/vault/b.md",
            sourceLength: sourceB.utf8.count,
            sourceHash: sourceB.hashValue,
            matchID: nil,
            requiresSectionedNavigation: true
        ))

        // Re-touch A, then insert C -> B is evicted, A and C remain.
        _ = store.snapshot(
            for: "/vault/a.md",
            sourceLength: sourceA.utf8.count,
            sourceHash: sourceA.hashValue,
            matchID: nil
        )
        store.store(snapC, sourceLength: sourceC.utf8.count, sourceHash: sourceC.hashValue)
        XCTAssertEqual(store.count, 2)
        XCTAssertNil(store.snapshot(
            for: "/vault/b.md",
            sourceLength: sourceB.utf8.count,
            sourceHash: sourceB.hashValue,
            matchID: nil
        ))
        XCTAssertNotNil(store.snapshot(
            for: "/vault/a.md",
            sourceLength: sourceA.utf8.count,
            sourceHash: sourceA.hashValue,
            matchID: nil
        ))
        XCTAssertNotNil(store.snapshot(
            for: "/vault/c.md",
            sourceLength: sourceC.utf8.count,
            sourceHash: sourceC.hashValue,
            matchID: nil
        ))
    }

    func testMediumMultiHeadingDocumentUsesLazyHeadingSections() {
        let paragraph = String(repeating: "SwiftUI scrolling performance relies on bounded lazy virtualization. ", count: 14)
        let source = """
        # Medium Document

        ## Overview
        \(paragraph)

        ## Architecture
        \(paragraph)

        ## Benchmarks
        \(paragraph)
        """
        XCTAssertGreaterThanOrEqual(source.utf8.count, 2_400)
        XCTAssertLessThan(source.utf8.count, 8_000)

        let prepared = MarkdownPreviewParsing.preparation(source, match: nil)
        XCTAssertTrue(prepared.sectionedForNavigation)
        XCTAssertGreaterThanOrEqual(prepared.sections.count, 4)
    }

    @MainActor
    func testHeadingLocationStoreTracksAppKitClipViewScrollWithoutGeometryReaderChurn() {
        let headings = MarkdownOutline.scrollHeadings(in: """
        # Doc
        ## Alpha
        ## Beta
        """)
        let titles = Dictionary(uniqueKeysWithValues: headings.map { ($0.id, MarkdownScrollOutlineTracking.title(for: $0)) })
        let store = MarkdownHeadingLocationStore()
        store.configure(headings: headings, titles: titles, viewportHeight: 400)
        store.replace(with: [
            MarkdownHeadingLocation(id: UUID(), title: titles[headings[0].id]!, level: 2, sectionID: headings[0].sectionID, y: 60),
            MarkdownHeadingLocation(id: UUID(), title: titles[headings[1].id]!, level: 2, sectionID: headings[1].sectionID, y: 520)
        ])

        final class FlippedDocView: NSView {
            override var isFlipped: Bool { true }
        }
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let docView = FlippedDocView(frame: NSRect(x: 0, y: 0, width: 600, height: 1600))
        scrollView.documentView = docView

        store.attachScrollView(scrollView)
        XCTAssertEqual(store.activeHeadingID, headings[0].id)

        // Scroll past Beta (y = 520) with threshold = max(80, 400 * 0.25) = 100 -> originY >= 420.
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 480))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: scrollView.contentView)

        XCTAssertEqual(store.activeHeadingID, headings[1].id)
        XCTAssertGreaterThanOrEqual(store.scrollActivity, 1)
        store.detachScrollView()
    }

    func testMightContainRichBlockSkipsPlainCodeBlocksAndDetectsRichBlocks() {
        let plainCodeDoc = """
        # Engineering Notes

        ```swift
        struct FastScroll {
            let fps = 120
        }
        ```

        ```python
        print("hello world")
        ```
        """
        XCTAssertFalse(LiveMarkdownTextEditor.mightContainRichBlock(plainCodeDoc))
        XCTAssertEqual(LiveMarkdownTextEditor.eagerSegmentThreshold, 28)

        XCTAssertTrue(LiveMarkdownTextEditor.mightContainRichBlock("```mermaid\ngraph TD\nA-->B\n```"))
        XCTAssertTrue(LiveMarkdownTextEditor.mightContainRichBlock("```latex\nE = mc^2\n```"))
        XCTAssertTrue(LiveMarkdownTextEditor.mightContainRichBlock("```tex\nx^2\n```"))
        XCTAssertTrue(LiveMarkdownTextEditor.mightContainRichBlock("![Diagram](assets/fig.png)"))
        XCTAssertTrue(LiveMarkdownTextEditor.mightContainRichBlock("$$\nx^2 + y^2 = z^2\n$$"))
        XCTAssertTrue(LiveMarkdownTextEditor.mightContainRichBlock("| A | B |\n|---|---|\n| 1 | 2 |"))
    }

    func testLiveMarkdownParsedDocumentCacheReusesIdenticalParseAndSeparatesRefs() {
        LiveMarkdownParsedDocumentCache.clear()
        let source = "# Title\n\nParagraph with [ref][k1] and **bold**."
        let first = LiveMarkdownParsedDocumentCache.parse(source)
        let second = LiveMarkdownParsedDocumentCache.parse(source)
        XCTAssertEqual(first.lines.count, second.lines.count)
        XCTAssertEqual(first.source, second.source)

        let withRefs = LiveMarkdownParsedDocumentCache.parse(
            source,
            externalReferenceDefinitions: ["k1": "https://example.com"]
        )
        let withoutRefLinks = first.lines.flatMap(\.inlineSpans).filter {
            if case .link = $0 { return true }
            return false
        }
        let withRefLinks = withRefs.lines.flatMap(\.inlineSpans).filter {
            if case .link = $0 { return true }
            return false
        }
        XCTAssertEqual(withoutRefLinks.count, 0)
        XCTAssertEqual(withRefLinks.count, 1)
    }

    @MainActor
    func testLiveMarkdownNSTextViewCopyButtonsOnlyMaterializeNearVisibleViewport() {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 320))
        let textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 320))
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 640, height: CGFloat.greatestFiniteMagnitude)
        scrollView.documentView = textView

        let spacer = String(repeating: "Line of prose keeping layout tall enough to scroll.\n", count: 160)
        let content = """
        # Top

        ```swift
        let nearTop = true
        ```

        \(spacer)

        ```swift
        let farBelow = true
        ```
        """
        textView.string = content
        let theme = LiveMarkdownCoordinatorSupport.makeLiveTheme(.leafspan, fontSize: 15, lineSpacing: 5)
        let result = MacLiveMarkdownStyler.applyLiveStyling(
            to: textView.textStorage!,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: true
        )
        XCTAssertEqual(result?.fencedCodeBlocks.count, 2)
        textView.refreshCodeBlockCopyButtons(precomputedBlocks: result?.fencedCodeBlocks ?? [])

        // Only the top near-visible block should have a copy button mounted while scrolled to top.
        let copyButtons = textView.subviews.filter { $0.accessibilityIdentifier() == "leafspan.liveCodeBlock.copy" }
        XCTAssertEqual(copyButtons.count, 1)
    }

    @MainActor
    func testResolveActiveSegmentStatePreventsStaleSegmentsOnDocumentSwitch() {
        let docA = "# Note A\n\n```mermaid\ngraph TD\nA-->B\n```\n"
        let docB = "# Note B\n\nPlain prose without rich blocks."
        let parsedA = LiveMarkdownParsedDocumentCache.parse(docA).richBlocks
        let segsA = MacLiveDocumentSegment.split(text: docA, richBlocks: parsedA)
        XCTAssertFalse(parsedA.isEmpty)

        // Switching from segmented docA to plain docB before onChange fires must immediately resolve plain state.
        let resolvedB = LiveMarkdownTextEditor.resolveActiveSegmentState(
            text: docB,
            effectiveDocumentIdentity: "/vault/b.md",
            cachedSegmentsDocumentIdentity: "/vault/a.md",
            cachedRichBlocks: parsedA,
            cachedSegments: segsA,
            cachedReferenceDefinitions: ["old": "https://example.com"]
        )
        XCTAssertTrue(resolvedB.richBlocks.isEmpty)
        XCTAssertTrue(resolvedB.segments.isEmpty)
        XCTAssertTrue(resolvedB.referenceDefinitions.isEmpty)
    }

    @MainActor
    func testSegmentHeightCachePreservesExactHeightForUpwardLazyScrollAndInvalidatesOnEdit() {
        LiveMarkdownSegmentHeightCache.clear()
        let docID = "/vault/long.md"
        let segID = "mac-text-seg-0"
        let text = "Paragraph 1\n\nParagraph 2"
        LiveMarkdownSegmentHeightCache.store(412, documentIdentity: docID, stableID: segID, text: text)
        XCTAssertEqual(
            LiveMarkdownSegmentHeightCache.height(documentIdentity: docID, stableID: segID, text: text),
            412
        )
        XCTAssertNil(
            LiveMarkdownSegmentHeightCache.height(documentIdentity: docID, stableID: segID, text: text + "!")
        )
    }

    @MainActor
    func testCopyButtonScrollTrackerDefersRepositionUntilLiveScrollEnds() {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 320))
        final class TallView: NSView { override var isFlipped: Bool { true } }
        let docView = TallView(frame: NSRect(x: 0, y: 0, width: 640, height: 2400))
        scrollView.documentView = docView

        let tracker = LiveMarkdownCopyButtonScrollTracker()
        var settledCount = 0
        tracker.update(scrollView: scrollView, active: true) {
            settledCount += 1
        }

        // Start live scroll: bounds changes during live scroll must NOT mutate subviews mid-scroll.
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 400))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 120))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        XCTAssertEqual(settledCount, 0)

        // End live scroll: flushes once cleanly.
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
        XCTAssertEqual(settledCount, 1)
        tracker.detach()
    }

    @MainActor
    func testOverlayScrollerPreservesOverlayStyleAndPreventsTextViewLayoutOscillation() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        let scrollView = LeafspanVerticalScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.layoutInsets = LiveMarkdownEditorLayoutInsets(
            contentWidth: 720,
            horizontalInset: 40,
            trailingMinimumInset: 40,
            topInset: 24,
            bottomInset: 48
        )

        let textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        textView.postsFrameChangedNotifications = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 720, height: CGFloat.greatestFiniteMagnitude)
        scrollView.documentView = textView
        LeafspanScrollChrome.apply(to: scrollView)

        XCTAssertEqual(
            scrollView.scrollerStyle,
            .overlay,
            "Custom LeafspanOverlayScroller must remain overlay-compatible; falling back to .legacy causes 100% CPU TextKit layout oscillation."
        )
        if let vScroller = scrollView.verticalScroller {
            XCTAssertTrue(
                type(of: vScroller).isCompatibleWithOverlayScrollers,
                "LeafspanOverlayScroller must override isCompatibleWithOverlayScrollers == true."
            )
        } else {
            XCTFail("Expected vertical scroller to be installed.")
        }

        window.contentView = scrollView
        let docA = Self.makePlainMarkdownDocument(sectionCount: 40, label: "DocA")
        let docB = Self.makePlainMarkdownDocument(sectionCount: 40, label: "DocB")
        let theme = LiveMarkdownCoordinatorSupport.makeLiveTheme(.leafspan, fontSize: 15, lineSpacing: 5)

        textView.applyNoteSwitchText(docA)
        _ = MacLiveMarkdownStyler.applyLiveStyling(
            to: textView.textStorage!,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        scrollView.syncDocumentLayout(force: true)
        scrollView.tile()
        window.layoutIfNeeded()

        let settledClipWidth = scrollView.contentView.frame.width
        XCTAssertEqual(settledClipWidth, 900, accuracy: 0.5)
        @MainActor final class WidthTracker {
            var lastWidth: CGFloat
            var changeCount = 0
            init(lastWidth: CGFloat) { self.lastWidth = lastWidth }
        }
        let widthTracker = WidthTracker(lastWidth: textView.frame.width)
        let frameObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: textView,
            queue: .main
        ) { [weak textView] _ in
            MainActor.assumeIsolated {
                guard let w = textView?.frame.width else { return }
                if abs(w - widthTracker.lastWidth) > 0.5 {
                    widthTracker.changeCount += 1
                    widthTracker.lastWidth = w
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(frameObserver) }

        // Simulate repeated layout/tile/display cycles and switching documents after deep scroll.
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 1200))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        for _ in 0..<8 {
            scrollView.tile()
            scrollView.layoutSubtreeIfNeeded()
            scrollView.syncDocumentLayout(force: false)
        }
        textView.applyNoteSwitchText(docB)
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        _ = MacLiveMarkdownStyler.applyLiveStyling(
            to: textView.textStorage!,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        for _ in 0..<8 {
            scrollView.tile()
            scrollView.layoutSubtreeIfNeeded()
            scrollView.syncDocumentLayout(force: false)
        }

        XCTAssertEqual(scrollView.scrollerStyle, .overlay)
        XCTAssertEqual(scrollView.contentView.frame.width, settledClipWidth, accuracy: 0.5)
        XCTAssertEqual(
            widthTracker.changeCount,
            0,
            "Document switch and repeated scroll/tile cycles must never oscillate NSTextView width."
        )
    }

    @MainActor
    func testPlainMarkdown100KBSwitchColdAndWarmPerformanceBudget() {
        LiveMarkdownParsedDocumentCache.clear()
        let docA = Self.makePlainMarkdownDocument(sectionCount: 145, label: "Alpha")
        let docB = Self.makePlainMarkdownDocument(sectionCount: 145, label: "Beta")
        XCTAssertGreaterThanOrEqual(docA.utf8.count, 100_000)
        XCTAssertGreaterThanOrEqual(docB.utf8.count, 100_000)

        let scrollView = LeafspanVerticalScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
        let textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 720, height: CGFloat.greatestFiniteMagnitude)
        scrollView.documentView = textView
        LeafspanScrollChrome.apply(to: scrollView)
        let theme = LiveMarkdownCoordinatorSupport.makeLiveTheme(.leafspan, fontSize: 15, lineSpacing: 5)

        func performSwitch(to content: String) -> MacLiveMarkdownStylingResult? {
            textView.applyNoteSwitchText(content)
            if scrollView.contentView.bounds.origin != .zero {
                scrollView.contentView.scroll(to: .zero)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
            let result = MacLiveMarkdownStyler.applyLiveStyling(
                to: textView.textStorage!,
                selection: NSRange(location: 0, length: 0),
                theme: theme,
                isFocused: false
            )
            textView.activeDecorations = result?.presentDecorations ?? []
            textView.refreshCodeBlockCopyButtons(precomputedBlocks: result?.fencedCodeBlocks ?? [])
            return result
        }

        let (coldResult, coldMs) = LeafspanPerfSignpost.measure(.markdownRender, label: "MacMDPlain100KCold") {
            performSwitch(to: docA)
        }
        XCTAssertNotNil(coldResult)
        _ = performSwitch(to: docB)

        // Warm switch back to docA (hits LiveMarkdownParsedDocumentCache).
        let (warmResult, warmMs) = LeafspanPerfSignpost.measure(.markdownRender, label: "MacMDPlain100KWarm") {
            performSwitch(to: docA)
        }
        XCTAssertNotNil(warmResult)

        let coldBudgetMs = 600.0
        let warmBudgetMs = 350.0
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "macos_md_switch_plain_100kb_cold",
            milliseconds: coldMs,
            budgetMilliseconds: coldBudgetMs
        ))
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "macos_md_switch_plain_100kb_warm",
            milliseconds: warmMs,
            budgetMilliseconds: warmBudgetMs
        ))
        XCTAssertLessThan(coldMs, coldBudgetMs, "100KB cold plain Markdown switch exceeded budget")
        XCTAssertLessThan(warmMs, warmBudgetMs, "100KB warm plain Markdown switch exceeded budget")
    }

    @MainActor
    func testRichBenchmarkDocumentSwitchColdAndWarmPerformanceBudget() {
        LiveMarkdownParsedDocumentCache.clear()
        // Verify tightened pipe-table pre-check skips prose with pipes / wiki-links.
        XCTAssertFalse(LiveMarkdownTextEditor.mightContainRichBlock("# Note\n\nSee [[Other Note|Alias]] and a || b.\n"))
        XCTAssertTrue(LiveMarkdownTextEditor.mightContainRichBlock("| A | B |\n|:---|---:|\n| 1 | 2 |\n"))

        let richDocA = Self.makeRichBenchmarkMarkdownDocument(label: "ArchA")
        let richDocB = Self.makeRichBenchmarkMarkdownDocument(label: "ArchB")
        let liveTheme = LiveMarkdownCoordinatorSupport.makeLiveTheme(.leafspan, fontSize: 15, lineSpacing: 5)

        func performSegmentedPrepare(_ source: String) -> (segmentCount: Int, tableCellCount: Int) {
            let structure = LiveMarkdownParsedDocumentCache.structure(for: source)
            var cells = 0
            for seg in structure.segments {
                switch seg {
                case .text(_, _, let slice):
                    let storage = NSTextStorage(string: slice)
                    _ = MacLiveMarkdownStyler.applyLiveStyling(
                        to: storage,
                        selection: NSRange(location: 0, length: 0),
                        theme: liveTheme,
                        externalReferenceDefinitions: structure.referenceDefinitions,
                        isFocused: false
                    )
                case .rich(let block):
                    if case .table(let table) = block.kind {
                        for header in table.headers {
                            _ = MacLiveInlineTableFormatter.attributedCell(header, isHeader: true, theme: .leafspan)
                            cells += 1
                        }
                        for row in table.rows {
                            for cell in row {
                                _ = MacLiveInlineTableFormatter.attributedCell(cell, isHeader: false, theme: .leafspan)
                                cells += 1
                            }
                        }
                    }
                }
            }
            return (structure.segments.count, cells)
        }

        let (coldStats, coldMs) = LeafspanPerfSignpost.measure(.markdownRender, label: "MacMDRichCold") {
            performSegmentedPrepare(richDocA)
        }
        XCTAssertGreaterThan(coldStats.segmentCount, 10)
        XCTAssertGreaterThan(coldStats.tableCellCount, 40)

        _ = performSegmentedPrepare(richDocB)

        let (warmStats, warmMs) = LeafspanPerfSignpost.measure(.markdownRender, label: "MacMDRichWarm") {
            performSegmentedPrepare(richDocA)
        }
        XCTAssertEqual(warmStats.segmentCount, coldStats.segmentCount)

        let coldBudgetMs = 300.0
        let warmBudgetMs = 120.0
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "macos_md_switch_rich_doc_cold",
            milliseconds: coldMs,
            budgetMilliseconds: coldBudgetMs
        ))
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "macos_md_switch_rich_doc_warm",
            milliseconds: warmMs,
            budgetMilliseconds: warmBudgetMs
        ))
        XCTAssertLessThan(coldMs, coldBudgetMs, "Rich Markdown cold switch exceeded budget")
        XCTAssertLessThan(warmMs, warmBudgetMs, "Rich Markdown warm switch exceeded budget")
    }

    @MainActor
    func testCachedNotesModelDocumentSwitchLatencyAndZeroTransientDirty() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-SwitchPerf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var noteURLs: [URL] = []
        for idx in 0..<14 {
            let fileURL = root.appendingPathComponent("Note_\(idx).md")
            let body = Self.makePlainMarkdownDocument(sectionCount: idx < 2 ? 25 : 4, label: "N\(idx)")
            try body.write(to: fileURL, atomically: true, encoding: .utf8)
            noteURLs.append(fileURL)
        }

        let model = NotesModel(libraryProvider: NoOpPerfLibraryProvider())
        XCTAssertTrue(model.openWorkspace(root))

        // Populate recent notes (12 items) and warm noteCache for notes 0 and 1.
        for url in noteURLs.prefix(12).reversed() {
            model.openFile(url)
            let deadline = ProcessInfo.processInfo.systemUptime + 2.0
            while model.selected?.standardizedFileURL != url.standardizedFileURL && ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertEqual(model.selected?.standardizedFileURL, url.standardizedFileURL)
        }

        var transientDirtyCount = 0
        var contentPublishCount = 0
        let cancellable = model.documentContentState.objectWillChange.sink { _ in
            contentPublishCount += 1
        }
        defer { cancellable.cancel() }

        let noteA = noteURLs[0]
        let noteB = noteURLs[1]
        var switchTimesMs: [Double] = []
        for step in 0..<20 {
            let target = (step % 2 == 0) ? noteB : noteA
            let beforePublish = contentPublishCount
            let (_, dtMs) = LeafspanPerfSignpost.measure(.markdownLoad, label: "MacModelCachedSwitch") {
                model.openFile(target)
                if model.isDirty || model.documentContentState.isDirty {
                    transientDirtyCount += 1
                }
            }
            switchTimesMs.append(dtMs)
            XCTAssertEqual(model.selected?.standardizedFileURL, target.standardizedFileURL, "Cached switch must complete synchronously")
            XCTAssertFalse(model.loadingNote, "Cached switch must not flash loadingNote")
            XCTAssertEqual(
                contentPublishCount - beforePublish,
                1,
                "Each cached note switch must emit exactly one documentContentState notification."
            )
        }

        XCTAssertEqual(transientDirtyCount, 0, "Note switch must never expose a transient isDirty == true state")
        let sorted = switchTimesMs.sorted()
        let p95 = sorted[Int((Double(sorted.count - 1) * 0.95).rounded(.up))]
        let budgetMs = 25.0
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "macos_md_model_switch_cached_p95",
            milliseconds: p95,
            budgetMilliseconds: budgetMs
        ))
        XCTAssertLessThan(p95, budgetMs, "Cached NotesModel.openFile P95 exceeded \(budgetMs) ms budget")
    }

    func testCodeSyntaxHighlighter10KBPerformanceAndParity() {
        var lines: [String] = []
        lines.reserveCapacity(400)
        for i in 0..<100 {
            lines.append("func compute\(i)(value: Int) -> String { // trailing comment \(i)")
            lines.append("    let result = \(i) + 3.14")
            lines.append("    return \"http://example.com // not a comment \(i)\"")
            lines.append("}")
        }
        let code = lines.joined(separator: "\n")
        let storage = NSTextStorage(string: code)
        let ns = code as NSString
        let theme = LiveMarkdownCoordinatorSupport.makeLiveTheme(.leafspan, fontSize: 15, lineSpacing: 5)

        let (_, elapsedMs) = LeafspanPerfSignpost.measure(.markdownRender, label: "MacCodeHighlight10KB") {
            storage.beginEditing()
            var cursor = 0
            while cursor < ns.length {
                let lr = ns.lineRange(for: NSRange(location: cursor, length: 0))
                let contentLen = (lr.length > 0 && ns.character(at: NSMaxRange(lr) - 1) == 10) ? lr.length - 1 : lr.length
                LiveMarkdownCodeSyntaxHighlighter.apply(
                    in: storage,
                    nsText: ns,
                    lineRange: NSRange(location: lr.location, length: contentLen),
                    language: "swift",
                    theme: theme
                )
                cursor = NSMaxRange(lr)
            }
            storage.endEditing()
        }

        // Verify parity: keyword gets accentColor, comment gets mutedInkColor, string protects "//" inside quotes.
        let funcLoc = ns.range(of: "func").location
        XCTAssertEqual(storage.attribute(.foregroundColor, at: funcLoc, effectiveRange: nil) as? NSColor, theme.accentColor)
        let commentLoc = ns.range(of: "// trailing comment 0").location
        XCTAssertEqual(storage.attribute(.foregroundColor, at: commentLoc, effectiveRange: nil) as? NSColor, theme.mutedInkColor)
        let insideStringSlashLoc = ns.range(of: "// not a comment 0").location
        XCTAssertNotEqual(storage.attribute(.foregroundColor, at: insideStringSlashLoc, effectiveRange: nil) as? NSColor, theme.mutedInkColor)

        let budgetMs = 80.0
        print(LeafspanPerfSignpost.formatMetricLine(
            metric: "macos_md_code_highlight_10kb",
            milliseconds: elapsedMs,
            budgetMilliseconds: budgetMs
        ))
        XCTAssertLessThan(elapsedMs, budgetMs, "10KB single-pass code syntax highlight exceeded budget")
    }

    private static func makePlainMarkdownDocument(sectionCount: Int, label: String) -> String {
        var chunks: [String] = ["# \(label) Engineering Handbook\n"]
        chunks.reserveCapacity(sectionCount + 1)
        for idx in 1...sectionCount {
            chunks.append("""
            ## \(label) Section \(idx): Rendering & State Architecture

            Paragraph with **bold emphasis**, *italic styling*, `inlineCode_\(idx)`, and [documentation link](https://example.com/\(label)/\(idx)).
            Additional Chinese and English mixed prose 用于模拟真实知识库文档中常见的多语言段落排版与换行计算，包含 `NSTextStorage`、CoreText 与缓存命中路径说明。

            - [x] Completed milestone \(idx) for \(label)
            - [ ] Pending follow-up task \(idx)
              - Nested bullet with **strong** token and `flag_\(idx)`

            > Architecture note \(idx): keep non-contiguous layout enabled and avoid synchronous main-thread I/O.

            ```swift
            struct Worker_\(idx) {
                let limit = \(idx * 16) // bounded batch size
                func run() -> String {
                    return "ok-\(idx)"
                }
            }
            ```
            """)
        }
        return chunks.joined(separator: "\n\n")
    }

    @MainActor
    func testOverlayScrollerCompatibilityAndZeroRelayoutOnWikilinkNoteScroll() {
        let wikilinkNote = """
        # Spring Boot 4 + Java 21 升级学习路线

        > 升级的目标不是“让代码在新版本编译”，而是证明：**旧系统依赖的业务语义在新版本仍然成立。**

        ## 六层判断模型

        ### 1. 运行时层
        确认 Java、Maven compiler、CI/Jenkins、Docker runtime、生产 JVM 使用一致的目标版本。

        ### 2. 依赖层
        确认 Spring Boot BOM、Spring Framework、Spring Cloud、Spring Batch、Spring Security 与三方库处于兼容组合。

        ### 3. 编译层
        处理 package move、removed API、方法签名、类型继承变化。

        ### 4. 容器层
        启动 ApplicationContext，追踪自动配置条件、Bean 来源、Bean implementation 和候选冲突。

        ### 5. 行为层
        验证 JSON、事务、Batch metadata、Security Filter Chain、Job 启动方式是否仍与旧系统一致。

        ### 6. 生产层
        验证多实例、数据库锁、调度、restart、容器、日志、监控、回滚与 CI/CD。

        ## 当前项目学习顺序

        1. [[技术学习/Java与Spring/Spring学习/05-Spring Batch/01-JobRepository与Batch元数据持久化|JobRepository 与持久化语义]]
        2. [[技术学习/Java与Spring/Spring学习/09-升级与迁移/03-Spring-Batch-5到6-JobRepository数据库迁移|Spring Batch 5 → 6 数据库迁移]]
        3. [[技术学习/Java与Spring/Spring学习/09-升级与迁移/01-POM升级-依赖模型与迁移判断|POM 依赖模型与迁移判断]]
        4. [[技术学习/Java与Spring/Spring学习/09-升级与迁移/02-JSON-Starter与Jackson-2到3迁移|JSON Starter 与 Jackson 2 → 3]]

        ## 与升级相关的非 Spring 基础知识

        - [[技术学习/工程排障/Java构建与测试/01-Maven生命周期-Surefire与Failsafe|Maven 生命周期与 Surefire]]：先理解测试如何启动。
        - [[技术学习/Java虚拟机/01-Java-Agent-Instrumentation与Mockito-inline|Java Agent 与 Mockito Inline]]：补齐 JDK 21 动态 Agent 警告原理。
        - [[技术学习/架构与分布式/分布式锁/01-分布式锁原理与ShedLock|分布式锁与 ShedLock]]：从跨节点协调与幂等性判断调度升级。
        """

        XCTAssertFalse(
            LiveMarkdownTextEditor.mightContainRichBlock(wikilinkNote),
            "Wiki-link pipes ([[path|alias]]) without GFM table separators must not trigger rich-block scans"
        )

        let scrollView = LeafspanVerticalScrollView(frame: NSRect(x: 0, y: 0, width: 860, height: 420))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false

        let textView = LiveMarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 860, height: 420))
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 720, height: CGFloat.greatestFiniteMagnitude)
        textView.string = wikilinkNote

        scrollView.documentView = textView
        LeafspanScrollChrome.apply(to: scrollView)
        NotesGeometry.configureMarkdownEditorTextView(textView)

        let vScroller = try? XCTUnwrap(scrollView.verticalScroller)
        XCTAssertNotNil(vScroller)
        if let vScroller {
            XCTAssertTrue(type(of: vScroller).isCompatibleWithOverlayScrollers)
        }
        XCTAssertEqual(scrollView.scrollerStyle, .overlay)
        XCTAssertEqual(scrollView.horizontalScrollElasticity, .none)
        XCTAssertEqual(
            textView.layoutManager?.allowsNonContiguousLayout,
            false,
            "Normal notes (< 24K UTF-16 chars) should use contiguous layout to avoid per-scroll layout holes"
        )

        scrollView.layoutInsets = LiveMarkdownEditorLayoutInsets(
            contentWidth: 720,
            horizontalInset: 24,
            trailingMinimumInset: 28,
            topInset: 24,
            bottomInset: 24
        )
        let theme = LiveMarkdownCoordinatorSupport.makeLiveTheme(.paper, fontSize: 15, lineSpacing: 5)
        _ = MacLiveMarkdownStyler.applyLiveStyling(
            to: textView.textStorage!,
            selection: NSRange(location: 0, length: 0),
            theme: theme,
            isFocused: false
        )
        scrollView.layoutSubtreeIfNeeded()
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(for: tc)
        }

        let initialWidth = textView.frame.width
        let initialClipWidth = scrollView.contentView.bounds.width
        let maxY = max(0, textView.frame.height - scrollView.contentView.bounds.height)
        XCTAssertGreaterThan(maxY, 100, "Fixture note should exceed viewport height to exercise vertical scrolling")

        // Simulate 60 smooth scroll steps down and up; clipView & textView width must never oscillate.
        for step in 0...60 {
            let progress = step <= 30 ? CGFloat(step) / 30.0 : CGFloat(60 - step) / 30.0
            let y = maxY * progress
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            scrollView.syncDocumentLayout(force: false)
            XCTAssertEqual(scrollView.contentView.bounds.width, initialClipWidth, accuracy: 0.5)
            XCTAssertEqual(textView.frame.width, initialWidth, accuracy: 0.5)
            XCTAssertEqual(scrollView.contentView.bounds.origin.x, 0, accuracy: 0.1)
        }

        // Visible UTF-16 offset lookup works directly via NSLayoutManager without a window hit-test.
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 0))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        let topOffset = NotesGeometry.visibleUTF16Offset(in: textView)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY * 0.75))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        let lowerOffset = NotesGeometry.visibleUTF16Offset(in: textView)
        XCTAssertNotNil(topOffset)
        XCTAssertNotNil(lowerOffset)
        if let topOffset, let lowerOffset {
            XCTAssertGreaterThan(lowerOffset, topOffset)
        }

        // Verify threshold enables non-contiguous layout for genuinely large documents (>= 24K chars).
        NotesGeometry.syncNonContiguousLayout(for: textView, utf16Length: NotesGeometry.nonContiguousLayoutUTF16Threshold)
        XCTAssertEqual(textView.layoutManager?.allowsNonContiguousLayout, true)
    }

    private static func makeRichBenchmarkMarkdownDocument(label: String) -> String {
        """
        # \(label) 长文档渲染与切换压测基准

        > 本文档模拟真实知识库长文档：混合表格、Mermaid 流程图、公式与代码块。

        - [x] 首屏文字优先
        - [ ] 连续切换 10 次 CPU 回落

        $$T_{\\text{switch}} = T_{\\text{io}} + T_{\\text{parse}} + T_{\\text{layout}}$$

        | 策略 | 首屏延迟 | 滚动稳定性 | 图表体验 | 复杂度 | 推荐场景 |
        | --- | --- | --- | --- | --- | --- |
        | 全量阻塞 | 高 | 稳 | 一次到位 | 低 | 短文档 |
        | **首屏优先 + 缓存** | **极低 (16-50ms)** | **高** | **平滑淡入** | **中** | **默认推荐** |
        | 仅解析一屏 | 极低 | 中 | 需补解析 | 高 | 超长日志 |

        ```mermaid
        flowchart TD
            A["点击侧边栏 .md"] --> B{"命中缓存?"}
            B -- "是" --> C["瞬时切换"]
            B -- "否" --> D["后台读取"]
        ```

        ```swift
        struct SwitchFrame_\(label) {
            let revision = 42 // current frame
            func render() -> String { return "ready" }
        }
        ```

        | 编号 | 场景 | 文件大小 | 表格数 | 图表数 | 代码块 | 公式 | 预期首屏 |
        | --- | --- | --- | --- | --- | --- | --- | --- |
        | T01 | 纯文本短笔记 | 2 KB | 0 | 0 | 0 | 0 | < 16 ms |
        | T02 | 技术源码索引 | 28 KB | 3 | 1 | 6 | 0 | < 30 ms |
        | T03 | 架构设计长文 | 65 KB | 5 | 4 | 8 | 2 | < 50 ms |
        | T04 | 多表数据对比 | 110 KB | 12 | 2 | 4 | 4 | < 60 ms |
        | T05 | 富媒体双栏 | 80 KB | 4 | 3 | 5 | 3 | < 60 ms |
        | T06 | 云端未下载 | 40 KB | 2 | 2 | 2 | 0 | 下载提示 |

        ```mermaid
        sequenceDiagram
            participant U as 用户
            participant UI as 主线程
            U->>UI: 切换文档
            UI-->>U: 首帧呈现
        ```

        ## 深度排版验证

        - 一级条目：主线程切换预算控制在 **16ms** 内
          - 二级条目：缓存解析与分段结果
            - 三级条目：避免无谓的全量 `AttributedString(markdown:)`

        $$H_{\\text{est}} = \\min(520,\\; 140 + 18 \\cdot L)$$

        | 症状 | 根因 | 排查 | 修复 |
        | --- | --- | --- | --- |
        | 切换卡顿 | Legacy scroller 回退触发重排死循环 | `sample` | 覆写 `isCompatibleWithOverlayScrollers` |
        | 闲置 CPU 100% | TextKit 宽度抖动 | 监控 `setFrameSize` | 保持 `.overlay` 与零宽度抖动 |
        | 表格加载慢 | 全部单元格走 Markdown 解析 | Profiler | 纯文本单元格直通 `AttributedString` |
        """
    }
}
