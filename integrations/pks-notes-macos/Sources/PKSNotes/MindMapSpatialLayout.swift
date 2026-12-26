import AppKit
import CoreGraphics
import LeafspanShared

/// Visual spacing is an app preference, not a second node/document authority.
enum MindMapLayoutDensity: String, CaseIterable, Identifiable, Sendable {
    case compact, standard, spacious

    static let defaultsKey = "PKSNotesMindMapDensity"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .compact: "Compact"
        case .standard: "Standard"
        case .spacious: "Spacious"
        }
    }

    var symbol: String {
        switch self {
        case .compact: "rectangle.compress.vertical"
        case .standard: "rectangle"
        case .spacious: "rectangle.expand.vertical"
        }
    }

    var scale: CGFloat {
        switch self {
        case .compact: 0.86
        case .standard: 1
        case .spacious: 1.18
        }
    }
}

struct MindMapPlacement: Identifiable, Equatable, Sendable {
    let node: MindMapNode
    let parentID: Int?
    let center: CGPoint
    let size: CGSize

    var id: Int { node.id }
}

struct MindMapConnector: Equatable, Sendable {
    let start: CGPoint
    let end: CGPoint
    let control1: CGPoint
    let control2: CGPoint
    let bounds: CGRect
    let branch: Int
    let angular: Bool
    let lineWidth: CGFloat

    init(parent: MindMapPlacement, child: MindMapPlacement,
         style: MindMapVisualStyle, branch: Int) {
        let start = CGPoint(x: parent.center.x + parent.size.width / 2, y: parent.center.y)
        let end = CGPoint(x: child.center.x - child.size.width / 2, y: child.center.y)
        let control1: CGPoint
        let control2: CGPoint
        if style.angularConnectors {
            let middleX = (start.x + end.x) / 2
            control1 = CGPoint(x: middleX, y: start.y)
            control2 = CGPoint(x: middleX, y: end.y)
        } else {
            let bend = max(34, (end.x - start.x) * 0.48)
            control1 = CGPoint(x: start.x + bend, y: start.y)
            control2 = CGPoint(x: end.x - bend, y: end.y)
        }
        let minX = min(min(start.x, end.x), min(control1.x, control2.x))
        let maxX = max(max(start.x, end.x), max(control1.x, control2.x))
        let minY = min(min(start.y, end.y), min(control1.y, control2.y))
        let maxY = max(max(start.y, end.y), max(control1.y, control2.y))
        let lineWidth = style.connectorWidth
        self.start = start
        self.end = end
        self.control1 = control1
        self.control2 = control2
        bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
        self.branch = branch
        angular = style.angularConnectors
        self.lineWidth = lineWidth
    }

    /// A segment of a bundled fan-out. Straight segments are drawn once rather
    /// than repeatedly painting nearly identical curves from the parent port.
    init(straightFrom start: CGPoint, to end: CGPoint,
         style: MindMapVisualStyle, branch: Int) {
        self.start = start
        self.end = end
        control1 = start
        control2 = end
        let lineWidth = style.connectorWidth
        bounds = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        ).insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
        self.branch = branch
        angular = true
        self.lineWidth = lineWidth
    }
}

private struct MindMapSpatialCell: Hashable, Sendable {
    let column: Int
    let row: Int
}

struct MindMapLayoutSnapshot: Equatable, Sendable {
    private static let spatialCellSize = CGSize(width: 640, height: 480)
    private static let maxIndexedCellsPerItem = 64

    let placements: [MindMapPlacement]
    let size: CGSize
    let placementsByID: [Int: MindMapPlacement]
    let placementOrderByID: [Int: Int]
    let parentIDs: Set<Int>
    let branchByID: [Int: Int]
    let connectors: [MindMapConnector]
    private let connectorIndicesByCell: [MindMapSpatialCell: [Int]]
    private let unindexedConnectorIndices: [Int]
    private let placementIndicesByCell: [MindMapSpatialCell: [Int]]
    private let unindexedPlacementIndices: [Int]

    private struct SpatialGridIndex {
        let byCell: [MindMapSpatialCell: [Int]]
        let unindexed: [Int]
    }

    init(
        placements: [MindMapPlacement],
        size: CGSize,
        style: MindMapVisualStyle = .classic
    ) {
        self.placements = placements
        self.size = size
        let byID = Dictionary(
            placements.map { ($0.id, $0) },
            uniquingKeysWith: { existing, _ in existing }
        )
        placementsByID = byID
        placementOrderByID = Dictionary(
            placements.enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { existing, _ in existing }
        )
        parentIDs = Set(placements.compactMap(\.parentID))
        let branches = MindMapVisualStyle.branchIndices(placements.map(\.node))
        branchByID = branches

        let resolvedConnectors = Self.buildConnectors(
            placements: placements,
            byID: byID,
            branches: branches,
            style: style
        )
        connectors = resolvedConnectors

        let connectorGrid = Self.indexConnectors(resolvedConnectors)
        connectorIndicesByCell = connectorGrid.byCell
        unindexedConnectorIndices = connectorGrid.unindexed

        let placementGrid = Self.indexPlacements(placements)
        placementIndicesByCell = placementGrid.byCell
        unindexedPlacementIndices = placementGrid.unindexed
    }

    /// Bundle genuinely crowded sibling groups into one short outgoing segment,
    /// one shared vertical spine, and distinct horizontal spurs so dense fan-outs
    /// do not smear into an opaque wall; other branches keep their original curves.
    private static func buildConnectors(
        placements: [MindMapPlacement],
        byID: [Int: MindMapPlacement],
        branches: [Int: Int],
        style: MindMapVisualStyle
    ) -> [MindMapConnector] {
        var childrenByParent: [Int: [MindMapPlacement]] = [:]
        for child in placements {
            guard let parentID = child.parentID, byID[parentID] != nil else { continue }
            childrenByParent[parentID, default: []].append(child)
        }
        var (bundledSpines, resolvedConnectors) = buildBundledSpines(
            placements: placements,
            childrenByParent: childrenByParent,
            branches: branches,
            style: style
        )
        for child in placements {
            guard let parentID = child.parentID, let parent = byID[parentID] else { continue }
            let branch = branches[child.id] ?? 0
            if let spineX = bundledSpines[parentID] {
                resolvedConnectors.append(MindMapConnector(
                    straightFrom: CGPoint(x: spineX, y: child.center.y),
                    to: CGPoint(x: child.center.x - child.size.width / 2, y: child.center.y),
                    style: style, branch: branch
                ))
            } else {
                resolvedConnectors.append(MindMapConnector(
                    parent: parent, child: child, style: style, branch: branch
                ))
            }
        }
        return resolvedConnectors
    }

    /// Emit shared trunks in Markdown placement order, not Dictionary order, so
    /// stable connector identity lets the equatable Canvas reuse unchanged geometry.
    private static func buildBundledSpines(
        placements: [MindMapPlacement],
        childrenByParent: [Int: [MindMapPlacement]],
        branches: [Int: Int],
        style: MindMapVisualStyle
    ) -> (spines: [Int: CGFloat], connectors: [MindMapConnector]) {
        var bundledSpines: [Int: CGFloat] = [:]
        var trunks: [MindMapConnector] = []
        for parent in placements {
            let parentID = parent.id
            guard let children = childrenByParent[parentID], children.count >= 12 else { continue }
            // Colorful root branches have distinct colors, so never merge
            // their connections under an arbitrarily colored common trunk.
            if style.usesBranchColors && parent.parentID == nil { continue }
            guard parent.center.x.isFinite, parent.center.y.isFinite,
                  parent.size.width.isFinite, parent.size.height.isFinite,
                  parent.size.width >= 0, parent.size.height >= 0,
                  children.allSatisfy({
                      $0.center.x.isFinite && $0.center.y.isFinite
                          && $0.size.width.isFinite && $0.size.height.isFinite
                          && $0.size.width >= 0 && $0.size.height >= 0
                  }) else { continue }
            let parentRight = parent.center.x + parent.size.width / 2
            guard let firstChildLeft = children.map({
                $0.center.x - $0.size.width / 2
            }).min(),
                firstChildLeft.isFinite,
                parentRight.isFinite,
                (firstChildLeft - parentRight).isFinite,
                firstChildLeft - parentRight >= 24 else { continue }
            let spineX = (parentRight + firstChildLeft) / 2
            let top = min(parent.center.y, children.map(\.center.y).min() ?? parent.center.y)
            let bottom = max(parent.center.y, children.map(\.center.y).max() ?? parent.center.y)
            guard spineX.isFinite, top.isFinite, bottom.isFinite else { continue }
            let branch = branches[parent.id] ?? branches[children[0].id] ?? 0
            bundledSpines[parentID] = spineX
            trunks.append(MindMapConnector(
                straightFrom: CGPoint(x: parentRight, y: parent.center.y),
                to: CGPoint(x: spineX, y: parent.center.y),
                style: style, branch: branch
            ))
            trunks.append(MindMapConnector(
                straightFrom: CGPoint(x: spineX, y: top),
                to: CGPoint(x: spineX, y: bottom),
                style: style, branch: branch
            ))
        }
        return (bundledSpines, trunks)
    }

    private static func spatialCellRange(
        for bounds: CGRect
    ) -> (minColumn: Int, maxColumn: Int, minRow: Int, maxRow: Int)? {
        guard bounds.minX.isFinite, bounds.maxX.isFinite,
              bounds.minY.isFinite, bounds.maxY.isFinite,
              let minColumn = Self.cellCoordinate(bounds.minX, size: Self.spatialCellSize.width),
              let maxColumn = Self.cellCoordinate(bounds.maxX, size: Self.spatialCellSize.width),
              let minRow = Self.cellCoordinate(bounds.minY, size: Self.spatialCellSize.height),
              let maxRow = Self.cellCoordinate(bounds.maxY, size: Self.spatialCellSize.height),
              minColumn <= maxColumn,
              minRow <= maxRow else {
            return nil
        }
        let columnCount = Double(maxColumn) - Double(minColumn) + 1
        let rowCount = Double(maxRow) - Double(minRow) + 1
        let totalCells = columnCount * rowCount
        // A long edge must not expand into millions of dictionary entries.
        // Keep it in the existing linear fail-open candidate set instead.
        guard totalCells.isFinite,
              totalCells >= 1,
              totalCells <= Double(Self.maxIndexedCellsPerItem) else {
            return nil
        }
        return (minColumn, maxColumn, minRow, maxRow)
    }

    private static func indexConnectors(_ connectors: [MindMapConnector]) -> SpatialGridIndex {
        var cellIndex: [MindMapSpatialCell: [Int]] = [:]
        var unindexedIndices: [Int] = []
        for (index, connector) in connectors.enumerated() {
            let points = [connector.start, connector.end, connector.control1, connector.control2]
            guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
                  let range = spatialCellRange(for: connector.bounds) else {
                unindexedIndices.append(index)
                continue
            }
            for row in range.minRow...range.maxRow {
                for column in range.minColumn...range.maxColumn {
                    cellIndex[.init(column: column, row: row), default: []].append(index)
                }
            }
        }
        return SpatialGridIndex(byCell: cellIndex, unindexed: unindexedIndices)
    }

    /// Index each bounded card once with the same grid used by connectors so the
    /// viewport only examines nearby nodes instead of scanning the complete outline.
    private static func indexPlacements(_ placements: [MindMapPlacement]) -> SpatialGridIndex {
        var cellIndex: [MindMapSpatialCell: [Int]] = [:]
        var unindexedIndices: [Int] = []
        for (index, placement) in placements.enumerated() {
            guard placement.center.x.isFinite, placement.center.y.isFinite,
                  placement.size.width.isFinite, placement.size.height.isFinite,
                  placement.size.width > 0, placement.size.height > 0 else {
                unindexedIndices.append(index)
                continue
            }
            let bounds = CGRect(
                x: placement.center.x - placement.size.width / 2,
                y: placement.center.y - placement.size.height / 2,
                width: placement.size.width,
                height: placement.size.height
            )
            guard let range = spatialCellRange(for: bounds) else {
                unindexedIndices.append(index)
                continue
            }
            for row in range.minRow...range.maxRow {
                for column in range.minColumn...range.maxColumn {
                    cellIndex[.init(column: column, row: row), default: []].append(index)
                }
            }
        }
        return SpatialGridIndex(byCell: cellIndex, unindexed: unindexedIndices)
    }

    /// Resolve the viewport's small visible set without filtering the full
    /// placement array on every pan/zoom update. Preserve Markdown source order.
    func visiblePlacements(for visibleIDs: Set<Int>?) -> [MindMapPlacement] {
        guard let visibleIDs else { return placements }
        return visibleIDs.compactMap { placementsByID[$0] }.sorted {
            placementOrderByID[$0.id, default: .max] < placementOrderByID[$1.id, default: .max]
        }
    }

    /// Query the node-card grid for a viewport, retaining active interaction
    /// targets and conservatively checking oversized or unindexable placements.
    func visiblePlacementIDs(in viewport: CGRect?, pinnedIDs: Set<Int> = []) -> Set<Int> {
        guard let viewport = viewport?.standardized,
              !viewport.isNull, !viewport.isEmpty,
              viewport.minX.isFinite, viewport.maxX.isFinite,
              viewport.minY.isFinite, viewport.maxY.isFinite else {
            return Set(placements.map(\.id)).union(pinnedIDs)
        }

        guard let minColumn = Self.cellCoordinate(viewport.minX, size: Self.spatialCellSize.width),
              let maxColumn = Self.cellCoordinate(viewport.maxX, size: Self.spatialCellSize.width),
              let minRow = Self.cellCoordinate(viewport.minY, size: Self.spatialCellSize.height),
              let maxRow = Self.cellCoordinate(viewport.maxY, size: Self.spatialCellSize.height),
              minColumn <= maxColumn,
              minRow <= maxRow else {
            return Self.linearVisiblePlacementIDs(in: placements, viewport: viewport, pinnedIDs: pinnedIDs)
        }

        let queriedCellCount = (Double(maxColumn) - Double(minColumn) + 1)
            * (Double(maxRow) - Double(minRow) + 1)
        guard queriedCellCount.isFinite,
              queriedCellCount >= 1,
              queriedCellCount < Double(placementIndicesByCell.count) else {
            return Self.linearVisiblePlacementIDs(in: placements, viewport: viewport, pinnedIDs: pinnedIDs)
        }

        var candidates = Set(unindexedPlacementIndices)
        for row in minRow...maxRow {
            for column in minColumn...maxColumn {
                candidates.formUnion(
                    placementIndicesByCell[.init(column: column, row: row)] ?? []
                )
            }
        }
        return candidates.reduce(into: pinnedIDs) { visible, index in
            guard placements.indices.contains(index) else { return }
            let placement = placements[index]
            if Self.placementIntersects(placement, viewport: viewport) {
                visible.insert(placement.id)
            }
        }
    }

    /// Query nearby cells; broad viewports and invalid geometry fail open.
    func visibleConnectors(in viewport: CGRect?) -> [MindMapConnector] {
        guard let viewport = viewport?.standardized else { return connectors }
        guard !viewport.isNull, !viewport.isEmpty,
              viewport.minX.isFinite, viewport.maxX.isFinite,
              viewport.minY.isFinite, viewport.maxY.isFinite else {
            return connectors
        }

        guard let minColumn = Self.cellCoordinate(viewport.minX, size: Self.spatialCellSize.width),
              let maxColumn = Self.cellCoordinate(viewport.maxX, size: Self.spatialCellSize.width),
              let minRow = Self.cellCoordinate(viewport.minY, size: Self.spatialCellSize.height),
              let maxRow = Self.cellCoordinate(viewport.maxY, size: Self.spatialCellSize.height),
              minColumn <= maxColumn,
              minRow <= maxRow else {
            return connectors.filter { Self.intersects($0, viewport: viewport) }
        }
        let queriedCellCount = (Double(maxColumn) - Double(minColumn) + 1)
            * (Double(maxRow) - Double(minRow) + 1)
        guard queriedCellCount.isFinite,
              queriedCellCount >= 1,
              queriedCellCount < Double(connectorIndicesByCell.count) else {
            return connectors.filter { Self.intersects($0, viewport: viewport) }
        }

        var candidates = Set(unindexedConnectorIndices)
        for row in minRow...maxRow {
            for column in minColumn...maxColumn {
                candidates.formUnion(
                    connectorIndicesByCell[.init(column: column, row: row)] ?? []
                )
            }
        }
        return candidates.sorted().compactMap { index in
            guard connectors.indices.contains(index) else { return nil }
            let connector = connectors[index]
            return Self.intersects(connector, viewport: viewport) ? connector : nil
        }
    }

    private static func linearVisiblePlacementIDs(
        in placements: [MindMapPlacement],
        viewport: CGRect,
        pinnedIDs: Set<Int>
    ) -> Set<Int> {
        var visible = pinnedIDs
        for placement in placements where placementIntersects(placement, viewport: viewport) {
            visible.insert(placement.id)
        }
        return visible
    }

    private static func placementIntersects(
        _ placement: MindMapPlacement,
        viewport: CGRect
    ) -> Bool {
        guard placement.center.x.isFinite, placement.center.y.isFinite,
              placement.size.width.isFinite, placement.size.height.isFinite,
              placement.size.width > 0, placement.size.height > 0 else {
            return true
        }
        let bounds = CGRect(
            x: placement.center.x - placement.size.width / 2,
            y: placement.center.y - placement.size.height / 2,
            width: placement.size.width,
            height: placement.size.height
        )
        guard bounds.minX.isFinite, bounds.maxX.isFinite,
              bounds.minY.isFinite, bounds.maxY.isFinite else { return true }
        return bounds.intersects(viewport)
    }

    private static func cellCoordinate(_ value: CGFloat, size: CGFloat) -> Int? {
        guard value.isFinite, size.isFinite, size > 0 else { return nil }
        let coordinate = floor(value / size)
        // Leave ample headroom for safe range arithmetic below.
        guard coordinate.isFinite,
              coordinate > CGFloat(Int.min / 2),
              coordinate < CGFloat(Int.max / 2) else { return nil }
        return Int(coordinate)
    }

    private static func intersects(_ connector: MindMapConnector, viewport: CGRect) -> Bool {
        guard connector.start.x.isFinite, connector.start.y.isFinite,
              connector.end.x.isFinite, connector.end.y.isFinite,
              connector.control1.x.isFinite, connector.control1.y.isFinite,
              connector.control2.x.isFinite, connector.control2.y.isFinite,
              connector.bounds.minX.isFinite, connector.bounds.maxX.isFinite,
              connector.bounds.minY.isFinite, connector.bounds.maxY.isFinite else {
            return true
        }
        return connector.bounds.intersects(viewport)
    }
}

enum MindMapNodeCardMetrics {
    static let horizontalSpacing: CGFloat = 9
    static let horizontalPadding: CGFloat = 16
    static let verticalPadding: CGFloat = 12
    static let branchAccentWidth: CGFloat = 4
    static let taskAccessoryWidth: CGFloat = 20
    static let disclosureAccessoryWidth: CGFloat = 24
    static let linkIconWidth: CGFloat = 11
    static let minimumTextWidth: CGFloat = 64

    private static func reservedWidth(
        depth: Int,
        style: MindMapVisualStyle,
        hasTask: Bool,
        linkCount: Int
    ) -> CGFloat {
        var accessoryWidth = disclosureAccessoryWidth
        var elementCount = 3 // disclosure, title and flexible spacer

        if style.usesBranchColors && depth > 0 {
            accessoryWidth += branchAccentWidth
            elementCount += 1
        }
        if hasTask {
            accessoryWidth += taskAccessoryWidth
            elementCount += 1
        }
        if linkCount == 1 {
            accessoryWidth += linkIconWidth
            elementCount += 1
        } else if linkCount > 1 {
            let countFont = NSFont.monospacedDigitSystemFont(
                ofSize: NSFont.smallSystemFontSize,
                weight: .regular
            )
            let countWidth = ceil(
                (String(linkCount) as NSString).size(withAttributes: [.font: countFont]).width
            )
            accessoryWidth += 12 + linkIconWidth + 3 + countWidth
            elementCount += 1
        }

        return horizontalPadding * 2
            + accessoryWidth
            + CGFloat(elementCount - 1) * horizontalSpacing
    }

    static func minimumCardWidth(
        depth: Int,
        style: MindMapVisualStyle,
        hasTask: Bool,
        linkCount: Int
    ) -> CGFloat {
        reservedWidth(depth: depth, style: style, hasTask: hasTask, linkCount: linkCount)
            + minimumTextWidth
    }

    /// Mirror the actual HStack accessories so measured title height matches
    /// the width SwiftUI gives the rendered title on screen and in exports.
    static func textWidth(
        cardWidth: CGFloat,
        depth: Int,
        style: MindMapVisualStyle,
        hasTask: Bool,
        linkCount: Int
    ) -> CGFloat {
        guard cardWidth.isFinite else { return minimumTextWidth }
        let clampedLinkCount = max(0, linkCount)
        return max(
            minimumTextWidth,
            cardWidth - reservedWidth(
                depth: depth,
                style: style,
                hasTask: hasTask,
                linkCount: clampedLinkCount
            )
        )
    }
}

enum MindMapSpatialLayout {
    static func layout(
        _ nodes: [MindMapNode],
        density: MindMapLayoutDensity = .standard,
        style: MindMapVisualStyle = .classic,
        presentations: [Int: MindMapNodePresentation] = [:]
    ) -> MindMapLayoutSnapshot {
        let margin: CGFloat = 42 * density.scale
        let columnStride: CGFloat = 310 * density.scale
        let siblingGap: CGFloat = 24 * density.scale
        let rootGap: CGFloat = 40 * density.scale
        guard !nodes.isEmpty else {
            return .init(
                placements: [],
                size: CGSize(width: 560, height: 320)
            )
        }

        // Text measurement remains platform-specific. Tree ownership,
        // parent assignment and geometry placement belong to LeafspanShared.
        var nodeSizes: [Int: CGSize] = [:]
        nodeSizes.reserveCapacity(nodes.count)
        for node in nodes {
            let isRoot = node.depth == 0
            let baseWidth: CGFloat = (isRoot ? 230 : 244) * density.scale
            let baseHeight: CGFloat = (isRoot ? 60 : 56) * density.scale
            let presentation = presentations[node.id] ?? MindMapOutline.presentation(for: node.title)
            let task = MindMapTaskNode.parse(presentation.title)
            let label = task?.title ?? presentation.title
            let width = max(
                baseWidth,
                MindMapNodeCardMetrics.minimumCardWidth(
                    depth: node.depth,
                    style: style,
                    hasTask: task != nil,
                    linkCount: presentation.links.count
                )
            )
            let font = style.measurementFont(
                ofSize: isRoot ? 16 : 14,
                weight: isRoot ? .semibold : .medium
            )
            let textWidth = MindMapNodeCardMetrics.textWidth(
                cardWidth: width,
                depth: node.depth,
                style: style,
                hasTask: task != nil,
                linkCount: presentation.links.count
            )
            let bounds = (label as NSString).boundingRect(
                with: CGSize(width: textWidth, height: 10_000),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            )
            let height = max(baseHeight, ceil(bounds.height + 28))
            nodeSizes[node.id] = CGSize(width: width, height: height)
        }

        let geometry = LeafspanMindMapTreeLayout.layout(
            nodes: nodes,
            nodeSizes: nodeSizes,
            margin: margin,
            columnStride: columnStride,
            siblingGap: siblingGap,
            rootGap: rootGap,
            minimumSize: CGSize(width: 560, height: 320)
        )
        let nodeByID = Dictionary(
            nodes.map { ($0.id, $0) },
            uniquingKeysWith: { existing, _ in existing }
        )
        let placements = geometry.placements.compactMap {
            placement -> MindMapPlacement? in
            guard let node = nodeByID[placement.id] else { return nil }
            return MindMapPlacement(
                node: node,
                parentID: placement.parentID,
                center: placement.center,
                size: placement.size
            )
        }
        return .init(
            placements: placements,
            size: geometry.size,
            style: style
        )
    }
}
