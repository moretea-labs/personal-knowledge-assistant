import SwiftUI

enum PKSNotesSettingsPane: String, CaseIterable {
    case appearance
    case pro
    case search

    var accessibilityIdentifier: String {
        "pks-settings-pane-\(rawValue)"
    }
}

struct PKSNotesSettingsView: View {
    @EnvironmentObject private var purchases: ProPurchases
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedPane: PKSNotesSettingsPane = .appearance

    private static let sidebarOrder: [PKSNotesSettingsPane] = [.appearance, .search, .pro]

    var body: some View {
        HStack(spacing: 0) {
            settingsSidebar
            Divider()
            settingsDetailPane
        }
        .frame(width: 780, height: 620)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(PKSNotesSettingsCopy.windowTitle(language: language))
    }

    private var settingsSidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24, height: 24)
                    .background(Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(PKSNotesSettingsCopy.windowTitle(language: language))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 12)

            ForEach(Self.sidebarOrder, id: \.self) { pane in
                sidebarRow(for: pane)
            }

            Spacer(minLength: 0)

            Text(appVersionLabel)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 10)
        .frame(width: 196)
        .frame(maxHeight: .infinity)
        .background(colorScheme == .dark ? Color.white.opacity(0.025) : Color.black.opacity(0.022))
    }

    private func sidebarRow(for pane: PKSNotesSettingsPane) -> some View {
        let isSelected = selectedPane == pane
        let isProUnlocked = purchases.unlocked || ProAccess.isLocalQA
        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                selectedPane = pane
            }
        } label: {
            HStack(spacing: 9) {
                Group {
                    switch pane {
                    case .appearance:
                        LeafspanIcon(.palette, size: 14.5, strokeWidth: 1.45)
                    case .search:
                        LeafspanIcon(.search, size: 14.5, strokeWidth: 1.45)
                    case .pro:
                        if isProUnlocked {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 13.5, weight: .medium))
                        } else {
                            LeafspanIcon(.sparkles, size: 14.5, strokeWidth: 1.45)
                        }
                    }
                }
                .foregroundStyle(
                    isSelected
                        ? (pane == .pro && isProUnlocked ? Color.accentColor : Color.primary)
                        : (pane == .pro && isProUnlocked ? Color.accentColor.opacity(0.85) : Color.secondary)
                )
                .frame(width: 18, height: 18)

                Text(paneTitle(pane))
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.82))
                    .lineLimit(1)

                Spacer(minLength: 0)

                if pane == .pro && isProUnlocked {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                isSelected
                    ? Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.065)
                    : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(paneTitle(pane))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
        .accessibilityIdentifier(pane.accessibilityIdentifier)
    }

    @ViewBuilder
    private var settingsDetailPane: some View {
        Group {
            switch selectedPane {
            case .appearance:
                NotesAppearanceSettings()
            case .search:
                GlobalSearchSettingsView()
            case .pro:
                ProSettingsView(isEmbeddedInSettings: true)
                    .environmentObject(purchases)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func paneTitle(_ pane: PKSNotesSettingsPane) -> String {
        switch pane {
        case .appearance:
            language.text("Appearance")
        case .search:
            language.text("Search")
        case .pro:
            language.text("Pro")
        }
    }

    private var appVersionLabel: String {
        let info = Bundle.main.infoDictionary
        let short = (info?["CFBundleShortVersionString"] as? String) ?? "1.6"
        return "Leafspan \(short)"
    }
}

enum PKSNotesSettingsCopy {
    static func windowTitle(language: AppLanguage) -> String {
        language.localized(
            en: "Leafspan Settings",
            zh: "Leafspan 设置",
            ja: "Leafspan 設定"
        )
    }
}
