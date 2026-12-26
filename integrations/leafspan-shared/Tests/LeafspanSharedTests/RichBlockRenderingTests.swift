import Foundation
import XCTest
@testable import LeafspanShared

final class RichBlockRenderingTests: XCTestCase {
    func testRichBlockKindDetectionNormalizesCaseAndWhitespace() {
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "mermaid"), .mermaid)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "  MERMAID \n"), .mermaid)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "math"), .math)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "latex"), .math)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "TeX"), .math)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "katex"), .math)
        XCTAssertEqual(LeafspanRichBlockKind.detect(language: "leafspan-math"), .math)
        XCTAssertNil(LeafspanRichBlockKind.detect(language: "swift"))
        XCTAssertNil(LeafspanRichBlockKind.detect(language: "   "))
        XCTAssertNil(LeafspanRichBlockKind.detect(language: nil))
    }

    func testRichRenderHTMLEscapesScriptBreakoutAndLineSeparators() {
        let payload = "</script><script>alert(1)</script>\u{2028}\u{2029}"

        for kind in [LeafspanRichBlockKind.math, .mermaid] {
            let html = LeafspanRichRenderHTML.document(
                kind: kind,
                source: payload,
                palette: .light,
                interactionMode: .embedded
            )
            XCTAssertFalse(
                html.contains("</script><script>"),
                "\(kind) HTML must not allow script-tag breakout"
            )
            XCTAssertTrue(html.contains(#"\u003C\/script\u003E"#))
            XCTAssertTrue(html.contains(#"\u003Cscript\u003Ealert(1)\u003C\/script\u003E"#))
            XCTAssertTrue(html.contains(#"\u2028"#))
            XCTAssertTrue(html.contains(#"\u2029"#))
            XCTAssertFalse(html.contains("\u{2028}"))
            XCTAssertFalse(html.contains("\u{2029}"))
        }
    }

    func testSelfContainedSVGExportInjectsNamespaceStyleAndViewBoxBackground() throws {
        let rawSVG = #"<svg viewBox="10, 20 300 150"><g><text>Hi</text></g></svg>"#
        let data = try XCTUnwrap(
            LeafspanDiagramExport.selfContainedSVGData(
                svg: rawSVG,
                background: "#FFFFFF",
                inkColor: "#112233"
            )
        )
        let output = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(output.hasPrefix(#"<?xml version="1.0" encoding="UTF-8"?>"#))
        XCTAssertTrue(output.contains(#"xmlns="http://www.w3.org/2000/svg""#))
        XCTAssertTrue(output.contains(##"<rect x="10" y="20" width="300" height="150" fill="#FFFFFF" stroke="none"/>"##))
        XCTAssertTrue(output.contains("color: #112233 !important;"))
        XCTAssertTrue(output.contains("<g><text>Hi</text></g></svg>"))
    }

    func testSelfContainedSVGExportSkipsLeadingXMLPrologAndPreservesExistingNamespace() throws {
        let rawSVG = #"<?xml version="1.0" encoding="UTF-8"?><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 80 40"></svg>"#
        let data = try XCTUnwrap(
            LeafspanDiagramExport.selfContainedSVGData(
                svg: rawSVG,
                background: "#000000",
                inkColor: "#EEEEEE"
            )
        )
        let output = try XCTUnwrap(String(data: data, encoding: .utf8))

        let prologCount = output.components(separatedBy: "<?xml").count - 1
        let xmlnsCount = output.components(separatedBy: "xmlns=").count - 1
        XCTAssertEqual(prologCount, 1)
        XCTAssertEqual(xmlnsCount, 1)
        XCTAssertTrue(output.contains(##"<rect x="0" y="0" width="80" height="40" fill="#000000" stroke="none"/>"##))
    }

    func testSelfContainedSVGExportRejectsNonSVGAndEscapesStyleAndBackground() throws {
        XCTAssertNil(LeafspanDiagramExport.selfContainedSVGData(svg: "<div>not svg</div>", background: "#FFF"))
        XCTAssertNil(LeafspanDiagramExport.selfContainedSVGData(svg: "<svg", background: "#FFF"))

        let data = try XCTUnwrap(
            LeafspanDiagramExport.selfContainedSVGData(
                svg: #"<svg viewBox="0 0 10 10"></svg>"#,
                background: #"red"><script/>"#,
                inkColor: #"#000</style><script>"#
            )
        )
        let output = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertFalse(output.contains("<script/>"))
        XCTAssertFalse(output.contains("</style><script>"))
        XCTAssertTrue(output.contains("fill=\"#FFFFFF\""))
        XCTAssertTrue(output.contains("color: #22262C !important;"))
        XCTAssertFalse(output.contains("red&quot;"))
        XCTAssertFalse(output.contains("#000&lt;/style&gt;"))
    }

    func testDiagramStyleAndSVGExportSanitizeCSSColorsWhileAllowingComputedRGB() throws {
        let hostileCSS = LeafspanDiagramStyle.css(
            scope: "#root",
            inkColor: "#000; } body { background: url(https://evil.test) }"
        )
        XCTAssertFalse(hostileCSS.contains("evil.test"))
        XCTAssertFalse(hostileCSS.contains("url("))
        XCTAssertTrue(hostileCSS.contains("color: #22262C !important;"))
        XCTAssertTrue(hostileCSS.contains("fill: #22262C !important;"))

        let rgbCSS = LeafspanDiagramStyle.css(scope: "#root", inkColor: "rgb(34, 38, 44)")
        XCTAssertTrue(rgbCSS.contains("color: rgb(34, 38, 44) !important;"))

        let data = try XCTUnwrap(
            LeafspanDiagramExport.selfContainedSVGData(
                svg: #"<svg viewBox="0 0 100 50"></svg>"#,
                background: "rgba(255, 255, 255, 1)",
                inkColor: "rgb(34, 38, 44)"
            )
        )
        let output = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(output.contains("fill=\"rgba(255, 255, 255, 1)\""))
        XCTAssertTrue(output.contains("color: rgb(34, 38, 44) !important;"))
    }

    func testRichRenderHTMLSanitizesPaletteHexColorsAndLocksKaTeXTrust() {
        let hostilePalette = LeafspanRichRenderPalette(
            isDark: false,
            inkHex: "#000;}</style><script>alert(1)</script>",
            accentHex: "#2E7DE9",
            backgroundHex: "#F3F5F7',x:alert(1)//",
            canvasHex: "url(javascript:alert(1))"
        )

        for kind in [LeafspanRichBlockKind.math, .mermaid] {
            let html = LeafspanRichRenderHTML.document(
                kind: kind,
                source: "a + b",
                palette: hostilePalette
            )
            XCTAssertFalse(html.contains("<script>alert(1)</script>"))
            XCTAssertFalse(html.contains("x:alert(1)"))
            XCTAssertFalse(html.contains("javascript:alert(1)"))
            XCTAssertTrue(html.contains(LeafspanRichRenderPalette.light.inkHex))
        }

        let mathHTML = LeafspanRichRenderHTML.document(
            kind: .math,
            source: "E = mc^2",
            palette: .light
        )
        XCTAssertTrue(mathHTML.contains("trust: false"))

        let interactiveMathHTML = LeafspanRichRenderHTML.document(
            kind: .math,
            source: "\\sum_{i=1}^n i = \\frac{n(n+1)}{2}",
            palette: .dark,
            interactionMode: .interactive
        )
        XCTAssertTrue(interactiveMathHTML.contains("trust: false"))
        XCTAssertTrue(interactiveMathHTML.contains("window.__leafspanCanvas"))
        XCTAssertTrue(interactiveMathHTML.contains("fitToViewport"))
        XCTAssertTrue(interactiveMathHTML.contains("getContentRect"))
        XCTAssertTrue(interactiveMathHTML.contains(#"<div id="stage"></div>"#))
    }

    func testSelfContainedSVGExportHandlesTagBoundarySelfClosingAndViewBoxValidation() throws {
        XCTAssertNil(LeafspanDiagramExport.selfContainedSVGData(svg: "<svgx></svgx>", background: "#FFF"))

        let selfClosing = try XCTUnwrap(
            LeafspanDiagramExport.selfContainedSVGData(
                svg: "<svg viewBox='5 10 100 50' data-xmlns='nope'/>",
                background: "#FFF' onload='alert(1)"
            )
        )
        let selfClosingOut = try XCTUnwrap(String(data: selfClosing, encoding: .utf8))
        XCTAssertTrue(selfClosingOut.contains(#"xmlns="http://www.w3.org/2000/svg""#))
        XCTAssertTrue(selfClosingOut.contains(##"<rect x="5" y="10" width="100" height="50" fill="#FFFFFF" stroke="none"/>"##))
        XCTAssertFalse(selfClosingOut.contains("onload="))
        XCTAssertTrue(selfClosingOut.hasSuffix("</svg>"))
        XCTAssertFalse(selfClosingOut.contains("/><style>"))

        let badViewBox = try XCTUnwrap(
            LeafspanDiagramExport.selfContainedSVGData(
                svg: #"<svg viewBox="0 0 NaN 10"></svg>"#,
                background: "#FFF"
            )
        )
        let badViewBoxOut = try XCTUnwrap(String(data: badViewBox, encoding: .utf8))
        XCTAssertTrue(badViewBoxOut.contains(##"<rect x="0" y="0" width="100%" height="100%" fill="#FFF" stroke="none"/>"##))

        let prefixedViewBox = try XCTUnwrap(
            LeafspanDiagramExport.selfContainedSVGData(
                svg: #"<svg data-viewBox="5 10 100 50"></svg>"#,
                background: "#FFF"
            )
        )
        let prefixedViewBoxOut = try XCTUnwrap(String(data: prefixedViewBox, encoding: .utf8))
        XCTAssertTrue(prefixedViewBoxOut.contains(##"<rect x="0" y="0" width="100%" height="100%" fill="#FFF" stroke="none"/>"##))

        let negativeViewBox = try XCTUnwrap(
            LeafspanDiagramExport.selfContainedSVGData(
                svg: #"<svg viewBox="0 0 -10 20"></svg>"#,
                background: "#FFF"
            )
        )
        let negativeViewBoxOut = try XCTUnwrap(String(data: negativeViewBox, encoding: .utf8))
        XCTAssertTrue(negativeViewBoxOut.contains(##"<rect x="0" y="0" width="100%" height="100%" fill="#FFF" stroke="none"/>"##))
    }

    func testEmbeddedMermaidHeightReportIncludesRootVerticalPadding() {
        let embeddedHTML = LeafspanRichRenderHTML.document(
            kind: .mermaid,
            source: "flowchart LR\nA --> B\nA --> C",
            palette: .light,
            interactionMode: .embedded
        )
        XCTAssertTrue(embeddedHTML.contains("const isInteractive = false;"))
        XCTAssertTrue(embeddedHTML.contains("getComputedStyle(root)"))
        XCTAssertTrue(embeddedHTML.contains("Math.max(root.getBoundingClientRect().height, svgHeightWithPadding)"))
        XCTAssertTrue(embeddedHTML.contains("padding: 18px 14px;"))
    }

    func testEmbeddedMermaidFitsContainerWidthAndInteractiveMathHasZeroStagePadding() {
        let embeddedMermaid = LeafspanRichRenderHTML.document(
            kind: .mermaid,
            source: "flowchart LR\nA --> B --> C --> D",
            palette: .light,
            interactionMode: .embedded
        )
        XCTAssertTrue(embeddedMermaid.contains("width: 100%;"))
        XCTAssertFalse(embeddedMermaid.contains("width: max-content;"))
        XCTAssertTrue(embeddedMermaid.contains("useWidth: ganttWidth"))
        XCTAssertTrue(embeddedMermaid.contains("const ganttMinWidth = isInteractive ? 960 : 720;"))
        XCTAssertTrue(embeddedMermaid.contains("rendered.querySelectorAll('line.today')"))
        XCTAssertTrue(embeddedMermaid.contains("rendered.querySelectorAll('.grid .tick')"))
        XCTAssertTrue(embeddedMermaid.contains("rendered.style.maxWidth = `min(100%, ${finalW}px)`;"))
        XCTAssertTrue(embeddedMermaid.contains("taskTextColor: '#22262C'"))

        let interactiveMath = LeafspanRichRenderHTML.document(
            kind: .math,
            source: "E = mc^2",
            palette: .dark,
            interactionMode: .interactive
        )
        XCTAssertTrue(interactiveMath.contains("padding: 0;"))
        XCTAssertFalse(interactiveMath.contains("padding: 16px 24px;"))
        XCTAssertTrue(interactiveMath.contains("touchstart"))
        XCTAssertTrue(interactiveMath.contains("touchmove"))
        XCTAssertTrue(interactiveMath.contains("pinchActive"))

        let interactiveMermaid = LeafspanRichRenderHTML.document(
            kind: .mermaid,
            source: "gantt\n    title Plan\n    section A\n    Task 1 :a1, 2026-01-01, 5d",
            palette: .dark,
            interactionMode: .interactive
        )
        XCTAssertTrue(interactiveMermaid.contains("window.__leafspanCanvas"))
        XCTAssertTrue(interactiveMermaid.contains("touchstart"))
        XCTAssertTrue(interactiveMermaid.contains("pinchActive"))
        XCTAssertTrue(interactiveMermaid.contains("useWidth: ganttWidth"))
        XCTAssertTrue(interactiveMermaid.contains("taskTextColor: '#E6E8EC'"))
        XCTAssertTrue(interactiveMermaid.contains("todayLineColor: '#7AA2F7'"))
    }

    func testSnapshotCropRectClampsPannedAndZoomedBoundsSafely() {
        let viewport = CGRect(x: 0, y: 0, width: 800, height: 600)

        let normal = LeafspanDiagramExport.snapshotCropRect(
            x: 100.4,
            y: 80.2,
            width: 300.1,
            height: 200.4,
            padding: 8,
            viewportBounds: viewport
        )
        XCTAssertEqual(normal, CGRect(x: 92, y: 72, width: 317, height: 217))

        // Panned partially off-left/top and overflowing right edge must clamp inside viewport.
        let panned = LeafspanDiagramExport.snapshotCropRect(
            x: -50,
            y: -20,
            width: 900,
            height: 400,
            padding: 8,
            viewportBounds: viewport
        )
        XCTAssertEqual(panned, CGRect(x: 0, y: 0, width: 800, height: 388))

        // Completely off-screen or degenerate bounds must fail cleanly instead of producing empty/invalid crop rects.
        XCTAssertNil(LeafspanDiagramExport.snapshotCropRect(x: -500, y: 10, width: 100, height: 100, padding: 8, viewportBounds: viewport))
        XCTAssertNil(LeafspanDiagramExport.snapshotCropRect(x: .nan, y: 10, width: 100, height: 100, padding: 8, viewportBounds: viewport))
        XCTAssertNil(LeafspanDiagramExport.snapshotCropRect(x: 10, y: 10, width: 1, height: 100, padding: 8, viewportBounds: viewport))
    }
}
