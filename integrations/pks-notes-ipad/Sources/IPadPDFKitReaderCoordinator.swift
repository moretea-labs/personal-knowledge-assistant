import LeafspanShared
import PDFKit
import PencilKit
import SwiftUI
import UIKit

/// Coordinates `PDFView` page synchronization, tap hit-testing, PencilKit ink overlay,
/// selection highlight overlay, and region-excerpt capture for `PDFKitReader`.
final class IPadPDFKitReaderCoordinator: NSObject, UIGestureRecognizerDelegate, PKCanvasViewDelegate {
    var currentPage: Binding<Int>
    var onSelectAnnotation: ((IPadSelectedPDFAnnotation?) -> Void)?
    var onTapCitedRegion: ((String) -> Void)?
    var onDidAnnotate: ((IPadPDFAnnotationUndoEntry?, String?) -> Void)? {
        didSet {
            regionOverlay.onStatusMessage = { [weak self] message in
                self?.onDidAnnotate?(nil, message)
            }
        }
    }
    var onCaptureRegionExcerpt: ((UIImage, Int) -> Void)? {
        didSet { regionOverlay.onCaptureRegionExcerpt = onCaptureRegionExcerpt }
    }

    private weak var view: PDFView?
    private var token: NSObjectProtocol?
    private var scaleChangeToken: NSObjectProtocol?
    private var flushRequestToken: NSObjectProtocol?
    private var scrollOffsetObservation: NSKeyValueObservation?
    private var lastObservedScrollOffset: CGPoint = .zero
    private var tapRecognizer: UITapGestureRecognizer?
    private var inkOverlay: IPadPDFInkCanvasView?
    private var selectionBoxLayer: CAShapeLayer?
    let regionOverlay = IPadPDFRegionExcerptOverlayController()

    private var isInkModeEnabled = false
    private var inkTool: IPadPDFInkTool = .pen
    private var inkColor: UIColor = .label
    private var inkLineWidth: CGFloat = 2.5
    private var isCommittingInk = false
    var lastPublishedPage: Int?
    var pendingTargetPage: Int?
    var lastCitedRegionsRevision: UInt64 = 0
    var lastDocumentMutationRevision: UInt64 = 0
    private var isSuppressingPagePublish = false
    private var deferredNavGeneration: UInt64 = 0

    init(
        currentPage: Binding<Int>,
        onSelectAnnotation: ((IPadSelectedPDFAnnotation?) -> Void)?,
        onDidAnnotate: ((IPadPDFAnnotationUndoEntry?, String?) -> Void)?
    ) {
        self.currentPage = currentPage
        self.onSelectAnnotation = onSelectAnnotation
        self.onDidAnnotate = onDidAnnotate
        super.init()
        regionOverlay.onStatusMessage = { [weak self] message in
            self?.onDidAnnotate?(nil, message)
        }
    }

    deinit {
        scrollOffsetObservation?.invalidate()
        if let token { NotificationCenter.default.removeObserver(token) }
        if let scaleChangeToken { NotificationCenter.default.removeObserver(scaleChangeToken) }
        if let flushRequestToken { NotificationCenter.default.removeObserver(flushRequestToken) }
    }

    func attach(to view: PDFView) {
        if self.view === view, token != nil, inkOverlay != nil, selectionBoxLayer != nil {
            regionOverlay.attach(to: view, gestureDelegate: self)
            return
        }
        if self.view != nil || token != nil || scaleChangeToken != nil || flushRequestToken != nil
            || scrollOffsetObservation != nil || tapRecognizer != nil || inkOverlay != nil
            || selectionBoxLayer != nil {
            detach()
        }
        self.view = view
        installObservers(for: view)
        installTapRecognizer(on: view)
        installInkOverlay(on: view)
        installSelectionBoxLayer(on: view)
        regionOverlay.attach(to: view, gestureDelegate: self)
    }

    private func installObservers(for view: PDFView) {
        token = NotificationCenter.default.addObserver(
            forName: .PDFViewPageChanged,
            object: view,
            queue: .main
        ) { [weak self, weak view] _ in
            guard let self, let view else { return }
            self.publishPage(from: view)
        }
        scaleChangeToken = NotificationCenter.default.addObserver(
            forName: .PDFViewScaleChanged,
            object: view,
            queue: .main
        ) { [weak self] _ in
            self?.flushPendingInkIfNeeded()
        }
        flushRequestToken = NotificationCenter.default.addObserver(
            forName: .leafspanPDFInkFlushRequested,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.flushPendingInkIfNeeded()
        }
        if let scrollView = view.subviews.first(where: { $0 is UIScrollView }) as? UIScrollView {
            lastObservedScrollOffset = scrollView.contentOffset
            scrollOffsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] _, change in
                guard let self, let newOffset = change.newValue else { return }
                let dx = abs(newOffset.x - self.lastObservedScrollOffset.x)
                let dy = abs(newOffset.y - self.lastObservedScrollOffset.y)
                guard dx > 0.5 || dy > 0.5 else { return }
                self.lastObservedScrollOffset = newOffset
                if Thread.isMainThread {
                    self.flushPendingInkIfNeeded()
                } else {
                    DispatchQueue.main.async { [weak self] in
                        self?.flushPendingInkIfNeeded()
                    }
                }
            }
        }
    }

    private func installTapRecognizer(on view: PDFView) {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handlePDFTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        view.addGestureRecognizer(tap)
        self.tapRecognizer = tap
    }

    private func installInkOverlay(on view: PDFView) {
        let canvas = IPadPDFInkCanvasView(frame: view.bounds)
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        let defaultPencilOnly = UIDevice.current.userInterfaceIdiom == .pad
        canvas.pencilOnlyMode = defaultPencilOnly
        canvas.drawingPolicy = defaultPencilOnly ? .pencilOnly : .anyInput
        canvas.delegate = self
        canvas.isHidden = true
        canvas.isUserInteractionEnabled = false
        view.addSubview(canvas)
        self.inkOverlay = canvas
    }

    private func installSelectionBoxLayer(on view: PDFView) {
        let selLayer = CAShapeLayer()
        selLayer.fillColor = UIColor.systemBlue.withAlphaComponent(0.08).cgColor
        selLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.8).cgColor
        selLayer.lineWidth = 1.5
        selLayer.lineDashPattern = [4, 3]
        selLayer.isHidden = true
        view.layer.addSublayer(selLayer)
        self.selectionBoxLayer = selLayer
    }

    func updateRegionExcerptMode(_ enabled: Bool) {
        regionOverlay.updateMode(enabled)
    }

    func updateSelectionHighlight(_ target: (PDFPage, CGRect)?) {
        guard let layer = selectionBoxLayer, let pdfView = view else { return }
        guard !isInkModeEnabled, let (page, pageRect) = target else {
            layer.isHidden = true
            return
        }
        let viewRect = pdfView.convert(pageRect, from: page).insetBy(dx: -3, dy: -3)
        layer.path = UIBezierPath(roundedRect: viewRect, cornerRadius: 4).cgPath
        layer.isHidden = false
    }

    func updateInkOverlay(
        enabled: Bool,
        tool: IPadPDFInkTool,
        color: UIColor,
        lineWidth: CGFloat,
        pencilOnly: Bool
    ) {
        let wasEnabled = isInkModeEnabled
        let previousTool = inkTool
        if (wasEnabled && !enabled) || (enabled && tool == .eraser && previousTool != .eraser) {
            flushPendingInkIfNeeded()
        }
        isInkModeEnabled = enabled
        inkTool = tool
        inkColor = color
        inkLineWidth = lineWidth
        guard let canvas = inkOverlay else { return }
        canvas.isHidden = !enabled
        canvas.isUserInteractionEnabled = enabled
        canvas.pencilOnlyMode = pencilOnly
        canvas.drawingPolicy = pencilOnly ? .pencilOnly : .anyInput
        if enabled {
            switch tool {
            case .pen:
                canvas.tool = PKInkingTool(.pen, color: color, width: lineWidth)
            case .marker:
                canvas.tool = PKInkingTool(.marker, color: color.withAlphaComponent(0.35), width: lineWidth)
            case .eraser:
                canvas.tool = PKInkingTool(.pen, color: UIColor.systemRed.withAlphaComponent(0.35), width: 14)
            }
            view?.bringSubviewToFront(canvas)
        }
    }

    func detach() {
        flushPendingInkIfNeeded()
        scrollOffsetObservation?.invalidate()
        scrollOffsetObservation = nil
        if let token { NotificationCenter.default.removeObserver(token) }
        if let scaleChangeToken { NotificationCenter.default.removeObserver(scaleChangeToken) }
        if let flushRequestToken { NotificationCenter.default.removeObserver(flushRequestToken) }
        if let tapRecognizer, let view {
            view.removeGestureRecognizer(tapRecognizer)
        }
        regionOverlay.detach()
        selectionBoxLayer?.removeFromSuperlayer()
        selectionBoxLayer = nil
        inkOverlay?.delegate = nil
        inkOverlay?.removeFromSuperview()
        inkOverlay = nil
        tapRecognizer = nil
        token = nil
        scaleChangeToken = nil
        flushRequestToken = nil
        view = nil
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isCommittingInk,
              isInkModeEnabled,
              let pdfView = view,
              !canvasView.drawing.strokes.isEmpty else { return }

        if inkTool == .eraser {
            eraseIntersectingInk(from: canvasView, in: pdfView)
            return
        }

        // Keep live PencilKit strokes on the overlay while drawing on the current viewport:
        // zero commit flash, zero thickness jump, full Apple Pencil pressure/tilt/taper.
        // Strokes flush into pressure-aware per-page PDF annotations on scroll/zoom,
        // tool switch to eraser, undo/redo, ink exit, or document change.
    }

    private func eraseIntersectingInk(from canvasView: PKCanvasView, in pdfView: PDFView) {
        isCommittingInk = true
        defer { isCommittingInk = false }
        var removed: [(PDFPage, PDFAnnotation)] = []
        var seen = Set<ObjectIdentifier>()
        for stroke in canvasView.drawing.strokes {
            let canvasPoints = stroke.path.interpolatedPoints(by: .distance(6.0)).map(\.location)
            for pt in canvasPoints {
                let inPDF = canvasView.convert(pt, to: pdfView)
                guard let page = pdfView.page(for: inPDF, nearest: false) else { continue }
                let pagePt = pdfView.convert(inPDF, to: page)
                let hitRect = CGRect(x: pagePt.x - 12, y: pagePt.y - 12, width: 24, height: 24)
                for ann in page.annotations where ann.type == "Ink" && !IPadPDFDocumentHelpers.isTransientOverlayAnnotation(ann) {
                    guard ann.bounds.intersects(hitRect),
                          seen.insert(ObjectIdentifier(ann)).inserted else { continue }
                    if Self.inkAnnotation(ann, hitsPoint: pagePt, tolerance: 14) {
                        page.removeAnnotation(ann)
                        removed.append((page, ann))
                    }
                }
            }
        }
        canvasView.drawing = PKDrawing()
        if !removed.isEmpty {
            let batch = removed
            DispatchQueue.main.async { [weak self] in
                self?.onDidAnnotate?(.removed(batch), String(localized: "Ink erased"))
            }
        }
    }

    func flushPendingInkIfNeeded() {
        guard !isCommittingInk,
              let canvasView = inkOverlay,
              let pdfView = view,
              let document = pdfView.document,
              !canvasView.drawing.strokes.isEmpty else { return }
        isCommittingInk = true
        defer { isCommittingInk = false }

        let scale = max(pdfView.scaleFactor, 0.25)
        var created: [(PDFPage, PDFAnnotation)] = []

        for stroke in canvasView.drawing.strokes {
            let isMarker = stroke.ink.inkType == .marker
            let strokeColor = isMarker ? stroke.ink.color.withAlphaComponent(0.35) : stroke.ink.color
            let samples = collectPageSamples(
                for: stroke,
                isMarker: isMarker,
                canvasView: canvasView,
                pdfView: pdfView,
                document: document,
                scale: scale
            )
            guard !samples.isEmpty else { continue }

            for group in IPadPDFInkStrokeProcessor.splitSamplesByPage(samples) {
                guard let page = document.page(at: group.pageIndex),
                      !group.samples.isEmpty else { continue }
                let annotation = makePressureInkAnnotation(samples: group.samples, color: strokeColor)
                page.addAnnotation(annotation)
                created.append((page, annotation))
            }
        }

        canvasView.drawing = PKDrawing()
        if !created.isEmpty {
            let batch = created
            DispatchQueue.main.async { [weak self] in
                self?.onDidAnnotate?(.added(batch), nil)
            }
        }
    }

    private func collectPageSamples(
        for stroke: PKStroke,
        isMarker: Bool,
        canvasView: IPadPDFInkCanvasView,
        pdfView: PDFView,
        document: PDFDocument,
        scale: CGFloat
    ) -> [IPadPDFInkStrokeProcessor.PageSample] {
        let interpolated = Array(stroke.path.interpolatedPoints(by: .distance(2.0)))
        guard !interpolated.isEmpty else { return [] }

        var samples: [IPadPDFInkStrokeProcessor.PageSample] = []
        samples.reserveCapacity(interpolated.count)
        var lastValidPage: PDFPage?

        for strokePt in interpolated {
            let inPDF = canvasView.convert(strokePt.location, to: pdfView)
            let resolvedPage = pdfView.page(for: inPDF, nearest: false)
                ?? lastValidPage
                ?? pdfView.page(for: inPDF, nearest: true)
            guard let page = resolvedPage else { continue }
            let pageIndex = document.index(for: page)
            guard pageIndex != NSNotFound else { continue }
            lastValidPage = page

            let pagePt = pdfView.convert(inPDF, to: page)
            let width = IPadPDFInkStrokeProcessor.effectiveWidth(
                size: strokePt.size,
                force: strokePt.force,
                fallbackLineWidth: inkLineWidth,
                scaleFactor: scale,
                isMarker: isMarker
            )
            samples.append(IPadPDFInkStrokeProcessor.PageSample(
                pageIndex: pageIndex,
                point: pagePt,
                width: width
            ))
        }
        return samples
    }

    private func makePressureInkAnnotation(
        samples: [IPadPDFInkStrokeProcessor.PageSample],
        color: UIColor
    ) -> IPadPressureInkAnnotation {
        var minX = samples[0].point.x
        var maxX = minX
        var minY = samples[0].point.y
        var maxY = minY
        var maxW: CGFloat = samples[0].width
        var totalW: CGFloat = 0

        for s in samples {
            if s.point.x < minX { minX = s.point.x }
            if s.point.x > maxX { maxX = s.point.x }
            if s.point.y < minY { minY = s.point.y }
            if s.point.y > maxY { maxY = s.point.y }
            if s.width > maxW { maxW = s.width }
            totalW += s.width
        }

        let avgWidth = max(0.5, totalW / CGFloat(samples.count))
        let pad = max(6.0, maxW * 1.5)
        let bounds = CGRect(
            x: minX - pad,
            y: minY - pad,
            width: max(1.0, maxX - minX) + pad * 2.0,
            height: max(1.0, maxY - minY) + pad * 2.0
        )

        let localSamples = samples.map {
            (point: CGPoint(x: $0.point.x - bounds.minX, y: $0.point.y - bounds.minY), width: $0.width)
        }
        let centerline = IPadPDFInkStrokeProcessor.makeCenterlineBezierPath(from: localSamples.map(\.point))
        let ribbon = IPadPDFInkStrokeProcessor.makeVariableWidthRibbonPath(from: localSamples)

        let annotation = IPadPressureInkAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        let border = PDFBorder()
        border.lineWidth = avgWidth
        annotation.border = border
        annotation.color = color
        annotation.add(centerline)
        annotation.localRibbonPath = ribbon
        return annotation
    }

    private static func inkAnnotation(_ ann: PDFAnnotation, hitsPoint pt: CGPoint, tolerance: CGFloat) -> Bool {
        guard let paths = ann.paths, !paths.isEmpty else {
            return ann.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(pt)
        }
        let localPt = CGPoint(x: pt.x - ann.bounds.minX, y: pt.y - ann.bounds.minY)
        for path in paths {
            let stroked = path.cgPath.copy(
                strokingWithWidth: max(tolerance * 2, (ann.border?.lineWidth ?? 2) + tolerance),
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 2
            )
            if stroked.contains(localPt) || stroked.contains(pt) {
                return true
            }
        }
        return false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    @objc private func handlePDFTap(_ recognizer: UITapGestureRecognizer) {
        guard !isInkModeEnabled, recognizer.state == .ended, let view else { return }
        let location = recognizer.location(in: view)
        guard let page = view.page(for: location, nearest: false) else {
            onSelectAnnotation?(nil)
            return
        }
        let pagePoint = view.convert(location, to: page)
        let isSelectableType: (PDFAnnotation) -> Bool = { ann in
            if IPadPDFDocumentHelpers.isTransientOverlayAnnotation(ann) { return false }
            return ann.type == "Highlight" || ann.type == "Underline" || ann.type == "StrikeOut" || ann.type == "Ink" || ann.type == "Text"
        }
        var matched: PDFAnnotation?
        if let direct = page.annotation(at: pagePoint), isSelectableType(direct) {
            matched = direct
        } else {
            let hitBox = CGRect(x: pagePoint.x - 6, y: pagePoint.y - 6, width: 12, height: 12)
            matched = page.annotations.first { ann in
                isSelectableType(ann) && ann.bounds.intersects(hitBox)
            }
        }
        if let ann = matched {
            let excerpt: String
            if ann.type == "Text" {
                excerpt = ann.contents ?? ""
            } else {
                excerpt = IPadPDFDocumentHelpers.normalizedSingleLineExcerpt(
                    page.selection(for: ann.bounds)?.string
                )
            }
            onSelectAnnotation?(IPadSelectedPDFAnnotation(page: page, annotation: ann, excerpt: excerpt))
        } else {
            onSelectAnnotation?(nil)
            let hitBox = CGRect(x: pagePoint.x - 6, y: pagePoint.y - 6, width: 12, height: 12)
            let prefix = LeafspanPDFAnnotationInterop.citedRegionPrefix
            if let citedAnn = page.annotations.first(where: { ann in
                guard let tag = ann.userName, tag.hasPrefix(prefix) else { return false }
                return ann.bounds.intersects(hitBox)
            }), let tag = citedAnn.userName {
                onTapCitedRegion?(String(tag.dropFirst(prefix.count)))
            }
        }
    }

    func beginProgrammaticUpdate() {
        isSuppressingPagePublish = true
    }

    func endProgrammaticUpdate() {
        isSuppressingPagePublish = false
    }

    func scheduleDeferredSelectionNavigation(
        _ selection: PDFSelection,
        expectedPage: Int,
        in view: PDFView,
        remainingAttempts: Int = 5
    ) {
        pendingTargetPage = expectedPage
        deferredNavGeneration &+= 1
        let generation = deferredNavGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(35)) { [weak self, weak view] in
            guard let self, let view, self.deferredNavGeneration == generation else { return }
            guard view.window != nil && view.bounds.width > 1 && view.bounds.height > 1 else {
                guard remainingAttempts > 0 else { return }
                self.scheduleDeferredSelectionNavigation(
                    selection,
                    expectedPage: expectedPage,
                    in: view,
                    remainingAttempts: remainingAttempts - 1
                )
                return
            }
            self.isSuppressingPagePublish = true
            view.layoutDocumentView()
            if let targetPage = selection.pages.first {
                view.go(to: targetPage)
            }
            view.go(to: selection)
            view.setCurrentSelection(selection, animate: true)
            self.pendingTargetPage = nil
            self.lastPublishedPage = expectedPage
            self.isSuppressingPagePublish = false
        }
    }

    func scheduleDeferredNavigation(to targetIndex: Int, expectedPage: Int, in view: PDFView) {
        pendingTargetPage = expectedPage
        deferredNavGeneration &+= 1
        let generation = deferredNavGeneration
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, self.deferredNavGeneration == generation else { return }
            self.applyDeferredNavigation(to: targetIndex, expectedPage: expectedPage, in: view, remainingAttempts: 4)
        }
    }

    private func applyDeferredNavigation(
        to targetIndex: Int,
        expectedPage: Int,
        in view: PDFView,
        remainingAttempts: Int
    ) {
        guard pendingTargetPage == expectedPage,
              currentPage.wrappedValue == expectedPage,
              let document = view.document,
              let targetPage = document.page(at: targetIndex) else {
            return
        }
        guard view.window != nil && view.bounds.width > 1 && view.bounds.height > 1 else {
            guard remainingAttempts > 0 else { return }
            let generation = deferredNavGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(40)) { [weak self, weak view] in
                guard let self, let view, self.deferredNavGeneration == generation else { return }
                self.applyDeferredNavigation(
                    to: targetIndex,
                    expectedPage: expectedPage,
                    in: view,
                    remainingAttempts: remainingAttempts - 1
                )
            }
            return
        }
        isSuppressingPagePublish = true
        view.layoutDocumentView()
        view.go(to: targetPage)
        isSuppressingPagePublish = false
        pendingTargetPage = nil
        lastPublishedPage = expectedPage
    }

    func refreshAfterDocumentMutation(
        in view: PDFView,
        document: PDFDocument,
        targetPageNumber: Int,
        selectionBounds: (PDFPage, CGRect)?
    ) {
        flushPendingInkIfNeeded()
        let clampedPage = min(max(1, targetPageNumber), max(1, document.pageCount))
        let anchorPageIndex = clampedPage - 1
        pendingTargetPage = clampedPage
        if view.window != nil && view.bounds.width > 1 && view.bounds.height > 1 {
            isSuppressingPagePublish = true
            view.layoutDocumentView()
            if let anchorPage = document.page(at: anchorPageIndex) {
                view.go(to: anchorPage)
            }
            isSuppressingPagePublish = false
            updateSelectionHighlight(selectionBounds)
            view.setNeedsDisplay()
            view.documentView?.setNeedsDisplay()
        }
    }

    func publishPage(from view: PDFView) {
        guard !isSuppressingPagePublish,
              let document = view.document,
              let page = view.currentPage else {
            return
        }
        let value = document.index(for: page) + 1
        if let pending = pendingTargetPage, value != pending {
            return
        }
        pendingTargetPage = nil
        lastPublishedPage = value
        if currentPage.wrappedValue != value {
            let binding = currentPage
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.pendingTargetPage == nil,
                      self.lastPublishedPage == value else {
                    return
                }
                if binding.wrappedValue != value {
                    binding.wrappedValue = value
                }
            }
        }
    }
}
