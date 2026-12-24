import SwiftUI

enum MindMapOverviewFormatting {
    static func displayTitle(for rawTitle: String) -> AttributedString {
        let presentation = MindMapOutline.presentation(for: rawTitle)
        let task = MindMapTaskNode.parse(presentation.title)
        let visibleTitle = (task?.title ?? presentation.title)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !visibleTitle.isEmpty else { return AttributedString("") }
        return MindMapTitleEmphasis.display(visibleTitle)
    }
}

struct MindMapViewportNodeSnapshot: View, Equatable {
    let size: CGSize
    let placements: [MindMapPlacement]
    let branchByID: [Int: Int]
    let style: MindMapVisualStyle
    let colorScheme: ColorScheme
    let mapSize: CGSize
    let viewportOffset: CGSize
    let zoom: CGFloat
    let selectedID: Int?
    let totalNodeCount: Int
    let accessibilityLabel: String
    let accessibilityValue: String
    let accessibilityHint: String
    let onActivate: () -> Void
    let layoutVersion: Int

    static func == (
        lhs: MindMapViewportNodeSnapshot,
        rhs: MindMapViewportNodeSnapshot
    ) -> Bool {
        lhs.size == rhs.size
            && lhs.style == rhs.style
            && lhs.colorScheme == rhs.colorScheme
            && lhs.mapSize == rhs.mapSize
            && lhs.viewportOffset == rhs.viewportOffset
            && lhs.zoom == rhs.zoom
            && lhs.selectedID == rhs.selectedID
            && lhs.totalNodeCount == rhs.totalNodeCount
            && lhs.accessibilityLabel == rhs.accessibilityLabel
            && lhs.accessibilityValue == rhs.accessibilityValue
            && lhs.accessibilityHint == rhs.accessibilityHint
            && lhs.layoutVersion == rhs.layoutVersion
    }

    static func screenRect(
        for placement: MindMapPlacement,
        mapSize: CGSize,
        viewportSize: CGSize,
        offset: CGSize,
        zoom: CGFloat
    ) -> CGRect? {
        guard viewportSize.width.isFinite, viewportSize.height.isFinite,
              viewportSize.width > 0, viewportSize.height > 0,
              mapSize.width.isFinite, mapSize.height.isFinite,
              mapSize.width >= 0, mapSize.height >= 0,
              offset.width.isFinite, offset.height.isFinite,
              zoom.isFinite, zoom > 0,
              placement.center.x.isFinite, placement.center.y.isFinite,
              placement.size.width.isFinite, placement.size.height.isFinite,
              placement.size.width >= 0, placement.size.height >= 0 else {
            return nil
        }
        let center = MindMapViewportConnectorSnapshot.mapToScreen(
            placement.center,
            mapSize: mapSize,
            viewportSize: viewportSize,
            offset: offset,
            zoom: zoom
        )
        guard center.x.isFinite, center.y.isFinite else { return nil }
        let width = max(2, placement.size.width * zoom)
        let height = max(2, placement.size.height * zoom)
        guard width.isFinite, height.isFinite else { return nil }
        let bounds = CGRect(
            x: center.x - width / 2,
            y: center.y - height / 2,
            width: width,
            height: height
        )
        guard bounds.minX.isFinite, bounds.maxX.isFinite,
              bounds.minY.isFinite, bounds.maxY.isFinite else {
            return nil
        }
        return bounds
    }

    var body: some View {
        Canvas(rendersAsynchronously: true) { context, _ in
            guard size.width.isFinite, size.height.isFinite,
                  size.width > 0, size.height > 0 else { return }
            let viewportBounds = CGRect(origin: .zero, size: size)
            for placement in placements {
                guard let bounds = Self.screenRect(
                    for: placement,
                    mapSize: mapSize,
                    viewportSize: size,
                    offset: viewportOffset,
                    zoom: zoom
                ), bounds.intersects(viewportBounds) else { continue }

                drawOverviewNode(placement, in: bounds, context: &context)
            }
        }
        .frame(width: size.width, height: size.height)
        .drawingGroup()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(accessibilityHint)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) {
            onActivate()
        }
    }

    private func drawOverviewNode(
        _ placement: MindMapPlacement,
        in bounds: CGRect,
        context: inout GraphicsContext
    ) {
        let branch = branchByID[placement.id] ?? 0
        let selected = selectedID == placement.id
        let radius = min(style.cardRadius * zoom, min(bounds.width, bounds.height) / 2)
        let path = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: bounds)
        let accent = style.branchColor(branch)
        let fill: Color = selected
            ? accent.opacity(colorScheme == .dark ? 0.32 : 0.22)
            : style.fill(depth: placement.node.depth, branch: branch, scheme: colorScheme)
        let outline: Color = selected
            ? accent.opacity(0.85)
            : style.outline(depth: placement.node.depth, branch: branch)
        let lineWidth: CGFloat = selected
            ? max(1.0, 1.8 * zoom)
            : max(0.6, style.unselectedOutlineWidth * zoom)

        context.fill(path, with: .color(fill))
        context.stroke(
            path,
            with: .color(outline),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
        )

        let displayTitle = MindMapOverviewFormatting.displayTitle(for: placement.node.title)
        guard !displayTitle.characters.isEmpty, bounds.height >= 11, bounds.width >= 24 else { return }

        let baseFontSize: CGFloat = placement.node.depth == 0 ? 16 : 14
        let fontSize = max(6.5, baseFontSize * zoom)
        let ink: Color = colorScheme == .dark
            ? Color.white.opacity(0.92)
            : Color.primary.opacity(0.88)
        let resolved = context.resolve(
            Text(displayTitle)
                .font(.system(
                    size: fontSize,
                    weight: placement.node.depth == 0 ? .semibold : .medium,
                    design: style.fontDesign
                ))
                .foregroundStyle(ink)
        )
        let hInset = min(bounds.width * 0.14, max(4.0, MindMapNodeCardMetrics.horizontalPadding * zoom))
        let vInset = min(bounds.height * 0.16, max(2.0, MindMapNodeCardMetrics.verticalPadding * zoom))
        let textRect = bounds.insetBy(dx: hInset, dy: vInset)
        guard textRect.width > 4, textRect.height > 4 else { return }

        context.drawLayer { layer in
            layer.clip(to: Path(textRect))
            layer.draw(resolved, in: textRect)
        }
    }
}
