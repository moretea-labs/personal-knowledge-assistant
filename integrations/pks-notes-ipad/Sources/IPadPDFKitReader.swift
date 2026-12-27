import LeafspanShared
import PDFKit
import PencilKit
import SwiftUI
import UIKit

enum IPadPDFRegionExcerptGeometry {
    static let preferredScale: CGFloat = 2.0
    static let maxPixelDimension: CGFloat = 3000
    static let minPointDimension: CGFloat = 8
    static let maxPointDimension: CGFloat = 20_000

    static func effectiveScale(
        for size: CGSize,
        preferredScale: CGFloat = preferredScale,
        maxPixelDimension: CGFloat = maxPixelDimension,
        maxPointDimension: CGFloat = maxPointDimension
    ) -> CGFloat? {
        guard size.width.isFinite, size.height.isFinite,
              preferredScale.isFinite, maxPixelDimension.isFinite, maxPointDimension.isFinite,
              preferredScale > 0, maxPixelDimension > 0, maxPointDimension > 0,
              size.width >= minPointDimension, size.height >= minPointDimension,
              size.width <= maxPointDimension, size.height <= maxPointDimension else {
            return nil
        }
        let maxSide = max(size.width, size.height)
        let cappedScale = min(preferredScale, maxPixelDimension / maxSide)
        return cappedScale.isFinite && cappedScale > 0 ? cappedScale : nil
    }
}

enum IPadPDFPageLayoutMode: String, CaseIterable, Identifiable {
    case singlePage
    case twoPageSpread
    case bookMode

    var id: String { rawValue }
}

enum IPadPDFScrollDirection: String, CaseIterable, Identifiable {
    case vertical
    case horizontal

    var id: String { rawValue }
}

enum IPadPDFDisplayConfiguration {
    static func resolve(
        layoutMode: IPadPDFPageLayoutMode,
        scrollDirection: IPadPDFScrollDirection,
        isCompact: Bool
    ) -> (displayMode: PDFDisplayMode, displayDirection: PDFDisplayDirection, displaysAsBook: Bool) {
        let direction: PDFDisplayDirection = scrollDirection == .horizontal ? .horizontal : .vertical
        let effectiveLayout: IPadPDFPageLayoutMode = isCompact ? .singlePage : layoutMode
        switch effectiveLayout {
        case .singlePage:
            return (
                displayMode: scrollDirection == .horizontal ? .singlePage : .singlePageContinuous,
                displayDirection: direction,
                displaysAsBook: false
            )
        case .twoPageSpread:
            return (
                displayMode: scrollDirection == .horizontal ? .twoUp : .twoUpContinuous,
                displayDirection: direction,
                displaysAsBook: false
            )
        case .bookMode:
            return (
                displayMode: scrollDirection == .horizontal ? .twoUp : .twoUpContinuous,
                displayDirection: direction,
                displaysAsBook: true
            )
        }
    }

    static func pageStep(
        layoutMode: IPadPDFPageLayoutMode,
        isCompact: Bool,
        currentPage: Int,
        pageCount: Int,
        forward: Bool
    ) -> Int {
        guard pageCount > 0 else { return 1 }
        let clampedCurrent = min(max(1, currentPage), pageCount)
        let effectiveLayout: IPadPDFPageLayoutMode = isCompact ? .singlePage : layoutMode
        let delta: Int
        switch effectiveLayout {
        case .singlePage:
            delta = 1
        case .twoPageSpread:
            delta = 2
        case .bookMode:
            if forward {
                delta = clampedCurrent == 1 ? 1 : 2
            } else {
                delta = clampedCurrent <= 2 ? 1 : 2
            }
        }
        return forward
            ? min(pageCount, clampedCurrent + delta)
            : max(1, clampedCurrent - delta)
    }

    static func pageIndicatorText(
        currentPage: Int,
        pageCount: Int,
        layoutMode: IPadPDFPageLayoutMode,
        isCompact: Bool
    ) -> String {
        guard pageCount > 0 else { return "0 / 0" }
        let clamped = min(max(1, currentPage), pageCount)
        let effectiveLayout: IPadPDFPageLayoutMode = isCompact ? .singlePage : layoutMode
        guard pageCount > 1 else { return "\(clamped) / \(pageCount)" }

        switch effectiveLayout {
        case .singlePage:
            return "\(clamped) / \(pageCount)"
        case .twoPageSpread:
            let left = clamped % 2 == 1 ? clamped : clamped - 1
            let right = min(pageCount, left + 1)
            return right > left ? "\(left)–\(right) / \(pageCount)" : "\(left) / \(pageCount)"
        case .bookMode:
            if clamped == 1 {
                return "1 / \(pageCount)"
            }
            let left = clamped % 2 == 0 ? clamped : clamped - 1
            let right = min(pageCount, left + 1)
            return right > left ? "\(left)–\(right) / \(pageCount)" : "\(left) / \(pageCount)"
        }
    }
}

struct PDFKitReader: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int
    @Binding var highlightRequest: IPadPDFHighlightRequest?
    @Binding var focusedSelection: PDFSelection?
    var displayMode: PDFDisplayMode = .singlePageContinuous
    var displayDirection: PDFDisplayDirection = .vertical
    var displaysAsBook: Bool = false
    var selectedAnnotationBounds: (PDFPage, CGRect)? = nil
    var isInkMode: Bool = false
    var inkTool: IPadPDFInkTool = .pen
    var inkColor: UIColor = .label
    var inkLineWidth: CGFloat = 2.5
    var pencilOnly: Bool = false
    var isRegionExcerptMode: Bool = false
    var citedRegionsRevision: UInt64 = 0
    var onSelectAnnotation: ((IPadSelectedPDFAnnotation?) -> Void)? = nil
    var onTapCitedRegion: ((String) -> Void)? = nil
    var onDidAnnotate: ((IPadPDFAnnotationUndoEntry?, String?) -> Void)? = nil
    var onCaptureRegionExcerpt: ((UIImage, Int) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(
            currentPage: $currentPage,
            onSelectAnnotation: onSelectAnnotation,
            onDidAnnotate: onDidAnnotate
        )
    }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = displayMode
        view.displayDirection = displayDirection
        view.displaysAsBook = displaysAsBook
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.currentPage = $currentPage
        context.coordinator.onSelectAnnotation = onSelectAnnotation
        context.coordinator.onTapCitedRegion = onTapCitedRegion
        context.coordinator.onDidAnnotate = onDidAnnotate
        context.coordinator.onCaptureRegionExcerpt = onCaptureRegionExcerpt
        context.coordinator.updateRegionExcerptMode(isRegionExcerptMode)
        context.coordinator.updateInkOverlay(
            enabled: isInkMode,
            tool: inkTool,
            color: inkColor,
            lineWidth: inkLineWidth,
            pencilOnly: pencilOnly
        )
        context.coordinator.updateSelectionHighlight(selectedAnnotationBounds)

        context.coordinator.beginProgrammaticUpdate()
        defer { context.coordinator.endProgrammaticUpdate() }

        if view.document !== document {
            context.coordinator.flushPendingInkIfNeeded()
            view.document = document
            view.displayMode = displayMode
            view.displayDirection = displayDirection
            view.displaysAsBook = displaysAsBook
            view.autoScales = true
            context.coordinator.lastPublishedPage = nil
            context.coordinator.pendingTargetPage = currentPage
            context.coordinator.lastCitedRegionsRevision = citedRegionsRevision
        } else {
            let layoutChanged = view.displayMode != displayMode
                || view.displayDirection != displayDirection
                || view.displaysAsBook != displaysAsBook
            if layoutChanged {
                context.coordinator.flushPendingInkIfNeeded()
                let anchorPageIndex = min(
                    max(0, currentPage - 1),
                    max(0, document.pageCount - 1)
                )
                view.displayMode = displayMode
                view.displayDirection = displayDirection
                view.displaysAsBook = displaysAsBook
                view.autoScales = true
                if view.window != nil && view.bounds.width > 1 && view.bounds.height > 1 {
                    view.layoutDocumentView()
                    if let anchorPage = document.page(at: anchorPageIndex) {
                        view.go(to: anchorPage)
                    }
                    context.coordinator.updateSelectionHighlight(selectedAnnotationBounds)
                }
                context.coordinator.pendingTargetPage = currentPage
            }
            if context.coordinator.lastCitedRegionsRevision != citedRegionsRevision {
                context.coordinator.lastCitedRegionsRevision = citedRegionsRevision
                view.setNeedsDisplay()
                view.documentView?.setNeedsDisplay()
            }
        }

        let targetIndex = min(
            max(0, currentPage - 1),
            max(0, document.pageCount - 1)
        )
        if let selection = focusedSelection {
            context.coordinator.pendingTargetPage = nil
            context.coordinator.lastPublishedPage = currentPage
            DispatchQueue.main.async {
                focusedSelection = nil
            }
            if view.window != nil && view.bounds.width > 1 && view.bounds.height > 1 {
                view.layoutDocumentView()
                if let targetPage = selection.pages.first {
                    view.go(to: targetPage)
                }
                view.go(to: selection)
                view.setCurrentSelection(selection, animate: true)
            } else {
                context.coordinator.scheduleDeferredSelectionNavigation(selection, expectedPage: currentPage, in: view)
            }
        } else if context.coordinator.lastPublishedPage != currentPage || context.coordinator.pendingTargetPage == currentPage,
                  let targetPage = document.page(at: targetIndex) {
            if view.window != nil && view.bounds.width > 1 && view.bounds.height > 1 {
                if view.currentPage !== targetPage {
                    view.layoutDocumentView()
                    view.go(to: targetPage)
                }
                if view.currentPage === targetPage {
                    context.coordinator.pendingTargetPage = nil
                    context.coordinator.lastPublishedPage = currentPage
                } else {
                    context.coordinator.scheduleDeferredNavigation(
                        to: targetIndex,
                        expectedPage: currentPage,
                        in: view
                    )
                }
            } else {
                context.coordinator.scheduleDeferredNavigation(
                    to: targetIndex,
                    expectedPage: currentPage,
                    in: view
                )
            }
        }

        if let request = highlightRequest {
            applyHighlightRequest(request, in: view)
        }
    }

    private func applyHighlightRequest(_ request: IPadPDFHighlightRequest, in view: PDFView) {
        switch request.action {
        case .clearSelection:
            view.clearSelection()
            DispatchQueue.main.async {
                highlightRequest = nil
            }
        case .add(let color, let subtype):
            guard let selection = view.currentSelection else {
                DispatchQueue.main.async {
                    highlightRequest = nil
                    onDidAnnotate?(nil, String(localized: "Select text first to highlight"))
                }
                return
            }
            let created = addMarkupAnnotations(for: selection, color: color, subtype: subtype)
            view.clearSelection()
            DispatchQueue.main.async {
                highlightRequest = nil
                if !created.isEmpty {
                    let label: String
                    switch subtype {
                    case .underline: label = String(localized: "Underlined")
                    case .strikeOut: label = String(localized: "Strikethrough added")
                    default: label = String(localized: "Highlighted")
                    }
                    onDidAnnotate?(.added(created), label)
                }
            }
        case .removeInSelection:
            guard let selection = view.currentSelection else {
                DispatchQueue.main.async {
                    highlightRequest = nil
                    onDidAnnotate?(nil, String(localized: "Select highlighted text or tap a highlight directly"))
                }
                return
            }
            let removed = removeMarkupAnnotations(in: selection)
            view.clearSelection()
            DispatchQueue.main.async {
                highlightRequest = nil
                if !removed.isEmpty {
                    onDidAnnotate?(.removed(removed), String(localized: "Markup removed"))
                } else {
                    onDidAnnotate?(nil, String(localized: "No highlight found in selection"))
                }
            }
        }
    }

    private func addMarkupAnnotations(
        for selection: PDFSelection,
        color: UIColor,
        subtype: PDFAnnotationSubtype
    ) -> [(PDFPage, PDFAnnotation)] {
        var created: [(PDFPage, PDFAnnotation)] = []
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let bounds = line.bounds(for: page)
                guard bounds.width > 1, bounds.height > 1 else { continue }
                let annotation = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
                annotation.color = color
                page.addAnnotation(annotation)
                created.append((page, annotation))
            }
        }
        return created
    }

    private func removeMarkupAnnotations(in selection: PDFSelection) -> [(PDFPage, PDFAnnotation)] {
        IPadPDFCitedOverlayRenderer.removeUserMarkupAnnotations(in: selection)
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, PKCanvasViewDelegate {
        var currentPage: Binding<Int>
        var onSelectAnnotation: ((IPadSelectedPDFAnnotation?) -> Void)?
        var onTapCitedRegion: ((String) -> Void)?
        var onDidAnnotate: ((IPadPDFAnnotationUndoEntry?, String?) -> Void)?
        var onCaptureRegionExcerpt: ((UIImage, Int) -> Void)?
        private weak var view: PDFView?
        private var token: NSObjectProtocol?
        private var scaleChangeToken: NSObjectProtocol?
        private var flushRequestToken: NSObjectProtocol?
        private var scrollOffsetObservation: NSKeyValueObservation?
        private var lastObservedScrollOffset: CGPoint = .zero
        private var tapRecognizer: UITapGestureRecognizer?
        private var regionPanRecognizer: UIPanGestureRecognizer?
        private var regionStartPoint: CGPoint?
        private var regionBoxLayer: CAShapeLayer?
        private var inkOverlay: IPadPDFInkCanvasView?
        private var selectionBoxLayer: CAShapeLayer?
        private var isInkModeEnabled = false
        private var inkTool: IPadPDFInkTool = .pen
        private var inkColor: UIColor = .label
        private var inkLineWidth: CGFloat = 2.5
        private var isCommittingInk = false
        var lastPublishedPage: Int?
        var pendingTargetPage: Int?
        var lastCitedRegionsRevision: UInt64 = 0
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
        }

        func attach(to view: PDFView) {
            self.view = view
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
                    if dx > 0.5 || dy > 0.5 {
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
            let tap = UITapGestureRecognizer(target: self, action: #selector(handlePDFTap(_:)))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            view.addGestureRecognizer(tap)
            self.tapRecognizer = tap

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

            let selLayer = CAShapeLayer()
            selLayer.fillColor = UIColor.systemBlue.withAlphaComponent(0.08).cgColor
            selLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.8).cgColor
            selLayer.lineWidth = 1.5
            selLayer.lineDashPattern = [4, 3]
            selLayer.isHidden = true
            view.layer.addSublayer(selLayer)
            self.selectionBoxLayer = selLayer

            let regionPan = UIPanGestureRecognizer(target: self, action: #selector(handleRegionPan(_:)))
            regionPan.isEnabled = false
            regionPan.maximumNumberOfTouches = 1
            regionPan.cancelsTouchesInView = true
            regionPan.delegate = self
            view.addGestureRecognizer(regionPan)
            self.regionPanRecognizer = regionPan

            let regLayer = CAShapeLayer()
            regLayer.fillColor = UIColor.systemOrange.withAlphaComponent(0.12).cgColor
            regLayer.strokeColor = UIColor.systemOrange.withAlphaComponent(0.9).cgColor
            regLayer.lineWidth = 2.0
            regLayer.lineDashPattern = [5, 3]
            regLayer.isHidden = true
            view.layer.addSublayer(regLayer)
            self.regionBoxLayer = regLayer
        }

        func updateRegionExcerptMode(_ enabled: Bool) {
            regionPanRecognizer?.isEnabled = enabled
            if let pdfView = view {
                for subview in pdfView.subviews {
                    if let scrollView = subview as? UIScrollView {
                        scrollView.isScrollEnabled = !enabled
                    }
                }
            }
            if !enabled {
                regionBoxLayer?.isHidden = true
                regionStartPoint = nil
            }
        }

        @objc private func handleRegionPan(_ gesture: UIPanGestureRecognizer) {
            guard let pdfView = view else { return }
            let pt = gesture.location(in: pdfView)
            switch gesture.state {
            case .began:
                regionStartPoint = pt
                regionBoxLayer?.path = UIBezierPath(rect: CGRect(origin: pt, size: .zero)).cgPath
                regionBoxLayer?.isHidden = false
            case .changed:
                guard let start = regionStartPoint else { return }
                let rect = CGRect(
                    x: min(start.x, pt.x),
                    y: min(start.y, pt.y),
                    width: abs(pt.x - start.x),
                    height: abs(pt.y - start.y)
                )
                regionBoxLayer?.path = UIBezierPath(roundedRect: rect, cornerRadius: 4).cgPath
            case .ended, .cancelled:
                defer {
                    regionBoxLayer?.isHidden = true
                    regionStartPoint = nil
                }
                guard gesture.state == .ended,
                      let start = regionStartPoint else { return }
                let viewRect = CGRect(
                    x: min(start.x, pt.x),
                    y: min(start.y, pt.y),
                    width: abs(pt.x - start.x),
                    height: abs(pt.y - start.y)
                )
                guard viewRect.width >= 16, viewRect.height >= 16,
                      let page = pdfView.page(for: CGPoint(x: viewRect.midX, y: viewRect.midY), nearest: true),
                      let document = pdfView.document else { return }
                let pageRect = pdfView.convert(viewRect, to: page)
                let cropBounds = pageRect.intersection(page.bounds(for: .cropBox))
                guard cropBounds.width >= 8, cropBounds.height >= 8 else { return }
                let pageTransform = page.transform(for: .cropBox)
                let displayRect = cropBounds.applying(pageTransform).standardized
                guard displayRect.origin.x.isFinite,
                      displayRect.origin.y.isFinite,
                      let scale = IPadPDFRegionExcerptGeometry.effectiveScale(for: displayRect.size) else { return }
                let format = UIGraphicsImageRendererFormat()
                format.scale = scale
                format.opaque = true
                let rendered = UIGraphicsImageRenderer(size: displayRect.size, format: format).image { ctx in
                    UIColor.white.setFill()
                    ctx.fill(CGRect(origin: .zero, size: displayRect.size))
                    ctx.cgContext.saveGState()
                    ctx.cgContext.translateBy(x: -displayRect.minX, y: displayRect.maxY)
                    ctx.cgContext.scaleBy(x: 1.0, y: -1.0)
                    page.draw(with: .cropBox, to: ctx.cgContext)
                    ctx.cgContext.restoreGState()
                }
                let pageNumber = document.index(for: page) + 1
                onCaptureRegionExcerpt?(rendered, pageNumber)
            default:
                break
            }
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
            if let token {
                NotificationCenter.default.removeObserver(token)
            }
            if let scaleChangeToken {
                NotificationCenter.default.removeObserver(scaleChangeToken)
            }
            if let flushRequestToken {
                NotificationCenter.default.removeObserver(flushRequestToken)
            }
            if let tapRecognizer, let view {
                view.removeGestureRecognizer(tapRecognizer)
            }
            if let regionPanRecognizer, let view {
                view.removeGestureRecognizer(regionPanRecognizer)
            }
            regionBoxLayer?.removeFromSuperlayer()
            regionBoxLayer = nil
            regionPanRecognizer = nil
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
                return
            }

            // Keep live PencilKit strokes on the overlay while drawing on the current viewport:
            // zero commit flash, zero thickness jump, full Apple Pencil pressure/tilt/taper.
            // Strokes flush into pressure-aware per-page PDF annotations on scroll/zoom,
            // tool switch to eraser, undo/redo, ink exit, or document change.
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
                let interpolated = Array(stroke.path.interpolatedPoints(by: .distance(2.0)))
                if interpolated.isEmpty { continue }

                var samples: [IPadPDFInkStrokeProcessor.PageSample] = []
                samples.reserveCapacity(interpolated.count)
                var lastValidPage: PDFPage?
                var lastValidPageIndex: Int = -1

                for strokePt in interpolated {
                    let inPDF = canvasView.convert(strokePt.location, to: pdfView)
                    let resolvedPage: PDFPage?
                    if let exact = pdfView.page(for: inPDF, nearest: false) {
                        resolvedPage = exact
                    } else if let carried = lastValidPage {
                        resolvedPage = carried
                    } else {
                        resolvedPage = pdfView.page(for: inPDF, nearest: true)
                    }
                    guard let page = resolvedPage else { continue }
                    let pageIndex = document.index(for: page)
                    guard pageIndex != NSNotFound else { continue }
                    lastValidPage = page
                    lastValidPageIndex = pageIndex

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
                _ = lastValidPageIndex

                let pageGroups = IPadPDFInkStrokeProcessor.splitSamplesByPage(samples)
                for group in pageGroups {
                    guard let page = document.page(at: group.pageIndex),
                          !group.samples.isEmpty else { continue }

                    var minX = group.samples[0].point.x
                    var maxX = minX
                    var minY = group.samples[0].point.y
                    var maxY = minY
                    var maxW: CGFloat = group.samples[0].width
                    var totalW: CGFloat = 0

                    for s in group.samples {
                        if s.point.x < minX { minX = s.point.x }
                        if s.point.x > maxX { maxX = s.point.x }
                        if s.point.y < minY { minY = s.point.y }
                        if s.point.y > maxY { maxY = s.point.y }
                        if s.width > maxW { maxW = s.width }
                        totalW += s.width
                    }

                    let avgWidth = max(0.5, totalW / CGFloat(group.samples.count))
                    let pad = max(6.0, maxW * 1.5)
                    let bounds = CGRect(
                        x: minX - pad,
                        y: minY - pad,
                        width: max(1.0, maxX - minX) + pad * 2.0,
                        height: max(1.0, maxY - minY) + pad * 2.0
                    )

                    let localSamples = group.samples.map {
                        (point: CGPoint(x: $0.point.x - bounds.minX, y: $0.point.y - bounds.minY), width: $0.width)
                    }
                    let localPoints = localSamples.map(\.point)
                    let centerline = IPadPDFInkStrokeProcessor.makeCenterlineBezierPath(from: localPoints)
                    let ribbon = IPadPDFInkStrokeProcessor.makeVariableWidthRibbonPath(from: localSamples)

                    let annotation = IPadPressureInkAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
                    let border = PDFBorder()
                    border.lineWidth = avgWidth
                    annotation.border = border
                    annotation.color = strokeColor
                    annotation.add(centerline)
                    annotation.localRibbonPath = ribbon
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

        private static func makeSmoothBezierPath(from localPoints: [CGPoint]) -> UIBezierPath {
            let bezier = UIBezierPath()
            guard let first = localPoints.first else { return bezier }
            bezier.move(to: first)
            if localPoints.count == 2 {
                bezier.addLine(to: localPoints[1])
            } else if localPoints.count > 2 {
                for i in 1..<(localPoints.count - 1) {
                    let midPt = CGPoint(
                        x: (localPoints[i].x + localPoints[i + 1].x) / 2,
                        y: (localPoints[i].y + localPoints[i + 1].y) / 2
                    )
                    bezier.addQuadCurve(to: midPt, controlPoint: localPoints[i])
                }
                if let last = localPoints.last {
                    bezier.addLine(to: last)
                }
            }
            return bezier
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

        func syncPublishedPageAfterNavigation(from view: PDFView) {
            guard let document = view.document,
                  let page = view.currentPage else {
                return
            }
            let value = document.index(for: page) + 1
            lastPublishedPage = value
            if currentPage.wrappedValue != value {
                let binding = currentPage
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.pendingTargetPage == nil else { return }
                    if binding.wrappedValue != value {
                        binding.wrappedValue = value
                    }
                }
            }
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
}


