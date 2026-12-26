import Foundation
import Testing
@testable import LeafspanShared

@Suite("Markdown Math Preprocessor Boundary Tests")
struct MarkdownMathPreprocessorBoundaryTests {
    @Test("Fast-path returns empty and dollar-free strings verbatim")
    func fastPathNoDollars() {
        #expect(LeafspanMarkdownMathPreprocessor.transformForPreview("") == "")
        let noDollar = "\u{FEFF}line1\r\nline2\rline3"
        #expect(LeafspanMarkdownMathPreprocessor.transformForPreview(noDollar) == noDollar)

        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "") == "")
        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "plain text") == "plain text")
    }

    @Test("Single-line and multi-line display math handle empty, indented, and fence-wrapped delimiters")
    func displayMathDelimiters() {
        // Empty or whitespace-only `$$` pairs stay literal (trimmed.count <= 4 or empty inner)
        #expect(LeafspanMarkdownMathPreprocessor.transformForPreview("$$$$") == "$$$$")
        #expect(LeafspanMarkdownMathPreprocessor.transformForPreview("$$   $$") == "$$   $$")

        // Indented single-line display math converts cleanly
        let indented = "  $$ E = mc^2 $$  "
        #expect(LeafspanMarkdownMathPreprocessor.transformForPreview(indented) == "```leafspan-math\nE = mc^2\n```")

        // Consecutive multi-line display math blocks preserve inner blank lines
        let multi = """
        $$
        a = 1

        b = 2
        $$
        $$
        c = 3
        $$
        """
        let expected = """
        ```leafspan-math
        a = 1

        b = 2
        ```
        ```leafspan-math
        c = 3
        ```
        """
        #expect(LeafspanMarkdownMathPreprocessor.transformForPreview(multi) == expected)

        // Closing `$$` inside a code fence is skipped while a later real `$$` closes the math block
        let skippedFence = """
        $$
        x = 1
        ```swift
        $$
        ```
        y = 2
        $$
        """
        let skippedOut = LeafspanMarkdownMathPreprocessor.transformForPreview(skippedFence)
        #expect(skippedOut == "```leafspan-math\nx = 1\n```swift\n$$\n```\ny = 2\n```")
    }

    @Test("Inline math span matching enforces whitespace, digit, newline, and double-dollar guards")
    func inlineMathSpanGuards() {
        // Whitespace adjacent to opening/closing `$` does not match
        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "$ x$") == "$ x$")
        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "$x $") == "$x $")

        // Closing `$` followed immediately by an ASCII digit does not match
        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "$x$2") == "$x$2")

        // `$$` inside inline math stays literal
        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "$$x^2$$") == "$$x^2$$")

        // Newline inside candidate span aborts match
        let multiline = Array("$a\nb$")
        #expect(LeafspanMarkdownMathPreprocessor.matchInlineMathSpan(in: multiline, from: 0) == nil)

        // Backslash-escaped `$` inside expression does not prematurely close
        let escapedInner = Array("$a + \\$1$")
        let match = LeafspanMarkdownMathPreprocessor.matchInlineMathSpan(in: escapedInner, from: 0)
        #expect(match?.expression == "a + \\$1")
        #expect(match?.nextIndex == escapedInner.count)
    }

    @Test("looksLikeMath rejects currency formats, trailing operators/delimiters, and long plain prose")
    func currencyAndProseGuards() {
        let unchanged = [
            "$19.99$",
            "$1,200.50$",
            "$10-20$",
            "$10–20$",
            "$10~20$",
            "$10 to 20$",
            "$5-$",
            "$10+$",
            "$2*$",
            "$3/$",
            "$4=$",
            "$123456789$",
            "$5 dollars$",
            "$foo,$",
            "$bar($",
            "$baz[$",
            "$qux;$",
            "$a:$",
            "$a–$",
            "$a—$",
            "$hello world$",
        ]
        for sample in unchanged {
            #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: sample) == sample)
        }

        // Valid short non-cue and numeric-leading math expressions convert
        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "$abcdefgh$") == "*abcdefgh*")
        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "$2x$") == "*2x*")
        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "$2 + 3$") == "*2 + 3*")
    }

    @Test("Inline code span escapes and mismatched backtick runs isolate correctly")
    func backtickEscapeBoundaries() {
        // Escaped backtick does not open a code span, so subsequent math converts
        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "\\`$x^2$") == "\\`*x²*")

        // Escaped backslash before backtick allows a real inline code span
        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "\\\\`$x^2$`") == "\\\\`$x^2$`")

        // Unmatched double backtick run before single backtick does not swallow following math
        #expect(LeafspanMarkdownMathPreprocessor.transformInlineMath(in: "`` a ` $x^2$") == "`` a ` *x²*")
    }

    @Test("Brace macro expansion respects command boundaries, spacing, escaped braces, and max nesting depth")
    func braceMacroBoundaries() {
        // Non-exact command name stays literal
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("\\fraction{a}{b}") == "\\fraction{a}{b}")

        // Whitespace/tabs between command and brace groups are accepted
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("\\frac \t {a} \t {b}") == "(a)/(b)")

        // Escaped braces inside group do not prematurely terminate the group
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("\\frac{\\{a\\}}{b}") == "(\\{a\\})/(b)")

        // Missing closing brace or second group leaves `\frac` literal
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("\\frac{a}{b") == "\\frac{a}{b")
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("\\frac{a}x") == "\\frac{a}x")

        // Nesting beyond maxMacroNestingDepth (8) stops expanding cleanly without crashing
        var deep = "x"
        for _ in 0..<9 {
            deep = "\\sqrt{\(deep)}"
        }
        let expanded = LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath(deep)
        #expect(expanded.hasPrefix("√(√(√(√(√(√(√(√("))
        #expect(expanded == "√(√(√(√(√(√(√(√(√{x}))))))))")
    }

    @Test("LaTeX command replacement and spacing escapes preserve unknown commands")
    func latexCommandBoundaries() {
        let out = LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("  \\alpha\\,\\beta\\;\\gamma\\quad\\unknown  ")
        #expect(out == "α β γ  \\unknown")
    }

    @Test("Superscript and subscript mapping handles braced, unmapped, empty, and unclosed forms")
    func scriptMappingBoundaries() {
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("x^{12} + a_{ij}") == "x¹² + aᵢⱼ")
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("x^{1a}") == "x^{1a}")
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("a_{iz}") == "a_{iz}")
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("x^{}") == "x^{}")
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("x^{2") == "x^{2")
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("x^z a_q") == "x^z a_q")
        #expect(LeafspanMarkdownMathPreprocessor.renderInlineUnicodeMath("x^") == "x^")
    }
}
