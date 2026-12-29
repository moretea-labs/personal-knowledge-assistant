import LeafspanShared
import SwiftUI

/// Pure branch-color resolver and canvas drawing primitives extracted from
/// `IPadMindMapPreview` (`ARCH-06`).
enum IPadMindMapBranchColorResolver {
    static func resolve(
        placements: [LeafspanMindMapPlacementGeometry],
        placementsByID: [Int: LeafspanMindMapPlacementGeometry],
        palette: [Color]
    ) -> [Int: Color] {
        guard !palette.isEmpty else { return [:] }
        var branchIndexByID: [Int: Int] = [:]
        var nextBranchIndex = 0

        for placement in placements {
            if placement.parentID == nil {
                branchIndexByID[placement.id] = 0
            } else if let parentID = placement.parentID, placementsByID[parentID]?.parentID == nil {
                branchIndexByID[placement.id] = nextBranchIndex % palette.count
                nextBranchIndex += 1
            }
        }

        func resolveIndex(for id: Int) -> Int {
            if let existing = branchIndexByID[id] { return existing }
            if let parentID = placementsByID[id]?.parentID {
                let idx = resolveIndex(for: parentID)
                branchIndexByID[id] = idx
                return idx
            }
            return 0
        }

        var result: [Int: Color] = [:]
        for placement in placements {
            result[placement.id] = palette[resolveIndex(for: placement.id) % palette.count]
        }
        return result
    }
}

struct IPadMindMapDotGridCanvas: View {
    let effectiveZoom: CGFloat
    let effectiveOffset: CGSize
    let dotColor: Color

    var body: some View {
        Canvas { context, size in
            let spacing = max(18, 28 * effectiveZoom)
            let startX = effectiveOffset.width.truncatingRemainder(dividingBy: spacing)
            let startY = effectiveOffset.height.truncatingRemainder(dividingBy: spacing)
            var y = startY - spacing
            while y < size.height + spacing {
                var x = startX - spacing
                while x < size.width + spacing {
                    context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(dotColor))
                    x += spacing
                }
                y += spacing
            }
        }
        .allowsHitTesting(false)
    }
}

struct IPadMindMapEdgesCanvas: View {
    let placements: [LeafspanMindMapPlacementGeometry]
    let placementsByID: [Int: LeafspanMindMapPlacementGeometry]
    let branchColorByID: [Int: Color]
    let fallbackAccent: Color
    let viewport: CGSize
    let effectiveZoom: CGFloat
    let effectiveOffset: CGSize
    let project: (CGPoint) -> CGPoint

    var body: some View {
        Canvas { context, _ in
            for placement in placements {
                guard let parentID = placement.parentID,
                      let parent = placementsByID[parentID] else {
                    continue
                }
                let start = project(CGPoint(x: parent.center.x + parent.size.width / 2, y: parent.center.y))
                let end = project(CGPoint(x: placement.center.x - placement.size.width / 2, y: placement.center.y))
                let bend = max(28, (end.x - start.x) * 0.45)
                var path = Path()
                path.move(to: start)
                path.addCurve(
                    to: end,
                    control1: CGPoint(x: start.x + bend, y: start.y),
                    control2: CGPoint(x: end.x - bend, y: end.y)
                )
                let lineColor = (branchColorByID[placement.id] ?? fallbackAccent).opacity(0.55)
                context.stroke(
                    path,
                    with: .color(lineColor),
                    style: StrokeStyle(lineWidth: max(1.4, 1.8 * effectiveZoom), lineCap: .round)
                )
            }
        }
        .allowsHitTesting(false)
    }
}

struct IPadMindMapNodeCardView: View {
    let node: LeafspanMindMapNode
    let isParent: Bool
    let isSelected: Bool
    let isDropTarget: Bool
    let isCollapsed: Bool
    var isSearchMatch: Bool = false
    var isActiveSearchMatch: Bool = false
    var presentation: LeafspanMindMapNodePresentation? = nil
    let branchColor: Color
    let theme: IPadActiveTheme
    let onSelect: () -> Void
    let onToggleCollapse: () -> Void
    var onOpenLink: ((URL) -> Void)? = nil

    var body: some View {
        let isRoot = node.depth == 0
        let resolved = presentation ?? LeafspanMindMapNodePresentation.parse(node.title)
        HStack(spacing: 8) {
            if !isRoot {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(branchColor.opacity(0.85))
                    .frame(width: 3.5)
                    .padding(.vertical, 8)
            }

            Button(action: onSelect) {
                Text(resolved.title)
                    .font(isRoot ? .headline.weight(.semibold) : .subheadline.weight(.medium))
                    .foregroundStyle(isRoot ? Color.white : theme.ink)
                    .multilineTextAlignment(.leading)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.mindmap.node.select.\(node.id)")

            if !resolved.links.isEmpty, onOpenLink != nil {
                linkAccessory(for: resolved, isRoot: isRoot)
            }

            if isParent {
                Button(action: onToggleCollapse) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isRoot ? Color.white.opacity(0.85) : theme.secondaryInk)
                        .frame(
                            minWidth: 36,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isCollapsed
                        ? String(localized: "Expand Branch")
                        : String(localized: "Collapse Branch")
                )
                .accessibilityIdentifier("leafspan.mindmap.node.toggleCollapse.\(node.id)")
            }
        }
        .padding(.leading, isRoot ? 16 : 10)
        .padding(.trailing, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    isRoot
                        ? theme.accent
                        : (isDropTarget
                            ? theme.accent.opacity(0.18)
                            : (isSelected ? theme.selectionFill : theme.surface))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isActiveSearchMatch
                        ? Color.orange
                        : (isSelected
                            ? theme.accent
                            : (isDropTarget
                                ? theme.accent
                                : (isSearchMatch ? Color.orange.opacity(0.65) : theme.hairline))),
                    lineWidth: (isActiveSearchMatch || isSelected || isDropTarget) ? 2.25 : (isSearchMatch ? 1.5 : 0.75)
                )
        )
    }

    @ViewBuilder
    private func linkAccessory(for resolved: LeafspanMindMapNodePresentation, isRoot: Bool) -> some View {
        let foreground = isRoot ? Color.white.opacity(0.92) : theme.accent
        if resolved.links.count == 1, let link = resolved.links.first, let url = link.url {
            Button {
                onOpenLink?(url)
            } label: {
                Image(systemName: "link")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(foreground)
                    .frame(
                        minWidth: 32,
                        minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(String(localized: "Open Linked Source")) \(link.label)")
            .accessibilityIdentifier("leafspan.mindmap.node.link.\(node.id)")
        } else {
            let entries = resolved.links.compactMap { link -> (link: LeafspanMindMapNodeLink, url: URL)? in
                guard let url = link.url else { return nil }
                return (link, url)
            }
            if !entries.isEmpty {
                Menu {
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                        Button {
                            onOpenLink?(entry.url)
                        } label: {
                            Label(entry.link.label, systemImage: "link")
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "link")
                        Text("\(entries.count)")
                            .font(.caption2.monospacedDigit())
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(foreground)
                    .padding(.horizontal, 6)
                    .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("\(String(localized: "Open Linked Source")) \(entries.count)")
                .accessibilityIdentifier("leafspan.mindmap.node.link.\(node.id)")
            }
        }
    }
}
