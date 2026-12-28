import LeafspanShared
import PencilKit
import SwiftUI
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadInkCanvasTests: XCTestCase {
    private func makeTestDrawing(through point: CGPoint) -> PKDrawing {
        let points = [
            PKStrokePoint(
                location: CGPoint(x: 100, y: 100),
                timeOffset: 0,
                size: CGSize(width: 4, height: 4),
                opacity: 1,
                force: 0.5,
                azimuth: 0,
                altitude: .pi / 2
            ),
            PKStrokePoint(
                location: point,
                timeOffset: 0.1,
                size: CGSize(width: 4, height: 4),
                opacity: 1,
                force: 0.5,
                azimuth: 0,
                altitude: .pi / 2
            ),
        ]
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: path)
        return PKDrawing(strokes: [stroke])
    }

    func testInfiniteCanvasExpandsContentSizeImmediatelyOnExternalDrawingLoad() {
        let host = IPadInkHostState()
        let representable = IPadPencilKitInkCanvas(
            host: host,
            canvasSize: CGSize(width: 1024, height: 768),
            isInfiniteCanvas: true
        )
        let coordinator = representable.makeCoordinator()
        let canvas = LeafspanPKCanvasView()
        canvas.delegate = coordinator
        coordinator.canvas = canvas

        let largeDrawing = makeTestDrawing(through: CGPoint(x: 3100, y: 2900))
        host.replaceDrawingPayload(largeDrawing.dataRepresentation())

        representable.applyUpdate(to: canvas, coordinator: coordinator)
        XCTAssertGreaterThan(coordinator.documentSize.width, 3100)
        XCTAssertGreaterThan(coordinator.documentSize.height, 2900)
        XCTAssertEqual(coordinator.documentSize.width, 3600, accuracy: 0.5)
        XCTAssertEqual(coordinator.documentSize.height, 3600, accuracy: 0.5)
        XCTAssertEqual(canvas.contentSize, coordinator.documentSize)
    }

    func testPencilDoubleTapAndSqueezePreserveBrushStyleAndOpacityAcrossEraserToggle() {
        let fountainPen = LeafspanInkToolState(
            kind: .pen,
            brushStyle: .fountainPen,
            color: .init(red: 0.1, green: 0.2, blue: 0.8, alpha: 1.0),
            width: 6,
            opacity: 0.72
        )
        let host = IPadInkHostState(tool: fountainPen)

        host.handlePencilDoubleTap(preferredAction: .switchEraser)
        XCTAssertEqual(host.tool.kind, .eraser)
        XCTAssertEqual(host.tool.brushStyle, .fountainPen)
        XCTAssertEqual(host.tool.opacity, 0.72, accuracy: 0.001)

        host.handlePencilDoubleTap(preferredAction: .switchEraser)
        XCTAssertEqual(host.tool, fountainPen)

        if #available(iOS 17.5, *) {
            host.handlePencilSqueeze(at: CGPoint(x: 120, y: 240), preferredAction: .switchEraser)
            XCTAssertEqual(host.tool.kind, .eraser)
            XCTAssertEqual(host.tool.brushStyle, .fountainPen)
            XCTAssertEqual(host.tool.opacity, 0.72, accuracy: 0.001)
            XCTAssertEqual(host.pencilSqueezeLocation, CGPoint(x: 120, y: 240))

            host.handlePencilSqueeze(preferredAction: .switchPrevious)
            XCTAssertEqual(host.tool, fountainPen)
        }
    }

    func testCoordinatorGuardsReadOnlyDrawingChangesAndInfiniteExpansion() {
        let host = IPadInkHostState()
        let initialDrawing = makeTestDrawing(through: CGPoint(x: 300, y: 300))
        host.replaceDrawingPayload(initialDrawing.dataRepresentation())

        let coordinator = IPadPencilKitInkCoordinator(host: host)
        let canvas = LeafspanPKCanvasView()
        canvas.delegate = coordinator
        coordinator.canvas = canvas
        coordinator.isInfiniteCanvas = true
        coordinator.baseCanvasSize = CGSize(width: 1024, height: 768)
        coordinator.documentSize = CGSize(width: 2400, height: 2400)

        // Read-only mode must revert unauthorized canvas drawing mutations back to host's drawing.
        coordinator.isReadOnly = true
        canvas.drawing = makeTestDrawing(through: CGPoint(x: 900, y: 900))
        coordinator.canvasViewDrawingDidChange(canvas)
        XCTAssertEqual(canvas.drawing.bounds.maxX, initialDrawing.bounds.maxX, accuracy: 1.0)

        // Editable infinite canvas must expand documentSize when a stroke extends near edge.
        coordinator.isReadOnly = false
        let expandedDrawing = makeTestDrawing(through: CGPoint(x: 2600, y: 2700))
        canvas.drawing = expandedDrawing
        coordinator.canvasViewDrawingDidChange(canvas)
        XCTAssertGreaterThan(coordinator.documentSize.width, 2400)
        XCTAssertGreaterThan(coordinator.documentSize.height, 2400)
        XCTAssertEqual(canvas.contentSize, coordinator.documentSize)
    }

    func testCoordinatorDefersOrIgnoresHoldToSnapWhenReadOnlyOrDisabled() {
        let host = IPadInkHostState()
        host.holdToSnapEnabled = false
        let coordinator = IPadPencilKitInkCoordinator(host: host)
        let canvas = LeafspanPKCanvasView()
        coordinator.canvas = canvas

        coordinator.handleHoldToSnapTriggered(strokeCountAtBegan: 0)
        XCTAssertNil(coordinator.pendingSnapStrokeCount)

        // Enabled pen mode defers snap when stroke is not yet committed to drawing.strokes
        host.holdToSnapEnabled = true
        coordinator.handleHoldToSnapTriggered(strokeCountAtBegan: 0)
        XCTAssertEqual(coordinator.pendingSnapStrokeCount, 0)

        coordinator.handleHoldToSnapCancelled()
        XCTAssertNil(coordinator.pendingSnapStrokeCount)
    }
}
