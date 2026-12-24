import Foundation
import Testing
@testable import LeafspanShared

@Suite("MarkdownHTMLExporter Security")
struct MarkdownHTMLExporterSecurityTests {
    @Test("Inline rich assets escape closing style and script tags")
    func inlineRichAssetsEscapeClosingTags() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-html-sec-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let cssPayload = "body{color:red}</style><script>alert(1)</script></StYlE>"
        let katexPayload = "console.log('k');</script><img onerror=alert(1)></ScRiPt>"
        let mermaidPayload = "console.log('m');</SCRIPT><svg onload=alert(2)>"

        try cssPayload.write(to: dir.appendingPathComponent("katex.min.css"), atomically: true, encoding: .utf8)
        try katexPayload.write(to: dir.appendingPathComponent("katex.min.js"), atomically: true, encoding: .utf8)
        try mermaidPayload.write(to: dir.appendingPathComponent("mermaid.min.js"), atomically: true, encoding: .utf8)

        let markdown = """
        Inline math $x^2$ and diagram:

        ```mermaid
        graph TD
          A --> B
        ```
        """
        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: markdown,
            options: .init(
                title: "Security Check",
                richAssetsDirectory: dir,
                inlineRichAssets: true
            )
        )

        #expect(!html.contains("body{color:red}</style>"))
        #expect(!html.contains("</StYlE>"))
        #expect(html.contains(#"body{color:red}<\/style>"#))

        #expect(!html.contains("console.log('k');</script>"))
        #expect(!html.contains("</ScRiPt>"))
        #expect(html.contains(#"console.log('k');<\/script>"#))

        #expect(!html.contains("console.log('m');</SCRIPT>"))
        #expect(html.contains(#"console.log('m');<\/script>"#))

        #expect(html.contains("trust: false"))
        #expect(html.contains("securityLevel: 'strict'"))
    }
}
