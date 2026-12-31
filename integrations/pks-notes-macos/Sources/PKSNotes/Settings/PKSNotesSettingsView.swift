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
    @State private var selectedPane: PKSNotesSettingsPane = .appearance

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                settingsPaneButton(
                    pane: .appearance,
                    title: language.text("Appearance"),
                    symbol: "textformat.size"
                )
                settingsPaneButton(
                    pane: .pro,
                    title: language.text("Pro"),
                    symbol: (purchases.unlocked || ProAccess.isLocalQA) ? "checkmark.seal.fill" : "sparkles"
                )
                settingsPaneButton(
                    pane: .search,
                    title: language.text("Search"),
                    symbol: "magnifyingglass"
                )
            }
            .frame(width: 350)
            .padding(.top, 16)
            .padding(.bottom, 10)

            Divider()

            Group {
                switch selectedPane {
                case .search:
                    GlobalSearchSettingsView()
                case .pro:
                    ProSettingsView(isEmbeddedInSettings: true)
                        .environmentObject(purchases)
                case .appearance:
                    NotesAppearanceSettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 600, height: 700)
        .navigationTitle(PKSNotesSettingsCopy.windowTitle(language: language))
    }

    private func settingsPaneButton(
        pane: PKSNotesSettingsPane,
        title: String,
        symbol: String
    ) -> some View {
        let selected = selectedPane == pane
        return Button {
            selectedPane = pane
        } label: {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    selected ? Color.accentColor.opacity(0.14) : .clear,
                    in: RoundedRectangle(cornerRadius: 7)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityIdentifier(pane.accessibilityIdentifier)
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
