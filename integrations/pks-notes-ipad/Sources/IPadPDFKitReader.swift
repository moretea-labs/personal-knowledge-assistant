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

struct PDFKitReader: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int
    @Binding var highlightRequest: IPadPDFHighlightRequest?
    @Binding var focusedSelection: PDFSelection?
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
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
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
            view.document = document
            view.autoScales = true
            context.coordinator.lastPublishedPage = nil
            context.coordinator.pendingTargetPage = currentPage
            context.coordinator.lastCitedRegionsRevision = citedRegionsRevision
        } else if context.coordinator.lastCitedRegionsRevision != citedRegionsRevision {
            context.coordinator.lastCitedRegionsRevision = citedRegionsRevision
            view.setNeedsDisplay()
            view.documentView?.setNeedsDisplay()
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
            canvas.drawingPolicy = .anyInput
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
            if let token {
                NotificationCenter.default.removeObserver(token)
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
            view = nil
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isCommittingInk,
                  isInkModeEnabled,
                  let pdfView = view,
                  !canvasView.drawing.strokes.isEmpty else { return }
            isCommittingInk = true
            defer { isCommittingInk = false }

            if inkTool == .eraser {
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

            let scale = max(pdfView.scaleFactor, 0.25)
            let pageLineWidth = max(1.0, inkLineWidth / scale)
            var created: [(PDFPage, PDFAnnotation)] = []

            for stroke in canvasView.drawing.strokes {
                var canvasPoints = stroke.path.interpolatedPoints(by: .distance(2.5)).map(\.location)
                if canvasPoints.isEmpty { continue }
                if canvasPoints.count == 1, let only = canvasPoints.first {
                    canvasPoints.append(CGPoint(x: only.x + 0.5, y: only.y + 0.5))
                }
                let mid = canvasPoints[canvasPoints.count / 2]
                let midInPDF = canvasView.convert(mid, to: pdfView)
                guard let page = pdfView.page(for: midInPDF, nearest: true) else { continue }

                let pagePoints = canvasPoints.map { pt in
                    pdfView.convert(canvasView.convert(pt, to: pdfView), to: page)
                }
                guard let first = pagePoints.first else { continue }
                var minX = first.x, maxX = first.x
                var minY = first.y, maxY = first.y
                for pt in pagePoints {
                    if pt.x < minX { minX = pt.x }
                    if pt.x > maxX { maxX = pt.x }
                    if pt.y < minY { minY = pt.y }
                    if pt.y > maxY { maxY = pt.y }
                }
                let pad = max(6.0, pageLineWidth * 2.0)
                let bounds = CGRect(
                    x: minX - pad,
                    y: minY - pad,
                    width: max(1.0, maxX - minX) + pad * 2.0,
                    height: max(1.0, maxY - minY) + pad * 2.0
                )

                let localPoints = pagePoints.map { CGPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY) }
                let bezier = Self.makeSmoothBezierPath(from: localPoints)

                let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
                let border = PDFBorder()
                border.lineWidth = pageLineWidth
                annotation.border = border
                annotation.color = (inkTool == .marker) ? inkColor.withAlphaComponent(0.35) : inkColor
                annotation.add(bezier)
                page.addAnnotation(annotation)
                created.append((page, annotation))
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


