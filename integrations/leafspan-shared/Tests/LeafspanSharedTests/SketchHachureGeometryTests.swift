import CoreGraphics
import XCTest
@testable import LeafspanShared

final class SketchHachureGeometryTests: XCTestCase {
    func testSketchRNGIsDeterministicBoundedAndSensitiveToSeed() {
        var rngA = LeafspanSketchRNG(seed: "leafspan-seed")
        var rngB = LeafspanSketchRNG(seed: "leafspan-seed")
        var rngOther = LeafspanSketchRNG(seed: "different-seed")

        var sawDifference = false
        for _ in 0..<200 {
            let a = rngA.nextUnit()
            let b = rngB.nextUnit()
            let c = rngOther.nextUnit()
            XCTAssertEqual(a, b)
            XCTAssertGreaterThanOrEqual(a, -1.0)
            XCTAssertLessThanOrEqual(a, 1.0)
            XCTAssertGreaterThanOrEqual(c, -1.0)
            XCTAssertLessThanOrEqual(c, 1.0)
            if a != c {
                sawDifference = true
            }
        }
        XCTAssertTrue(sawDifference)
    }

    func testSketchRNGHandlesEmptySeedAndProducesNonZeroState() {
        var rng = LeafspanSketchRNG(seed: "")
        XCTAssertNotEqual(rng.state, 0)
        let sample = rng.nextUnit()
        XCTAssertGreaterThanOrEqual(sample, -1.0)
        XCTAssertLessThanOrEqual(sample, 1.0)
        XCTAssertTrue(sample.isFinite)
    }

    func testHachurePathRejectsExactMinimumThresholdRects() {
        let exactWidthLimit = CGRect(x: 0, y: 0, width: 10, height: 80)
        let exactHeightLimit = CGRect(x: 0, y: 0, width: 80, height: 10)
        XCTAssertTrue(LeafspanSketchHachure.hachurePath(for: .rectangle, in: exactWidthLimit, seed: "w10").ops.isEmpty)
        XCTAssertTrue(LeafspanSketchHachure.hachurePath(for: .ellipse, in: exactHeightLimit, seed: "h10").ops.isEmpty)
    }

    func testHachurePathClampsRoughnessToZeroThroughTwo() {
        let rect = CGRect(x: 10, y: 10, width: 120, height: 80)
        let negative = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "clamp", roughness: -1.5)
        let zero = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "clamp", roughness: 0.0)
        XCTAssertEqual(negative, zero)

        let aboveMax = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "clamp", roughness: 4.0)
        let maxVal = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "clamp", roughness: 2.0)
        XCTAssertEqual(aboveMax, maxVal)
    }

    func testHachurePathExplicitSpacingControlsSegmentDensityAndSeedVariesGeometry() {
        let rect = CGRect(x: 0, y: 0, width: 160, height: 100)
        let dense = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "s1", spacing: 5)
        let sparse = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "s1", spacing: 18)
        XCTAssertGreaterThan(dense.ops.count, sparse.ops.count)

        let otherSeed = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "s2", spacing: 10)
        let firstSeed = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "s1", spacing: 10)
        XCTAssertNotEqual(firstSeed, otherSeed)
    }

    func testClippedHatchSegmentsStayInsideDiamondAndEllipseBounds() {
        let rect = CGRect(x: 20, y: 40, width: 140, height: 90)
        let rx = rect.width / 2
        let ry = rect.height / 2
        let cx = rect.midX
        let cy = rect.midY
        let eps: CGFloat = 1e-3

        for angle in [CGFloat(0), 90, -41, 49] {
            let diamondSegs = LeafspanSketchHachure.clippedHatchSegments(for: .diamond, in: rect, angleDegrees: angle, step: 8)
            XCTAssertFalse(diamondSegs.isEmpty, "Diamond segments missing for angle \(angle)")
            for (p0, p1) in diamondSegs {
                XCTAssertGreaterThan(hypot(p1.x - p0.x, p1.y - p0.y), 3.0 - eps)
                for p in [p0, p1] {
                    let norm = abs(p.x - cx) / rx + abs(p.y - cy) / ry
                    XCTAssertLessThanOrEqual(norm, 1.0 + eps, "Point \(p) escaped diamond at angle \(angle)")
                }
            }

            let ellipseSegs = LeafspanSketchHachure.clippedHatchSegments(for: .ellipse, in: rect, angleDegrees: angle, step: 8)
            XCTAssertFalse(ellipseSegs.isEmpty, "Ellipse segments missing for angle \(angle)")
            for (p0, p1) in ellipseSegs {
                XCTAssertGreaterThan(hypot(p1.x - p0.x, p1.y - p0.y), 3.0 - eps)
                for p in [p0, p1] {
                    let dx = (p.x - cx) / rx
                    let dy = (p.y - cy) / ry
                    XCTAssertLessThanOrEqual(dx * dx + dy * dy, 1.0 + eps, "Point \(p) escaped ellipse at angle \(angle)")
                }
            }
        }
    }

    func testClippedHatchSegmentsRespectBoundingRectAndStepForPolygons() {
        let rect = CGRect(x: 16, y: 24, width: 180, height: 100)
        let shapes: [LeafspanCanvasNodeShape] = [.rectangle, .rounded, .parallelogram, .hexagon]
        let eps: CGFloat = 1e-3

        for shape in shapes {
            let fine = LeafspanSketchHachure.clippedHatchSegments(for: shape, in: rect, angleDegrees: -41, step: 6)
            let coarse = LeafspanSketchHachure.clippedHatchSegments(for: shape, in: rect, angleDegrees: -41, step: 20)
            XCTAssertGreaterThan(fine.count, coarse.count, "Expected denser hatch for \(shape.rawValue)")

            for (p0, p1) in fine {
                for p in [p0, p1] {
                    XCTAssertTrue(p.x.isFinite && p.y.isFinite)
                    XCTAssertGreaterThanOrEqual(p.x, rect.minX - eps)
                    XCTAssertLessThanOrEqual(p.x, rect.maxX + eps)
                    XCTAssertGreaterThanOrEqual(p.y, rect.minY - eps)
                    XCTAssertLessThanOrEqual(p.y, rect.maxY + eps)
                }
            }
        }
    }

    func testClippedHatchSegmentsHandleTinyStepAndParallelEdgesGracefully() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 60)
        let horizontal = LeafspanSketchHachure.clippedHatchSegments(for: .rectangle, in: rect, angleDegrees: 0, step: 10)
        let vertical = LeafspanSketchHachure.clippedHatchSegments(for: .rectangle, in: rect, angleDegrees: 90, step: 10)
        XCTAssertFalse(horizontal.isEmpty)
        XCTAssertFalse(vertical.isEmpty)
        for (p0, p1) in horizontal {
            XCTAssertEqual(p0.y, p1.y, accuracy: 1e-4)
            XCTAssertEqual(abs(p1.x - p0.x), rect.width, accuracy: 1e-3)
        }
        for (p0, p1) in vertical {
            XCTAssertEqual(p0.x, p1.x, accuracy: 1e-4)
            XCTAssertEqual(abs(p1.y - p0.y), rect.height, accuracy: 1e-3)
        }
    }
}
