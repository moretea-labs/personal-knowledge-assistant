import PDFKit
import SwiftUI
import UIKit

@MainActor
final class IPadPDFAnnotationSession: ObservableObject {
    @Published var highlights: [IPadPDFHighlightItem] = []
    @Published var selectedAnnotation: IPadSelectedPDFAnnotation?
    @Published var undoStack: [IPadPDFAnnotationUndoEntry] = []
    @Published var redoStack: [IPadPDFAnnotationUndoEntry] = []
    @Published var statusMessage: String?

    private var statusTask: Task<Void, Never>?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func reset(highlights: [IPadPDFHighlightItem]) {
        self.highlights = highlights
        self.selectedAnnotation = nil
        self.undoStack = []
        self.redoStack = []
    }

    func cancelTasks() {
        statusTask?.cancel()
        statusTask = nil
    }

    func pushUndo(_ entry: IPadPDFAnnotationUndoEntry) {
        undoStack.append(entry)
        if undoStack.count > 40 {
            undoStack.removeFirst(undoStack.count - 40)
        }
        redoStack.removeAll()
    }

    func undo(in doc: PDFDocument, onSave: (PDFDocument) -> Void) {
        guard let last = undoStack.popLast() else { return }
        let inverse = IPadPDFDocumentHelpers.applyUndoEntry(last, selectedAnnotation: &selectedAnnotation)
        redoStack.append(inverse)
        highlights = IPadPDFHighlightItem.extract(from: doc)
        onSave(doc)
        showStatus(String(localized: "Undone"))
    }

    func redo(in doc: PDFDocument, onSave: (PDFDocument) -> Void) {
        guard let last = redoStack.popLast() else { return }
        let inverse = IPadPDFDocumentHelpers.applyUndoEntry(last, selectedAnnotation: &selectedAnnotation)
        undoStack.append(inverse)
        highlights = IPadPDFHighlightItem.extract(from: doc)
        onSave(doc)
        showStatus(String(localized: "Redo"))
    }

    func changeColor(
        for active: IPadSelectedPDFAnnotation,
        to swatchColor: UIColor,
        in doc: PDFDocument,
        onSave: (PDFDocument) -> Void
    ) {
        let isInk = active.annotation.type == "Ink"
        let oldColor = active.annotation.color
        let targetColor = (isInk && oldColor.cgColor.alpha < 0.7)
            ? swatchColor.withAlphaComponent(0.35)
            : swatchColor
        active.annotation.color = targetColor
        pushUndo(.colorChanged(page: active.page, annotation: active.annotation, oldColor: oldColor, newColor: targetColor))
        highlights = IPadPDFHighlightItem.extract(from: doc)
        onSave(doc)
        showStatus(String(localized: "Highlight color updated"))
    }

    func changeWidth(
        for active: IPadSelectedPDFAnnotation,
        to width: CGFloat,
        in doc: PDFDocument,
        onSave: (PDFDocument) -> Void
    ) {
        let oldW = active.annotation.border?.lineWidth ?? 2.5
        let border = active.annotation.border ?? PDFBorder()
        border.lineWidth = width
        active.annotation.border = border
        pushUndo(.borderWidthChanged(page: active.page, annotation: active.annotation, oldWidth: oldW, newWidth: width))
        onSave(doc)
    }

    func removeAnnotation(
        page: PDFPage,
        annotation: PDFAnnotation,
        in doc: PDFDocument,
        onSave: (PDFDocument) -> Void
    ) {
        page.removeAnnotation(annotation)
        pushUndo(.removed([(page, annotation)]))
        if selectedAnnotation?.annotation === annotation {
            withAnimation(.easeInOut(duration: 0.16)) {
                selectedAnnotation = nil
            }
        }
        highlights = IPadPDFHighlightItem.extract(from: doc)
        onSave(doc)
        showStatus(String(localized: "Markup removed"))
    }

    func saveNoteDraft(
        _ draft: IPadPDFNoteDraft,
        text: String,
        in doc: PDFDocument,
        onSave: (PDFDocument) -> Void
    ) {
        guard let result = IPadPDFDocumentHelpers.applyNoteDraft(
            draft,
            text: text,
            selectedAnnotation: &selectedAnnotation
        ) else { return }
        pushUndo(result.undoEntry)
        highlights = IPadPDFHighlightItem.extract(from: doc)
        onSave(doc)
        showStatus(result.statusMessage)
    }

    func clearInk(onPage currentPage: Int, in doc: PDFDocument, onSave: (PDFDocument) -> Void) {
        let removed = IPadPDFDocumentHelpers.clearInk(onPage: currentPage, in: doc)
        guard !removed.isEmpty else {
            showStatus(String(localized: "No ink on this page"))
            return
        }
        pushUndo(.removed(removed))
        onSave(doc)
        showStatus(String(localized: "Cleared page ink"))
    }

    func showStatus(_ message: String) {
        statusTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            statusMessage = message
        }
        statusTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                if statusMessage == message {
                    statusMessage = nil
                }
            }
        }
    }
}
