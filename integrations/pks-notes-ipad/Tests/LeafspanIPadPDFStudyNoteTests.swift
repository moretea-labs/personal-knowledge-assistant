import LeafspanShared
import PDFKit
import SwiftUI
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadPDFStudyNoteTests: XCTestCase {
    private final class StubStudyNoteLockEvaluator: IPadAppLockAuthEvaluating {
        var biometryKind: IPadBiometryKind = .faceID
        var available = true
        var nextResult: IPadAppLockAuthResult = .authenticated
        private(set) var evaluateCallCount = 0

        func canAuthenticate() -> (available: Bool, errorMessage: String?) {
            (available, nil)
        }

        func evaluate(reason: String) async -> IPadAppLockAuthResult {
            evaluateCallCount += 1
            return nextResult
        }
    }

    private func makeTestImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-studynote-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    func testExplicitNewStudyNoteOpensAndCreatesMarkdownEvenWhenAdjacentOrHandwrittenNoteExists() throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("Lecture.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let adjacentSameStem = dir.appendingPathComponent("Lecture.md")
        try "# Existing Stem Note\n".write(to: adjacentSameStem, atomically: true, encoding: .utf8)

        let handwrittenURL = dir.appendingPathComponent("Lecture - Notes.leafnote")
        try FileManager.default.createDirectory(at: handwrittenURL, withIntermediateDirectories: true)

        // 1. Even when studyNoteURL is already set to an adjacent .md or .leafnote,
        // explicit "New Study Note" must create & open "Lecture - Notes.md" (never no-op).
        let expectedNoteURL = dir.appendingPathComponent("Lecture - Notes.md")
        let firstOutcome = try IPadPDFDocumentHelpers.resolveExplicitMarkdownStudyNote(
            for: pdfURL,
            alreadyRegistered: { _ in false }
        )
        XCTAssertEqual(
            firstOutcome,
            .openAndSelect(url: expectedNoteURL, kind: .markdown, shouldRegisterDocument: true)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedNoteURL.path))
        let createdContent = try String(contentsOf: expectedNoteURL, encoding: .utf8)
        XCTAssertTrue(createdContent.hasPrefix("# Lecture"))

        // 2. If "Lecture - Notes.md" already has user edits and is registered in workspace,
        // triggering "New Study Note" again must still return .openAndSelect (opening split)
        // without overwriting its existing contents or redundantly registering it.
        let customBody = "# Lecture\n\nExisting user study notes.\n"
        try customBody.write(to: expectedNoteURL, atomically: true, encoding: .utf8)

        let reopenOutcome = try IPadPDFDocumentHelpers.resolveExplicitMarkdownStudyNote(
            for: pdfURL,
            alreadyRegistered: { $0.standardizedFileURL == expectedNoteURL.standardizedFileURL }
        )
        XCTAssertEqual(
            reopenOutcome,
            .openAndSelect(url: expectedNoteURL, kind: .markdown, shouldRegisterDocument: false)
        )
        XCTAssertEqual(try String(contentsOf: expectedNoteURL, encoding: .utf8), customBody)

        // 3. Meanwhile, ensureStudyNote (used by Box Excerpt / Quote) still keeps an
        // existing bound study note (such as a .leafnote) when present on disk.
        let ensureHandwritten = try IPadPDFDocumentHelpers.resolveEnsureStudyNote(
            for: pdfURL,
            currentStudyNoteURL: handwrittenURL,
            alreadyRegistered: { _ in true }
        )
        XCTAssertEqual(ensureHandwritten, .keepExisting(url: handwrittenURL))

        // 4. And if the previously bound note disappeared on disk, ensureStudyNote falls
        // back to creating/opening the Markdown study note.
        let missingURL = dir.appendingPathComponent("Deleted.md")
        let ensureMissing = try IPadPDFDocumentHelpers.resolveEnsureStudyNote(
            for: pdfURL,
            currentStudyNoteURL: missingURL,
            alreadyRegistered: { $0.standardizedFileURL == expectedNoteURL.standardizedFileURL }
        )
        XCTAssertEqual(
            ensureMissing,
            .openAndSelect(url: expectedNoteURL, kind: .markdown, shouldRegisterDocument: false)
        )
    }

    func testCreateStudyNoteRejectsSymbolicLinkTarget() throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let outsideTarget = dir.appendingPathComponent("Outside.md")
        try "secret".write(to: outsideTarget, atomically: true, encoding: .utf8)

        let symlinkNote = dir.appendingPathComponent("Paper - Notes.md")
        try FileManager.default.createSymbolicLink(at: symlinkNote, withDestinationURL: outsideTarget)

        XCTAssertThrowsError(try IPadPDFDocumentHelpers.createStudyNote(for: pdfURL))
        XCTAssertEqual(try String(contentsOf: outsideTarget, encoding: .utf8), "secret")
    }

    func testPDFHighlightsPresentationKindSeparatesCompactSheetAndRegularPopover() {
        XCTAssertEqual(IPadPDFHighlightsFollowUpPolicy.presentationKind(isCompact: true), .sheet)
        XCTAssertEqual(IPadPDFHighlightsFollowUpPolicy.presentationKind(isCompact: false), .popover)
    }

    func testCompactHighlightsEditNoteDefersNoteEditorUntilSheetDismissal() {
        let page = PDFPage()
        let annotation = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 80, height: 14), forType: .highlight, withProperties: nil)
        annotation.contents = "Review theorem 2"
        let item = IPadPDFHighlightItem(
            id: "hl-1",
            pageNumber: 1,
            excerpt: "Key theorem statement",
            noteContents: "Review theorem 2",
            typeSymbolName: "highlighter",
            color: .yellow,
            page: page,
            annotation: annotation
        )

        let controller = IPadPDFHighlightsFollowUpController()
        var highlightsDismissed = false
        var presentedDrafts: [(IPadPDFNoteDraft, String)] = []

        controller.requestNoteEdit(
            for: item,
            isCompact: true,
            dismissHighlights: { highlightsDismissed = true },
            presentNoteEditor: { draft, text in
                presentedDrafts.append((draft, text))
            }
        )

        XCTAssertTrue(highlightsDismissed)
        XCTAssertTrue(controller.hasPendingNoteEdit)
        XCTAssertTrue(presentedDrafts.isEmpty, "Compact note editor must wait for Highlights sheet dismissal")

        controller.handleHighlightsDismissed()
        XCTAssertFalse(controller.hasPendingNoteEdit)
        XCTAssertEqual(presentedDrafts.count, 1)
        XCTAssertEqual(presentedDrafts.first?.1, "Review theorem 2")
        XCTAssertTrue(presentedDrafts.first?.0.existingAnnotation === annotation)

        // Subsequent dismissal without another edit request is a safe no-op.
        controller.handleHighlightsDismissed()
        XCTAssertEqual(presentedDrafts.count, 1)
    }

    func testRegularHighlightsEditNoteSchedulesFollowUpAndCancelPreventsStalePresentation() async throws {
        let page = PDFPage()
        let annotation = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 80, height: 14), forType: .highlight, withProperties: nil)
        annotation.contents = "Initial note"
        let item = IPadPDFHighlightItem(
            id: "hl-2",
            pageNumber: 2,
            excerpt: "Excerpt",
            noteContents: "Initial note",
            typeSymbolName: "highlighter",
            color: .green,
            page: page,
            annotation: annotation
        )

        let controller = IPadPDFHighlightsFollowUpController()
        var presentedCount = 0

        controller.requestNoteEdit(
            for: item,
            isCompact: false,
            dismissHighlights: {},
            presentNoteEditor: { _, _ in presentedCount += 1 }
        )
        XCTAssertTrue(controller.hasPendingNoteEdit)
        controller.cancelPending()
        XCTAssertFalse(controller.hasPendingNoteEdit)

        try await Task.sleep(for: .milliseconds(320))
        XCTAssertEqual(presentedCount, 0, "Cancelled regular follow-up must not present stale note editor")
    }

    func testActionPillRemainsVisibleInCompactModeWhileOutlineIsPresented() {
        XCTAssertTrue(
            IPadPDFActionPillVisibilityPolicy.shouldShow(
                isCompact: true,
                isCompactHUDVisible: false,
                isPDFInkMode: false,
                isRegionExcerptMode: false,
                hasSelectedAnnotation: false,
                isSearchPresented: false,
                isHighlightsPresented: false,
                isOutlinePresented: true
            ),
            "Compact PDF action pill must stay mounted while the Outline sheet is presented so page changes do not tear down the sheet"
        )
    }

    func testActionPillRemainsVisibleInCompactModeWhileDictationIsPresented() {
        XCTAssertTrue(
            IPadPDFActionPillVisibilityPolicy.shouldShow(
                isCompact: true,
                isCompactHUDVisible: false,
                isPDFInkMode: false,
                isRegionExcerptMode: false,
                hasSelectedAnnotation: false,
                isSearchPresented: false,
                isHighlightsPresented: false,
                isOutlinePresented: false,
                isDictationPresented: true
            ),
            "Compact PDF action pill must stay mounted while the Dictate Summary sheet is presented"
        )
        XCTAssertEqual(IPadPDFDictationPresentationPolicy.presentationKind(isCompact: true), .sheet)
        XCTAssertEqual(IPadPDFDictationPresentationPolicy.presentationKind(isCompact: false), .popover)
    }

    func testActionPillFollowsCompactHUDVisibilityWhenNoModalOrModeIsActive() {
        XCTAssertFalse(
            IPadPDFActionPillVisibilityPolicy.shouldShow(
                isCompact: true,
                isCompactHUDVisible: false,
                isPDFInkMode: false,
                isRegionExcerptMode: false,
                hasSelectedAnnotation: false,
                isSearchPresented: false,
                isHighlightsPresented: false,
                isOutlinePresented: false,
                isDictationPresented: false
            )
        )
        XCTAssertTrue(
            IPadPDFActionPillVisibilityPolicy.shouldShow(
                isCompact: true,
                isCompactHUDVisible: true,
                isPDFInkMode: false,
                isRegionExcerptMode: false,
                hasSelectedAnnotation: false,
                isSearchPresented: false,
                isHighlightsPresented: false,
                isOutlinePresented: false
            )
        )
        XCTAssertTrue(
            IPadPDFActionPillVisibilityPolicy.shouldShow(
                isCompact: false,
                isCompactHUDVisible: false,
                isPDFInkMode: false,
                isRegionExcerptMode: false,
                hasSelectedAnnotation: false,
                isSearchPresented: false,
                isHighlightsPresented: false,
                isOutlinePresented: false
            )
        )
    }

    func testPDFModalCoordinationClearsCompetingModalsAndResetsOnSwitch() {
        var isOutlinePresented = false
        var showsHighlights = true
        var showsSearch = true
        var showsDictation = true

        IPadPDFModalCoordinationPolicy.clearCompetingModals(
            for: .outline,
            isOutlinePresented: &isOutlinePresented,
            showsHighlights: &showsHighlights,
            showsSearch: &showsSearch,
            showsDictation: &showsDictation
        )
        XCTAssertFalse(showsHighlights)
        XCTAssertFalse(showsSearch)
        XCTAssertFalse(showsDictation)

        isOutlinePresented = true
        showsSearch = true
        IPadPDFModalCoordinationPolicy.clearCompetingModals(
            for: .highlights,
            isOutlinePresented: &isOutlinePresented,
            showsHighlights: &showsHighlights,
            showsSearch: &showsSearch,
            showsDictation: &showsDictation
        )
        XCTAssertFalse(isOutlinePresented)
        XCTAssertFalse(showsSearch)
        XCTAssertFalse(showsDictation)

        showsHighlights = true
        showsSearch = true
        showsDictation = true
        IPadPDFModalCoordinationPolicy.resetAll(
            showsHighlights: &showsHighlights,
            showsSearch: &showsSearch,
            showsDictation: &showsDictation
        )
        XCTAssertFalse(showsHighlights)
        XCTAssertFalse(showsSearch)
        XCTAssertFalse(showsDictation)
    }

    func testPDFSearchPresentationPolicyUsesSheetOnCompactAndPopoverOnRegular() {
        XCTAssertEqual(IPadPDFSearchPresentationPolicy.presentationKind(isCompact: true), .sheet)
        XCTAssertEqual(IPadPDFSearchPresentationPolicy.presentationKind(isCompact: false), .popover)
    }

    func testCompactHighlightsDeferredActionWaitsForDismissalAndSupportsCancel() {
        let controller = IPadPDFHighlightsFollowUpController()
        var dismissed = 0
        var executed = 0

        controller.requestDeferredAction(
            isCompact: true,
            dismissHighlights: { dismissed += 1 },
            perform: { executed += 1 }
        )
        XCTAssertEqual(dismissed, 1)
        XCTAssertEqual(executed, 0)
        XCTAssertTrue(controller.hasPendingAction)

        controller.handleHighlightsDismissed()
        XCTAssertEqual(executed, 1)
        XCTAssertFalse(controller.hasPendingAction)

        controller.handleHighlightsDismissed()
        XCTAssertEqual(executed, 1)

        // Cancelling before dismissal prevents stale Study Note drawer transitions.
        controller.requestDeferredAction(
            isCompact: true,
            dismissHighlights: { dismissed += 1 },
            perform: { executed += 1 }
        )
        XCTAssertTrue(controller.hasPendingAction)
        controller.cancelPending()
        XCTAssertFalse(controller.hasPendingAction)
        controller.handleHighlightsDismissed()
        XCTAssertEqual(executed, 1)

        // Regular popover executes immediately without waiting for sheet onDismiss.
        controller.requestDeferredAction(
            isCompact: false,
            dismissHighlights: { dismissed += 1 },
            perform: { executed += 1 }
        )
        XCTAssertEqual(dismissed, 3)
        XCTAssertEqual(executed, 2)
        XCTAssertFalse(controller.hasPendingAction)
    }

    func testDeferredSheetActionControllerCoordinatesDictationAndStudyNotePicker() {
        let controller = IPadPDFDeferredSheetActionController()
        var dismissed = 0
        var executed: [String] = []

        controller.request(
            deferUntilDismiss: true,
            dismiss: { dismissed += 1 },
            perform: { executed.append("dictate") }
        )
        XCTAssertEqual(dismissed, 1)
        XCTAssertTrue(executed.isEmpty)
        XCTAssertTrue(controller.hasPendingAction)

        controller.handleDismissed()
        XCTAssertEqual(executed, ["dictate"])
        XCTAssertFalse(controller.hasPendingAction)

        controller.request(
            deferUntilDismiss: true,
            dismiss: { dismissed += 1 },
            perform: { executed.append("stale") }
        )
        controller.cancelPending()
        controller.handleDismissed()
        XCTAssertEqual(executed, ["dictate"])

        controller.request(
            deferUntilDismiss: false,
            dismiss: { dismissed += 1 },
            perform: { executed.append("regular") }
        )
        XCTAssertEqual(dismissed, 3)
        XCTAssertEqual(executed, ["dictate", "regular"])
        XCTAssertFalse(controller.hasPendingAction)
    }

    func testAppendingBlockWithRangeComputesExactUTF16InsertedSpanAcrossSeparators() {
        let block = "摘要：核心结论 🚀\n[Paper.pdf · p. 2](/Paper.pdf#page=2)"
        let blockLen = (block as NSString).length

        let emptyResult = IPadMarkdownSnippetHelper.appendingBlockWithRange(block, to: "")
        XCTAssertEqual(emptyResult.updated, block + "\n")
        XCTAssertEqual(emptyResult.insertedRange, NSRange(location: 0, length: blockLen))

        let noTrailingNewline = "# Study Note\nExisting line"
        let noNLResult = IPadMarkdownSnippetHelper.appendingBlockWithRange(block, to: noTrailingNewline)
        XCTAssertEqual(noNLResult.updated, noTrailingNewline + "\n\n" + block + "\n")
        XCTAssertEqual(
            noNLResult.insertedRange,
            NSRange(location: ((noTrailingNewline + "\n\n") as NSString).length, length: blockLen)
        )
        XCTAssertEqual(
            (noNLResult.updated as NSString).substring(with: noNLResult.insertedRange),
            block
        )

        let oneNewline = "# Study Note\n"
        let oneNLResult = IPadMarkdownSnippetHelper.appendingBlockWithRange(block, to: oneNewline)
        XCTAssertEqual(oneNLResult.updated, oneNewline + "\n" + block + "\n")
        XCTAssertEqual(
            (oneNLResult.updated as NSString).substring(with: oneNLResult.insertedRange),
            block
        )

        let twoNewlines = "# Study Note\n\n"
        let twoNLResult = IPadMarkdownSnippetHelper.appendingBlockWithRange(block, to: twoNewlines)
        XCTAssertEqual(twoNLResult.updated, twoNewlines + block + "\n")
        XCTAssertEqual(
            (twoNLResult.updated as NSString).substring(with: twoNLResult.insertedRange),
            block
        )

        let noteA = URL(fileURLWithPath: "/tmp/StudyA.md")
        let noteB = URL(fileURLWithPath: "/tmp/StudyB.md")
        let resolved = IPadLiveMarkdownEditor.resolvedDeferredFocusRange(
            requestedFocus: noNLResult.insertedRange,
            currentRequestedFocus: noNLResult.insertedRange,
            scheduledNoteURL: noteA,
            currentNoteURL: noteA,
            textUTF16Length: (noNLResult.updated as NSString).length,
            segmentOffset: 0,
            isScrollEnabled: true
        )
        XCTAssertEqual(resolved?.local, noNLResult.insertedRange)
        XCTAssertNil(
            IPadLiveMarkdownEditor.resolvedDeferredFocusRange(
                requestedFocus: noNLResult.insertedRange,
                currentRequestedFocus: noNLResult.insertedRange,
                scheduledNoteURL: noteA,
                currentNoteURL: noteB,
                textUTF16Length: (noNLResult.updated as NSString).length,
                segmentOffset: 0,
                isScrollEnabled: true
            )
        )
    }

    func testCreateHandwrittenStudyNoteSeedsLayerIntegrityAndRejectsSymlink() async throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("Lecture.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let createdURL = try await IPadPDFDocumentHelpers.createHandwrittenStudyNote(for: pdfURL)
        XCTAssertEqual(createdURL.lastPathComponent, "Lecture - Notes.leafnote")

        let store = LeafspanInkPackageStore(rootURL: createdURL)
        let loaded = try await store.loadDocument()
        XCTAssertNotNil(loaded)
        let report = try await store.verifyPackageIntegrity()
        XCTAssertTrue(report.isComplete)
        XCTAssertTrue(report.missingLayerIDs.isEmpty)

        // Symlinked target (including dangling) must be rejected without touching target.
        let symlinkDir = try makeTempDir()
        let symlinkPDF = symlinkDir.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: symlinkPDF)
        let outsideTarget = symlinkDir.appendingPathComponent("Outside.leafnote", isDirectory: true)
        let symlinkNote = symlinkDir.appendingPathComponent("Paper - Notes.leafnote")
        try FileManager.default.createSymbolicLink(at: symlinkNote, withDestinationURL: outsideTarget)

        do {
            _ = try await IPadPDFDocumentHelpers.createHandwrittenStudyNote(for: symlinkPDF)
            XCTFail("Expected createHandwrittenStudyNote to reject symlinked package target")
        } catch is LeafspanPathSecurityError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: outsideTarget.path))
    }

    func testPDFFormatQuoteCitationAndHighlightsNormalizeMultilineCRLFAndEmptyExcerpts() throws {
        let root = try makeTempDir()
        let outside = try makeTempDir()
        let pdfURL = root.appendingPathComponent("Lecture Notes.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        let outsidePDF = outside.appendingPathComponent("External.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: outsidePDF)

        // 1. Nil or whitespace-only excerpt produces only the page reference (no empty `> `).
        XCTAssertEqual(
            IPadPDFDocumentHelpers.formattedCitation(url: pdfURL, workspaceRoot: root, excerpt: nil, pageNumber: 3),
            "[Lecture Notes.pdf · p. 3](/Lecture%20Notes.pdf#page=3)"
        )
        XCTAssertEqual(
            IPadPDFDocumentHelpers.formatQuoteBlock(excerpt: "  \r\n\t ", pdfURL: pdfURL, pageNumber: 3, workspaceRoot: root),
            "[Lecture Notes.pdf · p. 3](/Lecture%20Notes.pdf#page=3)"
        )

        // 2. Multiline CRLF/CR quotes prefix every line with `> ` and leak no `\r`.
        let multiline = "  First line\r\nSecond line\r\rThird line  "
        let expectedMultiline = "> First line\n> Second line\n> \n> Third line\n[Lecture Notes.pdf · p. 4](/Lecture%20Notes.pdf#page=4)"
        XCTAssertEqual(
            IPadPDFDocumentHelpers.formattedCitation(url: pdfURL, workspaceRoot: root, excerpt: multiline, pageNumber: 4),
            expectedMultiline
        )
        XCTAssertEqual(
            IPadPDFDocumentHelpers.formatQuoteBlock(excerpt: multiline, pdfURL: pdfURL, pageNumber: 4, workspaceRoot: root),
            expectedMultiline
        )

        // 3. Outside-workspace or nil-root falls back safely to `p.N` while preserving multiline blockquotes.
        XCTAssertEqual(
            IPadPDFDocumentHelpers.formattedCitation(url: outsidePDF, workspaceRoot: root, excerpt: "Line A\r\nLine B", pageNumber: 2),
            "> Line A\n> Line B\np.2"
        )
        XCTAssertEqual(
            IPadPDFDocumentHelpers.formatQuoteBlock(excerpt: "Line A\nLine B", pdfURL: pdfURL, pageNumber: 2, workspaceRoot: nil),
            "> Line A\n> Line B\np.2"
        )

        // 4. highlightsMarkdown handles multiline excerpts and empty excerpts consistently.
        let page = PDFPage()
        let ann1 = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 40, height: 12), forType: .highlight, withProperties: nil)
        let ann2 = PDFAnnotation(bounds: CGRect(x: 10, y: 30, width: 40, height: 12), forType: .text, withProperties: nil)
        let items = [
            IPadPDFHighlightItem(
                id: "h1",
                pageNumber: 1,
                excerpt: "Alpha\r\nBeta",
                noteContents: nil,
                typeSymbolName: "highlighter",
                color: .yellow,
                page: page,
                annotation: ann1
            ),
            IPadPDFHighlightItem(
                id: "h2",
                pageNumber: 5,
                excerpt: "   \n ",
                noteContents: nil,
                typeSymbolName: "note.text",
                color: .yellow,
                page: page,
                annotation: ann2
            )
        ]
        let combined = IPadPDFDocumentHelpers.highlightsMarkdown(highlights: items, url: pdfURL, workspaceRoot: root)
        XCTAssertEqual(
            combined,
            "> Alpha\n> Beta\n[Lecture Notes.pdf · p. 1](/Lecture%20Notes.pdf#page=1)\n\n[Lecture Notes.pdf · p. 5](/Lecture%20Notes.pdf#page=5)"
        )
        XCTAssertFalse(combined.contains("\r"))

        // 5. normalizedSingleLineExcerpt collapses CRLF/CR/LF to single spaces cleanly.
        XCTAssertEqual(
            IPadPDFDocumentHelpers.normalizedSingleLineExcerpt("  Line 1\r\nLine 2\rLine 3\nLine 4  "),
            "Line 1 Line 2 Line 3 Line 4"
        )
    }

    func testQuickOpenTypeFilterClassifiesNotesPDFsAndMindMaps() {
        let noteHit = LeafspanSearchHit(
            documentId: "n1", chunkId: nil, title: "Notes",
            uri: "file:///tmp/Notes.md", sourceType: "local", snippet: nil, score: 1, headingPath: nil
        )
        let inkHit = LeafspanSearchHit(
            documentId: "n2", chunkId: nil, title: "Sketch",
            uri: "file:///tmp/Sketch.leafnote", sourceType: "local", snippet: nil, score: 1, headingPath: nil
        )
        let pdfHit = LeafspanSearchHit(
            documentId: "p1", chunkId: nil, title: "Paper",
            uri: "file:///tmp/Paper.pdf", sourceType: "local", snippet: nil, score: 1, headingPath: nil
        )
        let mindMapHit = LeafspanSearchHit(
            documentId: "m1", chunkId: nil, title: "Outline",
            uri: "file:///tmp/Outline.mindnode", sourceType: "local", snippet: nil, score: 1, headingPath: nil
        )
        let all = [noteHit, inkHit, pdfHit, mindMapHit]
        let resolveKind: (LeafspanSearchHit) -> LeafspanDocumentKind? = { hit in
            switch hit.documentId {
            case "n1": return .markdown
            case "n2": return .handwritten
            case "p1": return .pdf
            case "m1": return .mindMap
            default: return nil
            }
        }

        XCTAssertEqual(IPadQuickOpenSearchPolicy.filterHits(all, by: .all, resolveKind: resolveKind).map(\.documentId), ["n1", "n2", "p1", "m1"])
        XCTAssertEqual(IPadQuickOpenSearchPolicy.filterHits(all, by: .notes, resolveKind: resolveKind).map(\.documentId), ["n1", "n2"])
        XCTAssertEqual(IPadQuickOpenSearchPolicy.filterHits(all, by: .pdfs, resolveKind: resolveKind).map(\.documentId), ["p1"])
        XCTAssertEqual(IPadQuickOpenSearchPolicy.filterHits(all, by: .mindMaps, resolveKind: resolveKind).map(\.documentId), ["m1"])

        // Fallback extension classification when document kind is unresolved.
        XCTAssertEqual(IPadQuickOpenSearchPolicy.filterHits(all, by: .pdfs, resolveKind: { _ in nil }).map(\.documentId), ["p1"])
        XCTAssertEqual(IPadQuickOpenSearchPolicy.filterHits(all, by: .mindMaps, resolveKind: { _ in nil }).map(\.documentId), ["m1"])
    }

    func testPDFActionPillLayoutPolicyEnforces44ptTargetAndCompactBudget() {
        XCTAssertGreaterThanOrEqual(IPadPDFActionPillLayoutPolicy.minimumInteractiveTarget, 44)
        XCTAssertEqual(IPadPDFActionPillLayoutPolicy.spacing(isCompact: true), 0)
        XCTAssertEqual(IPadPDFActionPillLayoutPolicy.spacing(isCompact: false), 2)
        XCTAssertEqual(IPadPDFActionPillLayoutPolicy.horizontalPadding(isCompact: true), 6)
        XCTAssertEqual(IPadPDFActionPillLayoutPolicy.horizontalPadding(isCompact: false), 8)
    }

    func testPDFSelectedAnnotationStylePolicyMatchesInkAndHighlightSwatches() {
        XCTAssertGreaterThanOrEqual(IPadPDFSelectedAnnotationStylePolicy.minimumInteractiveTarget, 44)

        let inkSwatches: [(id: String, uiColor: UIColor)] = [
            ("ink", UIColor(red: 0.12, green: 0.15, blue: 0.20, alpha: 1.0)),
            ("blue", .systemBlue),
            ("red", .systemRed),
            ("orange", .systemOrange),
        ]
        XCTAssertEqual(
            IPadPDFSelectedAnnotationStylePolicy.matchingSwatchID(
                for: UIColor(red: 0.12, green: 0.15, blue: 0.20, alpha: 1.0),
                swatches: inkSwatches
            ),
            "ink"
        )
        XCTAssertEqual(
            IPadPDFSelectedAnnotationStylePolicy.matchingSwatchID(for: .systemRed, swatches: inkSwatches),
            "red"
        )
        XCTAssertEqual(
            IPadPDFSelectedAnnotationStylePolicy.matchingSwatchID(
                for: UIColor.systemBlue.withAlphaComponent(0.35),
                swatches: inkSwatches
            ),
            "blue"
        )

        let highlightSwatches: [(id: String, uiColor: UIColor)] = [
            ("yellow", UIColor.systemYellow.withAlphaComponent(0.45)),
            ("green", UIColor.systemGreen.withAlphaComponent(0.38)),
            ("blue", UIColor.systemBlue.withAlphaComponent(0.32)),
            ("pink", UIColor.systemPink.withAlphaComponent(0.36)),
        ]
        XCTAssertEqual(
            IPadPDFSelectedAnnotationStylePolicy.matchingSwatchID(
                for: UIColor.systemYellow.withAlphaComponent(0.45),
                swatches: highlightSwatches
            ),
            "yellow"
        )
        XCTAssertEqual(
            IPadPDFSelectedAnnotationStylePolicy.matchingSwatchID(
                for: UIColor.systemPink.withAlphaComponent(0.36),
                swatches: highlightSwatches
            ),
            "pink"
        )
        XCTAssertNil(
            IPadPDFSelectedAnnotationStylePolicy.matchingSwatchID(for: .systemPurple, swatches: highlightSwatches),
            "Unrelated colors must not falsely match a preset swatch"
        )
        XCTAssertNil(IPadPDFSelectedAnnotationStylePolicy.matchingSwatchID(for: nil, swatches: highlightSwatches))
    }

    func testPDFAnnotationSessionAdvancesSelectionRevisionOnColorWidthAndUndo() {
        let doc = PDFDocument()
        let page = PDFPage()
        doc.insert(page, at: 0)

        let border = PDFBorder()
        border.lineWidth = 2.0
        let annotation = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 120, height: 40), forType: .ink, withProperties: nil)
        annotation.color = .systemBlue
        annotation.border = border
        page.addAnnotation(annotation)

        let session = IPadPDFAnnotationSession()
        let active = IPadSelectedPDFAnnotation(page: page, annotation: annotation, excerpt: "")
        session.selectedAnnotation = active
        let initialRevision = session.selectionRevision

        session.changeColor(for: active, to: .systemRed, in: doc) { _ in }
        XCTAssertGreaterThan(session.selectionRevision, initialRevision)
        let afterColorRevision = session.selectionRevision

        session.changeWidth(for: active, to: 9.0, in: doc) { _ in }
        XCTAssertGreaterThan(session.selectionRevision, afterColorRevision)
        XCTAssertEqual(annotation.border?.lineWidth ?? 0, 9.0, accuracy: 0.01)
        let afterWidthRevision = session.selectionRevision

        session.undo(in: doc) { _ in }
        XCTAssertGreaterThan(session.selectionRevision, afterWidthRevision)
        XCTAssertEqual(annotation.border?.lineWidth ?? 0, 2.0, accuracy: 0.01)
    }

    func testPDFHighlightReviewCardContentAvoidsContradictoryNotePrompts() {
        let excerptAndNote = LeafspanPDFHighlightDigestEntry(
            id: "card-both",
            pageNumber: 3,
            excerpt: "Attention is all you need.",
            note: "Self-attention replaces recurrence."
        )
        let bothContent = IPadPDFHighlightReviewCardContent(entry: excerptAndNote)
        XCTAssertTrue(bothContent.canRevealNote)
        XCTAssertFalse(bothContent.isNoteOnly)
        XCTAssertEqual(bothContent.primaryText, "Attention is all you need.")
        XCTAssertEqual(bothContent.revealedNoteText, "Self-attention replaces recurrence.")

        let excerptOnly = LeafspanPDFHighlightDigestEntry(
            id: "card-excerpt",
            pageNumber: 5,
            excerpt: "Layer normalization stabilizes training.",
            note: "   "
        )
        let excerptContent = IPadPDFHighlightReviewCardContent(entry: excerptOnly)
        XCTAssertFalse(excerptContent.canRevealNote)
        XCTAssertFalse(excerptContent.isNoteOnly)
        XCTAssertEqual(excerptContent.primaryText, "Layer normalization stabilizes training.")
        XCTAssertNil(excerptContent.revealedNoteText)

        let noteOnly = LeafspanPDFHighlightDigestEntry(
            id: "card-note",
            pageNumber: 8,
            excerpt: "  ",
            note: "Ask instructor about Theorem 4."
        )
        let noteContent = IPadPDFHighlightReviewCardContent(entry: noteOnly)
        XCTAssertFalse(noteContent.canRevealNote)
        XCTAssertTrue(noteContent.isNoteOnly)
        XCTAssertEqual(noteContent.primaryText, "Ask instructor about Theorem 4.")
        XCTAssertNil(noteContent.revealedNoteText)
    }

    func testPDFActionPillModalBridgeClearsCompetingModalsAndPresetsMatchDefaults() {
        var outline = true
        var highlights = false
        var search = true
        var dictation = true

        IPadPDFActionPillModalBridge.preparePresentation(
            for: .highlights,
            isOutlinePresented: Binding(get: { outline }, set: { outline = $0 }),
            showsHighlights: Binding(get: { highlights }, set: { highlights = $0 }),
            showsSearch: Binding(get: { search }, set: { search = $0 }),
            showsDictation: Binding(get: { dictation }, set: { dictation = $0 })
        )
        XCTAssertFalse(outline)
        XCTAssertFalse(search)
        XCTAssertFalse(dictation)
        XCTAssertFalse(highlights)

        highlights = true
        IPadPDFActionPillModalBridge.preparePresentation(
            for: .search,
            isOutlinePresented: Binding(get: { outline }, set: { outline = $0 }),
            showsHighlights: Binding(get: { highlights }, set: { highlights = $0 }),
            showsSearch: Binding(get: { search }, set: { search = $0 }),
            showsDictation: Binding(get: { dictation }, set: { dictation = $0 })
        )
        XCTAssertFalse(highlights)

        let presets = IPadPDFHighlightPreset.defaults
        XCTAssertEqual(presets.map(\.key), ["yellow", "green", "blue", "pink"])
        XCTAssertTrue(presets.allSatisfy { !$0.title.isEmpty })
    }

    func testPDFHighlightDigestEntriesPreserveKindsNotesAndWorkspaceCitations() throws {
        let root = try makeTempDir()
        let pdfURL = root.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let page = PDFPage()
        let highlight = PDFAnnotation(bounds: CGRect(x: 20, y: 100, width: 120, height: 14), forType: .highlight, withProperties: nil)
        let note = PDFAnnotation(bounds: CGRect(x: 20, y: 200, width: 28, height: 28), forType: .text, withProperties: nil)
        let items = [
            IPadPDFHighlightItem(
                id: "h-1",
                pageNumber: 2,
                excerpt: "Entropy increases",
                noteContents: "Check section 3",
                typeSymbolName: "highlighter",
                color: .yellow,
                page: page,
                annotation: highlight
            ),
            IPadPDFHighlightItem(
                id: "n-1",
                pageNumber: 4,
                excerpt: "Sticky reminder",
                noteContents: nil,
                typeSymbolName: "note.text",
                color: .yellow,
                page: page,
                annotation: note
            )
        ]

        let entries = IPadPDFDocumentHelpers.highlightDigestEntries(
            highlights: items,
            url: pdfURL,
            workspaceRoot: root
        )
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].kind, .highlight)
        XCTAssertEqual(entries[0].pageNumber, 2)
        XCTAssertEqual(entries[0].excerpt, "Entropy increases")
        XCTAssertEqual(entries[0].note, "Check section 3")
        XCTAssertEqual(entries[0].citationLink, "[Paper.pdf · p. 2](/Paper.pdf#page=2)")
        XCTAssertEqual(entries[1].kind, .note)
        XCTAssertEqual(entries[1].pageNumber, 4)
        XCTAssertEqual(entries[1].citationLink, "[Paper.pdf · p. 4](/Paper.pdf#page=4)")
    }

    func testPDFTransientUIResetPolicyClearsAllModalsOverlaysAndDraftState() {
        let page = PDFPage()
        var showsHighlights = true
        var showsSearch = true
        var showsDictation = true
        var showsPageManager = true
        var showsExportSheet = true
        var showsHighlightReview = true
        var isChoosingStudyNote = true
        var isPDFInkMode = true
        var isRegionExcerptMode = true
        var editingPDFNoteTarget: IPadPDFNoteDraft? = IPadPDFNoteDraft(page: page, existingAnnotation: nil, excerpt: "Quote")
        var editingPDFNoteText = "Draft note"
        var studyNoteError: String? = "Previous error"
        var highlightRequest: IPadPDFHighlightRequest? = .removeInSelection

        IPadPDFTransientUIResetPolicy.resetAll(
            showsHighlights: &showsHighlights,
            showsSearch: &showsSearch,
            showsDictation: &showsDictation,
            showsPageManager: &showsPageManager,
            showsExportSheet: &showsExportSheet,
            showsHighlightReview: &showsHighlightReview,
            isChoosingStudyNote: &isChoosingStudyNote,
            isPDFInkMode: &isPDFInkMode,
            isRegionExcerptMode: &isRegionExcerptMode,
            editingPDFNoteTarget: &editingPDFNoteTarget,
            editingPDFNoteText: &editingPDFNoteText,
            studyNoteError: &studyNoteError,
            highlightRequest: &highlightRequest
        )

        XCTAssertFalse(showsHighlights)
        XCTAssertFalse(showsSearch)
        XCTAssertFalse(showsDictation)
        XCTAssertFalse(showsPageManager)
        XCTAssertFalse(showsExportSheet)
        XCTAssertFalse(showsHighlightReview)
        XCTAssertFalse(isChoosingStudyNote)
        XCTAssertFalse(isPDFInkMode)
        XCTAssertFalse(isRegionExcerptMode)
        XCTAssertNil(editingPDFNoteTarget)
        XCTAssertEqual(editingPDFNoteText, "")
        XCTAssertNil(studyNoteError)
        XCTAssertNil(highlightRequest)
    }

    func testResolvedDigestLanguageSupportsJapaneseAndChineseAndEnglish() {
        XCTAssertEqual(
            IPadPDFDocumentHelpers.resolvedDigestLanguage(
                bundleLocalizations: ["ja"],
                preferredLanguages: ["en-US"]
            ),
            .japanese
        )
        XCTAssertEqual(
            IPadPDFDocumentHelpers.resolvedDigestLanguage(
                bundleLocalizations: ["zh-Hans"],
                preferredLanguages: ["en-US"]
            ),
            .simplifiedChinese
        )
        XCTAssertEqual(
            IPadPDFDocumentHelpers.resolvedDigestLanguage(
                bundleLocalizations: ["en"],
                preferredLanguages: ["en-US"]
            ),
            .english
        )
    }

    func testPrepareDigestExportResolvesJapaneseOutputConflictsAndCloudGuard() throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("Quantum.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let entries = [
            LeafspanPDFHighlightDigestEntry(
                id: "1",
                pageNumber: 2,
                kind: .note,
                excerpt: "Wave function collapse",
                note: "Review Copenhagen"
            )
        ]

        let first = IPadPDFDocumentHelpers.prepareDigestExport(
            pdfURL: pdfURL,
            entries: entries,
            bundleLocalizations: ["ja"],
            preferredLanguages: ["ja-JP"]
        )
        guard case .write(let destURL, let markdown) = first else {
            return XCTFail("Expected direct write preparation")
        }
        XCTAssertEqual(destURL.lastPathComponent, "Quantum - Digest.md")
        XCTAssertTrue(markdown.contains("# Quantum — 学習ダイジェスト"))
        XCTAssertTrue(markdown.contains("## 2 ページ"))
        XCTAssertTrue(markdown.contains("> **[メモ]** Wave function collapse"))
        XCTAssertTrue(markdown.contains("メモ：Review Copenhagen"))

        try Data(markdown.utf8).write(to: destURL)
        let second = IPadPDFDocumentHelpers.prepareDigestExport(
            pdfURL: pdfURL,
            entries: entries,
            bundleLocalizations: ["en"],
            preferredLanguages: ["en-US"]
        )
        guard case .needsResolution(let existingURL, let newCopyURL, let isCloudPlaceholder, _) = second else {
            return XCTFail("Expected conflict resolution when Digest.md already exists")
        }
        XCTAssertEqual(existingURL, destURL)
        XCTAssertEqual(newCopyURL.lastPathComponent, "Quantum - Digest 2.md")
        XCTAssertFalse(isCloudPlaceholder)
    }

    func testReconciledReviewSessionPreservesProgressAcrossJumpAndEdits() {
        let e1 = LeafspanPDFHighlightDigestEntry(id: "a", pageNumber: 1, excerpt: "Alpha")
        let e2 = LeafspanPDFHighlightDigestEntry(id: "b", pageNumber: 3, excerpt: "Beta", note: "Remember")
        var session = IPadPDFDocumentHelpers.reconciledReviewSession(nil, entries: [e1, e2])
        session.markAgain()
        XCTAssertEqual(session.requeuedCount, 1)
        XCTAssertEqual(session.currentCard?.id, "b")

        let e3 = LeafspanPDFHighlightDigestEntry(id: "c", pageNumber: 4, excerpt: "Gamma")
        let resumed = IPadPDFDocumentHelpers.reconciledReviewSession(session, entries: [e1, e2, e3])
        XCTAssertEqual(resumed.requeuedCount, 1)
        XCTAssertEqual(resumed.currentCard?.id, "b")
        XCTAssertEqual(resumed.queue.map { resumed.cards[$0].id }, ["b", "a", "c"])
    }

    func testCreateMindMapFromPDFRejectsEvictedLockedAndEmptyPDFsWithoutWriting() throws {
        let dir = try makeTempDir()
        let validDoc = PDFDocument()
        validDoc.insert(PDFPage(), at: 0)

        let evictedPDF = dir.appendingPathComponent("CloudPaper.pdf")
        let evictedStub = dir.appendingPathComponent(".CloudPaper.pdf.icloud")
        try Data("stub".utf8).write(to: evictedStub)

        XCTAssertThrowsError(
            try IPadPDFDocumentHelpers.createMindMapFromPDF(
                document: nil,
                pdfURL: evictedPDF,
                workspaceRoot: dir
            )
        ) { error in
            XCTAssertEqual(error as? IPadPDFMindMapCreationError, .cloudUnavailable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("CloudPaper - Mind Map.md").path))

        let lockedPDF = dir.appendingPathComponent("SecretPaper.pdf")
        guard let lockedData = validDoc.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: "owner",
            PDFDocumentWriteOption.userPasswordOption: "user"
        ]) else {
            return XCTFail("Expected encrypted PDF data")
        }
        try lockedData.write(to: lockedPDF)
        guard let lockedDoc = PDFDocument(url: lockedPDF) else {
            return XCTFail("Expected locked PDFDocument handle")
        }
        XCTAssertTrue(lockedDoc.isLocked)

        XCTAssertThrowsError(
            try IPadPDFDocumentHelpers.createMindMapFromPDF(
                document: lockedDoc,
                pdfURL: lockedPDF,
                workspaceRoot: dir
            )
        ) { error in
            XCTAssertEqual(error as? IPadPDFMindMapCreationError, .passwordProtected)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("SecretPaper - Mind Map.md").path))

        let emptyPDF = dir.appendingPathComponent("EmptyPaper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: emptyPDF)
        XCTAssertThrowsError(
            try IPadPDFDocumentHelpers.createMindMapFromPDF(
                document: PDFDocument(),
                pdfURL: emptyPDF,
                workspaceRoot: dir
            )
        ) { error in
            XCTAssertEqual(error as? IPadPDFMindMapCreationError, .unreadable)
        }
        XCTAssertThrowsError(
            try IPadPDFDocumentHelpers.createMindMapFromPDF(
                document: nil,
                pdfURL: emptyPDF,
                workspaceRoot: dir
            )
        ) { error in
            XCTAssertEqual(error as? IPadPDFMindMapCreationError, .unreadable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("EmptyPaper - Mind Map.md").path))
    }

    func testCreateMindMapFromPDFWritesUniqueCopyAndSkipsSymlinkCollision() throws {
        let dir = try makeTempDir()
        let doc = PDFDocument()
        doc.insert(PDFPage(), at: 0)
        let pdfURL = dir.appendingPathComponent("Research.pdf")
        guard let pdfData = doc.dataRepresentation() else {
            return XCTFail("Expected PDF data")
        }
        try pdfData.write(to: pdfURL)

        let sentinel = dir.appendingPathComponent("do-not-overwrite.md")
        try "KEEP".write(to: sentinel, atomically: true, encoding: .utf8)
        let symlinkCollision = dir.appendingPathComponent("Research - Mind Map.md")
        try FileManager.default.createSymbolicLink(at: symlinkCollision, withDestinationURL: sentinel)

        let created = try IPadPDFDocumentHelpers.createMindMapFromPDF(
            document: doc,
            pdfURL: pdfURL,
            workspaceRoot: dir
        )
        XCTAssertEqual(created.lastPathComponent, "Research - Mind Map 2.md")
        XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "KEEP")
        let markdown = try String(contentsOf: created, encoding: .utf8)
        XCTAssertTrue(markdown.contains("# Research"))
        XCTAssertTrue(markdown.contains("Research.pdf#page=1"))
    }

    @MainActor
    func testCreateMindMapFromPDFAsyncSupportsJapaneseAndSidecarAnnotations() async throws {
        let dir = try makeTempDir()
        let doc = PDFDocument()
        doc.insert(PDFPage(), at: 0)
        let pdfURL = dir.appendingPathComponent("Quantum.pdf")
        guard let pdfData = doc.dataRepresentation() else {
            return XCTFail("Expected PDF data")
        }
        try pdfData.write(to: pdfURL)

        let sidecar = [
            LeafspanPDFStudyRecord(
                pdfKey: "Quantum.pdf",
                page: 1,
                quote: "Bell inequality",
                note: "Important theorem"
            )
        ]
        let created = try await IPadPDFDocumentHelpers.createMindMapFromPDFAsync(
            document: doc,
            pdfURL: pdfURL,
            workspaceRoot: dir,
            sidecarRecords: sidecar,
            language: .japanese
        )
        XCTAssertEqual(created.lastPathComponent, "Quantum マインドマップ.md")
        let markdown = try String(contentsOf: created, encoding: .utf8)
        XCTAssertTrue(markdown.contains("- [1 ページ](Quantum.pdf#page=1)"))
        XCTAssertTrue(markdown.contains("Bell inequality"))
        XCTAssertTrue(markdown.contains("Important theorem"))
    }

    @MainActor
    func testPDFAnnotationFlushCoordinatorWaitsForPendingFlushBeforeManualSnapshot() async throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("Annotated.pdf").standardizedFileURL
        let initialDoc = PDFDocument()
        initialDoc.insert(PDFPage(), at: 0)
        guard let initialData = initialDoc.dataRepresentation() else {
            return XCTFail("Expected initial PDF data")
        }
        try initialData.write(to: pdfURL)

        let editedDoc = try XCTUnwrap(PDFDocument(url: pdfURL))
        let page = try XCTUnwrap(editedDoc.page(at: 0))
        let highlight = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 120, height: 18), forType: .highlight, withProperties: nil)
        highlight.contents = "Flushed note"
        page.addAnnotation(highlight)

        let session = IPadPDFAnnotationSession()
        session.scheduleSave(editedDoc, to: pdfURL, debounceMilliseconds: 5000) { _, _ in
            XCTFail("Debounced save should be cancelled by immediate flush")
            return false
        }
        XCTAssertTrue(session.hasPendingSave)

        let flushObserver = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentFlushPendingEdits,
            object: nil,
            queue: .main
        ) { notification in
            guard let target = notification.object as? URL,
                  target.standardizedFileURL.path == pdfURL.path else {
                return
            }
            session.flushPendingSave(editedDoc, to: pdfURL)
        }
        defer { NotificationCenter.default.removeObserver(flushObserver) }

        let pdfDocumentItem = LeafspanDocument(url: pdfURL, kind: .pdf)
        let entry = try await IPadWorkspaceSaveLifecycle.performManualVersionSnapshot(
            for: pdfDocumentItem,
            workspaceRoot: dir
        )

        XCTAssertNotNil(entry)
        XCTAssertFalse(session.hasPendingSave)
        let reloaded = try XCTUnwrap(PDFDocument(url: pdfURL))
        let annotations = reloaded.page(at: 0)?.annotations ?? []
        XCTAssertTrue(annotations.contains { $0.contents == "Flushed note" })
    }

    func testSyncMindMapAnnotationsPreservesCustomOutlineAndDeduplicates() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipad-mm-sync-\(UUID().uuidString)", isDirectory: true)
        let pdfDir = root.appendingPathComponent("papers", isDirectory: true)
        let mapDir = root.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: pdfDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: mapDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = pdfDir.appendingPathComponent("Study.pdf")
        let mapURL = mapDir.appendingPathComponent("Study Mind Map.md")
        try "- My Custom Branch\n".write(to: mapURL, atomically: true, encoding: .utf8)

        let rec = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "papers/Study.pdf",
            page: 3,
            quote: "Key definition",
            note: "Review before exam",
            color: .yellow,
            createdAt: Date(timeIntervalSince1970: 1_798_538_400)
        )
        let firstSync = try IPadPDFDocumentHelpers.syncMindMapAnnotations(
            mindMapURL: mapURL,
            pdfURL: pdfURL,
            workspaceRoot: root,
            document: nil,
            sidecarRecords: [rec],
            language: .english
        )
        XCTAssertEqual(firstSync.addedCount, 1)
        let updated = try String(contentsOf: mapURL, encoding: .utf8)
        XCTAssertTrue(updated.contains("- My Custom Branch"))
        XCTAssertTrue(updated.contains("../papers/Study.pdf#page=3"))
        XCTAssertTrue(updated.contains("Review before exam"))

        let secondSync = try IPadPDFDocumentHelpers.syncMindMapAnnotations(
            mindMapURL: mapURL,
            pdfURL: pdfURL,
            workspaceRoot: root,
            document: nil,
            sidecarRecords: [rec],
            language: .english
        )
        XCTAssertEqual(secondSync.addedCount, 0)
    }

    @MainActor
    func testSyncMindMapEligibilityAndSafeFlushPreservesPendingEdits() async throws {
        XCTAssertNil(IPadPDFMindMapSyncCoordinator.eligibleMarkdownStudyNoteURL(from: URL(fileURLWithPath: "/tmp/Sketch.leafnote")))
        XCTAssertNil(IPadPDFMindMapSyncCoordinator.eligibleMarkdownStudyNoteURL(from: URL(fileURLWithPath: "/tmp/Doc.pdf")))
        XCTAssertNotNil(IPadPDFMindMapSyncCoordinator.eligibleMarkdownStudyNoteURL(from: URL(fileURLWithPath: "/tmp/Notes.md")))
        XCTAssertNotNil(IPadPDFMindMapSyncCoordinator.eligibleMarkdownStudyNoteURL(from: URL(fileURLWithPath: "/tmp/Notes.markdown")))

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ipad-mm-safe-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pdfURL = root.appendingPathComponent("Guide.pdf")
        let mapURL = root.appendingPathComponent("Guide Notes.md")
        try "- Initial Node\n".write(to: mapURL, atomically: true, encoding: .utf8)

        let observer = NotificationCenter.default.addObserver(
            forName: .leafspanDocumentFlushPendingEdits,
            object: nil,
            queue: .main
        ) { notification in
            guard let target = notification.object as? URL,
                  target.standardizedFileURL == mapURL.standardizedFileURL else { return }
            try? "- Initial Node\n- Unsaved Typed Branch\n".write(to: mapURL, atomically: true, encoding: .utf8)
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let rec = LeafspanPDFStudyRecord(
            id: UUID(),
            pdfKey: "Guide.pdf",
            page: 2,
            quote: "Synced quote",
            note: "",
            color: .yellow,
            createdAt: Date(timeIntervalSince1970: 1_798_538_400)
        )
        let result = try await IPadPDFMindMapSyncCoordinator.syncMindMapAnnotationsSafely(
            mindMapURL: mapURL,
            pdfURL: pdfURL,
            workspaceRoot: root,
            document: nil,
            sidecarRecords: [rec],
            language: .english
        )
        XCTAssertEqual(result.addedCount, 1)
        let disk = try String(contentsOf: mapURL, encoding: .utf8)
        XCTAssertTrue(disk.contains("- Unsaved Typed Branch"))
        XCTAssertTrue(disk.contains("Synced quote"))
        XCTAssertTrue(disk.contains("Guide.pdf#page=2"))
    }

    func testCreateStudyNoteAndHandwrittenNoteRejectEvictedCloudPlaceholders() async throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("CloudStudy.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let evictedMDStub = dir.appendingPathComponent(".CloudStudy - Notes.md.icloud")
        try Data("stub".utf8).write(to: evictedMDStub)
        XCTAssertThrowsError(try IPadPDFDocumentHelpers.createStudyNote(for: pdfURL)) { error in
            XCTAssertEqual(error as? IPadPDFStudyNoteCreationError, .cloudUnavailable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("CloudStudy - Notes.md").path))

        let evictedLeafnoteStub = dir.appendingPathComponent(".CloudStudy - Notes.leafnote.icloud")
        try Data("stub".utf8).write(to: evictedLeafnoteStub)
        do {
            _ = try await IPadPDFDocumentHelpers.createHandwrittenStudyNote(for: pdfURL)
            XCTFail("Expected createHandwrittenStudyNote to reject evicted iCloud placeholder")
        } catch let error as IPadPDFStudyNoteCreationError {
            XCTAssertEqual(error, .cloudUnavailable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("CloudStudy - Notes.leafnote").path))
    }

    func testPerformCreatedStudyNoteInsertionGatesLockedNoteAndWorkspaceSwitch() async throws {
        let dir = try makeTempDir()
        let lockedNote = dir.appendingPathComponent("Paper - Notes.md").standardizedFileURL
        try "# Paper\n".write(to: lockedNote, atomically: true, encoding: .utf8)

        let suiteName = "leafspan.tests.pdfstudy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let evaluator = StubStudyNoteLockEvaluator()
        let appLock = IPadAppLockController(defaults: defaults, evaluator: evaluator)
        let didLock = await appLock.setNoteLocked(true, for: lockedNote, title: "Paper - Notes")
        XCTAssertTrue(didLock)
        XCTAssertTrue(appLock.isNoteContentProtected(lockedNote))

        // 1. Denied biometric unlock must not insert into locked note, falling back to clipboard copy.
        evaluator.nextResult = .cancelled
        var insertedURLs: [URL] = []
        var fallbackCopyCount = 0
        let deniedExpectation = expectation(description: "denied fallback")
        IPadPDFStudyNoteActionSupport.performCreatedStudyNoteInsertion(
            appLock: appLock,
            isSameWorkspace: { true },
            ensureStudyNote: { lockedNote },
            onInsert: { insertedURLs.append($0) },
            onFallbackCopy: {
                fallbackCopyCount += 1
                deniedExpectation.fulfill()
            }
        )
        await fulfillment(of: [deniedExpectation], timeout: 2.0)
        XCTAssertTrue(insertedURLs.isEmpty)
        XCTAssertEqual(fallbackCopyCount, 1)

        // 2. Stale workspace switch after async ensureStudyNote must neither insert nor copy.
        var sameWorkspace = true
        let staleDone = expectation(description: "stale ensure complete")
        IPadPDFStudyNoteActionSupport.performCreatedStudyNoteInsertion(
            appLock: appLock,
            isSameWorkspace: { sameWorkspace },
            ensureStudyNote: {
                sameWorkspace = false
                defer { staleDone.fulfill() }
                return lockedNote
            },
            onInsert: { insertedURLs.append($0) },
            onFallbackCopy: { fallbackCopyCount += 1 }
        )
        await fulfillment(of: [staleDone], timeout: 2.0)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(insertedURLs.isEmpty)
        XCTAssertEqual(fallbackCopyCount, 1)

        // 3. Authenticated unlock proceeds to insert cleanly.
        evaluator.nextResult = .authenticated
        let allowExpectation = expectation(description: "allowed insert")
        IPadPDFStudyNoteActionSupport.performCreatedStudyNoteInsertion(
            appLock: appLock,
            isSameWorkspace: { true },
            ensureStudyNote: { lockedNote },
            onInsert: { url in
                insertedURLs.append(url)
                allowExpectation.fulfill()
            },
            onFallbackCopy: { fallbackCopyCount += 1 }
        )
        await fulfillment(of: [allowExpectation], timeout: 2.0)
        XCTAssertEqual(insertedURLs, [lockedNote])
        XCTAssertEqual(fallbackCopyCount, 1)
    }

    func testPerformRegionExcerptCaptureGatesDiscoveredLockedNoteAndWorkspaceSwitch() async throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("Lecture.pdf").standardizedFileURL
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        let lockedNote = dir.appendingPathComponent("Lecture - Notes.md").standardizedFileURL
        try "# Lecture\n".write(to: lockedNote, atomically: true, encoding: .utf8)

        let suiteName = "leafspan.tests.pdfexcerpt.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let evaluator = StubStudyNoteLockEvaluator()
        let appLock = IPadAppLockController(defaults: defaults, evaluator: evaluator)
        let didLock = await appLock.setNoteLocked(true, for: lockedNote, title: "Lecture - Notes")
        XCTAssertTrue(didLock)
        XCTAssertTrue(appLock.isNoteContentProtected(lockedNote))
        evaluator.nextResult = .cancelled
        let attachmentsDir = dir.appendingPathComponent("Attachments", isDirectory: true)

        var insertedCount = 0
        let ensureCalled = expectation(description: "ensure called")
        IPadPDFStudyNoteActionSupport.performRegionExcerptCapture(
            image: makeTestImage(),
            pageNumber: 1,
            pdfURL: pdfURL,
            workspaceRoot: dir,
            studyNoteURL: nil,
            appLock: appLock,
            isSameWorkspace: { true },
            ensureStudyNote: {
                ensureCalled.fulfill()
                return lockedNote
            },
            onInserted: { _, _ in insertedCount += 1 },
            onError: { XCTFail("Unexpected error: \($0)") }
        )
        await fulfillment(of: [ensureCalled], timeout: 2.0)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(insertedCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: attachmentsDir.path))
    }

    func testWriteDigestMarkdownSafelyRejectsSymlinkAndEvictedTargets() async throws {
        let dir = try makeTempDir()
        let target = dir.appendingPathComponent("Secret.md")
        try "KEEP".write(to: target, atomically: true, encoding: .utf8)
        let symlinkDigest = dir.appendingPathComponent("Paper - Digest.md")
        try FileManager.default.createSymbolicLink(at: symlinkDigest, withDestinationURL: target)

        let symlinkWritten = await IPadPDFStudyNoteActionSupport.writeDigestMarkdownSafely("# Digest\n", to: symlinkDigest)
        XCTAssertFalse(symlinkWritten)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "KEEP")

        let evictedDigest = dir.appendingPathComponent("Cloud - Digest.md")
        let evictedStub = dir.appendingPathComponent(".Cloud - Digest.md.icloud")
        try Data("stub".utf8).write(to: evictedStub)
        let evictedWritten = await IPadPDFStudyNoteActionSupport.writeDigestMarkdownSafely("# Digest\n", to: evictedDigest)
        XCTAssertFalse(evictedWritten)
        XCTAssertFalse(FileManager.default.fileExists(atPath: evictedDigest.path))
    }

    func testPerformCreateOrOpenStudyNoteInheritsAppLockPreservesExistingLockAndGuardsMidFlightLock() async throws {
        let dirA = try makeTempDir()
        let dirB = try makeTempDir()
        let pdfURL = dirA.appendingPathComponent("Confidential.pdf").standardizedFileURL
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let suiteName = "leafspan.tests.pdfstudy.applock.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let evaluator = StubStudyNoteLockEvaluator()
        let appLock = IPadAppLockController(defaults: defaults, evaluator: evaluator)
        let lockedPDF = await appLock.setNoteLocked(true, for: pdfURL, title: "Confidential")
        XCTAssertTrue(lockedPDF)

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(dirA)
        let foundation = IPadWorkspaceFoundationState()

        // Blocked when PDF is content-protected.
        let blocked = await IPadPDFStudyNoteActionSupport.performCreateOrOpenStudyNote(
            pdfURL: pdfURL,
            kind: .markdown,
            existingTargetURL: IPadPDFStudyNoteActionSupport.defaultMarkdownStudyNoteURL(for: pdfURL),
            workspace: workspace,
            foundation: foundation,
            appLock: appLock,
            onChooseStudyNote: { _ in XCTFail("Should not open study note while PDF is protected") },
            onError: { XCTFail("Unexpected error: \($0)") },
            create: {
                XCTFail("Should not create study note while PDF is protected")
                return pdfURL
            }
        )
        XCTAssertNil(blocked)

        // Unlocked-for-session PDF: newly created study note inherits AppLock.
        let unlockedPDF = await appLock.unlockNote(at: pdfURL, title: "Confidential")
        XCTAssertTrue(unlockedPDF)
        var chosenURLs: [URL] = []
        let createdMD = await IPadPDFStudyNoteActionSupport.performCreateOrOpenStudyNote(
            pdfURL: pdfURL,
            kind: .markdown,
            existingTargetURL: IPadPDFStudyNoteActionSupport.defaultMarkdownStudyNoteURL(for: pdfURL),
            workspace: workspace,
            foundation: foundation,
            appLock: appLock,
            onChooseStudyNote: { chosenURLs.append($0) },
            onError: { XCTFail("Unexpected error: \($0)") },
            create: { try await IPadPDFDocumentHelpers.createStudyNoteAsync(for: pdfURL) }
        )
        let createdStudyURL = try XCTUnwrap(createdMD?.standardizedFileURL)
        XCTAssertEqual(chosenURLs.map(\.standardizedFileURL), [createdStudyURL])
        XCTAssertTrue(appLock.isNoteLocked(createdStudyURL))
        XCTAssertFalse(appLock.isNoteContentProtected(createdStudyURL))

        // Mid-flight lock during Mind Map creation: derived file still inherits lock & stays protected, UI does not open it.
        let createdMidFlight = await IPadPDFStudyNoteActionSupport.performCreateOrOpenStudyNote(
            pdfURL: pdfURL,
            kind: .markdown,
            initialMode: .mindMap,
            existingTargetURL: nil,
            workspace: workspace,
            foundation: foundation,
            appLock: appLock,
            onChooseStudyNote: { _ in XCTFail("Should not choose study note after mid-flight lock") },
            onError: { XCTFail("Unexpected error: \($0)") },
            create: {
                let target = dirA.appendingPathComponent("Confidential - Mind Map.md")
                try "# Mind Map\n".write(to: target, atomically: true, encoding: .utf8)
                appLock.lockNoteNow(pdfURL)
                return target
            }
        )
        XCTAssertNil(createdMidFlight)
        let mindMapURL = dirA.appendingPathComponent("Confidential - Mind Map.md").standardizedFileURL
        XCTAssertTrue(appLock.isNoteLocked(mindMapURL))
        XCTAssertTrue(appLock.isNoteContentProtected(mindMapURL))

        // Pre-existing locked handwritten study note stays locked even when PDF is unlocked.
        let existingInkURL = IPadPDFStudyNoteActionSupport.defaultHandwrittenStudyNoteURL(for: pdfURL).standardizedFileURL
        _ = try await IPadPDFDocumentHelpers.createHandwrittenStudyNote(for: pdfURL)
        let lockedInk = await appLock.setNoteLocked(true, for: existingInkURL, title: "Confidential - Notes")
        XCTAssertTrue(lockedInk)
        XCTAssertTrue(appLock.isNoteContentProtected(existingInkURL))
        let reunlockedPDF = await appLock.unlockNote(at: pdfURL, title: "Confidential")
        XCTAssertTrue(reunlockedPDF)

        var openedExisting: [URL] = []
        let reopened = await IPadPDFStudyNoteActionSupport.performCreateOrOpenStudyNote(
            pdfURL: pdfURL,
            kind: .handwritten,
            existingTargetURL: existingInkURL,
            workspace: workspace,
            foundation: foundation,
            appLock: appLock,
            onChooseStudyNote: { openedExisting.append($0) },
            onError: { XCTFail("Unexpected error: \($0)") },
            create: { try await IPadPDFDocumentHelpers.createHandwrittenStudyNote(for: pdfURL) }
        )
        XCTAssertEqual(reopened?.standardizedFileURL.path, existingInkURL.path)
        XCTAssertEqual(openedExisting.map(\.standardizedFileURL.path), [existingInkURL.path])
        XCTAssertTrue(appLock.isNoteContentProtected(existingInkURL))

        // Workspace switch mid-flight aborts study note presentation.
        let staleSwitched = await IPadPDFStudyNoteActionSupport.performCreateOrOpenStudyNote(
            pdfURL: pdfURL,
            kind: .markdown,
            existingTargetURL: nil,
            workspace: workspace,
            foundation: foundation,
            appLock: appLock,
            onChooseStudyNote: { _ in XCTFail("Should not open study note after workspace switch") },
            onError: { XCTFail("Unexpected error: \($0)") },
            create: {
                let target = dirA.appendingPathComponent("Confidential - Switched.md")
                try "# Switched\n".write(to: target, atomically: true, encoding: .utf8)
                workspace.openWorkspaceForUITest(dirB)
                return target
            }
        )
        XCTAssertNil(staleSwitched)
        XCTAssertTrue(appLock.isNoteLocked(dirA.appendingPathComponent("Confidential - Switched.md").standardizedFileURL))
    }

    func testExportDigestMarkdownInheritsAppLockFromSourcePDFAndGuardsProtectedSource() async throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("Paper.pdf").standardizedFileURL
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        let digestURL = dir.appendingPathComponent("Paper - Highlights.md").standardizedFileURL

        let suiteName = "leafspan.tests.pdfdigest.applock.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let evaluator = StubStudyNoteLockEvaluator()
        let appLock = IPadAppLockController(defaults: defaults, evaluator: evaluator)
        let lockedPaper = await appLock.setNoteLocked(true, for: pdfURL, title: "Paper")
        XCTAssertTrue(lockedPaper)

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(dir)
        let annotations = IPadPDFAnnotationSession()

        // Blocked while source PDF is content-protected.
        let blockedTask = IPadPDFStudyNoteActionSupport.exportDigestMarkdown(
            "# Highlights\n",
            to: digestURL,
            sourcePDFURL: pdfURL,
            appLock: appLock,
            workspace: workspace,
            annotations: annotations
        )
        XCTAssertNil(blockedTask)
        XCTAssertFalse(FileManager.default.fileExists(atPath: digestURL.path))

        // Unlocked-for-session PDF: exported digest inherits AppLock.
        let unlockedPaper = await appLock.unlockNote(at: pdfURL, title: "Paper")
        XCTAssertTrue(unlockedPaper)
        let exportTask = IPadPDFStudyNoteActionSupport.exportDigestMarkdown(
            "# Highlights\n",
            to: digestURL,
            sourcePDFURL: pdfURL,
            appLock: appLock,
            workspace: workspace,
            annotations: annotations
        )
        await exportTask?.value
        XCTAssertTrue(FileManager.default.fileExists(atPath: digestURL.path))
        XCTAssertTrue(appLock.isNoteLocked(digestURL))
        XCTAssertFalse(appLock.isNoteContentProtected(digestURL))

        appLock.lockAllNotesNow()
        XCTAssertTrue(appLock.isNoteContentProtected(digestURL))
    }

    func testPerformCreatedStudyNoteInsertionDoesNotLeakFallbackCopyWhenSourcePDFOrAppLocksMidFlight() async throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("Secret.pdf").standardizedFileURL
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        let noteURL = dir.appendingPathComponent("Secret - Notes.md").standardizedFileURL
        try "# Secret\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let suiteName = "leafspan.tests.pdfstudy.sourceguard.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let evaluator = StubStudyNoteLockEvaluator()
        let appLock = IPadAppLockController(defaults: defaults, evaluator: evaluator)
        let lockedPDF = await appLock.setNoteLocked(true, for: pdfURL, title: "Secret")
        XCTAssertTrue(lockedPDF)

        var insertedCount = 0
        var fallbackCopyCount = 0
        var ensureCount = 0

        // 1. Protected source PDF must abort before ensureStudyNote and never invoke fallback copy.
        IPadPDFStudyNoteActionSupport.performCreatedStudyNoteInsertion(
            appLock: appLock,
            sourcePDFURL: pdfURL,
            isSameWorkspace: { true },
            ensureStudyNote: {
                ensureCount += 1
                return noteURL
            },
            onInsert: { _ in insertedCount += 1 },
            onFallbackCopy: { fallbackCopyCount += 1 }
        )
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(ensureCount, 0)
        XCTAssertEqual(insertedCount, 0)
        XCTAssertEqual(fallbackCopyCount, 0)

        // 2. Source PDF re-locking mid-flight during ensureStudyNote must neither insert nor copy.
        let unlockedPDF = await appLock.unlockNote(at: pdfURL, title: "Secret")
        XCTAssertTrue(unlockedPDF)
        let midFlightDone = expectation(description: "mid-flight lock ensure complete")
        IPadPDFStudyNoteActionSupport.performCreatedStudyNoteInsertion(
            appLock: appLock,
            sourcePDFURL: pdfURL,
            isSameWorkspace: { true },
            ensureStudyNote: {
                appLock.lockNoteNow(pdfURL)
                midFlightDone.fulfill()
                return nil
            },
            onInsert: { _ in insertedCount += 1 },
            onFallbackCopy: { fallbackCopyCount += 1 }
        )
        await fulfillment(of: [midFlightDone], timeout: 2.0)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(insertedCount, 0)
        XCTAssertEqual(fallbackCopyCount, 0)
    }

    func testPerformRegionExcerptCaptureAbortsWhenSourcePDFProtectedOrLocksMidFlight() async throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("Private.pdf").standardizedFileURL
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)
        let noteURL = dir.appendingPathComponent("Private - Notes.md").standardizedFileURL
        try "# Private\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let suiteName = "leafspan.tests.pdfexcerpt.sourceguard.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let evaluator = StubStudyNoteLockEvaluator()
        let appLock = IPadAppLockController(defaults: defaults, evaluator: evaluator)
        let lockedPDF = await appLock.setNoteLocked(true, for: pdfURL, title: "Private")
        XCTAssertTrue(lockedPDF)

        let attachmentsDir = dir.appendingPathComponent("Attachments", isDirectory: true)
        var insertedCount = 0
        var ensureCount = 0

        // 1. Protected source PDF aborts immediately without writing attachments.
        IPadPDFStudyNoteActionSupport.performRegionExcerptCapture(
            image: makeTestImage(),
            pageNumber: 1,
            pdfURL: pdfURL,
            workspaceRoot: dir,
            studyNoteURL: noteURL,
            appLock: appLock,
            isSameWorkspace: { true },
            ensureStudyNote: {
                ensureCount += 1
                return noteURL
            },
            onInserted: { _, _ in insertedCount += 1 },
            onError: { XCTFail("Unexpected error: \($0)") }
        )
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(ensureCount, 0)
        XCTAssertEqual(insertedCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: attachmentsDir.path))

        // 2. Source PDF locking mid-flight during ensureStudyNote prevents attachment creation.
        let unlockedPDF = await appLock.unlockNote(at: pdfURL, title: "Private")
        XCTAssertTrue(unlockedPDF)
        let midFlightEnsure = expectation(description: "mid-flight region ensure")
        IPadPDFStudyNoteActionSupport.performRegionExcerptCapture(
            image: makeTestImage(),
            pageNumber: 1,
            pdfURL: pdfURL,
            workspaceRoot: dir,
            studyNoteURL: nil,
            appLock: appLock,
            isSameWorkspace: { true },
            ensureStudyNote: {
                appLock.lockNoteNow(pdfURL)
                midFlightEnsure.fulfill()
                return noteURL
            },
            onInserted: { _, _ in insertedCount += 1 },
            onError: { XCTFail("Unexpected error: \($0)") }
        )
        await fulfillment(of: [midFlightEnsure], timeout: 2.0)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(insertedCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: attachmentsDir.path))
    }

    func testPDFStudyProGatePolicyEnforcesProParityAndAllowsExitingExcerptMode() {
        XCTAssertFalse(IPadPDFStudyProGatePolicy.allows(.toggleRegionExcerpt(currentlyActive: false), unlocked: false))
        XCTAssertTrue(IPadPDFStudyProGatePolicy.allows(.toggleRegionExcerpt(currentlyActive: true), unlocked: false))
        XCTAssertFalse(IPadPDFStudyProGatePolicy.allows(.exportHighlightsDigest, unlocked: false))
        XCTAssertFalse(IPadPDFStudyProGatePolicy.allows(.projectToMindMap, unlocked: false))
        XCTAssertFalse(IPadPDFStudyProGatePolicy.allows(.startHighlightReview, unlocked: false))

        XCTAssertTrue(IPadPDFStudyProGatePolicy.allows(.toggleRegionExcerpt(currentlyActive: false), unlocked: true))
        XCTAssertTrue(IPadPDFStudyProGatePolicy.allows(.exportHighlightsDigest, unlocked: true))
        XCTAssertTrue(IPadPDFStudyProGatePolicy.allows(.projectToMindMap, unlocked: true))
        XCTAssertTrue(IPadPDFStudyProGatePolicy.allows(.startHighlightReview, unlocked: true))
    }
}
