import Foundation
import XCTest
@testable import LeafspanShared

final class NotebookCoverAndInsertPageTests: XCTestCase {
    private func makeBaseDescriptor() -> LeafspanInkDocumentDescriptor {
        let size = LeafspanInkPaperPreset.a4.canvasSize(orientation: .portrait)
        let p1 = LeafspanInkPageDescriptor(id: .init(rawValue: "page-1"), coordinateSpace: .init(canvasSize: size))
        let p2 = LeafspanInkPageDescriptor(id: .init(rawValue: "page-2"), coordinateSpace: .init(canvasSize: size), paperTemplate: .cornell)
        let l1 = LeafspanInkLayerDescriptor(id: .init(rawValue: "layer-1"), pageID: p1.id)
        let l2 = LeafspanInkLayerDescriptor(id: .init(rawValue: "layer-2"), pageID: p2.id)
        return LeafspanInkDocumentDescriptor(
            paperTemplate: .dotGrid,
            pages: [p1, p2],
            layers: [l1, l2]
        )
    }

    func testLegacyManifestWithoutCoverOrPageTemplateDecodesCleanly() throws {
        let json = """
        {
          "schemaVersion": 1,
          "canvasMode": "paged",
          "paperPreset": "a4",
          "orientation": "portrait",
          "paperTemplate": "lined",
          "paperColorStyle": "ivory",
          "pages": [
            { "id": "p1", "coordinateSpace": { "canvasSize": { "width": 840, "height": 1188 } } }
          ],
          "layers": [
            { "id": "l1", "pageID": "p1", "payloadFormat": "pencilKitDrawingV1", "revision": 0 }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: Data(json.utf8))
        XCTAssertNil(decoded.coverStyle)
        XCTAssertNil(decoded.pages[0].paperTemplate)
        XCTAssertEqual(decoded.effectivePaperTemplate(for: decoded.pages[0]), .lined)
    }

    func testCoverStyleAndPerPageTemplateRoundTrip() throws {
        var desc = makeBaseDescriptor()
        desc.coverStyle = .linenForest
        let data = try JSONEncoder().encode(desc)
        let decoded = try JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: data)
        XCTAssertEqual(decoded.coverStyle, .linenForest)
        XCTAssertEqual(decoded.coverStyle?.isHardcover, true)
        XCTAssertEqual(decoded.effectivePaperTemplate(for: decoded.pages[0]), .dotGrid)
        XCTAssertEqual(decoded.effectivePaperTemplate(for: decoded.pages[1]), .cornell)
    }

    func testInsertPagePositionsAndTemplateNormalization() {
        var desc = makeBaseDescriptor()

        let before = LeafspanDiagramMutator.insertPage(
            position: .beforeCurrent,
            currentIndex: 1,
            paperTemplate: .grid,
            in: &desc
        )
        XCTAssertEqual(before.insertIndex, 1)
        XCTAssertEqual(desc.pages[1].id, before.page.id)
        XCTAssertEqual(desc.pages[1].paperTemplate, .grid)
        XCTAssertEqual(desc.effectivePaperTemplate(for: desc.pages[1]), .grid)

        // Template matching document default stores nil override
        let after = LeafspanDiagramMutator.insertPage(
            position: .afterCurrent,
            currentIndex: 1,
            paperTemplate: .dotGrid,
            in: &desc
        )
        XCTAssertEqual(after.insertIndex, 2)
        XCTAssertNil(desc.pages[2].paperTemplate)
        XCTAssertEqual(desc.effectivePaperTemplate(for: desc.pages[2]), .dotGrid)

        let end = LeafspanDiagramMutator.insertPage(
            position: .end,
            currentIndex: 0,
            paperTemplate: .blank,
            in: &desc
        )
        XCTAssertEqual(end.insertIndex, desc.pages.count - 1)
        XCTAssertEqual(desc.pages.last?.paperTemplate, .blank)
    }

    func testDuplicatePagePreservesPerPageTemplate() {
        var desc = makeBaseDescriptor()
        let result = LeafspanDiagramMutator.duplicatePage(at: 1, in: &desc)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.insertIndex, 2)
        XCTAssertEqual(desc.pages[2].paperTemplate, .cornell)
    }
}
