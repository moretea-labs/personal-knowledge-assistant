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
            writebackDebounceInterval: 0,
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

    func testImageInkCanvasIsolatesUndoManagerAndClearsOnSync() throws {
        var drawing = PKDrawing()
        let binding = Binding(get: { drawing }, set: { drawing = $0 })
        let inkCanvas = IPadImageInkCanvas(
            drawing: binding,
            tool: PKInkingTool(.pen, color: .systemRed, width: 3.5),
            onStrokeCommitted: { _, _ in }
        )
        let coordinator = inkCanvas.makeCoordinator()
        let canvas = LeafspanPKCanvasView()
        let externalWindowUndo = UndoManager()
        var externalValue = 0
        externalWindowUndo.registerUndo(withTarget: canvas) { _ in
            externalValue = 42
        }

        let canvasUndo = try XCTUnwrap(canvas.undoManager)
        XCTAssertFalse(canvasUndo === externalWindowUndo)
        XCTAssertTrue(externalWindowUndo.canUndo)

        canvasUndo.registerUndo(withTarget: canvas) { _ in }
        XCTAssertTrue(canvasUndo.canUndo)

        let stroke = makeStroke(yOffset: 10)
        drawing = PKDrawing(strokes: [stroke])
        IPadImageInkCanvas.syncCanvas(canvas, drawing: drawing, coordinator: coordinator)

        XCTAssertFalse(canvasUndo.canUndo, "External canvas sync must clear dedicated canvas undo stack")
        XCTAssertTrue(externalWindowUndo.canUndo, "External window undo stack must remain isolated and untouched")
        XCTAssertEqual(externalValue, 0)
    }

    func testAnnotationSessionStateRejectsStaleSaveAfterReloadOrDisappear() {
        let session = IPadImageAnnotationSessionState()
        let gen1 = session.beginLoadGeneration()
        XCTAssertTrue(session.isCurrent(gen1))

        // Refresh / reload advances generation -> in-flight gen1 save must be treated as stale.
        let gen2 = session.beginLoadGeneration()
        XCTAssertNotEqual(gen1, gen2)
        XCTAssertFalse(session.isCurrent(gen1))
        XCTAssertTrue(session.isCurrent(gen2))

        // Disappearing invalidates current generation until re-appearing.
        session.markDisappeared()
        XCTAssertFalse(session.isCurrent(gen2))

        session.markAppeared()
        XCTAssertTrue(session.isCurrent(gen2))
    }

    func testAnnotationSessionStateInvalidatesInFlightSaveAcrossDisappearCancelAndReload() {
        let session = IPadImageAnnotationSessionState()
        _ = session.beginLoadGeneration()
        let save1 = session.beginSaveGeneration()
        XCTAssertTrue(session.isSaveCurrent(loadGeneration: save1.loadGeneration, saveGeneration: save1.saveGeneration))

        // Transient disappear + reappear must keep prior in-flight save invalidated.
        session.markDisappeared()
        XCTAssertFalse(session.isSaveCurrent(loadGeneration: save1.loadGeneration, saveGeneration: save1.saveGeneration))
        session.markAppeared()
        XCTAssertFalse(session.isSaveCurrent(loadGeneration: save1.loadGeneration, saveGeneration: save1.saveGeneration))

        // Cancel invalidates active save generation immediately.
        let save2 = session.beginSaveGeneration()
        XCTAssertTrue(session.isSaveCurrent(loadGeneration: save2.loadGeneration, saveGeneration: save2.saveGeneration))
        session.cancelActiveSave()
        XCTAssertFalse(session.isSaveCurrent(loadGeneration: save2.loadGeneration, saveGeneration: save2.saveGeneration))

        // Reload advances both load and save generations.
        let save3 = session.beginSaveGeneration()
        _ = session.beginLoadGeneration()
        XCTAssertFalse(session.isSaveCurrent(loadGeneration: save3.loadGeneration, saveGeneration: save3.saveGeneration))
    }

    func testCloudEvictedImageFailurePolicySurfacesDownloadAndRetryActions() {
        let evicted = IPadPDFLoadFailurePolicy.resolve(isCloudEvicted: true, trackerState: nil)
        XCTAssertTrue(evicted.showsDownloadButton)
        XCTAssertFalse(evicted.isDownloading)

        let downloading = IPadPDFLoadFailurePolicy.resolve(isCloudEvicted: true, trackerState: .downloading)
        XCTAssertFalse(downloading.showsDownloadButton)
        XCTAssertTrue(downloading.isDownloading)
    }

    func testImageAnnotationToolbarPolicyEnforcesTargetsSaveGateSelectionAndZoomFormatting() {
        XCTAssertGreaterThanOrEqual(IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget, 44)

        XCTAssertFalse(IPadImageAnnotationToolbarPolicy.canSave(strokeCount: 0, isSaving: false))
        XCTAssertFalse(IPadImageAnnotationToolbarPolicy.canSave(strokeCount: 2, isSaving: true))
        XCTAssertTrue(IPadImageAnnotationToolbarPolicy.canSave(strokeCount: 1, isSaving: false))

        XCTAssertTrue(IPadImageAnnotationToolbarPolicy.showsColorSwatches(toolKind: 0))
        XCTAssertTrue(IPadImageAnnotationToolbarPolicy.showsColorSwatches(toolKind: 1))
        XCTAssertFalse(IPadImageAnnotationToolbarPolicy.showsColorSwatches(toolKind: 2))

        XCTAssertTrue(IPadImageAnnotationToolbarPolicy.showsStrokeWidthTiers(toolKind: 0))
        XCTAssertFalse(IPadImageAnnotationToolbarPolicy.showsStrokeWidthTiers(toolKind: 1))
        XCTAssertFalse(IPadImageAnnotationToolbarPolicy.showsStrokeWidthTiers(toolKind: 2))

        XCTAssertTrue(IPadImageAnnotationToolbarPolicy.isToolSelected(0, activeToolKind: 0))
        XCTAssertFalse(IPadImageAnnotationToolbarPolicy.isToolSelected(1, activeToolKind: 0))
        XCTAssertTrue(IPadImageAnnotationToolbarPolicy.isSwatchSelected(2, activeColorIndex: 2))
        XCTAssertFalse(IPadImageAnnotationToolbarPolicy.isSwatchSelected(0, activeColorIndex: 2))
        XCTAssertTrue(IPadImageAnnotationToolbarPolicy.isWidthTierSelected(1, activeWidthTier: 1))
        XCTAssertFalse(IPadImageAnnotationToolbarPolicy.isWidthTierSelected(0, activeWidthTier: 1))

        XCTAssertEqual(IPadImageAnnotationToolbarPolicy.zoomPercentageText(effectiveScale: 1.5), "150%")
        XCTAssertEqual(IPadImageAnnotationToolbarPolicy.zoomPercentageText(effectiveScale: 2.2), "220%")
    }

    func testImageAnnotationToolbarPolicyControlsFingerDrawToggleAndDrawingPolicy() {
        XCTAssertTrue(IPadImageAnnotationToolbarPolicy.showsFingerDrawToggle(isPhone: false))
        XCTAssertFalse(IPadImageAnnotationToolbarPolicy.showsFingerDrawToggle(isPhone: true))

        XCTAssertFalse(IPadImageAnnotationToolbarPolicy.isFingerDrawSelected(false))
        XCTAssertTrue(IPadImageAnnotationToolbarPolicy.isFingerDrawSelected(true))

        let disabledMsg = IPadImageAnnotationToolbarPolicy.fingerDrawStatusMessage(fingerDraws: false)
        let enabledMsg = IPadImageAnnotationToolbarPolicy.fingerDrawStatusMessage(fingerDraws: true)
        XCTAssertFalse(disabledMsg.isEmpty)
        XCTAssertFalse(enabledMsg.isEmpty)
        XCTAssertNotEqual(disabledMsg, enabledMsg)

        XCTAssertEqual(
            IPadPencilKitInkCanvas.effectiveImageAnnotationDrawingPolicy(isPhone: false, fingerDraws: false),
            .pencilOnly
        )
        XCTAssertEqual(
            IPadPencilKitInkCanvas.effectiveImageAnnotationDrawingPolicy(isPhone: false, fingerDraws: true),
            .anyInput
        )
    }

    func testImageInkCanvasRevisionGateSkipsNoOpSyncAndDebouncesRapidStrokes() async throws {
        var drawing = PKDrawing()
        var commitCount = 0
        var lastPreviousCount = -1
        var lastUpdatedCount = -1
        let binding = Binding(get: { drawing }, set: { drawing = $0 })
        let coordinator = IPadImageInkCanvas.Coordinator(
            drawing: binding,
            writebackDebounceInterval: 0.25,
            onStrokeCommitted: { previous, updated in
                commitCount += 1
                lastPreviousCount = previous.strokes.count
                lastUpdatedCount = updated.strokes.count
            }
        )
        let canvas = LeafspanPKCanvasView()
        canvas.delegate = coordinator
        let stroke1 = makeStroke(yOffset: 0)
        let stroke2 = makeStroke(yOffset: 24)

        // Initial external sync runs once for revision 0.
        IPadImageInkCanvas.syncCanvas(canvas, drawing: drawing, externalRevision: 0, coordinator: coordinator)
        XCTAssertEqual(coordinator.appliedExternalRevision, 0)

        // User draws two rapid strokes; binding writeback is debounced instead of firing per stroke.
        canvas.drawing = PKDrawing(strokes: [stroke1])
        coordinator.canvasViewDrawingDidChange(canvas)
        let revAfterFirst = coordinator.drawingRevision
        canvas.drawing = PKDrawing(strokes: [stroke1, stroke2])
        coordinator.canvasViewDrawingDidChange(canvas)
        XCTAssertGreaterThan(coordinator.drawingRevision, revAfterFirst)
        XCTAssertTrue(coordinator.hasPendingWriteback)
        XCTAssertEqual(commitCount, 0)

        // Re-running syncCanvas with unchanged externalRevision MUST be a no-op and preserve user ink.
        IPadImageInkCanvas.syncCanvas(canvas, drawing: drawing, externalRevision: 0, coordinator: coordinator)
        XCTAssertEqual(canvas.drawing.strokes.count, 2)

        // Explicit flush (used by Save / Undo / Cancel) coalesces both strokes into one commit.
        coordinator.flushPendingWriteback()
        XCTAssertFalse(coordinator.hasPendingWriteback)
        XCTAssertEqual(commitCount, 1)
        XCTAssertEqual(lastPreviousCount, 0)
        XCTAssertEqual(lastUpdatedCount, 2)
        XCTAssertEqual(drawing.strokes.count, 2)

        // Advancing externalRevision forces sync and cancels any pending writeback.
        canvas.drawing = PKDrawing(strokes: [stroke1])
        coordinator.canvasViewDrawingDidChange(canvas)
        XCTAssertTrue(coordinator.hasPendingWriteback)
        let cleared = PKDrawing()
        IPadImageInkCanvas.syncCanvas(canvas, drawing: cleared, externalRevision: 1, coordinator: coordinator)
        XCTAssertFalse(coordinator.hasPendingWriteback)
        XCTAssertEqual(coordinator.appliedExternalRevision, 1)
        XCTAssertTrue(canvas.drawing.strokes.isEmpty)
    }
}
