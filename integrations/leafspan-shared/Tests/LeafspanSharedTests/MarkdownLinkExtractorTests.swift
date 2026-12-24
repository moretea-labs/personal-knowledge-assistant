import Foundation
import XCTest
@testable import LeafspanShared

final class MarkdownLinkExtractorTests: XCTestCase {
    private func describe(_ tokens: [LeafspanMarkdownLinkExtractor.Token]) -> [String] {
        tokens.map { token in
            switch token {
            case .wikiLink(let target):
                return "wiki:\(target)"
            case .markdownLink(let label, let destination):
                return "md:\(label)->\(destination)"
            case .webURL(let url, let label):
                if let label {
                    return "web:\(label)->\(url)"
                }
                return "web:\(url)"
            }
        }
    }

    func testIgnoresFrontmatterFencesInlineCodeAndEscapes() {
        let markdown = """
        ---
        title: Spec
        related: [[FrontmatterLink]]
        url: https://ignored-frontmatter.example
        ---

        ```markdown
        [[InsideBacktickFence]]
        [Doc](inside-fence.md)
        https://ignored-fence.example
        ```

        ~~~text
        [[InsideTildeFence]]
        ~~~

        Keep `[[InlineCode]]` and ``[NotLink](a.md)`` and \\[[EscapedWiki]] ignored.
        Real: [[LiveNote]]
        """

        let tokens = LeafspanMarkdownLinkExtractor.tokens(in: markdown)
        XCTAssertEqual(describe(tokens), ["wiki:LiveNote"])
    }

    func testExtractsWikiLinksAliasesEmbedsAndSkipsEmpty() {
        let markdown = "See [[Alpha Note]], [[Folder/Beta|Beta Alias]], ![[Canvas.leafnote]], and [[   ]] or [[]]."

        let tokens = LeafspanMarkdownLinkExtractor.tokens(in: markdown)
        XCTAssertEqual(
            describe(tokens),
            [
                "wiki:Alpha Note",
                "wiki:Folder/Beta",
                "wiki:Canvas.leafnote"
            ]
        )
    }

    func testExtractsMarkdownLinksImagesAngleDestinationsAndNestedImageLinks() {
        let markdown = """
        [Plain](notes/one.md)
        [Spaced](<my folder/two notes.md>)
        [Titled](docs/three.md "Title")
        ![Diagram](images/arch.png)
        [![Badge](images/badge.png)](https://example.com/status)
        [AnchorOnly](#section)
        [Mail](mailto:dev@example.com)
        [Obsidian](obsidian://open?vault=Main)
        [InvalidSpace](path with invalid trailing)
        """

        let tokens = LeafspanMarkdownLinkExtractor.tokens(in: markdown)
        XCTAssertEqual(
            describe(tokens),
            [
                "md:Plain->notes/one.md",
                "md:Spaced->my folder/two notes.md",
                "md:Titled->docs/three.md",
                "md:Diagram->images/arch.png",
                "web:![Badge](images/badge.png)->https://example.com/status",
                "md:Badge->images/badge.png",
                // Nested-label backtrack rescans `](https://...)`, emitting the outer URL again.
                "web:https://example.com/status"
            ]
        )
    }

    func testExtractsAutolinksAndBareWebURLsWithBalancedParensAndBoundaries() {
        let markdown = """
        Auto <https://example.com/docs> and bad <https://example.com/bad url> and <http://a<b.com>.
        Bare (https://en.wikipedia.org/wiki/Swift_(programming_language)) end.
        Prefixed ahttps://ignored.example "https://ignored.example" =http://ignored.example
        """

        let tokens = LeafspanMarkdownLinkExtractor.tokens(in: markdown)
        XCTAssertEqual(
            describe(tokens),
            [
                "web:https://example.com/docs",
                // Malformed angle autolinks fall through to bare URL scanning on `<` boundary.
                "web:https://example.com/bad",
                "web:http://a",
                "web:https://en.wikipedia.org/wiki/Swift_(programming_language)"
            ]
        )
    }

    func testLocalPathAndSchemeHelpers() {
        XCTAssertEqual(
            LeafspanMarkdownLinkExtractor.localPath(fromRawTarget: "  dir%5CSub%20Folder/Note.md#Heading  "),
            "dir/Sub Folder/Note.md"
        )
        XCTAssertNil(LeafspanMarkdownLinkExtractor.localPath(fromRawTarget: "#only-anchor"))
        XCTAssertNil(LeafspanMarkdownLinkExtractor.localPath(fromRawTarget: "   "))

        XCTAssertTrue(LeafspanMarkdownLinkExtractor.isWebScheme("HTTPS://example.com"))
        XCTAssertTrue(LeafspanMarkdownLinkExtractor.isWebScheme("http://example.com"))
        XCTAssertFalse(LeafspanMarkdownLinkExtractor.isWebScheme("mailto:user@example.com"))

        XCTAssertTrue(LeafspanMarkdownLinkExtractor.hasNonWebURIScheme("mailto:user@example.com"))
        XCTAssertTrue(LeafspanMarkdownLinkExtractor.hasNonWebURIScheme("obsidian://open"))
        XCTAssertFalse(LeafspanMarkdownLinkExtractor.hasNonWebURIScheme("https://example.com"))
        XCTAssertFalse(LeafspanMarkdownLinkExtractor.hasNonWebURIScheme("notes/file.md"))
        XCTAssertTrue(LeafspanMarkdownLinkExtractor.hasNonWebURIScheme("folder:name.md"))
        XCTAssertFalse(LeafspanMarkdownLinkExtractor.hasNonWebURIScheme("1folder:name.md"))
        XCTAssertFalse(LeafspanMarkdownLinkExtractor.hasNonWebURIScheme("my folder:name.md"))
    }
}
