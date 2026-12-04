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

    @State private var hoveredTab: SidebarTab?
    @State private var hoveringQuickOpen = false
    @State private var hoveringSettings = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 5) {
                railButton(.notes, symbol: "doc.text", title: language.text("Notes"))
                railButton(.recent, symbol: "clock", title: language.text("Recent"))
                railButton(.favorites, symbol: "star", title: language.text("Favorites"))
            }
            .padding(.horizontal, 5)
            // Align the first navigation control with the adjacent 48pt title row.
            .padding(.top, 8)
            .padding(.bottom, 7)

            Spacer(minLength: 12)
            VStack(spacing: 2) {
                Button(action: onQuickOpen) {
                    railIcon("magnifyingglass", hovered: hoveringQuickOpen, inGlassPill: true)
                }
                .buttonStyle(.plain)
                .onHover { hoveringQuickOpen = $0 }
                .help(language.text("Quick Open a file in the current workspace") + " (⌘P)")
                .accessibilityLabel(language.text("Quick Open a file in the current workspace"))
                .accessibilityIdentifier("pks-sidebar-quick-open")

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
        let size: CGFloat = inGlassPill ? 30 : 34
        return Image(systemName: symbol)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: NotesGeometry.railSymbolOpticalSize(symbol), weight: .regular))
            .foregroundStyle(NotesGeometry.railSymbolTint(selected: selected, hovered: hovered))
            .frame(width: size, height: size)
            .background(
                selected
                    ? Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07)
                    : (hovered ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045) : .clear),
                in: Circle()
            )
            .contentShape(Circle())
    }

    private func railButton(_ tab: SidebarTab, symbol: String, title: String) -> some View {
        let selected = selectedTab == tab
        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                selectedTab = tab
            }
            onSelectTab(tab)
        } label: {
            railIcon(symbol, selected: selected, hovered: hoveredTab == tab)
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
