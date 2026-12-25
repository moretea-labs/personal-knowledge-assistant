import XCTest
@testable import LeafspanShared

final class WorkspaceIndexParserBoundaryTests: XCTestCase {
    // MARK: - Document Kind Resolution

    func testIndexedDocumentKindFromPathExtension() {
        XCTAssertEqual(LeafspanIndexedDocumentKind.from(pathExtension: "md"), .markdown)
        XCTAssertEqual(LeafspanIndexedDocumentKind.from(pathExtension: "MD"), .markdown)
        XCTAssertEqual(LeafspanIndexedDocumentKind.from(pathExtension: "markdown"), .markdown)
        XCTAssertEqual(LeafspanIndexedDocumentKind.from(pathExtension: "Markdown"), .markdown)
        XCTAssertEqual(LeafspanIndexedDocumentKind.from(pathExtension: "leafnote"), .leafnote)
        XCTAssertEqual(LeafspanIndexedDocumentKind.from(pathExtension: "LEAFNOTE"), .leafnote)
        XCTAssertEqual(LeafspanIndexedDocumentKind.from(pathExtension: "pdf"), .pdf)
        XCTAssertEqual(LeafspanIndexedDocumentKind.from(pathExtension: "PDF"), .pdf)
        XCTAssertEqual(LeafspanIndexedDocumentKind.from(pathExtension: "txt"), .other)
        XCTAssertEqual(LeafspanIndexedDocumentKind.from(pathExtension: ""), .other)
    }

    // MARK: - Heading Slug Normalization

    func testHeadingSlugNormalizesPunctuationWhitespaceAndCJK() {
        XCTAssertEqual(
            LeafspanWorkspaceIndexParser.headingSlug("  Hello, World! (v1.5)  "),
            "hello-world-v15"
        )
        XCTAssertEqual(
            LeafspanWorkspaceIndexParser.headingSlug("foo___bar---baz   qux"),
            "foo-bar-baz-qux"
        )
        XCTAssertEqual(
            LeafspanWorkspaceIndexParser.headingSlug("---Leading and Trailing---"),
            "leading-and-trailing"
        )
        XCTAssertEqual(
            LeafspanWorkspaceIndexParser.headingSlug("中文 标题_测试"),
            "中文-标题-测试"
        )
        XCTAssertEqual(LeafspanWorkspaceIndexParser.headingSlug("!!! ???"), "")
        XCTAssertEqual(LeafspanWorkspaceIndexParser.headingSlug("   "), "")
    }

    // MARK: - Markdown Frontmatter & Title Precedence

    func testParseMarkdownStripsBOMAndNormalizesCRLFForFrontmatterTitle() {
        let raw = "\u{FEFF}---\r\ntitle: \"Quoted Title\" # trailing comment\r\n---\r\n# Ignored H1\r\nBody"
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.title, "Quoted Title")
        XCTAssertEqual(parsed.headings.count, 1)
        XCTAssertEqual(parsed.headings.first?.text, "Ignored H1")
        XCTAssertEqual(parsed.headings.first?.lineNumber, 4)
        XCTAssertFalse(parsed.searchableText.contains("\r"))
        XCTAssertFalse(parsed.searchableText.hasPrefix("\u{FEFF}"))
    }

    func testParseMarkdownFrontmatterSingleQuotedAndEllipsisCloser() {
        let raw = """
        ---
        title: 'Single Quoted # Not Comment'
        ...
        # Body Heading
        """
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.title, "Single Quoted # Not Comment")
        XCTAssertEqual(parsed.headings.map(\.lineNumber), [4])
    }

    func testParseMarkdownFrontmatterUnquotedStripsInlineCommentAndIgnoresUnclosed() {
        let closed = """
        ---
        title: Plain Title # inline comment
        ---
        """
        XCTAssertEqual(
            LeafspanWorkspaceIndexParser.parseMarkdown(closed, fallbackTitle: "Fallback").title,
            "Plain Title"
        )

        let unclosed = """
        ---
        title: Should Not Apply
        # Fallback H1
        """
        let parsedUnclosed = LeafspanWorkspaceIndexParser.parseMarkdown(unclosed, fallbackTitle: "Fallback")
        XCTAssertEqual(parsedUnclosed.title, "Fallback H1")
        XCTAssertEqual(parsedUnclosed.headings.count, 1)
    }

    func testParseMarkdownIgnoresIndentedTitleInFrontmatter() {
        let raw = """
        ---
        meta:
          title: Nested Title
        ---
        Body without heading
        """
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "FallbackName")
        XCTAssertEqual(parsed.title, "FallbackName")
    }

    // MARK: - Headings & Code Fences

    func testParseMarkdownHeadingLevelsAndATXClosingHashes() {
        let raw = """
        # H1
        ## Heading Two ##
        ### C#
        ###### Level Six
        ####### Not A Heading
        #NoSpace
        ## ###
        """
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.headings.map(\.level), [1, 2, 3, 6])
        XCTAssertEqual(parsed.headings.map(\.text), ["H1", "Heading Two", "C#", "Level Six"])
        XCTAssertEqual(parsed.headings.map(\.lineNumber), [1, 2, 3, 4])
    }

    func testParseMarkdownSkipsHeadingsAndLinksInsideFencedCodeBlocks() {
        let raw = """
        # Real Title
        ```markdown
        # Fake Heading
        [[InsideBackticks]]
        [link](inside.md)
        ```
        ~~~text
        ## Also Fake
        [[InsideTildes]]
        ~~~
        [[AfterFence]]
        """
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.headings.map(\.text), ["Real Title"])
        XCTAssertEqual(parsed.outgoingLinks.map(\.targetPathComponent), ["AfterFence"])
        XCTAssertEqual(parsed.outgoingLinks.first?.lineNumber, 11)
    }

    func testParseMarkdownUnclosedFenceSkipsRemainingLines() {
        let raw = """
        [[Before]]
        ```
        # Hidden Heading
        [[Hidden]]
        """
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        XCTAssertTrue(parsed.headings.isEmpty)
        XCTAssertEqual(parsed.outgoingLinks.map(\.targetPathComponent), ["Before"])
    }

    // MARK: - Inline Code Spans & Escaping

    func testStripInlineCodeSpansAndEscapedLinks() {
        let raw = """
        Use `[[InSingleCode]]` and ``[[InDoubleCode]]`` and \\[[Escaped]] and \\`[[AfterEscapedBacktick]]`
        Also `unclosed [[StillVisible]]
        """
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        XCTAssertEqual(
            parsed.outgoingLinks.map(\.targetPathComponent),
            ["AfterEscapedBacktick", "StillVisible"]
        )
    }

    func testStripInlineCodeSpansDirectHelper() {
        XCTAssertEqual(
            LeafspanWorkspaceIndexParser.stripInlineCodeSpans("a `b` c ``d `e` f`` g"),
            "a   c   g"
        )
        XCTAssertEqual(
            LeafspanWorkspaceIndexParser.stripInlineCodeSpans("plain text"),
            "plain text"
        )
    }

    // MARK: - WikiLinks & Markdown Links

    func testParseMarkdownWikiLinkEdgeCases() {
        let raw = """
        [[Simple]] [[Target#Section|Alias]] ![[]] ![[Embed.png]] [[]] [[#LocalOnly]]
        """
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.outgoingLinks.count, 2)
        XCTAssertEqual(parsed.outgoingLinks[0].targetPathComponent, "Simple")
        XCTAssertNil(parsed.outgoingLinks[0].headingAnchor)
        XCTAssertNil(parsed.outgoingLinks[0].displayLabel)
        XCTAssertEqual(parsed.outgoingLinks[0].sourceKind, .wikilink)

        XCTAssertEqual(parsed.outgoingLinks[1].targetPathComponent, "Target")
        XCTAssertEqual(parsed.outgoingLinks[1].headingAnchor, "Section")
        XCTAssertEqual(parsed.outgoingLinks[1].displayLabel, "Alias")
    }

    func testParseMarkdownLinkDestinationsAndSchemes() {
        let raw = """
        [Space](<dir/my note.md>)
        [Title](note.md "Hover Title")
        [Percent](C%23%20Notes.md#Generics)
        [Parens](dir/(1)/page.md)
        [Nested [tag]](nested.md)
        ![Image](pic.png)
        [SameFile](#intro)
        [HTTP](http://example.com)
        [HTTPS](https://example.com)
        [Mail](mailto:a@b.com)
        [Tel](tel:+123)
        [File](file:///tmp/a.md)
        [Data](data:text/plain,hi)
        [JS](javascript:void(0))
        [About](about:blank)
        """
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        let targets = parsed.outgoingLinks.map(\.targetPathComponent)
        XCTAssertEqual(
            targets,
            ["dir/my note.md", "note.md", "C# Notes.md", "dir/(1)/page.md", "nested.md"]
        )
        XCTAssertEqual(parsed.outgoingLinks[2].headingAnchor, "Generics")
        XCTAssertEqual(parsed.outgoingLinks[4].displayLabel, "Nested [tag]")
        XCTAssertTrue(parsed.outgoingLinks.allSatisfy { $0.sourceKind == .markdownLink })
    }

    func testParseMarkdownCapsContextSnippetAt160Characters() {
        let prefix = String(repeating: "a", count: 200)
        let raw = "\(prefix) [[TargetNote]]"
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.outgoingLinks.count, 1)
        XCTAssertEqual(parsed.outgoingLinks[0].contextSnippet.count, 160)
    }

    // MARK: - UTF-8 Prefix Bounding

    func testParseMarkdownBoundsSearchableTextWithoutSplittingUTF8() {
        let raw = "😀😀😀😀" // 4 emoji * 4 UTF-8 bytes = 16 bytes
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(
            raw,
            fallbackTitle: "Emoji",
            maxSearchableBytes: 10
        )
        XCTAssertEqual(parsed.searchableText, "😀😀")
        XCTAssertEqual(parsed.searchableText.utf8.count, 8)
    }

    // MARK: - Leafnote Parsing

    func testParseLeafnoteExtractsNodeAndOCRLinksWithVirtualLineNumbers() {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layerID = LeafspanInkLayerID(rawValue: "layer-1")
        let pageSize = LeafspanInkCanvasSize(width: 840, height: 1188)
        var desc = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: .init(canvasSize: pageSize))],
            layers: [LeafspanInkLayerDescriptor(id: layerID, pageID: pageID)]
        )
        desc.nodes = [
            LeafspanCanvasNode(id: "n1", pageID: pageID, shape: .rectangle, title: "See [[ArchNote]]", x: 0, y: 0),
            LeafspanCanvasNode(id: "n2", pageID: pageID, shape: .text, title: "   \n  ", x: 0, y: 0)
        ]
        desc.recognizedTextByPage = [
            "p2": "OCR ref [Spec](spec.md#v1)",
            "p1": "First line\nSecond [[DailyLog|Today]]",
            "p3": "   "
        ]

        let parsed = LeafspanWorkspaceIndexParser.parseLeafnote(
            descriptor: desc,
            fallbackTitle: "Sketch Title",
            maxSearchableBytes: 1024
        )
        XCTAssertEqual(parsed.title, "Sketch Title")
        XCTAssertTrue(parsed.headings.isEmpty)
        XCTAssertEqual(parsed.outgoingLinks.count, 3)
        XCTAssertTrue(parsed.outgoingLinks.allSatisfy { $0.sourceKind == .leafnoteReference })

        // Node n1 -> line 1, p1 line 1 -> line 2, p1 line 2 -> line 3, p2 line 1 -> line 4
        XCTAssertEqual(parsed.outgoingLinks[0].targetPathComponent, "ArchNote")
        XCTAssertEqual(parsed.outgoingLinks[0].lineNumber, 1)
        XCTAssertEqual(parsed.outgoingLinks[1].targetPathComponent, "DailyLog")
        XCTAssertEqual(parsed.outgoingLinks[1].displayLabel, "Today")
        XCTAssertEqual(parsed.outgoingLinks[1].lineNumber, 3)
        XCTAssertEqual(parsed.outgoingLinks[2].targetPathComponent, "spec.md")
        XCTAssertEqual(parsed.outgoingLinks[2].headingAnchor, "v1")
        XCTAssertEqual(parsed.outgoingLinks[2].lineNumber, 4)

        XCTAssertTrue(parsed.searchableText.contains("See [[ArchNote]]"))
        XCTAssertTrue(parsed.searchableText.contains("First line"))
        XCTAssertTrue(parsed.searchableText.contains("OCR ref [Spec](spec.md#v1)"))
    }

    // MARK: - Expanded Boundary Cases

    func testIsEscapedAndEvenOddBackslashes() {
        let plain = "[[a]]"
        XCTAssertFalse(LeafspanWorkspaceIndexParser.isEscaped(in: plain, at: plain.startIndex))

        let one = "\\[[a]]"
        let oneIdx = one.firstIndex(of: "[")!
        XCTAssertTrue(LeafspanWorkspaceIndexParser.isEscaped(in: one, at: oneIdx))

        let two = "\\\\[[a]]"
        let twoIdx = two.firstIndex(of: "[")!
        XCTAssertFalse(LeafspanWorkspaceIndexParser.isEscaped(in: two, at: twoIdx))

        let three = "\\\\\\[[a]]"
        let threeIdx = three.firstIndex(of: "[")!
        XCTAssertTrue(LeafspanWorkspaceIndexParser.isEscaped(in: three, at: threeIdx))

        let markdown = "\\\\[[Even]] \\\\\\[[Triple]]"
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(markdown, fallbackTitle: "Esc")
        XCTAssertEqual(parsed.outgoingLinks.map(\.targetPathComponent), ["Even"])
    }

    func testFrontmatterTitleCaseInsensitiveLastWinsAndLimit202() {
        let multiTitle = """
        ---
        Title: First
        title: Second
        title: ""
        ---
        # H1
        """
        XCTAssertEqual(
            LeafspanWorkspaceIndexParser.parseMarkdown(multiTitle, fallbackTitle: "Fallback").title,
            "Second"
        )

        let hashNoSpace = """
        ---
        title: C# Notes
        ---
        """
        XCTAssertEqual(
            LeafspanWorkspaceIndexParser.parseMarkdown(hashNoSpace, fallbackTitle: "Fallback").title,
            "C# Notes"
        )

        let trailingNonComment = """
        ---
        title: "Hello" extra
        ---
        """
        XCTAssertEqual(
            LeafspanWorkspaceIndexParser.parseMarkdown(trailingNonComment, fallbackTitle: "Fallback").title,
            "\"Hello\" extra"
        )

        let filler = (0..<202).map { "key_\($0): val" }.joined(separator: "\n")
        let overLimit = "---\ntitle: TooFar\n\(filler)\n---\n# Body H1"
        let parsedOver = LeafspanWorkspaceIndexParser.parseMarkdown(overLimit, fallbackTitle: "Fallback")
        XCTAssertEqual(parsedOver.title, "Body H1")
    }

    func testCodeFenceLengthMismatchDoesNotCloseEarly() {
        let raw = """
        ````markdown
        # Fake Heading
        ```
        [[StillInside]]
        ````
        [[Outside]]
        """
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        XCTAssertTrue(parsed.headings.isEmpty)
        XCTAssertEqual(parsed.outgoingLinks.map(\.targetPathComponent), ["Outside"])
    }

    func testWikiLinkUnclosedAndEmptyTargetWithAlias() {
        let raw = "[[|Alias]] [[   ]] \\[[Escaped]] [[After]] [[Unclosed"
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.outgoingLinks.map(\.targetPathComponent), ["After"])
    }

    func testMarkdownLinkEdgeCasesEmptyLabelUnclosedAngleAndEscapedDelimiters() {
        let raw = """
        [](empty-label.md)
        [UnclosedAngle](<dir/note.md)
        [Escaped \\] Label](dir/escaped\\)path.md)
        [TrailingHash](doc.md#)
        [EncodedAnchor](doc.md#My%20Heading)
        [UnclosedParen](doc.md
        [UpperScheme](HTTPS://example.com)
        [MailMixed](MailTo:a@b.com)
        """
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(raw, fallbackTitle: "Fallback")
        XCTAssertEqual(
            parsed.outgoingLinks.map(\.targetPathComponent),
            ["empty-label.md", "dir/escaped\\)path.md", "doc.md", "doc.md"]
        )
        XCTAssertNil(parsed.outgoingLinks[0].displayLabel)
        XCTAssertEqual(parsed.outgoingLinks[1].displayLabel, "Escaped \\] Label")
        XCTAssertNil(parsed.outgoingLinks[2].headingAnchor)
        XCTAssertEqual(parsed.outgoingLinks[3].headingAnchor, "My Heading")
    }

    func testParseMarkdownEmptyAndZeroSearchableBytes() {
        let empty = LeafspanWorkspaceIndexParser.parseMarkdown("", fallbackTitle: "Empty")
        XCTAssertEqual(empty.title, "Empty")
        XCTAssertTrue(empty.headings.isEmpty)
        XCTAssertTrue(empty.outgoingLinks.isEmpty)
        XCTAssertEqual(empty.searchableText, "")

        let zeroBytes = LeafspanWorkspaceIndexParser.parseMarkdown(
            "Hello world",
            fallbackTitle: "X",
            maxSearchableBytes: 0
        )
        XCTAssertEqual(zeroBytes.searchableText, "")

        let subBeforeH1 = LeafspanWorkspaceIndexParser.parseMarkdown(
            "   ## Sub\n# Main",
            fallbackTitle: "Fallback"
        )
        XCTAssertEqual(subBeforeH1.title, "Main")
        XCTAssertEqual(subBeforeH1.headings.count, 2)
    }

    func testParseLeafnoteEmptySortedKeysAndUTF8Truncation() {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layerID = LeafspanInkLayerID(rawValue: "layer-1")
        let pageSize = LeafspanInkCanvasSize(width: 840, height: 1188)
        var desc = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: .init(canvasSize: pageSize))],
            layers: [LeafspanInkLayerDescriptor(id: layerID, pageID: pageID)]
        )
        let emptyParsed = LeafspanWorkspaceIndexParser.parseLeafnote(
            descriptor: desc,
            fallbackTitle: "Blank"
        )
        XCTAssertEqual(emptyParsed.title, "Blank")
        XCTAssertTrue(emptyParsed.outgoingLinks.isEmpty)
        XCTAssertEqual(emptyParsed.searchableText, "")

        desc.recognizedTextByPage = [
            "p2": "😀😀",
            "p10": "[[First]]"
        ]
        let parsed = LeafspanWorkspaceIndexParser.parseLeafnote(
            descriptor: desc,
            fallbackTitle: "Order",
            maxSearchableBytes: 15
        )
        // Lexicographical sort puts "p10" (line 1) before "p2" (line 2).
        XCTAssertEqual(parsed.outgoingLinks.map(\.targetPathComponent), ["First"])
        XCTAssertEqual(parsed.outgoingLinks.first?.lineNumber, 1)
        // "[[First]]\n" is 10 bytes, leaving 5 bytes -> only one 4-byte emoji fits.
        XCTAssertEqual(parsed.searchableText, "[[First]]\n😀")
        XCTAssertEqual(parsed.searchableText.utf8.count, 14)
    }

    func testParseLeafnoteOCRTextSplitsCRLFAndCRLinesForVirtualLineNumbers() {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let layerID = LeafspanInkLayerID(rawValue: "layer-1")
        let pageSize = LeafspanInkCanvasSize(width: 840, height: 1188)
        var desc = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: pageID, coordinateSpace: .init(canvasSize: pageSize))],
            layers: [LeafspanInkLayerDescriptor(id: layerID, pageID: pageID)]
        )
        desc.recognizedTextByPage = [
            "p1": "First line\r\nSecond [[TargetA]]\rThird [[TargetB]]"
        ]
        let parsed = LeafspanWorkspaceIndexParser.parseLeafnote(
            descriptor: desc,
            fallbackTitle: "CRLF OCR"
        )
        XCTAssertEqual(parsed.outgoingLinks.map(\.targetPathComponent), ["TargetA", "TargetB"])
        XCTAssertEqual(parsed.outgoingLinks.map(\.lineNumber), [2, 3])
    }
}
