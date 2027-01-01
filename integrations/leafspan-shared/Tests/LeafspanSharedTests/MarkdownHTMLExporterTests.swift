import Foundation
@testable import LeafspanShared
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

    func testMultiBacktickFencesYAMLListTagsAndEmbeddedLeafnoteLinks() {
        let md = """
        ---
        author: "Ada Lovelace"
        tags:
          - swift
          - ios-notes
        ---

        ````markdown
        ```swift
        let x = 1
        ```
        [fenced-ref]: https://example.com/should-not-resolve
        ````

        Check ``code with `tick` inside``, `snake_case__identifier` vs foo__bar__baz, and 2 * 3 * 4.
        Embed: ![[Diagram.leafnote]] and ![[Flow.leafnote|System Flow]].
        Ref in prose: [fenced-ref][fenced-ref].
        """

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(title: "Fence & YAML Test", inlineRichAssets: false)
        )

        XCTAssertTrue(html.contains("<span>author: Ada Lovelace</span>"))
        XCTAssertTrue(html.contains("<span>tags: swift, ios-notes</span>"))
        XCTAssertTrue(html.contains("<pre><code class=\"language-markdown\">```swift\nlet x = 1\n```\n[fenced-ref]: https://example.com/should-not-resolve</code></pre>"))
        XCTAssertTrue(html.contains("<code>code with `tick` inside</code>"))
        XCTAssertTrue(html.contains("foo__bar__baz"))
        XCTAssertFalse(html.contains("foo<strong>bar</strong>baz"))
        XCTAssertTrue(html.contains("2 * 3 * 4"))
        XCTAssertFalse(html.contains("<em> 3 </em>"))
        XCTAssertTrue(html.contains("<span class=\"wikilink\">Diagram.leafnote</span>"))
        XCTAssertTrue(html.contains("<span class=\"wikilink\">System Flow</span>"))
        XCTAssertFalse(html.contains("!<span class=\"wikilink\">"))
        XCTAssertFalse(html.contains("https://example.com/should-not-resolve\""))
    }

    func testSanitizesUnsafeURLsAndPreservesEscapedTablePipesAndParagraphBoundaries() {
        let md = """
        Unsafe inline [bad](javascript:alert(1)), ref [badref][js], and ![badimg](data:text/html,<script>alert(1)</script>).
        Safe [site](https://leafspan.app) and [mail](mailto:hi@leafspan.app).

        Paragraph before rule.
        ***

        Paragraph before table.
        | Expr | Meaning |
        | --- | --- |
        | a \\| b | bitwise or |

        [js]: javascript:alert(2)
        """

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(title: "Safety & Table", inlineRichAssets: false)
        )

        XCTAssertFalse(html.contains("javascript:alert"))
        XCTAssertFalse(html.contains("data:text/html"))
        XCTAssertTrue(html.contains("<a href=\"https://leafspan.app\">site</a>"))
        XCTAssertTrue(html.contains("<a href=\"mailto:hi@leafspan.app\">mail</a>"))
        XCTAssertTrue(html.contains("<p>Paragraph before rule.</p>\n<hr>"))
        XCTAssertTrue(html.contains("<p>Paragraph before table.</p>\n<table>"))
        XCTAssertTrue(html.contains("<td>a | b</td><td>bitwise or</td>"))
    }

    func testNestedInlinePlaceholdersBalancedParensAndRelativeImageResolution() {
        let noteURL = URL(fileURLWithPath: "/tmp/LeafspanVault/Notes/Study.md")
        let md = """
        Linked image: [![Diagram](assets/Screen%20Shot.png "Shot")](https://leafspan.app/guide)
        Code link: [`renderHTML`](https://en.wikipedia.org/wiki/Markdown_(software))
        Bold link: [**Read More**][angle-ref]
        Case-insensitive remote: ![Remote](HTTPS://example.com/banner.png)
        Angle destination: [Guide](<assets/My Note (1).md>)
        Bogus data scheme: ![bad](data:image/png+xml,<svg></svg>)

        [angle-ref]: <https://example.com/docs_(v2)>
        """

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(
                title: "Links & Images",
                documentBaseURL: noteURL,
                inlineRichAssets: false
            )
        )

        XCTAssertFalse(html.contains("\u{0000}"))
        XCTAssertFalse(html.contains("PH0"))
        XCTAssertTrue(html.contains("<a href=\"https://leafspan.app/guide\"><img src=\"file:///tmp/LeafspanVault/Notes/assets/Screen%20Shot.png\" alt=\"Diagram\"></a>"))
        XCTAssertFalse(html.contains("%2520"))
        XCTAssertTrue(html.contains("<a href=\"https://en.wikipedia.org/wiki/Markdown_(software)\"><code>renderHTML</code></a>"))
        XCTAssertTrue(html.contains("<a href=\"https://example.com/docs_(v2)\"><strong>Read More</strong></a>"))
        XCTAssertTrue(html.contains("<img src=\"HTTPS://example.com/banner.png\" alt=\"Remote\">"))
        XCTAssertTrue(html.contains("<a href=\"assets/My%20Note%20(1).md\">Guide</a>") || html.contains("<a href=\"assets/My Note (1).md\">Guide</a>"))
        XCTAssertFalse(html.contains("data:image/png+xml"))
    }

    func testUTF8BOMFrontmatterDisplayMathBoundsAndMermaidIsolation() {
        let md = "\u{FEFF}---\n" + """
        title: BOM Note
        tags: [export, math]
        ---

        $$$$

        ```mermaid
        invalid -->
        ```

        ```mermaid
        flowchart TD
          A --> B
        ```

        Trailing unclosed $$ should stay prose
        After prose stays visible.
        """

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(title: "BOM & Math", inlineRichAssets: false)
        )

        XCTAssertTrue(html.contains("<span>tags: export, math</span>"))
        XCTAssertFalse(html.contains("<p>title: BOM Note"))
        XCTAssertTrue(html.contains("<p>Trailing unclosed $$ should stay prose After prose stays visible.</p>"))
        XCTAssertTrue(html.contains("try {\n          const { svg } = await mermaid.render") || html.contains("catch (diagramErr)"))
    }

    func testUTF8BOMWithoutFrontmatterYAMLEdgeCasesCurrencyRangesAndEscapes() {
        let md = "\u{FEFF}# Heading After BOM\n\n" + """
        Budget ranges $100-$200, $100–$200, $50/$100, and ($100) vs math $x^2$ and \\\\$z^2$ vs \\$w^2$.
        Escaped delimiters: \\[not link](https://example.com), \\![not img](a.png), \\[[not wiki]], \\![[not embed]].
        Reference image: ![Architecture][arch-img] and space ref [Space PDF][space-pdf].

        [arch-img]: assets/diagram.png
        [space-pdf]: <assets/My Study.pdf#page=3>
        """

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(
                title: "BOM & Edge Cases",
                documentBaseURL: URL(fileURLWithPath: "/tmp/Vault/Note.md"),
                inlineRichAssets: false
            )
        )

        XCTAssertTrue(html.contains("<h1>Heading After BOM</h1>"), "BOM broke H1 heading: \(html)")
        XCTAssertFalse(html.contains("\u{FEFF}"))
        XCTAssertTrue(html.contains("$100-$200, $100–$200, $50/$100, and ($100)"))
        XCTAssertFalse(html.contains("data-math=\"100-\""))
        XCTAssertTrue(html.contains("<span class=\"leafspan-math-inline\" data-math=\"x^2\">x^2</span>"))
        XCTAssertTrue(html.contains("<span class=\"leafspan-math-inline\" data-math=\"z^2\">z^2</span>"))
        XCTAssertTrue(html.contains("\\$w^2$"))
        XCTAssertFalse(html.contains("<a href=\"https://example.com\">not link</a>"))
        XCTAssertFalse(html.contains("<img src=\"file:///tmp/Vault/a.png\""))
        XCTAssertFalse(html.contains("<span class=\"wikilink\">not wiki</span>"))
        XCTAssertFalse(html.contains("<span class=\"wikilink\">not embed</span>"))
        XCTAssertTrue(html.contains("<img src=\"file:///tmp/Vault/assets/diagram.png\" alt=\"Architecture\">"))
        XCTAssertFalse(html.contains("!<a"))
        XCTAssertTrue(html.contains("<span class=\"pdf-cite\" title=\"assets/My Study.pdf#page=3\">↗ Space PDF</span>"))

        let yamlMD = """
        ---
        author: "Ada \\"Lovelace\\"" # inline comment
        tags: ["release, v1", swift]
        ---

        Body
        """
        let yamlHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: yamlMD,
            options: LeafspanMarkdownExportOptions(title: "YAML Edge", inlineRichAssets: false)
        )
        XCTAssertTrue(yamlHTML.contains("<span>author: Ada \"Lovelace\"</span>"))
        XCTAssertTrue(yamlHTML.contains("<span>tags: release, v1, swift</span>"))
    }

    func testSanitizesMaliciousThemeColorsAndLocksKaTeXTrust() {
        let maliciousTheme = LeafspanCommunityTheme(
            id: "unsafe-test",
            name: "Unsafe Test",
            colors: .init(
                canvas: .init(
                    light: "#FFFFFF; } </style><script>alert(1)</script>",
                    dark: "javascript:alert(2)"
                ),
                ink: .init(
                    light: "#111111', x: alert(3), y: '",
                    dark: "red; background:url(https://evil.test)"
                ),
                codeBackground: .init(
                    light: "#F6F8FA';alert(4);//",
                    dark: "#abc"
                ),
                link: .init(
                    light: "expression(alert(5))",
                    dark: "#7AA2F7"
                )
            ),
            chrome: .init(
                toolbarSurface: .init(light: "#FFFFFF", dark: "#111318"),
                glassTint: .init(light: "#FFFFFF", dark: "#111318"),
                accent: .init(
                    light: "#2E7DE9';window.__pwned=1;//",
                    dark: "#1A2B3C"
                )
            ),
            typography: .init(),
            blocks: .init()
        )

        let md = """
        Inline $x + 1$

        $$
        y = 2
        $$

        ```mermaid
        flowchart LR
          A --> B
        ```
        """

        let lightHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(
                title: "Theme Security Light",
                theme: maliciousTheme,
                isDark: false,
                inlineRichAssets: false
            )
        )
        XCTAssertFalse(lightHTML.contains("</style><script>alert(1)</script>"))
        XCTAssertFalse(lightHTML.contains("alert(3)"))
        XCTAssertFalse(lightHTML.contains("alert(4)"))
        XCTAssertFalse(lightHTML.contains("expression(alert(5))"))
        XCTAssertFalse(lightHTML.contains("window.__pwned"))
        XCTAssertTrue(lightHTML.contains("--bg: #FFFFFF;"))
        XCTAssertTrue(lightHTML.contains("--surface: #F6F8FA;"))
        XCTAssertTrue(lightHTML.contains("--ink: #1F2328;"))
        XCTAssertTrue(lightHTML.contains("--accent: #2E7DE9;"))
        XCTAssertTrue(lightHTML.contains("katex.render(expr, el, { displayMode: true, throwOnError: false, trust: false });"))
        XCTAssertTrue(lightHTML.contains("katex.render(expr, el, { displayMode: false, throwOnError: false, trust: false });"))
        XCTAssertTrue(lightHTML.contains("securityLevel: 'strict'"))

        let darkHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(
                title: "Theme Security Dark",
                theme: maliciousTheme,
                isDark: true,
                inlineRichAssets: false
            )
        )
        XCTAssertFalse(darkHTML.contains("javascript:alert(2)"))
        XCTAssertFalse(darkHTML.contains("evil.test"))
        XCTAssertTrue(darkHTML.contains("--bg: #111318;"))
        XCTAssertTrue(darkHTML.contains("--surface: #abc;"))
        XCTAssertTrue(darkHTML.contains("--ink: #E6E8EC;"))
        XCTAssertTrue(darkHTML.contains("--accent: #1A2B3C;"))
    }

    func testTrimsWhitespaceInResolvedImageURLsAndAcceptsValidHexLengths() {
        let theme = LeafspanCommunityTheme(
            id: "hex-lengths-test",
            name: "Hex Lengths Test",
            colors: .init(
                canvas: .init(light: "  #0F8  ", dark: "#11223344"),
                ink: .init(light: "#1234", dark: "#E6E8EC"),
                codeBackground: .init(light: "#F6F8FA", dark: "#1B1F27"),
                link: .init(light: "#2E7DE9", dark: "#7AA2F7")
            ),
            typography: .init(),
            blocks: .init()
        )
        let md = """
        ![Remote](<  https://example.com/trimmed.png  >)
        ![InlineData](<  data:image/png;base64,iVBORw0KGgo=  >)
        ![RefRemote][padded-ref]

        [padded-ref]: <  HTTPS://example.com/ref.png  >
        """
        let noteURL = URL(fileURLWithPath: "/tmp/LeafspanVault/Notes/Study.md")
        let lightHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(
                title: "Trimmed URLs Light",
                theme: theme,
                isDark: false,
                documentBaseURL: noteURL,
                inlineRichAssets: false
            )
        )
        XCTAssertTrue(lightHTML.contains("--bg: #0F8;"))
        XCTAssertTrue(lightHTML.contains("--ink: #1234;"))
        XCTAssertTrue(lightHTML.contains("<img src=\"https://example.com/trimmed.png\" alt=\"Remote\">"))
        XCTAssertTrue(lightHTML.contains("<img src=\"data:image/png;base64,iVBORw0KGgo=\" alt=\"InlineData\">"))
        XCTAssertTrue(lightHTML.contains("<img src=\"HTTPS://example.com/ref.png\" alt=\"RefRemote\">"))
        XCTAssertFalse(lightHTML.contains("file:///tmp/LeafspanVault/Notes/%20%20"))

        let darkHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(
                title: "Trimmed URLs Dark",
                theme: theme,
                isDark: true,
                documentBaseURL: noteURL,
                inlineRichAssets: false
            )
        )
        XCTAssertTrue(darkHTML.contains("--bg: #11223344;"))
    }

    func testInlineRichAssetsEmbedsLocalRasterImagesAndEnforcesSecurityAndBudgetGuards() throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-html-inline-img-\(UUID().uuidString)", isDirectory: true)
        let noteDir = rootDir.appendingPathComponent("Vault/Notes", isDirectory: true)
        let attachDir = noteDir.appendingPathComponent("attachments", isDirectory: true)
        let outsideDir = rootDir.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: attachDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let jpgBytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        let webpBytes = Data("RIFF\u{00}\u{00}\u{00}\u{00}WEBP".utf8)
        let outsideBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02, 0x03])

        let pngFile = attachDir.appendingPathComponent("Screen Shot.png")
        let jpgFile = attachDir.appendingPathComponent("photo.JPG")
        let webpFile = attachDir.appendingPathComponent("banner.webp")
        let svgFile = attachDir.appendingPathComponent("icon.svg")
        let outsideFile = outsideDir.appendingPathComponent("secret.png")
        let symlinkFile = attachDir.appendingPathComponent("escape.png")
        let cloudPlaceholder = attachDir.appendingPathComponent(".evicted.png.icloud")

        try pngBytes.write(to: pngFile)
        try jpgBytes.write(to: jpgFile)
        try webpBytes.write(to: webpFile)
        try Data("<svg onload=alert(1)></svg>".utf8).write(to: svgFile)
        try outsideBytes.write(to: outsideFile)
        try FileManager.default.createSymbolicLink(at: symlinkFile, withDestinationURL: outsideFile)
        try Data().write(to: cloudPlaceholder)

        let noteURL = noteDir.appendingPathComponent("Study.md")
        let md = """
        Inline encoded: ![Chart](attachments/Screen%20Shot.png)
        Repeated encoded: ![Chart Again](attachments/Screen%20Shot.png)
        Reference JPEG: ![Photo][ref-jpg]
        Angle WebP: ![Banner](<attachments/banner.webp>)
        Unsupported SVG: ![Vector](attachments/icon.svg)
        Traversal outside: ![Escape](../../Outside/secret.png)
        Symlink outside: ![Link](attachments/escape.png)
        Evicted cloud: ![Cloud](attachments/evicted.png)
        Remote stays remote: ![Remote](https://example.com/a.png)

        [ref-jpg]: attachments/photo.JPG
        """

        let standaloneHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(
                title: "Standalone Images",
                documentBaseURL: noteURL,
                richAssetsDirectory: nil,
                inlineRichAssets: true
            )
        )

        XCTAssertTrue(standaloneHTML.contains("data:image/png;base64,\(pngBytes.base64EncodedString())"))
        XCTAssertTrue(standaloneHTML.contains("data:image/jpeg;base64,\(jpgBytes.base64EncodedString())"))
        XCTAssertTrue(standaloneHTML.contains("data:image/webp;base64,\(webpBytes.base64EncodedString())"))
        XCTAssertFalse(standaloneHTML.contains("data:image/svg+xml"))
        XCTAssertFalse(standaloneHTML.contains(outsideBytes.base64EncodedString()))
        XCTAssertFalse(standaloneHTML.contains("file://\(pngFile.path)"))
        XCTAssertTrue(standaloneHTML.contains("src=\"https://example.com/a.png\""))

        // Non-inline render mode keeps file:// URLs intact for local WKWebView rendering.
        let renderHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(
                title: "WebView Images",
                documentBaseURL: noteURL,
                richAssetsDirectory: nil,
                inlineRichAssets: false
            )
        )
        XCTAssertFalse(renderHTML.contains("data:image/png;base64,\(pngBytes.base64EncodedString())"))
        XCTAssertTrue(renderHTML.contains("Screen%20Shot.png"))

        // Without documentBaseURL, file:// URLs are never read from disk.
        let noBaseHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: "![Abs](\(pngFile.absoluteString))",
            options: LeafspanMarkdownExportOptions(
                title: "No Base URL",
                documentBaseURL: nil,
                richAssetsDirectory: nil,
                inlineRichAssets: true
            )
        )
        XCTAssertFalse(noBaseHTML.contains("data:image/png;base64"))

        // Budget enforcement caches repeated images and rejects oversized assets.
        let inliner = LeafspanMarkdownHTMLAssetInliner(maxSingleImageBytes: 7, maxTotalBytes: 8)
        XCTAssertNil(inliner.inlineDataURIIfSafe(for: "attachments/Screen%20Shot.png", baseURL: noteURL)) // 8 bytes > maxSingle 7
        XCTAssertNotNil(inliner.inlineDataURIIfSafe(for: "attachments/photo.JPG", baseURL: noteURL)) // 6 bytes <= 7, remaining 2
        XCTAssertNotNil(inliner.inlineDataURIIfSafe(for: "attachments/photo.JPG", baseURL: noteURL)) // cached hit
        XCTAssertNil(inliner.inlineDataURIIfSafe(for: "attachments/banner.webp", baseURL: noteURL)) // exceeds remaining 2 bytes
    }

    func testInlineLocalImagesWithoutInliningRichAssetsKeepsExternalScriptsAndEmbedsLocalImages() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-html-split-inline-\(UUID().uuidString)", isDirectory: true)
        let richDir = root.appendingPathComponent("rich-assets", isDirectory: true)
        let noteDir = root.appendingPathComponent("note", isDirectory: true)
        let attachDir = noteDir.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: richDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: attachDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data("/* katex css */".utf8).write(to: richDir.appendingPathComponent("katex.min.css"))
        try Data("/* katex js */".utf8).write(to: richDir.appendingPathComponent("katex.min.js"))
        try Data("/* mermaid js */".utf8).write(to: richDir.appendingPathComponent("mermaid.min.js"))

        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try pngBytes.write(to: attachDir.appendingPathComponent("diagram.png"))
        let noteURL = noteDir.appendingPathComponent("Note.md")

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: "Math $x^2$\n\n```mermaid\ngraph TD;\nA-->B;\n```\n\n![Diagram](attachments/diagram.png)",
            options: LeafspanMarkdownExportOptions(
                title: "WebView PDF",
                documentBaseURL: noteURL,
                richAssetsDirectory: richDir,
                inlineRichAssets: false,
                inlineLocalImages: true
            )
        )

        XCTAssertTrue(html.contains("data:image/png;base64,\(pngBytes.base64EncodedString())"))
        XCTAssertFalse(html.contains("file://"))
        XCTAssertTrue(html.contains("<link rel=\"stylesheet\" href=\"katex.min.css\">"))
        XCTAssertTrue(html.contains("<script src=\"katex.min.js\"></script>"))
        XCTAssertTrue(html.contains("<script src=\"mermaid.min.js\"></script>"))
        XCTAssertFalse(html.contains("/* katex js */"))
    }

    func testDarkPrintPreservesDarkTokensAndV3ThemeTokensRenderFaithfully() {
        let v3Theme = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "lapis-v3-export",
            name: "Lapis Export",
            colors: .init(
                canvas: .init(light: "#FAFBFD", dark: "#151A22"),
                ink: .init(light: "#263242", dark: "#DFE6F0"),
                codeBackground: .init(light: "#EEF2F7", dark: "#1F2633"),
                link: .init(light: "#2F5F98", dark: "#7FB2F0")
            ),
            chrome: .init(
                toolbarSurface: .init(light: "#F1F4F9", dark: "#10141B"),
                glassTint: .init(light: "#EDF1F7", dark: "#1D2430"),
                accent: .init(light: "#2F5F98", dark: "#7FB2F0")
            ),
            typography: .init(
                fontDesign: "serif",
                bodySize: 17,
                heading1: 2.1,
                heading2: 1.5,
                heading3: 1.25,
                headingWeight: "bold",
                lineSpacing: 0.45,
                pageWidth: 840,
                codePadding: 18,
                codeCorner: 12,
                headingFontName: "Source Serif 4",
                bodyFontName: "PingFang SC",
                codeFontName: "JetBrains Mono",
                headingLetterSpacing: 0.02,
                bodyLetterSpacing: 0.01,
                heading1Alignment: "center",
                heading1Weight: "bold",
                heading2Weight: "semibold",
                heading3Weight: "medium"
            ),
            blocks: .init(
                quoteRuleWidth: 4,
                quoteOpacity: 0.9,
                quoteItalic: true,
                headingColor: .init(light: "#1E4678", dark: "#9AC5F8"),
                heading1RuleStyle: "underlined",
                heading2RuleStyle: "accentBar",
                headingRuleColor: .init(light: "#B8CBE0", dark: "#32445C"),
                blockquoteBackground: .init(light: "#EFF4FA", dark: "#1A2230"),
                blockquoteBorderColor: .init(light: "#2F5F98", dark: "#7FB2F0"),
                blockquoteCornerRadius: 14,
                inlineCodeColor: .init(light: "#204068", dark: "#B9D7FA"),
                inlineCodeBorder: .init(light: "#CFDCEB", dark: "#304156"),
                tableHeaderBackground: .init(light: "#E6EEF7", dark: "#222C3B"),
                tableStripeBackground: .init(light: "#F5F8FC", dark: "#19202B"),
                tableBorderColor: .init(light: "#C9D7E8", dark: "#2C394C"),
                horizontalRuleColor: .init(light: "#D0DCEB", dark: "#2D3B4E"),
                listMarkerColor: .init(light: "#2F5F98", dark: "#7FB2F0"),
                linkUnderlinePolicy: "subtle"
            )
        )

        let lightHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: "# Title\n\n## Section\n\n> Quote\n\n[Link](https://example.com)",
            options: LeafspanMarkdownExportOptions(
                title: "Lapis Light",
                theme: v3Theme,
                isDark: false,
                richAssetsDirectory: nil
            )
        )
        XCTAssertTrue(lightHTML.contains("--heading-color: #1E4678;"))
        XCTAssertTrue(lightHTML.contains("--bq-bg: #EFF4FA;"))
        XCTAssertTrue(lightHTML.contains("--list-marker: #2F5F98;"))
        XCTAssertTrue(lightHTML.contains("max-width: 840px;"))
        XCTAssertTrue(lightHTML.contains("font-size: 17px;"))
        XCTAssertTrue(lightHTML.contains("\"PingFang SC\", Georgia"))
        XCTAssertTrue(lightHTML.contains("\"Source Serif 4\""))
        XCTAssertTrue(lightHTML.contains("\"JetBrains Mono\""))
        XCTAssertTrue(lightHTML.contains("text-align: center;"))
        XCTAssertTrue(lightHTML.contains("h2 { font-size: 1.5em; font-weight: 600; border-left: 3.5px solid var(--accent);"))
        XCTAssertTrue(lightHTML.contains("border-left: 4px solid var(--bq-border);"))
        XCTAssertTrue(lightHTML.contains("border-radius: 0 14px 14px 0;"))
        XCTAssertTrue(lightHTML.contains("font-style: italic;"))
        XCTAssertTrue(lightHTML.contains("border: 1px solid #CFDCEB;"))
        XCTAssertTrue(lightHTML.contains("tbody tr:nth-child(even) td { background: #F5F8FC; }"))
        XCTAssertTrue(lightHTML.contains("text-decoration: underline;"))
        XCTAssertTrue(lightHTML.contains("html, body { background: #FFFFFF; color: #1F2328;"))

        let darkHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: "# Dark Title\n\nBody",
            options: LeafspanMarkdownExportOptions(
                title: "Lapis Dark",
                theme: v3Theme,
                isDark: true,
                richAssetsDirectory: nil
            )
        )
        XCTAssertTrue(darkHTML.contains("--bg: #151A22;"))
        XCTAssertTrue(darkHTML.contains("--heading-color: #9AC5F8;"))
        XCTAssertTrue(darkHTML.contains("--link-color: #7FB2F0;"))
        XCTAssertTrue(darkHTML.contains("print-color-adjust: exact;"))
        XCTAssertFalse(darkHTML.contains("html, body { background: #FFFFFF; color: #1F2328;"))
    }

    func testV3HeadingTransformH4ToH6CodeScalesQuoteOpacitySpacingAndDistinctLinkColor() {
        let customTheme = LeafspanCommunityTheme(
            formatVersion: 3,
            id: "editorial-parity",
            name: "Editorial Parity",
            colors: .init(
                canvas: .init(light: "#FAF8F3", dark: "#181614"),
                ink: .init(light: "#231F1B", dark: "#EAE3DA"),
                codeBackground: .init(light: "#EFECE4", dark: "#25221E"),
                link: .init(light: "#1E5F9E", dark: "#79B8FF")
            ),
            chrome: .init(
                toolbarSurface: .init(light: "#F2EFE7", dark: "#141210"),
                glassTint: .init(light: "#ECE8DF", dark: "#201D1A"),
                accent: .init(light: "#A65E33", dark: "#E8B18C")
            ),
            typography: .init(
                paragraphSpacing: 1.4,
                headingSpacing: 1.85,
                quoteInset: 20,
                listSpacing: 0.45,
                headingTransform: "uppercase",
                heading4: 1.14,
                heading5: 1.06,
                heading6: 1.01
            ),
            blocks: .init(
                quoteOpacity: 0.72,
                inlineCodeScale: 0.82,
                codeBlockScale: 0.94
            )
        )

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: "# One\n\n#### Four\n\n> Quoted\n\n`inline`\n\n```\nblock\n```\n\n- item",
            options: LeafspanMarkdownExportOptions(
                title: "Parity",
                theme: customTheme,
                isDark: false,
                richAssetsDirectory: nil
            )
        )

        XCTAssertTrue(html.contains("--accent: #A65E33;"))
        XCTAssertTrue(html.contains("--link-color: #1E5F9E;"))
        XCTAssertTrue(html.contains("a { color: var(--link-color);"))
        XCTAssertTrue(html.contains("h1 { font-size: 1.9em; font-weight: 600; margin-top: 0; text-transform: uppercase; }"))
        XCTAssertTrue(html.contains("h2 { font-size: 1.45em; font-weight: 600; text-transform: uppercase; }"))
        XCTAssertTrue(html.contains("h3 { font-size: 1.2em; font-weight: 600; text-transform: uppercase; }"))
        XCTAssertTrue(html.contains("h4 { font-size: 1.14em; }"))
        XCTAssertTrue(html.contains("h5 { font-size: 1.06em; }"))
        XCTAssertTrue(html.contains("h6 { font-size: 1.01em; }"))
        XCTAssertFalse(html.contains("h4 { font-size: 1.14em; text-transform: uppercase;"))
        XCTAssertTrue(html.contains("margin: 1.85em 0 0.55em;"))
        XCTAssertTrue(html.contains("p { margin: 1.05em 0; }"))
        XCTAssertTrue(html.contains("padding: 0.5em 20px;"))
        XCTAssertTrue(html.contains("color: color-mix(in srgb, var(--ink) 72%, transparent);"))
        XCTAssertTrue(html.contains("font-size: 0.82em;"))
        XCTAssertTrue(html.contains("font-size: 0.94em;"))
        XCTAssertTrue(html.contains("li { margin: 0.45em 0; }"))

        let unthemedHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: "# Default\n\n> Quote",
            options: LeafspanMarkdownExportOptions(title: "Default", theme: nil, isDark: false, richAssetsDirectory: nil)
        )
        XCTAssertTrue(unthemedHTML.contains("color: var(--muted);"))
        XCTAssertTrue(unthemedHTML.contains("padding: 0.5em 1em;"))
        XCTAssertTrue(unthemedHTML.contains("h4 { font-size: 1.08em; }"))
        XCTAssertTrue(unthemedHTML.contains("h5 { font-size: 1.02em; }"))
        XCTAssertTrue(unthemedHTML.contains("h6 { font-size: 1em; }"))
    }

    func testCalloutsSupportCanonicalKindsAliasesCustomTitlesFoldingNestingAndEscaping() {
        let md = """
        > [!NOTE]
        > Basic note body.

        > [!TIP] **Pro** Tip with $x^2$
        > Use offline export.

        > [!WARNING]- Collapsed warning
        > Hidden until expanded.

        > [!INFO]+ Expanded info
        > Always visible initially.
        >
        > > [!DANGER] Nested alert
        > > Check <script>alert(1)</script>

        > [!IMPORTANT]
        > Key detail.

        > [!CAUTION]
        > Destructive action.
        """

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(title: "Callouts", inlineRichAssets: false)
        )

        XCTAssertTrue(html.contains("<aside class=\"leafspan-callout leafspan-callout-note\" data-callout-kind=\"note\" role=\"note\"><div class=\"leafspan-callout-title\">Note</div><div class=\"leafspan-callout-body\"><p>Basic note body.</p></div></aside>"))
        XCTAssertTrue(html.contains("<aside class=\"leafspan-callout leafspan-callout-tip\" data-callout-kind=\"tip\" role=\"note\"><div class=\"leafspan-callout-title\"><strong>Pro</strong> Tip with <span class=\"leafspan-math-inline\""))
        XCTAssertTrue(html.contains("<details class=\"leafspan-callout leafspan-callout-warning\" data-callout-kind=\"warning\"><summary class=\"leafspan-callout-title\">Collapsed warning</summary><div class=\"leafspan-callout-body\"><p>Hidden until expanded.</p></div></details>"))
        XCTAssertTrue(html.contains("<details class=\"leafspan-callout leafspan-callout-note\" data-callout-kind=\"info\" open><summary class=\"leafspan-callout-title\">Expanded info</summary>"))
        XCTAssertTrue(html.contains("<aside class=\"leafspan-callout leafspan-callout-caution\" data-callout-kind=\"danger\" role=\"note\"><div class=\"leafspan-callout-title\">Nested alert</div>"))
        XCTAssertTrue(html.contains("leafspan-callout-important"))
        XCTAssertTrue(html.contains("leafspan-callout-caution"))
        XCTAssertTrue(html.contains(".leafspan-callout-tip"))
        XCTAssertFalse(html.contains("<script>alert(1)</script>"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
    }

    func testWikiEmbedImagesResolveInlineAndEnforceSecurityGuards() throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-html-wiki-embed-\(UUID().uuidString)", isDirectory: true)
        let noteDir = rootDir.appendingPathComponent("Vault/Notes", isDirectory: true)
        let attachDir = noteDir.appendingPathComponent("attachments", isDirectory: true)
        let outsideDir = rootDir.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: attachDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let webpBytes = Data("RIFF\u{00}\u{00}\u{00}\u{00}WEBP".utf8)
        let outsideFile = outsideDir.appendingPathComponent("secret.png")
        try pngBytes.write(to: attachDir.appendingPathComponent("Screen Shot.png"))
        try webpBytes.write(to: attachDir.appendingPathComponent("banner.webp"))
        try pngBytes.write(to: outsideFile)
        try FileManager.default.createSymbolicLink(
            at: attachDir.appendingPathComponent("escape.png"),
            withDestinationURL: outsideFile
        )

        let noteURL = noteDir.appendingPathComponent("Embeds.md")
        let md = """
        Image default alt: ![[attachments/Screen Shot.png]]
        Image custom alt: ![[attachments/banner.webp|Hero Banner]]
        Traversal blocked: ![[../../Outside/secret.png]]
        Symlink blocked: ![[attachments/escape.png]]
        Unsafe scheme: ![[javascript:alert(1).png]]
        Leafnote preserved: ![[Diagram.leafnote|Flow]]
        Regular wiki preserved: [[attachments/Screen Shot.png]]
        """

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(
                title: "Wiki Embeds",
                documentBaseURL: noteURL,
                richAssetsDirectory: nil,
                inlineRichAssets: false,
                inlineLocalImages: true
            )
        )

        let pngURI = "data:image/png;base64,\(pngBytes.base64EncodedString())"
        let webpURI = "data:image/webp;base64,\(webpBytes.base64EncodedString())"
        XCTAssertTrue(html.contains("<img src=\"\(pngURI)\" alt=\"Screen Shot\">"))
        XCTAssertTrue(html.contains("<img src=\"\(webpURI)\" alt=\"Hero Banner\">"))
        XCTAssertFalse(html.contains("data:image/png;base64,\(pngBytes.base64EncodedString())\" alt=\"secret\""))
        XCTAssertFalse(html.contains("data:image/png;base64,\(pngBytes.base64EncodedString())\" alt=\"escape\""))
        XCTAssertFalse(html.contains("src=\"javascript:"))
        XCTAssertFalse(html.contains("href=\"javascript:"))
        XCTAssertTrue(html.contains("<span class=\"wikilink\">Flow</span>"))
        XCTAssertTrue(html.contains("<span class=\"wikilink\">attachments/Screen Shot.png</span>"))
    }

    func testLeafnoteEmbedsRenderPortablePNGSnapshotsAcrossWikiInlineAndReferenceSyntax() throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-html-leafnote-embed-\(UUID().uuidString)", isDirectory: true)
        let noteDir = rootDir.appendingPathComponent("Vault/Notes", isDirectory: true)
        let subDir = noteDir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let page1ID = LeafspanInkPageID(rawValue: "page-1")
        let page2ID = LeafspanInkPageID(rawValue: "page-2")
        let space = LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 840, height: 1188))
        let page1 = LeafspanInkPageDescriptor(id: page1ID, coordinateSpace: space)
        let page2 = LeafspanInkPageDescriptor(id: page2ID, coordinateSpace: space)

        let diagramDescriptor = LeafspanInkDocumentDescriptor(
            pages: [page1, page2],
            layers: [],
            nodes: [
                LeafspanCanvasNode(id: "n1", pageID: page1ID, shape: .rounded, title: "Client", x: 180, y: 160, width: 160, height: 64),
                LeafspanCanvasNode(id: "n2", pageID: page1ID, shape: .database, title: "Server", x: 460, y: 160, width: 160, height: 64),
                LeafspanCanvasNode(id: "n3", pageID: page2ID, shape: .diamond, title: "Page Two Hub", x: 300, y: 260, width: 180, height: 96),
            ],
            connectors: [
                LeafspanCanvasConnector(id: "c1", pageID: page1ID, fromNodeID: "n1", toNodeID: "n2", label: "HTTPS"),
            ]
        )
        try writeLeafnotePackage(at: noteDir.appendingPathComponent("Diagram.leafnote", isDirectory: true), descriptor: diagramDescriptor)
        try writeLeafnotePackage(at: subDir.appendingPathComponent("Flow.leafnote", isDirectory: true), descriptor: diagramDescriptor)

        let emptyDescriptor = LeafspanInkDocumentDescriptor(pages: [page1], layers: [])
        try writeLeafnotePackage(at: noteDir.appendingPathComponent("Empty.leafnote", isDirectory: true), descriptor: emptyDescriptor)

        let noteURL = noteDir.appendingPathComponent("Spec.md")
        let md = """
        Wiki default: ![[Diagram.leafnote]]
        Wiki page 2: ![[Diagram.leafnote#page-2|System Flow]]
        Inline image syntax: ![Architecture](sub/Flow.leafnote#p2)
        Reference image syntax: ![Ref Diagram][diag]
        Empty leafnote fallback: ![[Empty.leafnote]]

        [diag]: Diagram.leafnote
        """

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(
                title: "Leafnote Embeds",
                documentBaseURL: noteURL,
                richAssetsDirectory: nil,
                inlineRichAssets: false,
                inlineLocalImages: true
            )
        )

        XCTAssertTrue(html.contains(".leafspan-leafnote-embed"))
        XCTAssertFalse(html.contains("file://"))
        XCTAssertTrue(html.contains("<span class=\"leafspan-leafnote-caption\">Diagram</span>"))
        XCTAssertTrue(html.contains("<span class=\"leafspan-leafnote-caption\">System Flow</span>"))
        XCTAssertTrue(html.contains("<span class=\"leafspan-leafnote-caption\">Architecture</span>"))
        XCTAssertTrue(html.contains("<span class=\"leafspan-leafnote-caption\">Ref Diagram</span>"))
        XCTAssertTrue(html.contains("<span class=\"wikilink\">Empty.leafnote</span>"))

        let regex = try NSRegularExpression(pattern: #"<img src="data:image/png;base64,([A-Za-z0-9+/=]+)" alt="([^"]*)">"#)
        let nsHTML = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        XCTAssertEqual(matches.count, 4, "Expected 4 rendered .leafnote PNG snapshots")

        var base64ByAlt: [String: String] = [:]
        let pngMagic = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        for match in matches {
            let b64 = nsHTML.substring(with: match.range(at: 1))
            let alt = nsHTML.substring(with: match.range(at: 2))
            let decoded = try XCTUnwrap(Data(base64Encoded: b64), "Invalid base64 PNG for \(alt)")
            XCTAssertTrue(decoded.starts(with: pngMagic), "Expected valid PNG header for \(alt)")
            XCTAssertGreaterThan(decoded.count, 200, "Expected non-trivial rendered PNG for \(alt)")
            base64ByAlt[alt] = b64
        }

        XCTAssertNotNil(base64ByAlt["Diagram"])
        XCTAssertNotNil(base64ByAlt["System Flow"])
        XCTAssertNotEqual(base64ByAlt["Diagram"], base64ByAlt["System Flow"], "Page 1 and Page 2 snapshots should differ")
        XCTAssertEqual(base64ByAlt["Diagram"], base64ByAlt["Ref Diagram"], "Same package+page should produce identical cached PNG")
    }

    func testLeafnoteEmbedsEnforceSecurityGuardsCustomRendererAndCaching() throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-html-leafnote-sec-\(UUID().uuidString)", isDirectory: true)
        let noteDir = rootDir.appendingPathComponent("Vault/Notes", isDirectory: true)
        let outsideDir = rootDir.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: noteDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let page1ID = LeafspanInkPageID(rawValue: "p1")
        let space = LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 840, height: 1188))
        let descriptor = LeafspanInkDocumentDescriptor(
            pages: [LeafspanInkPageDescriptor(id: page1ID, coordinateSpace: space)],
            layers: [],
            nodes: [LeafspanCanvasNode(id: "n1", pageID: page1ID, shape: .rectangle, title: "Safe", x: 200, y: 200)]
        )

        let validPkg = noteDir.appendingPathComponent("Valid.leafnote", isDirectory: true)
        let outsidePkg = outsideDir.appendingPathComponent("Secret.leafnote", isDirectory: true)
        try writeLeafnotePackage(at: validPkg, descriptor: descriptor)
        try writeLeafnotePackage(at: outsidePkg, descriptor: descriptor)

        // Symlinked .leafnote directory escaping outside root
        try FileManager.default.createSymbolicLink(
            at: noteDir.appendingPathComponent("SymlinkDir.leafnote", isDirectory: true),
            withDestinationURL: outsidePkg
        )

        // Symlinked document.json inside an otherwise local .leafnote directory
        let symlinkManifestPkg = noteDir.appendingPathComponent("SymlinkManifest.leafnote", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkManifestPkg, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: symlinkManifestPkg.appendingPathComponent("document.json"),
            withDestinationURL: outsidePkg.appendingPathComponent("document.json")
        )

        let noteURL = noteDir.appendingPathComponent("Security.md")
        let md = """
        First: ![[Valid.leafnote|<script>alert(1)</script>]]
        Second cached: ![[Valid.leafnote|Cached]]
        Traversal: ![[../../Outside/Secret.leafnote]]
        Symlink dir: ![[SymlinkDir.leafnote]]
        Symlink manifest: ![[SymlinkManifest.leafnote]]
        Inline traversal: ![Leak](../../Outside/Secret.leafnote)
        """

        final class RenderCallRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var storage: [(String, Int)] = []

            func record(_ name: String, _ pageIndex: Int) {
                lock.lock()
                storage.append((name, pageIndex))
                lock.unlock()
            }

            var calls: [(String, Int)] {
                lock.lock()
                defer { lock.unlock() }
                return storage
            }
        }

        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02])
        let recorder = RenderCallRecorder()

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: md,
            options: LeafspanMarkdownExportOptions(
                title: "Leafnote Security",
                documentBaseURL: noteURL,
                richAssetsDirectory: nil,
                inlineRichAssets: false,
                inlineLocalImages: true,
                leafnotePreviewRenderer: { packageURL, pageIndex in
                    recorder.record(packageURL.lastPathComponent, pageIndex)
                    return fakePNG
                }
            )
        )

        let renderCalls = recorder.calls
        XCTAssertEqual(renderCalls.count, 1, "Duplicate embeds of Valid.leafnote#0 should hit per-export cache")
        XCTAssertEqual(renderCalls.first?.0, "Valid.leafnote")
        XCTAssertEqual(renderCalls.first?.1, 0)

        let expectedURI = "data:image/png;base64,\(fakePNG.base64EncodedString())"
        XCTAssertTrue(html.contains("<img src=\"\(expectedURI)\" alt=\"&lt;script&gt;alert(1)&lt;/script&gt;\">"))
        XCTAssertTrue(html.contains("<span class=\"leafspan-leafnote-caption\">&lt;script&gt;alert(1)&lt;/script&gt;</span>"))
        XCTAssertFalse(html.contains("<script>alert(1)</script>"))
        XCTAssertTrue(html.contains("<span class=\"wikilink\">../../Outside/Secret.leafnote</span>"))
        XCTAssertTrue(html.contains("<span class=\"wikilink\">SymlinkDir.leafnote</span>"))
        XCTAssertTrue(html.contains("<span class=\"wikilink\">SymlinkManifest.leafnote</span>"))
        XCTAssertTrue(html.contains("<span class=\"wikilink\">Leak</span>"))
        XCTAssertFalse(html.contains("src=\"../../Outside/Secret.leafnote\""))

        // When inlineLocalImages is false, .leafnote embeds should degrade cleanly without emitting broken img tags
        let nonInlineHTML = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: "![[Valid.leafnote|NoInline]] and ![Alt](Valid.leafnote)",
            options: LeafspanMarkdownExportOptions(
                title: "No Inline",
                documentBaseURL: noteURL,
                richAssetsDirectory: nil,
                inlineRichAssets: false,
                inlineLocalImages: false
            )
        )
        XCTAssertFalse(nonInlineHTML.contains("<img"))
        XCTAssertTrue(nonInlineHTML.contains("<span class=\"wikilink\">NoInline</span>"))
        XCTAssertTrue(nonInlineHTML.contains("<span class=\"wikilink\">Alt</span>"))
    }

    private func writeLeafnotePackage(at packageURL: URL, descriptor: LeafspanInkDocumentDescriptor) throws {
        try FileManager.default.createDirectory(at: packageURL, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(descriptor)
        try data.write(to: packageURL.appendingPathComponent("document.json", isDirectory: false), options: .atomic)
    }
}
