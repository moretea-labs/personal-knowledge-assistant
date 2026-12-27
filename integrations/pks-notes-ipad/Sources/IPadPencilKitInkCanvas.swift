import Foundation
import LeafspanShared
import PencilKit
import SwiftUI
import UIKit

@MainActor
final class IPadCanvasViewportState: ObservableObject {
    @Published var contentOffset: CGPoint = .zero
    @Published var zoomScale: CGFloat = 1.0
    @Published var viewportSize: CGSize = CGSize(width: 900, height: 700)
    @Published var contentSize: CGSize = .zero

    func update(offset: CGPoint, zoom: CGFloat, viewport: CGSize? = nil, contentSize nextContentSize: CGSize? = nil) {
        let clampedZoom = max(0.2, zoom)
        var changed = false
        if abs(contentOffset.x - offset.x) > 0.5 || abs(contentOffset.y - offset.y) > 0.5 {
            contentOffset = offset
            changed = true
        }
        if abs(zoomScale - clampedZoom) > 0.004 {
            zoomScale = clampedZoom
            changed = true
        }
        if let viewport, viewport.width > 50, viewport.height > 50,
           (abs(viewportSize.width - viewport.width) > 2 || abs(viewportSize.height - viewport.height) > 2) {
            viewportSize = viewport
            changed = true
        }
        if let nextContentSize, nextContentSize.width > 0, nextContentSize.height > 0,
           (abs(contentSize.width - nextContentSize.width) > 1 || abs(contentSize.height - nextContentSize.height) > 1) {
            contentSize = nextContentSize
            changed = true
        }
        _ = changed
    }
}

enum IPadInkGestureFeedback: Equatable {
    case undid
    case redid
    case palmRejectionEnabled
}

final class LeafspanPKCanvasView: PKCanvasView {
    private let dedicatedUndoManager = UndoManager()
    private var pageUndoManagers: [String: UndoManager] = [:]
    private var activePageUndoKey: String?
    var onPencilTouchDetected: (() -> Void)?
    var isHoldToSnapEnabled = true {
        didSet {
            if !isHoldToSnapEnabled {
                cancelHoldToSnapTimer()
            }
        }
    }
    var onHoldToSnapTriggered: ((Int) -> Void)?
    var onHoldToSnapCancelled: (() -> Void)?

    private var holdTimer: Timer?
    private var trackedTouchID: ObjectIdentifier?
    private var holdAnchorPoint: CGPoint?
    private var strokeBeganAt: TimeInterval?
    private var strokeCountAtBegan = 0
    private var didFireHoldForCurrentStroke = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let onPencilTouchDetected, touches.contains(where: { $0.type == .pencil }) {
            onPencilTouchDetected()
        }
        if isHoldToSnapEnabled, let touch = touches.first(where: { $0.type == .pencil }) ?? touches.first {
            cancelHoldToSnapTimer()
            trackedTouchID = ObjectIdentifier(touch)
            holdAnchorPoint = touch.location(in: self)
            strokeBeganAt = ProcessInfo.processInfo.systemUptime
            strokeCountAtBegan = drawing.strokes.count
            didFireHoldForCurrentStroke = false
            scheduleHoldToSnapTimer()
        }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if isHoldToSnapEnabled,
           !didFireHoldForCurrentStroke,
           let trackedTouchID,
           let touch = touches.first(where: { ObjectIdentifier($0) == trackedTouchID }) {
            let location = touch.location(in: self)
            if let anchor = holdAnchorPoint {
                let drift = hypot(location.x - anchor.x, location.y - anchor.y)
                if drift > LeafspanInkShapeSnapper.defaultStillnessTolerance {
                    holdAnchorPoint = location
                    scheduleHoldToSnapTimer()
                }
            } else {
                holdAnchorPoint = location
                scheduleHoldToSnapTimer()
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let trackedTouchID, touches.contains(where: { ObjectIdentifier($0) == trackedTouchID }) {
            cancelHoldToSnapTimer()
        }
        super.touchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let trackedTouchID, touches.contains(where: { ObjectIdentifier($0) == trackedTouchID }) {
            cancelHoldToSnapTimer()
            onHoldToSnapCancelled?()
        }
        super.touchesCancelled(touches, with: event)
    }

    private func scheduleHoldToSnapTimer() {
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(
            withTimeInterval: LeafspanInkShapeSnapper.defaultHoldDurationSeconds,
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isHoldToSnapEnabled, !self.didFireHoldForCurrentStroke else { return }
                let elapsed = self.strokeBeganAt.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
                guard elapsed >= LeafspanInkShapeSnapper.defaultHoldDurationSeconds else { return }
                self.didFireHoldForCurrentStroke = true
                self.onHoldToSnapTriggered?(self.strokeCountAtBegan)
            }
        }
    }

    private func cancelHoldToSnapTimer() {
        holdTimer?.invalidate()
        holdTimer = nil
        trackedTouchID = nil
        holdAnchorPoint = nil
        strokeBeganAt = nil
        didFireHoldForCurrentStroke = false
    }

    override var undoManager: UndoManager? {
        if let key = activePageUndoKey {
            if let existing = pageUndoManagers[key] {
                return existing
            }
            let created = UndoManager()
            pageUndoManagers[key] = created
            return created
        }
        return dedicatedUndoManager
    }

    func switchUndoScope(to pageKey: String?) {
        activePageUndoKey = pageKey
    }

    func removeUndoScope(for pageKey: String) {
        pageUndoManagers.removeValue(forKey: pageKey)?.removeAllActions()
        if activePageUndoKey == pageKey {
            activePageUndoKey = nil
        }
    }

    func resetAllUndoScopes() {
        for manager in pageUndoManagers.values {
            manager.removeAllActions()
        }
        pageUndoManagers.removeAll()
        dedicatedUndoManager.removeAllActions()
    }
}

@MainActor
final class IPadInkHostState: ObservableObject {
    @Published var tool: LeafspanInkToolState {
        willSet {
            if tool != newValue {
                previousTool = tool
                if tool.kind != .eraser {
                    previousNonEraserTool = tool
                }
            }
        }
    }
    @Published var inputPolicy: LeafspanInputPolicy
    private var previousTool: LeafspanInkToolState = .defaultPen
    private var previousNonEraserTool: LeafspanInkToolState = .defaultPen
    @Published var usesPixelEraser = false
    @Published var autoReturnFromEraser = false
    @Published var holdToSnapEnabled = true
    private var storedDrawingPayload: Data
    private var isPayloadDirty = false
    private(set) var liveDrawing: PKDrawing?
    private(set) var drawingRevision = 0

    var drawingPayload: Data {
        if isPayloadDirty, let liveDrawing {
            let encoded = liveDrawing.dataRepresentation()
            storedDrawingPayload = encoded
            isPayloadDirty = false
            return encoded
        }
        return storedDrawingPayload
    }

    /// Returns cached serialized bytes when no unserialized stroke edits are pending.
    var cachedPayloadIfClean: Data? {
        isPayloadDirty ? nil : storedDrawingPayload
    }

    var hasPendingDrawingPayloadSerialization: Bool {
        isPayloadDirty
    }

    @Published private(set) var externalLoadRevision = 0
    @Published private(set) var shouldClearUndoOnExternalLoad = true
    @Published var activeUndoScopeKey: String? = nil
    @Published private(set) var removedUndoScopeKey: String? = nil
    @Published private(set) var removedUndoScopeRevision = 0
    @Published private(set) var resetAllUndoScopesRevision = 0
    @Published private(set) var centerViewportRevision = 0
    @Published private(set) var resetViewportRevision = 0
    @Published private(set) var panTargetPoint: CGPoint?
    @Published private(set) var panTargetRevision = 0
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    let viewport = IPadCanvasViewportState()
    var contentOffset: CGPoint { viewport.contentOffset }
    var zoomScale: CGFloat { viewport.zoomScale }
    var viewportSize: CGSize { viewport.viewportSize }

    var onDrawingChange: ((Data) -> Void)?
    /// Fired on every stroke edit without eagerly serializing `PKDrawing` to `Data` on MainActor.
    var onDrawingRevisionChange: (() -> Void)?
    var onGestureFeedback: ((IPadInkGestureFeedback) -> Void)?
    var onFirstPencilDetected: (() -> Void)?
    var onEraserAutoReturned: ((LeafspanInkToolState) -> Void)?
    var onShapeSnapped: ((LeafspanRecognizedInkShapeKind) -> Void)?

    private weak var undoManager: UndoManager?
    private var pendingViewportUpdate: (offset: CGPoint, zoom: CGFloat, viewport: CGSize?, contentSize: CGSize?)?
    private var viewportUpdateScheduled = false

    init(
        tool: LeafspanInkToolState = .defaultPen,
        inputPolicy: LeafspanInputPolicy = .inkDefault,
        drawingPayload: Data = Data()
    ) {
        self.tool = tool
        self.inputPolicy = inputPolicy
        self.storedDrawingPayload = drawingPayload
        self.liveDrawing = drawingPayload.isEmpty ? PKDrawing() : nil
    }

    func replaceDrawingPayload(_ payload: Data, clearsUndo: Bool = true) {
        if clearsUndo {
            undoManager?.removeAllActions()
        }
        shouldClearUndoOnExternalLoad = clearsUndo
        storedDrawingPayload = payload
        isPayloadDirty = false
        liveDrawing = payload.isEmpty ? PKDrawing() : nil
        drawingRevision &+= 1
        externalLoadRevision &+= 1
        refreshUndoAvailability()
    }

    func requestRemoveUndoScope(for pageKey: String) {
        removedUndoScopeKey = pageKey
        removedUndoScopeRevision &+= 1
    }

    func requestResetAllUndoScopes() {
        resetAllUndoScopesRevision &+= 1
        undoManager?.removeAllActions()
        refreshUndoAvailability()
    }

    func setLiveDrawing(_ drawing: PKDrawing) {
        liveDrawing = drawing
    }

    func cacheSerializedPayload(_ payload: Data, forRevision revision: Int) {
        guard drawingRevision == revision else { return }
        storedDrawingPayload = payload
        isPayloadDirty = false
    }

    func serializedDrawingPayload() async -> Data? {
        if let cached = cachedPayloadIfClean {
            return cached
        }
        guard let drawingToEncode = liveDrawing else {
            return drawingPayload
        }
        let revision = drawingRevision
        let encoded = await Task.detached(priority: .utility) {
            drawingToEncode.dataRepresentation()
        }.value
        guard !Task.isCancelled else { return nil }
        cacheSerializedPayload(encoded, forRevision: revision)
        return encoded
    }

    func undo() {
        undoManager?.undo()
        refreshUndoAvailability()
    }

    func redo() {
        undoManager?.redo()
        refreshUndoAvailability()
    }

    @Published var pencilSqueezePaletteTrigger = 0
    @Published var pencilSqueezeLocation: CGPoint?
    @Published var isPencilSqueezeRadialPresented = false

    func dismissPencilSqueezeRadial() {
        guard isPencilSqueezeRadialPresented else { return }
        isPencilSqueezeRadialPresented = false
    }

    func handlePencilDoubleTap() {
        switch UIPencilInteraction.preferredTapAction {
        case .ignore:
            return
        case .switchPrevious:
            tool = previousTool
        default:
            if tool.kind == .eraser {
                tool = previousNonEraserTool
            } else {
                previousNonEraserTool = tool
                tool = LeafspanInkToolState(kind: .eraser, color: tool.color, width: tool.width)
            }
        }
    }

    @available(iOS 17.5, *)
    func handlePencilSqueeze(at hoverLocation: CGPoint? = nil) {
        if let hoverLocation {
            pencilSqueezeLocation = hoverLocation
        }
        switch UIPencilInteraction.preferredSqueezeAction {
        case .ignore:
            return
        case .switchPrevious:
            isPencilSqueezeRadialPresented = false
            tool = previousTool
        case .switchEraser:
            isPencilSqueezeRadialPresented = false
            if tool.kind == .eraser {
                tool = previousNonEraserTool
            } else {
                previousNonEraserTool = tool
                tool = LeafspanInkToolState(kind: .eraser, brushStyle: tool.brushStyle, color: tool.color, width: tool.width)
            }
        case .showColorPalette, .showContextualPalette:
            pencilSqueezePaletteTrigger &+= 1
            isPencilSqueezeRadialPresented.toggle()
        default:
            pencilSqueezePaletteTrigger &+= 1
            isPencilSqueezeRadialPresented.toggle()
        }
    }

    func centerViewport() {
        centerViewportRevision &+= 1
    }

    func resetViewport() {
        resetViewportRevision &+= 1
    }

    func panToCanvasPoint(_ canvasPoint: CGPoint) {
        panTargetPoint = canvasPoint
        panTargetRevision &+= 1
    }

    func acceptCanvasDrawing(
        _ drawing: PKDrawing,
        undoManager: UndoManager?
    ) {
        self.undoManager = undoManager
        liveDrawing = drawing
        isPayloadDirty = true
        drawingRevision &+= 1
        refreshUndoAvailability()
        if let onDrawingRevisionChange {
            onDrawingRevisionChange()
        } else if let onDrawingChange {
            onDrawingChange(drawingPayload)
        }
        let isUndoOrRedo = (undoManager?.isUndoing ?? false) || (undoManager?.isRedoing ?? false)
        if IPadPencilKitInkCanvas.shouldAutoReturnFromEraser(
            autoReturnEnabled: autoReturnFromEraser,
            currentToolKind: tool.kind,
            isReadOnly: false,
            isApplyingExternalDrawing: false,
            isUndoOrRedo: isUndoOrRedo
        ) {
            let restoreTool = previousNonEraserTool
            DispatchQueue.main.async { [weak self] in
                guard let self, self.tool.kind == .eraser else { return }
                self.tool = restoreTool
                self.onEraserAutoReturned?(restoreTool)
            }
        }
    }

    func acceptCanvasChange(
        _ payload: Data,
        undoManager: UndoManager?
    ) {
        self.undoManager = undoManager
        storedDrawingPayload = payload
        isPayloadDirty = false
        liveDrawing = nil
        drawingRevision &+= 1
        refreshUndoAvailability()
        onDrawingChange?(payload)
    }

    func bindUndoManager(_ undoManager: UndoManager?) {
        self.undoManager = undoManager
        let nextCanUndo = undoManager?.canUndo ?? false
        let nextCanRedo = undoManager?.canRedo ?? false
        guard canUndo != nextCanUndo || canRedo != nextCanRedo else { return }
        DispatchQueue.main.async { [weak self] in
            self?.refreshUndoAvailability()
        }
    }

    func updateViewport(offset: CGPoint, zoom: CGFloat, viewport size: CGSize? = nil, contentSize: CGSize? = nil) {
        pendingViewportUpdate = (
            offset: offset,
            zoom: zoom,
            viewport: size ?? pendingViewportUpdate?.viewport,
            contentSize: contentSize ?? pendingViewportUpdate?.contentSize
        )
        guard !viewportUpdateScheduled else { return }
        viewportUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.viewportUpdateScheduled = false
            guard let pending = self.pendingViewportUpdate else { return }
            self.pendingViewportUpdate = nil
            self.viewport.update(
                offset: pending.offset,
                zoom: pending.zoom,
                viewport: pending.viewport,
                contentSize: pending.contentSize
            )
        }
    }

    private func refreshUndoAvailability() {
        let nextCanUndo = undoManager?.canUndo ?? false
        let nextCanRedo = undoManager?.canRedo ?? false
        if canUndo != nextCanUndo {
            canUndo = nextCanUndo
        }
        if canRedo != nextCanRedo {
            canRedo = nextCanRedo
        }
    }
}

struct IPadPencilKitInkCanvas: UIViewRepresentable {
    @ObservedObject var host: IPadInkHostState
    let canvasSize: CGSize
    var isInfiniteCanvas: Bool = false
    var isReadOnly: Bool = false
    var hidesToolbars: Bool = false

    func makeCoordinator() -> Coordinator {
        Coordinator(host: host)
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
        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = context.coordinator
        canvas.addInteraction(pencilInteraction)
        canvas.onPencilTouchDetected = { [weak coordinator = context.coordinator] in
            coordinator?.handlePencilTouchDetected()
        }
        canvas.onHoldToSnapTriggered = { [weak coordinator = context.coordinator] strokeCountAtBegan in
            coordinator?.handleHoldToSnapTriggered(strokeCountAtBegan: strokeCountAtBegan)
        }
        canvas.onHoldToSnapCancelled = { [weak coordinator = context.coordinator] in
            coordinator?.handleHoldToSnapCancelled()
        }
        let threeFingerRedoTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleThreeFingerTapRedo(_:))
        )
        threeFingerRedoTap.numberOfTouchesRequired = 3
        threeFingerRedoTap.numberOfTapsRequired = 1
        threeFingerRedoTap.cancelsTouchesInView = false
        threeFingerRedoTap.delaysTouchesBegan = false
        threeFingerRedoTap.delegate = context.coordinator
        let twoFingerUndoTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTwoFingerTapUndo(_:))
        )
        twoFingerUndoTap.numberOfTouchesRequired = 2
        twoFingerUndoTap.numberOfTapsRequired = 1
        twoFingerUndoTap.cancelsTouchesInView = false
        twoFingerUndoTap.delaysTouchesBegan = false
        twoFingerUndoTap.delegate = context.coordinator
        twoFingerUndoTap.require(toFail: threeFingerRedoTap)
        canvas.addGestureRecognizer(threeFingerRedoTap)
        canvas.addGestureRecognizer(twoFingerUndoTap)
        context.coordinator.twoFingerUndoTap = twoFingerUndoTap
        context.coordinator.threeFingerRedoTap = threeFingerRedoTap
        context.coordinator.canvas = canvas
        configure(canvas, coordinator: context.coordinator)
        host.bindUndoManager(canvas.undoManager)
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.host = host
        configure(canvas, coordinator: context.coordinator)
        syncUndoScopeIfNeeded(canvas, coordinator: context.coordinator)

        if context.coordinator.appliedExternalRevision != host.externalLoadRevision {
            context.coordinator.isApplyingExternalDrawing = true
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
            context.coordinator.appliedExternalRevision = host.externalLoadRevision
            context.coordinator.isApplyingExternalDrawing = false
            host.bindUndoManager(canvas.undoManager)
            if !context.coordinator.didInitiallyPosition {
                context.coordinator.didInitiallyPosition = true
                let infinite = isInfiniteCanvas
                let readOnly = isReadOnly
                let hiddenBars = hidesToolbars
                let targetSize = Self.resolvedDocumentSize(
                    canvasSize: canvasSize,
                    isInfiniteCanvas: infinite,
                    drawingBounds: resolvedDrawing.bounds
                )
                DispatchQueue.main.async {
                    if infinite {
                        Self.centerCanvas(canvas, animated: false)
                    } else {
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
                        let initialOffset = Self.initialPageOffset(for: canvas, documentSize: targetSize, zoomScale: canvas.zoomScale)
                        canvas.setContentOffset(initialOffset, animated: false)
                        host.updateViewport(offset: initialOffset, zoom: canvas.zoomScale, viewport: canvas.bounds.size)
                    }
                }
            }
        }

        if context.coordinator.appliedCenterRevision != host.centerViewportRevision {
            context.coordinator.appliedCenterRevision = host.centerViewportRevision
            Self.centerCanvas(canvas, animated: true)
        }

        if context.coordinator.appliedResetRevision != host.resetViewportRevision {
            context.coordinator.appliedResetRevision = host.resetViewportRevision
            let infinite = isInfiniteCanvas
            let targetSize = Self.resolvedDocumentSize(
                canvasSize: canvasSize,
                isInfiniteCanvas: infinite,
                drawingBounds: canvas.drawing.bounds,
                currentDocumentSize: context.coordinator.documentSize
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

        if context.coordinator.appliedPanRevision != host.panTargetRevision,
           let target = host.panTargetPoint {
            context.coordinator.appliedPanRevision = host.panTargetRevision
            let bounds = canvas.bounds
            if bounds.width > 0, bounds.height > 0 {
                let scale = max(canvas.zoomScale, 0.25)
                let maxX = max(0, canvas.contentSize.width * scale - bounds.width)
                let maxY = max(0, canvas.contentSize.height * scale - bounds.height)
                let offsetX = max(0, min(maxX, target.x * scale - bounds.width / 2))
                let offsetY = max(0, min(maxY, target.y * scale - bounds.height / 2))
                let nextOffset = CGPoint(x: offsetX, y: offsetY)
                canvas.setContentOffset(nextOffset, animated: true)
                host.updateViewport(offset: nextOffset, zoom: scale, viewport: bounds.size)
            }
        }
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

    private func configure(
        _ canvas: PKCanvasView,
        coordinator: Coordinator
    ) {
        coordinator.isInfiniteCanvas = isInfiniteCanvas
        coordinator.isReadOnly = isReadOnly
        coordinator.hidesToolbars = hidesToolbars
        coordinator.baseCanvasSize = canvasSize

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

        if isInfiniteCanvas,
           coordinator.didInitiallyPosition,
           !canvas.isZooming,
           !canvas.isDragging,
           !canvas.isDecelerating {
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

        Self.applyCenteredInsets(
            to: canvas,
            documentSize: targetDocumentSize,
            isInfiniteCanvas: isInfiniteCanvas,
            isReadOnly: isReadOnly,
            hidesToolbars: hidesToolbars
        )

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
        let targetPolicy = Self.effectiveDrawingPolicy(isReadOnly: isReadOnly, fingerDraws: host.inputPolicy.fingerDraws)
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
            let canSnap = !isReadOnly && host.holdToSnapEnabled && (host.tool.kind == .pen || host.tool.kind == .highlighter)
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

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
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
            host.updateViewport(offset: scrollView.contentOffset, zoom: scrollView.zoomScale, viewport: scrollView.bounds.size, contentSize: documentSize)
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            host.updateViewport(offset: scrollView.contentOffset, zoom: scrollView.zoomScale, viewport: scrollView.bounds.size, contentSize: documentSize)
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
            host.updateViewport(offset: scrollView.contentOffset, zoom: scrollView.zoomScale, viewport: scrollView.bounds.size, contentSize: documentSize)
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
            host.updateViewport(offset: scrollView.contentOffset, zoom: scrollView.zoomScale, viewport: scrollView.bounds.size, contentSize: documentSize)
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
            host.updateViewport(offset: scrollView.contentOffset, zoom: scrollView.zoomScale, viewport: scrollView.bounds.size, contentSize: documentSize)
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
            if gestureRecognizer === twoFingerUndoTap || gestureRecognizer === threeFingerRedoTap {
                return true
            }
            return false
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
