import XCTest
@testable import LeafspanShared

final class MarkdownMathPreprocessorTests: XCTestCase {
    func testSingleLineDisplayMathConvertsToMathRichBlock() {
        let md = """
        ## Information Entropy

        $$H(X) = -\\sum_{i=1}^{n} P(x_i) \\log_2 P(x_i)$$
        """
        let preprocessed = LeafspanMarkdownMathPreprocessor.transformForPreview(md)
        XCTAssertTrue(preprocessed.contains("```leafspan-math\nH(X) = -\\sum_{i=1}^{n} P(x_i) \\log_2 P(x_i)\n```"))

        let segments = LeafspanMarkdownRichBlockParser.segments(in: preprocessed)
        let mathBlocks = segments.compactMap { segment -> LeafspanMarkdownRichBlock? in
            if case .rich(let block) = segment, block.kind == .math {
                return block
            }
            return nil
        }
        XCTAssertEqual(mathBlocks.count, 1)
        XCTAssertEqual(mathBlocks.first?.source, "H(X) = -\\sum_{i=1}^{n} P(x_i) \\log_2 P(x_i)")
    }

    func testMultiLineDisplayMathAndCodeFenceProtection() {
        let md = """
        ```swift
        let literal = "$$x^2$$"
        ```

        $$
        \\int_0^\\infty e^{-x^2} dx = \\frac{\\sqrt{\\pi}}{2}
        $$
        """
        let preprocessed = LeafspanMarkdownMathPreprocessor.transformForPreview(md)
        XCTAssertTrue(preprocessed.contains("let literal = \"$$x^2$$\""))
        XCTAssertTrue(preprocessed.contains("```leafspan-math\n\\int_0^\\infty e^{-x^2} dx = \\frac{\\sqrt{\\pi}}{2}\n```"))
    }

    func testInlineMathAndCurrencyProtection() {
        let line = "Price is $100 while energy is $E = mc^2$."
        let out = LeafspanMarkdownMathPreprocessor.transformInlineMath(in: line)
        XCTAssertTrue(out.contains("$100"))
        XCTAssertTrue(out.contains("*E = mc²*"))
    }

    func testUnclosedMathAndCachedRegexPerformance() {
        var lines: [String] = []
        for i in 0..<500 {
            lines.append("Formula \(i): $\\frac{a}{b} + \\sqrt{x}$ and price $19.99")
        }
        lines.append("$$")
        for i in 0..<200 {
            lines.append("Trailing prose \(i)")
        }
        let md = lines.joined(separator: "\n")
        let (out, elapsedMs) = LeafspanPerfSignpost.measure(.workspaceScan) {
            LeafspanMarkdownMathPreprocessor.transformForPreview(md)
        }
        XCTAssertTrue(out.contains("*(a)/(b) + √(x)*"))
        XCTAssertTrue(out.contains("$19.99"))
        XCTAssertFalse(out.contains("```leafspan-math"))
        XCTAssertLessThan(elapsedMs, 500.0)
    }

    func testCRLFMathAndMermaidRichBlocksAndCodeFenceProtection() {
        let md = [
            "## CRLF Note",
            "",
            "```swift",
            "let price = \"$$not_math$$\"",
            "let inline = \"$x^2$\"",
            "```",
            "",
            "$$",
            "E = mc^2",
            "$$",
            "",
            "Inline $a^2 + b^2$ and $42.",
            "",
            "```mermaid",
            "flowchart LR",
            "    A --> B",
            "```",
        ].joined(separator: "\r\n")

        let preprocessed = LeafspanMarkdownMathPreprocessor.transformForPreview(md)
        XCTAssertTrue(preprocessed.contains("let price = \"$$not_math$$\""))
        XCTAssertTrue(preprocessed.contains("let inline = \"$x^2$\""))
        XCTAssertTrue(preprocessed.contains("```leafspan-math\nE = mc^2\n```"))
        XCTAssertTrue(preprocessed.contains("*a² + b²*"))
        XCTAssertTrue(preprocessed.contains("$42"))

        let segments = LeafspanMarkdownRichBlockParser.segments(in: preprocessed)
        let richBlocks = segments.compactMap { segment -> LeafspanMarkdownRichBlock? in
            if case .rich(let block) = segment { return block }
            return nil
        }
        XCTAssertEqual(richBlocks.count, 2)
        XCTAssertEqual(richBlocks[0].kind, .math)
        XCTAssertEqual(richBlocks[0].source, "E = mc^2")
        XCTAssertEqual(richBlocks[1].kind, .mermaid)
        XCTAssertEqual(richBlocks[1].source, "flowchart LR\n    A --> B")
    }

    func testCommonMarkInlineBackticksUnclosedMathIsolationAndMultiInlineLine() {
        let md = """
        ```inline``` cost $5 and $x^2$

        $$a$$ + $$b$$

        $$
        unclosed math before code fence

        ```swift
        $$
        ```
        """
        let preprocessed = LeafspanMarkdownMathPreprocessor.transformForPreview(md)
        XCTAssertTrue(preprocessed.contains("```inline``` cost $5 and *x²*"))
        XCTAssertTrue(preprocessed.contains("$$a$$ + $$b$$"))

        let segments = LeafspanMarkdownRichBlockParser.segments(in: preprocessed)
        let richBlocks = segments.compactMap { segment -> LeafspanMarkdownRichBlock? in
            if case .rich(let block) = segment { return block }
            return nil
        }
        XCTAssertTrue(richBlocks.isEmpty)
    }

    func testRichBlockParserIgnoresMermaidExamplesInsideNonRichCodeFences() {
        let md = """
        ````markdown
        ```mermaid
        flowchart LR
            Example --> Ignored
        ```
        ````

        ```mermaid
        flowchart TD
            Real --> Rendered
        ```
        """
        let segments = LeafspanMarkdownRichBlockParser.segments(in: md)
        let richBlocks = segments.compactMap { segment -> LeafspanMarkdownRichBlock? in
            if case .rich(let block) = segment { return block }
            return nil
        }
        XCTAssertEqual(richBlocks.count, 1)
        XCTAssertEqual(richBlocks[0].kind, .mermaid)
        XCTAssertEqual(richBlocks[0].source, "flowchart TD\n    Real --> Rendered")
    }

    func testBoundarySafeLatexCommandsPreventPrefixCorruption() {
        let line = "$\\left(x \\leftarrow y\\right)$, $x \\leftrightarrow y$, $A \\subseteq B$, $\\inf_{x} f(x)$, $\\top$, $\\simeq$"
        let out = LeafspanMarkdownMathPreprocessor.transformInlineMath(in: line)
        XCTAssertTrue(out.contains("*(x ← y)*"), "Unexpected output: \(out)")
        XCTAssertTrue(out.contains("*x ↔ y*"), "Unexpected output: \(out)")
        XCTAssertTrue(out.contains("*A ⊆ B*"), "Unexpected output: \(out)")
        XCTAssertTrue(out.contains("*\\infₓ f(x)*"), "Unexpected output: \(out)")
        XCTAssertTrue(out.contains("*\\top*"), "Unexpected output: \(out)")
        XCTAssertTrue(out.contains("*\\simeq*"), "Unexpected output: \(out)")
        XCTAssertFalse(out.contains("≤ft"))
        XCTAssertFalse(out.contains("⊂eq"))
        XCTAssertFalse(out.contains("∈f"))
    }

    func testNestedBracesInFracAndSqrtAndUnclosedBraceSafety() {
        let line = "Nested $\\frac{x^{2}}{y_{1}}$, combined $\\frac{\\sqrt{\\pi}}{2}$, root $\\sqrt{a^{2} + b^{2}}$, unclosed $\\frac{x$"
        let out = LeafspanMarkdownMathPreprocessor.transformInlineMath(in: line)
        XCTAssertTrue(out.contains("*(x²)/(y₁)*"), "Unexpected output: \(out)")
        XCTAssertTrue(out.contains("*(√(π))/(2)*"), "Unexpected output: \(out)")
        XCTAssertTrue(out.contains("*√(a² + b²)*"), "Unexpected output: \(out)")
        XCTAssertTrue(out.contains("*\\frac{x*"), "Unexpected output: \(out)")
    }

    func testMultiBacktickInlineCodeAndUnmatchedBacktickProtection() {
        let line = "Double ``$x^2$`` and inner ``$a`b$`` stay literal, unmatched ` stays harmless before $a + b$ and $100."
        let out = LeafspanMarkdownMathPreprocessor.transformInlineMath(in: line)
        XCTAssertTrue(out.contains("Double ``$x^2$``"), "Unexpected output: \(out)")
        XCTAssertTrue(out.contains("inner ``$a`b$``"), "Unexpected output: \(out)")
        XCTAssertTrue(out.contains("before *a + b* and $100."), "Unexpected output: \(out)")
    }
}
