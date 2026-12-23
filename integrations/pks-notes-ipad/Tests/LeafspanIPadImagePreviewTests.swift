import LeafspanShared
import PencilKit
import SwiftUI
import UIKit
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadImagePreviewTests: XCTestCase {
    private func makeStroke(yOffset: CGFloat) -> PKStroke {
        let ink = PKInk(.pen, color: .systemRed)
        let points = [
            PKStrokePoint(
                location: CGPoint(x: 20, y: 20 + yOffset),
                timeOffset: 0,
                size: CGSize(width: 4, height: 4),
                opacity: 1,
                force: 1,
                azimuth: 0,
                altitude: .pi / 2
            ),
            PKStrokePoint(
                location: CGPoint(x: 120, y: 20 + yOffset),
                timeOffset: 0.1,
                size: CGSize(width: 4, height: 4),
                opacity: 1,
                force: 1,
                azimuth: 0,
                altitude: .pi / 2
            ),
        ]
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        return PKStroke(ink: ink, path: path)
    }

    func testImageInkCanvasSyncsLastKnownDrawingAcrossUndoAndSubsequentStroke() async throws {
        var drawing = PKDrawing()
        var history = LeafspanSnapshotUndoHistory<PKDrawing>(maxEntries: 25)
        let binding = Binding(get: { drawing }, set: { drawing = $0 })
        let coordinator = IPadImageInkCanvas.Coordinator(
            drawing: binding,
            onStrokeCommitted: { previous, updated in
                history.recordPrevious(previous, current: updated)
            }
        )
        let canvas = PKCanvasView()
        canvas.delegate = coordinator

        let stroke1 = makeStroke(yOffset: 0)
        let stroke2 = makeStroke(yOffset: 30)
        let stroke3 = makeStroke(yOffset: 60)

        // 1. User draws stroke 1
        canvas.drawing = PKDrawing(strokes: [stroke1])
        coordinator.canvasViewDrawingDidChange(canvas)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(drawing.strokes.count, 1)
        XCTAssertEqual(history.snapshots.count, 1)
        XCTAssertTrue(history.snapshots[0].strokes.isEmpty)

        // 2. User draws stroke 2
        canvas.drawing = PKDrawing(strokes: [stroke1, stroke2])
        coordinator.canvasViewDrawingDidChange(canvas)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(drawing.strokes.count, 2)
        XCTAssertEqual(history.snapshots.count, 2)
        XCTAssertEqual(history.snapshots[1].strokes.count, 1)

        // 3. User taps Undo -> canvas syncs back to [stroke1]; coordinator.lastKnownDrawing MUST update
        let undone = try XCTUnwrap(history.popUndo(from: drawing, emptyFallback: PKDrawing()))
        drawing = undone
        IPadImageInkCanvas.syncCanvas(canvas, drawing: drawing, coordinator: coordinator)
        XCTAssertEqual(canvas.drawing.strokes.count, 1)
        XCTAssertEqual(coordinator.lastKnownDrawing.strokes.count, 1)

        // 4. User draws stroke 3 -> history must record [stroke1], NOT the undone [stroke1, stroke2]
        canvas.drawing = PKDrawing(strokes: [stroke1, stroke3])
        coordinator.canvasViewDrawingDidChange(canvas)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(drawing.strokes.count, 2)
        XCTAssertEqual(history.snapshots.last?.strokes.count, 1)

        // 5. Next Undo must restore [stroke1] (never resurrect stroke2)
        let afterSecondUndo = try XCTUnwrap(history.popUndo(from: drawing, emptyFallback: PKDrawing()))
        drawing = afterSecondUndo
        IPadImageInkCanvas.syncCanvas(canvas, drawing: drawing, coordinator: coordinator)
        XCTAssertEqual(drawing.strokes.count, 1)
        XCTAssertEqual(drawing.strokes.first?.renderBounds, stroke1.renderBounds)

        // 6. Final Undo clears to empty
        let cleared = try XCTUnwrap(history.popUndo(from: drawing, emptyFallback: PKDrawing()))
        drawing = cleared
        IPadImageInkCanvas.syncCanvas(canvas, drawing: drawing, coordinator: coordinator)
        XCTAssertTrue(drawing.strokes.isEmpty)
        XCTAssertTrue(coordinator.lastKnownDrawing.strokes.isEmpty)
    }
}
