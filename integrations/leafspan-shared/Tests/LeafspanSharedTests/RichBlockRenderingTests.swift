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
        XCTAssertTrue(output.contains("fill=\"red&quot;&gt;&lt;script/&gt;\""))
        XCTAssertTrue(output.contains("#000&lt;/style&gt;&lt;script&gt;"))
    }
}
