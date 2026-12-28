import AppKit
import LeafspanShared
import PDFKit
import SwiftUI

/// Hit-tests individual text-line bounds instead of the union rectangle for a
/// multi-line selection so whitespace remains usable for native PDFView scrolling
/// rather than starting a citation drag.
enum PDFSelectionHitTesting {
    private static let hitSlop: CGFloat = 3

    static func contains(_ point: CGPoint, in selection: PDFSelection, on page: PDFPage) -> Bool {
        let lineSelections = selection.selectionsByLine()
        let candidates = lineSelections.isEmpty ? [selection] : lineSelections
        return candidates.contains { line in
            let bounds = line.bounds(for: page).standardized
            guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return false }
            return bounds.insetBy(dx: -hitSlop, dy: -hitSlop).contains(point)
        }
    }
}

@MainActor
final class PDFSelectionDragGestureRecognizer: NSPanGestureRecognizer {
    private(set) var initialMouseDownEvent: NSEvent?

    override func mouseDown(with event: NSEvent) {
        initialMouseDownEvent = event
        super.mouseDown(with: event)
    }

    override func reset() {
        super.reset()
        initialMouseDownEvent = nil
    }
}

@MainActor
final class PDFCanvasCoordinator: NSObject, NSGestureRecognizerDelegate, NSDraggingSource {
    let controller: PDFReaderController
    weak var view: PDFView?
    var pdf: URL?
    var root: URL?

    init(controller: PDFReaderController) {
        self.controller = controller
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? NSPanGestureRecognizer,
              let view, let selection = view.currentSelection,
              controller.selectedText() != nil else { return false }
        let location = pan.location(in: view)
        let translation = pan.translation(in: view)
        let origin = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        guard let page = view.page(for: origin, nearest: false),
              selection.pages.contains(where: { $0 === page }) else { return false }
        return PDFSelectionHitTesting.contains(
            view.convert(origin, to: page),
            in: selection,
            on: page
        )
    }

    @objc func dragSelectedText(_ recognizer: PDFSelectionDragGestureRecognizer) {
        guard recognizer.state == .began,
              let view, let pdf, let root,
              let citation = controller.selectedCitationForDrag(pdf: pdf, root: root),
              let event = recognizer.initialMouseDownEvent,
              event.type == .leftMouseDown else { return }

        let item = NSPasteboardItem()
        item.setString(citation, forType: .string)
        item.setString(citation, forType: PDFCitationPasteboard.type)
        let drag = NSDraggingItem(pasteboardWriter: item)
        let label = String(citation.prefix(64)).replacingOccurrences(of: "\n", with: " ")
        let image = NSImage(size: NSSize(width: 250, height: 34))
        image.lockFocus()
        NSColor.controlBackgroundColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 250, height: 34),
                     xRadius: 6, yRadius: 6).fill()
        (label as NSString).draw(in: NSRect(x: 10, y: 9, width: 230, height: 20),
                                 withAttributes: [.font: NSFont.systemFont(ofSize: 12),
                                                  .foregroundColor: NSColor.labelColor])
        image.unlockFocus()
        let initialLocation = view.convert(event.locationInWindow, from: nil)
        drag.setDraggingFrame(NSRect(origin: initialLocation,
                                     size: image.size), contents: image)
        view.beginDraggingSession(with: [drag], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

struct PDFCanvas: NSViewRepresentable {
    let document: PDFDocument
    let url: URL
    let root: URL?
    let requestedPage: Int?
    let requestedAnchor: PDFSourceAnchor?
    let navigationSequence: UInt64
    let controller: PDFReaderController
    let quoteTitle: String
    let copyCitationTitle: String
    let onQuoteToCurrentNote: (() -> Void)?
    let onCopySelectedCitation: (() -> Void)?
    let onJumpToCitedNote: ((URL, Int) -> Void)?
    let isRegionExcerptMode: Bool
    let onCaptureRegionExcerpt: ((NSImage, Int) -> Void)?
    let onCancelRegionExcerpt: (() -> Void)?

    func makeCoordinator() -> PDFCanvasCoordinator {
        PDFCanvasCoordinator(controller: controller)
    }

    func makeNSView(context: Context) -> PDFView {
        let view = StudyPDFView()
        applyCallbacks(to: view)
        context.coordinator.view = view
        context.coordinator.pdf = url
        context.coordinator.root = root
        let recognizer = PDFSelectionDragGestureRecognizer(
            target: context.coordinator,
            action: #selector(PDFCanvasCoordinator.dragSelectedText(_:))
        )
        recognizer.delegate = context.coordinator
        view.addGestureRecognizer(recognizer)
        controller.attach(
            view: view,
            document: document,
            url: url,
            requestedPage: requestedPage,
            requestedAnchor: requestedAnchor,
            navigationSequence: navigationSequence
        )
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if let view = view as? StudyPDFView {
            applyCallbacks(to: view)
        }
        context.coordinator.pdf = url
        context.coordinator.root = root
        controller.attach(
            view: view,
            document: document,
            url: url,
            requestedPage: requestedPage,
            requestedAnchor: requestedAnchor,
            navigationSequence: navigationSequence
        )
    }

    static func dismantleNSView(_ view: PDFView, coordinator: PDFCanvasCoordinator) {
        coordinator.controller.detach(view: view)
        view.document = nil
    }

    private func applyCallbacks(to view: StudyPDFView) {
        view.quoteTitle = quoteTitle
        view.copyCitationTitle = copyCitationTitle
        view.onQuoteToCurrentNote = onQuoteToCurrentNote
        view.onCopySelectedCitation = onCopySelectedCitation
        view.onJumpToCitedNote = onJumpToCitedNote
        view.isRegionExcerptMode = isRegionExcerptMode
        view.onCaptureRegionExcerpt = onCaptureRegionExcerpt
        view.onCancelRegionExcerpt = onCancelRegionExcerpt
    }
}
