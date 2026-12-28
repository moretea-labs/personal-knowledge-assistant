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
        if abs(contentOffset.x - offset.x) > 0.5 || abs(contentOffset.y - offset.y) > 0.5 {
            contentOffset = offset
        }
        if abs(zoomScale - clampedZoom) > 0.004 {
            zoomScale = clampedZoom
        }
        if let viewport, viewport.width > 50, viewport.height > 50,
           (abs(viewportSize.width - viewport.width) > 2 || abs(viewportSize.height - viewport.height) > 2) {
            viewportSize = viewport
        }
        if let nextContentSize, nextContentSize.width > 0, nextContentSize.height > 0,
           (abs(contentSize.width - nextContentSize.width) > 1 || abs(contentSize.height - nextContentSize.height) > 1) {
            contentSize = nextContentSize
        }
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

    func handlePencilDoubleTap(
        preferredAction: UIPencilPreferredAction = UIPencilInteraction.preferredTapAction
    ) {
        switch preferredAction {
        case .ignore:
            return
        case .switchPrevious:
            tool = previousTool
        default:
            toggleEraserTool()
        }
    }

    @available(iOS 17.5, *)
    func handlePencilSqueeze(
        at hoverLocation: CGPoint? = nil,
        preferredAction: UIPencilPreferredAction = UIPencilInteraction.preferredSqueezeAction
    ) {
        if let hoverLocation {
            pencilSqueezeLocation = hoverLocation
        }
        switch preferredAction {
        case .ignore:
            return
        case .switchPrevious:
            isPencilSqueezeRadialPresented = false
            tool = previousTool
        case .switchEraser:
            isPencilSqueezeRadialPresented = false
            toggleEraserTool()
        case .showColorPalette, .showContextualPalette:
            pencilSqueezePaletteTrigger &+= 1
            isPencilSqueezeRadialPresented.toggle()
        default:
            pencilSqueezePaletteTrigger &+= 1
            isPencilSqueezeRadialPresented.toggle()
        }
    }

    private func toggleEraserTool() {
        if tool.kind == .eraser {
            tool = previousNonEraserTool
        } else {
            previousNonEraserTool = tool
            tool = LeafspanInkToolState(
                kind: .eraser,
                brushStyle: tool.brushStyle,
                color: tool.color,
                width: tool.width,
                opacity: tool.opacity
            )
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
