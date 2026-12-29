import CoreGraphics
import Foundation
import Testing
@testable import LeafspanShared

@Suite("OPML Mind Map Export & Raster Budget")
struct OPMLMindMapExportTests {
    @Test("Export and import round-trip preserves hierarchy and XML escaping")
    func exportRoundTripAndEscaping() throws {
        let markdown = """
        # Root & Friends
        - A <B> *literal*
          - C "quote" [Link](https://example.com)
        - D
        """
        let data = try LeafspanOPMLMindMapExport.exportOPML(markdown, title: "Study & Plan <v1>")
        let xml = String(decoding: data, as: UTF8.self)
        #expect(xml.contains("<title>Study &amp; Plan &lt;v1&gt;</title>"))
        #expect(xml.contains("Root &amp; Friends"))
        #expect(xml.contains("A &lt;B&gt; *literal*"))
        #expect(xml.contains("C &quot;quote&quot; [Link](https://example.com)"))

        let imported = try LeafspanOPMLMindMapImport.markdown(from: data)
        let titles = try LeafspanMindMapProjection.nodes(in: imported).map { node in
            String(try AttributedString(markdown: node.title).characters)
        }
        #expect(titles == [
            "Root & Friends",
            "A <B> *literal*",
            "C \"quote\" [Link](https://example.com)",
            "D",
        ])
    }

    @Test("Rejects empty maps, skips fenced code, and enforces depth 64 limit")
    func rejectsEmptyAndExcessiveDepth() throws {
        #expect(throws: LeafspanOPMLMindMapExport.Failure.empty) {
            _ = try LeafspanOPMLMindMapExport.exportOPML("Plain prose only")
        }

        let fenced = "# Root\n~~~md\n- hidden\n~~~\n- Visible\n"
        let fencedXML = String(decoding: try LeafspanOPMLMindMapExport.exportOPML(fenced), as: UTF8.self)
        #expect(!fencedXML.contains("hidden"))
        #expect(fencedXML.contains("Visible"))

        let sixtyFourLevels = (1...64).map { depth in
            String(repeating: " ", count: (depth - 1) * 2) + "- Level \(depth)"
        }.joined(separator: "\n")
        #expect(throws: LeafspanOPMLMindMapExport.Failure.tooDeep) {
            _ = try LeafspanOPMLMindMapExport.exportOPML("# Root\n\(sixtyFourLevels)\n")
        }
    }

    @Test("Raster budget scales normal maps at 2x, downscales large maps, and rejects oversized canvases")
    func rasterBudgetBounds() {
        #expect(LeafspanMindMapExportBudget.recommendedPNGScale(size: CGSize(width: 1200, height: 800)) == 2)
        let largeScale = LeafspanMindMapExportBudget.recommendedPNGScale(size: CGSize(width: 4000, height: 3000))
        #expect(largeScale != nil)
        if let largeScale {
            #expect(largeScale < 2)
            #expect(largeScale >= LeafspanMindMapExportBudget.minimumPNGScale)
            #expect(LeafspanMindMapExportBudget.allowsPNG(size: CGSize(width: 4000, height: 3000), scale: largeScale))
        }
        #expect(LeafspanMindMapExportBudget.recommendedPNGScale(size: CGSize(width: 8000, height: 8000)) == nil)
        #expect(LeafspanMindMapExportBudget.recommendedPNGScale(size: .zero) == nil)
    }
}
