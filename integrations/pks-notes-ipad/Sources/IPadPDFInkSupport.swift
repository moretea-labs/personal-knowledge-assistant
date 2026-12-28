import PDFKit
import PencilKit
import UIKit

extension Notification.Name {
    static let leafspanPDFInkFlushRequested = Notification.Name("LeafspanPDFInkFlushRequested")
}

/// PDF ink annotation that renders a variable-width tapered ribbon path derived
/// from Apple Pencil `PKStrokePoint` pressure/size samples in-app while retaining
/// a standard `/Ink` centerline path for external PDF viewers and eraser hit-testing.
final class IPadPressureInkAnnotation: PDFAnnotation {
    var localRibbonPath: CGPath?

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let ribbon = localRibbonPath else {
            super.draw(with: box, in: context)
            return
        }
        context.saveGState()
        context.translateBy(x: bounds.origin.x, y: bounds.origin.y)
        context.setFillColor(color.cgColor)
        context.addPath(ribbon)
        context.fillPath(using: .winding)
        context.restoreGState()
    }
}

enum IPadPDFInkStrokeProcessor {
    struct PageSample: Equatable {
        let pageIndex: Int
        let point: CGPoint
        let width: CGFloat
    }

    static func effectiveWidth(
        size: CGSize,
        force: CGFloat,
        fallbackLineWidth: CGFloat,
        scaleFactor: CGFloat,
        isMarker: Bool
    ) -> CGFloat {
        let safeScale = max(scaleFactor, 0.25)
        let baseSizeWidth = max(size.width, size.height)
        let rawCanvasWidth: CGFloat
        if baseSizeWidth.isFinite && baseSizeWidth > 0.1 {
            rawCanvasWidth = baseSizeWidth
        } else {
            rawCanvasWidth = fallbackLineWidth
        }
        let pressureMultiplier: CGFloat
        if !isMarker && force.isFinite && force > 0 {
            pressureMultiplier = min(max(0.55 + force * 0.45, 0.55), 1.65)
        } else {
            pressureMultiplier = 1.0
        }
        let pageWidth = (rawCanvasWidth * pressureMultiplier) / safeScale
        let minWidth: CGFloat = isMarker ? 2.0 : 0.45
        let maxWidth: CGFloat = isMarker ? 64.0 : 28.0
        return min(max(pageWidth, minWidth), maxWidth)
    }

    static func splitSamplesByPage(_ samples: [PageSample]) -> [(pageIndex: Int, samples: [PageSample])] {
        guard !samples.isEmpty else { return [] }
        var groups: [(pageIndex: Int, samples: [PageSample])] = []
        var currentPageIndex = samples[0].pageIndex
        var currentGroup: [PageSample] = [samples[0]]

        for sample in samples.dropFirst() {
            if sample.pageIndex == currentPageIndex {
                currentGroup.append(sample)
            } else {
                groups.append((pageIndex: currentPageIndex, samples: currentGroup))
                currentPageIndex = sample.pageIndex
                currentGroup = [sample]
            }
        }
        groups.append((pageIndex: currentPageIndex, samples: currentGroup))
        return groups
    }

    static func makeCenterlineBezierPath(from localPoints: [CGPoint]) -> UIBezierPath {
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

    static func makeVariableWidthRibbonPath(
        from localSamples: [(point: CGPoint, width: CGFloat)]
    ) -> CGPath? {
        guard let first = localSamples.first else { return nil }
        if localSamples.count == 1 {
            let r = max(0.35, first.width * 0.5)
            return CGPath(
                ellipseIn: CGRect(x: first.point.x - r, y: first.point.y - r, width: r * 2, height: r * 2),
                transform: nil
            )
        }

        // Deduplicate near-identical consecutive points to avoid zero-length normals.
        var pts: [(point: CGPoint, width: CGFloat)] = [first]
        for sample in localSamples.dropFirst() {
            let prev = pts[pts.count - 1].point
            if hypot(sample.point.x - prev.x, sample.point.y - prev.y) >= 0.15 {
                pts.append(sample)
            }
        }
        if pts.count == 1 {
            let r = max(0.35, pts[0].width * 0.5)
            return CGPath(
                ellipseIn: CGRect(x: pts[0].point.x - r, y: pts[0].point.y - r, width: r * 2, height: r * 2),
                transform: nil
            )
        }

        var leftEdge: [CGPoint] = []
        var rightEdge: [CGPoint] = []
        leftEdge.reserveCapacity(pts.count)
        rightEdge.reserveCapacity(pts.count)

        for i in 0..<pts.count {
            let prev = pts[max(0, i - 1)].point
            let next = pts[min(pts.count - 1, i + 1)].point
            let dx = next.x - prev.x
            let dy = next.y - prev.y
            let len = hypot(dx, dy)
            let nx: CGFloat
            let ny: CGFloat
            if len > 0.0001 {
                nx = -dy / len
                ny = dx / len
            } else {
                nx = 0
                ny = 1
            }
            let half = max(0.25, pts[i].width * 0.5)
            leftEdge.append(CGPoint(x: pts[i].point.x + nx * half, y: pts[i].point.y + ny * half))
            rightEdge.append(CGPoint(x: pts[i].point.x - nx * half, y: pts[i].point.y - ny * half))
        }

        let path = CGMutablePath()
        // Rounded start cap
        let startPt = pts[0].point
        let startR = max(0.25, pts[0].width * 0.5)
        let startAngle = atan2(leftEdge[0].y - startPt.y, leftEdge[0].x - startPt.x)
        path.addArc(center: startPt, radius: startR, startAngle: startAngle + .pi, endAngle: startAngle, clockwise: true)

        for i in 1..<leftEdge.count {
            path.addLine(to: leftEdge[i])
        }

        // Rounded end cap
        let endIdx = pts.count - 1
        let endPt = pts[endIdx].point
        let endR = max(0.25, pts[endIdx].width * 0.5)
        let endAngle = atan2(leftEdge[endIdx].y - endPt.y, leftEdge[endIdx].x - endPt.x)
        path.addArc(center: endPt, radius: endR, startAngle: endAngle, endAngle: endAngle - .pi, clockwise: true)

        for i in stride(from: rightEdge.count - 2, through: 0, by: -1) {
            path.addLine(to: rightEdge[i])
        }
        path.closeSubpath()
        return path
    }
}

final class IPadPDFInkCanvasView: PKCanvasView {
    var pencilOnlyMode = false

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if pencilOnlyMode,
           let touches = event?.allTouches,
           !touches.isEmpty,
           touches.allSatisfy({ $0.type != .pencil }) {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}
