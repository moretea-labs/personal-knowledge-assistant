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
}
