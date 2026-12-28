import Foundation
import LeafspanShared
import PencilKit
import SwiftUI
import UIKit

struct IPadPencilKitInkCanvas: UIViewRepresentable {
    typealias Coordinator = IPadPencilKitInkCoordinator

    @ObservedObject var host: IPadInkHostState
    let canvasSize: CGSize
    var isInfiniteCanvas: Bool = false
    var isReadOnly: Bool = false
    var hidesToolbars: Bool = false

    func makeCoordinator() -> Coordinator {
        IPadPencilKitInkCoordinator(host: host)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = LeafspanPKCanvasView()
        canvas.delegate = context.coordinator
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.alwaysBounceVertical = false
        canvas.alwaysBounceHorizontal = false
        canvas.minimumZoomScale = 0.25
        canvas.maximumZoomScale = 5
        canvas.bouncesZoom = true
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        installPencilAndGestureHandlers(on: canvas, coordinator: context.coordinator)
        context.coordinator.canvas = canvas
        configure(canvas, coordinator: context.coordinator)
        host.bindUndoManager(canvas.undoManager)
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        applyUpdate(to: canvas, coordinator: context.coordinator)
    }

    func applyUpdate(to canvas: PKCanvasView, coordinator: Coordinator) {
        coordinator.host = host
        syncUndoScopeIfNeeded(canvas, coordinator: coordinator)
        applyExternalLoadIfNeeded(canvas, coordinator: coordinator)
        configure(canvas, coordinator: coordinator)
        applyViewportCommandsIfNeeded(canvas, coordinator: coordinator)
    }

    private func installPencilAndGestureHandlers(
        on canvas: LeafspanPKCanvasView,
        coordinator: Coordinator
    ) {
        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = coordinator
        canvas.addInteraction(pencilInteraction)
        canvas.onPencilTouchDetected = { [weak coordinator] in
            coordinator?.handlePencilTouchDetected()
        }
        canvas.onHoldToSnapTriggered = { [weak coordinator] strokeCountAtBegan in
            coordinator?.handleHoldToSnapTriggered(strokeCountAtBegan: strokeCountAtBegan)
        }
        canvas.onHoldToSnapCancelled = { [weak coordinator] in
            coordinator?.handleHoldToSnapCancelled()
        }

        let threeFingerRedoTap = UITapGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handleThreeFingerTapRedo(_:))
        )
        threeFingerRedoTap.numberOfTouchesRequired = 3
        threeFingerRedoTap.numberOfTapsRequired = 1
        threeFingerRedoTap.cancelsTouchesInView = false
        threeFingerRedoTap.delaysTouchesBegan = false
        threeFingerRedoTap.delegate = coordinator

        let twoFingerUndoTap = UITapGestureRecognizer(
            target: coordinator,
            action: #selector(Coordinator.handleTwoFingerTapUndo(_:))
        )
        twoFingerUndoTap.numberOfTouchesRequired = 2
        twoFingerUndoTap.numberOfTapsRequired = 1
        twoFingerUndoTap.cancelsTouchesInView = false
        twoFingerUndoTap.delaysTouchesBegan = false
        twoFingerUndoTap.delegate = coordinator
        twoFingerUndoTap.require(toFail: threeFingerRedoTap)

        canvas.addGestureRecognizer(threeFingerRedoTap)
        canvas.addGestureRecognizer(twoFingerUndoTap)
        coordinator.twoFingerUndoTap = twoFingerUndoTap
        coordinator.threeFingerRedoTap = threeFingerRedoTap
    }

    private func applyExternalLoadIfNeeded(_ canvas: PKCanvasView, coordinator: Coordinator) {
        guard coordinator.appliedExternalRevision != host.externalLoadRevision else { return }
        coordinator.isApplyingExternalDrawing = true
        let resolvedDrawing: PKDrawing
        if let cachedDrawing = host.liveDrawing {
            resolvedDrawing = cachedDrawing
        } else {
            let rawPayload = host.drawingPayload
            resolvedDrawing = rawPayload.isEmpty ? PKDrawing() : ((try? PKDrawing(data: rawPayload)) ?? PKDrawing())
            host.setLiveDrawing(resolvedDrawing)
        }
        canvas.drawing = resolvedDrawing
        if host.shouldClearUndoOnExternalLoad {
            canvas.undoManager?.removeAllActions()
        }
        coordinator.appliedExternalRevision = host.externalLoadRevision
        coordinator.isApplyingExternalDrawing = false
        host.bindUndoManager(canvas.undoManager)
        scheduleInitialPositionIfNeeded(canvas, coordinator: coordinator, drawingBounds: resolvedDrawing.bounds)
    }

    private func scheduleInitialPositionIfNeeded(
        _ canvas: PKCanvasView,
        coordinator: Coordinator,
        drawingBounds: CGRect
    ) {
        guard !coordinator.didInitiallyPosition else { return }
        coordinator.didInitiallyPosition = true
        let infinite = isInfiniteCanvas
        let readOnly = isReadOnly
        let hiddenBars = hidesToolbars
        let targetSize = Self.resolvedDocumentSize(
            canvasSize: canvasSize,
            isInfiniteCanvas: infinite,
            drawingBounds: drawingBounds
        )
        DispatchQueue.main.async {
            if infinite {
                Self.centerCanvas(canvas, animated: false)
                return
            }
            let fitScale = Self.fitZoomScale(for: canvas, documentSize: targetSize)
            canvas.minimumZoomScale = min(0.25, fitScale * 0.8)
            if abs(canvas.zoomScale - fitScale) > 0.01 {
                canvas.setZoomScale(fitScale, animated: false)
            }
            Self.applyCenteredInsets(
                to: canvas,
                documentSize: targetSize,
                isInfiniteCanvas: infinite,
                isReadOnly: readOnly,
                hidesToolbars: hiddenBars,
                ignoreGestureState: true
            )
            let initialOffset = Self.initialPageOffset(
                for: canvas,
                documentSize: targetSize,
                zoomScale: canvas.zoomScale
            )
            canvas.setContentOffset(initialOffset, animated: false)
            host.updateViewport(offset: initialOffset, zoom: canvas.zoomScale, viewport: canvas.bounds.size)
        }
    }

    private func applyViewportCommandsIfNeeded(_ canvas: PKCanvasView, coordinator: Coordinator) {
        if coordinator.appliedCenterRevision != host.centerViewportRevision {
            coordinator.appliedCenterRevision = host.centerViewportRevision
            Self.centerCanvas(canvas, animated: true)
        }

        if coordinator.appliedResetRevision != host.resetViewportRevision {
            coordinator.appliedResetRevision = host.resetViewportRevision
            applyResetViewport(to: canvas, coordinator: coordinator)
        }

        if coordinator.appliedPanRevision != host.panTargetRevision,
           let target = host.panTargetPoint {
            coordinator.appliedPanRevision = host.panTargetRevision
            applyPanTarget(target, to: canvas)
        }
    }

    private func applyResetViewport(to canvas: PKCanvasView, coordinator: Coordinator) {
        let infinite = isInfiniteCanvas
        let targetSize = Self.resolvedDocumentSize(
            canvasSize: canvasSize,
            isInfiniteCanvas: infinite,
            drawingBounds: canvas.drawing.bounds,
            currentDocumentSize: coordinator.documentSize
        )
        let targetScale = infinite ? 1.0 : Self.fitZoomScale(for: canvas, documentSize: targetSize)
        canvas.setZoomScale(targetScale, animated: true)
        Self.applyCenteredInsets(
            to: canvas,
            documentSize: targetSize,
            isInfiniteCanvas: infinite,
            isReadOnly: isReadOnly,
            hidesToolbars: hidesToolbars,
            ignoreGestureState: true
        )
        if infinite {
            Self.centerCanvas(canvas, animated: true)
        } else {
            let targetOffset = Self.initialPageOffset(for: canvas, documentSize: targetSize, zoomScale: targetScale)
            canvas.setContentOffset(targetOffset, animated: true)
            host.updateViewport(offset: targetOffset, zoom: targetScale, viewport: canvas.bounds.size)
        }
    }

    private func applyPanTarget(_ target: CGPoint, to canvas: PKCanvasView) {
        let bounds = canvas.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let scale = max(canvas.zoomScale, 0.25)
        let maxX = max(0, canvas.contentSize.width * scale - bounds.width)
        let maxY = max(0, canvas.contentSize.height * scale - bounds.height)
        let offsetX = max(0, min(maxX, target.x * scale - bounds.width / 2))
        let offsetY = max(0, min(maxY, target.y * scale - bounds.height / 2))
        let nextOffset = CGPoint(x: offsetX, y: offsetY)
        canvas.setContentOffset(nextOffset, animated: true)
        host.updateViewport(offset: nextOffset, zoom: scale, viewport: bounds.size)
    }

    private func syncUndoScopeIfNeeded(_ canvas: PKCanvasView, coordinator: Coordinator) {
        guard let leafspanCanvas = canvas as? LeafspanPKCanvasView else { return }
        if coordinator.appliedResetUndoScopesRevision != host.resetAllUndoScopesRevision {
            coordinator.appliedResetUndoScopesRevision = host.resetAllUndoScopesRevision
            leafspanCanvas.resetAllUndoScopes()
            coordinator.appliedUndoScopeKey = nil
        }
        if coordinator.appliedRemovedUndoScopeRevision != host.removedUndoScopeRevision {
            coordinator.appliedRemovedUndoScopeRevision = host.removedUndoScopeRevision
            if let key = host.removedUndoScopeKey {
                leafspanCanvas.removeUndoScope(for: key)
                if coordinator.appliedUndoScopeKey == key {
                    coordinator.appliedUndoScopeKey = nil
                }
            }
        }
        if coordinator.appliedUndoScopeKey != host.activeUndoScopeKey {
            leafspanCanvas.switchUndoScope(to: host.activeUndoScopeKey)
            coordinator.appliedUndoScopeKey = host.activeUndoScopeKey
            host.bindUndoManager(leafspanCanvas.undoManager)
        }
    }

    static func resolvedDocumentSize(
        canvasSize: CGSize,
        isInfiniteCanvas: Bool,
        drawingBounds: CGRect = .null,
        currentDocumentSize: CGSize = .zero,
        expandMargin: CGFloat = 480,
        expandStep: CGFloat = 600
    ) -> CGSize {
        guard isInfiniteCanvas else {
            return CGSize(width: max(320, canvasSize.width), height: max(320, canvasSize.height))
        }
        let safeCurrentW = currentDocumentSize.width.isFinite ? currentDocumentSize.width : 0
        let safeCurrentH = currentDocumentSize.height.isFinite ? currentDocumentSize.height : 0
        var width = max(2400, canvasSize.width, safeCurrentW)
        var height = max(2400, canvasSize.height, safeCurrentH)
        let step = max(120, expandStep)
        let margin = max(0, expandMargin)
        if !drawingBounds.isNull, !drawingBounds.isEmpty,
           drawingBounds.maxX.isFinite, drawingBounds.maxY.isFinite {
            if drawingBounds.maxX + margin > width {
                width = ceil((drawingBounds.maxX + margin) / step) * step
            }
            if drawingBounds.maxY + margin > height {
                height = ceil((drawingBounds.maxY + margin) / step) * step
            }
        }
        return CGSize(width: width, height: height)
    }

    static func preservedFocalOffset(
        previousOffset: CGPoint,
        previousViewport: CGSize,
        newViewport: CGSize,
        zoomScale: CGFloat,
        contentSize: CGSize
    ) -> CGPoint {
        let scale = max(0.2, zoomScale.isFinite ? zoomScale : 1.0)
        guard previousViewport.width > 50, previousViewport.height > 50,
              newViewport.width > 50, newViewport.height > 50 else {
            return previousOffset
        }
        let centerDocX = (previousOffset.x + previousViewport.width / 2) / scale
        let centerDocY = (previousOffset.y + previousViewport.height / 2) / scale
        let maxOffsetX = max(0, contentSize.width * scale - newViewport.width)
        let maxOffsetY = max(0, contentSize.height * scale - newViewport.height)
        let nextX = max(0, min(maxOffsetX, centerDocX * scale - newViewport.width / 2))
        let nextY = max(0, min(maxOffsetY, centerDocY * scale - newViewport.height / 2))
        return CGPoint(x: nextX, y: nextY)
    }

    private static func fallbackScreenWidth(for canvas: PKCanvasView?) -> CGFloat {
        if let windowWidth = canvas?.window?.windowScene?.screen.bounds.width, windowWidth > 0 {
            return windowWidth
        }
        return 768
    }

    private static func fitZoomScale(for canvas: PKCanvasView, documentSize: CGSize) -> CGFloat {
        let viewportW = canvas.bounds.width > 0 ? canvas.bounds.width : fallbackScreenWidth(for: canvas)
        let horizontalInset = canvas.contentInset.left + canvas.contentInset.right
        let availableW = max(200, viewportW - horizontalInset)
        return min(1.0, max(0.2, availableW / max(1, documentSize.width)))
    }

    private static func initialPageOffset(for canvas: PKCanvasView, documentSize: CGSize, zoomScale: CGFloat) -> CGPoint {
        let viewportW = canvas.bounds.width > 0 ? canvas.bounds.width : fallbackScreenWidth(for: canvas)
        let scaledW = documentSize.width * zoomScale
        let horizontalInset = canvas.contentInset.left + canvas.contentInset.right
        let availableW = viewportW - horizontalInset
        let x: CGFloat
        if scaledW < availableW {
            x = -canvas.contentInset.left - (availableW - scaledW) / 2
        } else {
            x = -canvas.contentInset.left
        }
        return CGPoint(x: x, y: -canvas.contentInset.top)
    }

    static func centeredContentInsets(
        viewportSize: CGSize,
        documentSize: CGSize,
        zoomScale: CGFloat,
        isInfiniteCanvas: Bool,
        isReadOnly: Bool,
        hidesToolbars: Bool,
        fallbackViewportWidth: CGFloat = 768
    ) -> UIEdgeInsets {
        let isCompactViewport = (viewportSize.width > 0 ? viewportSize.width : fallbackViewportWidth) < 500
        let baseTop: CGFloat
        if isReadOnly {
            baseTop = isCompactViewport ? 62 : 20
        } else if hidesToolbars {
            baseTop = 20
        } else {
            baseTop = isCompactViewport ? 116 : 74
        }
        let baseBottom: CGFloat = (isReadOnly || hidesToolbars) ? 72 : 92
        let baseSide: CGFloat = isInfiniteCanvas ? 0 : (isCompactViewport ? 12 : 32)
        guard !isInfiniteCanvas, viewportSize.width > 0, viewportSize.height > 0 else {
            return UIEdgeInsets(top: baseTop, left: baseSide, bottom: baseBottom, right: baseSide)
        }
        let availableW = max(1, viewportSize.width - baseSide * 2)
        let availableH = max(1, viewportSize.height - baseTop - baseBottom)
        let scaledW = documentSize.width * zoomScale
        let scaledH = documentSize.height * zoomScale
        let extraX = max(0, (availableW - scaledW) / 2)
        let extraY = max(0, (availableH - scaledH) / 2)
        return UIEdgeInsets(
            top: baseTop + extraY,
            left: baseSide + extraX,
            bottom: baseBottom + extraY,
            right: baseSide + extraX
        )
    }

    static func shouldApplyInsets(
        current: UIEdgeInsets,
        target: UIEdgeInsets,
        tolerance: CGFloat = 0.5
    ) -> Bool {
        abs(current.top - target.top) > tolerance
            || abs(current.left - target.left) > tolerance
            || abs(current.bottom - target.bottom) > tolerance
            || abs(current.right - target.right) > tolerance
    }

    static func canMutateCenteredInsets(
        isZooming: Bool,
        isZoomBouncing: Bool,
        isDragging: Bool = false,
        isDecelerating: Bool = false
    ) -> Bool {
        !isZooming && !isZoomBouncing && !isDragging && !isDecelerating
    }

    static func applyCenteredInsets(
        to canvas: PKCanvasView,
        documentSize: CGSize,
        isInfiniteCanvas: Bool,
        isReadOnly: Bool,
        hidesToolbars: Bool,
        ignoreGestureState: Bool = false
    ) {
        guard ignoreGestureState || canMutateCenteredInsets(
            isZooming: canvas.isZooming,
            isZoomBouncing: canvas.isZoomBouncing,
            isDragging: canvas.isDragging,
            isDecelerating: canvas.isDecelerating
        ) else {
            return
        }
        let targetInset = centeredContentInsets(
            viewportSize: canvas.bounds.size,
            documentSize: documentSize,
            zoomScale: canvas.zoomScale,
            isInfiniteCanvas: isInfiniteCanvas,
            isReadOnly: isReadOnly,
            hidesToolbars: hidesToolbars,
            fallbackViewportWidth: fallbackScreenWidth(for: canvas)
        )
        if shouldApplyInsets(current: canvas.contentInset, target: targetInset) {
            canvas.contentInset = targetInset
        }
    }

    static func effectiveDrawingPolicy(isReadOnly: Bool, fingerDraws: Bool) -> PKCanvasViewDrawingPolicy {
        if isReadOnly {
            return .pencilOnly
        }
        return fingerDraws ? .anyInput : .pencilOnly
    }

    static func effectiveImageAnnotationDrawingPolicy(
        isPhone: Bool,
        fingerDraws: Bool
    ) -> PKCanvasViewDrawingPolicy {
        if isPhone {
            return .anyInput
        }
        return fingerDraws ? .anyInput : .pencilOnly
    }

    static func shouldAutoEnablePalmRejection(
        isPad: Bool,
        isReadOnly: Bool,
        fingerDraws: Bool,
        alreadySuggested: Bool
    ) -> Bool {
        isPad && !isReadOnly && fingerDraws && !alreadySuggested
    }

    static func shouldAutoReturnFromEraser(
        autoReturnEnabled: Bool,
        currentToolKind: LeafspanInkToolKind,
        isReadOnly: Bool,
        isApplyingExternalDrawing: Bool,
        isUndoOrRedo: Bool
    ) -> Bool {
        autoReturnEnabled
            && currentToolKind == .eraser
            && !isReadOnly
            && !isApplyingExternalDrawing
            && !isUndoOrRedo
    }

    private func configure(_ canvas: PKCanvasView, coordinator: Coordinator) {
        coordinator.isInfiniteCanvas = isInfiniteCanvas
        coordinator.isReadOnly = isReadOnly
        coordinator.hidesToolbars = hidesToolbars
        coordinator.baseCanvasSize = canvasSize

        let targetDocumentSize = syncDocumentGeometry(canvas, coordinator: coordinator)
        syncInfiniteViewportOnResize(canvas, coordinator: coordinator, targetDocumentSize: targetDocumentSize)
        Self.applyCenteredInsets(
            to: canvas,
            documentSize: targetDocumentSize,
            isInfiniteCanvas: isInfiniteCanvas,
            isReadOnly: isReadOnly,
            hidesToolbars: hidesToolbars
        )
        syncZoomLimits(on: canvas, targetDocumentSize: targetDocumentSize)
        syncInteractionAndToolState(on: canvas, coordinator: coordinator)
    }

    private func syncDocumentGeometry(
        _ canvas: PKCanvasView,
        coordinator: Coordinator
    ) -> CGSize {
        let targetDocumentSize = Self.resolvedDocumentSize(
            canvasSize: canvasSize,
            isInfiniteCanvas: isInfiniteCanvas,
            drawingBounds: canvas.drawing.bounds,
            currentDocumentSize: isInfiniteCanvas ? coordinator.documentSize : .zero
        )
        if coordinator.documentSize != targetDocumentSize {
            let shouldResetZoom = !isInfiniteCanvas || !coordinator.didInitiallyPosition
            if shouldResetZoom, abs(canvas.zoomScale - 1.0) > 0.001 {
                canvas.zoomScale = 1.0
            }
            canvas.contentSize = targetDocumentSize
            coordinator.documentSize = targetDocumentSize
            host.updateViewport(
                offset: canvas.contentOffset,
                zoom: canvas.zoomScale,
                viewport: canvas.bounds.size,
                contentSize: targetDocumentSize
            )
        }
        return targetDocumentSize
    }

    private func syncInfiniteViewportOnResize(
        _ canvas: PKCanvasView,
        coordinator: Coordinator,
        targetDocumentSize: CGSize
    ) {
        guard isInfiniteCanvas,
              coordinator.didInitiallyPosition,
              !canvas.isZooming,
              !canvas.isDragging,
              !canvas.isDecelerating else {
            return
        }
        let currentViewport = canvas.bounds.size
        let previousViewport = coordinator.lastViewportSize
        if previousViewport.width > 50,
           previousViewport.height > 50,
           currentViewport.width > 50,
           currentViewport.height > 50,
           (abs(previousViewport.width - currentViewport.width) > 1
               || abs(previousViewport.height - currentViewport.height) > 1) {
            let nextOffset = Self.preservedFocalOffset(
                previousOffset: canvas.contentOffset,
                previousViewport: previousViewport,
                newViewport: currentViewport,
                zoomScale: canvas.zoomScale,
                contentSize: targetDocumentSize
            )
            canvas.setContentOffset(nextOffset, animated: false)
            host.updateViewport(
                offset: nextOffset,
                zoom: canvas.zoomScale,
                viewport: currentViewport,
                contentSize: targetDocumentSize
            )
        }
        if currentViewport.width > 50, currentViewport.height > 50 {
            coordinator.lastViewportSize = currentViewport
        }
    }

    private func syncZoomLimits(on canvas: PKCanvasView, targetDocumentSize: CGSize) {
        if !canvas.alwaysBounceVertical { canvas.alwaysBounceVertical = true }
        if !canvas.alwaysBounceHorizontal { canvas.alwaysBounceHorizontal = true }
        let fitScale = isInfiniteCanvas ? 0.25 : Self.fitZoomScale(for: canvas, documentSize: targetDocumentSize)
        let targetMinZoom = isInfiniteCanvas ? 0.2 : min(0.25, fitScale * 0.8)
        if abs(canvas.minimumZoomScale - targetMinZoom) > 0.001 {
            canvas.minimumZoomScale = targetMinZoom
        }
        if abs(canvas.maximumZoomScale - 5) > 0.001 {
            canvas.maximumZoomScale = 5
        }
    }

    private func syncInteractionAndToolState(
        on canvas: PKCanvasView,
        coordinator: Coordinator
    ) {
        let targetPolicy = Self.effectiveDrawingPolicy(
            isReadOnly: isReadOnly,
            fingerDraws: host.inputPolicy.fingerDraws
        )
        if coordinator.appliedDrawingPolicy != targetPolicy {
            canvas.drawingPolicy = targetPolicy
            coordinator.appliedDrawingPolicy = targetPolicy
        }
        if coordinator.appliedTool != host.tool || coordinator.appliedUsesPixelEraser != host.usesPixelEraser {
            canvas.tool = pencilTool
            coordinator.appliedTool = host.tool
            coordinator.appliedUsesPixelEraser = host.usesPixelEraser
        }
        let targetDrawingEnabled = !isReadOnly
        if coordinator.appliedDrawingEnabled != targetDrawingEnabled {
            canvas.drawingGestureRecognizer.isEnabled = targetDrawingEnabled
            coordinator.appliedDrawingEnabled = targetDrawingEnabled
        }
        if let leafspanCanvas = canvas as? LeafspanPKCanvasView {
            let canSnap = !isReadOnly
                && host.holdToSnapEnabled
                && (host.tool.kind == .pen || host.tool.kind == .highlighter)
            if leafspanCanvas.isHoldToSnapEnabled != canSnap {
                leafspanCanvas.isHoldToSnapEnabled = canSnap
            }
        }
        let targetMinTouches = (isReadOnly || !host.inputPolicy.fingerDraws) ? 1 : 2
        if coordinator.appliedPanMinTouches != targetMinTouches {
            canvas.panGestureRecognizer.minimumNumberOfTouches = targetMinTouches
            coordinator.appliedPanMinTouches = targetMinTouches
        }
    }

    private var pencilTool: PKTool {
        switch host.tool.kind {
        case .pen:
            return PKInkingTool(
                inkType(for: host.tool.brushStyle),
                color: uiColor,
                width: host.tool.width
            )
        case .highlighter:
            return PKInkingTool(
                .marker,
                color: uiColor,
                width: host.tool.width
            )
        case .eraser:
            return PKEraserTool(host.usesPixelEraser ? .bitmap : .vector)
        case .lasso:
            return PKLassoTool()
        }
    }

    private func inkType(for style: LeafspanInkBrushStyle) -> PKInkingTool.InkType {
        switch style {
        case .ballpoint:
            return .pen
        case .pencil:
            return .pencil
        case .fountainPen:
            if #available(iOS 17.0, *) {
                return .fountainPen
            }
            return .pen
        case .watercolor:
            if #available(iOS 17.0, *) {
                return .watercolor
            }
            return .marker
        case .monoline:
            if #available(iOS 17.0, *) {
                return .monoline
            }
            return .pen
        }
    }

    private var uiColor: UIColor {
        let color = host.tool.color
        return UIColor(
            red: color.red,
            green: color.green,
            blue: color.blue,
            alpha: color.alpha * host.tool.opacity
        )
    }

    private static func centerCanvas(_ canvas: PKCanvasView, animated: Bool) {
        let bounds = canvas.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let drawingBounds = canvas.drawing.bounds
        let targetCenter: CGPoint
        if !drawingBounds.isEmpty {
            targetCenter = CGPoint(x: drawingBounds.midX, y: drawingBounds.midY)
        } else {
            targetCenter = CGPoint(x: canvas.contentSize.width / 2, y: canvas.contentSize.height / 2)
        }
        let scale = max(canvas.zoomScale, 0.25)
        let offsetX = max(0, min(canvas.contentSize.width * scale - bounds.width, targetCenter.x * scale - bounds.width / 2))
        let offsetY = max(0, min(canvas.contentSize.height * scale - bounds.height, targetCenter.y * scale - bounds.height / 2))
        canvas.setContentOffset(CGPoint(x: offsetX, y: offsetY), animated: animated)
    }
}

struct IPadHandwrittenModePill: View {
    let isReadOnly: Bool
    let surfaceColor: Color
    let canvasColor: Color
    let hairlineColor: Color
    let inkColor: Color
    let secondaryInkColor: Color
    let onSelectRead: () -> Void
    let onSelectEdit: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            pillButton(title: String(localized: "Read"), symbol: "book", active: isReadOnly, action: onSelectRead)
            pillButton(title: String(localized: "Edit"), symbol: "pencil.tip", active: !isReadOnly, action: onSelectEdit)
        }
        .padding(3)
        .background(Capsule(style: .continuous).fill(surfaceColor))
    }

    private func pillButton(title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? inkColor : secondaryInkColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                if active {
                    Capsule(style: .continuous)
                        .fill(canvasColor)
                        .overlay(Capsule(style: .continuous).strokeBorder(hairlineColor, lineWidth: 0.5))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityRemoveTraits(active ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.ink.mode.\(symbol)")
    }
}
