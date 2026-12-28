import Foundation
import XCTest
@testable import LeafspanShared

final class TagAndFrontmatterIndexTests: XCTestCase {
    func testParsesYAMLFrontmatterScalarFlowAndBlockLists() {
        let markdown = """
        ---
        title: "Distributed Systems Notes"
        status: active # currently studying
        date: 2026-12-12
        tags: [study/distributed, "swift-6", #Leafspan]
        aliases:
          - Raft Notes
          - Consensus
        ---

        # Heading Should Not Become Tag

        Body mentions #reading/papers and #读书笔记.
        """

        let meta = LeafspanTagAndFrontmatterParser.parse(markdown: markdown, path: "/ws/ds.md")

        XCTAssertEqual(meta.frontmatter?.title, "Distributed Systems Notes")
        XCTAssertEqual(meta.frontmatter?.status, "active")
        XCTAssertEqual(meta.frontmatter?.date, "2026-12-12")
        XCTAssertEqual(meta.frontmatter?.aliases, ["Raft Notes", "Consensus"])
        XCTAssertEqual(meta.frontmatterTags, ["study/distributed", "swift-6", "Leafspan"])
        XCTAssertEqual(meta.inlineTags, ["reading/papers", "读书笔记"])
        XCTAssertEqual(meta.allTags, ["study/distributed", "swift-6", "Leafspan", "reading/papers", "读书笔记"])
    }

    func testParsesBlockSequenceTagsAndCommaSeparatedTags() {
        let blockYAML = """
        ---
        tags:
          - #work/q4
          - planning
        ---
        Hello
        """
        let blockMeta = LeafspanTagAndFrontmatterParser.parse(markdown: blockYAML)
        XCTAssertEqual(blockMeta.frontmatterTags, ["work/q4", "planning"])

        let commaYAML = """
        ---
        tag: swift, ios, #macOS
        ---
        Hello
        """
        let commaMeta = LeafspanTagAndFrontmatterParser.parse(markdown: commaYAML)
        XCTAssertEqual(commaMeta.frontmatterTags, ["swift", "ios", "macOS"])
    }

    func testExcludesCodeBlocksInlineCodeURLsHexColorsHeadingsAndIssueNumbers() {
        let markdown = """
        # Top Heading
        ## Second Heading

        Issue reference #48 and #123 should be ignored.
        Hex colors #fff, #1a2b3c, #AABBCCDD should be ignored.
        Inline code `#not-a-tag` and ``#also-not`` should be ignored.
        Link [anchor](#section-anchor) and <https://example.com/page#frag> should be ignored.

        ```swift
        // #code-block-tag
        let color = "#ff00aa"
        ```

        ~~~markdown
        #tilde-fence-tag
        ~~~

        Real tags: #valid-tag, (#in-parens), （#中文标签） and #parent/child.
        """

        let meta = LeafspanTagAndFrontmatterParser.parse(markdown: markdown)
        XCTAssertEqual(meta.inlineTags, ["valid-tag", "in-parens", "中文标签", "parent/child"])
    }

    func testBuildsDerivedWorkspaceIndexWithHierarchicalTagCountsAndFilters() {
        let contents: [String: String] = [
            "/ws/a.md": """
            ---
            status: draft
            author: Greyson
            tags: [study/math]
            ---
            Notes on #calculus
            """,
            "/ws/b.md": """
            ---
            status: published
            author: Greyson
            ---
            Notes on #study/physics and #study/math
            """,
            "/ws/c.md": """
            ---
            status: draft
            ---
            Purely #journal
            """
        ]

        let index = LeafspanTagIndex.build(fromContentsByPath: contents)

        // Hierarchical parent `study` should aggregate both a.md and b.md (count = 2, directCount = 0).
        let studySummary = index.tags.first(where: { $0.id == "study" })
        XCTAssertEqual(studySummary?.documentCount, 2)
        XCTAssertEqual(studySummary?.directCount, 0)

        let mathSummary = index.tags.first(where: { $0.id == "study/math" })
        XCTAssertEqual(mathSummary?.documentCount, 2)
        XCTAssertEqual(mathSummary?.directCount, 2)

        XCTAssertEqual(index.paths(matchingTag: "#study"), Set(["/ws/a.md", "/ws/b.md"]))
        XCTAssertEqual(index.paths(matchingTag: "study", includeChildren: false), Set())
        XCTAssertEqual(index.paths(matchingTag: "study/physics"), Set(["/ws/b.md"]))

        let draftFilter = LeafspanFrontmatterFilter.parse("status:draft")
        XCTAssertNotNil(draftFilter)
        XCTAssertEqual(index.paths(matchingFrontmatter: draftFilter!), Set(["/ws/a.md", "/ws/c.md"]))

        let anyAuthorFilter = LeafspanFrontmatterFilter.parse("author:*")
        XCTAssertNotNil(anyAuthorFilter)
        XCTAssertEqual(index.paths(matchingFrontmatter: anyAuthorFilter!), Set(["/ws/a.md", "/ws/b.md"]))

        // URL schemes should not parse as frontmatter filters.
        XCTAssertNil(LeafspanFrontmatterFilter.parse("https://example.com"))
    }

    func testBuildFromDiskEnforcesSymlinkContainmentAndSearchHits() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeafspanTagIndex-\(UUID().uuidString)", isDirectory: true)
        let outside = fm.temporaryDirectory.appendingPathComponent("LeafspanOutside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: outside)
        }

        let insideNote = root.appendingPathComponent("Guide.md")
        try "---\nstatus: ready\n---\nWelcome #leafspan/v1".write(to: insideNote, atomically: true, encoding: .utf8)

        let outsideNote = outside.appendingPathComponent("Secret.md")
        try "Outside #secret".write(to: outsideNote, atomically: true, encoding: .utf8)

        let symlinkNote = root.appendingPathComponent("Escape.md")
        try fm.createSymbolicLink(at: symlinkNote, withDestinationURL: outsideNote)

        let docs = [
            LeafspanDocument(url: insideNote, kind: .markdown),
            LeafspanDocument(url: symlinkNote, kind: .markdown)
        ]

        let index = LeafspanTagIndex.build(from: docs, root: root)
        XCTAssertEqual(index.documentsByPath.count, 1)
        XCTAssertEqual(index.paths(matchingTag: "leafspan"), Set([insideNote.standardizedFileURL.path]))
        XCTAssertTrue(index.paths(matchingTag: "secret").isEmpty)

        let docsByPath = Dictionary(uniqueKeysWithValues: docs.map { ($0.id, $0) })
        let tagHits = index.searchHits(forQuery: "#leafspan", documentsByPath: docsByPath)
        XCTAssertEqual(tagHits.count, 1)
        XCTAssertEqual(tagHits.first?.title, "Guide")

        let fmHits = index.searchHits(forQuery: "status:ready", documentsByPath: docsByPath)
        XCTAssertEqual(fmHits.count, 1)
        XCTAssertEqual(fmHits.first?.title, "Guide")
    }

    func testBuildFromRootDirectorySkipsHiddenAndBundles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeafspanTagRoot-\(UUID().uuidString)", isDirectory: true)
        let sub = root.appendingPathComponent("Projects", isDirectory: true)
        let hidden = root.appendingPathComponent(".hidden", isDirectory: true)
        let bundle = root.appendingPathComponent("Sketch.leafnote", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try fm.createDirectory(at: hidden, withIntermediateDirectories: true)
        try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let note = sub.appendingPathComponent("Roadmap.md")
        try "---\nstatus: active\ntags: [release/v1]\n---\nBody #swift".write(to: note, atomically: true, encoding: .utf8)
        try "#hidden-tag".write(to: hidden.appendingPathComponent("Ignore.md"), atomically: true, encoding: .utf8)
        try "#bundle-tag".write(to: bundle.appendingPathComponent("Inner.md"), atomically: true, encoding: .utf8)

        let index = LeafspanTagIndex.build(root: root)
        XCTAssertEqual(index.documentsByPath.count, 1)
        XCTAssertEqual(index.paths(matchingTag: "swift"), Set([note.standardizedFileURL.path]))
        XCTAssertEqual(index.paths(matchingTag: "release"), Set([note.standardizedFileURL.path]))
        XCTAssertTrue(index.paths(matchingTag: "hidden-tag").isEmpty)
        XCTAssertTrue(index.paths(matchingTag: "bundle-tag").isEmpty)
        let activeFilter = try XCTUnwrap(LeafspanFrontmatterFilter.parse("status:active"))
        XCTAssertEqual(index.paths(matchingFrontmatter: activeFilter), Set([note.standardizedFileURL.path]))
    }

    func testHandlesCRLFAndUTF8BOMFrontmatterWithoutDoublingLines() {
        let markdown = "\u{FEFF}---\r\ntitle: \"Quoted \\\"Title\\\" #1\"\r\ntags: [\"study/crlf\", swift]\r\n---\r\n\r\nBody #after-crlf"
        let meta = LeafspanTagAndFrontmatterParser.parse(markdown: markdown)

        XCTAssertEqual(meta.frontmatter?.title, "Quoted \"Title\" #1")
        XCTAssertEqual(meta.frontmatter?.rawBlock, "title: \"Quoted \\\"Title\\\" #1\"\ntags: [\"study/crlf\", swift]")
        XCTAssertEqual(meta.frontmatterTags, ["study/crlf", "swift"])
        XCTAssertEqual(meta.inlineTags, ["after-crlf"])

        let bomOnlyBody = "\u{FEFF}#bom-start and #second"
        let bomMeta = LeafspanTagAndFrontmatterParser.parse(markdown: bomOnlyBody)
        XCTAssertNil(bomMeta.frontmatter)
        XCTAssertEqual(bomMeta.inlineTags, ["bom-start", "second"])
    }

    func testEnforcesCommonMarkCodeFencesAndLinkAutolinkSanitization() {
        let markdown = """
            ```indented-not-fence #from-indented
        ```swift
        #inside-fence
        ```not-closing
        #still-inside-fence
        ```
        ```inline` #after-backtick-info
        Link [escaped](dir/a\\)b#not-tag) and arr[0](unclosed #real-after-unclosed
        Autolink <HTTPS://EXAMPLE.COM/#UpperFrag> and #tail-tag
        """

        let meta = LeafspanTagAndFrontmatterParser.parse(markdown: markdown)
        XCTAssertEqual(
            meta.inlineTags,
            ["from-indented", "after-backtick-info", "real-after-unclosed", "tail-tag"]
        )
    }

    func testParsesYAMLFlowSequencesWithApostrophesAndEscapedQuotes() {
        let markdown = """
        ---
        aliases: [O'Reilly, "A \\"Quoted\\" Alias", "Back\\\\Slash", 'It''s Fine']
        tags: [study/notes, swift-6]
        ---
        Body
        """

        let meta = LeafspanTagAndFrontmatterParser.parse(markdown: markdown)
        XCTAssertEqual(
            meta.frontmatter?.aliases,
            ["O'Reilly", "A \"Quoted\" Alias", "Back\\Slash", "It's Fine"]
        )
        XCTAssertEqual(meta.frontmatterTags, ["study/notes", "swift-6"])
    }

    func testBuildFromScannedCanonicalDocsUnderSymlinkedWorkspaceRootAndIgnoreRules() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("LeafspanTagSymlink-\(UUID().uuidString)", isDirectory: true)
        let realRoot = base.appendingPathComponent("RealVault", isDirectory: true)
        let linkRoot = base.appendingPathComponent("VaultLink", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        let ignoredDir = realRoot.appendingPathComponent("node_modules/pkg", isDirectory: true)
        let customIgnoredDir = realRoot.appendingPathComponent("Archive", isDirectory: true)

        try fm.createDirectory(at: realRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: customIgnoredDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkRoot, withDestinationURL: realRoot)
        defer { try? fm.removeItem(at: base) }

        try "Archive/\n*.draft.md\n".write(
            to: realRoot.appendingPathComponent(".leafspanignore"),
            atomically: true,
            encoding: .utf8
        )
        let keptNote = realRoot.appendingPathComponent("Study.md")
        try "---\ntags: [kernel]\n---\nReal #notes/swift".write(to: keptNote, atomically: true, encoding: .utf8)
        try "#polluted-node-modules".write(to: ignoredDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "#polluted-archive".write(to: customIgnoredDir.appendingPathComponent("Old.md"), atomically: true, encoding: .utf8)
        try "#polluted-draft".write(to: realRoot.appendingPathComponent("Idea.draft.md"), atomically: true, encoding: .utf8)

        let outsideNote = outside.appendingPathComponent("Secret.md")
        try "#escaped-secret".write(to: outsideNote, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: realRoot.appendingPathComponent("Escape.md"), withDestinationURL: outsideNote)

        let scanned = try LeafspanWorkspaceScanner.scan(root: linkRoot)
        let fromScanned = LeafspanTagIndex.build(from: scanned, root: linkRoot)
        XCTAssertEqual(fromScanned.documentsByPath.count, 1)
        XCTAssertEqual(Set(fromScanned.tags.map(\.id)), Set(["kernel", "notes", "notes/swift"]))
        XCTAssertTrue(fromScanned.paths(matchingTag: "escaped-secret").isEmpty)

        let fromRoot = LeafspanTagIndex.build(root: linkRoot)
        XCTAssertEqual(fromRoot.documentsByPath.count, 1)
        XCTAssertEqual(Set(fromRoot.tags.map(\.id)), Set(["kernel", "notes", "notes/swift"]))
        XCTAssertTrue(fromRoot.paths(matchingTag: "polluted-node-modules").isEmpty)
        XCTAssertTrue(fromRoot.paths(matchingTag: "polluted-archive").isEmpty)
        XCTAssertTrue(fromRoot.paths(matchingTag: "polluted-draft").isEmpty)
        XCTAssertTrue(fromRoot.paths(matchingTag: "escaped-secret").isEmpty)
    }

    func testBuildDecodesUTF16BOMAndCROnlyAndRejectsCorruptBinaryAndIgnoredDocs() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("LeafspanTagEncoding-\(UUID().uuidString)", isDirectory: true)
        let realRoot = base.appendingPathComponent("RealVault", isDirectory: true)
        let nestedDir = realRoot.appendingPathComponent("Workspace", isDirectory: true)
        let linkParent = base.appendingPathComponent("LinkParent", isDirectory: true)
        let ignoredFolder = nestedDir.appendingPathComponent("Archive", isDirectory: true)
        try fm.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: ignoredFolder, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkParent, withDestinationURL: realRoot)
        defer { try? fm.removeItem(at: base) }

        let subRootViaAncestorSymlink = linkParent.appendingPathComponent("Workspace", isDirectory: true)
        try "Archive/\n*.draft.md\n".write(
            to: nestedDir.appendingPathComponent(".leafspanignore"),
            atomically: true,
            encoding: .utf8
        )

        let utf16LEURL = nestedDir.appendingPathComponent("Utf16LE.md")
        let utf16LEData = LeafspanTextEncodingPolicy.encode(
            "---\ntags: [encoding/utf16le]\n---\nBody #le-inline",
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try utf16LEData.write(to: utf16LEURL)

        let utf16BEURL = nestedDir.appendingPathComponent("Utf16BE.md")
        let utf16BEData = LeafspanTextEncodingPolicy.encode(
            "---\ntags: [encoding/utf16be]\n---\nBody #be-inline",
            preservingLineEnding: .cr,
            encoding: .utf16BigEndian
        )
        try utf16BEData.write(to: utf16BEURL)

        let utf8BOMCRURL = nestedDir.appendingPathComponent("Utf8BOM.md")
        let utf8BOMData = LeafspanTextEncodingPolicy.encode(
            "---\ntags: [encoding/utf8bom]\n---\nBody #bom-cr",
            preservingLineEnding: .cr,
            encoding: .utf8BOM
        )
        try utf8BOMData.write(to: utf8BOMCRURL)

        // Corrupt odd-length UTF-16LE, binary NUL payload, evicted iCloud placeholder, and ignored notes.
        let corruptURL = nestedDir.appendingPathComponent("Corrupt.md")
        try Data([0xFF, 0xFE, 0x23, 0x00, 0x62, 0x00, 0x61]).write(to: corruptURL)

        let binaryURL = nestedDir.appendingPathComponent("Binary.md")
        try Data([0x23, 0x62, 0x69, 0x6E, 0x00, 0x23, 0x6E, 0x6F]).write(to: binaryURL)

        let evictedPlaceholderURL = nestedDir.appendingPathComponent(".Evicted.md.icloud")
        try Data("placeholder".utf8).write(to: evictedPlaceholderURL)
        let evictedLogicalURL = nestedDir.appendingPathComponent("Evicted.md")

        let ignoredArchivedURL = ignoredFolder.appendingPathComponent("Old.md")
        try "#ignored-archive".write(to: ignoredArchivedURL, atomically: true, encoding: .utf8)
        let ignoredDraftURL = nestedDir.appendingPathComponent("Scratch.draft.md")
        try "#ignored-draft".write(to: ignoredDraftURL, atomically: true, encoding: .utf8)

        let fromRoot = LeafspanTagIndex.build(root: subRootViaAncestorSymlink)
        XCTAssertEqual(fromRoot.documentsByPath.count, 3)
        XCTAssertEqual(
            Set(fromRoot.tags.map(\.id)),
            Set(["encoding", "encoding/utf16le", "le-inline", "encoding/utf16be", "be-inline", "encoding/utf8bom", "bom-cr"])
        )
        XCTAssertTrue(fromRoot.paths(matchingTag: "ignored-archive").isEmpty)
        XCTAssertTrue(fromRoot.paths(matchingTag: "ignored-draft").isEmpty)

        let manualDocs = [
            LeafspanDocument(url: subRootViaAncestorSymlink.appendingPathComponent("Utf16LE.md"), kind: .markdown),
            LeafspanDocument(url: subRootViaAncestorSymlink.appendingPathComponent("Utf16BE.md"), kind: .markdown),
            LeafspanDocument(url: subRootViaAncestorSymlink.appendingPathComponent("Utf8BOM.md"), kind: .markdown),
            LeafspanDocument(url: subRootViaAncestorSymlink.appendingPathComponent("Corrupt.md"), kind: .markdown),
            LeafspanDocument(url: subRootViaAncestorSymlink.appendingPathComponent("Binary.md"), kind: .markdown),
            LeafspanDocument(url: evictedLogicalURL, kind: .markdown),
            LeafspanDocument(url: subRootViaAncestorSymlink.appendingPathComponent("Archive"), kind: .folder, children: [
                LeafspanDocument(url: subRootViaAncestorSymlink.appendingPathComponent("Archive/Old.md"), kind: .markdown)
            ]),
            LeafspanDocument(url: subRootViaAncestorSymlink.appendingPathComponent("Scratch.draft.md"), kind: .markdown)
        ]
        let fromDocs = LeafspanTagIndex.build(from: manualDocs, root: subRootViaAncestorSymlink)
        XCTAssertEqual(fromDocs.documentsByPath.count, 3)
        XCTAssertEqual(
            Set(fromDocs.tags.map(\.id)),
            Set(["encoding", "encoding/utf16le", "le-inline", "encoding/utf16be", "be-inline", "encoding/utf8bom", "bom-cr"])
        )
        XCTAssertTrue(fromDocs.paths(matchingTag: "ignored-archive").isEmpty)
        XCTAssertTrue(fromDocs.paths(matchingTag: "ignored-draft").isEmpty)
    }

    func testIsolatesWikiLinksAndEscapedBackticksFromInlineTags() {
        let markdown = """
        Jump to [[#Introduction]] or ![[#Overview]] or [[Project #draft|Alias]] and [[Note \\#not-tag]].
        Escaped backticks \\`foo\\` #real-after-escaped and escaped tag \\#escaped-tag.
        Mixed [[Valid]]#adjacent-not-tag and [[Ref]] #real-after-wikilink.
        """

        let meta = LeafspanTagAndFrontmatterParser.parse(markdown: markdown)
        XCTAssertEqual(meta.inlineTags, ["real-after-escaped", "real-after-wikilink"])
    }

    func testIsMetadataQueryDistinguishesTagsAndFrontmatterFiltersFromNoteTitles() {
        XCTAssertTrue(LeafspanTagIndex.isMetadataQuery("#nonexistent"))
        XCTAssertTrue(LeafspanTagIndex.isMetadataQuery("  #work/q4  "))
        XCTAssertTrue(LeafspanTagIndex.isMetadataQuery("status:draft"))
        XCTAssertTrue(LeafspanTagIndex.isMetadataQuery("author:greyson"))

        XCTAssertFalse(LeafspanTagIndex.isMetadataQuery(""))
        XCTAssertFalse(LeafspanTagIndex.isMetadataQuery("   "))
        XCTAssertFalse(LeafspanTagIndex.isMetadataQuery("#"))
        XCTAssertFalse(LeafspanTagIndex.isMetadataQuery("#   "))
        XCTAssertFalse(LeafspanTagIndex.isMetadataQuery("Reading Plan"))
        XCTAssertFalse(LeafspanTagIndex.isMetadataQuery("2026-12-28 Daily Note"))
    }
}
