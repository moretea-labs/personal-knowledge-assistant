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
        guard rect.width > 10, rect.height > 10 else {
            return LeafspanSketchPath(ops: [])
        }
        var rng = LeafspanSketchRNG(seed: "hatch:" + seed)
        let r = max(0, min(2.0, roughness))
        let insetRect = rect.insetBy(dx: 2.5, dy: 2.5)
        let step = spacing ?? max(6.5, min(10.5, min(insetRect.width, insetRect.height) * 0.11))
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
        let theta = angleDegrees * .pi / 180.0
        let dir = CGPoint(x: cos(theta), y: sin(theta))
        let normal = CGPoint(x: -dir.y, y: dir.x)
        let center = CGPoint(x: rect.midX, y: rect.midY)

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
            minProj = min(minProj, proj)
            maxProj = max(maxProj, proj)
        }

        let polygon = hatchPolygon(for: shape, in: rect, corners: corners)
        let extent = hypot(rect.width, rect.height)
        var out: [(CGPoint, CGPoint)] = []
        var offset = minProj + step * 0.65
        while offset < maxProj - step * 0.35 {
            let lineOrigin = CGPoint(x: center.x + normal.x * offset, y: center.y + normal.y * offset)
            if let poly = polygon {
                out.append(contentsOf: clipPolygonHatchLine(poly, origin: lineOrigin, dir: dir))
            } else if let seg = clipEllipseHatchLine(in: rect, center: center, origin: lineOrigin, dir: dir, extent: extent) {
                out.append(seg)
            }
            offset += step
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
            if u >= 0 && u <= 1 {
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
                out.append((
                    CGPoint(x: lineOrigin.x + dir.x * t0, y: lineOrigin.y + dir.y * t0),
                    CGPoint(x: lineOrigin.x + dir.x * t1, y: lineOrigin.y + dir.y * t1)
                ))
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
        let ox = (lineOrigin.x - center.x) / rx
        let oy = (lineOrigin.y - center.y) / ry
        let dx = dir.x / rx
        let dy = dir.y / ry
        let A = dx * dx + dy * dy
        let B = 2 * (ox * dx + oy * dy)
        let C = ox * ox + oy * oy - 1
        let disc = B * B - 4 * A * C
        guard disc > 0, A > 1e-8 else { return nil }
        let sqrtD = sqrt(disc)
        let t0 = (-B - sqrtD) / (2 * A)
        let t1 = (-B + sqrtD) / (2 * A)
        guard t1 - t0 > 3 else { return nil }
        return (
            CGPoint(x: lineOrigin.x + dir.x * max(-extent, t0), y: lineOrigin.y + dir.y * max(-extent, t0)),
            CGPoint(x: lineOrigin.x + dir.x * min(extent, t1), y: lineOrigin.y + dir.y * min(extent, t1))
        )
    }
}
