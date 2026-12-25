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
            VStack(spacing: 5) {
                railButton(.notes, symbol: "doc.text", title: language.text("Notes"))
                railButton(.shortNotes, symbol: "bolt", title: language.resolved == .simplifiedChinese ? "短笔记" : "Short Notes")
                railButton(.recent, symbol: "clock", title: language.text("Recent"))
                railButton(.favorites, symbol: "star", title: language.text("Favorites"))
                railButton(.tags, symbol: "number", title: language.resolved == .simplifiedChinese ? "标签" : "Tags")
            }
            .padding(.horizontal, 5)
            // Align the first 34pt navigation control with the adjacent 38pt header row (midline 19pt).
            .padding(.top, 2)
            .padding(.bottom, 7)

            Spacer(minLength: 12)
            VStack(spacing: 2) {
                if showProButton, let onOpenPro {
                    Button(action: onOpenPro) {
                        LeafspanIcon(
                            systemName: "sparkles",
                            size: NotesGeometry.railSymbolSize,
                            strokeWidth: 1.5
                        )
                        .foregroundStyle(Color.accentColor)
                        .frame(
                            width: LeafspanRawTokens.Control.railUtilityTarget,
                            height: LeafspanRawTokens.Control.railUtilityTarget
                        )
                        .background(
                            Color.accentColor.opacity(hoveringPro ? 0.22 : 0.12),
                            in: Circle()
                        )
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringPro = $0 }
                    .help(language.resolved == .simplifiedChinese
                          ? "Leafspan Pro · 一次买断解锁三端"
                          : "Leafspan Pro — One-Time Purchase")
                    .accessibilityLabel(language.text("Leafspan Pro"))
                    .accessibilityIdentifier("pks-sidebar-pro")
                }

                Button(action: onQuickOpen) {
                    railIcon("magnifyingglass", hovered: hoveringQuickOpen, inGlassPill: true)
                }
                .buttonStyle(.plain)
                .onHover { hoveringQuickOpen = $0 }
                .help(language.text("Quick Open a file in the current workspace") + " (⌘P)")
                .accessibilityLabel(language.text("Quick Open a file in the current workspace"))
                .accessibilityIdentifier("pks-sidebar-quick-open")

                Button(action: onOpenHelp) {
                    railIcon("questionmark.circle", hovered: hoveringHelp, inGlassPill: true)
                }
                .buttonStyle(.plain)
                .onHover { hoveringHelp = $0 }
                .help(language.text("Help & Shortcuts") + " (⌘/)")
                .accessibilityLabel(language.text("Help & Shortcuts"))
                .accessibilityIdentifier("pks-sidebar-help")

                SettingsLink {
                    railIcon("gearshape", hovered: hoveringSettings, inGlassPill: true)
                }
                .buttonStyle(.plain)
                .onHover { hoveringSettings = $0 }
                .help(language.text("Settings…") + " (⌘,)")
                .accessibilityLabel(language.text("Settings…"))
                .accessibilityIdentifier("pks-sidebar-settings")
            }
            .padding(3)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08),
                        lineWidth: 0.5
                    )
                    .allowsHitTesting(false)
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.05),
                radius: 6,
                x: 0,
                y: 2
            )
            .padding(.bottom, 12)
        }
        .frame(width: 46)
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
            size: NotesGeometry.railSymbolSize,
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
        .accessibilityIdentifier("pks-sidebar-\(tab.rawValue.lowercased())")
    }
}
