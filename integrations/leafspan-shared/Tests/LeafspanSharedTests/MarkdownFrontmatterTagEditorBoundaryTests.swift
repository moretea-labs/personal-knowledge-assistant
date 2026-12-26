import Foundation
import Testing
@testable import LeafspanShared

@Suite("Markdown Frontmatter Tag Editor Boundary Tests")
struct MarkdownFrontmatterTagEditorBoundaryTests {
    @Test("normalizedTags strips repeated hashes, drops empties, and deduplicates case-insensitively")
    func normalizedTagsDeduplicationAndTrimming() {
        let input = [
            "",
            "   ",
            "#",
            "###",
            " #  ",
            "###Swift",
            "swift",
            "  #macOS\n",
            "SWIFT",
            "中文/标签",
            "#中文/标签",
        ]
        #expect(LeafspanFrontmatterTagEditor.normalizedTags(input) == ["Swift", "macOS", "中文/标签"])
    }

    @Test("Empty tags and unclosed frontmatter behave safely without data loss")
    func emptyTagsAndUnclosedFrontmatter() {
        #expect(LeafspanFrontmatterTagEditor.updatingTags(in: "Plain body", tags: []) == "Plain body")
        #expect(LeafspanFrontmatterTagEditor.updatingTags(in: "Plain body", tags: ["  #  "]) == "Plain body")

        let unclosed = "---\ntitle: Broken\ntags: [old]\n# Heading"
        #expect(LeafspanFrontmatterTagEditor.updatingTags(in: unclosed, tags: []) == unclosed)
        #expect(
            LeafspanFrontmatterTagEditor.updatingTags(in: unclosed, tags: ["new"])
                == "---\ntags: [new]\n---\n\n\(unclosed)"
        )

        #expect(LeafspanFrontmatterTagEditor.updatingTags(in: "", tags: ["alpha"]) == "---\ntags: [alpha]\n---")
        #expect(
            LeafspanFrontmatterTagEditor.updatingTags(in: "\n# Title", tags: ["alpha"])
                == "---\ntags: [alpha]\n---\n\n# Title"
        )
    }

    @Test("Dot terminator closes frontmatter and empty block drops leading blank body lines")
    func dotTerminatorAndEmptyBlockCleanup() {
        let withDot = "---\ntitle: Dot\ntags: [old]\n...\n\nBody"
        #expect(
            LeafspanFrontmatterTagEditor.updatingTags(in: withDot, tags: ["fresh"])
                == "---\ntitle: Dot\ntags: [fresh]\n---\n\nBody"
        )

        let emptyAfterRemoval = "---\ntags: [only]\n---\n   \n\n# Body"
        #expect(LeafspanFrontmatterTagEditor.updatingTags(in: emptyAfterRemoval, tags: []) == "# Body")
    }

    @Test("Duplicate mixed-case top-level tags/tag keys are collapsed while nested tags stay intact")
    func duplicateTopLevelAndNestedTags() {
        let input = """
        ---
        title: Multi
        Tags: [a]
        meta:
          tags: [nested]
        TAG:
          - b
        status: ok
        ---
        Body
        """

        let updated = LeafspanFrontmatterTagEditor.updatingTags(in: input, tags: ["x"])
        #expect(
            updated == """
            ---
            title: Multi
            tags: [x]
            meta:
              tags: [nested]
            status: ok
            ---
            Body
            """
        )

        let removed = LeafspanFrontmatterTagEditor.updatingTags(in: input, tags: [])
        #expect(
            removed == """
            ---
            title: Multi
            meta:
              tags: [nested]
            status: ok
            ---
            Body
            """
        )
    }

    @Test("Flow bracket scanner ignores quoted brackets, escaped quotes, and inline comments")
    func flowBracketScannerQuotedAndComments() {
        let input = """
        ---
        title: Quotes
        tags: ["a]b", 'c[d', "e\\"f]g"] # [ignored
        status: live
        ---
        Body
        """
        let updated = LeafspanFrontmatterTagEditor.updatingTags(in: input, tags: ["clean"])
        #expect(
            updated == """
            ---
            title: Quotes
            tags: [clean]
            status: live
            ---
            Body
            """
        )
    }

    @Test("YAML reserved literals, special characters, and control escapes are quoted")
    func yamlQuotingAndEscaping() {
        let reserved = ["false", "NULL", "~", "Yes", "no", "ON", "off"]
        let updatedReserved = LeafspanFrontmatterTagEditor.updatingTags(in: "", tags: reserved)
        #expect(
            updatedReserved
                == "---\ntags: [\"false\", \"NULL\", \"~\", \"Yes\", \"no\", \"ON\", \"off\"]\n---"
        )

        let specials = ["?query", "a,b", "c\\d", "e\"f", "g\nh\ti"]
        let updatedSpecials = LeafspanFrontmatterTagEditor.updatingTags(in: "", tags: specials)
        #expect(
            updatedSpecials
                == "---\ntags: [\"?query\", \"a,b\", \"c\\\\d\", \"e\\\"f\", \"g\\nh\\ti\"]\n---"
        )
    }

    @Test("Unclosed flow sequence consumes safely to frontmatter end without crashing")
    func unclosedFlowSequence() {
        let input = "---\ntitle: Edge\ntags: [a, b\nstatus: kept\n---\nBody"
        let updated = LeafspanFrontmatterTagEditor.updatingTags(in: input, tags: ["fixed"])
        #expect(updated == "---\ntitle: Edge\ntags: [fixed]\n---\nBody")
    }

    @Test("saveTags no-op preserves BOM and CRLF, loadTags handles tagless file, and error description is non-empty")
    func saveNoOpLoadEmptyAndErrorDescription() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(
            "leafspan-tag-boundary-\(UUID().uuidString)",
            isDirectory: true
        )
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let noteURL = tempDir.appendingPathComponent("NoOp.md")
        let content = "\u{FEFF}---\r\ntags: [swift]\r\n---\r\n\r\n# Note\r\n"
        let rawBytes = Data(content.utf8)
        try rawBytes.write(to: noteURL, options: .atomic)

        let returned = try LeafspanFrontmatterTagEditor.saveTags(["#swift", "Swift"], to: noteURL)
        #expect(returned == content)
        #expect(try Data(contentsOf: noteURL) == rawBytes)
        #expect(try LeafspanFrontmatterTagEditor.loadTags(from: noteURL) == ["swift"])

        let plainURL = tempDir.appendingPathComponent("Plain.md")
        try Data("# Just text\n".utf8).write(to: plainURL, options: .atomic)
        #expect(try LeafspanFrontmatterTagEditor.loadTags(from: plainURL).isEmpty)

        let desc = LeafspanFrontmatterTagError.evictedPlaceholder.errorDescription
        #expect(desc?.isEmpty == false)
    }
}
