import Foundation
import LeafspanShared
import PencilKit
import UIKit

@MainActor
final class IPadPencilKitInkCoordinator: NSObject, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
    var host: IPadInkHostState
    weak var canvas: PKCanvasView?
    weak var twoFingerUndoTap: UITapGestureRecognizer?
    weak var threeFingerRedoTap: UITapGestureRecognizer?
    var appliedExternalRevision = -1
    var appliedUndoScopeKey: String? = nil
    var appliedRemovedUndoScopeRevision = 0
    var appliedResetUndoScopesRevision = 0
    var appliedCenterRevision = 0
    var appliedResetRevision = 0
    var appliedPanRevision = 0
    var didInitiallyPosition = false
    var isApplyingExternalDrawing = false
    var pendingSnapStrokeCount: Int?
    var documentSize = CGSize(width: 1, height: 1)
    var baseCanvasSize = CGSize(width: 1, height: 1)
    var lastViewportSize = CGSize.zero
    var isInfiniteCanvas = false
    var isReadOnly = false
    var hidesToolbars = false
    var appliedTool: LeafspanInkToolState?
    var appliedUsesPixelEraser: Bool?
    var appliedDrawingPolicy: PKCanvasViewDrawingPolicy?
    var appliedDrawingEnabled: Bool?
    var appliedPanMinTouches: Int?

    init(host: IPadInkHostState) {
        self.host = host
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isApplyingExternalDrawing else { return }
        if isReadOnly {
            isApplyingExternalDrawing = true
            let restoredDrawing: PKDrawing
            if let cachedDrawing = host.liveDrawing {
                restoredDrawing = cachedDrawing
            } else {
                let rawPayload = host.drawingPayload
                restoredDrawing = rawPayload.isEmpty ? PKDrawing() : ((try? PKDrawing(data: rawPayload)) ?? PKDrawing())
                host.setLiveDrawing(restoredDrawing)
            }
            canvasView.drawing = restoredDrawing
            isApplyingExternalDrawing = false
            return
        }
        host.acceptCanvasDrawing(
            canvasView.drawing,
            undoManager: canvasView.undoManager
        )
        if let expectedCount = pendingSnapStrokeCount {
            pendingSnapStrokeCount = nil
            if !isReadOnly, host.holdToSnapEnabled, canvasView.drawing.strokes.count > expectedCount {
                snapLastStroke(on: canvasView)
            }
        }
        if isInfiniteCanvas, !canvasView.isZooming, !canvasView.isDragging {
            expandInfiniteCanvasIfNeeded(canvasView)
        }
    }

    private func expandInfiniteCanvasIfNeeded(_ canvasView: PKCanvasView) {
        guard isInfiniteCanvas else { return }
        let nextSize = IPadPencilKitInkCanvas.resolvedDocumentSize(
            canvasSize: baseCanvasSize,
            isInfiniteCanvas: true,
            drawingBounds: canvasView.drawing.bounds,
            currentDocumentSize: documentSize
        )
        guard nextSize.width > documentSize.width + 0.5 || nextSize.height > documentSize.height + 0.5 else {
            return
        }
        documentSize = nextSize
        canvasView.contentSize = nextSize
        host.updateViewport(
            offset: canvasView.contentOffset,
            zoom: canvasView.zoomScale,
            viewport: canvasView.bounds.size,
            contentSize: nextSize
        )
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView.bounds.width > 50, scrollView.bounds.height > 50 {
            lastViewportSize = scrollView.bounds.size
        }
        host.updateViewport(
            offset: scrollView.contentOffset,
            zoom: scrollView.zoomScale,
            viewport: scrollView.bounds.size,
            contentSize: documentSize
        )
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        host.updateViewport(
            offset: scrollView.contentOffset,
            zoom: scrollView.zoomScale,
            viewport: scrollView.bounds.size,
            contentSize: documentSize
        )
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        if let canvas = scrollView as? PKCanvasView {
            expandInfiniteCanvasIfNeeded(canvas)
            IPadPencilKitInkCanvas.applyCenteredInsets(
                to: canvas,
                documentSize: documentSize,
                isInfiniteCanvas: isInfiniteCanvas,
                isReadOnly: isReadOnly,
                hidesToolbars: hidesToolbars,
                ignoreGestureState: true
            )
        }
        host.updateViewport(
            offset: scrollView.contentOffset,
            zoom: scrollView.zoomScale,
            viewport: scrollView.bounds.size,
            contentSize: documentSize
        )
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !decelerate, let canvas = scrollView as? PKCanvasView else { return }
        expandInfiniteCanvasIfNeeded(canvas)
        IPadPencilKitInkCanvas.applyCenteredInsets(
            to: canvas,
            documentSize: documentSize,
            isInfiniteCanvas: isInfiniteCanvas,
            isReadOnly: isReadOnly,
            hidesToolbars: hidesToolbars
        )
        host.updateViewport(
            offset: scrollView.contentOffset,
            zoom: scrollView.zoomScale,
            viewport: scrollView.bounds.size,
            contentSize: documentSize
        )
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if let canvas = scrollView as? PKCanvasView {
            expandInfiniteCanvasIfNeeded(canvas)
            IPadPencilKitInkCanvas.applyCenteredInsets(
                to: canvas,
                documentSize: documentSize,
                isInfiniteCanvas: isInfiniteCanvas,
                isReadOnly: isReadOnly,
                hidesToolbars: hidesToolbars
            )
        }
        host.updateViewport(
            offset: scrollView.contentOffset,
            zoom: scrollView.zoomScale,
            viewport: scrollView.bounds.size,
            contentSize: documentSize
        )
    }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        host.handlePencilDoubleTap()
    }

    func handlePencilTouchDetected() {
        guard !isReadOnly else { return }
        host.onFirstPencilDetected?()
    }

    func handleHoldToSnapTriggered(strokeCountAtBegan: Int) {
        guard !isReadOnly,
              host.holdToSnapEnabled,
              host.tool.kind == .pen || host.tool.kind == .highlighter,
              let canvas else {
            pendingSnapStrokeCount = nil
            return
        }
        // PKCanvasView does not commit the active stroke into `drawing.strokes` until touch ends.
        // Defer snapping until `canvasViewDrawingDidChange` when no new stroke has been committed yet
        // so we never corrupt the previous stroke.
        if canvas.drawing.strokes.count > strokeCountAtBegan {
            pendingSnapStrokeCount = nil
            snapLastStroke(on: canvas)
        } else {
            pendingSnapStrokeCount = strokeCountAtBegan
        }
    }

    func handleHoldToSnapCancelled() {
        pendingSnapStrokeCount = nil
    }

    private func snapLastStroke(on canvas: PKCanvasView) {
        guard !canvas.drawing.strokes.isEmpty else { return }
        var strokes = canvas.drawing.strokes
        guard let originalStroke = strokes.last else { return }
        let rawPoints = originalStroke.path.map {
            LeafspanInkDocumentPoint(x: Double($0.location.x), y: Double($0.location.y))
        }
        guard let snapped = LeafspanInkShapeSnapper.recognize(points: rawPoints),
              snapped.points.count >= 2 else {
            return
        }

        let referencePoint = originalStroke.path.first
        let strokeSize = referencePoint?.size ?? CGSize(width: host.tool.width, height: host.tool.width)
        let strokeOpacity = referencePoint?.opacity ?? 1.0
        let strokeForce = referencePoint?.force ?? 0.5
        let strokeAzimuth = referencePoint?.azimuth ?? 0
        let strokeAltitude = referencePoint?.altitude ?? (.pi / 2)
        let baseDate = originalStroke.path.creationDate

        let controlPoints: [PKStrokePoint] = snapped.points.enumerated().map { idx, pt in
            PKStrokePoint(
                location: CGPoint(x: pt.x, y: pt.y),
                timeOffset: TimeInterval(idx) * 0.01,
                size: strokeSize,
                opacity: strokeOpacity,
                force: strokeForce,
                azimuth: strokeAzimuth,
                altitude: strokeAltitude
            )
        }
        let snappedPath = PKStrokePath(controlPoints: controlPoints, creationDate: baseDate)
        let snappedStroke = PKStroke(
            ink: originalStroke.ink,
            path: snappedPath,
            transform: originalStroke.transform,
            mask: originalStroke.mask
        )

        let previousDrawing = canvas.drawing
        strokes[strokes.count - 1] = snappedStroke
        let nextDrawing = PKDrawing(strokes: strokes)

        isApplyingExternalDrawing = true
        canvas.drawing = nextDrawing
        isApplyingExternalDrawing = false

        if let undoManager = canvas.undoManager {
            undoManager.registerUndo(withTarget: self) { [weak canvas] coordinator in
                guard let canvas else { return }
                coordinator.isApplyingExternalDrawing = true
                canvas.drawing = previousDrawing
                coordinator.isApplyingExternalDrawing = false
                coordinator.host.acceptCanvasDrawing(previousDrawing, undoManager: canvas.undoManager)
            }
            undoManager.setActionName("Snap Shape")
        }

        host.acceptCanvasDrawing(nextDrawing, undoManager: canvas.undoManager)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        host.onShapeSnapped?(snapped.kind)
    }

    @objc func handleTwoFingerTapUndo(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, !isReadOnly,
              canvas?.undoManager?.canUndo == true else { return }
        host.undo()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        host.onGestureFeedback?(.undid)
    }

    @objc func handleThreeFingerTapRedo(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, !isReadOnly,
              canvas?.undoManager?.canRedo == true else { return }
        host.redo()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        host.onGestureFeedback?(.redid)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === twoFingerUndoTap || gestureRecognizer === threeFingerRedoTap
    }

    @available(iOS 17.5, *)
    func pencilInteraction(
        _ interaction: UIPencilInteraction,
        didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze
    ) {
        let hoverLocation = squeeze.hoverPose?.location
        switch squeeze.phase {
        case .began:
            if let hoverLocation {
                host.pencilSqueezeLocation = hoverLocation
            }
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
        case .ended:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            host.handlePencilSqueeze(at: hoverLocation)
        default:
            break
        }
    }

    func normalizedPoint(
        from viewPoint: CGPoint
    ) -> LeafspanInkNormalizedPoint {
        let documentPoint = LeafspanInkDocumentPoint(
            x: viewPoint.x + (canvas?.contentOffset.x ?? 0),
            y: viewPoint.y + (canvas?.contentOffset.y ?? 0)
        )
        let space = LeafspanInkCoordinateSpace(
            canvasSize: .init(
                width: documentSize.width,
                height: documentSize.height
            )
        )
        return space.normalize(documentPoint)
    }
}
