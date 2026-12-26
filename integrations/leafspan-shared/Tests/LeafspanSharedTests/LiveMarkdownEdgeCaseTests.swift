import Foundation
import Testing
@testable import LeafspanShared

@Suite("Live Markdown Engine Edge Cases")
struct LiveMarkdownEdgeCaseTests {
    @Test("Extracts UTF-8 BOM frontmatter and trims indented YAML list quotes")
    func extractsBOMFrontmatterAndTrimmedYAMLListTags() {
        let md = "\u{FEFF}---\r\ntitle: Study\r\ntags:\r\n  -   \"swift\"\r\n  -   '笔记'\r\n---\r\n# Heading\r\n"
        let fm = LeafspanLiveMarkdownEngine.extractFrontmatter(in: md)
        #expect(fm != nil)
        #expect(fm?.range.location == 0)
        #expect(fm?.tags == ["swift", "笔记"])
        #expect(fm?.propertyCount == 4)

        let doc = LeafspanLiveMarkdownEngine.parse(md)
        #expect(doc.frontmatter != nil)
        #expect(doc.lines[0].kind == .frontmatter)
        #expect(doc.lines.last(where: { $0.kind == .heading(level: 1) }) != nil)
        #expect(!doc.lines.contains { $0.kind == .horizontalRule })
    }

    @Test("Parses balanced parentheses, angle brackets, escapes, and optional titles in links and images")
    func parsesBalancedParensTitlesAndAngleBracketsInLinksAndImages() {
        let md = """
        See [Swift](https://en.wikipedia.org/wiki/Swift_(programming_language)) and [Doc](<folder/my file (1).md> "Title") and [Esc](https://example.com/f\\(x\\)).
        ![Arch](assets/arch_(v2).png 'Diagram')
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        let ns = md as NSString

        let links = doc.lines[0].inlineSpans.compactMap { span -> (String, String, String)? in
            guard case .link(let label, let url, _, let trail) = span else { return nil }
            return (ns.substring(with: label), url, ns.substring(with: trail))
        }
        #expect(links.count == 3)
        #expect(links[0].0 == "Swift")
        #expect(links[0].1 == "https://en.wikipedia.org/wiki/Swift_(programming_language)")
        #expect(links[0].2 == "](https://en.wikipedia.org/wiki/Swift_(programming_language))")
        #expect(links[1].0 == "Doc")
        #expect(links[1].1 == "folder/my file (1).md")
        #expect(links[1].2 == "](<folder/my file (1).md> \"Title\")")
        #expect(links[2].0 == "Esc")
        #expect(links[2].1 == "https://example.com/f\\(x\\)")

        let images = doc.lines[1].inlineSpans.compactMap { span -> (String, String, String)? in
            guard case .image(let alt, let path, _, let trail) = span else { return nil }
            return (ns.substring(with: alt), path, ns.substring(with: trail))
        }
        #expect(images.count == 1)
        #expect(images[0].0 == "Arch")
        #expect(images[0].1 == "assets/arch_(v2).png")
        #expect(images[0].2 == "](assets/arch_(v2).png 'Diagram')")

        if case .image(let alt, let path) = doc.richBlocks.first?.kind {
            #expect(alt == "Arch")
            #expect(path == "assets/arch_(v2).png")
        } else {
            Issue.record("Expected image rich block with preserved balanced-paren path")
        }
    }

    @Test("Supports inline code inside link/image labels while ignoring links inside code spans")
    func supportsInlineCodeInLinkAndImageLabelsWithoutMatchingInsideCodeSpans() {
        let md = """
        Read [Use `Array` here](https://example.com/Array_(type)) and [Ref `code`][r], not `[fake](url)`.
        ![See `diagram`](img.png)

        [r]: https://example.com/ref
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        let ns = md as NSString

        let line0Links = doc.lines[0].inlineSpans.compactMap { span -> (String, String)? in
            guard case .link(let label, let url, _, _) = span else { return nil }
            return (ns.substring(with: label), url)
        }
        #expect(line0Links.count == 2)
        #expect(line0Links[0].0 == "Use `Array` here")
        #expect(line0Links[0].1 == "https://example.com/Array_(type)")
        #expect(line0Links[1].0 == "Ref `code`")
        #expect(line0Links[1].1 == "https://example.com/ref")

        let line0Code = doc.lines[0].inlineSpans.compactMap { span -> String? in
            guard case .inlineCode(let content, _, _) = span else { return nil }
            return ns.substring(with: content)
        }
        #expect(line0Code == ["Array", "code", "[fake](url)"])

        let line1Spans = doc.lines[1].inlineSpans
        let imageIndex = line1Spans.firstIndex { if case .image = $0 { return true }; return false }
        let codeIndex = line1Spans.firstIndex { if case .inlineCode = $0 { return true }; return false }
        #expect(imageIndex != nil)
        #expect(codeIndex != nil)
        if let imageIndex, let codeIndex {
            #expect(imageIndex < codeIndex)
        }
    }

    @Test("Rejects emphasis straddling link boundaries and handles escaped math backslashes")
    func rejectsStraddlingEmphasisAndHandlesEscapedMath() {
        let md = """
        **bold [link](https://example.com)** and [**inner** link](https://example.com) and *bad [link*](https://example.com)
        Math $a\\\\$ and $a\\$b$ vs \\$5 and $10 and 中文[链接](https://example.com/路径_(1)) 😀
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        let ns = md as NSString

        let bolds = doc.lines[0].inlineSpans.compactMap { span -> String? in
            guard case .bold(let content, _, _) = span else { return nil }
            return ns.substring(with: content)
        }
        #expect(bolds.contains("bold [link](https://example.com)"))
        #expect(bolds.contains("inner"))

        let italics = doc.lines[0].inlineSpans.compactMap { span -> String? in
            guard case .italic(let content, _, _) = span else { return nil }
            return ns.substring(with: content)
        }
        #expect(!italics.contains("bad [link"))

        let math = doc.lines[1].inlineSpans.compactMap { span -> String? in
            guard case .inlineMath(let content, _, _) = span else { return nil }
            return ns.substring(with: content)
        }
        #expect(math == ["a\\\\", "a\\$b"])

        let zhLinks = doc.lines[1].inlineSpans.compactMap { span -> (String, String)? in
            guard case .link(let label, let url, _, _) = span else { return nil }
            return (ns.substring(with: label), url)
        }
        #expect(zhLinks.count == 1)
        #expect(zhLinks[0].0 == "链接")
        #expect(zhLinks[0].1 == "https://example.com/路径_(1)")
    }

    @Test("Handles # and nested brackets in .leafnote embeds, ignores ![[...]] wikilink hijacks, and isolates footnote/escape precedence")
    func handlesLeafnoteEmbedEdgeCasesFootnotesAndEscapedDelimiters() {
        let md = """
        ![[C# Notes.leafnote#page-2|C# [Flow]]]
        Prefix ![[unclosed ![[Recovered.leafnote]]
        \\![[Literal.leafnote]] and ![[diagram.png]] and ![[photo.jpg|Caption]]
        [See [^1]](https://example.com) and real[^2] and [\\^3] and [^4\\]
        Escaped [[Note\\]], \\[[Note]], [r][r\\], [r\\], <https://example.com\\>

        [^2]: Footnote explanation text
        [r]: https://example.com/ref
        """
        let doc = LeafspanLiveMarkdownEngine.parse(md)
        let ns = md as NSString

        #expect(doc.richBlocks.count == 2)
        if case .leafnoteEmbed(let path, let pageIndex, let caption) = doc.richBlocks[0].kind {
            #expect(path == "C# Notes.leafnote")
            #expect(pageIndex == 1)
            #expect(caption == "C# [Flow]")
        } else {
            Issue.record("Expected C# Notes.leafnote embed rich block")
        }
        if case .leafnoteEmbed(let path, let pageIndex, let caption) = doc.richBlocks[1].kind {
            #expect(path == "Recovered.leafnote")
            #expect(pageIndex == 0)
            #expect(caption == "Recovered.leafnote")
        } else {
            Issue.record("Expected Recovered.leafnote embed rich block")
        }

        let line2WikiLinks = doc.lines[2].inlineSpans.compactMap { span -> String? in
            guard case .wikiLink(_, let target, _, _) = span else { return nil }
            return target
        }
        // Escaped `\![[Literal.leafnote]]` exposes `[[Literal.leafnote]]` as a wikilink (not an embed),
        // while unescaped `![[diagram.png]]` and `![[photo.jpg|Caption]]` must not be hijacked as wikilinks.
        #expect(line2WikiLinks == ["Literal.leafnote"])

        let line3Links = doc.lines[3].inlineSpans.compactMap { span -> (String, String)? in
            guard case .link(let label, let url, _, _) = span else { return nil }
            return (ns.substring(with: label), url)
        }
        #expect(line3Links.count == 1)
        #expect(line3Links[0].0 == "See [^1]")
        #expect(line3Links[0].1 == "https://example.com")

        let line3Footnotes = doc.lines[3].inlineSpans.compactMap { span -> String? in
            guard case .footnoteReference(let label, _, _) = span else { return nil }
            return ns.substring(with: label)
        }
        #expect(line3Footnotes == ["2"])

        let line4LinksAndWikis = doc.lines[4].inlineSpans.filter { span in
            switch span {
            case .link, .wikiLink: return true
            default: return false
            }
        }
        #expect(line4LinksAndWikis.isEmpty)
    }

    @Test("Classifies UTF-8 BOM line-0 fences, indented code, and list-nested code lines accurately")
    func bomAndLeadingIndentCodeLineClassification() {
        let bomIndentedCode = "\u{FEFF}    let x = 1\nplain prose"
        #expect(LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: bomIndentedCode) == [true, false])

        let bomFence = "\u{FEFF}  ```swift\nlet y = 2\n  ```\noutside\n    indented()"
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: bomFence)
                == [true, true, true, false, true]
        )

        let listNestedCode = """
        - item
          - child
                nestedCode()
          - sibling
        """
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: listNestedCode)
                == [false, false, true, false]
        )
    }

    @Test("Classifies BOM list items, indented list-item code, and list-scoped fence closing indentation")
    func bomListItemAndListScopedFenceIndentBounds() {
        let bomList = "\u{FEFF}- item\n      codeInList()\noutside"
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: bomList)
                == [false, true, false]
        )

        let listStartingWithCode = "-     code()\n-    prose"
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: listStartingWithCode)
                == [true, false]
        )

        let listFenceIndentBounds = """
        - item
          ```swift
        ```
              ```
            ```
        after
        """
        // baseIndent is 2; col-0 and col-6 fences do not close; col-4 fence (baseIndent + 2) closes.
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: listFenceIndentBounds)
                == [false, true, true, true, true, false]
        )
    }

    @Test("Resets list context on ATX headings, enforces tilde fence rules, handles tab list code, and respects baseIndent")
    func atxHeadingResetTildeFenceBoundsTabIndentAndBaseIndent() {
        let headingResetsList = """
        - item
        # Heading
            topLevelCode()
        """
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: headingResetsList)
                == [false, false, true]
        )

        let tildeFenceRules = """
        ~~~~markdown
        ~~~
        ~~~~ not-closing
        ~~~~   
        after
        """
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: tildeFenceRules)
                == [true, true, true, true, false]
        )

        let tabListCode = "-\t\tcode()\n-\tprose"
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: tabListCode)
                == [true, false]
        )

        let baseIndentFence = "      code()\n    prose\n  ```swift\nlet x = 1\n```\n  ```\nafter"
        // baseIndent is 2: col-6 is indented code (2+4), col-4 is prose, col-0 fence does not close col-2 fence
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: baseIndentFence, baseIndent: 2)
                == [true, false, true, true, true, true, false]
        )
    }

    @Test("Skips frontmatter code-like lines, honors supplied nodes safely, and keeps list continuation after blank line")
    func frontmatterSkipSuppliedNodesAndBacktickInfoGuard() {
        let withFrontmatter = """
        ---
        title: Test
            indented: true
        ```fake
        ---
        plain prose
            realCode()
        """
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: withFrontmatter)
                == [false, false, false, false, false, false, true]
        )

        let backtickInfoAndListContinuation = """
        - item

            continuationParagraph()
              listCodeAfterBlank()
        ```lang`extra
        notCode()
        """
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: backtickInfoAndListContinuation)
                == [false, false, false, true, false, false]
        )

        let bomListWithSuppliedNodes = "\u{FEFF}- item\n  codeInOrOut?\n# Heading\n    afterHeading()"
        let supplied: [LeafspanMindMapNode] = [
            LeafspanMindMapNode(id: 0, depth: 0, title: "item"),
            LeafspanMindMapNode(id: 2, depth: 0, title: "Heading"),
            LeafspanMindMapNode(id: 99, depth: 0, title: "OutOfBounds")
        ]
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: bomListWithSuppliedNodes, nodes: supplied)
                == [false, false, false, true]
        )
    }
    @Test("Handles ordered list code padding, tab-split fence indentation, and nested list context pops")
    func orderedListPaddingTabSplitFenceAndNestedListPop() {
        let orderedPadding = "1.     code()\n2)    prose\n3.     \n"
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: orderedPadding)
                == [true, false, false, false]
        )

        let tabSplitFence = """
        - item
        	```swift
        let a = 1
        	```
        after
        """
        // list contentIndent is 2; leading tab expands to col 4 (residual 2 spaces), valid fence at offset 2.
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: tabSplitFence)
                == [false, true, true, true, false]
        )

        let nestedListPop = """
        - outer
          - inner
                innerCode()
        - sibling
              siblingCode()
            siblingProse
        """
        // outer contentIndent=2, inner contentIndent=4 (col 8 is code); sibling resets to contentIndent=2 (col 6 is code, col 4 is prose).
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: nestedListPop)
                == [false, false, true, false, true, false]
        )
    }

    @Test("Treats empty leading-zero ordered list markers and CRLF variants as non-container items")
    func emptyLeadingZeroOrderedListDoesNotOpenContinuationContext() {
        let emptyLeadingZero = "001. \n    indentedCode()\n002. \r\n    moreCode()\n"
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: emptyLeadingZero)
                == [false, true, false, true, false]
        )

        let validLeadingZero = "001. item\n     notCodeUnderMarker\n         codeUnderMarker\n"
        #expect(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: validLeadingZero)
                == [false, false, true, false]
        )
    }
}
