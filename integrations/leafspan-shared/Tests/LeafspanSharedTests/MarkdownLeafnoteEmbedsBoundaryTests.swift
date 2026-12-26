import Foundation
import Testing
@testable import LeafspanShared

@Suite("Markdown Leafnote Embeds Boundary Tests")
struct MarkdownLeafnoteEmbedsBoundaryTests {
    @Test("Page fragment parsing handles whitespace, casing, multi-part tokens, and invalid/overflow digits")
    func pageFragmentParsingBoundaries() {
        #expect(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "  PAGE=4 \n") == 3)
        #expect(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "P.2") == 1)
        #expect(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "P-3") == 2)
        #expect(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "P5") == 4)
        #expect(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "page-01") == 0)
        #expect(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "003") == 2)

        // Multi-part fragments find the first valid page token and disallow bare digits.
        #expect(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "zoom=1.5&page=3") == 2)
        #expect(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "zoom=1.5&page=2&p=9") == 1)
        #expect(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: "zoom=1.5&3") == nil)
        #expect(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: "zoom=1.5&3") == 0)

        // Empty prefixes, whitespace-only, zero, overflow, and non-ASCII digits fail closed.
        for invalid in [
            "",
            "   \n\t",
            "page=",
            "page-",
            "p.",
            "p-",
            "p",
            "0",
            "p0",
            "page=0",
            "page-999999999999999999999999",
            "page-٠",
            "page-३",
            "p1a",
            "section=2",
        ] {
            #expect(LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: invalid) == nil)
            #expect(LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: invalid) == 0)
        }
    }

    @Test("Fast-path leaves markdown without embeds or .leafnote targets untouched")
    func fastPathLeavesIrrelevantMarkdownUntouched() {
        let noEmbed = "Plain text referencing diagram.leafnote without wiki embed."
        #expect(LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: noEmbed) == noEmbed)

        let noLeafnote = "Embed ![[Notes.md]] and ![[Image.png|Alt]] stay literal."
        #expect(LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: noLeafnote) == noLeafnote)

        let upperExt = "![[Board.LEAFNOTE#page=2|Caps]]"
        #expect(LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: upperExt) == "![Caps](Board.LEAFNOTE#page=2)")
    }

    @Test("Empty embeds, blank captions, blank fragments, and dotfile targets normalize cleanly")
    func emptyAndMinimalEmbedForms() {
        let input = [
            "![[]]",
            "![[   ]]",
            "![[Diagram.leafnote|   ]]",
            "![[Diagram.leafnote#]]",
            "![[Diagram.leafnote#   |Label]]",
            "![[.leafnote]]",
            "![[Notes.leafnote.md]]",
        ].joined(separator: "\n")

        let expected = [
            "![[]]",
            "![[   ]]",
            "![Diagram](Diagram.leafnote)",
            "![Diagram](Diagram.leafnote)",
            "![Label](Diagram.leafnote)",
            "![.leafnote](.leafnote)",
            "![[Notes.leafnote.md]]",
        ].joined(separator: "\n")

        #expect(LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: input) == expected)
    }

    @Test("Path and fragment percent-encode Markdown destination delimiters and literal percent signs")
    func percentEncodingDelimitersInPathAndFragment() {
        let input = "![[dir/Q?A [1] (v2) 100%.leafnote#part(a)[b]|100%|Label]]"
        let output = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: input)
        #expect(output == "![100%|Label](dir/Q%3FA%20%5B1%5D%20%28v2%29%20100%25.leafnote#part%28a%29%5Bb%5D)")

        let fragmentPipe = "![[dir/Flow.leafnote#a%b|Caption]]"
        #expect(
            LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: fragmentPipe)
                == "![Caption](dir/Flow.leafnote#a%25b)"
        )
    }

    @Test("Backslash parity distinguishes escaped embeds from escaped backslashes")
    func backslashEscapingParity() {
        // Odd backslashes escape the `!`, leaving the embed literal.
        #expect(
            LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: #"Single: \![[Literal.leafnote]]"#)
                == #"Single: \![[Literal.leafnote]]"#
        )
        #expect(
            LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: #"Triple: \\\![[Literal.leafnote]]"#)
                == #"Triple: \\\![[Literal.leafnote]]"#
        )
        // Even backslashes escape each other, so the embed rewrites.
        #expect(
            LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: #"Double: \\![[Rewritten.leafnote]]"#)
                == #"Double: \\![Rewritten](Rewritten.leafnote)"#
        )
    }

    @Test("Tilde fences and multi-tick inline code spans isolate embeds without premature closing")
    func tildeFencesAndMultiTickCodeSpans() {
        let input = """
        ~~~markdown
        ```
        ![[InsideTildeFence.leafnote]]
        ```
        ~~~
        ![[AfterTilde.leafnote]]

        Multi-tick: `` `![[InsideMultiTick.leafnote]]` `` and ![[OutsideMultiTick.leafnote]]
        Mismatched: ``![[InsideTwoTicks.leafnote]]` still inside``
        """

        let output = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: input)
        #expect(output.contains("![[InsideTildeFence.leafnote]]"))
        #expect(output.contains("![AfterTilde](AfterTilde.leafnote)"))
        #expect(output.contains("`` `![[InsideMultiTick.leafnote]]` ``"))
        #expect(output.contains("![OutsideMultiTick](OutsideMultiTick.leafnote)"))
        #expect(output.contains("``![[InsideTwoTicks.leafnote]]` still inside``"))
    }

    @Test("Unclosed fence suppresses trailing embeds and multiple embeds on one line all rewrite")
    func unclosedFenceAndMultipleEmbedsPerLine() {
        let sameLine = "Before ![[One.leafnote]] middle ![[Two.leafnote#p2|Two]] after"
        #expect(
            LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: sameLine)
                == "Before ![One](One.leafnote) middle ![Two](Two.leafnote#p2) after"
        )

        let adjacent = "![[A.leafnote]][[![[B.leafnote]]"
        #expect(
            LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: adjacent)
                == "![A](A.leafnote)[[![B](B.leafnote)"
        )

        let unclosedFence = """
        ![[Before.leafnote]]
        ```
        ![[Swallowed.leafnote]]
        """
        let output = LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: unclosedFence)
        #expect(output.contains("![Before](Before.leafnote)"))
        #expect(output.contains("![[Swallowed.leafnote]]"))
    }

    @Test("Nested opening brackets reset outer embed and multi-hash target stays literal")
    func nestedBracketsAndMultiHashAnchor() {
        // Outer `![[` aborts when encountering `[[`, allowing the inner embed to wait for its own `]]`.
        let nested = "![[outer [[inner.leafnote]]"
        #expect(LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: nested) == nested)

        // With current lastIndex(of: "#") logic, a second `#` prevents `.leafnote` suffix match.
        let multiHash = "![[Doc.leafnote#page-2#sub]]"
        #expect(LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: multiHash) == multiHash)

        // Balanced single brackets inside caption do not terminate the embed early.
        let innerCaptionBrackets = "![[Flow.leafnote|Step [1] [2]]]"
        #expect(
            LeafspanMarkdownLeafnoteEmbeds.rewriteEmbeds(in: innerCaptionBrackets)
                == #"![Step \[1\] \[2\]](Flow.leafnote)"#
        )
    }

    @Test("Attachment destination normalization handles angle brackets, fragments, NUL bytes, and CJK decoding")
    func attachmentDestinationNormalizationAndDisplayFileName() {
        #expect(LeafspanMarkdownAttachmentDestination.normalizedDestination("  <../Papers/assets/My Paper p1.png>  ") == "../Papers/assets/My Paper p1.png")
        #expect(LeafspanMarkdownAttachmentDestination.normalizedDestination("<>") == "")
        #expect(LeafspanMarkdownAttachmentDestination.normalizedDestination("assets/bad\0.png") == "")

        let split = LeafspanMarkdownAttachmentDestination.splitPathAndFragment("<./My%20Sketch.leafnote#page-2>")
        #expect(split.path == "./My%20Sketch.leafnote")
        #expect(split.fragment == "page-2")

        let emptyFrag = LeafspanMarkdownAttachmentDestination.splitPathAndFragment("assets/chart.png#   ")
        #expect(emptyFrag.path == "assets/chart.png")
        #expect(emptyFrag.fragment == nil)

        #expect(
            LeafspanMarkdownAttachmentDestination.decodedDisplayFileName("assets/%E5%9B%BE%201.png") == "图 1.png"
        )
        #expect(
            LeafspanMarkdownAttachmentDestination.decodedDisplayFileName("<../Sketches/My%20Sketch.leafnote#page-2>", strippingExtension: true) == "My Sketch"
        )
        // Invalid percent sequences fall back gracefully without returning empty.
        #expect(
            LeafspanMarkdownAttachmentDestination.decodedDisplayFileName("assets/100% ready.png") == "100% ready.png"
        )
    }
}
