import Foundation
import LeafspanShared
import XCTest

final class MarkdownHTMLExporterTests: XCTestCase {
    func testRenderHTMLCoversHeadingsTablesTasksCitationsMathMermaidAndEscaping() {
        let md = """
        ---
        title: Study Export
        tags: leafspan, pdf
        ---

        # Export Verification

        Inline **bold**, *italic*, `code`, [[Welcome Note]], and math $E = mc^2$.
        Script safety check: <script>alert(1)</script>.

        > Local-first quote [p.2][pdf-1]

        - [x] Done item
        - [ ] Pending item

        | Engine | Mode |
        | --- | --- |
        | KaTeX | Offline |
        | Mermaid | Offline |

        ```mermaid
        flowchart LR
          A[PDF] --> B[Notes]
        ```

        $$
        \\int_0^1 x^2 dx = \\frac{1}{3}
        $$

        [pdf-1]: /Starter/Sample.pdf#page=2
        """

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(title: "Study Export", inlineRichAssets: false)
        )

        XCTAssertTrue(html.contains("<title>Study Export</title>"))
        XCTAssertTrue(html.contains("<h1>Export Verification</h1>"))
        XCTAssertTrue(html.contains("<strong>bold</strong>"))
        XCTAssertTrue(html.contains("<span class=\"wikilink\">Welcome Note</span>"))
        XCTAssertTrue(html.contains("leafspan-math-inline"))
        XCTAssertTrue(html.contains("leafspan-math-block"))
        XCTAssertTrue(html.contains("leafspan-mermaid"))
        XCTAssertTrue(html.contains("↗ p.2"))
        XCTAssertTrue(html.contains("<table><thead><tr><th>Engine</th><th>Mode</th></tr></thead>"))
        XCTAssertTrue(html.contains("type=\"checkbox\" disabled checked"))
        XCTAssertTrue(html.contains("tags: leafspan, pdf"))
        XCTAssertTrue(html.contains("@media print"))
        XCTAssertFalse(html.contains("<script>alert(1)</script>"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertTrue(html.contains("katex.min.js"))
        XCTAssertTrue(html.contains("mermaid.min.js"))
    }

    func testOrderedListsPreserveStartNumberAndSplitDelimiters() {
        let md = """
        5. Fifth
        6. Sixth
        1) First paren
        2) Second paren
        """
        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(title: "Ordered Lists", inlineRichAssets: false)
        )
        XCTAssertTrue(html.contains("<ol start=\"5\"><li>Fifth</li><li>Sixth</li></ol>"))
        XCTAssertTrue(html.contains("<ol><li>First paren</li><li>Second paren</li></ol>"))
    }
}
