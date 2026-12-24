import XCTest
@testable import LeafspanShared

final class InkModelBoundaryTests: XCTestCase {
    func testNormalizedPointGuardsNonFiniteAndClampsBounds() {
        let p1 = LeafspanInkNormalizedPoint(x: .nan, y: -.infinity)
        XCTAssertEqual(p1.x, 0)
        XCTAssertEqual(p1.y, 0)

        let p2 = LeafspanInkNormalizedPoint(x: .infinity, y: 1.5)
        XCTAssertEqual(p2.x, 1)
        XCTAssertEqual(p2.y, 1)

        let p3 = LeafspanInkNormalizedPoint(x: -0.25, y: 0.4)
        XCTAssertEqual(p3.x, 0)
        XCTAssertEqual(p3.y, 0.4)
    }

    func testCanvasSizeRejectsNonFiniteAndSubUnitDimensions() {
        let nonFinite = LeafspanInkCanvasSize(width: .infinity, height: .nan)
        XCTAssertEqual(nonFinite.width, 1)
        XCTAssertEqual(nonFinite.height, 1)

        let negative = LeafspanInkCanvasSize(width: -10, height: 0)
        XCTAssertEqual(negative.width, 1)
        XCTAssertEqual(negative.height, 1)

        let valid = LeafspanInkCanvasSize(width: 840, height: 1188)
        XCTAssertEqual(valid.width, 840)
        XCTAssertEqual(valid.height, 1188)
    }

    func testCoordinateSpaceNormalizeAndDenormalizeGuardInvalidValues() {
        var space = LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 800, height: 600))
        space.canvasSize.width = 0
        space.canvasSize.height = .nan

        let normalized = space.normalize(LeafspanInkDocumentPoint(x: 400, y: 300))
        XCTAssertTrue(normalized.x.isFinite)
        XCTAssertTrue(normalized.y.isFinite)
        XCTAssertEqual(normalized.x, 1)
        XCTAssertEqual(normalized.y, 1)

        let nonFinitePoint = space.normalize(LeafspanInkDocumentPoint(x: .nan, y: -.infinity))
        XCTAssertEqual(nonFinitePoint.x, 0)
        XCTAssertEqual(nonFinitePoint.y, 0)

        let normalSpace = LeafspanInkCoordinateSpace(canvasSize: LeafspanInkCanvasSize(width: 1000, height: 500))
        var badNormalized = LeafspanInkNormalizedPoint(x: 0.5, y: 0.5)
        badNormalized.x = .nan
        badNormalized.y = .infinity
        let denormalized = normalSpace.denormalize(badNormalized)
        XCTAssertEqual(denormalized.x, 0)
        XCTAssertEqual(denormalized.y, 500)
    }

    func testColorAndToolStateGuardNonFiniteValues() {
        let color = LeafspanInkColor(red: .nan, green: -.infinity, blue: .infinity, alpha: 2.0)
        XCTAssertEqual(color.red, 0)
        XCTAssertEqual(color.green, 0)
        XCTAssertEqual(color.blue, 1)
        XCTAssertEqual(color.alpha, 1)

        let tool = LeafspanInkToolState(kind: .pen, color: color, width: .infinity, opacity: .nan)
        XCTAssertEqual(tool.width, 3)
        XCTAssertEqual(tool.opacity, 0)

        let thinTool = LeafspanInkToolState(kind: .pen, color: color, width: 0.1, opacity: 0.8)
        XCTAssertEqual(thinTool.width, 0.5)
        XCTAssertEqual(thinTool.opacity, 0.8)
    }

    func testCanvasNodeGuardsNonFiniteGeometryAndRoughness() {
        let pageID = LeafspanInkPageID(rawValue: "p1")
        let node = LeafspanCanvasNode(
            id: "n1",
            pageID: pageID,
            shape: .rectangle,
            title: "Box",
            x: .nan,
            y: .infinity,
            width: .infinity,
            height: .nan,
            roughness: .nan
        )
        XCTAssertEqual(node.x, 0)
        XCTAssertEqual(node.y, 0)
        XCTAssertEqual(node.width, 160)
        XCTAssertEqual(node.height, 64)
        XCTAssertNil(node.roughness)
        XCTAssertEqual(node.effectiveRoughness, 1.0)

        var mutated = node
        mutated.roughness = .nan
        XCTAssertEqual(mutated.effectiveRoughness, 1.0)
        mutated.roughness = .infinity
        XCTAssertEqual(mutated.effectiveRoughness, 1.0)
        mutated.roughness = 5.0
        XCTAssertEqual(mutated.effectiveRoughness, 2.0)
        mutated.roughness = -1.0
        XCTAssertEqual(mutated.effectiveRoughness, 0.0)
    }

    func testLinkedOCRMarkdownGuardsIntMaxAndNegativePageIndex() {
        let neg = LeafspanInkDocumentDescriptor.linkedOCRMarkdown(
            noteTitleBase: "Note",
            leafnoteFilename: "doc.leafnote",
            pageIndex: -5,
            recognizedText: "  hello  "
        )
        XCTAssertTrue(neg.contains("![[doc.leafnote#page-1]]"))
        XCTAssertTrue(neg.contains("hello"))

        let maxIdx = LeafspanInkDocumentDescriptor.linkedOCRMarkdown(
            noteTitleBase: "Note",
            leafnoteFilename: "doc.leafnote",
            pageIndex: Int.max,
            recognizedText: "text"
        )
        XCTAssertTrue(maxIdx.contains("![[doc.leafnote#page-\(Int.max)]]"))
    }
}
