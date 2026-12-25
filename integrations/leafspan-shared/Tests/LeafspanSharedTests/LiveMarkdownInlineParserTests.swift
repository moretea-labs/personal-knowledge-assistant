@testable import LeafspanShared
import XCTest

final class LiveMarkdownInlineParserTests: XCTestCase {
    private func substring(_ text: String, _ range: NSRange, origin: Int = 0) -> String {
        let shifted = NSRange(location: range.location - origin, length: range.length)
        return (text as NSString).substring(with: shifted)
    }

    func testInlineCodeSingleMultiBacktickAndEscapes() {
        let line = #"Use `code`, ``a `b` c``, \`literal\`, and `unclosed"#
        let spans = LiveMarkdownInlineParser.parse(in: line, lineOrigin: 100, prefixLength: 0)
        let codeSpans = spans.compactMap { span -> (String, String, String)? in
            guard case .inlineCode(let content, let lead, let trail) = span else { return nil }
            return (
                substring(line, lead, origin: 100),
                substring(line, content, origin: 100),
                substring(line, trail, origin: 100)
            )
        }
        XCTAssertEqual(codeSpans.count, 2)
        XCTAssertEqual(codeSpans[0].0, "`")
        XCTAssertEqual(codeSpans[0].1, "code")
        XCTAssertEqual(codeSpans[0].2, "`")
        XCTAssertEqual(codeSpans[1].0, "``")
        XCTAssertEqual(codeSpans[1].1, "a `b` c")
        XCTAssertEqual(codeSpans[1].2, "``")
    }

    func testLeafnoteEmbedsWithFragmentCaptionAndFilenameHash() {
        let line = "![[diagram.leafnote#node-2 | Architecture]] ![[my#sketch.leafnote]] ![[not-leaf.png]]"
        let spans = LiveMarkdownInlineParser.parse(in: line, lineOrigin: 0, prefixLength: 0)
        let embeds = spans.compactMap { span -> (String, String)? in
            guard case .image(let alt, let path, _, _) = span else { return nil }
            return (substring(line, alt), path)
        }
        XCTAssertEqual(embeds.count, 2)
        XCTAssertEqual(embeds[0].0, "Architecture")
        XCTAssertEqual(embeds[0].1, "diagram.leafnote#node-2")
        XCTAssertEqual(embeds[1].0, "my#sketch.leafnote")
        XCTAssertEqual(embeds[1].1, "my#sketch.leafnote")
    }

    func testSplitPathAndFragmentEdgeCases() {
        let withFragment = LiveMarkdownInlineParser.splitPathAndFragment("board.leafnote#frame-1")
        XCTAssertEqual(withFragment.0, "board.leafnote")
        XCTAssertEqual(withFragment.1, "frame-1")

        let hashInName = LiveMarkdownInlineParser.splitPathAndFragment("v1#final.leafnote")
        XCTAssertEqual(hashInName.0, "v1#final.leafnote")
        XCTAssertNil(hashInName.1)

        let trailingHash = LiveMarkdownInlineParser.splitPathAndFragment("board.leafnote#")
        XCTAssertEqual(trailingHash.0, "board.leafnote")
        XCTAssertNil(trailingHash.1)
    }

    func testMarkdownLinksImagesAndOptionalTitles() {
        let line = #"See [Swift [doc]](https://en.wikipedia.org/wiki/Swift_(programming_language) "Title") and [spaced](<https://example.com/a b>) and ![alt](img.png 'Cap')"#
        let spans = LiveMarkdownInlineParser.parse(in: line, lineOrigin: 0, prefixLength: 0)

        let links = spans.compactMap { span -> (String, String)? in
            guard case .link(let label, let url, _, _) = span else { return nil }
            return (substring(line, label), url)
        }
        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(links[0].0, "Swift [doc]")
        XCTAssertEqual(links[0].1, "https://en.wikipedia.org/wiki/Swift_(programming_language)")
        XCTAssertEqual(links[1].0, "spaced")
        XCTAssertEqual(links[1].1, "https://example.com/a b")

        let images = spans.compactMap { span -> (String, String)? in
            guard case .image(let alt, let path, _, _) = span else { return nil }
            return (substring(line, alt), path)
        }
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(images[0].0, "alt")
        XCTAssertEqual(images[0].1, "img.png")
    }

    func testReferenceAndShortcutLinksRespectCaseAndDefinitions() {
        let line = "Visit [Docs][Main Ref], [API], and [Missing][nope]."
        let defs = ["main ref": "https://docs.example.com", "api": "https://api.example.com"]
        let spans = LiveMarkdownInlineParser.parse(in: line, lineOrigin: 0, prefixLength: 0, referenceDefinitions: defs)
        let links = spans.compactMap { span -> (String, String)? in
            guard case .link(let label, let url, _, _) = span else { return nil }
            return (substring(line, label), url)
        }
        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(links[0].0, "Docs")
        XCTAssertEqual(links[0].1, "https://docs.example.com")
        XCTAssertEqual(links[1].0, "API")
        XCTAssertEqual(links[1].1, "https://api.example.com")
    }

    func testWikiLinksHandleEscapedBangAndEscapedPipe() {
        let line = #"Normal [[Daily|Today]], escaped bang \![[KeepMe]], real embed ![[Skip.leafnote]], escaped pipe [[A\|B]]"#
        let spans = LiveMarkdownInlineParser.parse(in: line, lineOrigin: 0, prefixLength: 0)
        let wikis = spans.compactMap { span -> (String, String)? in
            guard case .wikiLink(let label, let target, _, _) = span else { return nil }
            return (substring(line, label), target)
        }
        XCTAssertEqual(wikis.count, 2)
        XCTAssertEqual(wikis[0].0, "Today")
        XCTAssertEqual(wikis[0].1, "Daily")
        XCTAssertEqual(wikis[1].0, "KeepMe")
        XCTAssertEqual(wikis[1].1, "KeepMe")
    }

    func testAutolinksFootnotesAndInlineMath() {
        let line = #"Check <https://leafspan.app> and <mailto:hi@example.com>[^1] with $a + b$ and \$ignored$ and $5$2."#
        let spans = LiveMarkdownInlineParser.parse(in: line, lineOrigin: 0, prefixLength: 0)

        let links = spans.compactMap { span -> String? in
            guard case .link(_, let url, _, _) = span else { return nil }
            return url
        }
        XCTAssertEqual(Set(links), ["https://leafspan.app", "mailto:hi@example.com"])

        let footnotes = spans.compactMap { span -> String? in
            guard case .footnoteReference(let label, _, _) = span else { return nil }
            return substring(line, label)
        }
        XCTAssertEqual(footnotes, ["1"])

        let math = spans.compactMap { span -> String? in
            guard case .inlineMath(let content, _, _) = span else { return nil }
            return substring(line, content)
        }
        XCTAssertEqual(math, ["a + b"])
    }

    func testEmphasisRulesAndProtectedBoundaries() {
        let line = "## ***both*** **bold** __ubold__ ~~strike~~ ==mark== *ital* snake_case_word [in **link**](https://example.com)"
        let spans = LiveMarkdownInlineParser.parse(in: line, lineOrigin: 0, prefixLength: 3)

        var labels: [String] = []
        for span in spans {
            switch span {
            case .boldItalic(let c, _, _): labels.append("bi:\(substring(line, c))")
            case .bold(let c, _, _): labels.append("b:\(substring(line, c))")
            case .strikethrough(let c, _, _): labels.append("s:\(substring(line, c))")
            case .highlight(let c, _, _): labels.append("h:\(substring(line, c))")
            case .italic(let c, _, _): labels.append("i:\(substring(line, c))")
            default: break
            }
        }
        XCTAssertTrue(labels.contains("bi:both"))
        XCTAssertTrue(labels.contains("b:bold"))
        XCTAssertTrue(labels.contains("b:ubold"))
        XCTAssertTrue(labels.contains("s:strike"))
        XCTAssertTrue(labels.contains("h:mark"))
        XCTAssertTrue(labels.contains("i:ital"))
        XCTAssertTrue(labels.contains("b:link"))
        XCTAssertFalse(labels.contains("i:case"))
    }
}
