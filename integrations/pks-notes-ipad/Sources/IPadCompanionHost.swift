import LeafspanShared
import SwiftUI

enum IPadCompanionPane: Hashable {
    case primary
    case companion
}

struct IPadCompanionHost<Primary: View, Companion: View>: View {
    @Binding var activePane: IPadCompanionPane

    let primaryTitle: String
    let companionTitle: String
    var splitThreshold: CGFloat = 820
    let primary: Primary
    let companion: Companion

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @AppStorage("leafspan.ipad.companionSplitRatio") private var splitRatio: Double = 0.54
    @State private var dragStartRatio: Double?
    @State private var isDraggingDivider = false

    init(
        activePane: Binding<IPadCompanionPane>,
        primaryTitle: String,
        companionTitle: String,
        splitThreshold: CGFloat = 820,
        @ViewBuilder primary: () -> Primary,
        @ViewBuilder companion: () -> Companion
    ) {
        _activePane = activePane
        self.primaryTitle = primaryTitle
        self.companionTitle = companionTitle
        self.splitThreshold = splitThreshold
        self.primary = primary()
        self.companion = companion()
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                if geometry.size.width < splitThreshold {
                    HStack {
                        Picker(
                            String(localized: "Companion View"),
                            selection: $activePane
                        ) {
                            Text(primaryTitle).tag(IPadCompanionPane.primary)
                            Text(companionTitle).tag(IPadCompanionPane.companion)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 320)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(appearance.theme.sidebarCanvas)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(appearance.theme.hairline)
                            .frame(height: 0.5)
                    }
                }

                if geometry.size.width >= splitThreshold {
                    let dividerHitWidth: CGFloat = 14
                    let availableWidth = max(1, geometry.size.width - dividerHitWidth)
                    let clampedRatio = min(max(splitRatio, 0.30), 0.72)
                    let primaryWidth = availableWidth * clampedRatio
                    let companionWidth = availableWidth - primaryWidth

                    HStack(spacing: 0) {
                        primary
                            .frame(width: primaryWidth, height: geometry.size.height)

                        resizableDivider(totalWidth: availableWidth)

                        companion
                            .frame(width: companionWidth, height: geometry.size.height)
                    }
                } else {
                    switch activePane {
                    case .primary:
                        primary
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .companion:
                        companion
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .background(appearance.theme.canvas)
    }

    private func resizableDivider(totalWidth: CGFloat) -> some View {
        ZStack {
            appearance.theme.canvas

            Rectangle()
                .fill(isDraggingDivider ? appearance.theme.accent.opacity(0.45) : appearance.theme.hairline)
                .frame(width: isDraggingDivider ? 1.5 : 0.75)

            Capsule(style: .continuous)
                .fill(isDraggingDivider ? appearance.theme.accent : appearance.theme.mutedInk.opacity(0.45))
                .frame(width: 4, height: isDraggingDivider ? 42 : 30)
                .animation(.easeOut(duration: 0.14), value: isDraggingDivider)
        }
        .frame(width: 14)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if dragStartRatio == nil {
                        dragStartRatio = splitRatio
                        isDraggingDivider = true
                    }
                    let base = dragStartRatio ?? splitRatio
                    let delta = Double(value.translation.width / max(1, totalWidth))
                    splitRatio = min(max(base + delta, 0.30), 0.72)
                }
                .onEnded { _ in
                    dragStartRatio = nil
                    isDraggingDivider = false
                }
        )
        .onTapGesture(count: 2) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                splitRatio = 0.50
            }
        }
        .accessibilityLabel(String(localized: "Resize Split View"))
    }
}
