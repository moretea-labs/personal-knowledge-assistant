import SwiftUI

struct PKSNotesSettingsView: View {
    @EnvironmentObject private var purchases: ProPurchases
    @Environment(\.notesLanguage) private var language
    @State private var showingPro = false
    @State private var showingGlobalSearch = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                settingsPaneButton(
                    title: language.text("Appearance"),
                    symbol: "textformat.size",
                    selected: !showingPro && !showingGlobalSearch
                ) {
                    showingPro = false
                    showingGlobalSearch = false
                }
                settingsPaneButton(
                    title: language.text("Pro"),
                    symbol: (purchases.unlocked || ProAccess.isLocalQA) ? "checkmark.seal.fill" : "sparkles",
                    selected: showingPro
                ) {
                    showingPro = true
                    showingGlobalSearch = false
                }
                settingsPaneButton(
                    title: language.text("Search"),
                    symbol: "magnifyingglass",
                    selected: showingGlobalSearch
                ) {
                    showingGlobalSearch = true
                    showingPro = false
                }
            }
            .frame(width: 350)
            .padding(.top, 16)
            .padding(.bottom, 10)

            Divider()

            Group {
                if showingGlobalSearch {
                    GlobalSearchSettingsView()
                } else if showingPro {
                    ProSettingsView(isEmbeddedInSettings: true)
                        .environmentObject(purchases)
                } else {
                    NotesAppearanceSettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 600, height: 700)
        .navigationTitle(PKSNotesSettingsCopy.windowTitle(language: language))
    }

    private func settingsPaneButton(
        title: String,
        symbol: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    selected ? Color.accentColor.opacity(0.14) : .clear,
                    in: RoundedRectangle(cornerRadius: 7)
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(selected ? "pks-settings-selected-pane" : "pks-settings-other-pane")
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

