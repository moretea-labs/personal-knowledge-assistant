import SwiftUI

/// Self-contained 46pt Icon Rail on the leading edge of Leafspan's sidebar.
/// Owns all rail hover states locally so pointer movement never re-evaluates NotesWindow.body.
struct SidebarIconRailView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let theme: NotesTheme
    @Binding var selectedTab: SidebarTab
    let onSelectTab: (SidebarTab) -> Void
    let onQuickOpen: () -> Void
    let onOpenHelp: () -> Void
    var showProButton: Bool = false
    var onOpenPro: (() -> Void)? = nil

    @State private var hoveredTab: SidebarTab?
    @State private var hoveringPro = false
    @State private var hoveringQuickOpen = false
    @State private var hoveringHelp = false
    @State private var hoveringSettings = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: LeafspanRawTokens.Spacing.compact) {
                railButton(.notes, symbol: "doc.text", title: language.text("Notes"))
                railButton(.shortNotes, symbol: "bolt", title: SidebarTab.shortNotes.localizedTitle(language: language))
                railButton(.recent, symbol: "clock", title: language.text("Recent"))
                railButton(.favorites, symbol: "star", title: language.text("Favorites"))
                railButton(.tags, symbol: "number", title: SidebarTab.tags.localizedTitle(language: language))
            }
            .padding(.horizontal, 5)
            // Align the first 34pt navigation control with the adjacent 38pt header row (midline 19pt).
            .padding(.top, 2)
            .padding(.bottom, LeafspanRawTokens.Spacing.standard)

            Spacer(minLength: 12)
            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07))
                .frame(width: 22, height: 0.5)
                .padding(.bottom, LeafspanRawTokens.Spacing.standard)
                .accessibilityHidden(true)

            VStack(spacing: LeafspanRawTokens.Spacing.compact) {
                if showProButton, let onOpenPro {
                    Button(action: onOpenPro) {
                        LeafspanIcon(
                            systemName: "sparkles",
                            size: NotesGeometry.railSymbolSize,
                            strokeWidth: 1.5
                        )
                        .foregroundStyle(Color.accentColor)
                        .frame(
                            width: LeafspanRawTokens.Control.railNavigationTarget,
                            height: LeafspanRawTokens.Control.railNavigationTarget
                        )
                        .background(
                            Color.accentColor.opacity(hoveringPro ? 0.22 : 0.12),
                            in: Circle()
                        )
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringPro = $0 }
                    .help(WorkspaceChromeCopy.proRailTooltip(language))
                    .accessibilityLabel(language.text("Leafspan Pro"))
                    .accessibilityIdentifier("pks-sidebar-pro")
                }

                Button(action: onQuickOpen) {
                    railIcon("magnifyingglass", hovered: hoveringQuickOpen)
                }
                .buttonStyle(.plain)
                .onHover { hoveringQuickOpen = $0 }
                .help(language.text("Quick Open a file in the current workspace") + " (⌘P)")
                .accessibilityLabel(language.text("Quick Open a file in the current workspace"))
                .accessibilityIdentifier("pks-sidebar-quick-open")

                Button(action: onOpenHelp) {
                    railIcon("questionmark.circle", hovered: hoveringHelp)
                }
                .buttonStyle(.plain)
                .onHover { hoveringHelp = $0 }
                .help(language.text("Help & Shortcuts") + " (⌘/)")
                .accessibilityLabel(language.text("Help & Shortcuts"))
                .accessibilityIdentifier("pks-sidebar-help")

                SettingsLink {
                    railIcon("gearshape", hovered: hoveringSettings)
                }
                .buttonStyle(.plain)
                .onHover { hoveringSettings = $0 }
                .help(language.text("Settings…") + " (⌘,)")
                .accessibilityLabel(language.text("Settings…"))
                .accessibilityIdentifier("pks-sidebar-settings")
            }
            .padding(.horizontal, 5)
            .padding(.bottom, LeafspanRawTokens.Spacing.standard)
        }
        .frame(width: 44)
        .frame(maxHeight: .infinity)
    }

    private func railIcon(
        _ symbol: String,
        selected: Bool = false,
        hovered: Bool,
        inGlassPill: Bool = false
    ) -> some View {
        let size = inGlassPill
            ? LeafspanRawTokens.Control.railUtilityTarget
            : LeafspanRawTokens.Control.railNavigationTarget
        return LeafspanIcon(
            systemName: symbol,
            size: NotesGeometry.railSymbolOpticalSize(symbol),
            strokeWidth: 1.5
        )
            .foregroundStyle(NotesGeometry.railSymbolTint(selected: selected, hovered: hovered))
            .frame(width: size, height: size)
            .background(
                LeafspanSemanticTokens.controlFill(active: selected, hovered: hovered, for: colorScheme),
                in: Circle()
            )
            .contentShape(Circle())
    }

    private func railButton(_ tab: SidebarTab, symbol: String, title: String) -> some View {
        let selected = selectedTab == tab
        return Button {
            selectedTab = tab
            onSelectTab(tab)
        } label: {
            railIcon(symbol, selected: selected, hovered: hoveredTab == tab)
                .transaction { $0.animation = nil }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredTab = tab
            } else if hoveredTab == tab {
                hoveredTab = nil
            }
        }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityIdentifier(tab.accessibilityIdentifier)
    }
}
