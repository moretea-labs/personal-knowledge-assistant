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
        TabView(selection: $selectedPane) {
            NotesAppearanceSettings()
                .tabItem {
                    Label(language.text("Appearance"), systemImage: "paintpalette")
                }
                .tag(PKSNotesSettingsPane.appearance)
                .accessibilityIdentifier(PKSNotesSettingsPane.appearance.accessibilityIdentifier)

            GlobalSearchSettingsView()
                .tabItem {
                    Label(language.text("Search"), systemImage: "magnifyingglass")
                }
                .tag(PKSNotesSettingsPane.search)
                .accessibilityIdentifier(PKSNotesSettingsPane.search.accessibilityIdentifier)

            ProSettingsView(isEmbeddedInSettings: true)
                .environmentObject(purchases)
                .tabItem {
                    Label(
                        language.text("Pro"),
                        systemImage: (purchases.unlocked || ProAccess.isLocalQA) ? "checkmark.seal.fill" : "sparkles"
                    )
                }
                .tag(PKSNotesSettingsPane.pro)
                .accessibilityIdentifier(PKSNotesSettingsPane.pro.accessibilityIdentifier)
        }
        .frame(width: 580, height: tabHeight)
        .animation(.easeInOut(duration: 0.18), value: selectedPane)
        .navigationTitle(PKSNotesSettingsCopy.windowTitle(language: language))
    }

    private var tabHeight: CGFloat {
        switch selectedPane {
        case .appearance: 660
        case .search: 620
        case .pro: 600
        }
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
