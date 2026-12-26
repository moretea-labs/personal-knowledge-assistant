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
}
