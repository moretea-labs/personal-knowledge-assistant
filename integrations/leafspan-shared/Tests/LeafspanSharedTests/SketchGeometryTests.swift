import CoreGraphics
import XCTest
@testable import LeafspanShared

final class SketchGeometryTests: XCTestCase {
    private let allShapes: [LeafspanCanvasNodeShape] = [
        .rectangle, .rounded, .diamond, .ellipse,
        .parallelogram, .hexagon, .database, .document,
        .subprocess, .sticky, .text,
    ]

    func testHachurePathIsDeterministicAndNonEmptyForAllShapes() {
        let rect = CGRect(x: 20, y: 30, width: 160, height: 96)
        for shape in allShapes {
            let first = LeafspanSketchGeometry.hachurePath(for: shape, in: rect, seed: "node-\(shape.rawValue)")
            let second = LeafspanSketchGeometry.hachurePath(for: shape, in: rect, seed: "node-\(shape.rawValue)")
            XCTAssertEqual(first, second, "Hachure path must be deterministic for \(shape.rawValue)")
            XCTAssertFalse(first.ops.isEmpty, "Hachure path should emit ops for \(shape.rawValue)")

            let cross = LeafspanSketchGeometry.hachurePath(
                for: shape,
                in: rect,
                seed: "node-\(shape.rawValue)",
                crossHatch: true
            )
            XCTAssertGreaterThan(cross.ops.count, first.ops.count, "Cross-hatch should emit more ops than single hachure for \(shape.rawValue)")
        }
    }

    func testHachurePathGuardsTinyRects() {
        let tiny = CGRect(x: 0, y: 0, width: 8, height: 8)
        for shape in allShapes {
            let path = LeafspanSketchGeometry.hachurePath(for: shape, in: tiny, seed: "tiny")
            XCTAssertTrue(path.ops.isEmpty)
        }
    }

    func testShapePathsAndCachedCGPathsParity() {
        let rect = CGRect(x: 40, y: 60, width: 140, height: 84)
        for shape in allShapes {
            let passes = LeafspanSketchGeometry.shapePaths(for: shape, in: rect, seed: "shape-\(shape.rawValue)")
            XCTAssertFalse(passes.isEmpty)
            let cached = LeafspanSketchGeometry.cachedShapeCGPaths(for: shape, in: rect, seed: "shape-\(shape.rawValue)")
            XCTAssertEqual(cached.count, passes.count)

            let cachedHatch = LeafspanSketchGeometry.cachedHachureCGPath(
                for: shape,
                in: rect,
                seed: "shape-\(shape.rawValue)",
                crossHatch: false
            )
            XCTAssertFalse(cachedHatch.isEmpty)
        }
    }

    func testCGContextRendererDrawsNodesAndConnectorsInFullAndThumbnailModes() throws {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let nodes = [
            LeafspanCanvasNode(
                id: "n-rect",
                pageID: pageID,
                shape: .rectangle,
                title: "Start",
                x: 120,
                y: 90,
                width: 140,
                height: 54,
                fillColorHex: "#E8F7EE",
                strokeColorHex: "#2E7D63",
                fillStyle: .hachure
            ),
            LeafspanCanvasNode(
                id: "n-diamond",
                pageID: pageID,
                shape: .diamond,
                title: "Check",
                x: 320,
                y: 90,
                width: 150,
                height: 76,
                fillColorHex: "#EBF3FE",
                fillStyle: .crossHatch
            ),
            LeafspanCanvasNode(
                id: "n-sticky",
                pageID: pageID,
                shape: .sticky,
                title: "Note",
                x: 120,
                y: 210,
                width: 140,
                height: 64,
                fillStyle: .solid
            ),
            LeafspanCanvasNode(
                id: "n-text",
                pageID: pageID,
                shape: .text,
                title: "Caption",
                x: 320,
                y: 210,
                width: 120,
                height: 40,
                fillColorHex: "#FFF4CC"
            ),
        ]
        let connectors = [
            LeafspanCanvasConnector(
                id: "c-1",
                pageID: pageID,
                fromNodeID: "n-rect",
                toNodeID: "n-diamond",
                label: "Next",
                style: .dashed
            ),
            LeafspanCanvasConnector(
                id: "c-2",
                pageID: pageID,
                fromNodeID: "n-diamond",
                toNodeID: "n-sticky"
            ),
        ]

        for compact in [false, true] {
            let width = 480
            let height = 300
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let context = try XCTUnwrap(CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))

            LeafspanSketchCGContextRenderer.drawDiagram(
                nodes: nodes,
                connectors: connectors,
                in: context,
                scale: compact ? 0.6 : 1.0,
                originOffset: CGPoint(x: 10, y: 10),
                compactThumbnail: compact
            )

            let nonZeroBytes = pixels.reduce(into: 0) { count, byte in
                if byte != 0 { count += 1 }
            }
            XCTAssertGreaterThan(nonZeroBytes, 1000, "Renderer should draw visible pixels (compact=\(compact))")
        }
    }

    func testCachedCGPathsGuardNonFiniteAndOversizedInputs() {
        let nonFiniteRects: [CGRect] = [
            CGRect(x: CGFloat.nan, y: 0, width: 100, height: 60),
            CGRect(x: 0, y: CGFloat.infinity, width: 100, height: 60),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 60),
            CGRect(x: 0, y: 0, width: 100, height: CGFloat.nan),
        ]
        for rect in nonFiniteRects {
            XCTAssertTrue(
                LeafspanSketchGeometry.cachedShapeCGPaths(for: .rectangle, in: rect, seed: "nf", roughness: .nan).isEmpty
            )
            XCTAssertTrue(
                LeafspanSketchGeometry.cachedHachureCGPath(
                    for: .rectangle,
                    in: rect,
                    seed: "nf",
                    roughness: .infinity,
                    spacing: .infinity
                ).isEmpty
            )
        }

        let validRect = CGRect(x: 0, y: 0, width: 120, height: 80)
        XCTAssertTrue(
            LeafspanSketchGeometry.cachedHachureCGPath(
                for: .rectangle,
                in: validRect,
                seed: "huge-spacing",
                roughness: .nan,
                spacing: 1e20
            ).isEmpty
        )
        XCTAssertFalse(
            LeafspanSketchGeometry.cachedShapeCGPaths(
                for: .rectangle,
                in: validRect,
                seed: "nan-rough",
                roughness: .nan
            ).isEmpty
        )

        let hugeRect = CGRect(x: 0, y: 0, width: 1e12, height: 1e12)
        XCTAssertFalse(
            LeafspanSketchGeometry.cachedShapeCGPaths(for: .rectangle, in: hugeRect, seed: "huge").isEmpty
        )
    }

    func testConnectorStrokeGuardsNonFiniteInputs() {
        let empty = LeafspanSketchGeometry.connectorStroke(
            from: CGPoint(x: 0, y: 0),
            to: CGPoint(x: CGFloat.infinity, y: 10),
            style: .curved,
            seed: "inf"
        )
        XCTAssertTrue(empty.points.isEmpty)

        let nanStart = LeafspanSketchGeometry.connectorStroke(
            from: CGPoint(x: CGFloat.nan, y: 0),
            to: CGPoint(x: 100, y: 50),
            style: .straight,
            seed: "nan"
        )
        XCTAssertTrue(nanStart.points.isEmpty)

        let overflowDist = LeafspanSketchGeometry.connectorStroke(
            from: CGPoint(x: -1e308, y: 0),
            to: CGPoint(x: 1e308, y: 0),
            style: .straight,
            seed: "overflow"
        )
        XCTAssertEqual(overflowDist.points.count, 2)

        let finiteWithNaNRoughness = LeafspanSketchGeometry.connectorStroke(
            from: CGPoint(x: 0, y: 0),
            to: CGPoint(x: 120, y: 80),
            style: .curved,
            seed: "nan-r",
            roughness: .nan
        )
        XCTAssertGreaterThan(finiteWithNaNRoughness.points.count, 2)
        XCTAssertTrue(finiteWithNaNRoughness.points.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }
}
