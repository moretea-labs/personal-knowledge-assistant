import CoreGraphics
import Foundation

/// Deterministic FNV-1a 64-bit + SplitMix64 PRNG used across sketch outlines and hachure fills.
internal struct LeafspanSketchRNG {
    var state: UInt64

    init(seed: String) {
        var hash: UInt64 = 14695981039346656037
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        self.state = hash == 0 ? 0x9E3779B97F4A7C15 : hash
    }

    mutating func nextUnit() -> CGFloat {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z = z ^ (z >> 31)
        let normalized = Double(z & 0x1F_FFFF_FFFF_FFFF) / Double(0x1F_FFFF_FFFF_FFFF)
        return CGFloat(normalized * 2.0 - 1.0)
    }
}

/// Excalidraw-style hachure and cross-hatch clipping and stroke builder for canvas node shapes.
internal enum LeafspanSketchHachure {
    static func hachurePath(
        for shape: LeafspanCanvasNodeShape,
        in rect: CGRect,
        seed: String,
        crossHatch: Bool = false,
        roughness: CGFloat = 1.0,
        spacing: CGFloat? = nil
    ) -> LeafspanSketchPath {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite,
              rect.maxX - rect.minX > 10, rect.maxY - rect.minY > 10,
              rect.width > 10, rect.height > 10 else {
            return LeafspanSketchPath(ops: [])
        }
        var rng = LeafspanSketchRNG(seed: "hatch:" + seed)
        let r = roughness.isFinite ? max(0, min(2.0, roughness)) : 1.0
        let insetRect = rect.insetBy(dx: 2.5, dy: 2.5)
        guard insetRect.origin.x.isFinite, insetRect.origin.y.isFinite,
              insetRect.width.isFinite, insetRect.height.isFinite,
              insetRect.width > 0, insetRect.height > 0 else {
            return LeafspanSketchPath(ops: [])
        }
        let defaultStep = max(6.5, min(10.5, min(insetRect.width, insetRect.height) * 0.11))
        let step: CGFloat
        if let spacing {
            guard spacing.isFinite, spacing > 0 else {
                return LeafspanSketchPath(ops: [])
            }
            step = spacing
        } else {
            step = defaultStep
        }
        var ops: [LeafspanSketchOp] = []

        func appendHatchLines(angleDegrees: CGFloat) {
            let segments = clippedHatchSegments(for: shape, in: insetRect, angleDegrees: angleDegrees, step: step)
            for (index, seg) in segments.enumerated() {
                let isReverse = index % 2 == 1
                let a = isReverse ? seg.1 : seg.0
                let b = isReverse ? seg.0 : seg.1
                LeafspanSketchGeometry.appendSketchLineOps(
                    from: a,
                    to: b,
                    maxOffset: 0.75 * r,
                    bowing: 0.65 * r,
                    overshoot: 0,
                    into: &ops,
                    rng: &rng
                )
            }
        }

        appendHatchLines(angleDegrees: -41)
        if crossHatch {
            appendHatchLines(angleDegrees: 49)
        }
        return LeafspanSketchPath(ops: ops, passIndex: 0)
    }

    static func clippedHatchSegments(
        for shape: LeafspanCanvasNodeShape,
        in rect: CGRect,
        angleDegrees: CGFloat,
        step: CGFloat
    ) -> [(CGPoint, CGPoint)] {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite,
              rect.maxX - rect.minX > 0, rect.maxY - rect.minY > 0,
              rect.width > 0, rect.height > 0,
              angleDegrees.isFinite,
              step.isFinite, step > 0 else {
            return []
        }
        let normalizedAngle = angleDegrees.truncatingRemainder(dividingBy: 360.0)
        let theta = normalizedAngle * .pi / 180.0
        let dir = CGPoint(x: cos(theta), y: sin(theta))
        let normal = CGPoint(x: -dir.y, y: dir.x)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        guard center.x.isFinite, center.y.isFinite else { return [] }

        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
        ]
        var minProj: CGFloat = .greatestFiniteMagnitude
        var maxProj: CGFloat = -.greatestFiniteMagnitude
        for c in corners {
            let proj = (c.x - center.x) * normal.x + (c.y - center.y) * normal.y
            guard proj.isFinite else { return [] }
            minProj = min(minProj, proj)
            maxProj = max(maxProj, proj)
        }
        guard minProj.isFinite, maxProj.isFinite, maxProj > minProj else {
            return []
        }

        let polygon = hatchPolygon(for: shape, in: rect, corners: corners)
        let extent = hypot(rect.width, rect.height)
        guard extent.isFinite, extent > 0 else { return [] }
        let maxLines = 4096
        var out: [(CGPoint, CGPoint)] = []
        var offset = minProj + step * 0.65
        let upperBound = maxProj - step * 0.35
        guard offset.isFinite, upperBound.isFinite else { return [] }
        var iterations = 0
        while offset < upperBound, iterations < maxLines {
            iterations += 1
            let lineOrigin = CGPoint(x: center.x + normal.x * offset, y: center.y + normal.y * offset)
            if lineOrigin.x.isFinite, lineOrigin.y.isFinite {
                if let poly = polygon {
                    out.append(contentsOf: clipPolygonHatchLine(poly, origin: lineOrigin, dir: dir))
                } else if let seg = clipEllipseHatchLine(in: rect, center: center, origin: lineOrigin, dir: dir, extent: extent) {
                    out.append(seg)
                }
            }
            let nextOffset = offset + step
            guard nextOffset.isFinite, nextOffset > offset else { break }
            offset = nextOffset
        }
        return out
    }

    private static func hatchPolygon(
        for shape: LeafspanCanvasNodeShape,
        in rect: CGRect,
        corners: [CGPoint]
    ) -> [CGPoint]? {
        switch shape {
        case .diamond:
            return [
                CGPoint(x: rect.midX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.midY),
                CGPoint(x: rect.midX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.midY),
            ]
        case .rectangle, .sticky, .text, .database, .document, .subprocess:
            return corners
        case .rounded:
            let r = min(rect.width, rect.height) / 2
            return LeafspanSketchGeometry.roundedRectPerimeter(rect: rect, cornerRadius: r)
        case .ellipse:
            return nil
        case .parallelogram:
            let slant = min(22, rect.width * 0.16)
            return [
                CGPoint(x: rect.minX + slant, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX - slant, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY),
            ]
        case .hexagon:
            let notch = min(20, rect.width * 0.15)
            return [
                CGPoint(x: rect.minX + notch, y: rect.minY),
                CGPoint(x: rect.maxX - notch, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.midY),
                CGPoint(x: rect.maxX - notch, y: rect.maxY),
                CGPoint(x: rect.minX + notch, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.midY),
            ]
        }
    }

    private static func clipPolygonHatchLine(
        _ poly: [CGPoint],
        origin lineOrigin: CGPoint,
        dir: CGPoint
    ) -> [(CGPoint, CGPoint)] {
        var ts: [CGFloat] = []
        for i in 0..<poly.count {
            let a = poly[i]
            let b = poly[(i + 1) % poly.count]
            let ex = b.x - a.x
            let ey = b.y - a.y
            let denom = dir.x * ey - dir.y * ex
            if abs(denom) < 1e-6 { continue }
            let qx = a.x - lineOrigin.x
            let qy = a.y - lineOrigin.y
            let t = (qx * ey - qy * ex) / denom
            let u = (qx * dir.y - qy * dir.x) / denom
            if t.isFinite && u.isFinite && u >= 0 && u <= 1 {
                ts.append(t)
            }
        }
        ts.sort()
        var out: [(CGPoint, CGPoint)] = []
        var idx = 0
        while idx + 1 < ts.count {
            let t0 = ts[idx]
            let t1 = ts[idx + 1]
            if t1 - t0 > 3 {
                let p0 = CGPoint(x: lineOrigin.x + dir.x * t0, y: lineOrigin.y + dir.y * t0)
                let p1 = CGPoint(x: lineOrigin.x + dir.x * t1, y: lineOrigin.y + dir.y * t1)
                if p0.x.isFinite && p0.y.isFinite && p1.x.isFinite && p1.y.isFinite {
                    out.append((p0, p1))
                }
            }
            idx += 2
        }
        return out
    }

    private static func clipEllipseHatchLine(
        in rect: CGRect,
        center: CGPoint,
        origin lineOrigin: CGPoint,
        dir: CGPoint,
        extent: CGFloat
    ) -> (CGPoint, CGPoint)? {
        let rx = max(1, rect.width / 2)
        let ry = max(1, rect.height / 2)
        guard rx.isFinite, ry.isFinite else { return nil }
        let ox = (lineOrigin.x - center.x) / rx
        let oy = (lineOrigin.y - center.y) / ry
        let dx = dir.x / rx
        let dy = dir.y / ry
        let A = dx * dx + dy * dy
        let B = 2 * (ox * dx + oy * dy)
        let C = ox * ox + oy * oy - 1
        let disc = B * B - 4 * A * C
        guard A.isFinite, B.isFinite, C.isFinite, disc.isFinite, disc > 0, A > 1e-8 else { return nil }
        let sqrtD = sqrt(disc)
        let t0 = (-B - sqrtD) / (2 * A)
        let t1 = (-B + sqrtD) / (2 * A)
        guard t0.isFinite, t1.isFinite, t1 - t0 > 3 else { return nil }
        let p0 = CGPoint(x: lineOrigin.x + dir.x * max(-extent, t0), y: lineOrigin.y + dir.y * max(-extent, t0))
        let p1 = CGPoint(x: lineOrigin.x + dir.x * min(extent, t1), y: lineOrigin.y + dir.y * min(extent, t1))
        guard p0.x.isFinite, p0.y.isFinite, p1.x.isFinite, p1.y.isFinite else { return nil }
        return (p0, p1)
    }
}
