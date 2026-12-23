import LeafspanShared
import SwiftUI

enum IPadCompanionPane: Hashable {
    case primary
    case companion
}

enum IPadCompanionLayoutPolicy {
    static func shouldUseSideBySide(
        size: CGSize,
        isCompact: Bool,
        splitThreshold: CGFloat
    ) -> Bool {
        let isLandscapeCompact = isCompact
            && size.width > size.height
            && size.width >= 560
        return size.width >= splitThreshold || isLandscapeCompact
    }

    static func resolvedDrawerPresentation(
        useSideBySide: Bool,
        activePane: IPadCompanionPane,
        isCurrentlyPresented: Bool
    ) -> Bool {
        if useSideBySide {
            return false
        }
        return activePane == .companion || isCurrentlyPresented
    }

    static func resolvedActivePane(
        useSideBySide: Bool,
        isDrawerPresented: Bool,
        currentPane: IPadCompanionPane
    ) -> IPadCompanionPane {
        guard !useSideBySide else {
            return currentPane
        }
        return isDrawerPresented ? .companion : .primary
    }
}

struct IPadCompanionHost<Primary: View, Companion: View>: View {
    @Binding var activePane: IPadCompanionPane

    let primaryTitle: String
    let companionTitle: String
    var splitThreshold: CGFloat = 820
    let primary: Primary
    let companion: Companion

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("leafspan.ipad.companionSplitRatio") private var splitRatio: Double = 0.54
    @State private var dragStartRatio: Double?
    @State private var isDraggingDivider = false
    @State private var showsCompanionDrawer = false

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
            let useSideBySide = IPadCompanionLayoutPolicy.shouldUseSideBySide(
                size: geometry.size,
                isCompact: horizontalSizeClass == .compact,
                splitThreshold: splitThreshold
            )

            Group {
                if useSideBySide {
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
                    .onAppear {
                        if showsCompanionDrawer {
                            showsCompanionDrawer = false
                        }
                    }
                } else {
                    // Portrait / narrow compact: reserve bottom safe area for the drawer button
                    // so primary document action pills never overlap it.
                    primary
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            compactCompanionDrawerBar
                        }
                        .sheet(isPresented: $showsCompanionDrawer) {
                            NavigationStack {
                                companion
                                    .navigationTitle(companionTitle)
                                    .navigationBarTitleDisplayMode(.inline)
                                    .toolbar {
                                        ToolbarItem(placement: .topBarTrailing) {
                                            Button(String(localized: "Done")) {
                                                showsCompanionDrawer = false
                                            }
                                            .accessibilityIdentifier("leafspan.companion.drawer.done")
                                        }
                                    }
                            }
                            .presentationDetents([.medium, .large])
                            .presentationDragIndicator(.visible)
                        }
                        .onAppear {
                            let nextPresented = IPadCompanionLayoutPolicy.resolvedDrawerPresentation(
                                useSideBySide: false,
                                activePane: activePane,
                                isCurrentlyPresented: showsCompanionDrawer
                            )
                            if showsCompanionDrawer != nextPresented {
                                showsCompanionDrawer = nextPresented
                            }
                            let nextPane = IPadCompanionLayoutPolicy.resolvedActivePane(
                                useSideBySide: false,
                                isDrawerPresented: nextPresented,
                                currentPane: activePane
                            )
                            if activePane != nextPane {
                                activePane = nextPane
                            }
                        }
                        .onChange(of: activePane) { _, newPane in
                            guard !useSideBySide else { return }
                            if newPane == .companion && !showsCompanionDrawer {
                                showsCompanionDrawer = true
                            } else if newPane == .primary && showsCompanionDrawer {
                                showsCompanionDrawer = false
                            }
                        }
                        .onChange(of: showsCompanionDrawer) { _, isPresented in
                            let nextPane = IPadCompanionLayoutPolicy.resolvedActivePane(
                                useSideBySide: useSideBySide,
                                isDrawerPresented: isPresented,
                                currentPane: activePane
                            )
                            if activePane != nextPane {
                                activePane = nextPane
                            }
                        }
                }
            }
            .onChange(of: useSideBySide) { _, isSideBySide in
                let nextPresented = IPadCompanionLayoutPolicy.resolvedDrawerPresentation(
                    useSideBySide: isSideBySide,
                    activePane: activePane,
                    isCurrentlyPresented: showsCompanionDrawer
                )
                if showsCompanionDrawer != nextPresented {
                    showsCompanionDrawer = nextPresented
                }
            }
        }
        .background(appearance.theme.canvas)
    }

    private var compactCompanionDrawerBar: some View {
        HStack {
            Spacer(minLength: 0)
            Button {
                activePane = .companion
                showsCompanionDrawer = true
            } label: {
                Label(companionTitle, systemImage: "rectangle.bottomhalf.inset.filled")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 180)
                    .foregroundStyle(appearance.theme.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minHeight: 36)
                    .background(Capsule(style: .continuous).fill(appearance.theme.surface.opacity(0.96)))
                    .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Open Companion"))
            .accessibilityIdentifier("leafspan.companion.openDrawer")
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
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
