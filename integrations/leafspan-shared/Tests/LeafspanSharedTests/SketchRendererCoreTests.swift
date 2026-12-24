import CoreGraphics
import CoreText
import SwiftUI
import XCTest
@testable import LeafspanShared

final class SketchRendererCoreTests: XCTestCase {
    func testSketchFontClampsMinimumSizeAndQuantizesHalfPoints() {
        let clampedSmall = LeafspanSketchFont.ctFont(for: .code, size: 2.0, bold: false)
        let exactMin = LeafspanSketchFont.ctFont(for: .code, size: 6.0, bold: false)
        XCTAssertEqual(CTFontGetSize(clampedSmall), 6.0, accuracy: 1e-4)
        XCTAssertTrue(clampedSmall === exactMin, "Clamped minimum font sizes should share the cached CTFont instance")

        let q1 = LeafspanSketchFont.ctFont(for: .sans, size: 14.1, bold: false)
        let q2 = LeafspanSketchFont.ctFont(for: .sans, size: 14.2, bold: false)
        XCTAssertEqual(CTFontGetSize(q1), 14.0, accuracy: 1e-4)
        XCTAssertTrue(q1 === q2, "Sizes rounding to the same half-point should hit the same CTFont cache entry")

        let halfUp = LeafspanSketchFont.ctFont(for: .sans, size: 14.26, bold: false)
        XCTAssertEqual(CTFontGetSize(halfUp), 14.5, accuracy: 1e-4)
        XCTAssertFalse(q1 === halfUp)

        let regularCode = LeafspanSketchFont.ctFont(for: .code, size: 14.0, bold: false)
        let boldCode = LeafspanSketchFont.ctFont(for: .code, size: 14.0, bold: true)
        XCTAssertFalse(regularCode === boldCode)

        let handwritten = LeafspanSketchFont.ctFont(for: .handwritten, size: 16.0, bold: false)
        XCTAssertEqual(CTFontGetSize(handwritten), 16.0, accuracy: 1e-4)
        XCTAssertFalse(handwritten === LeafspanSketchFont.ctFont(for: .sans, size: 16.0, bold: false))
    }

    func testSketchSwiftUIFontConstructsForAllFamiliesAndWeights() {
        for family in LeafspanCanvasFontFamily.allCases {
            _ = LeafspanSketchFont.swiftUIFont(for: family, size: 14, bold: false)
            _ = LeafspanSketchFont.swiftUIFont(for: family, size: 14, bold: true)
        }
    }

    func testMeasureTextClampsMaxWidthCeilsDimensionsAndWrapsLongText() {
        let font = LeafspanSketchFont.ctFont(for: .sans, size: 14, bold: false)
        let sample = "Leafspan sketch diagram layout text measurement check"

        let tinyWidth = LeafspanSketchFont.measureText(sample, font: font, maxWidth: 1)
        let minWidth = LeafspanSketchFont.measureText(sample, font: font, maxWidth: 20)
        XCTAssertEqual(tinyWidth, minWidth)
        XCTAssertEqual(tinyWidth.width, ceil(tinyWidth.width))
        XCTAssertEqual(tinyWidth.height, ceil(tinyWidth.height))
        XCTAssertGreaterThan(tinyWidth.height, 0)

        let wide = LeafspanSketchFont.measureText(sample, font: font, maxWidth: 600)
        XCTAssertGreaterThan(minWidth.height, wide.height)
        XCTAssertLessThanOrEqual(wide.width, 600)
    }

    func testSketchOutlineAndHachureShapesRespectPassBoundsAndMinRect() {
        let rect = CGRect(x: 10, y: 12, width: 160, height: 90)
        let pass0 = LeafspanSketchOutlineShape(shape: .rectangle, seed: "outline-1", pass: 0).path(in: rect)
        let passNeg = LeafspanSketchOutlineShape(shape: .rectangle, seed: "outline-1", pass: -1).path(in: rect)
        let passOut = LeafspanSketchOutlineShape(shape: .rectangle, seed: "outline-1", pass: 99).path(in: rect)
        XCTAssertFalse(pass0.isEmpty)
        XCTAssertTrue(passNeg.isEmpty)
        XCTAssertTrue(passOut.isEmpty)

        let hatch = LeafspanSketchHachureShape(shape: .diamond, seed: "hatch-1", crossHatch: true).path(in: rect)
        XCTAssertFalse(hatch.isEmpty)
        let tinyHatch = LeafspanSketchHachureShape(shape: .diamond, seed: "hatch-1").path(in: CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertTrue(tinyHatch.isEmpty)
    }

    func testGeometricShapesProduceExpectedFiniteBounds() {
        let rect = CGRect(x: 20, y: 30, width: 180, height: 100)
        let exactFitShapes: [any Shape] = [
            LeafspanDiamondShape(),
            LeafspanParallelogramShape(),
            LeafspanHexagonShape(),
        ]
        for shape in exactFitShapes {
            let bounds = shape.path(in: rect).boundingRect
            XCTAssertFalse(bounds.isEmpty)
            XCTAssertEqual(bounds.minX, rect.minX, accuracy: 1e-3)
            XCTAssertEqual(bounds.maxX, rect.maxX, accuracy: 1e-3)
            XCTAssertEqual(bounds.minY, rect.minY, accuracy: 1e-3)
            XCTAssertEqual(bounds.maxY, rect.maxY, accuracy: 1e-3)
        }

        let dbBounds = LeafspanDatabaseShape().path(in: rect).boundingRect
        XCTAssertFalse(dbBounds.isEmpty)
        XCTAssertEqual(dbBounds.minX, rect.minX, accuracy: 1e-3)
        XCTAssertEqual(dbBounds.maxX, rect.maxX, accuracy: 1e-3)
        XCTAssertTrue(dbBounds.minY.isFinite && dbBounds.maxY.isFinite)

        let docBounds = LeafspanDocumentShape().path(in: rect).boundingRect
        XCTAssertFalse(docBounds.isEmpty)
        XCTAssertEqual(docBounds.minX, rect.minX, accuracy: 1e-3)
        XCTAssertEqual(docBounds.maxX, rect.maxX, accuracy: 1e-3)
        XCTAssertTrue(docBounds.minY.isFinite && docBounds.maxY.isFinite)
    }

    func testCGContextRendererSkipsDanglingConnectorsAndEmptyScene() throws {
        let width = 160
        let height = 100
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))

        let pageID = LeafspanInkPageID(rawValue: "page-renderer-test")
        let dangling = [
            LeafspanCanvasConnector(
                id: "c-dangling-both",
                pageID: pageID,
                fromNodeID: "missing-a",
                toNodeID: "missing-b",
                label: "ShouldSkip"
            ),
            LeafspanCanvasConnector(
                id: "c-dangling-one",
                pageID: pageID,
                fromNodeID: "existing",
                toNodeID: "missing-b"
            ),
        ]

        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [], connectors: dangling, in: context)
        XCTAssertTrue(buffer.allSatisfy { $0 == 0 }, "Empty diagram with dangling connectors must not draw pixels")

        let plainTextNode = LeafspanCanvasNode(
            id: "text-empty",
            pageID: pageID,
            shape: .text,
            title: "",
            x: 80,
            y: 50,
            width: 80,
            height: 40
        )
        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [plainTextNode], connectors: [], in: context)
        XCTAssertTrue(buffer.allSatisfy { $0 == 0 }, "Unfilled unstroked empty text node must not draw pixels")

        let strokedTextNode = LeafspanCanvasNode(
            id: "text-stroked",
            pageID: pageID,
            shape: .text,
            title: "Boxed",
            x: 80,
            y: 50,
            width: 100,
            height: 44,
            fillColorHex: "#FFF4CC",
            strokeColorHex: "#2E7D63"
        )
        LeafspanSketchCGContextRenderer.drawDiagram(nodes: [strokedTextNode], connectors: dangling, in: context)
        XCTAssertTrue(buffer.contains { $0 != 0 }, "Stroked filled text node must render visible pixels")
    }

    func testDiagramPaletteColorFromHexAndSwatchPreviewColor() {
        XCTAssertNotNil(LeafspanDiagramPalette.color(fromHex: "#1F2937"))
        XCTAssertNotNil(LeafspanDiagramPalette.color(fromHex: "3B82F6"))
        XCTAssertNil(LeafspanDiagramPalette.color(fromHex: nil))
        XCTAssertNil(LeafspanDiagramPalette.color(fromHex: ""))
        XCTAssertNil(LeafspanDiagramPalette.color(fromHex: "not-a-color"))

        let swatch = LeafspanDiagramSwatch(
            id: "test-swatch",
            fillHex: "#DBEAFE",
            strokeHex: "#1D4ED8",
            previewRed: 0.2,
            previewGreen: 0.4,
            previewBlue: 0.8
        )
        XCTAssertEqual(swatch.previewColor, Color(red: 0.2, green: 0.4, blue: 0.8))
    }
}
