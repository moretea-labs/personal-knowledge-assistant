import XCTest
@testable import PKSNotes

final class MarkdownRichBlockTests: XCTestCase {
    func testDisplayMathBlocksTransformIntoLeafspanMathFencesWhileSkippingCodeFences() {
        let md = """
        # Physics

        $$E = mc^2$$

        $$
        \\int_0^\\infty e^{-x^2} dx = \\frac{\\sqrt{\\pi}}{2}
        $$

        ```bash
        echo "$$not_math$$"
        ```
        """
        let out = MarkdownMathPreprocessor.transformForPreview(md)
        XCTAssertTrue(out.contains("```leafspan-math\nE = mc^2\n```"))
        XCTAssertTrue(out.contains("```leafspan-math\n\\int_0^\\infty e^{-x^2} dx = \\frac{\\sqrt{\\pi}}{2}\n```"))
        XCTAssertTrue(out.contains("echo \"$$not_math$$\""))
    }

    func testInlineMathRendersUnicodeSymbolsWhilePreservingCurrencyAndInlineCode() {
        let line = "Price is $100 to $200, formula is $\\alpha^2 + \\beta_1 \\le \\infty$, code is `$x^2$`."
        let out = MarkdownMathPreprocessor.transformInlineMath(in: line)
        XCTAssertTrue(out.contains("Price is $100 to $200"))
        XCTAssertTrue(out.contains("*α² + β₁ ≤ ∞*"))
        XCTAssertTrue(out.contains("`$x^2$`"))
    }

    func testOfflineRichRenderAssetsBundleExists() throws {
        let dir = try XCTUnwrap(LeafspanRichRenderAssets.directoryURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("mermaid.min.js").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("katex.min.js").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("katex.min.css").path))
    }

    func testRichBlockKindDetection() {
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "mermaid"), .mermaid)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "MERMAID"), .mermaid)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "math"), .math)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "latex"), .math)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "leafspan-math"), .math)
        XCTAssertNil(LeafspanRichBlockKind.detect(language: "swift"))
    }
}
