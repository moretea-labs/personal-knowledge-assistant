import Foundation

public enum LeafspanRecognizedInkShapeKind: String, Codable, CaseIterable, Hashable, Sendable {
    case line
    case circle
    case ellipse
    case rectangle
    case triangle
}

public struct LeafspanSnappedInkShape: Equatable, Sendable {
    public let kind: LeafspanRecognizedInkShapeKind
    public let points: [LeafspanInkDocumentPoint]
    public let confidence: Double

    public init(
        kind: LeafspanRecognizedInkShapeKind,
        points: [LeafspanInkDocumentPoint],
        confidence: Double
    ) {
        self.kind = kind
        self.points = points
        self.confidence = min(1, max(0, confidence.isFinite ? confidence : 0))
    }
}

/// Pure geometric recognizer for PencilKit hold-to-snap freehand strokes.
/// Converts rough lines, circles, ellipses, triangles, and rectangles into clean polylines
/// while rejecting short taps, ambiguous scribbles, and non-finite coordinates.
public enum LeafspanInkShapeSnapper {
    public static let defaultHoldDurationSeconds: TimeInterval = 0.45
    public static let defaultStillnessTolerance: Double = 6.0
    public static let minimumStrokePointCount = 4
    public static let minimumLineLength: Double = 24.0
    public static let minimumClosedDimension: Double = 18.0

    public static func shouldTriggerHoldToSnap(
        holdDuration: TimeInterval,
        maxDriftDuringHold: Double,
        pointCount: Int,
        isPenOrHighlighter: Bool,
        isEnabled: Bool
    ) -> Bool {
        guard isEnabled, isPenOrHighlighter else { return false }
        guard pointCount >= minimumStrokePointCount else { return false }
        guard holdDuration.isFinite, holdDuration >= defaultHoldDurationSeconds else { return false }
        guard maxDriftDuringHold.isFinite, maxDriftDuringHold <= defaultStillnessTolerance else { return false }
        return true
    }

    public static func recognize(
        points rawPoints: [LeafspanInkDocumentPoint]
    ) -> LeafspanSnappedInkShape? {
        let points = sanitize(rawPoints)
        guard points.count >= minimumStrokePointCount else { return nil }

        let totalLength = polylineLength(points)
        guard totalLength >= minimumLineLength else { return nil }

        // 1. Straight line (checked before closed shapes so very flat strokes stay lines).
        if let line = recognizeLine(points: points, totalLength: totalLength) {
            return line
        }

        // 2. Closed shapes require endpoints reasonably close relative to bounding box diagonal.
        let bounds = boundingBox(points)
        let diagonal = hypot(bounds.width, bounds.height)
        guard bounds.width >= minimumClosedDimension,
              bounds.height >= minimumClosedDimension,
              diagonal >= minimumLineLength else {
            return nil
        }

        let startToEnd = distance(points.first!, points.last!)
        let closeThreshold = max(20.0, diagonal * 0.28)
        guard startToEnd <= closeThreshold else {
            return nil
        }

        // 3. Simplify closed loop for corner-based polygon checks.
        let simplified = simplifyClosed(points, epsilon: max(6.0, diagonal * 0.06))
        let ellipseCandidate = recognizeEllipseOrCircle(points: points, bounds: bounds)
        let polygonCandidate = recognizePolygon(corners: simplified, bounds: bounds)

        switch (ellipseCandidate, polygonCandidate) {
        case let (e?, p?):
            return e.confidence >= p.confidence ? e : p
        case let (e?, nil):
            return e
        case let (nil, p?):
            return p
        case (nil, nil):
            return nil
        }
    }

    // MARK: - Line

    private static func recognizeLine(
        points: [LeafspanInkDocumentPoint],
        totalLength: Double
    ) -> LeafspanSnappedInkShape? {
        guard let start = points.first, let end = points.last else { return nil }
        let chord = distance(start, end)
        guard chord >= minimumLineLength else { return nil }

        let straightness = chord / max(totalLength, 1e-6)
        guard straightness >= 0.88 else { return nil }

        var maxPerp = 0.0
        for p in points {
            let d = perpendicularDistance(point: p, lineStart: start, lineEnd: end)
            if d > maxPerp { maxPerp = d }
        }
        let maxRatio = maxPerp / chord
        guard maxRatio <= 0.12 else { return nil }

        // Snap near-horizontal or near-vertical lines within 8 degrees.
        var snappedEnd = end
        let dx = end.x - start.x
        let dy = end.y - start.y
        let angleDeg = abs(atan2(dy, dx) * 180.0 / .pi)
        if angleDeg <= 8.0 || angleDeg >= 172.0 {
            snappedEnd = LeafspanInkDocumentPoint(x: end.x, y: start.y)
        } else if abs(angleDeg - 90.0) <= 8.0 {
            snappedEnd = LeafspanInkDocumentPoint(x: start.x, y: end.y)
        }

        let confidence = min(1.0, max(0.0, 0.5 * straightness + 0.5 * (1.0 - maxRatio / 0.12)))
        return LeafspanSnappedInkShape(
            kind: .line,
            points: [start, snappedEnd],
            confidence: confidence
        )
    }

    // MARK: - Circle / Ellipse

    private static func recognizeEllipseOrCircle(
        points: [LeafspanInkDocumentPoint],
        bounds: Bounds
    ) -> LeafspanSnappedInkShape? {
        let cx = (bounds.minX + bounds.maxX) * 0.5
        let cy = (bounds.minY + bounds.maxY) * 0.5
        let rx = bounds.width * 0.5
        let ry = bounds.height * 0.5
        guard rx > 4, ry > 4 else { return nil }

        var totalError = 0.0
        var maxError = 0.0
        for p in points {
            let nx = (p.x - cx) / rx
            let ny = (p.y - cy) / ry
            let radial = hypot(nx, ny)
            let err = abs(radial - 1.0)
            totalError += err
            if err > maxError { maxError = err }
        }
        let meanError = totalError / Double(points.count)
        guard meanError <= 0.16, maxError <= 0.38 else { return nil }

        let aspect = min(rx, ry) / max(rx, ry)
        let isCircle = aspect >= 0.80
        let finalRx = isCircle ? (rx + ry) * 0.5 : rx
        let finalRy = isCircle ? (rx + ry) * 0.5 : ry
        let segments = 48
        var loop: [LeafspanInkDocumentPoint] = []
        loop.reserveCapacity(segments + 1)
        for i in 0...segments {
            let theta = (Double(i) / Double(segments)) * 2.0 * .pi
            loop.append(
                LeafspanInkDocumentPoint(
                    x: cx + cos(theta) * finalRx,
                    y: cy + sin(theta) * finalRy
                )
            )
        }
        let confidence = min(1.0, max(0.0, 1.0 - (meanError / 0.18)))
        return LeafspanSnappedInkShape(
            kind: isCircle ? .circle : .ellipse,
            points: loop,
            confidence: confidence
        )
    }

    // MARK: - Triangle / Rectangle

    private static func recognizePolygon(
        corners rawCorners: [LeafspanInkDocumentPoint],
        bounds: Bounds
    ) -> LeafspanSnappedInkShape? {
        var corners = rawCorners
        // Drop duplicate closing vertex if present.
        if corners.count >= 2, distance(corners.first!, corners.last!) < max(8.0, hypot(bounds.width, bounds.height) * 0.08) {
            corners.removeLast()
        }
        // Merge very short adjacent segments.
        let minEdge = max(10.0, hypot(bounds.width, bounds.height) * 0.10)
        corners = pruneCloseVertices(corners, minDistance: minEdge)

        if corners.count == 3 {
            let area = abs(signedPolygonArea(corners))
            let bboxArea = max(1.0, bounds.width * bounds.height)
            guard area / bboxArea >= 0.22 else { return nil }
            let closed = corners + [corners[0]]
            return LeafspanSnappedInkShape(kind: .triangle, points: closed, confidence: 0.82)
        }

        if corners.count == 4 {
            let orthoScore = orthogonalityScore(corners)
            guard orthoScore >= 0.62 else { return nil }
            let rectLoop: [LeafspanInkDocumentPoint] = [
                LeafspanInkDocumentPoint(x: bounds.minX, y: bounds.minY),
                LeafspanInkDocumentPoint(x: bounds.maxX, y: bounds.minY),
                LeafspanInkDocumentPoint(x: bounds.maxX, y: bounds.maxY),
                LeafspanInkDocumentPoint(x: bounds.minX, y: bounds.maxY),
                LeafspanInkDocumentPoint(x: bounds.minX, y: bounds.minY),
            ]
            let confidence = min(0.95, max(0.65, orthoScore))
            return LeafspanSnappedInkShape(kind: .rectangle, points: rectLoop, confidence: confidence)
        }

        return nil
    }

    // MARK: - Geometry Helpers

    private struct Bounds {
        var minX: Double
        var minY: Double
        var maxX: Double
        var maxY: Double
        var width: Double { max(0, maxX - minX) }
        var height: Double { max(0, maxY - minY) }
    }

    private static func sanitize(_ raw: [LeafspanInkDocumentPoint]) -> [LeafspanInkDocumentPoint] {
        var result: [LeafspanInkDocumentPoint] = []
        result.reserveCapacity(raw.count)
        for p in raw where p.x.isFinite && p.y.isFinite {
            if let last = result.last, distance(last, p) < 0.5 {
                continue
            }
            result.append(p)
        }
        return result
    }

    private static func distance(_ a: LeafspanInkDocumentPoint, _ b: LeafspanInkDocumentPoint) -> Double {
        hypot(b.x - a.x, b.y - a.y)
    }

    private static func polylineLength(_ pts: [LeafspanInkDocumentPoint]) -> Double {
        guard pts.count >= 2 else { return 0 }
        var sum = 0.0
        for i in 1..<pts.count {
            sum += distance(pts[i - 1], pts[i])
        }
        return sum
    }

    private static func boundingBox(_ pts: [LeafspanInkDocumentPoint]) -> Bounds {
        var minX = pts[0].x
        var maxX = pts[0].x
        var minY = pts[0].y
        var maxY = pts[0].y
        for p in pts.dropFirst() {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        return Bounds(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    private static func perpendicularDistance(
        point: LeafspanInkDocumentPoint,
        lineStart: LeafspanInkDocumentPoint,
        lineEnd: LeafspanInkDocumentPoint
    ) -> Double {
        let dx = lineEnd.x - lineStart.x
        let dy = lineEnd.y - lineStart.y
        let denom = hypot(dx, dy)
        guard denom > 1e-6 else { return distance(point, lineStart) }
        return abs(dy * point.x - dx * point.y + lineEnd.x * lineStart.y - lineEnd.y * lineStart.x) / denom
    }

    private static func simplifyClosed(
        _ points: [LeafspanInkDocumentPoint],
        epsilon: Double
    ) -> [LeafspanInkDocumentPoint] {
        guard points.count > 4 else { return points }
        var closed = points
        if distance(points.first!, points.last!) > 1e-3 {
            closed.append(points.first!)
        }
        return rdp(closed, epsilon: epsilon)
    }

    private static func rdp(
        _ points: [LeafspanInkDocumentPoint],
        epsilon: Double
    ) -> [LeafspanInkDocumentPoint] {
        guard points.count > 2 else { return points }
        var maxDist = 0.0
        var splitIndex = 0
        let first = points.first!
        let last = points.last!
        for i in 1..<(points.count - 1) {
            let d = perpendicularDistance(point: points[i], lineStart: first, lineEnd: last)
            if d > maxDist {
                maxDist = d
                splitIndex = i
            }
        }
        if maxDist > epsilon {
            let left = rdp(Array(points[0...splitIndex]), epsilon: epsilon)
            let right = rdp(Array(points[splitIndex..<points.count]), epsilon: epsilon)
            return Array(left.dropLast()) + right
        }
        return [first, last]
    }

    private static func pruneCloseVertices(
        _ corners: [LeafspanInkDocumentPoint],
        minDistance: Double
    ) -> [LeafspanInkDocumentPoint] {
        guard corners.count > 2 else { return corners }
        var out: [LeafspanInkDocumentPoint] = []
        for p in corners {
            if let last = out.last, distance(last, p) < minDistance {
                continue
            }
            out.append(p)
        }
        if out.count > 2, distance(out.first!, out.last!) < minDistance {
            out.removeLast()
        }
        return out
    }

    private static func signedPolygonArea(_ corners: [LeafspanInkDocumentPoint]) -> Double {
        guard corners.count >= 3 else { return 0 }
        var sum = 0.0
        for i in 0..<corners.count {
            let a = corners[i]
            let b = corners[(i + 1) % corners.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum * 0.5
    }

    private static func orthogonalityScore(_ corners: [LeafspanInkDocumentPoint]) -> Double {
        guard corners.count == 4 else { return 0 }
        var total = 0.0
        for i in 0..<4 {
            let prev = corners[(i + 3) % 4]
            let curr = corners[i]
            let next = corners[(i + 1) % 4]
            let v1x = prev.x - curr.x
            let v1y = prev.y - curr.y
            let v2x = next.x - curr.x
            let v2y = next.y - curr.y
            let len1 = hypot(v1x, v1y)
            let len2 = hypot(v2x, v2y)
            guard len1 > 1e-3, len2 > 1e-3 else { return 0 }
            let cosAngle = abs((v1x * v2x + v1y * v2y) / (len1 * len2))
            total += max(0.0, 1.0 - cosAngle)
        }
        return total / 4.0
    }
}
