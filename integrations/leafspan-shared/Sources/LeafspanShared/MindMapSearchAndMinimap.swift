import CoreGraphics
import Foundation

public enum LeafspanMindMapSearch {
    /// Returns matching node IDs in document order using case- and diacritic-insensitive matching.
    public static func matchingNodeIDs(
        in nodes: [LeafspanMindMapNode],
        query: String
    ) -> [Int] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return nodes.compactMap { node in
            if node.title.range(
                of: trimmed,
                options: [.caseInsensitive, .diacriticInsensitive]
            ) != nil {
                return node.id
            }
            return nil
        }
    }

    /// Computes the next match index with wrap-around when stepping forward or backward.
    public static func nextMatchIndex(
        current: Int?,
        count: Int,
        forward: Bool
    ) -> Int? {
        guard count > 0 else { return nil }
        guard let current, current >= 0, current < count else {
            return forward ? 0 : (count - 1)
        }
        if forward {
            return (current + 1) % count
        }
        return (current - 1 + count) % count
    }

    /// Returns all ancestor node IDs of `nodeID` so collapsed branches can be expanded to reveal a match.
    public static func ancestorIDs(
        of nodeID: Int,
        in nodes: [LeafspanMindMapNode]
    ) -> Set<Int> {
        let parentByID = LeafspanMindMapProjection.parentByID(in: nodes)
        var ancestors: Set<Int> = []
        var cursor = parentByID[nodeID]
        while let parent = cursor {
            if !ancestors.insert(parent).inserted {
                break
            }
            cursor = parentByID[parent]
        }
        return ancestors
    }
}

public enum LeafspanMindMapMinimapGeometry {
    public struct Transform: Equatable, Sendable {
        public let scale: CGFloat
        public let originOffset: CGPoint
        public let mapSize: CGSize
        public let minimapSize: CGSize
        public let padding: CGFloat

        public init(
            scale: CGFloat,
            originOffset: CGPoint,
            mapSize: CGSize,
            minimapSize: CGSize,
            padding: CGFloat
        ) {
            self.scale = scale
            self.originOffset = originOffset
            self.mapSize = mapSize
            self.minimapSize = minimapSize
            self.padding = padding
        }
    }

    public static func transform(
        mapSize: CGSize,
        minimapSize: CGSize,
        padding: CGFloat = 8
    ) -> Transform? {
        let safePadding = padding.isFinite ? max(0, padding) : 8
        let usableWidth = minimapSize.width - safePadding * 2
        let usableHeight = minimapSize.height - safePadding * 2
        guard mapSize.width > 0, mapSize.height > 0,
              usableWidth > 0, usableHeight > 0,
              mapSize.width.isFinite, mapSize.height.isFinite,
              minimapSize.width.isFinite, minimapSize.height.isFinite else {
            return nil
        }

        let scale = min(usableWidth / mapSize.width, usableHeight / mapSize.height)
        guard scale.isFinite, scale > 0 else { return nil }

        let drawnWidth = mapSize.width * scale
        let drawnHeight = mapSize.height * scale
        let originOffset = CGPoint(
            x: (minimapSize.width - drawnWidth) / 2,
            y: (minimapSize.height - drawnHeight) / 2
        )
        return Transform(
            scale: scale,
            originOffset: originOffset,
            mapSize: mapSize,
            minimapSize: minimapSize,
            padding: safePadding
        )
    }

    public static func minimapPoint(
        for mapPoint: CGPoint,
        using transform: Transform
    ) -> CGPoint {
        CGPoint(
            x: transform.originOffset.x + mapPoint.x * transform.scale,
            y: transform.originOffset.y + mapPoint.y * transform.scale
        )
    }

    public static func minimapRect(
        for mapRect: CGRect,
        using transform: Transform
    ) -> CGRect {
        let origin = minimapPoint(for: mapRect.origin, using: transform)
        return CGRect(
            x: origin.x,
            y: origin.y,
            width: max(2, mapRect.width * transform.scale),
            height: max(2, mapRect.height * transform.scale)
        )
    }

    public static func mapPoint(
        fromMinimapPoint point: CGPoint,
        using transform: Transform
    ) -> CGPoint? {
        guard transform.scale > 0, transform.scale.isFinite,
              point.x.isFinite, point.y.isFinite else {
            return nil
        }
        let rawX = (point.x - transform.originOffset.x) / transform.scale
        let rawY = (point.y - transform.originOffset.y) / transform.scale
        guard rawX.isFinite, rawY.isFinite else { return nil }
        return CGPoint(
            x: min(max(0, rawX), transform.mapSize.width),
            y: min(max(0, rawY), transform.mapSize.height)
        )
    }

    public static func offsetCentering(
        minimapPoint point: CGPoint,
        using transform: Transform,
        zoom: CGFloat
    ) -> CGSize? {
        guard let target = mapPoint(fromMinimapPoint: point, using: transform),
              zoom > 0, zoom.isFinite else {
            return nil
        }
        return LeafspanMindMapViewportGeometry.centeredOffset(
            for: target,
            mapSize: transform.mapSize,
            zoom: zoom
        )
    }
}
