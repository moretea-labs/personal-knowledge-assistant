import XCTest
import WebKit
import LeafspanShared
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

    func testMermaidDisplayAndSVGExportShareVisualStyleAuthority() throws {
        let palette = LeafspanRichRenderPalette(
            isDark: false,
            inkHex: "#123456",
            accentHex: "#2E7DE9",
            backgroundHex: "#F3F5F7",
            canvasHex: "#FAFAFA"
        )
        let displayStyle = LeafspanDiagramStyle.css(
            scope: "#root",
            inkColor: palette.inkHex
        )
        let html = LeafspanRichRenderHTML.document(
            kind: .mermaid,
            source: "flowchart TD\nA[Alpha] --> B[Beta]",
            palette: palette
        )
        XCTAssertTrue(html.contains(displayStyle))
        XCTAssertTrue(html.contains("width: max-content;"))
        XCTAssertTrue(html.contains("justify-content: safe center;"))
        XCTAssertTrue(html.contains("flex: 0 0 auto;"))

        let interactiveHTML = LeafspanRichRenderHTML.document(
            kind: .mermaid,
            source: "sequenceDiagram\nA->>B: ping",
            palette: palette,
            interactionMode: .interactive
        )
        XCTAssertTrue(interactiveHTML.contains("width: max-content;"))
        XCTAssertTrue(interactiveHTML.contains("justify-content: safe center;"))
        XCTAssertTrue(interactiveHTML.contains("max-width: none;"))

        let svg = """
        <svg viewBox="0 0 240 120">
          <g class="node"><rect x="10" y="10" width="80" height="36"/></g>
          <text class="nodeLabel">Alpha</text>
        </svg>
        """
        let data = try XCTUnwrap(LeafspanDiagramExport.selfContainedSVGData(
            svg: svg,
            background: "#FAFAFA",
            inkColor: palette.inkHex
        ))
        let exported = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(exported.contains(
            LeafspanDiagramStyle.css(inkColor: palette.inkHex)
        ))
        XCTAssertTrue(exported.contains("fill=\"#FAFAFA\""))
        XCTAssertTrue(exported.contains("fill: #123456 !important"))
        XCTAssertTrue(exported.contains("font-family: -apple-system"))
        XCTAssertTrue(exported.contains("Alpha"))
    }

    func testRichBlockKindDetection() {
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "mermaid"), .mermaid)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "MERMAID"), .mermaid)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "math"), .math)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "latex"), .math)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "leafspan-math"), .math)
        XCTAssertNil(LeafspanRichBlockKind.detect(language: "swift"))
    }

    @MainActor
    func testMacRichWebViewPoolReusesIdleInstances() {
        let pool = MacRichWebViewPool.shared
        pool.drain()
        XCTAssertEqual(pool.idleCount, 0)
        final class DummyHandler: NSObject, WKScriptMessageHandler {
            func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {}
        }
        let handler = DummyHandler()
        let first = pool.acquire(handler: handler, interactionMode: .embedded)
        let firstWV = first.webView
        pool.release(first)
        XCTAssertEqual(pool.idleCount, 1)
        let second = pool.acquire(handler: handler, interactionMode: .interactive)
        XCTAssertTrue(second.webView === firstWV)
        XCTAssertTrue(second.webView.allowsMagnification)
        XCTAssertFalse(second.webView.passesScrollWheelToNextResponder)
        pool.release(second)
        pool.drain()
        XCTAssertEqual(pool.idleCount, 0)
    }
}
