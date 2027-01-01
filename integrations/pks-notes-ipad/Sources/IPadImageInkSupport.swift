import LeafspanShared
import PencilKit
import SwiftUI
import UIKit

enum IPadImageAnnotationToolbarPolicy {
    static let minimumInteractiveTarget: CGFloat = LeafspanDesignMetrics.minimumInteractiveTarget

    static func canSave(strokeCount: Int, isSaving: Bool) -> Bool {
        !isSaving && strokeCount > 0
    }

    static func showsColorSwatches(toolKind: Int) -> Bool {
        toolKind != 2
    }

    static func showsStrokeWidthTiers(toolKind: Int) -> Bool {
        toolKind == 0
    }

    static func isToolSelected(_ index: Int, activeToolKind: Int) -> Bool {
        index == activeToolKind
    }

    static func isSwatchSelected(_ index: Int, activeColorIndex: Int) -> Bool {
        index == activeColorIndex
    }

    static func isWidthTierSelected(_ tier: Int, activeWidthTier: Int) -> Bool {
        tier == activeWidthTier
    }

    static func showsFingerDrawToggle(isPhone: Bool) -> Bool {
        !isPhone
    }

    static func isFingerDrawSelected(_ fingerDraws: Bool) -> Bool {
        fingerDraws
    }

    static func fingerDrawStatusMessage(fingerDraws: Bool) -> String {
        fingerDraws
            ? String(localized: "Finger drawing enabled")
            : String(localized: "Apple Pencil only · Finger scrolls")
    }

    static func zoomPercentageText(effectiveScale: CGFloat) -> String {
        "\(Int(round(effectiveScale * 100)))%"
    }
}

@MainActor
final class IPadImageAnnotationSessionState: ObservableObject {
    private(set) var generation: Int = 0
    private(set) var saveGeneration: Int = 0
    private(set) var isMounted: Bool = true
    weak var activeCoordinator: IPadImageInkCanvas.Coordinator?

    func flushPendingDrawing() {
        activeCoordinator?.flushPendingWriteback()
    }

    @discardableResult
    func beginLoadGeneration() -> Int {
        isMounted = true
        generation &+= 1
        saveGeneration &+= 1
        return generation
    }

    @discardableResult
    func beginSaveGeneration() -> (loadGeneration: Int, saveGeneration: Int) {
        saveGeneration &+= 1
        return (generation, saveGeneration)
    }

    func cancelActiveSave() {
        saveGeneration &+= 1
    }

    func markAppeared() {
        isMounted = true
    }

    func markDisappeared() {
        isMounted = false
        saveGeneration &+= 1
    }

    func isCurrent(_ expectedGeneration: Int) -> Bool {
        isMounted && generation == expectedGeneration
    }

    func isSaveCurrent(loadGeneration: Int, saveGeneration: Int) -> Bool {
        isMounted && generation == loadGeneration && self.saveGeneration == saveGeneration
    }
}

struct IPadImageInkCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    var externalSyncRevision: Int = 0
    let tool: PKTool
    var drawingPolicy: PKCanvasViewDrawingPolicy = .anyInput
    weak var session: IPadImageAnnotationSessionState? = nil
    let onStrokeCommitted: (PKDrawing, PKDrawing) -> Void

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(drawing: $drawing, onStrokeCommitted: onStrokeCommitted)
        session?.activeCoordinator = coordinator
        return coordinator
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = LeafspanPKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.drawingPolicy = drawingPolicy
        canvas.tool = tool
        session?.activeCoordinator = context.coordinator
        Self.syncCanvas(
            canvas,
            drawing: drawing,
            externalRevision: externalSyncRevision,
            coordinator: context.coordinator
        )
        canvas.delegate = context.coordinator
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.drawing = $drawing
        context.coordinator.onStrokeCommitted = onStrokeCommitted
        session?.activeCoordinator = context.coordinator
        if canvas.drawingPolicy != drawingPolicy {
            canvas.drawingPolicy = drawingPolicy
        }
        canvas.tool = tool
        Self.syncCanvas(
            canvas,
            drawing: drawing,
            externalRevision: externalSyncRevision,
            coordinator: context.coordinator
        )
    }

    static func syncCanvas(
        _ canvas: PKCanvasView,
        drawing: PKDrawing,
        externalRevision: Int,
        coordinator: Coordinator
    ) {
        guard coordinator.appliedExternalRevision != externalRevision else { return }
        coordinator.cancelPendingWriteback()
        coordinator.isSyncing = true
        canvas.drawing = drawing
        canvas.undoManager?.removeAllActions()
        coordinator.lastKnownDrawing = drawing
        coordinator.appliedExternalRevision = externalRevision
        coordinator.isSyncing = false
    }

    static func syncCanvas(_ canvas: PKCanvasView, drawing: PKDrawing, coordinator: Coordinator) {
        syncCanvas(
            canvas,
            drawing: drawing,
            externalRevision: coordinator.appliedExternalRevision &+ 1,
            coordinator: coordinator
        )
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        static let defaultWritebackDebounceInterval: TimeInterval = 0.08

        var drawing: Binding<PKDrawing>
        var onStrokeCommitted: (PKDrawing, PKDrawing) -> Void
        var writebackDebounceInterval: TimeInterval
        var isSyncing = false
        var lastKnownDrawing: PKDrawing
        var appliedExternalRevision: Int = -1
        private(set) var drawingRevision: Int = 0
        private var pendingWritebackWorkItem: DispatchWorkItem?
        private var pendingPreviousDrawing: PKDrawing?
        private var pendingUpdatedDrawing: PKDrawing?

        var hasPendingWriteback: Bool {
            pendingUpdatedDrawing != nil
        }

        init(
            drawing: Binding<PKDrawing>,
            writebackDebounceInterval: TimeInterval = Coordinator.defaultWritebackDebounceInterval,
            onStrokeCommitted: @escaping (PKDrawing, PKDrawing) -> Void
        ) {
            self.drawing = drawing
            self.writebackDebounceInterval = max(0, writebackDebounceInterval)
            self.onStrokeCommitted = onStrokeCommitted
            self.lastKnownDrawing = drawing.wrappedValue
        }

        deinit {
            pendingWritebackWorkItem?.cancel()
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isSyncing else { return }
            let previous = pendingPreviousDrawing ?? lastKnownDrawing
            let updated = canvasView.drawing
            lastKnownDrawing = updated
            drawingRevision &+= 1
            pendingPreviousDrawing = previous
            pendingUpdatedDrawing = updated
            scheduleDebouncedWriteback()
        }

        private func scheduleDebouncedWriteback() {
            pendingWritebackWorkItem?.cancel()
            let workItem = DispatchWorkItem { [weak self] in
                self?.flushPendingWriteback()
            }
            pendingWritebackWorkItem = workItem
            if writebackDebounceInterval <= 0 {
                DispatchQueue.main.async(execute: workItem)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + writebackDebounceInterval, execute: workItem)
            }
        }

        func flushPendingWriteback() {
            pendingWritebackWorkItem?.cancel()
            pendingWritebackWorkItem = nil
            guard let previous = pendingPreviousDrawing,
                  let updated = pendingUpdatedDrawing else { return }
            pendingPreviousDrawing = nil
            pendingUpdatedDrawing = nil
            onStrokeCommitted(previous, updated)
            drawing.wrappedValue = updated
        }

        func cancelPendingWriteback() {
            pendingWritebackWorkItem?.cancel()
            pendingWritebackWorkItem = nil
            pendingPreviousDrawing = nil
            pendingUpdatedDrawing = nil
        }
    }
}
