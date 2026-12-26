import CoreGraphics
import CoreText
import SwiftUI
import XCTest
@testable import LeafspanShared

final class SketchRendererCoreBoundaryTests: XCTestCase {
    private func makeBitmapContext(width: Int = 160, height: Int = 100) throws -> CGContext {
        let bytesPerRow = width * 4
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        return try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
    }

    func testSketchFontClampsNonFiniteAndExtremeSizes() {
        let nanFont = LeafspanSketchFont.ctFont(for: .sans, size: .nan, bold: false)
        let negInfFont = LeafspanSketchFont.ctFont(for: .sans, size: -.infinity, bold: false)
        let posInfFont = LeafspanSketchFont.ctFont(for: .sans, size: .infinity, bold: false)
        let hugeFont = LeafspanSketchFont.ctFont(for: .sans, size: 10_000, bold: false)
        let exactMin = LeafspanSketchFont.ctFont(for: .sans, size: 6.0, bold: false)
        let exactMax = LeafspanSketchFont.ctFont(for: .sans, size: 512.0, bold: false)

        XCTAssertEqual(CTFontGetSize(nanFont), 6.0, accuracy: 1e-4)
        XCTAssertEqual(CTFontGetSize(negInfFont), 6.0, accuracy: 1e-4)
        XCTAssertEqual(CTFontGetSize(posInfFont), 512.0, accuracy: 1e-4)
        XCTAssertEqual(CTFontGetSize(hugeFont), 512.0, accuracy: 1e-4)
        XCTAssertTrue(nanFont === exactMin)
        XCTAssertTrue(posInfFont === exactMax)
    }

    func testMeasureTextClampsNonFiniteMaxWidth() {
        let font = LeafspanSketchFont.ctFont(for: .sans, size: 14, bold: false)
        let sample = "Boundary check for text measurement clamping"

        let nanSize = LeafspanSketchFont.measureText(sample, font: font, maxWidth: .nan)
        let negInfSize = LeafspanSketchFont.measureText(sample, font: font, maxWidth: -.infinity)
        let minSize = LeafspanSketchFont.measureText(sample, font: font, maxWidth: 20)
        let posInfSize = LeafspanSketchFont.measureText(sample, font: font, maxWidth: .infinity)
        let maxSize = LeafspanSketchFont.measureText(sample, font: font, maxWidth: 10_000)

        XCTAssertEqual(nanSize, minSize)
        XCTAssertEqual(negInfSize, minSize)
        XCTAssertEqual(posInfSize, maxSize)
        XCTAssertTrue(nanSize.width.isFinite && nanSize.height.isFinite)
        XCTAssertTrue(posInfSize.width.isFinite && posInfSize.height.isFinite)
    }

    func testGeometricShapesReturnEmptyPathForNonFiniteZeroNegativeAndOverflowRects() {
        let shapes: [any Shape] = [
            LeafspanDiamondShape(),
            LeafspanParallelogramShape(),
            LeafspanHexagonShape(),
            LeafspanDatabaseShape(),
            LeafspanDocumentShape(),
        ]
        let invalidRects: [CGRect] = [
            .zero,
            CGRect(x: 0, y: 0, width: -10, height: 50),
            CGRect(x: 0, y: 0, width: 50, height: -10),
            CGRect(x: CGFloat.nan, y: 0, width: 100, height: 50),
            CGRect(x: 0, y: CGFloat.nan, width: 100, height: 50),
            CGRect(x: 0, y: 0, width: CGFloat.nan, height: 50),
            CGRect(x: 0, y: 0, width: 100, height: CGFloat.nan),
            CGRect(x: CGFloat.infinity, y: 0, width: 100, height: 50),
            CGRect(x: 0, y: -CGFloat.infinity, width: 100, height: 50),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 50),
            CGRect(x: CGFloat.greatestFiniteMagnitude, y: 0, width: CGFloat.greatestFiniteMagnitude, height: 50),
        ]

        for shape in shapes {
            for rect in invalidRects {
                XCTAssertTrue(
                    shape.path(in: rect).isEmpty,
                    "Expected empty path for \(type(of: shape)) with invalid rect \(rect)"
                )
            }
        }
    }

    func testCGContextRendererIgnoresInvalidTransforms() throws {
        let pageID = LeafspanInkPageID(rawValue: "page-boundary-transform")
        let node = LeafspanCanvasNode(id: "n1", pageID: pageID, shape: .rectangle, title: "Valid", x: 80, y: 50, width: 80, height: 44)
        let badTransforms: [(CGFloat, CGPoint)] = [
            (.nan, .zero),
            (.infinity, .zero),
            (-.infinity, .zero),
            (0, .zero),
            (-1, .zero),
            (1, CGPoint(x: CGFloat.nan, y: 0)),
            (1, CGPoint(x: 0, y: CGFloat.infinity)),
        ]

        for (scale, offset) in badTransforms {
            let context = try makeBitmapContext()
            LeafspanSketchCGContextRenderer.drawDiagram(
                nodes: [node],
                connectors: [],
                in: context,
                scale: scale,
                originOffset: offset
            )
            let data = try XCTUnwrap(context.data)
            let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 160 * 100 * 4)
            XCTAssertTrue(pixels.allSatisfy { $0 == 0 }, "Expected blank output for scale=\(scale), offset=\(offset)")
        }
    }

    func testCGContextRendererSkipsNonFiniteAndOverflowNodesAndConnectors() throws {
        let context = try makeBitmapContext()
        let pageID = LeafspanInkPageID(rawValue: "page-boundary-nodes")

        // Mutate properties after init because LeafspanCanvasNode.init sanitizes non-finite inputs.
        var nanNode = LeafspanCanvasNode(id: "nan-x", pageID: pageID, shape: .rectangle, title: "A", x: 40, y: 50, width: 80, height: 44)
        nanNode.x = .nan
        var infNode = LeafspanCanvasNode(id: "inf-w", pageID: pageID, shape: .ellipse, title: "B", x: 80, y: 50, width: 80, height: 44)
        infNode.width = .infinity

        let invalidNodes = [
            nanNode,
            infNode,
            LeafspanCanvasNode(id: "overflow-x", pageID: pageID, shape: .diamond, title: "C", x: .greatestFiniteMagnitude, y: 50, width: 80, height: 44),
            LeafspanCanvasNode(id: "overflow-w", pageID: pageID, shape: .rounded, title: "D", x: 80, y: 50, width: .greatestFiniteMagnitude, height: 44),
        ]
        let invalidConnectors = [
            LeafspanCanvasConnector(id: "c1", pageID: pageID, fromNodeID: "nan-x", toNodeID: "inf-w", label: "Skip"),
            LeafspanCanvasConnector(id: "c2", pageID: pageID, fromNodeID: "overflow-x", toNodeID: "overflow-w", label: "Skip"),
        ]

        LeafspanSketchCGContextRenderer.drawDiagram(
            nodes: invalidNodes,
            connectors: invalidConnectors,
            in: context,
            scale: 2.0,
            originOffset: .zero
        )
        let blankData = try XCTUnwrap(context.data)
        let blankPixels = UnsafeBufferPointer(start: blankData.assumingMemoryBound(to: UInt8.self), count: 160 * 100 * 4)
        XCTAssertTrue(blankPixels.allSatisfy { $0 == 0 }, "Non-finite and overflowing nodes/connectors must not render pixels")

        let validNode = LeafspanCanvasNode(id: "valid", pageID: pageID, shape: .rectangle, title: "OK", x: 40, y: 25, width: 60, height: 32)
        LeafspanSketchCGContextRenderer.drawDiagram(
            nodes: invalidNodes + [validNode],
            connectors: invalidConnectors,
            in: context,
            scale: 2.0,
            originOffset: .zero
        )
        let drawnData = try XCTUnwrap(context.data)
        let drawnPixels = UnsafeBufferPointer(start: drawnData.assumingMemoryBound(to: UInt8.self), count: 160 * 100 * 4)
        XCTAssertTrue(drawnPixels.contains { $0 != 0 }, "Valid node should still render alongside skipped invalid nodes")
    }
}
