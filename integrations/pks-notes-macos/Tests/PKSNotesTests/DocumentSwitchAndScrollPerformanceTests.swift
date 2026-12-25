import AppKit
import XCTest
import LeafspanShared
@testable import PKSNotes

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
}
