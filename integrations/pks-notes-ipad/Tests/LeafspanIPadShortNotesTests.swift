import Foundation
import LeafspanShared
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadShortNotesTests: XCTestCase {
    private var tempWorkspace: URL!

    override func setUp() async throws {
        try await super.setUp()
        tempWorkspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanShortNotesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempWorkspace, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tempWorkspace {
            try? FileManager.default.removeItem(at: tempWorkspace)
        }
        try await super.tearDown()
    }

    private func waitUntilScanned(_ coordinator: IPadWorkspaceCoordinator, expectedShortNotes: Int = 0) async {
        for _ in 0..<200 {
            if !coordinator.isLoadingWorkspace && !coordinator.documents.isEmpty && coordinator.shortNotes.count >= expectedShortNotes {
                return
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func testQuickCaptureCreatesAtomicShortNoteAndPinPromoteLifecycle() async throws {
        let seed = tempWorkspace.appendingPathComponent("Seed.md")
        try "# Seed".write(to: seed, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        let doc = coordinator.quickCapture(
            text: "Voice captured idea about iOS widgets",
            title: "",
            tags: ["idea", "widget"],
            openAfterSave: false,
            source: "voice"
        )
        XCTAssertNotNil(doc)
        XCTAssertTrue(doc?.url.path.contains("/Short Notes/") == true)
        await waitUntilScanned(coordinator, expectedShortNotes: 1)
        XCTAssertEqual(coordinator.shortNotes.count, 1)
        XCTAssertEqual(coordinator.shortNotes.first?.source, "voice")

        if let noteURL = doc?.url {
            let pinned = try IPadShortNoteService.togglePin(at: noteURL)
            XCTAssertTrue(pinned)
            await coordinator.refreshShortNotes()?.value
            XCTAssertEqual(coordinator.shortNotes.first?.isPinned, true)

            let promotedURL = try IPadShortNoteService.promoteToLongNote(at: noteURL, workspaceRoot: tempWorkspace)
            XCTAssertFalse(promotedURL.path.contains("/Short Notes/"))
            XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: promotedURL.path))
        }
    }

    func testLegacyQuickCaptureMigrationAndNamedQuickCapture() async throws {
        let legacyURL = tempWorkspace.appendingPathComponent("Quick Capture.md")
        let legacyMarkdown = """
        # Quick Capture

        - **2026-12-14 09:00** First legacy note #inbox
        - **2026-12-14 10:30** Second legacy note #reading
        """
        try legacyMarkdown.write(to: legacyURL, atomically: true, encoding: .utf8)

        XCTAssertTrue(IPadShortNoteService.hasLegacyQuickCapture(in: tempWorkspace))
        let migratedCount = try IPadShortNoteService.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: tempWorkspace)
        XCTAssertEqual(migratedCount, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator, expectedShortNotes: 2)
        XCTAssertEqual(coordinator.shortNotes.count, 2)

        let namedDoc = coordinator.quickCapture(
            text: "Full article draft",
            title: "Named Note",
            tags: ["writing"],
            openAfterSave: true
        )
        XCTAssertNotNil(namedDoc)
        XCTAssertTrue(namedDoc?.url.path.contains("/Short Notes/") == true)
        XCTAssertEqual(coordinator.selectedDocument?.url, namedDoc?.url)
        if let namedURL = namedDoc?.url {
            let content = try String(contentsOf: namedURL, encoding: .utf8)
            XCTAssertTrue(content.contains("type: short-note"))
            XCTAssertTrue(content.contains("# Named Note"))
        }
    }

    func testLiveDocumentSegmentSplittingPreservesTextAndRichBlocks() {
        let markdown = """
        # Architecture

        Intro paragraph.

        ```mermaid
        flowchart LR
            A --> B
        ```

        Middle note.

        $$
        E = mc^2
        $$

        | Key | Value |
        | --- | --- |
        | A   | 1     |
        """
        let richBlocks = LeafspanLiveMarkdownEngine.parse(markdown).richBlocks
        XCTAssertEqual(richBlocks.count, 3)

        let segments = LeafspanLiveDocumentSegment.split(text: markdown, richBlocks: richBlocks)
        let richCount = segments.filter {
            if case .rich = $0 { return true }
            return false
        }.count
        XCTAssertEqual(richCount, 3)

        // Reconstructing all segments verbatim must equal the original markdown string
        let ns = markdown as NSString
        let rebuilt = segments.map { segment -> String in
            switch segment {
            case .text(_, _, let content):
                return content
            case .rich(let block):
                return ns.substring(with: block.range)
            }
        }.joined()
        XCTAssertEqual(rebuilt, markdown)
    }

    func testSegmentedDocumentIDsRemainStableAcrossTypingEdits() {
        let initial = "Intro\n\n$$\nE = mc^2\n$$\n\nOutro"
        let edited = "Intro line edited!\n\n$$\nE = mc^2\n$$\n\nOutro tail added!"

        let initialSegments = LeafspanLiveDocumentSegment.split(
            text: initial,
            richBlocks: LeafspanLiveMarkdownEngine.parse(initial).richBlocks
        )
        let editedSegments = LeafspanLiveDocumentSegment.split(
            text: edited,
            richBlocks: LeafspanLiveMarkdownEngine.parse(edited).richBlocks
        )

        XCTAssertEqual(initialSegments.count, editedSegments.count)
        let initialStableIDs = initialSegments.enumerated().map { LeafspanLiveDocumentSegment.stableID(for: $1, ordinal: $0) }
        let editedStableIDs = editedSegments.enumerated().map { LeafspanLiveDocumentSegment.stableID(for: $1, ordinal: $0) }
        XCTAssertEqual(initialStableIDs, editedStableIDs)
    }

    func testDeferredFocusRangeRejectsStaleRequestsAndClampsLiveTextLength() {
        let noteA = URL(fileURLWithPath: "/tmp/NoteA.md")
        let noteB = URL(fileURLWithPath: "/tmp/NoteB.md")
        let req = NSRange(location: 25, length: 10)

        // Matching note and request clamps safely to live shortened buffer
        let live = IPadLiveMarkdownEditor.resolvedDeferredFocusRange(
            requestedFocus: req,
            currentRequestedFocus: req,
            scheduledNoteURL: noteA,
            currentNoteURL: noteA,
            textUTF16Length: 20,
            segmentOffset: 10,
            isScrollEnabled: false
        )
        XCTAssertEqual(live?.local, NSRange(location: 15, length: 5))
        XCTAssertEqual(live?.global, NSRange(location: 25, length: 5))

        // Note switch invalidates deferred focus
        XCTAssertNil(IPadLiveMarkdownEditor.resolvedDeferredFocusRange(
            requestedFocus: req,
            currentRequestedFocus: req,
            scheduledNoteURL: noteA,
            currentNoteURL: noteB,
            textUTF16Length: 40,
            segmentOffset: 0,
            isScrollEnabled: true
        ))

        // Superseded request invalidates stale deferred focus
        XCTAssertNil(IPadLiveMarkdownEditor.resolvedDeferredFocusRange(
            requestedFocus: req,
            currentRequestedFocus: NSRange(location: 5, length: 0),
            scheduledNoteURL: noteA,
            currentNoteURL: noteA,
            textUTF16Length: 40,
            segmentOffset: 0,
            isScrollEnabled: true
        ))

        // Segmented editor rejects offset outside live segment bounds
        XCTAssertNil(IPadLiveMarkdownEditor.resolvedDeferredFocusRange(
            requestedFocus: NSRange(location: 50, length: 0),
            currentRequestedFocus: NSRange(location: 50, length: 0),
            scheduledNoteURL: noteA,
            currentNoteURL: noteA,
            textUTF16Length: 10,
            segmentOffset: 10,
            isScrollEnabled: false
        ))
    }

    func testDeferredSelectionPublishRejectsNoteSwitch() {
        let noteA = URL(fileURLWithPath: "/tmp/NoteA.md")
        let noteB = URL(fileURLWithPath: "/tmp/NoteB.md")
        XCTAssertTrue(IPadLiveMarkdownEditor.shouldPublishDeferredSelection(scheduledNoteURL: noteA, currentNoteURL: noteA))
        XCTAssertFalse(IPadLiveMarkdownEditor.shouldPublishDeferredSelection(scheduledNoteURL: noteA, currentNoteURL: noteB))
        XCTAssertFalse(IPadLiveMarkdownEditor.shouldPublishDeferredSelection(scheduledNoteURL: noteA, currentNoteURL: nil))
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
            IPadLiveMarkdownEditor.computeSpliceSegmentSync(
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

        let reparsedBlocks = LeafspanLiveMarkdownEngine.parse(result.updatedText).richBlocks
        XCTAssertEqual(reparsedBlocks.count, 2)
        let reparsedMermaid = reparsedBlocks[1]
        let remappedAfterReparse = LeafspanLiveRichBlock.remappingShiftedEditingIDs(
            result.editingBlockIDs,
            previousBlocks: result.richBlocks,
            updatedBlocks: reparsedBlocks
        )
        XCTAssertEqual(remappedAfterReparse, [reparsedMermaid.id])

        XCTAssertNil(
            IPadLiveMarkdownEditor.computeSpliceSegmentSync(
                in: source,
                range: NSRange(location: 0, length: 5),
                replacement: "Intro",
                previousBlocks: initialBlocks,
                editingBlockIDs: [mermaidBlock.id]
            )
        )

        let richResult = try XCTUnwrap(
            IPadLiveMarkdownEditor.computeSpliceSegmentSync(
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

    func testLayoutManagerRuleEndpointsAndWrappedBulletAlignment() {
        // Horizontal rule must not double-add origin.x on wide or narrow widths
        let wide = IPadLiveMarkdownLayoutManager.horizontalRuleEndpoints(originX: 16, containerWidth: 320)
        XCTAssertEqual(wide.startX, 20, accuracy: 0.01)
        XCTAssertEqual(wide.endX, 332, accuracy: 0.01)

        let narrow = IPadLiveMarkdownLayoutManager.horizontalRuleEndpoints(originX: 16, containerWidth: 30)
        XCTAssertEqual(narrow.startX, 20, accuracy: 0.01)
        XCTAssertEqual(narrow.endX, 60, accuracy: 0.01)

        // Bullet dot aligns vertically with the first line's visible glyph height, excluding trailing lineSpacing
        let firstLine = CGRect(x: 0, y: 10, width: 200, height: 32)
        let dot = IPadLiveMarkdownLayoutManager.bulletDotRect(
            firstLineRect: firstLine,
            origin: CGPoint(x: 16, y: 8),
            level: 0,
            textLineHeight: 22
        )
        XCTAssertEqual(dot.midY, 8 + 10 + 11, accuracy: 0.01)
        XCTAssertEqual(dot.midX, 16 + 11, accuracy: 0.01)
        XCTAssertEqual(dot.width, 6, accuracy: 0.01)

        // Task checkbox aligns vertically with body text line height, excluding trailing lineSpacing + paragraphSpacing
        let checkbox = IPadLiveMarkdownLayoutManager.taskCheckboxRect(
            glyphRect: CGRect(x: 8, y: 10, width: 21, height: 37),
            firstLineRect: CGRect(x: 0, y: 10, width: 320, height: 37),
            origin: CGPoint(x: 16, y: 8),
            textLineHeight: 22
        )
        XCTAssertEqual(checkbox.midY, 8 + 10 + 11, accuracy: 0.01)
        XCTAssertEqual(checkbox.width, 15, accuracy: 0.01)
        XCTAssertEqual(checkbox.height, 15, accuracy: 0.01)

        // Baseline + capHeight path locks vertical center directly to rendered glyphs regardless of lineSpacing
        let baselineDot = IPadLiveMarkdownLayoutManager.bulletDotRect(
            firstLineRect: CGRect(x: 0, y: 10, width: 200, height: 48),
            origin: CGPoint(x: 16, y: 8),
            level: 0,
            textLineHeight: 20.3,
            baselineOffsetInLine: 16.2,
            capHeight: 12.0
        )
        XCTAssertEqual(baselineDot.midY, 8 + 10 + 16.2 - 5.4, accuracy: 0.01)

        let baselineCheckbox = IPadLiveMarkdownLayoutManager.taskCheckboxRect(
            glyphRect: CGRect(x: 8, y: 10, width: 21, height: 48),
            firstLineRect: CGRect(x: 0, y: 10, width: 320, height: 48),
            origin: CGPoint(x: 16, y: 8),
            textLineHeight: 20.3,
            baselineOffsetInLine: 16.2,
            capHeight: 12.0
        )
        XCTAssertEqual(baselineCheckbox.midY, 8 + 10 + 16.2 - 5.4, accuracy: 0.01)
    }

    func testSegmentedDisplayStateSyncsImmediatelyOnExternalEditsAndPreservesFastPath() throws {
        let initial = "Intro\n\n$$\nx = 1\n$$\n\nSee [[Des"
        let initialBlocks = LeafspanLiveMarkdownEngine.parse(initial).richBlocks
        let initialSegments = LeafspanLiveDocumentSegment.split(text: initial, richBlocks: initialBlocks)
        XCTAssertEqual(initialBlocks.count, 1)
        XCTAssertEqual(initialSegments.count, 3)

        // Matching hash & length preserves the cached segments without re-parsing.
        let fastPath = IPadLiveMarkdownEditor.resolveSegmentedDisplayState(
            for: initial,
            isCompact: false,
            cachedRichBlocks: initialBlocks,
            cachedSegments: initialSegments,
            syncedTextHash: initial.hashValue,
            syncedTextLength: (initial as NSString).length
        )
        XCTAssertEqual(fastPath.richBlocks, initialBlocks)
        XCTAssertEqual(fastPath.segments, initialSegments)

        // External edit (e.g. wiki-link insertion or toolbar snippet) updates segment slice and range immediately.
        let afterWikiInsert = "Intro\n\n$$\nx = 1\n$$\n\nSee [[Design Architecture]]"
        let syncedWiki = IPadLiveMarkdownEditor.resolveSegmentedDisplayState(
            for: afterWikiInsert,
            isCompact: false,
            cachedRichBlocks: initialBlocks,
            cachedSegments: initialSegments,
            syncedTextHash: initial.hashValue,
            syncedTextLength: (initial as NSString).length
        )
        XCTAssertEqual(syncedWiki.richBlocks.count, 1)
        XCTAssertEqual(syncedWiki.segments.count, 3)
        guard case .text(_, let tailRange, let tailSlice) = syncedWiki.segments.last else {
            return XCTFail("Expected trailing text segment")
        }
        XCTAssertEqual(tailSlice, "\n\nSee [[Design Architecture]]")
        let insertedCaret = (afterWikiInsert as NSString).length
        XCTAssertNotNil(
            IPadLiveMarkdownEditor.resolvedDeferredFocusRange(
                requestedFocus: NSRange(location: insertedCaret, length: 0),
                currentRequestedFocus: NSRange(location: insertedCaret, length: 0),
                scheduledNoteURL: URL(fileURLWithPath: "/tmp/Note.md"),
                currentNoteURL: URL(fileURLWithPath: "/tmp/Note.md"),
                textUTF16Length: (tailSlice as NSString).length,
                segmentOffset: tailRange.location,
                isScrollEnabled: false
            )
        )

        // External edit removing the last rich block (e.g. Undo) collapses out of segmented mode immediately.
        let plainOnly = "Intro\n\nSee [[Design Architecture]]"
        let collapsed = IPadLiveMarkdownEditor.resolveSegmentedDisplayState(
            for: plainOnly,
            isCompact: false,
            cachedRichBlocks: syncedWiki.richBlocks,
            cachedSegments: syncedWiki.segments,
            syncedTextHash: afterWikiInsert.hashValue,
            syncedTextLength: (afterWikiInsert as NSString).length
        )
        XCTAssertTrue(collapsed.richBlocks.isEmpty)
        XCTAssertTrue(collapsed.segments.isEmpty)

        // Compact width keeps single-editor path without eager re-parse.
        let compact = IPadLiveMarkdownEditor.resolveSegmentedDisplayState(
            for: afterWikiInsert,
            isCompact: true,
            cachedRichBlocks: initialBlocks,
            cachedSegments: initialSegments,
            syncedTextHash: initial.hashValue,
            syncedTextLength: (initial as NSString).length
        )
        XCTAssertEqual(compact.richBlocks, initialBlocks)
        XCTAssertEqual(compact.segments, initialSegments)
    }

    func testEditorialReaderPreservesSequentialHeadingAndTaskIndicesAcrossRichBlocks() throws {
        let markdown = """
        # Overview

        - [ ] First task before math

        $$
        E = mc^2
        $$

        ## After Math Heading

        - [ ] Second task after math

        ```mermaid
        flowchart LR
            A --> B
        ```

        ### Final Section

        - [x] Third task after mermaid
        """

        let prepared = IPadEditorialMarkdownReader.PreparedContent.build(from: markdown)
        let headingIndices: [Int] = prepared.items.compactMap { item in
            guard case .block(let block) = item,
                  case .heading(_, _, let headingIndex) = block.kind else {
                return nil
            }
            return headingIndex
        }
        let expectedHeadings = LeafspanMarkdownParser.headings(in: markdown)
        XCTAssertEqual(headingIndices, expectedHeadings.map(\.id))
        XCTAssertEqual(headingIndices, [0, 1, 2])

        let taskIndices: [Int] = prepared.items.compactMap { item in
            guard case .block(let block) = item,
                  case .listItem(_, _, _, let checked, let taskIndex) = block.kind,
                  checked != nil,
                  let taskIndex else {
                return nil
            }
            return taskIndex
        }
        XCTAssertEqual(taskIndices, [0, 1, 2])

        let toggledSecond = try XCTUnwrap(IPadMarkdownBlockParser.toggleTaskOccurrence(1, in: markdown))
        XCTAssertTrue(toggledSecond.contains("- [ ] First task before math"))
        XCTAssertTrue(toggledSecond.contains("- [x] Second task after math"))
        XCTAssertTrue(toggledSecond.contains("- [x] Third task after mermaid"))

        let toggledThird = try XCTUnwrap(IPadMarkdownBlockParser.toggleTaskOccurrence(2, in: toggledSecond))
        XCTAssertTrue(toggledThird.contains("- [ ] Third task after mermaid"))
    }

    func testEditorialReaderAndTaskToggleRespectCommonMarkFencesAndCRLF() throws {
        let markdown = [
            "# Real Heading",
            "",
            "````markdown",
            "```",
            "# Fake Heading Inside 4-Backtick Fence",
            "- [ ] Fake task inside 4-backtick fence",
            "````",
            "",
            "~~~~",
            "```",
            "- [ ] Fake task inside tilde fence",
            "~~~~",
            "",
            "## Second Real Heading",
            "",
            "- [ ] Real task 0",
            "- [x] Real task 1",
        ].joined(separator: "\r\n")

        let prepared = IPadEditorialMarkdownReader.PreparedContent.build(from: markdown)
        let headings: [(title: String, index: Int)] = prepared.items.compactMap { item in
            guard case .block(let block) = item,
                  case .heading(_, let title, let headingIndex) = block.kind else {
                return nil
            }
            return (title, headingIndex)
        }
        XCTAssertEqual(headings.map(\.title), ["Real Heading", "Second Real Heading"])
        XCTAssertEqual(headings.map(\.index), [0, 1])
        XCTAssertEqual(headings.map(\.index), LeafspanMarkdownParser.headings(in: markdown).map(\.id))

        let taskIndices: [Int] = prepared.items.compactMap { item in
            guard case .block(let block) = item,
                  case .listItem(_, _, _, let checked, let taskIndex) = block.kind,
                  checked != nil,
                  let taskIndex else {
                return nil
            }
            return taskIndex
        }
        XCTAssertEqual(taskIndices, [0, 1])

        let toggled = try XCTUnwrap(IPadMarkdownBlockParser.toggleTaskOccurrence(0, in: markdown))
        XCTAssertTrue(toggled.contains("- [ ] Fake task inside 4-backtick fence\r\n"))
        XCTAssertTrue(toggled.contains("- [ ] Fake task inside tilde fence\r\n"))
        XCTAssertTrue(toggled.contains("- [x] Real task 0\r\n"))
        XCTAssertTrue(toggled.contains("- [x] Real task 1"))
    }

    func testEditorialReaderHidesYAMLFrontmatterExtractsTagsAndAlignsTaskAndHeadingIndices() throws {
        let markdown = [
            "---",
            "# yaml comment",
            "type: short-note",
            "note: - [ ] not a task",
            "price: $100 and $x$",
            "tags: [idea, reading]",
            "---",
            "",
            "# Short Note Heading",
            "",
            "- [ ] Body task zero",
            "",
            "Body prose."
        ].joined(separator: "\r\n")

        let prepared = IPadEditorialMarkdownReader.PreparedContent.build(from: markdown)
        XCTAssertEqual(prepared.frontmatter?.tags, ["idea", "reading"])
        XCTAssertEqual(prepared.stats.wordOrCharCount, 12) // "# Short Note Heading - [ ] Body task zero Body prose." -> 12 whitespace-separated tokens, excluding YAML
        XCTAssertFalse(prepared.items.contains { item in
            if case .block(let block) = item, case .thematicBreak = block.kind { return true }
            return false
        })

        let headings: [(title: String, index: Int)] = prepared.items.compactMap { item in
            guard case .block(let block) = item,
                  case .heading(_, let title, let headingIndex) = block.kind else {
                return nil
            }
            return (title, headingIndex)
        }
        XCTAssertEqual(headings.map(\.title), ["Short Note Heading"])
        XCTAssertEqual(headings.map(\.index), [0])
        XCTAssertEqual(headings.map(\.index), LeafspanMarkdownParser.headings(in: markdown).map(\.id))

        let taskIndices: [Int] = prepared.items.compactMap { item in
            guard case .block(let block) = item,
                  case .listItem(_, _, _, let checked, let taskIndex) = block.kind,
                  checked != nil,
                  let taskIndex else {
                return nil
            }
            return taskIndex
        }
        XCTAssertEqual(taskIndices, [0])

        let toggled = try XCTUnwrap(IPadMarkdownBlockParser.toggleTaskOccurrence(0, in: markdown))
        XCTAssertTrue(toggled.contains("note: - [ ] not a task\r\n"))
        XCTAssertTrue(toggled.contains("- [x] Body task zero\r\n"))
    }

    func testMarkdownUndoHistoryGuardsAgainstDivergentTypingAndSupportsRoundTrip() {
        var history = IPadMarkdownUndoHistory()
        history.push(before: "Hello", after: "Hello**text**")
        XCTAssertTrue(history.canUndo(for: "Hello**text**"))
        XCTAssertFalse(history.canUndo(for: "Hello**text** typed"))

        XCTAssertEqual(history.popUndo(current: "Hello**text**"), "Hello")
        XCTAssertTrue(history.canRedo(for: "Hello"))
        XCTAssertEqual(history.popRedo(current: "Hello"), "Hello**text**")

        // Subsequent typing diverges from the recorded post-transform text:
        // history must refuse to overwrite typed prose and clear stale snapshots.
        history.invalidateIfDiverged(current: "Hello**text** typed")
        XCTAssertFalse(history.canUndo(for: "Hello**text** typed"))
        XCTAssertNil(history.popUndo(current: "Hello**text** typed"))

        // Pushing a new transform after typing still supports undoing that transform
        // without resurrecting earlier pre-typing snapshots.
        history.push(before: "Hello", after: "Hello# ")
        history.push(before: "Hello# typed", after: "Hello# typed\n- [ ] ")
        XCTAssertEqual(history.popUndo(current: "Hello# typed\n- [ ] "), "Hello# typed")
        XCTAssertNil(history.popUndo(current: "Hello# typed"))

        history.reset()
        XCTAssertFalse(history.canUndo(for: "Hello# typed"))
        XCTAssertFalse(history.canRedo(for: "Hello# typed"))
    }

    func testLiveMarkdownUITextViewUndoBridgeAndSurrogateSafeReplacement() async {
        let textView = LiveMarkdownUITextView.makeConfigured()
        let bridge = IPadMarkdownEditorUndoBridge()
        bridge.attach(to: textView)
        XCTAssertFalse(bridge.canUndo)
        XCTAssertFalse(bridge.canRedo)

        textView.text = "Note 😀"
        textView.undoManager?.removeAllActions()
        bridge.refresh()
        XCTAssertFalse(bridge.canUndo)

        // Replacing adjacent emoji sharing a high surrogate must not split surrogate pairs.
        textView.replaceTextPreservingUndo("Note 😂")
        XCTAssertEqual(textView.text, "Note 😂")
        // Let the run loop close the first undo group (UIKit groups undo by event).
        try? await Task.sleep(for: .milliseconds(50))
        textView.replaceTextPreservingUndo("Note 😂 updated")
        XCTAssertEqual(textView.text, "Note 😂 updated")

        bridge.refresh()
        XCTAssertTrue(bridge.canUndo)
        XCTAssertTrue(bridge.undo())
        XCTAssertEqual(textView.text, "Note 😂")
        XCTAssertTrue(bridge.canRedo)
        XCTAssertTrue(bridge.redo())
        XCTAssertEqual(textView.text, "Note 😂 updated")

        let otherTextView = LiveMarkdownUITextView.makeConfigured()
        bridge.scheduleDetach(ifMatching: otherTextView)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(bridge.canUndo)

        bridge.scheduleDetach(ifMatching: textView)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(bridge.canUndo)
        XCTAssertFalse(bridge.canRedo)
        XCTAssertFalse(bridge.hasAttachedTextView)
        XCTAssertFalse(bridge.isSegmentedMode)
    }

    func testSegmentedLivePreviewUndoRouterPrefersDocumentHistoryOverEarlierProseAndPreservesBridge() async {
        // Simulate segmented Live Preview: user types prose in a segment UITextView,
        // then saves an edit in Visual Table Editor / Rich Block Source.
        let segmentTextView = LiveMarkdownUITextView.makeConfigured()
        let bridge = IPadMarkdownEditorUndoBridge()
        segmentTextView.text = "Intro"
        segmentTextView.undoManager?.removeAllActions()
        segmentTextView.replaceTextPreservingUndo("Intro prose")
        bridge.attach(to: segmentTextView, isSegmented: true)
        XCTAssertTrue(bridge.hasAttachedTextView)
        XCTAssertTrue(bridge.isSegmentedMode)
        XCTAssertTrue(bridge.canUndo)

        // External sync with registerUndo: false must update text without polluting undoManager.
        _ = segmentTextView.applyExternalTextPreservingUndo(
            "Intro prose\n",
            selection: NSRange(location: 0, length: 0),
            registerUndo: false
        )
        XCTAssertEqual(segmentTextView.text, "Intro prose\n")

        var history = IPadMarkdownUndoHistory()
        let beforeTable = "Intro prose\n\n| A | B |\n|---|---|\n| 1 | 2 |"
        let afterTable = "Intro prose\n\n| A | B |\n|---|---|\n| 1 | 99 |"
        history.push(before: beforeTable, after: afterTable, prefersDocumentUndo: true)

        // First undo reverts the table edit rather than undoing earlier prose in the segment UITextView.
        var bridgeUndoCalls = 0
        let firstUndo = IPadMarkdownUndoRouter.performUndo(
            currentText: afterTable,
            history: &history,
            undoEditorBridge: {
                bridgeUndoCalls += 1
                return bridge.undo()
            },
            allowsSystemUndoManager: false,
            systemCanUndo: false
        )
        XCTAssertEqual(firstUndo, .applyDocumentDraft(beforeTable))
        XCTAssertEqual(bridgeUndoCalls, 0)
        XCTAssertTrue(history.canRedo(for: beforeTable))

        // Redo restores the table edit first without calling bridge.redo().
        var bridgeRedoCalls = 0
        let redoTable = IPadMarkdownUndoRouter.performRedo(
            currentText: beforeTable,
            history: &history,
            redoEditorBridge: {
                bridgeRedoCalls += 1
                return bridge.redo()
            },
            allowsSystemUndoManager: false,
            systemCanRedo: false
        )
        XCTAssertEqual(redoTable, .applyDocumentDraft(afterTable))
        XCTAssertEqual(bridgeRedoCalls, 0)

        // Undo table again, then second undo falls through to the segment UITextView's prose edit.
        _ = IPadMarkdownUndoRouter.performUndo(
            currentText: afterTable,
            history: &history,
            undoEditorBridge: { bridge.undo() },
            allowsSystemUndoManager: false,
            systemCanUndo: false
        )
        let secondUndo = IPadMarkdownUndoRouter.performUndo(
            currentText: beforeTable,
            history: &history,
            undoEditorBridge: {
                bridgeUndoCalls += 1
                return bridge.undo()
            },
            allowsSystemUndoManager: false,
            systemCanUndo: false
        )
        XCTAssertEqual(secondUndo, .handledByEditorBridge)
        XCTAssertEqual(bridgeUndoCalls, 1)
        // Undo reverted " prose" while leaving the non-undo-registered "\n" sync intact,
        // and no extra external undo entry remains on the segment UITextView.
        XCTAssertEqual(segmentTextView.text, "Intro\n")
        XCTAssertFalse(bridge.canUndo)
    }

    func testUndoRouterRoutesClassicSystemUndoAndRedoDistinctly() {
        var history = IPadMarkdownUndoHistory()
        let undoResult = IPadMarkdownUndoRouter.performUndo(
            currentText: "Draft",
            history: &history,
            undoEditorBridge: { false },
            allowsSystemUndoManager: true,
            systemCanUndo: true
        )
        XCTAssertEqual(undoResult, .triggerSystemUndo)

        let redoResult = IPadMarkdownUndoRouter.performRedo(
            currentText: "Draft",
            history: &history,
            redoEditorBridge: { false },
            allowsSystemUndoManager: true,
            systemCanRedo: true
        )
        XCTAssertEqual(redoResult, .triggerSystemRedo)
    }

    func testTogglePinSerializedWaitsForPendingMarkdownSaveAndInvalidatesMemoryCache() async throws {
        IPadMarkdownMemoryCache.shared.evictAll()
        let noteURL = try IPadShortNoteService.createShortNote(
            body: "Initial body",
            title: nil,
            tags: ["idea"],
            isPinned: false,
            source: "quick-capture",
            workspaceRoot: tempWorkspace
        )

        var state = try IPadCoordinatedFileReader.loadMarkdown(from: noteURL)
        let editedDraft = state.draft.replacingOccurrences(of: "Initial body", with: "Edited body before pin")
        state.updateDraft(editedDraft)

        // Enqueue an async Markdown save and immediately invoke serialized pin.
        IPadMarkdownSaveCoordinator.shared.enqueueSave(state, for: noteURL)
        XCTAssertNotNil(IPadMarkdownMemoryCache.shared.cachedFast(for: noteURL))

        let pinned = try await IPadShortNoteService.togglePinSerialized(at: noteURL)
        XCTAssertTrue(pinned)
        // Serialized mutation must invalidate the stale unpinned cache entry.
        XCTAssertNil(IPadMarkdownMemoryCache.shared.cachedFast(for: noteURL))

        let diskText = try String(contentsOf: noteURL, encoding: .utf8)
        XCTAssertTrue(diskText.contains("Edited body before pin"))
        XCTAssertTrue(diskText.contains("pinned: true"))

        let unpinned = try await IPadShortNoteService.togglePinSerialized(at: noteURL)
        XCTAssertFalse(unpinned)
        let diskAfterUnpin = try String(contentsOf: noteURL, encoding: .utf8)
        XCTAssertTrue(diskAfterUnpin.contains("Edited body before pin"))
        XCTAssertFalse(diskAfterUnpin.contains("pinned: true"))
    }

    func testMergeToLongNoteSerializedWaitsForPendingMarkdownSaves() async throws {
        IPadMarkdownMemoryCache.shared.evictAll()
        let firstURL = try IPadShortNoteService.createShortNote(
            body: "First original",
            title: nil,
            tags: ["study"],
            isPinned: false,
            source: "quick-capture",
            workspaceRoot: tempWorkspace
        )
        let secondURL = try IPadShortNoteService.createShortNote(
            body: "Second original",
            title: nil,
            tags: ["study"],
            isPinned: false,
            source: "quick-capture",
            workspaceRoot: tempWorkspace
        )

        var state1 = try IPadCoordinatedFileReader.loadMarkdown(from: firstURL)
        state1.updateDraft(state1.draft.replacingOccurrences(of: "First original", with: "First pending edit"))
        IPadMarkdownSaveCoordinator.shared.enqueueSave(state1, for: firstURL)

        let mergedURL = try await IPadShortNoteService.mergeToLongNoteSerialized(
            urls: [firstURL, secondURL],
            title: "Merged Study Notes",
            workspaceRoot: tempWorkspace,
            removeOriginals: false
        )

        let mergedText = try String(contentsOf: mergedURL, encoding: .utf8)
        XCTAssertTrue(mergedText.contains("First pending edit"))
        XCTAssertTrue(mergedText.contains("Second original"))
    }

    func testShortNotesFeedHeaderControlsAndSelectionPolicy() {
        let dummyFolder = LeafspanDocument(
            url: tempWorkspace.appendingPathComponent("Projects", isDirectory: true),
            kind: .folder
        )

        XCTAssertTrue(
            IPadLibraryFeedControlsPolicy.isShortNotesFeedActive(
                section: .shortNotes,
                selectedTag: nil,
                currentFolder: nil,
                isSearchActive: false
            )
        )
        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.isShortNotesFeedActive(
                section: .shortNotes,
                selectedTag: "inbox",
                currentFolder: nil,
                isSearchActive: false
            )
        )
        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.isShortNotesFeedActive(
                section: .shortNotes,
                selectedTag: nil,
                currentFolder: dummyFolder,
                isSearchActive: false
            )
        )
        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.isShortNotesFeedActive(
                section: .shortNotes,
                selectedTag: nil,
                currentFolder: nil,
                isSearchActive: true
            )
        )
        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.isShortNotesFeedActive(
                section: .all,
                selectedTag: nil,
                currentFolder: nil,
                isSearchActive: false
            )
        )

        XCTAssertFalse(IPadLibraryFeedControlsPolicy.showsSortAndDisplayModeControls(isShortNotesFeedActive: true))
        XCTAssertTrue(IPadLibraryFeedControlsPolicy.showsSortAndDisplayModeControls(isShortNotesFeedActive: false))
        XCTAssertFalse(IPadLibraryFeedControlsPolicy.showsSelectModeControl(isSearchActive: false, displayedItemsCount: 0))
        XCTAssertFalse(IPadLibraryFeedControlsPolicy.showsSelectModeControl(isSearchActive: true, displayedItemsCount: 3))
        XCTAssertTrue(IPadLibraryFeedControlsPolicy.showsSelectModeControl(isSearchActive: false, displayedItemsCount: 2))

        XCTAssertEqual(
            IPadLibraryFeedControlsPolicy.tapBehavior(isBatchSelecting: true, isMergeSelecting: false),
            .toggleBatchSelection
        )
        XCTAssertEqual(
            IPadLibraryFeedControlsPolicy.tapBehavior(isBatchSelecting: true, isMergeSelecting: true),
            .toggleBatchSelection
        )
        XCTAssertEqual(
            IPadLibraryFeedControlsPolicy.tapBehavior(isBatchSelecting: false, isMergeSelecting: true),
            .toggleMergeSelection
        )
        XCTAssertEqual(
            IPadLibraryFeedControlsPolicy.tapBehavior(isBatchSelecting: false, isMergeSelecting: false),
            .openDocument
        )
        XCTAssertFalse(IPadLibraryFeedControlsPolicy.allowsMergeSelectionContextMenu(isBatchSelecting: true, shortNotesCount: 2))
        XCTAssertFalse(IPadLibraryFeedControlsPolicy.allowsMergeSelectionContextMenu(isBatchSelecting: false, shortNotesCount: 0))
        XCTAssertFalse(IPadLibraryFeedControlsPolicy.allowsMergeSelectionContextMenu(isBatchSelecting: false, shortNotesCount: 1))
        XCTAssertTrue(IPadLibraryFeedControlsPolicy.allowsMergeSelectionContextMenu(isBatchSelecting: false, shortNotesCount: 2))
        XCTAssertTrue(IPadLibraryFeedControlsPolicy.shouldClearMergeSelection(isBatchSelecting: true))
        XCTAssertFalse(IPadLibraryFeedControlsPolicy.shouldClearMergeSelection(isBatchSelecting: false))
        XCTAssertTrue(IPadLibraryFeedControlsPolicy.shouldPreserveNativeOrder(section: .recent, selectedTag: nil))
        XCTAssertTrue(IPadLibraryFeedControlsPolicy.shouldPreserveNativeOrder(section: .shortNotes, selectedTag: nil))
        XCTAssertFalse(IPadLibraryFeedControlsPolicy.shouldPreserveNativeOrder(section: .shortNotes, selectedTag: "inbox"))
        XCTAssertFalse(IPadLibraryFeedControlsPolicy.shouldPreserveNativeOrder(section: .all, selectedTag: nil))
        XCTAssertTrue(IPadLibraryFeedControlsPolicy.shouldExitSelectionMode(isSelecting: true, displayedItemsCount: 0))
        XCTAssertFalse(IPadLibraryFeedControlsPolicy.shouldExitSelectionMode(isSelecting: true, displayedItemsCount: 2))
        XCTAssertFalse(IPadLibraryFeedControlsPolicy.shouldExitSelectionMode(isSelecting: false, displayedItemsCount: 0))

        let fmKeyFilter = LeafspanFrontmatterFilter(key: "status", value: nil)
        let fmValueFilter = LeafspanFrontmatterFilter(key: "status", value: "active")
        XCTAssertEqual(IPadLibraryFeedControlsPolicy.frontmatterDisplayLabel(fmKeyFilter), "status:*")
        XCTAssertEqual(IPadLibraryFeedControlsPolicy.frontmatterDisplayLabel(fmValueFilter), "status:active")
        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.isShortNotesFeedActive(
                section: .shortNotes,
                selectedTag: nil,
                selectedFrontmatterFilter: fmValueFilter,
                currentFolder: nil,
                isSearchActive: false
            )
        )
        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.shouldPreserveNativeOrder(
                section: .shortNotes,
                selectedTag: nil,
                selectedFrontmatterFilter: fmValueFilter
            )
        )
        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.shouldPreserveNativeOrder(
                section: .recent,
                selectedTag: nil,
                selectedFrontmatterFilter: fmKeyFilter
            )
        )
        XCTAssertEqual(
            IPadLibraryFeedControlsPolicy.effectiveCurrentFolder(
                section: .all,
                selectedTag: nil,
                selectedFrontmatterFilter: nil,
                folderStack: [dummyFolder]
            )?.id,
            dummyFolder.id
        )
        XCTAssertNil(
            IPadLibraryFeedControlsPolicy.effectiveCurrentFolder(
                section: .all,
                selectedTag: nil,
                selectedFrontmatterFilter: fmValueFilter,
                folderStack: [dummyFolder]
            )
        )
        XCTAssertTrue(
            IPadLibraryFeedControlsPolicy.shouldShowFolderBreadcrumb(
                section: .all,
                selectedTag: nil,
                selectedFrontmatterFilter: nil,
                folderStack: [dummyFolder],
                isSearchActive: false
            )
        )
        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.shouldShowFolderBreadcrumb(
                section: .all,
                selectedTag: nil,
                selectedFrontmatterFilter: fmValueFilter,
                folderStack: [dummyFolder],
                isSearchActive: false
            )
        )
        XCTAssertTrue(
            IPadLibraryFeedControlsPolicy.isSectionActive(
                .all,
                selectedSection: .all,
                selectedTag: nil,
                selectedFrontmatterFilter: nil,
                isSearchActive: false
            )
        )
        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.isSectionActive(
                .all,
                selectedSection: .all,
                selectedTag: nil,
                selectedFrontmatterFilter: fmValueFilter,
                isSearchActive: false
            )
        )
        XCTAssertTrue(
            IPadLibraryFeedControlsPolicy.isCompactTypeFilterActive(
                selectedSection: .pdfs,
                selectedTag: nil,
                selectedFrontmatterFilter: nil,
                isSearchActive: false
            )
        )
        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.isCompactTypeFilterActive(
                selectedSection: .pdfs,
                selectedTag: nil,
                selectedFrontmatterFilter: fmValueFilter,
                isSearchActive: false
            )
        )
    }

    func testRefreshShortNotesBumpsLibraryRevisionOnlyWhenShortNotesChange() async throws {
        let seed = tempWorkspace.appendingPathComponent("Seed.md")
        try "# Seed".write(to: seed, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        let captured = coordinator.quickCapture(
            text: "Async short note refresh sync",
            title: "",
            tags: ["sync"],
            openAfterSave: false,
            source: "quick-capture"
        )
        XCTAssertNotNil(captured)
        let revisionBeforeAsyncShortNotes = coordinator.libraryRevision
        await waitUntilScanned(coordinator, expectedShortNotes: 1)
        let revisionAfterCapture = coordinator.libraryRevision
        XCTAssertGreaterThan(revisionAfterCapture, revisionBeforeAsyncShortNotes)
        XCTAssertEqual(coordinator.shortNoteDocuments.count, 1)

        // Re-running refreshShortNotes with no file changes must not churn libraryRevision.
        await coordinator.refreshShortNotes()?.value
        XCTAssertEqual(coordinator.libraryRevision, revisionAfterCapture)

        // Toggling pin updates shortNotes state and bumps libraryRevision so feeds stay in sync.
        if let noteURL = captured?.url {
            _ = try IPadShortNoteService.togglePin(at: noteURL)
            await coordinator.refreshShortNotes()?.value
            XCTAssertGreaterThan(coordinator.libraryRevision, revisionAfterCapture)
            XCTAssertEqual(coordinator.shortNotes.first?.isPinned, true)
        }
    }

    func testVoiceCaptureSubmissionGateAndHoldGatePreventDoubleSubmitAndFlushReentry() {
        // 1. Submission gate blocks whitespace-only input and duplicate submissions.
        var isSubmitting = false
        XCTAssertFalse(
            IPadVoiceCaptureSubmissionGate.beginSubmission(isSubmitting: &isSubmitting, text: "   \n\t ")
        )
        XCTAssertFalse(isSubmitting)
        XCTAssertTrue(
            IPadVoiceCaptureSubmissionGate.beginSubmission(isSubmitting: &isSubmitting, text: "Captured insight")
        )
        XCTAssertTrue(isSubmitting)
        XCTAssertFalse(
            IPadVoiceCaptureSubmissionGate.beginSubmission(isSubmitting: &isSubmitting, text: "Captured insight")
        )

        // 2. Hold-to-talk gate blocks re-entry during grace-period flush and preserves transcript.
        var holdGate = IPadHoldVoiceCaptureGate()
        XCTAssertTrue(holdGate.canArmPress)
        XCTAssertTrue(holdGate.beginHold())
        XCTAssertFalse(holdGate.canArmPress)
        XCTAssertFalse(holdGate.beginHold())

        holdGate.transcript = "  Spoken flash note  "
        XCTAssertTrue(holdGate.updateCancelling(true))
        XCTAssertFalse(holdGate.updateCancelling(true))
        XCTAssertTrue(holdGate.updateCancelling(false))

        XCTAssertEqual(holdGate.beginFinish(cancelled: false), .finalize)
        XCTAssertFalse(holdGate.isRecording)
        XCTAssertTrue(holdGate.isFinalizing)
        XCTAssertFalse(holdGate.canArmPress)
        XCTAssertFalse(holdGate.beginHold())
        XCTAssertEqual(holdGate.beginFinish(cancelled: false), .none)

        // Trailing final flush updates arrive while finalizing and are preserved until completeFinish().
        holdGate.transcript = "  Spoken flash note with trailing word.  "
        XCTAssertEqual(holdGate.completeFinish(), "Spoken flash note with trailing word.")
        XCTAssertFalse(holdGate.isFinalizing)
        XCTAssertTrue(holdGate.canArmPress)
        XCTAssertEqual(holdGate.transcript, "")

        // 3. Cancelled hold clears transcript immediately and returns to ready state.
        XCTAssertTrue(holdGate.beginHold())
        holdGate.transcript = "Discard me"
        XCTAssertEqual(holdGate.beginFinish(cancelled: true), .cancelled)
        XCTAssertFalse(holdGate.isRecording)
        XCTAssertFalse(holdGate.isFinalizing)
        XCTAssertTrue(holdGate.canArmPress)
        XCTAssertEqual(holdGate.transcript, "")
    }

    @MainActor
    func testVoiceCaptureEngineStopAndPauseAreIdempotentFromIdle() {
        let engine = IPadVoiceCaptureEngine()
        XCTAssertEqual(engine.state, .idle)
        XCTAssertFalse(engine.isListeningOrPaused)

        engine.pauseRecording()
        XCTAssertEqual(engine.state, .idle)
        XCTAssertFalse(engine.isListeningOrPaused)

        engine.stopRecording()
        XCTAssertEqual(engine.state, .idle)
        XCTAssertEqual(engine.audioLevel, 0)
    }

    func testShortNotesMutationGatePreventsDoubleSubmitAndCrossActionRaces() {
        var gate = IPadShortNotesMutationGate()

        XCTAssertTrue(gate.beginMerge())
        XCTAssertFalse(gate.beginMerge())
        gate.endMerge()
        XCTAssertTrue(gate.beginMerge())
        gate.endMerge()

        XCTAssertTrue(gate.beginLegacyMigration())
        XCTAssertFalse(gate.beginLegacyMigration())
        gate.endLegacyMigration()
        XCTAssertTrue(gate.beginLegacyMigration())
        gate.endLegacyMigration()

        let noteA = URL(fileURLWithPath: "/tmp/vault/Short Notes/note-a.md")
        let noteADot = URL(fileURLWithPath: "/tmp/vault/Short Notes/./note-a.md")
        let noteB = URL(fileURLWithPath: "/tmp/vault/Short Notes/note-b.md")

        XCTAssertFalse(gate.isItemInFlight(noteA))
        XCTAssertTrue(gate.beginItemMutation(noteA))
        XCTAssertTrue(gate.isItemInFlight(noteADot))
        XCTAssertFalse(gate.beginItemMutation(noteADot))
        XCTAssertTrue(gate.beginItemMutation(noteB))

        gate.endItemMutation(noteADot)
        XCTAssertFalse(gate.isItemInFlight(noteA))
        XCTAssertTrue(gate.isItemInFlight(noteB))
        gate.endItemMutation(noteB)
        XCTAssertFalse(gate.isItemInFlight(noteB))
    }

    func testQuickCaptureTagDraftHelperCommitsPendingMultiTagsAndDeduplicatesCaseInsensitively() {
        let suggested = ["work", "reading", "ideas"]

        // Multi-tag parsing with '#', English/Chinese commas, semicolons, and whitespace
        XCTAssertEqual(
            IPadQuickCaptureTagDraftHelper.parseDraft(" #Work, ideas，#Reading;  work  #swift "),
            ["Work", "ideas", "Reading", "swift"]
        )

        // Pending draft is automatically committed on save and canonicalized against suggestedTags
        var selected: Set<String> = ["ideas"]
        let merged = IPadQuickCaptureTagDraftHelper.mergedTags(
            selected: selected,
            pendingDraft: "#WORK, #NewTag",
            suggestedTags: suggested
        )
        XCTAssertEqual(merged, ["ideas", "NewTag", "work"])

        // Case-insensitive toggle removes existing tag rather than inserting duplicate
        IPadQuickCaptureTagDraftHelper.toggle("IDEAS", in: &selected, suggestedTags: suggested)
        XCTAssertTrue(selected.isEmpty)
        IPadQuickCaptureTagDraftHelper.toggle("WORK", in: &selected, suggestedTags: suggested)
        XCTAssertTrue(IPadQuickCaptureTagDraftHelper.contains("work", in: selected))
        XCTAssertEqual(selected, ["work"])

        // Display tags stay deduplicated case-insensitively with selected first
        let display = IPadQuickCaptureTagDraftHelper.displayTags(selected: selected, suggestedTags: suggested)
        XCTAssertEqual(display, ["work", "reading", "ideas"])
    }

    func testShortNotesFeedFilterPolicyCaseInsensitiveTagsAndMergeEntryReset() {
        let now = Date()
        let note1 = LeafspanShortNote(
            id: "Short Notes/1.md",
            relativePath: "Short Notes/1.md",
            title: "One",
            body: "One",
            previewText: "One",
            tags: ["Work", "idea"],
            isPinned: true,
            createdAt: now,
            modifiedAt: now,
            source: "voice"
        )
        let note2 = LeafspanShortNote(
            id: "Short Notes/2.md",
            relativePath: "Short Notes/2.md",
            title: "Two",
            body: "Two",
            previewText: "Two",
            tags: ["work"],
            isPinned: false,
            createdAt: now,
            modifiedAt: now,
            source: "quick-capture"
        )
        let notes = [note1, note2]

        // Case-insensitive tag aggregation collapses "Work" + "work" into one top tag
        let top = IPadShortNotesFeedFilterPolicy.topTags(from: notes)
        XCTAssertEqual(top.count, 2)
        XCTAssertEqual(top.first?.lowercased(), "work")

        // Case-insensitive filtering matches both notes for "work"
        XCTAssertEqual(IPadShortNotesFeedFilterPolicy.filter(notes, by: .tag("work")).count, 2)
        XCTAssertEqual(IPadShortNotesFeedFilterPolicy.filter(notes, by: .pinned).count, 1)
        XCTAssertEqual(IPadShortNotesFeedFilterPolicy.filter(notes, by: .voice).count, 1)

        // Entering merge mode from a 1-item filter resets to .all so user is never stranded
        XCTAssertEqual(
            IPadShortNotesFeedFilterPolicy.filterForEnteringMerge(current: .pinned, notes: notes),
            .all
        )
        XCTAssertEqual(
            IPadShortNotesFeedFilterPolicy.filterForEnteringMerge(current: .tag("idea"), notes: notes),
            .all
        )
        // Entering merge mode from a >=2-item filter preserves the filter
        XCTAssertEqual(
            IPadShortNotesFeedFilterPolicy.filterForEnteringMerge(current: .tag("work"), notes: notes),
            .tag("work")
        )

        // Reconcile resets stale filters when matching notes disappear
        XCTAssertEqual(
            IPadShortNotesFeedFilterPolicy.reconciledFilter(.pinned, for: [note2]),
            .all
        )
        XCTAssertEqual(
            IPadShortNotesFeedFilterPolicy.reconciledFilter(.tag("WORK"), for: [note2]),
            .tag("WORK")
        )
    }

    func testFolderShortNoteWithoutExplicitTypeUnpinsPromotesWithBodyTitleAndSyncsEdits() async throws {
        let shortFolder = tempWorkspace.appendingPathComponent("Short Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: shortFolder, withIntermediateDirectories: true)

        let noteURL = shortFolder.appendingPathComponent("2026-12-26-130000.md")
        try """
        ---
        pinned: true
        ---

        # Reading Summary

        Initial takeaway #reading
        """.write(to: noteURL, atomically: true, encoding: .utf8)

        let regularURL = tempWorkspace.appendingPathComponent("Long Guide.md")
        try "# Long Guide\n\nNormal note.\n".write(to: regularURL, atomically: true, encoding: .utf8)

        // 1. Folder-only short note must toggle off pin cleanly and re-pin cleanly.
        let unpinned = try IPadShortNoteService.togglePin(at: noteURL)
        XCTAssertFalse(unpinned)
        let repinned = try IPadShortNoteService.togglePin(at: noteURL)
        XCTAssertTrue(repinned)

        // 2. Editing a short note's text or tags changes widget snapshot signature even with identical mtime.
        let fixedDate = Date(timeIntervalSince1970: 1_766_700_000)
        let beforeItem = LeafspanWidgetShortNoteItem(
            id: "Short Notes/2026-12-26-130000.md",
            relativePath: "Short Notes/2026-12-26-130000.md",
            title: "Reading Summary",
            preview: "Initial takeaway #reading",
            tags: ["reading"],
            isPinned: true,
            createdAt: fixedDate,
            modifiedAt: fixedDate
        )
        let editedBodyItem = LeafspanWidgetShortNoteItem(
            id: "Short Notes/2026-12-26-130000.md",
            relativePath: "Short Notes/2026-12-26-130000.md",
            title: "Reading Summary",
            preview: "Updated takeaway #reading #insight",
            tags: ["reading", "insight"],
            isPinned: true,
            createdAt: fixedDate,
            modifiedAt: fixedDate
        )
        XCTAssertNotEqual(
            IPadShortNoteService.widgetSnapshotSignature(for: [beforeItem], workspaceName: "Vault"),
            IPadShortNoteService.widgetSnapshotSignature(for: [editedBodyItem], workspaceName: "Vault")
        )
        XCTAssertEqual(
            IPadShortNoteService.widgetSnapshotSignature(for: [beforeItem], workspaceName: "Vault"),
            IPadShortNoteService.widgetSnapshotSignature(for: [beforeItem], workspaceName: "Vault")
        )

        // 3. Coordinator refreshes short notes when a short note is saved on disk, without scanning regular notes synchronously.
        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator, expectedShortNotes: 1)
        XCTAssertEqual(coordinator.shortNotes.first?.previewText, "# Reading Summary\nInitial takeaway #reading")

        try """
        ---
        pinned: true
        ---

        # Reading Summary

        Updated takeaway #reading #insight
        """.write(to: noteURL, atomically: true, encoding: .utf8)

        XCTAssertTrue(
            IPadShortNoteService.shouldImmediatelyRefreshShortNotesOnSave(
                url: noteURL,
                knownShortNoteDocs: coordinator.shortNoteDocuments,
                workspaceRoot: tempWorkspace
            )
        )
        XCTAssertFalse(
            IPadShortNoteService.shouldImmediatelyRefreshShortNotesOnSave(
                url: regularURL,
                knownShortNoteDocs: coordinator.shortNoteDocuments,
                workspaceRoot: tempWorkspace
            )
        )

        IPadShortNoteService.refreshShortNotesIfNeeded(forSavedMarkdownAt: noteURL, in: coordinator)
        for _ in 0..<200 {
            if coordinator.shortNotes.first?.tags.contains("insight") == true { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(coordinator.shortNotes.first?.previewText, "# Reading Summary\nUpdated takeaway #reading #insight")
        XCTAssertEqual(Set(coordinator.shortNotes.first?.tags ?? []), Set(["reading", "insight"]))

        // 4. Promoting folder-only short note uses its heading/body title ("Reading Summary.md"), not raw timestamp filename.
        let promotedURL = try IPadShortNoteService.promoteToLongNote(at: noteURL, workspaceRoot: tempWorkspace)
        XCTAssertEqual(promotedURL.lastPathComponent, "Reading Summary.md")
        XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: promotedURL.path))
    }
    func testQuickCaptureInlineTagExtractionAndMergeIgnoresCodeHeadingsAndURLs() {
        let body = """
        # Heading Should Be Ignored
        ## Subheading
        今天想到了 #产品想法 和 #SwiftUI，还有 #iOS-27 与 #work/notes/
        Pure number #123 and URL https://example.com/page#anchor should be skipped.
        Inline code `#notATag` and fenced block:
        ```swift
        // #codeCommentTag
        ```
        Duplicate #swiftui should dedupe case-insensitively.
        """
        let extracted = IPadQuickCaptureTagDraftHelper.extractInlineTags(from: body)
        XCTAssertEqual(extracted, ["产品想法", "SwiftUI", "iOS-27", "work/notes"])

        let merged = IPadQuickCaptureTagDraftHelper.mergedTags(
            selected: ["Reading"],
            pendingDraft: "#focus",
            bodyText: "Note with #swiftui and #产品想法",
            suggestedTags: ["SwiftUI", "Reading"]
        )
        XCTAssertEqual(merged, ["focus", "Reading", "SwiftUI", "产品想法"])
    }

    func testPromoteMovesOriginalToRecentlyDeletedAndCollectReportCountsEvictedPlaceholders() throws {
        let shortDir = tempWorkspace.appendingPathComponent("Short Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: shortDir, withIntermediateDirectories: true)

        let shortURL = try IPadShortNoteService.createShortNote(
            body: "Safe iPad promote note",
            title: "Safe Promote",
            tags: ["safety"],
            workspaceRoot: tempWorkspace
        )
        let evictedURL = shortDir.appendingPathComponent("2026-12-28 120000.md")
        let placeholderURL = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedURL)
        try Data("icloud-stub".utf8).write(to: placeholderURL)

        let localDoc = LeafspanDocument(url: shortURL, kind: .markdown, modifiedAt: Date())
        let report = IPadShortNoteService.collectShortNotesReport(from: [localDoc], workspaceRoot: tempWorkspace)
        XCTAssertEqual(report.notes.count, 1)
        XCTAssertEqual(report.evictedCount, 1)

        let promotedURL = try IPadShortNoteService.promoteToLongNote(at: shortURL, workspaceRoot: tempWorkspace)
        XCTAssertTrue(FileManager.default.fileExists(atPath: promotedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: shortURL.path))

        let trashed = LeafspanDocumentTrashManager.listTrashed(workspaceRoot: tempWorkspace)
        XCTAssertEqual(trashed.count, 1)
        XCTAssertEqual(trashed.first?.record.itemName, shortURL.lastPathComponent)

        if let trashedEntry = trashed.first {
            let restored = try LeafspanDocumentTrashManager.restore(trashedEntry.id, workspaceRoot: tempWorkspace)
            XCTAssertTrue(FileManager.default.fileExists(atPath: restored.restoredURL.path))
        }
    }

    func testWidgetOutboxDrainPreservesTimestampSkipsEmptyAndSerializesConcurrentDrains() async throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanWidgetOutboxTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let capturedAt = Date(timeIntervalSince1970: 1_760_000_000)
        try LeafspanWidgetSharedStore.appendOutbox(
            LeafspanWidgetOutboxEntry(id: "valid-1", body: "Widget thought", tags: ["widget"], createdAt: capturedAt, source: "widget"),
            to: container
        )
        try LeafspanWidgetSharedStore.appendOutbox(
            LeafspanWidgetOutboxEntry(id: "blank-1", body: "   \n\t  ", tags: [], createdAt: capturedAt, source: "widget"),
            to: container
        )

        async let firstDrain = IPadShortNoteService.drainWidgetOutboxInBackground(workspaceRoot: tempWorkspace, containerURL: container)
        async let secondDrain = IPadShortNoteService.drainWidgetOutboxInBackground(workspaceRoot: tempWorkspace, containerURL: container)
        let (r1, r2) = await (firstDrain, secondDrain)

        XCTAssertEqual(r1.importedCount + r2.importedCount, 1)
        XCTAssertTrue(LeafspanWidgetSharedStore.loadOutbox(from: container).isEmpty)

        let shortDir = tempWorkspace.appendingPathComponent("Short Notes", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: shortDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" }
        XCTAssertEqual(files.count, 1)
        let content = try String(contentsOf: files[0], encoding: .utf8)
        XCTAssertTrue(content.contains("Widget thought"))
        XCTAssertEqual(LeafspanShortNoteParser.parse(markdown: content, relativePath: "Short Notes/\(files[0].lastPathComponent)")?.createdAt.timeIntervalSince1970 ?? 0, capturedAt.timeIntervalSince1970, accuracy: 1.0)
    }

    func testShareInboxDrainSerializesAndQuarantinesPoisonItems() async throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanShareInboxTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let validItem = LeafspanShareInboxItem(
            id: "share-valid",
            kind: .markdown,
            displayName: "Article Clip",
            payloadFilename: "Article Clip.md",
            targetFolderRelativePath: "Clips"
        )
        try LeafspanShareImportSharedStore.enqueueItem(
            validItem,
            payloadData: Data("# Article Clip\nBody".utf8),
            in: container
        )

        // Create a symlinked payload item directly in the inbox to simulate a poison/unsafe entry.
        let outsideSecret = container.appendingPathComponent("outside.txt")
        try Data("secret".utf8).write(to: outsideSecret)
        let symlinkItem = LeafspanShareInboxItem(
            id: "share-symlink",
            kind: .file,
            displayName: "Escape",
            payloadFilename: "Escape.txt",
            targetFolderRelativePath: ""
        )
        try LeafspanShareImportSharedStore.enqueueItem(symlinkItem, payloadData: Data("placeholder".utf8), in: container)
        let symlinkPayloadURL = LeafspanShareImportSharedStore.payloadURL(for: symlinkItem, in: container)
        try FileManager.default.removeItem(at: symlinkPayloadURL)
        try FileManager.default.createSymbolicLink(at: symlinkPayloadURL, withDestinationURL: outsideSecret)

        let workspaceRoot = tempWorkspace!
        async let d1 = Task.detached { IPadShareInboxService.drainInbox(workspaceRoot: workspaceRoot, containerURL: container) }.value
        async let d2 = Task.detached { IPadShareInboxService.drainInbox(workspaceRoot: workspaceRoot, containerURL: container) }.value
        let (res1, res2) = await (d1, d2)

        XCTAssertEqual(res1.importedCount + res2.importedCount, 1)
        XCTAssertEqual(res1.quarantinedCount + res2.quarantinedCount, 1)
        XCTAssertTrue(LeafspanShareImportSharedStore.loadInbox(from: container).isEmpty)
        XCTAssertEqual(LeafspanShareImportSharedStore.loadFailedInbox(from: container).map(\.id), ["share-symlink"])

        let importedClip = tempWorkspace.appendingPathComponent("Clips/Article Clip.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedClip.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("Escape.txt").path))
    }

    func testDrainInboxPreservesExtensionForLongFilenames() throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanShareLongNameTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let longTitle = String(repeating: "ResearchPaperTitle_", count: 8) // > 120 chars
        let longItem = LeafspanShareInboxItem(
            id: "share-long-pdf",
            kind: .pdf,
            displayName: longTitle,
            payloadFilename: "\(longTitle).pdf",
            targetFolderRelativePath: ""
        )
        try LeafspanShareImportSharedStore.enqueueItem(
            longItem,
            payloadData: Data("%PDF-1.4\n".utf8),
            in: container
        )

        let result = IPadShareInboxService.drainInbox(workspaceRoot: tempWorkspace, containerURL: container)
        XCTAssertEqual(result.importedCount, 1)
        XCTAssertEqual(result.lastImportedURL?.pathExtension.lowercased(), "pdf")
        XCTAssertTrue(LeafspanShareImportSharedStore.loadInbox(from: container).isEmpty)
    }

    func testSyncWidgetSnapshotRetriesAfterSaveFailureAndSuppressesSpuriousReload() throws {
        let uniqueWorkspace = "WidgetSyncWorkspace-\(UUID().uuidString)"
        let note = LeafspanShortNote(
            id: "Short Notes/retry.md",
            relativePath: "Short Notes/retry.md",
            title: "Retry Note",
            body: "Retry Note",
            previewText: "Retry Note",
            tags: ["widget"],
            isPinned: true,
            createdAt: Date(timeIntervalSince1970: 1_760_000_000),
            modifiedAt: Date(timeIntervalSince1970: 1_760_000_000),
            source: "ipad"
        )

        let badContainer = tempWorkspace.appendingPathComponent("not-a-directory")
        try Data("blocker".utf8).write(to: badContainer)

        var reloadCount = 0
        let firstAttemptSaved = IPadShortNoteService.syncWidgetSnapshot(
            shortNotes: [note],
            workspaceName: uniqueWorkspace,
            containerURL: badContainer,
            reloadTimelines: { reloadCount += 1 }
        )
        XCTAssertFalse(firstAttemptSaved)
        XCTAssertEqual(reloadCount, 0)

        let goodContainer = tempWorkspace.appendingPathComponent("widget-container", isDirectory: true)
        try FileManager.default.createDirectory(at: goodContainer, withIntermediateDirectories: true)

        let retrySaved = IPadShortNoteService.syncWidgetSnapshot(
            shortNotes: [note],
            workspaceName: uniqueWorkspace,
            containerURL: goodContainer,
            reloadTimelines: { reloadCount += 1 }
        )
        XCTAssertTrue(retrySaved)
        XCTAssertEqual(reloadCount, 1)
        let loaded = try XCTUnwrap(LeafspanWidgetSharedStore.loadSnapshot(from: goodContainer))
        XCTAssertEqual(loaded.workspaceName, uniqueWorkspace)
        XCTAssertEqual(loaded.items.map(\.id), ["Short Notes/retry.md"])

        let deduplicatedSaved = IPadShortNoteService.syncWidgetSnapshot(
            shortNotes: [note],
            workspaceName: uniqueWorkspace,
            containerURL: goodContainer,
            reloadTimelines: { reloadCount += 1 }
        )
        XCTAssertFalse(deduplicatedSaved)
        XCTAssertEqual(reloadCount, 1)
    }

    func testMergedOutboxDropWarningIncludesExactCountAndPreservesExistingError() {
        XCTAssertNil(IPadShortNoteService.mergedOutboxDropWarning(existingError: nil, droppedCount: 0))
        XCTAssertEqual(
            IPadShortNoteService.mergedOutboxDropWarning(existingError: "Prior error", droppedCount: 0),
            "Prior error"
        )

        let standalone = IPadShortNoteService.mergedOutboxDropWarning(existingError: nil, droppedCount: 3)
        XCTAssertNotNil(standalone)
        XCTAssertTrue(standalone?.contains("3") == true)

        let combined = IPadShortNoteService.mergedOutboxDropWarning(existingError: "Share inbox failed.", droppedCount: 2)
        XCTAssertTrue(combined?.contains("Share inbox failed.") == true)
        XCTAssertTrue(combined?.contains("2") == true)
    }

    func testDrainInboxStripsDuplicateExtensionsAndIncrementsCollisionsCleanly() throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanShareExtDupTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let items: [(LeafspanShareInboxItem, Data)] = [
            (
                LeafspanShareInboxItem(
                    id: "dup-pdf-1",
                    kind: .pdf,
                    displayName: "foo.pdf",
                    payloadFilename: "foo.pdf.pdf",
                    targetFolderRelativePath: ""
                ),
                Data("%PDF-1.4-first".utf8)
            ),
            (
                LeafspanShareInboxItem(
                    id: "dup-pdf-2",
                    kind: .pdf,
                    displayName: "foo.PDF",
                    payloadFilename: "foo.pdf",
                    targetFolderRelativePath: ""
                ),
                Data("%PDF-1.4-second".utf8)
            ),
            (
                LeafspanShareInboxItem(
                    id: "multidot-pdf",
                    kind: .pdf,
                    displayName: "v1.2.pdf",
                    payloadFilename: "v1.2.pdf",
                    targetFolderRelativePath: ""
                ),
                Data("%PDF-1.4-v12".utf8)
            ),
            (
                LeafspanShareInboxItem(
                    id: "dup-md",
                    kind: .markdown,
                    displayName: "note.md",
                    payloadFilename: "note.md.md",
                    targetFolderRelativePath: ""
                ),
                Data("# Note".utf8)
            ),
            (
                LeafspanShareInboxItem(
                    id: "no-ext",
                    kind: .file,
                    displayName: "README",
                    payloadFilename: "README",
                    targetFolderRelativePath: ""
                ),
                Data("readme".utf8)
            )
        ]

        for (item, data) in items {
            try LeafspanShareImportSharedStore.enqueueItem(item, payloadData: data, in: container)
        }

        let result = IPadShareInboxService.drainInbox(workspaceRoot: tempWorkspace, containerURL: container)
        XCTAssertEqual(result.importedCount, 5)
        XCTAssertEqual(result.quarantinedCount, 0)
        XCTAssertTrue(LeafspanShareImportSharedStore.loadInbox(from: container).isEmpty)

        XCTAssertTrue(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("foo.pdf").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("foo 2.pdf").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("v1.2.pdf").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("note.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("README").path))

        XCTAssertFalse(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("foo.pdf.pdf").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("foo.PDF.pdf").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("v1.2.pdf.pdf").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("note.md.md").path))
    }

    func testSyncFoldersSnapshotRetriesAfterSaveFailureFiltersLockedFoldersAndRedactsWhenAppLockEnabled() throws {
        let workspaceRoot = tempWorkspace.appendingPathComponent("FoldersSync-\(UUID().uuidString)", isDirectory: true)
        let publicFolderURL = workspaceRoot.appendingPathComponent("Projects", isDirectory: true)
        let lockedFolderURL = workspaceRoot.appendingPathComponent("Private", isDirectory: true)
        let nestedLockedURL = lockedFolderURL.appendingPathComponent("Diary", isDirectory: true)
        try FileManager.default.createDirectory(at: publicFolderURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nestedLockedURL, withIntermediateDirectories: true)

        let folders = [
            LeafspanDocument(url: publicFolderURL, kind: .folder),
            LeafspanDocument(url: lockedFolderURL, kind: .folder),
            LeafspanDocument(url: nestedLockedURL, kind: .folder)
        ]
        let lockedPaths: Set<String> = [lockedFolderURL.standardizedFileURL.path]

        // 1. Failed save must NOT poison lastFoldersSignature for the same container.
        let retryContainer = tempWorkspace.appendingPathComponent("folders-retry-container", isDirectory: false)
        try Data("blocker".utf8).write(to: retryContainer)
        let failedAttempt = IPadShareInboxService.syncFoldersSnapshot(
            folders: folders,
            workspaceRoot: workspaceRoot,
            lockedPaths: lockedPaths,
            appLockEnabled: false,
            containerURL: retryContainer
        )
        XCTAssertFalse(failedAttempt)

        // 2. Subsequent call to the same container path succeeds and excludes locked folder + descendants.
        try FileManager.default.removeItem(at: retryContainer)
        try FileManager.default.createDirectory(at: retryContainer, withIntermediateDirectories: true)
        let saved = IPadShareInboxService.syncFoldersSnapshot(
            folders: folders,
            workspaceRoot: workspaceRoot,
            lockedPaths: lockedPaths,
            appLockEnabled: false,
            containerURL: retryContainer
        )
        XCTAssertTrue(saved)
        let loaded = try XCTUnwrap(LeafspanShareImportSharedStore.loadFoldersSnapshot(from: retryContainer))
        XCTAssertEqual(loaded.workspaceName, workspaceRoot.lastPathComponent)
        XCTAssertEqual(loaded.folders.map(\.relativePath), ["Projects"])

        // 3. Identical state is deduplicated.
        XCTAssertFalse(
            IPadShareInboxService.syncFoldersSnapshot(
                folders: folders,
                workspaceRoot: workspaceRoot,
                lockedPaths: lockedPaths,
                appLockEnabled: false,
                containerURL: retryContainer
            )
        )

        // 4. Enabling App Lock redacts workspaceName and folders completely.
        XCTAssertTrue(
            IPadShareInboxService.syncFoldersSnapshot(
                folders: folders,
                workspaceRoot: workspaceRoot,
                lockedPaths: lockedPaths,
                appLockEnabled: true,
                containerURL: retryContainer
            )
        )
        let redacted = try XCTUnwrap(LeafspanShareImportSharedStore.loadFoldersSnapshot(from: retryContainer))
        XCTAssertEqual(redacted.workspaceName, "")
        XCTAssertTrue(redacted.folders.isEmpty)
    }

    func testWidgetOutboxDrainSurfacesCorruptOutboxAndPreservesBackup() throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanWidgetCorruptDrain-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let outboxURL = container.appendingPathComponent(LeafspanWidgetSharedStore.outboxFilename)
        try Data("{corrupt".utf8).write(to: outboxURL)

        let report = IPadShortNoteService.drainWidgetOutboxReport(
            workspaceRoot: tempWorkspace,
            containerURL: container
        )
        XCTAssertEqual(report.importedCount, 0)
        XCTAssertNotNil(report.errorMessage)
        let files = try FileManager.default.contentsOfDirectory(atPath: container.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("short-notes-outbox.corrupt-") && $0.hasSuffix(".json") })
    }

    func testSyncWidgetSnapshotRetriesAfterFailureAndScopesSignatureToContainer() throws {
        let workspaceName = "Vault-\(UUID().uuidString)"
        let note = LeafspanShortNote(
            id: "w1",
            relativePath: "Short Notes/w1.md",
            title: "Widget sync test",
            body: "Widget sync test note",
            previewText: "Widget sync test note",
            tags: ["sync"],
            isPinned: true,
            createdAt: Date(timeIntervalSince1970: 1_766_000_000),
            modifiedAt: Date(timeIntervalSince1970: 1_766_000_000),
            source: "app"
        )
        let blockerContainer = tempWorkspace.appendingPathComponent("widget-retry-blocker", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: blockerContainer) }
        try Data("blocker".utf8).write(to: blockerContainer)

        var reloads = 0
        XCTAssertFalse(
            IPadShortNoteService.syncWidgetSnapshot(
                shortNotes: [note],
                workspaceName: workspaceName,
                containerURL: blockerContainer,
                reloadTimelines: { reloads += 1 }
            )
        )
        XCTAssertEqual(reloads, 0)

        try FileManager.default.removeItem(at: blockerContainer)
        try FileManager.default.createDirectory(at: blockerContainer, withIntermediateDirectories: true)
        XCTAssertTrue(
            IPadShortNoteService.syncWidgetSnapshot(
                shortNotes: [note],
                workspaceName: workspaceName,
                containerURL: blockerContainer,
                reloadTimelines: { reloads += 1 }
            )
        )
        XCTAssertEqual(reloads, 1)

        // Identical state in same container is deduplicated.
        XCTAssertFalse(
            IPadShortNoteService.syncWidgetSnapshot(
                shortNotes: [note],
                workspaceName: workspaceName,
                containerURL: blockerContainer,
                reloadTimelines: { reloads += 1 }
            )
        )
        XCTAssertEqual(reloads, 1)

        // Different container must still write even with identical notes and workspaceName.
        let secondContainer = tempWorkspace.appendingPathComponent("widget-second-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: secondContainer, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: secondContainer) }
        XCTAssertTrue(
            IPadShortNoteService.syncWidgetSnapshot(
                shortNotes: [note],
                workspaceName: workspaceName,
                containerURL: secondContainer,
                reloadTimelines: { reloads += 1 }
            )
        )
        XCTAssertEqual(reloads, 2)
    }

    func testDisplayedShortNoteDocumentsScopesBatchSelectionToActiveFilterAndAppLock() throws {
        let shortFolder = tempWorkspace.appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: shortFolder, withIntermediateDirectories: true)

        let pinnedWorkURL = shortFolder.appendingPathComponent("pinned-work.md").standardizedFileURL
        let voiceInboxURL = shortFolder.appendingPathComponent("voice-inbox.md").standardizedFileURL
        let lockedPinnedWorkURL = shortFolder.appendingPathComponent("locked-pinned-work.md").standardizedFileURL
        for url in [pinnedWorkURL, voiceInboxURL, lockedPinnedWorkURL] {
            try Data("body".utf8).write(to: url)
        }

        let notes = [
            LeafspanShortNote(
                id: "n1",
                relativePath: "\(LeafspanShortNoteParser.folderName)/pinned-work.md",
                title: "Pinned Work",
                body: "Pinned work note",
                previewText: "Pinned work note",
                tags: ["Work"],
                isPinned: true,
                createdAt: Date(timeIntervalSince1970: 1_766_000_003),
                modifiedAt: Date(timeIntervalSince1970: 1_766_000_003),
                source: "quick-capture"
            ),
            LeafspanShortNote(
                id: "n2",
                relativePath: "\(LeafspanShortNoteParser.folderName)/locked-pinned-work.md",
                title: "Locked Pinned Work",
                body: "Secret note",
                previewText: "Secret note",
                tags: ["Work"],
                isPinned: true,
                createdAt: Date(timeIntervalSince1970: 1_766_000_002),
                modifiedAt: Date(timeIntervalSince1970: 1_766_000_002),
                source: "voice"
            ),
            LeafspanShortNote(
                id: "n3",
                relativePath: "\(LeafspanShortNoteParser.folderName)/voice-inbox.md",
                title: "Voice Inbox",
                body: "Voice note",
                previewText: "Voice note",
                tags: ["Inbox"],
                isPinned: false,
                createdAt: Date(timeIntervalSince1970: 1_766_000_001),
                modifiedAt: Date(timeIntervalSince1970: 1_766_000_001),
                source: "voice-hold"
            )
        ]

        let docs = [
            LeafspanDocument(url: pinnedWorkURL, kind: .markdown),
            LeafspanDocument(url: lockedPinnedWorkURL, kind: .markdown),
            LeafspanDocument(url: voiceInboxURL, kind: .markdown)
        ]
        let protectedPaths: Set<String> = [lockedPinnedWorkURL.path]

        let allDocs = IPadLibraryFeedControlsPolicy.displayedShortNoteDocuments(
            notes: notes,
            documents: docs,
            filter: .all,
            workspaceRoot: tempWorkspace,
            protectedPaths: protectedPaths
        )
        XCTAssertEqual(allDocs.map(\.url), [pinnedWorkURL, lockedPinnedWorkURL, voiceInboxURL])

        let pinnedDocs = IPadLibraryFeedControlsPolicy.displayedShortNoteDocuments(
            notes: notes,
            documents: docs,
            filter: .pinned,
            workspaceRoot: tempWorkspace,
            protectedPaths: protectedPaths
        )
        XCTAssertEqual(pinnedDocs.map(\.url), [pinnedWorkURL])

        let voiceDocs = IPadLibraryFeedControlsPolicy.displayedShortNoteDocuments(
            notes: notes,
            documents: docs,
            filter: .voice,
            workspaceRoot: tempWorkspace,
            protectedPaths: protectedPaths
        )
        XCTAssertEqual(voiceDocs.map(\.url), [voiceInboxURL])

        let tagDocs = IPadLibraryFeedControlsPolicy.displayedShortNoteDocuments(
            notes: notes,
            documents: docs,
            filter: .tag("work"),
            workspaceRoot: tempWorkspace,
            protectedPaths: protectedPaths
        )
        XCTAssertEqual(tagDocs.map(\.url), [pinnedWorkURL])
    }

    func testShortNotesMergeSelectionPrunesHiddenAndLockedNotes() {
        let a = URL(fileURLWithPath: "/tmp/workspace/Short Notes/a.md")
        let b = URL(fileURLWithPath: "/tmp/workspace/Short Notes/b.md")
        let c = URL(fileURLWithPath: "/tmp/workspace/Short Notes/c.md")

        let pruned = IPadLibraryFeedControlsPolicy.prunedMergeSelection(
            [a, b, c],
            visibleURLs: [a, c]
        )
        XCTAssertEqual(pruned, [a.standardizedFileURL, c.standardizedFileURL])

        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.shouldExitMergeSelection(
                isMergeSelecting: true,
                visibleCount: 2
            )
        )
        XCTAssertTrue(
            IPadLibraryFeedControlsPolicy.shouldExitMergeSelection(
                isMergeSelecting: true,
                visibleCount: 1
            )
        )
        XCTAssertFalse(
            IPadLibraryFeedControlsPolicy.shouldExitMergeSelection(
                isMergeSelecting: false,
                visibleCount: 0
            )
        )
    }

    func testPromoteToLongNoteReportSurfacesTrashFailureWithoutRemovingOriginal() throws {
        struct SimulatedTrashFailure: LocalizedError {
            var errorDescription: String? { "simulated trash failure" }
        }

        let shortNotesDir = tempWorkspace.appendingPathComponent("Short Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: shortNotesDir, withIntermediateDirectories: true)
        let originalURL = shortNotesDir.appendingPathComponent("2026-12-30-idea.md")
        try """
        ---
        type: short-note
        created: 2026-12-30T10:00:00Z
        ---

        # Keep Original On Trash Failure

        Body content survives.
        """.write(to: originalURL, atomically: true, encoding: .utf8)

        let report = try IPadShortNoteService.promoteToLongNoteReport(
            at: originalURL,
            workspaceRoot: tempWorkspace,
            isSourceLocked: true,
            trashOriginal: { _, _, _ in throw SimulatedTrashFailure() }
        )

        XCTAssertFalse(report.didTrashOriginal)
        XCTAssertEqual(report.trashErrorMessage, "simulated trash failure")
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: report.url.path))
        let promotedText = try String(contentsOf: report.url, encoding: .utf8)
        XCTAssertTrue(promotedText.contains("Body content survives."))
    }

    func testPromoteToLongNoteAsyncHonorsCancellation() async throws {
        let shortNotesDir = tempWorkspace.appendingPathComponent("Short Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: shortNotesDir, withIntermediateDirectories: true)
        let originalURL = shortNotesDir.appendingPathComponent("2026-12-30-cancel.md")
        try """
        ---
        type: short-note
        created: 2026-12-30T10:00:00Z
        ---

        # Cancelled Promote
        """.write(to: originalURL, atomically: true, encoding: .utf8)

        let task = Task {
            try await IPadShortNoteService.promoteToLongNoteReportAsync(
                at: originalURL,
                workspaceRoot: tempWorkspace
            )
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            XCTAssertTrue(FileManager.default.fileExists(atPath: originalURL.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("Cancelled Promote.md").path))
        }
    }

    func testQuickCaptureAndMergeAsyncHonorCancellationWithoutDiskWrites() async throws {
        let captureTask = Task {
            try await IPadShortNoteService.createQuickCaptureDocumentAsync(
                body: "Should not be written when cancelled",
                title: "Cancelled Capture",
                tags: ["cancel"],
                targetDirectory: tempWorkspace,
                workspaceRoot: tempWorkspace,
                source: "quick-capture"
            )
        }
        captureTask.cancel()
        do {
            _ = try await captureTask.value
            XCTFail("Expected CancellationError for cancelled quick capture")
        } catch is CancellationError {
            let shortNotesDir = tempWorkspace.appendingPathComponent("Short Notes", isDirectory: true)
            let createdFiles = (try? FileManager.default.contentsOfDirectory(atPath: shortNotesDir.path)) ?? []
            XCTAssertTrue(createdFiles.isEmpty)
        }

        let shortNotesDir = tempWorkspace.appendingPathComponent("Short Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: shortNotesDir, withIntermediateDirectories: true)
        let firstURL = shortNotesDir.appendingPathComponent("2026-12-30-a.md")
        let secondURL = shortNotesDir.appendingPathComponent("2026-12-30-b.md")
        try "# Note A".write(to: firstURL, atomically: true, encoding: .utf8)
        try "# Note B".write(to: secondURL, atomically: true, encoding: .utf8)

        let mergeTask = Task {
            try await IPadShortNoteService.mergeToLongNoteSerialized(
                urls: [firstURL, secondURL],
                title: "Cancelled Merge",
                workspaceRoot: tempWorkspace,
                removeOriginals: true
            )
        }
        mergeTask.cancel()
        do {
            _ = try await mergeTask.value
            XCTFail("Expected CancellationError for cancelled merge")
        } catch is CancellationError {
            XCTAssertTrue(FileManager.default.fileExists(atPath: firstURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: secondURL.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: tempWorkspace.appendingPathComponent("Cancelled Merge.md").path))
        }
    }

    func testResolveDocumentNeverFallsBackToBareFilenameAcrossFolders() {
        let shortNotesURL = tempWorkspace.appendingPathComponent("Short Notes/idea.md")
        let archiveURL = tempWorkspace.appendingPathComponent("Archive/idea.md")
        let shortNotesDoc = LeafspanDocument(url: shortNotesURL, kind: .markdown, modifiedAt: Date())
        let archiveDoc = LeafspanDocument(url: archiveURL, kind: .markdown, modifiedAt: Date())

        let archiveNote = LeafspanShortNote(
            id: "Archive/idea.md",
            relativePath: "Archive/idea.md",
            title: "Archive Idea",
            body: "Archive content",
            previewText: "Archive content",
            tags: [],
            isPinned: false,
            createdAt: Date(),
            modifiedAt: Date()
        )

        // When exact lookup misses and only Short Notes/idea.md is in candidates,
        // resolveDocument must return nil instead of misbinding by lastPathComponent.
        let misbound = IPadShortNotesFeedView.resolveDocument(
            for: archiveNote,
            workspaceRoot: tempWorkspace,
            lookup: { _ in nil },
            candidates: [shortNotesDoc]
        )
        XCTAssertNil(misbound)

        // When the exact standardized path exists in candidates, resolveDocument binds to it.
        let matched = IPadShortNotesFeedView.resolveDocument(
            for: archiveNote,
            workspaceRoot: tempWorkspace,
            lookup: { _ in nil },
            candidates: [shortNotesDoc, archiveDoc]
        )
        XCTAssertEqual(matched?.url.standardizedFileURL, archiveURL.standardizedFileURL)
    }
}
