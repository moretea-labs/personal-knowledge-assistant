import AppKit
import Foundation
import LeafspanShared
import XCTest
@testable import PKSNotes

final class VoiceQuickCaptureTagTests: XCTestCase {
    func testParseDraftSplitsSeparatorsStripsHashesAndDeduplicatesCaseInsensitively() {
        let parsed = VoiceQuickCapturePanelPresenter.TagHelper.parseDraft(
            " #Work，idea; #work  reading；#Focus "
        )
        XCTAssertEqual(parsed, ["Work", "idea", "reading", "Focus"])
    }

    func testToggleCanonicalizesAgainstSuggestedTagsAndRemovesCaseInsensitively() {
        let suggested = ["Product", "Reading", "Inbox"]
        var selected: [String] = []

        VoiceQuickCapturePanelPresenter.TagHelper.toggle("product", in: &selected, suggestedTags: suggested)
        XCTAssertEqual(selected, ["Product"])
        XCTAssertTrue(VoiceQuickCapturePanelPresenter.TagHelper.contains("PRODUCT", in: selected))

        VoiceQuickCapturePanelPresenter.TagHelper.toggle("PRODUCT", in: &selected, suggestedTags: suggested)
        XCTAssertTrue(selected.isEmpty)
    }

    func testMergedTagsCombinesSelectedPendingDraftAndInlineBodyTagsWithoutCodeOrURLFalsePositives() throws {
        let suggested = ["Roadmap", "Design"]
        let body = """
        Review #roadmap and #灵感
        Ignore `#inlineCode`, https://example.com/#section, and issue #42.
        """

        let merged = VoiceQuickCapturePanelPresenter.TagHelper.mergedTags(
            selected: ["Design"],
            pendingDraft: "meeting, #design",
            bodyText: body,
            suggestedTags: suggested
        )
        XCTAssertEqual(merged, ["Design", "meeting", "Roadmap", "灵感"])

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-capture-tags-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let noteURL = try LeafspanShortNoteStore.createShortNote(
            body: body,
            tags: merged,
            source: "voice-mac",
            workspaceRoot: tempRoot
        )
        let saved = try String(contentsOf: noteURL, encoding: .utf8)
        let parsed = LeafspanShortNoteParser.parse(markdown: saved, relativePath: "Short Notes/\(noteURL.lastPathComponent)")
        XCTAssertEqual(parsed?.tags, ["Design", "meeting", "Roadmap", "灵感"])
        XCTAssertEqual(parsed?.source, "voice-mac")
    }

    func testDisplayTagsPreservesSelectedTagsBeyondLimit() {
        let suggested = (1...20).map { "tag\($0)" }
        let display = VoiceQuickCapturePanelPresenter.TagHelper.displayTags(
            selected: ["CustomA", "CustomB"],
            suggestedTags: suggested,
            limit: 4
        )
        XCTAssertEqual(display, ["CustomA", "CustomB", "tag1", "tag2"])
    }

    @MainActor
    func testLiveCursorStreamCommitFailsCleanlyWithoutLosingStateWhenTargetBecomesUnavailable() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 180))
        textView.isEditable = true
        textView.string = "Hello "
        textView.setSelectedRange(NSRange(location: 6, length: 0))
        window.contentView = textView

        let stream = LiveCursorVoiceStream(textView: textView)
        XCTAssertTrue(stream.isAvailable)
        XCTAssertTrue(stream.updateLiveText("world"))
        XCTAssertEqual(textView.string, "Hello world")

        // Simulate switching the note into read-only / preview mode before clicking Done.
        textView.isEditable = false
        var didStream = true
        var fallbackCalls = 0
        let outcome = LiveCursorVoiceStream.commitCursorCapture(
            text: "world and more",
            didStreamToCursor: &didStream,
            stream: stream,
            insertFallback: { _ in
                fallbackCalls += 1
                return false
            }
        )
        XCTAssertEqual(outcome, .failedNoCursor)
        XCTAssertFalse(didStream)
        XCTAssertEqual(fallbackCalls, 1)

        // When a fallback editor IS available, it inserts there cleanly.
        let fallbackTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 180))
        fallbackTextView.isEditable = true
        window.contentView = fallbackTextView
        XCTAssertFalse(LiveCursorVoiceStream.isUsableTextView(textView))
        XCTAssertTrue(LiveCursorVoiceStream.isUsableTextView(fallbackTextView))

        let resolved = VoiceQuickCapturePanelPresenter.resolveInsertTarget(
            capturedTextView: textView,
            fallbackTextView: fallbackTextView
        )
        XCTAssertTrue(resolved === fallbackTextView)

        didStream = true
        let fallbackOutcome = LiveCursorVoiceStream.commitCursorCapture(
            text: "rescued text",
            didStreamToCursor: &didStream,
            stream: stream,
            insertFallback: { MarkdownNativeCommand.replaceSelection($0, in: fallbackTextView) }
        )
        XCTAssertEqual(fallbackOutcome, .insertedFallback)
        XCTAssertFalse(didStream)
        XCTAssertEqual(fallbackTextView.string, "rescued text")

        // Reverting when a view is detached from its window is a safe no-op that clears anchor state.
        fallbackTextView.string = ""
        fallbackTextView.setSelectedRange(NSRange(location: 0, length: 0))
        let detachedStream = LiveCursorVoiceStream(textView: fallbackTextView)
        XCTAssertTrue(detachedStream.updateLiveText("rescued text v2"))
        window.contentView = nil
        XCTAssertFalse(detachedStream.isAvailable)
        XCTAssertFalse(detachedStream.updateLiveText("should fail"))
        detachedStream.revertIfNeeded()
        XCTAssertEqual(fallbackTextView.string, "rescued text v2")
    }

    @MainActor
    func testLiveCursorStreamCommitsWhenTargetRemainsEditableInWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 180))
        textView.isEditable = true
        textView.string = "Notes: "
        textView.setSelectedRange(NSRange(location: 7, length: 0))
        window.contentView = textView

        let stream = LiveCursorVoiceStream(textView: textView)
        XCTAssertTrue(stream.updateLiveText("alpha"))
        var didStream = true
        var fallbackCalled = false
        let outcome = LiveCursorVoiceStream.commitCursorCapture(
            text: "alpha beta",
            didStreamToCursor: &didStream,
            stream: stream,
            insertFallback: { _ in
                fallbackCalled = true
                return false
            }
        )
        XCTAssertEqual(outcome, .committedStream)
        XCTAssertFalse(didStream)
        XCTAssertFalse(fallbackCalled)
        XCTAssertEqual(textView.string, "Notes: alpha beta")

        for lang in [AppLanguage.english, .simplifiedChinese, .japanese] {
            XCTAssertFalse(VoiceQuickCapturePanelPresenter.noActiveCursorMessage(language: lang).isEmpty)
        }
    }
}
