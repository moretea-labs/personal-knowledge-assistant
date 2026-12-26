import CoreGraphics
import XCTest
@testable import LeafspanShared

final class SketchHachureGeometryBoundaryTests: XCTestCase {
    func testHachurePathRejectsNonFiniteAndNullOrInfiniteRects() {
        let invalidRects: [CGRect] = [
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 120, height: 80),
            CGRect(x: 0, y: CGFloat.infinity, width: 120, height: 80),
            CGRect(x: 0, y: 0, width: CGFloat.nan, height: 80),
            CGRect(x: 0, y: 0, width: 120, height: CGFloat.infinity),
            CGRect(x: 0, y: 0, width: -CGFloat.infinity, height: 80),
            CGRect(x: CGFloat.greatestFiniteMagnitude, y: 0, width: 120, height: 80),
        ]

        for rect in invalidRects {
            let path = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "bad-rect", crossHatch: true)
            XCTAssertTrue(path.ops.isEmpty, "Expected empty hachure path for rect \(rect)")
            let segs = LeafspanSketchHachure.clippedHatchSegments(for: .ellipse, in: rect, angleDegrees: -41, step: 8)
            XCTAssertTrue(segs.isEmpty, "Expected empty hatch segments for rect \(rect)")
        }
    }

    func testHachurePathTreatsNonFiniteRoughnessAsDefaultOne() {
        let rect = CGRect(x: 0, y: 0, width: 120, height: 80)
        let baseline = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "rough", roughness: 1.0)
        XCTAssertFalse(baseline.ops.isEmpty)

        for value in [CGFloat.nan, .infinity, -.infinity] {
            let result = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "rough", roughness: value)
            XCTAssertEqual(result, baseline, "Expected non-finite roughness \(value) to default to 1.0")
        }
    }

    func testHachurePathRejectsInvalidSpacingWithoutHanging() {
        let rect = CGRect(x: 0, y: 0, width: 120, height: 80)
        for spacing in [CGFloat(0), -5, .nan, .infinity, -.infinity] {
            let path = LeafspanSketchHachure.hachurePath(for: .rectangle, in: rect, seed: "bad-spacing", spacing: spacing)
            XCTAssertTrue(path.ops.isEmpty, "Expected empty path for invalid spacing \(spacing)")
        }
    }

    func testClippedHatchSegmentsRejectInvalidStepAndAngle() {
        let rect = CGRect(x: 0, y: 0, width: 120, height: 80)
        for step in [CGFloat(0), -1, .nan, .infinity, -.infinity] {
            XCTAssertTrue(
                LeafspanSketchHachure.clippedHatchSegments(for: .rectangle, in: rect, angleDegrees: -41, step: step).isEmpty,
                "Expected empty segments for invalid step \(step)"
            )
        }
        for angle in [CGFloat.nan, .infinity, -.infinity] {
            XCTAssertTrue(
                LeafspanSketchHachure.clippedHatchSegments(for: .ellipse, in: rect, angleDegrees: angle, step: 8).isEmpty,
                "Expected empty segments for invalid angle \(angle)"
            )
        }
    }

    func testClippedHatchSegmentsCapsIterationsForTinyPositiveStep() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 60)
        let segs = LeafspanSketchHachure.clippedHatchSegments(for: .rectangle, in: rect, angleDegrees: -41, step: 1e-12)
        XCTAssertLessThanOrEqual(segs.count, 4096)
        for (p0, p1) in segs {
            XCTAssertTrue(p0.x.isFinite && p0.y.isFinite && p1.x.isFinite && p1.y.isFinite)
        }
    }

    func testClippedHatchSegmentsHandleHugeFiniteAngleWithoutNaN() {
        let rect = CGRect(x: 0, y: 0, width: 140, height: 90)
        let hugeAngles: [CGFloat] = [1e100, -1e100, 1e308, -1e308]
        for angle in hugeAngles {
            let polySegs = LeafspanSketchHachure.clippedHatchSegments(for: .diamond, in: rect, angleDegrees: angle, step: 10)
            let ellipseSegs = LeafspanSketchHachure.clippedHatchSegments(for: .ellipse, in: rect, angleDegrees: angle, step: 10)
            for (p0, p1) in polySegs + ellipseSegs {
                XCTAssertTrue(p0.x.isFinite && p0.y.isFinite && p1.x.isFinite && p1.y.isFinite)
            }
        }
    }

    func testClippedHatchSegmentsRejectHugeOverflowingRect() {
        let huge = CGRect(x: -1e307, y: -1e307, width: 2e307, height: 2e307)
        XCTAssertTrue(LeafspanSketchHachure.clippedHatchSegments(for: .rectangle, in: huge, angleDegrees: -41, step: 10).isEmpty)
        XCTAssertTrue(LeafspanSketchHachure.hachurePath(for: .rectangle, in: huge, seed: "huge").ops.isEmpty)
    }

    func testHachurePathProducesFiniteOpsForCrossHatchAcrossAllShapes() {
        let rect = CGRect(x: 12, y: 24, width: 160, height: 100)
        let shapes: [LeafspanCanvasNodeShape] = [
            .rectangle, .rounded, .diamond, .ellipse, .parallelogram, .hexagon,
            .sticky, .text, .database, .document, .subprocess,
        ]
        for shape in shapes {
            let path = LeafspanSketchHachure.hachurePath(for: shape, in: rect, seed: shape.rawValue, crossHatch: true)
            XCTAssertFalse(path.ops.isEmpty, "Expected ops for \(shape.rawValue)")
            for op in path.ops {
                switch op {
                case let .move(pt), let .line(pt):
                    XCTAssertTrue(pt.x.isFinite && pt.y.isFinite)
                case let .quadCurve(to, ctrl):
                    XCTAssertTrue(to.x.isFinite && to.y.isFinite && ctrl.x.isFinite && ctrl.y.isFinite)
                case let .cubicCurve(to, c1, c2):
                    XCTAssertTrue(to.x.isFinite && to.y.isFinite && c1.x.isFinite && c1.y.isFinite && c2.x.isFinite && c2.y.isFinite)
                }
            }
        }
    }
}
