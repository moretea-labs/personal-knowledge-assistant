import Foundation
import Testing
@testable import LeafspanShared

@Suite("Search and Markdown Presentation")
struct SearchAndMarkdownPresentationTests {
    private func makeHit(
        documentId: String,
        chunkId: String? = nil,
        title: String = "Note",
        uri: String = "/vault/note.md",
        snippet: String? = nil,
        headingPath: String? = nil
    ) -> LeafspanSearchHit {
        LeafspanSearchHit(
            documentId: documentId,
            chunkId: chunkId,
            title: title,
            uri: uri,
            sourceType: "local",
            snippet: snippet,
            score: 1.0,
            headingPath: headingPath
        )
    }

    @Test("Groups search hits by documentId and URI while preserving order")
    func groupsSearchHitsByDocumentIdAndURI() {
        let h1 = makeHit(documentId: "doc-1", chunkId: "c1", uri: "/vault/a.md", snippet: "first")
        let h2 = makeHit(documentId: "doc-2", chunkId: "c2", uri: "/vault/b.md", snippet: "second")
        let h3 = makeHit(documentId: "doc-1", chunkId: "c3", uri: "/vault/a.md", snippet: "third")
        let h4 = makeHit(documentId: "doc-1", chunkId: "c4", uri: "/vault/other.md", snippet: "fourth")

        let groups = LeafspanSearchResultGroup.group([h1, h2, h3, h4])

        #expect(groups.count == 3)
        #expect(groups[0].id == "doc-1|/vault/a.md")
        #expect(groups[0].hits == [h1, h3])
        #expect(groups[0].primary == h1)
        #expect(groups[1].id == "doc-2|/vault/b.md")
        #expect(groups[1].hits == [h2])
        #expect(groups[2].id == "doc-1|/vault/other.md")
        #expect(groups[2].hits == [h4])
    }

    @Test("Highlights case- and diacritic-insensitive matches and leaves non-matches intact")
    func highlightsCaseAndDiacriticInsensitiveMatches() {
        #expect(
            LeafspanMatchHighlighter.pieces(in: "Hello World", query: "   ")
                == [LeafspanHighlightedPiece(text: "Hello World", matched: false)]
        )

        #expect(
            LeafspanMatchHighlighter.pieces(in: "No match here", query: "xyz")
                == [LeafspanHighlightedPiece(text: "No match here", matched: false)]
        )

        let pieces = LeafspanMatchHighlighter.pieces(
            in: "Café latte and cafe au lait",
            query: "CAFE"
        )
        #expect(
            pieces == [
                LeafspanHighlightedPiece(text: "Café", matched: true),
                LeafspanHighlightedPiece(text: " latte and ", matched: false),
                LeafspanHighlightedPiece(text: "cafe", matched: true),
                LeafspanHighlightedPiece(text: " au lait", matched: false),
            ]
        )
    }

    @Test("Splits markdown sections ignoring frontmatter and fenced code headings while handling BOM")
    func splitsMarkdownSectionsIgnoringFrontmatterAndCode() {
        let md = """
        \u{FEFF}---
        title: Study
        ---
        # Intro
        Opening text
        ```markdown
        ## Not A Heading
        ```
        ## Details
        Body text
        """

        let sections = LeafspanMarkdownSection.sections(in: md)
        #expect(sections.count == 3)
        #expect(sections[0].heading == nil)
        #expect(sections[0].markdown.contains("title: Study"))
        #expect(sections[1].heading == "Intro")
        #expect(sections[1].markdown.contains("## Not A Heading"))
        #expect(sections[2].heading == "Details")
        #expect(sections[2].markdown.contains("Body text"))

        let bomStart = "\u{FEFF}# Root\nLine"
        let bomSections = LeafspanMarkdownSection.sections(in: bomStart)
        #expect(bomSections.count == 1)
        #expect(bomSections[0].heading == "Root")

        let cancelled = LeafspanMarkdownSection.sections(in: md, isCancelled: { true })
        #expect(cancelled.isEmpty)
    }

    @Test("Respects supplied codeLines mask when splitting markdown sections")
    func respectsSuppliedCodeLinesMask() {
        let md = "# First\n## Second\nText"
        let sections = LeafspanMarkdownSection.sections(
            in: md,
            codeLines: [false, true, false]
        )
        #expect(sections.count == 1)
        #expect(sections[0].heading == "First")
        #expect(sections[0].markdown.contains("## Second"))
    }

    @Test("Resolves targetIndex with heading scope, snippet disambiguation, fallback, and stale nil")
    func resolvesTargetIndexAcrossHeadingAndFallbackRules() {
        let sections = [
            LeafspanMarkdownSection(id: 0, heading: "Overview Notes", markdown: "Summary item"),
            LeafspanMarkdownSection(id: 1, heading: "Overview", markdown: "Exact heading alpha"),
            LeafspanMarkdownSection(id: 2, heading: nil, markdown: "Continuation beta", isContinuation: true),
            LeafspanMarkdownSection(id: 3, heading: "Appendix", markdown: "Unique appendix needle"),
        ]

        // Exact heading match wins over earlier substring match ("Overview Notes")
        #expect(
            LeafspanMarkdownSection.targetIndex(
                in: sections,
                headingPath: "Doc > Overview",
                snippet: "Continuation beta",
                query: "Overview"
            ) == 2
        )

        // Heading match with stale snippet/query falls back to the heading section itself
        #expect(
            LeafspanMarkdownSection.targetIndex(
                in: sections,
                headingPath: "Doc > Overview",
                snippet: "missing snippet",
                query: "missing query"
            ) == 1
        )

        // Stale heading falls back to snippet match
        #expect(
            LeafspanMarkdownSection.targetIndex(
                in: sections,
                headingPath: "Old Heading",
                snippet: "Unique appendix needle",
                query: "Summary"
            ) == 3
        )

        // Stale heading and missing snippet falls back to query match
        #expect(
            LeafspanMarkdownSection.targetIndex(
                in: sections,
                headingPath: "Old Heading",
                snippet: "gone",
                query: "Summary"
            ) == 0
        )

        // Fully stale provenance returns nil instead of jumping to section 0
        #expect(
            LeafspanMarkdownSection.targetIndex(
                in: sections,
                headingPath: "Removed",
                snippet: "missing",
                query: "nonexistent"
            ) == nil
        )
    }

    @Test("Parses headings, documentTitle, scrollHeadings, UTF-16 offsets, and ATX bounds")
    func parsesMarkdownPresentationAndHeadings() {
        let md = "# Title 😀\n## Section A\n### Deep\n#### Too Deep\n#NoSpace\n#   \n####### Seven\n## Section B"
        let presentation = LeafspanMarkdownParser.presentation(in: md)

        #expect(presentation.documentTitle == "Title 😀")
        #expect(presentation.headings.map(\.title) == ["Title 😀", "Section A", "Deep", "Too Deep", "Section B"])
        #expect(presentation.headings.map(\.level) == [1, 2, 3, 4, 2])
        #expect(presentation.headings[0].utf16Offset == 0)
        // "# Title 😀" is 10 UTF-16 code units + "\n" (1) = 11
        #expect(presentation.headings[1].utf16Offset == 11)
        #expect(presentation.scrollHeadings.map(\.title) == ["Section A", "Deep", "Section B"])

        #expect(LeafspanMarkdownParser.heading(in: "#NotAHeading") == nil)
        #expect(LeafspanMarkdownParser.heading(in: "###   ") == nil)
        #expect(LeafspanMarkdownParser.heading(in: "####### TooMany") == nil)
        let parsed = LeafspanMarkdownParser.heading(in: "###### Level Six  ")
        #expect(parsed?.level == 6)
        #expect(parsed?.title == "Level Six")
    }
}
