import CoreGraphics
import Foundation

public struct LeafspanMindMapPlacementGeometry: Equatable, Sendable {
    public let id: Int
    public let parentID: Int?
    public let center: CGPoint
    public let size: CGSize

    public init(id: Int, parentID: Int?, center: CGPoint, size: CGSize) {
        self.id = id
        self.parentID = parentID
        self.center = center
        self.size = size
    }
}

public struct LeafspanMindMapLayoutGeometry: Equatable, Sendable {
    public let placements: [LeafspanMindMapPlacementGeometry]
    public let size: CGSize

    public init(
        placements: [LeafspanMindMapPlacementGeometry],
        size: CGSize
    ) {
        self.placements = placements
        self.size = size
    }
}

public enum LeafspanMindMapTreeLayout {
    public static func layout(
        nodes: [LeafspanMindMapNode],
        nodeSizes: [Int: CGSize],
        margin: CGFloat,
        columnStride: CGFloat,
        siblingGap: CGFloat,
        rootGap: CGFloat,
        minimumSize: CGSize = CGSize(width: 560, height: 320)
    ) -> LeafspanMindMapLayoutGeometry {
        let safeMinSize = CGSize(
            width: minimumSize.width.isFinite ? max(0, minimumSize.width) : 560,
            height: minimumSize.height.isFinite ? max(0, minimumSize.height) : 320
        )
        guard !nodes.isEmpty,
              margin.isFinite, columnStride.isFinite,
              siblingGap.isFinite, rootGap.isFinite else {
            return .init(placements: [], size: safeMinSize)
        }
        let margin = max(0, margin)
        let columnStride = max(0, columnStride)
        let siblingGap = max(0, siblingGap)
        let rootGap = max(0, rootGap)

        let parentByID = LeafspanMindMapProjection.parentByID(in: nodes)
        let childrenByID = LeafspanMindMapProjection.childrenByID(in: nodes)
        let nodeByID = Dictionary(
            nodes.map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        let subtreeHeights = computeSubtreeHeights(
            nodes: nodes,
            childrenByID: childrenByID,
            nodeSizes: nodeSizes,
            siblingGap: siblingGap
        )

        let roots = nodes.filter { parentByID[$0.id] == nil }
        var placements: [LeafspanMindMapPlacementGeometry] = []
        placements.reserveCapacity(nodes.count)
        var pending: [(id: Int, top: CGFloat)] = []
        var top = margin

        for root in roots {
            pending.append((id: root.id, top: top))
            top += (subtreeHeights[root.id] ?? sanitizedNodeSize(for: root.id, in: nodeSizes).height) + rootGap
        }
        pending.reverse()

        while let frame = pending.popLast() {
            guard let node = nodeByID[frame.id] else { continue }
            let children = childrenByID[node.id] ?? []
            let ownSize = sanitizedNodeSize(for: node.id, in: nodeSizes)
            let height = subtreeHeights[node.id] ?? ownSize.height
            let childrenHeight = children.reduce(CGFloat.zero) {
                $0 + (subtreeHeights[$1] ?? 0)
            } + siblingGap * CGFloat(max(0, children.count - 1))

            var childTop = frame.top + max(0, (height - childrenHeight) / 2)
            var childFrames: [(id: Int, top: CGFloat)] = []
            childFrames.reserveCapacity(children.count)
            for child in children {
                childFrames.append((id: child, top: childTop))
                childTop += (subtreeHeights[child] ?? 0) + siblingGap
            }
            for childFrame in childFrames.reversed() {
                pending.append(childFrame)
            }

            placements.append(
                .init(
                    id: node.id,
                    parentID: parentByID[node.id],
                    center: CGPoint(
                        x: margin
                            + CGFloat(max(0, node.depth)) * columnStride
                            + ownSize.width / 2,
                        y: frame.top + height / 2
                    ),
                    size: ownSize
                )
            )
        }

        let maxX = placements.map {
            $0.center.x + $0.size.width / 2
        }.max() ?? safeMinSize.width
        let maxY = placements.map {
            $0.center.y + $0.size.height / 2
        }.max() ?? safeMinSize.height

        let resolvedWidth = max(safeMinSize.width, maxX + margin)
        let resolvedHeight = max(safeMinSize.height, maxY + margin)
        return .init(
            placements: placements,
            size: CGSize(
                width: resolvedWidth.isFinite ? resolvedWidth : safeMinSize.width,
                height: resolvedHeight.isFinite ? resolvedHeight : safeMinSize.height
            )
        )
    }

    private static func sanitizedNodeSize(for nodeID: Int, in nodeSizes: [Int: CGSize]) -> CGSize {
        guard let raw = nodeSizes[nodeID] else { return .zero }
        return CGSize(
            width: raw.width.isFinite ? max(0, raw.width) : 0,
            height: raw.height.isFinite ? max(0, raw.height) : 0
        )
    }

    private static func computeSubtreeHeights(
        nodes: [LeafspanMindMapNode],
        childrenByID: [Int: [Int]],
        nodeSizes: [Int: CGSize],
        siblingGap: CGFloat
    ) -> [Int: CGFloat] {
        var subtreeHeights: [Int: CGFloat] = [:]
        subtreeHeights.reserveCapacity(nodes.count)
        for node in nodes.reversed() {
            let children = childrenByID[node.id] ?? []
            let childrenHeight = children.reduce(CGFloat.zero) {
                $0 + (subtreeHeights[$1] ?? 0)
            } + siblingGap * CGFloat(max(0, children.count - 1))
            subtreeHeights[node.id] = max(
                sanitizedNodeSize(for: node.id, in: nodeSizes).height,
                childrenHeight
            )
        }
        return subtreeHeights
    }
}

public enum LeafspanMindMapViewportGeometry {
    public static let minimumInitialZoom: CGFloat = 0.68

    public static func initialInset(for dimension: CGFloat) -> CGFloat {
        guard dimension.isFinite else { return 12 }
        return min(24, max(12, dimension * 0.04))
    }

    public static func visibleRect(
        mapSize: CGSize,
        viewport: CGSize,
        offset: CGSize,
        zoom: CGFloat,
        overscan: CGFloat = 320
    ) -> CGRect? {
        guard mapSize.width > 0, mapSize.height > 0,
              viewport.width > 0, viewport.height > 0,
              mapSize.width.isFinite, mapSize.height.isFinite,
              viewport.width.isFinite, viewport.height.isFinite,
              offset.width.isFinite, offset.height.isFinite,
              zoom > 0, zoom.isFinite else {
            return nil
        }

        let margin = (overscan.isFinite ? max(0, overscan) : 0) / zoom
        let rect = CGRect(
            x: mapSize.width / 2
                + (-viewport.width / 2 - offset.width) / zoom - margin,
            y: mapSize.height / 2
                + (-viewport.height / 2 - offset.height) / zoom - margin,
            width: viewport.width / zoom + margin * 2,
            height: viewport.height / zoom + margin * 2
        )
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite else {
            return nil
        }
        return rect
    }

    public static func mapPoint(
        fromScreenPoint point: CGPoint,
        mapSize: CGSize,
        viewport: CGSize,
        offset: CGSize,
        zoom: CGFloat
    ) -> CGPoint? {
        guard mapSize.width > 0, mapSize.height > 0,
              viewport.width > 0, viewport.height > 0,
              mapSize.width.isFinite, mapSize.height.isFinite,
              viewport.width.isFinite, viewport.height.isFinite,
              offset.width.isFinite, offset.height.isFinite,
              point.x.isFinite, point.y.isFinite,
              zoom > 0, zoom.isFinite else {
            return nil
        }
        let mapped = CGPoint(
            x: mapSize.width / 2
                + (point.x - viewport.width / 2 - offset.width) / zoom,
            y: mapSize.height / 2
                + (point.y - viewport.height / 2 - offset.height) / zoom
        )
        guard mapped.x.isFinite, mapped.y.isFinite else {
            return nil
        }
        return mapped
    }

    public static func connectorIntersectsViewport(
        start: CGPoint,
        end: CGPoint,
        control1: CGPoint,
        control2: CGPoint,
        viewport: CGRect,
        lineWidth: CGFloat
    ) -> Bool {
        guard viewport.width > 0, viewport.height > 0,
              viewport.minX.isFinite, viewport.minY.isFinite,
              viewport.maxX.isFinite, viewport.maxY.isFinite,
              start.x.isFinite, start.y.isFinite,
              end.x.isFinite, end.y.isFinite,
              control1.x.isFinite, control1.y.isFinite,
              control2.x.isFinite, control2.y.isFinite else {
            return true
        }

        let minX = min(min(start.x, end.x), min(control1.x, control2.x))
        let maxX = max(max(start.x, end.x), max(control1.x, control2.x))
        let minY = min(min(start.y, end.y), min(control1.y, control2.y))
        let maxY = max(max(start.y, end.y), max(control1.y, control2.y))
        let margin = (lineWidth.isFinite ? max(0, lineWidth) : 0) / 2
        let spanWidth = maxX - minX
        let spanHeight = maxY - minY
        guard spanWidth.isFinite, spanHeight.isFinite else {
            return true
        }
        let bounds = CGRect(
            x: minX,
            y: minY,
            width: spanWidth,
            height: spanHeight
        ).insetBy(dx: -margin, dy: -margin)
        guard bounds.minX.isFinite, bounds.minY.isFinite,
              bounds.maxX.isFinite, bounds.maxY.isFinite else {
            return true
        }
        return bounds.intersects(viewport)
    }

    public static func fittingViewport(
        placements: [LeafspanMindMapPlacementGeometry],
        mapSize: CGSize,
        viewport: CGSize
    ) -> (zoom: CGFloat, offset: CGSize)? {
        guard !placements.isEmpty,
              mapSize.width > 0, mapSize.height > 0,
              viewport.width > 36, viewport.height > 36,
              mapSize.width.isFinite, mapSize.height.isFinite,
              viewport.width.isFinite, viewport.height.isFinite,
              placements.allSatisfy({
                  $0.center.x.isFinite && $0.center.y.isFinite
                      && $0.size.width.isFinite && $0.size.width > 0
                      && $0.size.height.isFinite && $0.size.height > 0
              }) else {
            return nil
        }

        let contentBounds = placements.reduce(CGRect.null) {
            bounds, placement in
            bounds.union(
                CGRect(
                    x: placement.center.x - placement.size.width / 2,
                    y: placement.center.y - placement.size.height / 2,
                    width: placement.size.width,
                    height: placement.size.height
                )
            )
        }
        guard !contentBounds.isNull,
              contentBounds.minX.isFinite, contentBounds.maxX.isFinite,
              contentBounds.minY.isFinite, contentBounds.maxY.isFinite,
              contentBounds.width > 0, contentBounds.height > 0 else {
            return nil
        }

        let zoom = min(
            1.25,
            max(
                0.0001,
                min(
                    (viewport.width - 36) / contentBounds.width,
                    (viewport.height - 36) / contentBounds.height
                )
            )
        )
        let center = CGPoint(x: contentBounds.midX, y: contentBounds.midY)
        return (
            zoom,
            centeredOffset(for: center, mapSize: mapSize, zoom: zoom)
        )
    }

    public static func initialRootViewport(
        root: LeafspanMindMapPlacementGeometry,
        visiblePlacements: [LeafspanMindMapPlacementGeometry],
        mapSize: CGSize,
        viewport: CGSize
    ) -> (zoom: CGFloat, offset: CGSize) {
        guard mapSize.width > 0, mapSize.height > 0,
              viewport.width > 0, viewport.height > 0,
              mapSize.width.isFinite, mapSize.height.isFinite,
              viewport.width.isFinite, viewport.height.isFinite,
              root.center.x.isFinite, root.center.y.isFinite,
              root.size.width.isFinite, root.size.width > 0,
              root.size.height.isFinite, root.size.height > 0,
              visiblePlacements.allSatisfy({
                  $0.center.x.isFinite && $0.center.y.isFinite
                      && $0.size.width.isFinite && $0.size.width > 0
                      && $0.size.height.isFinite && $0.size.height > 0
              }) else {
            return (1, .zero)
        }

        let rootBounds = CGRect(
            x: root.center.x - root.size.width / 2,
            y: root.center.y - root.size.height / 2,
            width: root.size.width,
            height: root.size.height
        )
        let contentBounds = visiblePlacements.reduce(rootBounds) {
            bounds, placement in
            bounds.union(
                CGRect(
                    x: placement.center.x - placement.size.width / 2,
                    y: placement.center.y - placement.size.height / 2,
                    width: placement.size.width,
                    height: placement.size.height
                )
            )
        }
        guard contentBounds.minX.isFinite, contentBounds.maxX.isFinite,
              contentBounds.minY.isFinite, contentBounds.maxY.isFinite else {
            return (1, .zero)
        }

        let contentWidth = max(1, contentBounds.width)
        let contentHeight = max(1, contentBounds.height)
        let horizontalInset = initialInset(for: viewport.width)
        let verticalInset = initialInset(for: viewport.height)
        let availableWidth = max(1, viewport.width - horizontalInset * 2)
        let availableHeight = max(1, viewport.height - verticalInset * 2)
        let fitZoom = min(
            1,
            max(
                0.0001,
                min(
                    availableWidth / contentWidth,
                    availableHeight / contentHeight
                )
            )
        )

        let minimumRootX = horizontalInset
            + (root.center.x - contentBounds.minX) * fitZoom
        let maximumRootX = viewport.width - horizontalInset
            - (contentBounds.maxX - root.center.x) * fitZoom
        let preferredRootX = viewport.width * 0.32
        let rootScreenX = min(
            max(preferredRootX, minimumRootX),
            max(minimumRootX, maximumRootX)
        )

        let minimumRootY = verticalInset
            + (root.center.y - contentBounds.minY) * fitZoom
        let maximumRootY = viewport.height - verticalInset
            - (contentBounds.maxY - root.center.y) * fitZoom
        let preferredRootY = viewport.height / 2
        let rootScreenY = min(
            max(preferredRootY, minimumRootY),
            max(minimumRootY, maximumRootY)
        )

        let offset = CGSize(
            width: rootScreenX - viewport.width / 2
                - (root.center.x - mapSize.width / 2) * fitZoom,
            height: rootScreenY - viewport.height / 2
                - (root.center.y - mapSize.height / 2) * fitZoom
        )
        guard offset.width.isFinite, offset.height.isFinite else {
            return (1, .zero)
        }
        return (fitZoom, offset)
    }

    public static func isAtInitialRootViewport(
        root: LeafspanMindMapPlacementGeometry,
        visiblePlacements: [LeafspanMindMapPlacementGeometry],
        mapSize: CGSize,
        viewport: CGSize,
        zoom: CGFloat,
        offset: CGSize
    ) -> Bool {
        guard viewport.width.isFinite, viewport.height.isFinite,
              zoom > 0, zoom.isFinite,
              offset.width.isFinite, offset.height.isFinite else {
            return false
        }
        guard viewport.width > 0, viewport.height > 0 else {
            return abs(zoom - 1) < 0.001
                && abs(offset.width) < 0.5
                && abs(offset.height) < 0.5
        }

        let initial = initialRootViewport(
            root: root,
            visiblePlacements: visiblePlacements,
            mapSize: mapSize,
            viewport: viewport
        )
        return abs(zoom - initial.zoom) < 0.001
            && abs(offset.width - initial.offset.width) < 0.5
            && abs(offset.height - initial.offset.height) < 0.5
    }

    public static func centeredOffset(
        for node: CGPoint,
        mapSize: CGSize,
        zoom: CGFloat
    ) -> CGSize {
        guard node.x.isFinite, node.y.isFinite,
              mapSize.width.isFinite, mapSize.height.isFinite,
              zoom.isFinite, zoom > 0 else {
            return .zero
        }
        let result = CGSize(
            width: (mapSize.width / 2 - node.x) * zoom,
            height: (mapSize.height / 2 - node.y) * zoom
        )
        guard result.width.isFinite, result.height.isFinite else {
            return .zero
        }
        return result
    }

    public static func offsetPreservingAnchor(
        _ offset: CGSize,
        from oldZoom: CGFloat,
        to newZoom: CGFloat,
        anchor: CGPoint,
        viewport: CGSize
    ) -> CGSize {
        guard oldZoom > 0, oldZoom.isFinite,
              newZoom > 0, newZoom.isFinite,
              offset.width.isFinite, offset.height.isFinite,
              anchor.x.isFinite, anchor.y.isFinite,
              viewport.width.isFinite, viewport.height.isFinite else {
            return offset
        }
        let x = anchor.x - viewport.width / 2
        let y = anchor.y - viewport.height / 2
        let factor = newZoom / oldZoom
        guard factor.isFinite else {
            return offset
        }
        let result = CGSize(
            width: x - (x - offset.width) * factor,
            height: y - (y - offset.height) * factor
        )
        guard result.width.isFinite, result.height.isFinite else {
            return offset
        }
        return result
    }
}

public enum LeafspanMindMapRenderingPolicy {
    public static let minimumInteractiveNodeZoom: CGFloat = 0.52
    public static let maximumInteractiveNodeCount = 160

    public static func usesOverviewNodeRendering(
        zoom: CGFloat,
        visibleNodeCount: Int
    ) -> Bool {
        guard zoom.isFinite, zoom > 0 else { return true }
        return zoom < minimumInteractiveNodeZoom
            || visibleNodeCount > maximumInteractiveNodeCount
    }

    public static func interactiveNodeIDs(
        visibleNodeIDs: Set<Int>,
        pinnedIDs: Set<Int>,
        zoom: CGFloat
    ) -> Set<Int> {
        usesOverviewNodeRendering(
            zoom: zoom,
            visibleNodeCount: visibleNodeIDs.count
        ) ? pinnedIDs : visibleNodeIDs.union(pinnedIDs)
    }
}
