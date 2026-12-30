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
    let tool: PKTool
    var drawingPolicy: PKCanvasViewDrawingPolicy = .anyInput
    let onStrokeCommitted: (PKDrawing, PKDrawing) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(drawing: $drawing, onStrokeCommitted: onStrokeCommitted)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = LeafspanPKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.drawingPolicy = drawingPolicy
        canvas.tool = tool
        Self.syncCanvas(canvas, drawing: drawing, coordinator: context.coordinator)
        canvas.delegate = context.coordinator
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.drawing = $drawing
        context.coordinator.onStrokeCommitted = onStrokeCommitted
        if canvas.drawingPolicy != drawingPolicy {
            canvas.drawingPolicy = drawingPolicy
        }
        canvas.tool = tool
        Self.syncCanvas(canvas, drawing: drawing, coordinator: context.coordinator)
    }

    static func syncCanvas(_ canvas: PKCanvasView, drawing: PKDrawing, coordinator: Coordinator) {
        if canvas.drawing != drawing {
            coordinator.isSyncing = true
            canvas.drawing = drawing
            canvas.undoManager?.removeAllActions()
            coordinator.lastKnownDrawing = drawing
            coordinator.isSyncing = false
        } else if coordinator.lastKnownDrawing != drawing {
            coordinator.lastKnownDrawing = drawing
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var drawing: Binding<PKDrawing>
        var onStrokeCommitted: (PKDrawing, PKDrawing) -> Void
        var isSyncing = false
        var lastKnownDrawing: PKDrawing

        init(drawing: Binding<PKDrawing>, onStrokeCommitted: @escaping (PKDrawing, PKDrawing) -> Void) {
            self.drawing = drawing
            self.onStrokeCommitted = onStrokeCommitted
            self.lastKnownDrawing = drawing.wrappedValue
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isSyncing else { return }
            let previous = lastKnownDrawing
            let updated = canvasView.drawing
            guard updated != previous else { return }
            lastKnownDrawing = updated
            DispatchQueue.main.async {
                self.onStrokeCommitted(previous, updated)
                self.drawing.wrappedValue = updated
            }
        }
    }
}
