import XCTest
@testable import LeafspanShared

final class InkShapeSnapperTests: XCTestCase {
    func testShouldTriggerHoldToSnapGate() {
        XCTAssertTrue(
            LeafspanInkShapeSnapper.shouldTriggerHoldToSnap(
                holdDuration: 0.45,
                maxDriftDuringHold: 3.0,
                pointCount: 12,
                isPenOrHighlighter: true,
                isEnabled: true
            )
        )
        XCTAssertFalse(
            LeafspanInkShapeSnapper.shouldTriggerHoldToSnap(
                holdDuration: 0.25,
                maxDriftDuringHold: 1.0,
                pointCount: 12,
                isPenOrHighlighter: true,
                isEnabled: true
            )
        )
        XCTAssertFalse(
            LeafspanInkShapeSnapper.shouldTriggerHoldToSnap(
                holdDuration: 0.6,
                maxDriftDuringHold: 9.0,
                pointCount: 12,
                isPenOrHighlighter: true,
                isEnabled: true
            )
        )
        XCTAssertFalse(
            LeafspanInkShapeSnapper.shouldTriggerHoldToSnap(
                holdDuration: 0.6,
                maxDriftDuringHold: 1.0,
                pointCount: 12,
                isPenOrHighlighter: false,
                isEnabled: true
            )
        )
        XCTAssertFalse(
            LeafspanInkShapeSnapper.shouldTriggerHoldToSnap(
                holdDuration: 0.6,
                maxDriftDuringHold: 1.0,
                pointCount: 12,
                isPenOrHighlighter: true,
                isEnabled: false
            )
        )
    }

    func testRecognizesNearHorizontalLineAndSnapsAngle() {
        var pts: [LeafspanInkDocumentPoint] = []
        for i in 0...20 {
            let t = Double(i) / 20.0
            let wobble = sin(t * .pi * 3) * 1.5
            pts.append(.init(x: 20 + t * 200, y: 100 + t * 8 + wobble))
        }
        let result = LeafspanInkShapeSnapper.recognize(points: pts)
        XCTAssertEqual(result?.kind, .line)
        XCTAssertEqual(result?.points.count, 2)
        XCTAssertEqual(result!.points[0].y, result!.points[1].y, accuracy: 0.001)
    }

    func testRecognizesNearVerticalLineAndSnapsAngle() {
        var pts: [LeafspanInkDocumentPoint] = []
        for i in 0...20 {
            let t = Double(i) / 20.0
            pts.append(.init(x: 80 + t * 6, y: 10 + t * 180))
        }
        let result = LeafspanInkShapeSnapper.recognize(points: pts)
        XCTAssertEqual(result?.kind, .line)
        XCTAssertEqual(result!.points[0].x, result!.points[1].x, accuracy: 0.001)
    }

    func testRecognizesCircle() {
        var pts: [LeafspanInkDocumentPoint] = []
        for i in 0...40 {
            let theta = (Double(i) / 40.0) * 2.0 * .pi
            let r = 60.0 + sin(theta * 5) * 2.0
            pts.append(.init(x: 150 + cos(theta) * r, y: 150 + sin(theta) * r))
        }
        let result = LeafspanInkShapeSnapper.recognize(points: pts)
        XCTAssertEqual(result?.kind, .circle)
        XCTAssertGreaterThan(result?.points.count ?? 0, 20)
    }

    func testRecognizesEllipse() {
        var pts: [LeafspanInkDocumentPoint] = []
        for i in 0...40 {
            let theta = (Double(i) / 40.0) * 2.0 * .pi
            pts.append(.init(x: 200 + cos(theta) * 110, y: 140 + sin(theta) * 50))
        }
        let result = LeafspanInkShapeSnapper.recognize(points: pts)
        XCTAssertEqual(result?.kind, .ellipse)
    }

    func testRecognizesRectangle() {
        var pts: [LeafspanInkDocumentPoint] = []
        func addEdge(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
            for i in 0..<10 {
                let t = Double(i) / 10.0
                pts.append(.init(x: x0 + (x1 - x0) * t, y: y0 + (y1 - y0) * t))
            }
        }
        addEdge(20, 20, 180, 20)
        addEdge(180, 20, 180, 120)
        addEdge(180, 120, 20, 120)
        addEdge(20, 120, 20, 20)
        pts.append(.init(x: 22, y: 21))

        let result = LeafspanInkShapeSnapper.recognize(points: pts)
        XCTAssertEqual(result?.kind, .rectangle)
        XCTAssertEqual(result?.points.count, 5)
    }

    func testRecognizesTriangle() {
        var pts: [LeafspanInkDocumentPoint] = []
        func addEdge(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
            for i in 0..<10 {
                let t = Double(i) / 10.0
                pts.append(.init(x: x0 + (x1 - x0) * t, y: y0 + (y1 - y0) * t))
            }
        }
        addEdge(100, 20, 190, 170)
        addEdge(190, 170, 10, 170)
        addEdge(10, 170, 100, 20)
        pts.append(.init(x: 102, y: 22))

        let result = LeafspanInkShapeSnapper.recognize(points: pts)
        XCTAssertEqual(result?.kind, .triangle)
        XCTAssertEqual(result?.points.count, 4)
    }

    func testRejectsShortOrAmbiguousScribble() {
        XCTAssertNil(LeafspanInkShapeSnapper.recognize(points: [.init(x: 0, y: 0), .init(x: 5, y: 5)]))
        XCTAssertNil(LeafspanInkShapeSnapper.recognize(points: [
            .init(x: .nan, y: 0), .init(x: 10, y: 10), .init(x: 20, y: 0), .init(x: 30, y: 10)
        ]))
        var zigzag: [LeafspanInkDocumentPoint] = []
        for i in 0..<24 {
            zigzag.append(.init(x: Double(i) * 10, y: (i.isMultiple(of: 2) ? 0 : 80)))
        }
        XCTAssertNil(LeafspanInkShapeSnapper.recognize(points: zigzag))
    }
}
