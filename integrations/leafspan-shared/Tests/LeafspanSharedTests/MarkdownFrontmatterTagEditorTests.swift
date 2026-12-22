import Foundation
import XCTest
@testable import LeafspanShared

final class MarkdownFrontmatterTagEditorTests: XCTestCase {
    func testPrependsFrontmatterWhenMissing() {
        let input = "# Architecture\n\nBody text."
        let updated = LeafspanFrontmatterTagEditor.updatingTags(in: input, tags: ["#swift", "macOS", "SWIFT"])
        XCTAssertEqual(updated, "---\ntags: [swift, macOS]\n---\n\n# Architecture\n\nBody text.")
    }

    func testUpdatesExistingInlineAndMultilineFrontmatterPreservingOtherKeys() {
        let input = """
        ---
        title: Weekly Plan
        tags:
          - old1
          - old2
        status: draft
        ---

        Hello world
        """
        let updated = LeafspanFrontmatterTagEditor.updatingTags(in: input, tags: ["work", "leafspan"])
        let expected = """
        ---
        title: Weekly Plan
        tags: [work, leafspan]
        status: draft
        ---

        Hello world
        """
        XCTAssertEqual(updated, expected)
    }

    func testRemovesTagsKeyAndDropsEmptyFrontmatter() {
        let onlyTags = "---\ntags: [a, b]\n---\n\n# Note"
        XCTAssertEqual(LeafspanFrontmatterTagEditor.updatingTags(in: onlyTags, tags: []), "# Note")

        let withTitle = "---\ntitle: Keep\ntags: [a]\n---\n\n# Note"
        XCTAssertEqual(LeafspanFrontmatterTagEditor.updatingTags(in: withTitle, tags: []), "---\ntitle: Keep\n---\n\n# Note")
    }

    func testSaveTagsUsesCoordinatedFileIO() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("leafspan-tag-editor-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let noteURL = tempDir.appendingPathComponent("Sample.md")
        try "# Sample\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let saved = try LeafspanFrontmatterTagEditor.saveTags(["study", "pks/v1-3"], to: noteURL)
        let onDisk = try String(contentsOf: noteURL, encoding: .utf8)
        XCTAssertEqual(saved, onDisk)

        let parsed = LeafspanTagAndFrontmatterParser.parse(markdown: onDisk)
        XCTAssertEqual(parsed.frontmatterTags, ["study", "pks/v1-3"])
    }

    func testPreservesUTF8BOMAndCRLFWhenUpdatingExistingFrontmatter() {
        let input = "\u{FEFF}---\r\ntitle: Synced Note\r\ntags: [old]\r\n---\r\n\r\n# Heading\r\n"
        let updated = LeafspanFrontmatterTagEditor.updatingTags(in: input, tags: ["swift", "ios"])
        let expected = "\u{FEFF}---\r\ntitle: Synced Note\r\ntags: [swift, ios]\r\n---\r\n\r\n# Heading\r\n"
        XCTAssertEqual(updated, expected)

        let parsed = LeafspanTagAndFrontmatterParser.parse(markdown: updated)
        XCTAssertEqual(parsed.frontmatter?.title, "Synced Note")
        XCTAssertEqual(parsed.frontmatterTags, ["swift", "ios"])
    }

    func testQuotesYAMLSpecialCharactersWithoutCorruptingFlowSequence() {
        let input = "# Note\n"
        let updated = LeafspanFrontmatterTagEditor.updatingTags(in: input, tags: ["swift", "v1:alpha", "-flag"])
        XCTAssertEqual(updated, "---\ntags: [swift, \"v1:alpha\", \"-flag\"]\n---\n\n# Note\n")
    }
}
