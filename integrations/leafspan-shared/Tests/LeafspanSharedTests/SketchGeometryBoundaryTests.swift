import CoreGraphics
import XCTest
@testable import LeafspanShared

final class SketchGeometryBoundaryTests: XCTestCase {
    private func allPointsFinite(in path: LeafspanSketchPath) -> Bool {
        path.ops.allSatisfy { op in
            switch op {
            case .move(let pt), .line(let pt):
                return pt.x.isFinite && pt.y.isFinite
            case .quadCurve(let to, let control):
                return to.x.isFinite && to.y.isFinite && control.x.isFinite && control.y.isFinite
            case .cubicCurve(let to, let c1, let c2):
                return to.x.isFinite && to.y.isFinite
                    && c1.x.isFinite && c1.y.isFinite
                    && c2.x.isFinite && c2.y.isFinite
            }
        }
    }

    func testShapePathsGuardsNonFiniteRectAndNormalizesNonFiniteRoughness() {
        let nonFiniteRects: [CGRect] = [
            CGRect(x: CGFloat.nan, y: 0, width: 100, height: 60),
            CGRect(x: 0, y: CGFloat.infinity, width: 100, height: 60),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 60),
            CGRect(x: 0, y: 0, width: 100, height: CGFloat.nan),
        ]
        for rect in nonFiniteRects {
            XCTAssertTrue(
                LeafspanSketchGeometry.shapePaths(for: .rectangle, in: rect, seed: "nf").isEmpty
            )
        }

        let valid = CGRect(x: 10, y: 20, width: 120, height: 80)
        for roughness in [CGFloat.nan, .infinity, -.infinity] {
            let paths = LeafspanSketchGeometry.shapePaths(
                for: .diamond,
                in: valid,
                seed: "r-nf",
                roughness: roughness
            )
            XCTAssertEqual(paths.count, 2)
            XCTAssertTrue(paths.allSatisfy(allPointsFinite))
        }
    }

    func testConnectorSketchGuardsNonFiniteEndpointsOverflowDistanceAndArrowLength() {
        let styles: [LeafspanCanvasConnectorStyle] = [.straight, .curved, .elbow, .dashed]
        for style in styles {
            let nanResult = LeafspanSketchGeometry.connectorSketch(
                from: CGPoint(x: CGFloat.nan, y: 0),
                to: CGPoint(x: 100, y: 80),
                style: style,
                seed: "nan"
            )
            XCTAssertTrue(nanResult.curve.ops.isEmpty)
            XCTAssertTrue(nanResult.arrowhead.ops.isEmpty)
            XCTAssertEqual(nanResult.tipAngle, 0)

            let infResult = LeafspanSketchGeometry.connectorSketch(
                from: CGPoint(x: 0, y: 0),
                to: CGPoint(x: 100, y: CGFloat.infinity),
                style: style,
                seed: "inf"
            )
            XCTAssertTrue(infResult.curve.ops.isEmpty)
            XCTAssertTrue(infResult.arrowhead.ops.isEmpty)

            let overflowResult = LeafspanSketchGeometry.connectorSketch(
                from: CGPoint(x: -1e308, y: 0),
                to: CGPoint(x: 1e308, y: 0),
                style: style,
                seed: "overflow"
            )
            XCTAssertEqual(overflowResult.curve.ops.count, 2)
            XCTAssertTrue(overflowResult.arrowhead.ops.isEmpty)
            XCTAssertTrue(allPointsFinite(in: overflowResult.curve))

            let safeResult = LeafspanSketchGeometry.connectorSketch(
                from: CGPoint(x: 0, y: 0),
                to: CGPoint(x: 120, y: 90),
                style: style,
                seed: "safe-arrow",
                roughness: .nan,
                arrowLength: .infinity
            )
            XCTAssertFalse(safeResult.curve.ops.isEmpty)
            XCTAssertFalse(safeResult.arrowhead.ops.isEmpty)
            XCTAssertTrue(allPointsFinite(in: safeResult.curve))
            XCTAssertTrue(allPointsFinite(in: safeResult.arrowhead))
            XCTAssertTrue(safeResult.tipAngle.isFinite)
        }
    }

    func testRoutedConnectorSketchGuardsNonFiniteWaypointsOverflowSegmentsAndNegativeArrowLength() {
        let nanWaypoints = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: CGFloat.nan, y: 40),
            CGPoint(x: 120, y: 80),
        ]
        let rejected = LeafspanSketchGeometry.routedConnectorSketch(
            waypoints: nanWaypoints,
            style: .elbow,
            seed: "routed-nan"
        )
        XCTAssertTrue(rejected.curve.ops.isEmpty)
        XCTAssertTrue(rejected.arrowhead.ops.isEmpty)

        let overflowWaypoints = [
            CGPoint(x: -1e308, y: 0),
            CGPoint(x: 1e308, y: 0),
            CGPoint(x: 1e308, y: 100),
        ]
        let overflowed = LeafspanSketchGeometry.routedConnectorSketch(
            waypoints: overflowWaypoints,
            style: .curved,
            seed: "routed-overflow",
            arrowLength: .nan
        )
        XCTAssertFalse(overflowed.curve.ops.isEmpty)
        XCTAssertTrue(allPointsFinite(in: overflowed.curve))
        XCTAssertTrue(allPointsFinite(in: overflowed.arrowhead))
        XCTAssertTrue(overflowed.tipAngle.isFinite)

        let zeroArrow = LeafspanSketchGeometry.routedConnectorSketch(
            waypoints: [
                CGPoint(x: 0, y: 0),
                CGPoint(x: 60, y: 0),
                CGPoint(x: 60, y: 80),
            ],
            style: .elbow,
            seed: "neg-arrow",
            arrowLength: -12
        )
        XCTAssertFalse(zeroArrow.curve.ops.isEmpty)
        XCTAssertTrue(allPointsFinite(in: zeroArrow.curve))
        XCTAssertTrue(allPointsFinite(in: zeroArrow.arrowhead))
        // Negative arrow length clamps to 0, collapsing arrowhead tips onto the endpoint.
        let expectedEnd = LeafspanSketchPoint(x: 60, y: 80)
        XCTAssertEqual(
            zeroArrow.arrowhead.ops,
            [.move(expectedEnd), .line(expectedEnd), .line(expectedEnd)]
        )
    }
}
