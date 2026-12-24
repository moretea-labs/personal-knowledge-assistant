import CoreGraphics
import Foundation

public struct LeafspanSketchPoint: Equatable, Sendable {
    public let x: CGFloat
    public let y: CGFloat

    public init(x: CGFloat, y: CGFloat) {
        self.x = x
        self.y = y
    }

    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

public struct LeafspanSketchStroke: Equatable, Sendable {
    public let points: [LeafspanSketchPoint]
    public let closed: Bool

    public init(points: [LeafspanSketchPoint], closed: Bool = false) {
        self.points = points
        self.closed = closed
    }
}

public enum LeafspanSketchOp: Equatable, Sendable {
    case move(LeafspanSketchPoint)
    case line(LeafspanSketchPoint)
    case quadCurve(to: LeafspanSketchPoint, control: LeafspanSketchPoint)
    case cubicCurve(to: LeafspanSketchPoint, control1: LeafspanSketchPoint, control2: LeafspanSketchPoint)
}

public struct LeafspanSketchPath: Equatable, Sendable {
    public let ops: [LeafspanSketchOp]
    public let passIndex: Int

    public init(ops: [LeafspanSketchOp], passIndex: Int = 0) {
        self.ops = ops
        self.passIndex = passIndex
    }

    public func cgPath() -> CGPath {
        let path = CGMutablePath()
        for op in ops {
            switch op {
            case .move(let pt):
                path.move(to: pt.cgPoint)
            case .line(let pt):
                path.addLine(to: pt.cgPoint)
            case .quadCurve(let to, let control):
                path.addQuadCurve(to: to.cgPoint, control: control.cgPoint)
            case .cubicCurve(let to, let c1, let c2):
                path.addCurve(to: to.cgPoint, control1: c1.cgPoint, control2: c2.cgPoint)
            }
        }
        return path
    }
}

/// Deterministic Excalidraw / RoughJS-inspired hand-drawn geometry generator.
/// Uses FNV-1a 64-bit hashing + SplitMix64 PRNG seeded by stable entity IDs
/// so hand-drawn curves, corner overshoots, and hachure fills stay 100% stable
/// across drags, zooms, exports, and devices.
public enum LeafspanSketchGeometry {
    internal typealias SeededRNG = LeafspanSketchRNG

    // MARK: - Excalidraw Smooth Bezier Outline Paths

    /// Generates two overlapping RoughJS-style smooth Bezier passes for any node shape.
    public static func shapePaths(
        for shape: LeafspanCanvasNodeShape,
        in rect: CGRect,
        seed: String,
        roughness: CGFloat = 1.0
    ) -> [LeafspanSketchPath] {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              rect.width > 4, rect.height > 4 else { return [] }
        var rng = SeededRNG(seed: seed)
        let r = roughness.isFinite ? max(0, min(2.0, roughness)) : 1.0
        let maxOffset = max(0.35, min(2.2, min(rect.width, rect.height) * 0.024)) * r

        switch shape {
        case .rectangle, .sticky, .text:
            let corner = min(shape == .sticky ? 9 : 7, min(rect.width, rect.height) * 0.2)
            return [
                sketchRoundedRectPass(rect: rect, cornerRadius: corner, maxOffset: maxOffset, bowing: 1.0 * r, passIndex: 0, rng: &rng),
                sketchRoundedRectPass(rect: rect, cornerRadius: corner, maxOffset: maxOffset * 0.78, bowing: 0.75 * r, passIndex: 1, rng: &rng),
            ]
        case .rounded:
            let corner = min(rect.width, rect.height) / 2
            return [
                sketchRoundedRectPass(rect: rect, cornerRadius: corner, maxOffset: maxOffset * 0.85, bowing: 0.85 * r, passIndex: 0, rng: &rng),
                sketchRoundedRectPass(rect: rect, cornerRadius: corner, maxOffset: maxOffset * 0.65, bowing: 0.65 * r, passIndex: 1, rng: &rng),
            ]
        case .diamond:
            let corners = [
                CGPoint(x: rect.midX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.midY),
                CGPoint(x: rect.midX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.midY),
            ]
            return [
                sketchPolygonPass(corners, maxOffset: maxOffset * 1.05, bowing: 1.15 * r, overshoot: 1.4 * r, passIndex: 0, rng: &rng),
                sketchPolygonPass(corners, maxOffset: maxOffset * 0.75, bowing: 0.8 * r, overshoot: 1.0 * r, passIndex: 1, rng: &rng),
            ]
        case .ellipse:
            return [
                sketchSmoothEllipsePass(in: rect, maxOffset: maxOffset * 1.05, passIndex: 0, rng: &rng),
                sketchSmoothEllipsePass(in: rect, maxOffset: maxOffset * 0.8, passIndex: 1, rng: &rng),
            ]
        case .parallelogram:
            let slant = min(22, rect.width * 0.16)
            let corners = [
                CGPoint(x: rect.minX + slant, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX - slant, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY),
            ]
            return [
                sketchPolygonPass(corners, maxOffset: maxOffset, bowing: 1.0 * r, overshoot: 1.2 * r, passIndex: 0, rng: &rng),
                sketchPolygonPass(corners, maxOffset: maxOffset * 0.72, bowing: 0.75 * r, overshoot: 0.9 * r, passIndex: 1, rng: &rng),
            ]
        case .hexagon:
            let notch = min(20, rect.width * 0.15)
            let corners = [
                CGPoint(x: rect.minX + notch, y: rect.minY),
                CGPoint(x: rect.maxX - notch, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.midY),
                CGPoint(x: rect.maxX - notch, y: rect.maxY),
                CGPoint(x: rect.minX + notch, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.midY),
            ]
            return [
                sketchPolygonPass(corners, maxOffset: maxOffset, bowing: 0.95 * r, overshoot: 1.0 * r, passIndex: 0, rng: &rng),
                sketchPolygonPass(corners, maxOffset: maxOffset * 0.7, bowing: 0.7 * r, overshoot: 0.8 * r, passIndex: 1, rng: &rng),
            ]
        case .database, .document, .subprocess:
            let corner = min(10, min(rect.width, rect.height) * 0.22)
            return [
                sketchRoundedRectPass(rect: rect, cornerRadius: corner, maxOffset: maxOffset, bowing: 0.9 * r, passIndex: 0, rng: &rng),
                sketchRoundedRectPass(rect: rect, cornerRadius: corner, maxOffset: maxOffset * 0.72, bowing: 0.65 * r, passIndex: 1, rng: &rng),
            ]
        }
    }

    /// Generates Excalidraw-style hachure or cross-hatch diagonal sketch fill lines clipped inside a shape.
    public static func hachurePath(
        for shape: LeafspanCanvasNodeShape,
        in rect: CGRect,
        seed: String,
        crossHatch: Bool = false,
        roughness: CGFloat = 1.0,
        spacing: CGFloat? = nil
    ) -> LeafspanSketchPath {
        LeafspanSketchHachure.hachurePath(
            for: shape,
            in: rect,
            seed: seed,
            crossHatch: crossHatch,
            roughness: roughness,
            spacing: spacing
        )
    }

    // MARK: - Cached CGPath Fast Path (Shared Across Drag, Zoom, Thumbnails & Export)

    private final class CachedCGPathsEntry: NSObject {
        let paths: [CGPath]
        init(_ paths: [CGPath]) {
            self.paths = paths
        }
    }

    private final class SketchCGPathCache: @unchecked Sendable {
        static let shared = SketchCGPathCache()
        private static let baseCostLimit = 12 * 1024 * 1024
        private static let baseCountLimit = 450

        let outlines: NSCache<NSString, CachedCGPathsEntry> = {
            let c = NSCache<NSString, CachedCGPathsEntry>()
            c.countLimit = baseCountLimit
            c.totalCostLimit = baseCostLimit
            return c
        }()
        let hachures: NSCache<NSString, CachedCGPathsEntry> = {
            let c = NSCache<NSString, CachedCGPathsEntry>()
            c.countLimit = baseCountLimit
            c.totalCostLimit = baseCostLimit
            return c
        }()

        private init() {
            LeafspanResourceGovernor.shared.registerCache(id: "sketch_cgpath") { [weak self] scale in
                guard let self else { return }
                if scale <= 0 {
                    self.outlines.removeAllObjects()
                    self.hachures.removeAllObjects()
                } else if scale.isFinite {
                    let clampedScale = min(scale, 16.0)
                    let costLimit = max(1024, Int(Double(Self.baseCostLimit) * clampedScale))
                    let countLimit = max(16, Int(Double(Self.baseCountLimit) * clampedScale))
                    self.outlines.totalCostLimit = costLimit
                    self.outlines.countLimit = countLimit
                    self.hachures.totalCostLimit = costLimit
                    self.hachures.countLimit = countLimit
                }
            }
        }
    }

    private static func translated(_ paths: [CGPath], origin: CGPoint) -> [CGPath] {
        guard origin.x != 0 || origin.y != 0 else { return paths }
        var transform = CGAffineTransform(translationX: origin.x, y: origin.y)
        return paths.map { $0.copy(using: &transform) ?? $0 }
    }

    /// Cached local-origin outline `CGPath` passes, translated cleanly to `rect.origin`.
    public static func cachedShapeCGPaths(
        for shape: LeafspanCanvasNodeShape,
        in rect: CGRect,
        seed: String,
        roughness: CGFloat = 1.0
    ) -> [CGPath] {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              rect.width > 4, rect.height > 4 else { return [] }
        let safeRoughness = roughness.isFinite ? max(0, min(2.0, roughness)) : 1.0
        let qw = (rect.width * 2).rounded() / 2
        let qh = (rect.height * 2).rounded() / 2
        let maxCacheCoord = CGFloat(Int32.max)
        guard qw.isFinite, qh.isFinite, qw * 2 <= maxCacheCoord, qh * 2 <= maxCacheCoord else {
            return shapePaths(for: shape, in: rect, seed: seed, roughness: safeRoughness).map { $0.cgPath() }
        }
        let qr = Int((safeRoughness * 20).rounded())
        let key = "\(shape.rawValue)|\(Int(qw * 2))|\(Int(qh * 2))|\(qr)|\(seed)" as NSString
        if let hit = SketchCGPathCache.shared.outlines.object(forKey: key) {
            return translated(hit.paths, origin: rect.origin)
        }
        let localRect = CGRect(x: 0, y: 0, width: qw, height: qh)
        let built = shapePaths(for: shape, in: localRect, seed: seed, roughness: safeRoughness).map { $0.cgPath() }
        SketchCGPathCache.shared.outlines.setObject(CachedCGPathsEntry(built), forKey: key, cost: max(128, built.count * 512))
        return translated(built, origin: rect.origin)
    }

    /// Cached local-origin hachure `CGPath`, translated cleanly to `rect.origin`.
    public static func cachedHachureCGPath(
        for shape: LeafspanCanvasNodeShape,
        in rect: CGRect,
        seed: String,
        crossHatch: Bool = false,
        roughness: CGFloat = 1.0,
        spacing: CGFloat? = nil
    ) -> CGPath {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              rect.width > 10, rect.height > 10 else { return CGMutablePath() }
        let safeRoughness = roughness.isFinite ? max(0, min(2.0, roughness)) : 1.0
        let safeSpacing: CGFloat? = spacing.flatMap { $0.isFinite ? $0 : nil }
        let qw = (rect.width * 2).rounded() / 2
        let qh = (rect.height * 2).rounded() / 2
        let maxCacheCoord = CGFloat(Int32.max)
        guard qw.isFinite, qh.isFinite, qw * 2 <= maxCacheCoord, qh * 2 <= maxCacheCoord else {
            return hachurePath(
                for: shape,
                in: rect,
                seed: seed,
                crossHatch: crossHatch,
                roughness: safeRoughness,
                spacing: safeSpacing
            ).cgPath()
        }
        let qr = Int((safeRoughness * 20).rounded())
        let qs: Int
        if let safeSpacing {
            let doubled = (safeSpacing * 2).rounded()
            qs = (doubled >= Double(Int32.min) && doubled <= Double(Int32.max)) ? Int(doubled) : -1
        } else {
            qs = -1
        }
        let key = "\(shape.rawValue)|\(Int(qw * 2))|\(Int(qh * 2))|\(crossHatch ? 1 : 0)|\(qr)|\(qs)|\(seed)" as NSString
        if let hit = SketchCGPathCache.shared.hachures.object(forKey: key), let first = hit.paths.first {
            return translated([first], origin: rect.origin).first ?? first
        }
        let localRect = CGRect(x: 0, y: 0, width: qw, height: qh)
        let built = hachurePath(
            for: shape,
            in: localRect,
            seed: seed,
            crossHatch: crossHatch,
            roughness: safeRoughness,
            spacing: safeSpacing
        ).cgPath()
        SketchCGPathCache.shared.hachures.setObject(CachedCGPathsEntry([built]), forKey: key, cost: 1024)
        return translated([built], origin: rect.origin).first ?? built
    }

    /// Generates a smooth hand-drawn connector curve + tip angle + hand-drawn two-stroke arrowhead.
    public static func connectorSketch(
        from start: CGPoint,
        to end: CGPoint,
        style: LeafspanCanvasConnectorStyle,
        seed: String,
        roughness: CGFloat = 1.0,
        arrowLength: CGFloat = 11.0
    ) -> (curve: LeafspanSketchPath, arrowhead: LeafspanSketchPath, tipAngle: CGFloat) {
        guard start.x.isFinite, start.y.isFinite,
              end.x.isFinite, end.y.isFinite else {
            return (LeafspanSketchPath(ops: []), LeafspanSketchPath(ops: []), 0)
        }
        var rng = SeededRNG(seed: "conn:" + seed)
        let dist = hypot(end.x - start.x, end.y - start.y)
        let r = roughness.isFinite ? max(0, min(2.0, roughness)) : 1.0
        let safeArrowLength = arrowLength.isFinite ? max(0, arrowLength) : 11.0
        guard dist.isFinite, dist > 2 else {
            return (
                LeafspanSketchPath(ops: [.move(p(start)), .line(p(end))]),
                LeafspanSketchPath(ops: []),
                0
            )
        }

        var ops: [LeafspanSketchOp] = []
        let tipAngle: CGFloat

        switch style {
        case .curved:
            let midY = (start.y + end.y) / 2
            let bow = max(0.3, min(2.2, dist * 0.008)) * r
            let c1 = CGPoint(x: start.x + rng.nextUnit() * bow * 2.2, y: midY + rng.nextUnit() * bow * 2.2)
            let c2 = CGPoint(x: end.x + rng.nextUnit() * bow * 2.2, y: midY + rng.nextUnit() * bow * 2.2)
            ops.append(.move(p(start)))
            ops.append(.cubicCurve(to: p(end), control1: p(c1), control2: p(c2)))
            let dx = end.x - c2.x
            let dy = end.y - c2.y
            tipAngle = (abs(dx) < 0.5 && abs(dy) < 0.5) ? atan2(end.y - start.y, end.x - start.x) : atan2(dy, dx)

        case .elbow:
            let midY = (start.y + end.y) * 0.5
            let pts = [start, CGPoint(x: start.x, y: midY), CGPoint(x: end.x, y: midY), end]
            ops.append(contentsOf: roundedPolylineOps(pts, cornerRadius: 10))
            let prev = pts[pts.count - 2]
            tipAngle = atan2(end.y - prev.y, end.x - prev.x)

        case .straight, .dashed:
            let maxOffset = max(0.4, min(2.0, dist * 0.009)) * r
            appendSketchLineOps(
                from: start,
                to: end,
                maxOffset: maxOffset,
                bowing: 0.9 * r,
                overshoot: 0,
                into: &ops,
                rng: &rng
            )
            tipAngle = atan2(end.y - start.y, end.x - start.x)
        }

        let wingAngle: CGFloat = .pi / 6.4
        let leftTip = CGPoint(
            x: end.x - safeArrowLength * cos(tipAngle - wingAngle),
            y: end.y - safeArrowLength * sin(tipAngle - wingAngle)
        )
        let rightTip = CGPoint(
            x: end.x - safeArrowLength * cos(tipAngle + wingAngle),
            y: end.y - safeArrowLength * sin(tipAngle + wingAngle)
        )
        var headOps: [LeafspanSketchOp] = []
        appendSketchLineOps(from: end, to: leftTip, maxOffset: 0.65 * r, bowing: 0.5 * r, overshoot: 0, into: &headOps, rng: &rng)
        appendSketchLineOps(from: end, to: rightTip, maxOffset: 0.65 * r, bowing: 0.5 * r, overshoot: 0, into: &headOps, rng: &rng)

        return (LeafspanSketchPath(ops: ops), LeafspanSketchPath(ops: headOps), tipAngle)
    }

    /// Builds a clean obstacle-avoiding or orthogonal connector path + arrowhead from pre-routed waypoints.
    public static func routedConnectorSketch(
        waypoints: [CGPoint],
        style: LeafspanCanvasConnectorStyle,
        seed: String,
        roughness: CGFloat = 1.0,
        arrowLength: CGFloat = 11.0
    ) -> (curve: LeafspanSketchPath, arrowhead: LeafspanSketchPath, tipAngle: CGFloat) {
        guard waypoints.count >= 2,
              waypoints.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
            return (LeafspanSketchPath(ops: []), LeafspanSketchPath(ops: []), 0)
        }
        if waypoints.count == 2 {
            return connectorSketch(
                from: waypoints[0],
                to: waypoints[1],
                style: style,
                seed: seed,
                roughness: roughness,
                arrowLength: arrowLength
            )
        }

        let cornerRadius: CGFloat = (style == .curved) ? 24 : 10
        let ops = roundedPolylineOps(waypoints, cornerRadius: cornerRadius)
        let end = waypoints[waypoints.count - 1]
        let prev = waypoints[waypoints.count - 2]
        let tipAngle = atan2(end.y - prev.y, end.x - prev.x)
        let spread: CGFloat = 0.44
        let safeArrowLength = arrowLength.isFinite ? max(0, arrowLength) : 11.0
        let leftTip = CGPoint(
            x: end.x - safeArrowLength * cos(tipAngle - spread),
            y: end.y - safeArrowLength * sin(tipAngle - spread)
        )
        let rightTip = CGPoint(
            x: end.x - safeArrowLength * cos(tipAngle + spread),
            y: end.y - safeArrowLength * sin(tipAngle + spread)
        )
        let arrowOps: [LeafspanSketchOp] = [
            .move(p(leftTip)),
            .line(p(end)),
            .line(p(rightTip)),
        ]
        return (LeafspanSketchPath(ops: ops), LeafspanSketchPath(ops: arrowOps), tipAngle)
    }

    private static func roundedPolylineOps(
        _ points: [CGPoint],
        cornerRadius: CGFloat
    ) -> [LeafspanSketchOp] {
        guard points.count >= 2 else { return [] }
        var ops: [LeafspanSketchOp] = [.move(p(points[0]))]
        guard points.count > 2 else {
            ops.append(.line(p(points[1])))
            return ops
        }
        for i in 1..<(points.count - 1) {
            let prev = points[i - 1]
            let curr = points[i]
            let next = points[i + 1]
            let v1 = CGPoint(x: curr.x - prev.x, y: curr.y - prev.y)
            let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
            let len1 = hypot(v1.x, v1.y)
            let len2 = hypot(v2.x, v2.y)
            if !len1.isFinite || !len2.isFinite || len1 < 1 || len2 < 1 {
                ops.append(.line(p(curr)))
                continue
            }
            let r = min(cornerRadius, len1 * 0.45, len2 * 0.45)
            let entry = CGPoint(x: curr.x - (v1.x / len1) * r, y: curr.y - (v1.y / len1) * r)
            let exit = CGPoint(x: curr.x + (v2.x / len2) * r, y: curr.y + (v2.y / len2) * r)
            ops.append(.line(p(entry)))
            ops.append(.quadCurve(to: p(exit), control: p(curr)))
        }
        ops.append(.line(p(points[points.count - 1])))
        return ops
    }

    // MARK: - Legacy Polyline APIs (Preserved for Cross-Platform Compatibility)

    /// Generates two overlapping organic hand-drawn strokes for a shape outline.
    public static func shapeStrokes(
        for shape: LeafspanCanvasNodeShape,
        in rect: CGRect,
        seed: String,
        roughness: CGFloat = 1.0
    ) -> [LeafspanSketchStroke] {
        guard rect.width > 4, rect.height > 4 else { return [] }
        var rng = SeededRNG(seed: seed)
        let amp = max(0.6, min(2.4, min(rect.width, rect.height) * 0.022)) * roughness

        switch shape {
        case .rectangle, .sticky, .text:
            let corner = min(shape == .sticky ? 10 : 8, min(rect.width, rect.height) * 0.22)
            let base = roundedRectPerimeter(rect: rect, cornerRadius: corner)
            return [
                wobblePolyline(base, closed: true, amplitude: amp, rng: &rng),
                wobblePolyline(base, closed: true, amplitude: amp * 0.72, rng: &rng),
            ]
        case .rounded:
            let corner = min(rect.width, rect.height) / 2
            let base = roundedRectPerimeter(rect: rect, cornerRadius: corner)
            return [
                wobblePolyline(base, closed: true, amplitude: amp * 0.9, rng: &rng),
                wobblePolyline(base, closed: true, amplitude: amp * 0.65, rng: &rng),
            ]
        case .diamond:
            let corners = [
                CGPoint(x: rect.midX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.midY),
                CGPoint(x: rect.midX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.midY),
            ]
            let base = subdividePolygon(corners, stepsPerEdge: 5)
            return [
                wobblePolyline(base, closed: true, amplitude: amp * 1.05, rng: &rng),
                wobblePolyline(base, closed: true, amplitude: amp * 0.7, rng: &rng),
            ]
        case .ellipse:
            return [
                sketchEllipse(in: rect, amplitude: amp * 1.15, rng: &rng),
                sketchEllipse(in: rect, amplitude: amp * 0.85, rng: &rng),
            ]
        case .parallelogram:
            let slant = min(22, rect.width * 0.16)
            let corners = [
                CGPoint(x: rect.minX + slant, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX - slant, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY),
            ]
            let base = subdividePolygon(corners, stepsPerEdge: 5)
            return [
                wobblePolyline(base, closed: true, amplitude: amp, rng: &rng),
                wobblePolyline(base, closed: true, amplitude: amp * 0.7, rng: &rng),
            ]
        case .hexagon:
            let notch = min(20, rect.width * 0.15)
            let corners = [
                CGPoint(x: rect.minX + notch, y: rect.minY),
                CGPoint(x: rect.maxX - notch, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.midY),
                CGPoint(x: rect.maxX - notch, y: rect.maxY),
                CGPoint(x: rect.minX + notch, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.midY),
            ]
            let base = subdividePolygon(corners, stepsPerEdge: 4)
            return [
                wobblePolyline(base, closed: true, amplitude: amp, rng: &rng),
                wobblePolyline(base, closed: true, amplitude: amp * 0.7, rng: &rng),
            ]
        case .database, .document, .subprocess:
            let corner = min(10, min(rect.width, rect.height) * 0.22)
            let base = roundedRectPerimeter(rect: rect, cornerRadius: corner)
            return [
                wobblePolyline(base, closed: true, amplitude: amp, rng: &rng),
                wobblePolyline(base, closed: true, amplitude: amp * 0.7, rng: &rng),
            ]
        }
    }

    /// Generates an organic hand-drawn stroke along a straight or curved connector.
    public static func connectorStroke(
        from start: CGPoint,
        to end: CGPoint,
        style: LeafspanCanvasConnectorStyle,
        seed: String,
        roughness: CGFloat = 1.0
    ) -> LeafspanSketchStroke {
        guard start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite else {
            return LeafspanSketchStroke(points: [], closed: false)
        }
        let safeRoughness = roughness.isFinite ? max(0, roughness) : 1.0
        var rng = SeededRNG(seed: "conn:" + seed)
        let dist = hypot(end.x - start.x, end.y - start.y)
        guard dist.isFinite, dist > 2 else {
            return LeafspanSketchStroke(points: [LeafspanSketchPoint(x: start.x, y: start.y), LeafspanSketchPoint(x: end.x, y: end.y)], closed: false)
        }
        let steps = max(6, min(20, Int(min(dist / 26, 20))))
        let amp = max(0.5, min(2.2, dist * 0.008)) * safeRoughness
        var pts: [LeafspanSketchPoint] = []
        pts.reserveCapacity(steps + 1)

        let midY = (start.y + end.y) / 2
        let c1 = CGPoint(x: start.x, y: midY)
        let c2 = CGPoint(x: end.x, y: midY)

        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let base: CGPoint
            switch style {
            case .curved:
                let u = 1 - t
                let x = u * u * u * start.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * end.x
                let y = u * u * u * start.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * end.y
                base = CGPoint(x: x, y: y)
            case .straight, .dashed, .elbow:
                base = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            }
            let edgeAttenuation = sin(t * .pi)
            let jitterX = rng.nextUnit() * amp * edgeAttenuation
            let jitterY = rng.nextUnit() * amp * edgeAttenuation
            pts.append(LeafspanSketchPoint(x: base.x + jitterX, y: base.y + jitterY))
        }
        return LeafspanSketchStroke(points: pts, closed: false)
    }

    // MARK: - RoughJS-Style Internal Curve Builders

    private static func p(_ pt: CGPoint) -> LeafspanSketchPoint {
        LeafspanSketchPoint(x: pt.x, y: pt.y)
    }

    internal static func appendSketchLineOps(
        from a: CGPoint,
        to b: CGPoint,
        maxOffset: CGFloat,
        bowing: CGFloat,
        overshoot: CGFloat,
        into ops: inout [LeafspanSketchOp],
        rng: inout SeededRNG
    ) {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 0.5 else { return }

        let lengthScale = min(1.0, len / 180.0)
        let effOffset = maxOffset * max(0.35, lengthScale)

        let ux = dx / len
        let uy = dy / len
        let nx = -uy
        let ny = ux

        let overA = overshoot * (0.3 + abs(rng.nextUnit()) * 0.7)
        let overB = overshoot * (0.3 + abs(rng.nextUnit()) * 0.7)

        let startPt = CGPoint(
            x: a.x - ux * overA + rng.nextUnit() * effOffset * 0.65,
            y: a.y - uy * overA + rng.nextUnit() * effOffset * 0.65
        )
        let endPt = CGPoint(
            x: b.x + ux * overB + rng.nextUnit() * effOffset * 0.65,
            y: b.y + uy * overB + rng.nextUnit() * effOffset * 0.65
        )

        let bowOffset = bowing * (rng.nextUnit() * 1.1) * effOffset * 1.6
        let midT = 0.5 + rng.nextUnit() * 0.08
        let c1 = CGPoint(
            x: a.x + dx * (midT * 0.52) + nx * bowOffset + rng.nextUnit() * effOffset * 0.5,
            y: a.y + dy * (midT * 0.52) + ny * bowOffset + rng.nextUnit() * effOffset * 0.5
        )
        let c2 = CGPoint(
            x: a.x + dx * (0.5 + (1 - midT) * 0.48) + nx * bowOffset + rng.nextUnit() * effOffset * 0.5,
            y: a.y + dy * (0.5 + (1 - midT) * 0.48) + ny * bowOffset + rng.nextUnit() * effOffset * 0.5
        )

        ops.append(.move(p(startPt)))
        ops.append(.cubicCurve(to: p(endPt), control1: p(c1), control2: p(c2)))
    }

    private static func sketchPolygonPass(
        _ corners: [CGPoint],
        maxOffset: CGFloat,
        bowing: CGFloat,
        overshoot: CGFloat,
        passIndex: Int,
        rng: inout SeededRNG
    ) -> LeafspanSketchPath {
        var ops: [LeafspanSketchOp] = []
        guard corners.count >= 2 else { return LeafspanSketchPath(ops: ops, passIndex: passIndex) }
        for i in 0..<corners.count {
            let a = corners[i]
            let b = corners[(i + 1) % corners.count]
            appendSketchLineOps(
                from: a,
                to: b,
                maxOffset: maxOffset,
                bowing: bowing,
                overshoot: overshoot,
                into: &ops,
                rng: &rng
            )
        }
        return LeafspanSketchPath(ops: ops, passIndex: passIndex)
    }

    private static func sketchRoundedRectPass(
        rect: CGRect,
        cornerRadius: CGFloat,
        maxOffset: CGFloat,
        bowing: CGFloat,
        passIndex: Int,
        rng: inout SeededRNG
    ) -> LeafspanSketchPath {
        let r = min(cornerRadius, min(rect.width, rect.height) / 2)
        if r < 2 {
            return sketchPolygonPass(
                [
                    CGPoint(x: rect.minX, y: rect.minY),
                    CGPoint(x: rect.maxX, y: rect.minY),
                    CGPoint(x: rect.maxX, y: rect.maxY),
                    CGPoint(x: rect.minX, y: rect.maxY),
                ],
                maxOffset: maxOffset,
                bowing: bowing,
                overshoot: maxOffset * 0.7,
                passIndex: passIndex,
                rng: &rng
            )
        }

        var ops: [LeafspanSketchOp] = []
        let topA = CGPoint(x: rect.minX + r, y: rect.minY)
        let topB = CGPoint(x: rect.maxX - r, y: rect.minY)
        let rightA = CGPoint(x: rect.maxX, y: rect.minY + r)
        let rightB = CGPoint(x: rect.maxX, y: rect.maxY - r)
        let botA = CGPoint(x: rect.maxX - r, y: rect.maxY)
        let botB = CGPoint(x: rect.minX + r, y: rect.maxY)
        let leftA = CGPoint(x: rect.minX, y: rect.maxY - r)
        let leftB = CGPoint(x: rect.minX, y: rect.minY + r)

        let cornerJitter = maxOffset * 0.45

        func addEdge(_ a: CGPoint, _ b: CGPoint) {
            guard hypot(b.x - a.x, b.y - a.y) > 1.5 else { return }
            appendSketchLineOps(from: a, to: b, maxOffset: maxOffset * 0.85, bowing: bowing, overshoot: 0.4, into: &ops, rng: &rng)
        }

        func addCornerArc(from start: CGPoint, to end: CGPoint, corner: CGPoint) {
            let s = CGPoint(x: start.x + rng.nextUnit() * cornerJitter, y: start.y + rng.nextUnit() * cornerJitter)
            let e = CGPoint(x: end.x + rng.nextUnit() * cornerJitter, y: end.y + rng.nextUnit() * cornerJitter)
            let c = CGPoint(x: corner.x + rng.nextUnit() * cornerJitter, y: corner.y + rng.nextUnit() * cornerJitter)
            ops.append(.move(p(s)))
            ops.append(.quadCurve(to: p(e), control: p(c)))
        }

        addEdge(topA, topB)
        addCornerArc(from: topB, to: rightA, corner: CGPoint(x: rect.maxX, y: rect.minY))
        addEdge(rightA, rightB)
        addCornerArc(from: rightB, to: botA, corner: CGPoint(x: rect.maxX, y: rect.maxY))
        addEdge(botA, botB)
        addCornerArc(from: botB, to: leftA, corner: CGPoint(x: rect.minX, y: rect.maxY))
        addEdge(leftA, leftB)
        addCornerArc(from: leftB, to: topA, corner: CGPoint(x: rect.minX, y: rect.minY))

        return LeafspanSketchPath(ops: ops, passIndex: passIndex)
    }

    private static func sketchSmoothEllipsePass(
        in rect: CGRect,
        maxOffset: CGFloat,
        passIndex: Int,
        rng: inout SeededRNG
    ) -> LeafspanSketchPath {
        let rx = rect.width / 2
        let ry = rect.height / 2
        let cx = rect.midX
        let cy = rect.midY
        let segments = 16
        let startAngle = rng.nextUnit() * 0.25
        let overlap: CGFloat = 0.22

        var ring: [CGPoint] = []
        ring.reserveCapacity(segments + 2)
        for i in 0...segments {
            let t = CGFloat(i) / CGFloat(segments)
            let angle = startAngle + t * (.pi * 2 + overlap)
            let radialScale = 1.0 + rng.nextUnit() * (maxOffset / max(24, min(rx, ry))) * 0.75
            ring.append(CGPoint(
                x: cx + cos(angle) * rx * radialScale + rng.nextUnit() * maxOffset * 0.4,
                y: cy + sin(angle) * ry * radialScale + rng.nextUnit() * maxOffset * 0.4
            ))
        }

        var ops: [LeafspanSketchOp] = []
        guard ring.count >= 3 else { return LeafspanSketchPath(ops: ops, passIndex: passIndex) }
        ops.append(.move(p(ring[0])))
        for i in 1..<(ring.count - 1) {
            let mid = CGPoint(x: (ring[i].x + ring[i + 1].x) / 2, y: (ring[i].y + ring[i + 1].y) / 2)
            ops.append(.quadCurve(to: p(mid), control: p(ring[i])))
        }
        if let last = ring.last {
            ops.append(.line(p(last)))
        }
        return LeafspanSketchPath(ops: ops, passIndex: passIndex)
    }

    private static func subdividePolygon(_ vertices: [CGPoint], stepsPerEdge: Int) -> [CGPoint] {
        guard vertices.count >= 2 else { return vertices }
        var out: [CGPoint] = []
        for i in 0..<vertices.count {
            let a = vertices[i]
            let b = vertices[(i + 1) % vertices.count]
            for s in 0..<stepsPerEdge {
                let t = CGFloat(s) / CGFloat(stepsPerEdge)
                out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return out
    }

    internal static func roundedRectPerimeter(rect: CGRect, cornerRadius: CGFloat) -> [CGPoint] {
        let r = min(cornerRadius, min(rect.width, rect.height) / 2)
        var pts: [CGPoint] = []
        let arcSteps = 4
        let edgeSteps = 4

        func addEdge(_ a: CGPoint, _ b: CGPoint) {
            for s in 0..<edgeSteps {
                let t = CGFloat(s) / CGFloat(edgeSteps)
                pts.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }

        func addArc(center: CGPoint, startAngle: CGFloat, endAngle: CGFloat) {
            for s in 0..<arcSteps {
                let t = CGFloat(s) / CGFloat(arcSteps)
                let angle = startAngle + (endAngle - startAngle) * t
                pts.append(CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r))
            }
        }

        addEdge(CGPoint(x: rect.minX + r, y: rect.minY), CGPoint(x: rect.maxX - r, y: rect.minY))
        addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), startAngle: -.pi / 2, endAngle: 0)
        addEdge(CGPoint(x: rect.maxX, y: rect.minY + r), CGPoint(x: rect.maxX, y: rect.maxY - r))
        addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), startAngle: 0, endAngle: .pi / 2)
        addEdge(CGPoint(x: rect.maxX - r, y: rect.maxY), CGPoint(x: rect.minX + r, y: rect.maxY))
        addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), startAngle: .pi / 2, endAngle: .pi)
        addEdge(CGPoint(x: rect.minX, y: rect.maxY - r), CGPoint(x: rect.minX, y: rect.minY + r))
        addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), startAngle: .pi, endAngle: 3 * .pi / 2)
        return pts
    }

    private static func wobblePolyline(
        _ base: [CGPoint],
        closed: Bool,
        amplitude: CGFloat,
        rng: inout SeededRNG
    ) -> LeafspanSketchStroke {
        let points = base.map { pt in
            LeafspanSketchPoint(
                x: pt.x + rng.nextUnit() * amplitude,
                y: pt.y + rng.nextUnit() * amplitude
            )
        }
        return LeafspanSketchStroke(points: points, closed: closed)
    }

    private static func sketchEllipse(
        in rect: CGRect,
        amplitude: CGFloat,
        rng: inout SeededRNG
    ) -> LeafspanSketchStroke {
        let steps = 28
        let rx = rect.width / 2
        let ry = rect.height / 2
        let cx = rect.midX
        let cy = rect.midY
        let startPhase = rng.nextUnit() * 0.25
        let overlap: CGFloat = 0.14
        var pts: [LeafspanSketchPoint] = []
        pts.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let angle = startPhase + t * (.pi * 2 + overlap)
            let wobbleX = rng.nextUnit() * amplitude
            let wobbleY = rng.nextUnit() * amplitude
            pts.append(LeafspanSketchPoint(
                x: cx + cos(angle) * rx + wobbleX,
                y: cy + sin(angle) * ry + wobbleY
            ))
        }
        return LeafspanSketchStroke(points: pts, closed: false)
    }
}
