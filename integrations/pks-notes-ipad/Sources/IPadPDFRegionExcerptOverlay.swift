import PDFKit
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

    enum Handle: CaseIterable, Equatable {
        case topLeft
        case top
        case topRight
        case right
        case bottomRight
        case bottom
        case bottomLeft
        case left
        case interior

        static let visualHandles: [Handle] = [
            .topLeft, .top, .topRight, .right,
            .bottomRight, .bottom, .bottomLeft, .left
        ]
    }

    static let minSelectionDimension: CGFloat = 24
    static let handleHitRadius: CGFloat = 22

    static func handlePoints(for rect: CGRect) -> [(Handle, CGPoint)] {
        let r = rect.standardized
        return [
            (.topLeft, CGPoint(x: r.minX, y: r.minY)),
            (.top, CGPoint(x: r.midX, y: r.minY)),
            (.topRight, CGPoint(x: r.maxX, y: r.minY)),
            (.right, CGPoint(x: r.maxX, y: r.midY)),
            (.bottomRight, CGPoint(x: r.maxX, y: r.maxY)),
            (.bottom, CGPoint(x: r.midX, y: r.maxY)),
            (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)),
            (.left, CGPoint(x: r.minX, y: r.midY)),
        ]
    }

    static func hitTest(
        point: CGPoint,
        in rect: CGRect,
        hitRadius: CGFloat = handleHitRadius
    ) -> Handle? {
        let r = rect.standardized
        let radius = max(0, hitRadius)
        let corners: [Handle] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
        let points = handlePoints(for: r)

        for handle in corners {
            if let (_, hp) = points.first(where: { $0.0 == handle }) {
                if hypot(point.x - hp.x, point.y - hp.y) <= radius {
                    return handle
                }
            }
        }
        for (handle, hp) in points where !corners.contains(handle) {
            if hypot(point.x - hp.x, point.y - hp.y) <= radius {
                return handle
            }
        }
        return r.contains(point) ? .interior : nil
    }

    static func resizedRect(
        from initial: CGRect,
        handle: Handle,
        delta: CGPoint,
        bounds: CGRect,
        minSize: CGFloat = minSelectionDimension
    ) -> CGRect {
        let b = bounds.standardized
        let r = initial.standardized
        let minW = min(max(1, minSize), b.width)
        let minH = min(max(1, minSize), b.height)

        var minX = r.minX
        var maxX = r.maxX
        var minY = r.minY
        var maxY = r.maxY

        switch handle {
        case .interior:
            let dx = min(max(delta.x, b.minX - minX), b.maxX - maxX)
            let dy = min(max(delta.y, b.minY - minY), b.maxY - maxY)
            return CGRect(x: minX + dx, y: minY + dy, width: r.width, height: r.height)
        case .topLeft:
            minX = min(max(b.minX, minX + delta.x), maxX - minW)
            minY = min(max(b.minY, minY + delta.y), maxY - minH)
        case .top:
            minY = min(max(b.minY, minY + delta.y), maxY - minH)
        case .topRight:
            maxX = max(min(b.maxX, maxX + delta.x), minX + minW)
            minY = min(max(b.minY, minY + delta.y), maxY - minH)
        case .right:
            maxX = max(min(b.maxX, maxX + delta.x), minX + minW)
        case .bottomRight:
            maxX = max(min(b.maxX, maxX + delta.x), minX + minW)
            maxY = max(min(b.maxY, maxY + delta.y), minY + minH)
        case .bottom:
            maxY = max(min(b.maxY, maxY + delta.y), minY + minH)
        case .bottomLeft:
            minX = min(max(b.minX, minX + delta.x), maxX - minW)
            maxY = max(min(b.maxY, maxY + delta.y), minY + minH)
        case .left:
            minX = min(max(b.minX, minX + delta.x), maxX - minW)
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func actionBarCenter(
        for rect: CGRect,
        barSize: CGSize,
        in bounds: CGRect,
        margin: CGFloat = 12
    ) -> CGPoint {
        let r = rect.standardized
        let b = bounds.standardized
        let halfW = barSize.width / 2
        let halfH = barSize.height / 2

        let rawX = r.midX
        let minX = b.minX + margin + halfW
        let maxX = max(minX, b.maxX - margin - halfW)
        let cx = min(max(rawX, minX), maxX)

        let belowY = r.maxY + margin + halfH
        let aboveY = r.minY - margin - halfH
        let cy: CGFloat
        if belowY + halfH <= b.maxY - margin {
            cy = belowY
        } else if aboveY - halfH >= b.minY + margin {
            cy = aboveY
        } else {
            let minY = b.minY + margin + halfH
            let maxY = max(minY, b.maxY - margin - halfH)
            cy = min(max(r.maxY - margin - halfH, minY), maxY)
        }
        return CGPoint(x: cx, y: cy)
    }
}

/// Manages rectangular region-excerpt selection, handle dragging, floating Save/Copy/Cancel bar,
/// and crop-box rendering on top of a `PDFView`.
final class IPadPDFRegionExcerptOverlayController: NSObject {
    var onCaptureRegionExcerpt: ((UIImage, Int) -> Void)?
    var onStatusMessage: ((String) -> Void)?

    private weak var view: PDFView?
    private var regionPanRecognizer: UIPanGestureRecognizer?
    private var regionStartPoint: CGPoint?
    private var regionBoxLayer: CAShapeLayer?
    private var regionHandleLayers: [CAShapeLayer] = []
    private(set) var pendingRegionRect: CGRect?
    private var activeRegionHandle: IPadPDFRegionExcerptGeometry.Handle?
    private var initialRegionRect: CGRect?
    private var regionActionBar: UIView?

    func attach(to view: PDFView, gestureDelegate: UIGestureRecognizerDelegate?) {
        if self.view === view, let regionPanRecognizer, regionBoxLayer != nil {
            regionPanRecognizer.delegate = gestureDelegate
            return
        }
        if self.view != nil || regionPanRecognizer != nil || regionBoxLayer != nil || !regionHandleLayers.isEmpty {
            detach()
        }
        self.view = view

        let regionPan = UIPanGestureRecognizer(target: self, action: #selector(handleRegionPan(_:)))
        regionPan.isEnabled = false
        regionPan.maximumNumberOfTouches = 1
        regionPan.cancelsTouchesInView = true
        regionPan.delegate = gestureDelegate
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

        let handles = IPadPDFRegionExcerptGeometry.Handle.visualHandles.map { _ -> CAShapeLayer in
            let layer = CAShapeLayer()
            layer.fillColor = UIColor.systemBackground.cgColor
            layer.strokeColor = UIColor.systemOrange.cgColor
            layer.lineWidth = 2.0
            layer.isHidden = true
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.2
            layer.shadowRadius = 2
            layer.shadowOffset = CGSize(width: 0, height: 1)
            view.layer.addSublayer(layer)
            return layer
        }
        self.regionHandleLayers = handles
    }

    func updateMode(_ enabled: Bool) {
        regionPanRecognizer?.isEnabled = enabled
        if let pdfView = view {
            for subview in pdfView.subviews {
                if let scrollView = subview as? UIScrollView {
                    scrollView.isScrollEnabled = !enabled
                }
            }
        }
        if !enabled {
            clearPendingSelection()
        }
    }

    func detach() {
        if let regionPanRecognizer, let view {
            view.removeGestureRecognizer(regionPanRecognizer)
        }
        clearPendingSelection()
        for layer in regionHandleLayers { layer.removeFromSuperlayer() }
        regionHandleLayers = []
        regionBoxLayer?.removeFromSuperlayer()
        regionBoxLayer = nil
        regionPanRecognizer = nil
        view = nil
    }

    func clearPendingSelection() {
        regionBoxLayer?.isHidden = true
        for layer in regionHandleLayers { layer.isHidden = true }
        regionActionBar?.removeFromSuperview()
        regionActionBar = nil
        regionStartPoint = nil
        pendingRegionRect = nil
        activeRegionHandle = nil
        initialRegionRect = nil
    }

    private func updateOverlay(rect: CGRect, showHandlesAndBar: Bool) {
        let r = rect.standardized
        regionBoxLayer?.path = UIBezierPath(roundedRect: r, cornerRadius: 4).cgPath
        regionBoxLayer?.isHidden = false

        let points = IPadPDFRegionExcerptGeometry.handlePoints(for: r)
        let handleRadius: CGFloat = 5.5
        for (idx, layer) in regionHandleLayers.enumerated() {
            if showHandlesAndBar && idx < points.count {
                let pt = points[idx].1
                let circle = CGRect(
                    x: pt.x - handleRadius,
                    y: pt.y - handleRadius,
                    width: handleRadius * 2,
                    height: handleRadius * 2
                )
                layer.path = UIBezierPath(ovalIn: circle).cgPath
                layer.isHidden = false
            } else {
                layer.isHidden = true
            }
        }

        if showHandlesAndBar, let pdfView = view {
            let bar = ensureActionBar(in: pdfView)
            bar.sizeToFit()
            let barSize = bar.bounds.size
            bar.center = IPadPDFRegionExcerptGeometry.actionBarCenter(
                for: r,
                barSize: barSize,
                in: pdfView.bounds
            )
            bar.isHidden = false
        } else {
            regionActionBar?.isHidden = true
        }
    }

    private func ensureActionBar(in pdfView: PDFView) -> UIView {
        if let existing = regionActionBar { return existing }

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .center
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)

        func makeButton(title: String, systemImage: String, filled: Bool, action: Selector) -> UIButton {
            var config = filled ? UIButton.Configuration.filled() : UIButton.Configuration.plain()
            config.title = title
            config.image = UIImage(systemName: systemImage)
            config.imagePadding = 4
            config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8)
            config.cornerStyle = .capsule
            if filled {
                config.baseBackgroundColor = .systemOrange
                config.baseForegroundColor = .white
            } else {
                config.baseForegroundColor = .label
            }
            let button = UIButton(configuration: config)
            button.addTarget(self, action: action, for: .touchUpInside)
            return button
        }

        let saveButton = makeButton(
            title: String(localized: "Save"),
            systemImage: "checkmark",
            filled: true,
            action: #selector(confirmRegionSave)
        )
        let copyButton = makeButton(
            title: String(localized: "Copy"),
            systemImage: "doc.on.doc",
            filled: false,
            action: #selector(confirmRegionCopy)
        )
        let cancelButton = makeButton(
            title: String(localized: "Cancel"),
            systemImage: "xmark",
            filled: false,
            action: #selector(cancelRegionSelection)
        )

        stack.addArrangedSubview(saveButton)
        stack.addArrangedSubview(copyButton)
        stack.addArrangedSubview(cancelButton)

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        blur.layer.cornerRadius = 20
        blur.layer.masksToBounds = true
        blur.layer.borderWidth = 0.5
        blur.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
        blur.contentView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor),
        ])
        blur.sizeToFit()
        pdfView.addSubview(blur)
        regionActionBar = blur
        return blur
    }

    private func renderRegionExcerpt(viewRect: CGRect) -> (UIImage, Int)? {
        guard let pdfView = view,
              viewRect.width >= 16, viewRect.height >= 16,
              let page = pdfView.page(for: CGPoint(x: viewRect.midX, y: viewRect.midY), nearest: true),
              let document = pdfView.document else { return nil }
        let pageRect = pdfView.convert(viewRect, to: page)
        let cropBounds = pageRect.intersection(page.bounds(for: .cropBox))
        guard cropBounds.width >= 8, cropBounds.height >= 8 else { return nil }
        let pageTransform = page.transform(for: .cropBox)
        let displayRect = cropBounds.applying(pageTransform).standardized
        guard displayRect.origin.x.isFinite,
              displayRect.origin.y.isFinite,
              let scale = IPadPDFRegionExcerptGeometry.effectiveScale(for: displayRect.size) else { return nil }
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
        return (rendered, document.index(for: page) + 1)
    }

    @objc private func confirmRegionSave() {
        guard let rect = pendingRegionRect,
              let (rendered, pageNumber) = renderRegionExcerpt(viewRect: rect) else {
            clearPendingSelection()
            return
        }
        clearPendingSelection()
        onCaptureRegionExcerpt?(rendered, pageNumber)
    }

    @objc private func confirmRegionCopy() {
        guard let rect = pendingRegionRect,
              let (rendered, _) = renderRegionExcerpt(viewRect: rect) else {
            clearPendingSelection()
            return
        }
        UIPasteboard.general.image = rendered
        clearPendingSelection()
        onStatusMessage?(String(localized: "Copied"))
    }

    @objc private func cancelRegionSelection() {
        clearPendingSelection()
    }

    @objc private func handleRegionPan(_ gesture: UIPanGestureRecognizer) {
        guard let pdfView = view else { return }
        let pt = gesture.location(in: pdfView)
        switch gesture.state {
        case .began:
            regionStartPoint = pt
            if let pending = pendingRegionRect,
               let hit = IPadPDFRegionExcerptGeometry.hitTest(point: pt, in: pending) {
                activeRegionHandle = hit
                initialRegionRect = pending
                regionActionBar?.isHidden = true
            } else {
                activeRegionHandle = nil
                initialRegionRect = nil
                pendingRegionRect = nil
                updateOverlay(rect: CGRect(origin: pt, size: .zero), showHandlesAndBar: false)
            }
        case .changed:
            guard let start = regionStartPoint else { return }
            let rect: CGRect
            if let handle = activeRegionHandle, let initial = initialRegionRect {
                let delta = CGPoint(x: pt.x - start.x, y: pt.y - start.y)
                rect = IPadPDFRegionExcerptGeometry.resizedRect(
                    from: initial,
                    handle: handle,
                    delta: delta,
                    bounds: pdfView.bounds
                )
            } else {
                rect = CGRect(
                    x: min(start.x, pt.x),
                    y: min(start.y, pt.y),
                    width: abs(pt.x - start.x),
                    height: abs(pt.y - start.y)
                )
            }
            updateOverlay(rect: rect, showHandlesAndBar: false)
            pendingRegionRect = rect
        case .ended, .cancelled:
            defer {
                regionStartPoint = nil
                activeRegionHandle = nil
                initialRegionRect = nil
            }
            guard gesture.state == .ended, let rect = pendingRegionRect else {
                if let existing = pendingRegionRect, existing.width >= 16, existing.height >= 16 {
                    updateOverlay(rect: existing, showHandlesAndBar: true)
                } else {
                    clearPendingSelection()
                }
                return
            }
            guard rect.width >= 16, rect.height >= 16 else {
                clearPendingSelection()
                return
            }
            updateOverlay(rect: rect, showHandlesAndBar: true)
        default:
            break
        }
    }
}
