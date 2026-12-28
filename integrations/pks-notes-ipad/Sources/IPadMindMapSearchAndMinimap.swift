import LeafspanShared
import SwiftUI

struct IPadMindMapSearchBar: View {
    @Binding var query: String
    let matchCount: Int
    let activeMatchIndex: Int?
    let theme: IPadActiveTheme
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onClose: () -> Void

    @FocusState private var isFieldFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(theme.secondaryInk)
                .padding(.leading, 10)

            TextField(String(localized: "Search nodes…"), text: $query)
                .font(.subheadline)
                .textFieldStyle(.plain)
                .focused($isFieldFocused)
                .submitLabel(.search)
                .onSubmit(onNext)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .frame(minWidth: 120, maxWidth: 220)
                .accessibilityIdentifier("leafspan.mindmap.search.field")

            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(matchCountText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(matchCount == 0 ? Color.orange : theme.secondaryInk)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("leafspan.mindmap.search.count")
            }

            Button(action: onPrevious) {
                Image(systemName: "chevron.up")
                    .font(.caption.weight(.semibold))
                    .frame(
                        width: 34,
                        height: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(matchCount == 0)
            .foregroundStyle(matchCount == 0 ? theme.mutedInk : theme.ink)
            .accessibilityLabel(String(localized: "Previous Match"))
            .accessibilityIdentifier("leafspan.mindmap.search.previous")

            Button(action: onNext) {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .frame(
                        width: 34,
                        height: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(matchCount == 0)
            .foregroundStyle(matchCount == 0 ? theme.mutedInk : theme.ink)
            .accessibilityLabel(String(localized: "Next Match"))
            .accessibilityIdentifier("leafspan.mindmap.search.next")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(theme.mutedInk)
                    .frame(
                        width: 34,
                        height: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Close Search"))
            .accessibilityIdentifier("leafspan.mindmap.search.close")
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.hairline, lineWidth: 0.75)
        )
        .onAppear {
            isFieldFocused = true
        }
    }

    private var matchCountText: String {
        guard matchCount > 0 else { return "0" }
        let displayIndex = (activeMatchIndex ?? 0) + 1
        return "\(displayIndex)/\(matchCount)"
    }
}

struct IPadMindMapMinimapView: View {
    let layout: LeafspanMindMapLayoutGeometry
    let viewport: CGSize
    let offset: CGSize
    let zoom: CGFloat
    let selectedID: Int?
    let searchMatchIDs: Set<Int>
    let activeSearchMatchID: Int?
    let branchColorByID: [Int: Color]
    let theme: IPadActiveTheme
    let onNavigateToMapPoint: (CGSize) -> Void

    static let defaultSize = CGSize(width: 176, height: 116)

    var body: some View {
        let size = Self.defaultSize
        let transform = LeafspanMindMapMinimapGeometry.transform(
            mapSize: layout.size,
            minimapSize: size,
            padding: 8
        )
        let placementsByID = Dictionary(
            layout.placements.map { ($0.id, $0) },
            uniquingKeysWith: { existing, _ in existing }
        )

        Canvas { context, _ in
            guard let transform else { return }

            for placement in layout.placements {
                guard let parentID = placement.parentID,
                      let parent = placementsByID[parentID] else {
                    continue
                }
                let start = LeafspanMindMapMinimapGeometry.minimapPoint(for: parent.center, using: transform)
                let end = LeafspanMindMapMinimapGeometry.minimapPoint(for: placement.center, using: transform)
                var path = Path()
                path.move(to: start)
                path.addLine(to: end)
                let strokeColor = (branchColorByID[placement.id] ?? theme.accent).opacity(0.45)
                context.stroke(path, with: .color(strokeColor), lineWidth: 1)
            }

            for placement in layout.placements {
                let rawRect = CGRect(
                    x: placement.center.x - placement.size.width / 2,
                    y: placement.center.y - placement.size.height / 2,
                    width: placement.size.width,
                    height: placement.size.height
                )
                let rect = LeafspanMindMapMinimapGeometry.minimapRect(for: rawRect, using: transform)
                let rounded = Path(roundedRect: rect, cornerRadius: 2)
                let color: Color
                if activeSearchMatchID == placement.id {
                    color = .orange
                } else if searchMatchIDs.contains(placement.id) {
                    color = .orange.opacity(0.7)
                } else if selectedID == placement.id || placement.parentID == nil {
                    color = theme.accent
                } else {
                    color = (branchColorByID[placement.id] ?? theme.secondaryInk).opacity(0.72)
                }
                context.fill(rounded, with: .color(color))
            }

            if let visible = LeafspanMindMapViewportGeometry.visibleRect(
                mapSize: layout.size,
                viewport: viewport,
                offset: offset,
                zoom: zoom,
                overscan: 0
            ) {
                let rawIndicator = LeafspanMindMapMinimapGeometry.minimapRect(for: visible, using: transform)
                let clamped = rawIndicator.intersection(CGRect(origin: .zero, size: size))
                if !clamped.isNull && clamped.width > 0 && clamped.height > 0 {
                    let indicatorPath = Path(roundedRect: clamped, cornerRadius: 3)
                    context.fill(indicatorPath, with: .color(theme.accent.opacity(0.10)))
                    context.stroke(indicatorPath, with: .color(theme.accent), lineWidth: 1.5)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.hairline, lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard let transform,
                          let nextOffset = LeafspanMindMapMinimapGeometry.offsetCentering(
                              minimapPoint: value.location,
                              using: transform,
                              zoom: zoom
                          ) else {
                        return
                    }
                    onNavigateToMapPoint(nextOffset)
                }
        )
        .accessibilityLabel(String(localized: "Minimap"))
        .accessibilityIdentifier("leafspan.mindmap.minimap")
    }
}
