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
        let updated = LeafspanFrontmatterTagEditor.updatingTags(in: input, tags: ["swift", "v1:alpha", "-flag", "true", "study notes"])
        XCTAssertEqual(updated, "---\ntags: [swift, \"v1:alpha\", \"-flag\", \"true\", \"study notes\"]\n---\n\n# Note\n")
    }

    func testReplacesMultilineFlowSequenceAndSpacedBlockListAndPreservesCR() {
        let multilineFlow = """
        ---
        title: Flow
        tags: [
          "old[1]",
          old2
        ]
        status: draft
        ---

        Body
        """
        let updatedFlow = LeafspanFrontmatterTagEditor.updatingTags(in: multilineFlow, tags: ["clean"])
        XCTAssertEqual(
            updatedFlow,
            "---\ntitle: Flow\ntags: [clean]\nstatus: draft\n---\n\nBody"
        )

        let spacedBlock = "---\rtags:\r\r  - old1\r\r  - old2\r\rstatus: active\r---\r\r# Title\r"
        let updatedSpaced = LeafspanFrontmatterTagEditor.updatingTags(in: spacedBlock, tags: ["swift"])
        XCTAssertEqual(updatedSpaced, "---\rtags: [swift]\r\rstatus: active\r---\r\r# Title\r")
    }

    func testSaveTagsPreservesUTF16EncodingAndRejectsBinaryAndEvictedPlaceholder() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("leafspan-tag-encoding-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // 1. UTF-16LE with CRLF must round-trip without UTF-8 corruption.
        let utf16URL = tempDir.appendingPathComponent("WindowsNote.md")
        let initialUTF16 = LeafspanTextEncodingPolicy.encode(
            "---\ntitle: 双链笔记\ntags: [old]\n---\n\n正文内容",
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try initialUTF16.write(to: utf16URL, options: .atomic)

        let savedText = try LeafspanFrontmatterTagEditor.saveTags(["swift", "中文标签"], to: utf16URL)
        XCTAssertTrue(savedText.contains("\r\n"))

        let diskData = try Data(contentsOf: utf16URL)
        XCTAssertTrue(diskData.starts(with: [0xFF, 0xFE]))
        guard case .success(let decoded) = LeafspanTextEncodingPolicy.decode(diskData) else {
            return XCTFail("Expected valid UTF-16LE file after saveTags")
        }
        XCTAssertEqual(decoded.encoding, .utf16LittleEndian)
        XCTAssertEqual(decoded.originalLineEnding, .crlf)
        let parsed = LeafspanTagAndFrontmatterParser.parse(markdown: decoded.textNormalizedLF)
        XCTAssertEqual(parsed.frontmatter?.title, "双链笔记")
        XCTAssertEqual(parsed.frontmatterTags, ["swift", "中文标签"])

        // 2. Binary data must fail without mutating the file.
        let binaryURL = tempDir.appendingPathComponent("Binary.md")
        let binaryPayload = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01])
        try binaryPayload.write(to: binaryURL, options: .atomic)
        XCTAssertThrowsError(try LeafspanFrontmatterTagEditor.saveTags(["swift"], to: binaryURL)) { error in
            XCTAssertEqual(error as? LeafspanTextEncodingError, .binaryDataDetected)
        }
        XCTAssertEqual(try Data(contentsOf: binaryURL), binaryPayload)

        // 3. Evicted iCloud placeholder (.icloud) must fail before reading/writing.
        let missingNoteURL = tempDir.appendingPathComponent("CloudOnly.md")
        let placeholderURL = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: missingNoteURL)
        try Data("placeholder".utf8).write(to: placeholderURL, options: .atomic)
        XCTAssertThrowsError(try LeafspanFrontmatterTagEditor.saveTags(["swift"], to: missingNoteURL)) { error in
            XCTAssertEqual(error as? LeafspanFrontmatterTagError, .evictedPlaceholder)
        }
        XCTAssertFalse(fm.fileExists(atPath: missingNoteURL.path))
    }

    func testLoadTagsSupportsUTF16AndUTF8BOMAndRejectsBinaryAndEvictedPlaceholder() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("leafspan-tag-load-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // 1. UTF-16LE with CRLF must decode existing tags cleanly so appending preserves prior tags.
        let utf16LEURL = tempDir.appendingPathComponent("NotesLE.md")
        let leData = LeafspanTextEncodingPolicy.encode(
            "---\ntitle: 测试笔记\ntags: [existing, 中文标签]\n---\n\n正文",
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try leData.write(to: utf16LEURL, options: .atomic)
        let loadedLE = try LeafspanFrontmatterTagEditor.loadTags(from: utf16LEURL)
        XCTAssertEqual(loadedLE, ["existing", "中文标签"])

        _ = try LeafspanFrontmatterTagEditor.saveTags(loadedLE + ["added"], to: utf16LEURL)
        XCTAssertEqual(try LeafspanFrontmatterTagEditor.loadTags(from: utf16LEURL), ["existing", "中文标签", "added"])

        // 2. UTF-16BE must decode existing tags cleanly.
        let utf16BEURL = tempDir.appendingPathComponent("NotesBE.md")
        let beData = LeafspanTextEncodingPolicy.encode(
            "---\ntags:\n  - alpha\n  - beta\n---\n\nBody",
            preservingLineEnding: .lf,
            encoding: .utf16BigEndian
        )
        try beData.write(to: utf16BEURL, options: .atomic)
        XCTAssertEqual(try LeafspanFrontmatterTagEditor.loadTags(from: utf16BEURL), ["alpha", "beta"])

        // 3. UTF-8 BOM must decode existing tags cleanly.
        let utf8BOMURL = tempDir.appendingPathComponent("NotesBOM.md")
        let bomData = LeafspanTextEncodingPolicy.encode(
            "---\ntags: [bom-tag]\n---\n\nBody",
            preservingLineEnding: .crlf,
            encoding: .utf8BOM
        )
        try bomData.write(to: utf8BOMURL, options: .atomic)
        XCTAssertEqual(try LeafspanFrontmatterTagEditor.loadTags(from: utf8BOMURL), ["bom-tag"])

        // 4. Binary file must throw instead of silently returning empty tags.
        let binaryURL = tempDir.appendingPathComponent("Corrupt.md")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01]).write(to: binaryURL, options: .atomic)
        XCTAssertThrowsError(try LeafspanFrontmatterTagEditor.loadTags(from: binaryURL)) { error in
            XCTAssertEqual(error as? LeafspanTextEncodingError, .binaryDataDetected)
        }

        // 5. Evicted iCloud placeholder must throw instead of silently returning empty tags.
        let cloudNoteURL = tempDir.appendingPathComponent("Evicted.md")
        let placeholderURL = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: cloudNoteURL)
        try Data("placeholder".utf8).write(to: placeholderURL, options: .atomic)
        XCTAssertThrowsError(try LeafspanFrontmatterTagEditor.loadTags(from: cloudNoteURL)) { error in
            XCTAssertEqual(error as? LeafspanFrontmatterTagError, .evictedPlaceholder)
        }
    }

    func testSplitDraftTagInputSupportsASCIIFullWidthAndJapaneseCommas() {
        let parts = LeafspanFrontmatterTagEditor.splitDraftTagInput("alpha, beta，#gamma、メモ")
        XCTAssertEqual(
            LeafspanFrontmatterTagEditor.normalizedTags(parts),
            ["alpha", "beta", "gamma", "メモ"]
        )
        XCTAssertTrue(
            LeafspanFrontmatterTagEditor.normalizedTags(
                LeafspanFrontmatterTagEditor.splitDraftTagInput(" , ， 、 ### ")
            ).isEmpty
        )
    }

    func testLoadAndSaveTagsRejectSymbolicLinksWithoutMutatingTarget() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("leafspan-tag-symlink-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let outsideTarget = tempDir.appendingPathComponent("OutsideTarget.md")
        let original = "---\ntags: [secret]\n---\n\n# Outside\n"
        try original.write(to: outsideTarget, atomically: true, encoding: .utf8)

        let symlinkURL = tempDir.appendingPathComponent("AliasNote.md")
        try fm.createSymbolicLink(at: symlinkURL, withDestinationURL: outsideTarget)

        XCTAssertThrowsError(try LeafspanFrontmatterTagEditor.loadTags(from: symlinkURL)) { error in
            XCTAssertEqual(error as? LeafspanFrontmatterTagError, .symbolicLinkNotAllowed)
        }
        XCTAssertThrowsError(try LeafspanFrontmatterTagEditor.saveTags(["injected"], to: symlinkURL)) { error in
            XCTAssertEqual(error as? LeafspanFrontmatterTagError, .symbolicLinkNotAllowed)
        }
        XCTAssertEqual(try String(contentsOf: outsideTarget, encoding: .utf8), original)
    }
}
