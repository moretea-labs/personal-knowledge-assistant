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

/// Deterministic Excalidraw-inspired hand-drawn geometry generator.
/// Uses FNV-1a 64-bit hashing + SplitMix64 PRNG seeded by stable entity IDs
/// so hand-drawn wobble stays 100% stable across drags, zooms, and platforms.
public enum LeafspanSketchGeometry {
    private struct SeededRNG {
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
        var rng = SeededRNG(seed: "conn:" + seed)
        let dist = hypot(end.x - start.x, end.y - start.y)
        guard dist > 2 else {
            return LeafspanSketchStroke(points: [LeafspanSketchPoint(x: start.x, y: start.y), LeafspanSketchPoint(x: end.x, y: end.y)], closed: false)
        }
        let steps = max(6, min(20, Int(dist / 26)))
        let amp = max(0.5, min(2.2, dist * 0.008)) * roughness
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
            case .straight, .dashed:
                base = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            }
            let edgeAttenuation = sin(t * .pi)
            let jitterX = rng.nextUnit() * amp * edgeAttenuation
            let jitterY = rng.nextUnit() * amp * edgeAttenuation
            pts.append(LeafspanSketchPoint(x: base.x + jitterX, y: base.y + jitterY))
        }
        return LeafspanSketchStroke(points: pts, closed: false)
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

    private static func roundedRectPerimeter(rect: CGRect, cornerRadius: CGFloat) -> [CGPoint] {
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
