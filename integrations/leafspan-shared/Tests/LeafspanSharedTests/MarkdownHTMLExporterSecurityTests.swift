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

        let cssPayload = "body{color:red}</style><script>alert(1)</script></StYlE></style >"
        let katexPayload = "console.log('k');</script><img onerror=alert(1)></ScRiPt></script\n>"
        let mermaidPayload = "console.log('m');</SCRIPT><svg onload=alert(2)></script/>"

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
        #expect(!html.contains("</style >"))
        #expect(html.contains(#"body{color:red}<\/style>"#))
        #expect(html.contains(#"<\/style >"#))

        #expect(!html.contains("console.log('k');</script>"))
        #expect(!html.contains("</ScRiPt>"))
        #expect(!html.contains("</script\n>"))
        #expect(html.contains(#"console.log('k');<\/script>"#))

        #expect(!html.contains("console.log('m');</SCRIPT>"))
        #expect(!html.contains("</script/>"))
        #expect(html.contains(#"console.log('m');<\/script>"#))

        #expect(html.contains("trust: false"))
        #expect(html.contains("securityLevel: 'strict'"))
    }

    @Test("Malicious theme colors fall back to safe hex defaults")
    func maliciousThemeColorsFallbackToSafeHex() {
        let hostileTheme = LeafspanCommunityTheme(
            id: "hostile-test",
            name: "Hostile",
            colors: .init(
                canvas: .init(
                    light: "</style><script>alert(1)</script>",
                    dark: "#111;background:url(javascript:alert(2))"
                ),
                ink: .init(
                    light: "red;position:fixed",
                    dark: "#E6E8EC');alert(3);//"
                ),
                codeBackground: .init(
                    light: "rgb(0,0,0)",
                    dark: "expression(alert(4))"
                ),
                link: .init(
                    light: "#2E7DE9\" onclick=\"alert(5)",
                    dark: "invalid"
                )
            ),
            chrome: .init(
                toolbarSurface: .init(light: "#FFFFFF", dark: "#111318"),
                glassTint: .init(light: "#FFFFFF", dark: "#111318"),
                accent: .init(light: "javascript:alert(6)", dark: "#7AA2F7\" onload=\"alert(7)")
            ),
            typography: .init(),
            blocks: .init()
        )

        let lightHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: "Hello",
            options: .init(title: "Light", theme: hostileTheme, isDark: false, richAssetsDirectory: nil)
        )
        #expect(lightHTML.contains("--bg: #FFFFFF;"))
        #expect(lightHTML.contains("--surface: #F6F8FA;"))
        #expect(lightHTML.contains("--ink: #1F2328;"))
        #expect(lightHTML.contains("--accent: #2E7DE9;"))
        #expect(!lightHTML.contains("javascript:alert"))
        #expect(!lightHTML.contains("expression("))
        #expect(!lightHTML.contains("position:fixed"))
        #expect(!lightHTML.contains("onclick="))

        let darkHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: "Hello $x$",
            options: .init(title: "Dark", theme: hostileTheme, isDark: true, richAssetsDirectory: nil)
        )
        #expect(darkHTML.contains("--bg: #111318;"))
        #expect(darkHTML.contains("--surface: #1B1F27;"))
        #expect(darkHTML.contains("--ink: #E6E8EC;"))
        #expect(darkHTML.contains("--accent: #7AA2F7;"))
        #expect(!darkHTML.contains("alert(3)"))
        #expect(!darkHTML.contains("onload="))
    }

    @Test("Title, frontmatter, and block attributes are escaped against HTML breakout")
    func titleFrontmatterAndBlockAttributesEscaped() {
        let markdown = """
        ---
        author: <script>alert("fm")</script>
        tags: ["a<b>", "c\\"d"]
        ---

        ```js" onclick="alert(1)
        const s = "</script><img src=x onerror=alert(2)>";
        ```

        ```mermaid
        graph TD
          A["<script>alert(3)</script>"] --> B
        ```

        $$
        \\text{" onclick="alert(4)}
        $$
        """
        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: markdown,
            options: .init(title: "</title><script>alert(0)</script>", richAssetsDirectory: nil)
        )

        #expect(!html.contains("</title><script>alert(0)</script>"))
        #expect(html.contains("<title>&lt;/title&gt;&lt;script&gt;alert(0)&lt;/script&gt;</title>"))
        #expect(!html.contains("<script>alert(\"fm\")</script>"))
        #expect(html.contains("<span>author: &lt;script&gt;alert(\"fm\")&lt;/script&gt;</span>"))
        #expect(!html.contains(#"class="language-js" onclick="alert(1)""#))
        #expect(html.contains(#"class="language-js&quot;""#))
        #expect(!html.contains("onclick=\"alert(1)\""))
        #expect(html.contains(#"data-source="graph TD"#))
        #expect(html.contains(#"data-math="\text{&quot; onclick=&quot;alert(4)}""#))
        #expect(!html.contains("<img src=x onerror=alert(2)>"))
        #expect(!html.contains("<script>alert(3)</script>"))
        #expect(!html.contains(#"data-math="\text{" onclick="alert(4)}""#))
    }

    @Test("Inline mode falls back to external asset references when files are missing")
    func inlineModeFallsBackWhenAssetsMissing() throws {
        let emptyDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-html-empty-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: emptyDir) }

        let markdown = """
        Math $a+b$

        ```mermaid
        graph LR
          A --> B
        ```
        """
        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: markdown,
            options: .init(
                title: "Fallback",
                richAssetsDirectory: emptyDir,
                inlineRichAssets: true
            )
        )

        #expect(html.contains(#"<link rel="stylesheet" href="katex.min.css">"#))
        #expect(html.contains(#"<script src="katex.min.js"></script>"#))
        #expect(html.contains(#"<script src="mermaid.min.js"></script>"#))
        #expect(html.contains("trust: false"))
        #expect(html.contains("securityLevel: 'strict'"))
    }

    @Test("Malicious v3 font names and optional block colors are rejected without CSS injection")
    func maliciousV3FontAndBlockTokensFallbackSafely() {
        let hostileV3 = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "hostile-v3",
            name: "Hostile V3",
            colors: .init(
                canvas: .init(light: "#FFFFFF", dark: "#111318"),
                ink: .init(light: "#1F2328", dark: "#E6E8EC"),
                codeBackground: .init(light: "#F6F8FA", dark: "#1B1F27"),
                link: .init(light: "javascript:alert(7)", dark: "#7AA2F7")
            ),
            typography: .init(
                paragraphSpacing: 99,
                headingSpacing: -5,
                quoteInset: 400,
                listSpacing: 12,
                headingFontName: "Evil\"; } </style><script>alert(1)</script>",
                bodyFontName: "Bad;background:url(javascript:alert(2))",
                codeFontName: "Mono' onload='alert(3)",
                headingTransform: "uppercase;}</style>",
                heading4: 8.5,
                heading5: 0.2,
                heading6: 4.0
            ),
            blocks: .init(
                quoteOpacity: 0.05,
                inlineCodeScale: 9.0,
                codeBlockScale: 0.1,
                headingColor: .init(light: "red;}</style>", dark: "expression(alert(4))"),
                blockquoteBackground: .init(light: "url(https://evil.test)", dark: "#1E222A"),
                inlineCodeBorder: .init(light: "#123456;alert(5)", dark: "#334455"),
                tableStripeBackground: .init(light: "javascript:alert(6)", dark: "#191D24")
            )
        )

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: "# Heading\n\n`code`",
            options: .init(title: "Hostile V3", theme: hostileV3, isDark: false, richAssetsDirectory: nil)
        )
        #expect(!html.contains("</style><script>alert(1)</script>"))
        #expect(!html.contains("javascript:alert"))
        #expect(!html.contains("expression("))
        #expect(!html.contains("evil.test"))
        #expect(!html.contains("alert(5)"))
        #expect(!html.contains("alert(7)"))
        #expect(!html.contains("onload="))
        #expect(!html.contains("text-transform: uppercase"))
        #expect(html.contains("--link-color: #2E7DE9;"))
        #expect(html.contains("--heading-color: #1F2328;"))
        #expect(html.contains("--bq-bg: #F6F8FA;"))
        #expect(html.contains("h4 { font-size: 1.6em; }"))
        #expect(html.contains("h5 { font-size: 0.95em; }"))
        #expect(html.contains("h6 { font-size: 1.3em; }"))
        #expect(html.contains("padding: 0.5em 28px;"))
        #expect(html.contains("color: color-mix(in srgb, var(--ink) 55%, transparent);"))
        #expect(html.contains("font-size: 1.1em;"))
        #expect(html.contains("font-size: 0.75em;"))
        #expect(!html.contains("tbody tr:nth-child(even)"))
    }
}
