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
}
