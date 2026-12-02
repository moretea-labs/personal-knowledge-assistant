import SwiftUI

struct WorkspaceSwitcher: View {
    let vaults: [RegisteredVault]
    let currentPath: String?
    let onOpen: (RegisteredVault) -> Bool
    let onAdd: () -> Void
    let onManage: () -> Void
    let onReveal: () -> Void
    let onRefresh: () -> Void
    @Environment(\.notesLanguage) private var language
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var matches: [RegisteredVault] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? vaults : vaults.filter {
            $0.name.localizedStandardContains(term) || $0.path.localizedStandardContains(term)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.text("Workspaces")).font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(language.text("Close"))
            }
            .padding(16)
            if vaults.count > 5 {
                TextField(language.text("Search workspaces…"), text: $query)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 16).padding(.bottom, 10)
            }
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(matches) { vault in
                        let current = vault.path == currentPath
                        Button {
                            if current || onOpen(vault) { dismiss() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder")
                                    .font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
                                    .frame(width: 28, height: 32)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(vault.name).font(.system(size: 13, weight: .medium))
                                        .lineLimit(1).truncationMode(.middle)
                                    Text(vault.path).font(.system(size: 10.5))
                                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer(minLength: 8)
                                if current {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(WorkspaceChoiceStyle(selected: current))
                        .help(vault.path)
                        .accessibilityValue(current ? language.text("Current") : "")
                    }
                }.padding(.horizontal, 8).padding(.bottom, 8)
            }
            .frame(height: min(300, CGFloat(max(1, matches.count)) * 62))
            Divider()
            VStack(spacing: 2) {
                action("Add Workspace…", "folder.badge.plus", onAdd)
                action("Manage Workspaces…", "slider.horizontal.3", onManage)
                if currentPath != nil {
                    Divider().padding(.vertical, 5)
                    HStack {
                        action("Show in Finder", "arrow.up.forward.app", onReveal)
                        action("Refresh Files", "arrow.clockwise", onRefresh)
                    }
                }
            }.padding(8)
        }
        .frame(width: 380)
        .leafspanTransientPanelSurface(cornerRadius: 15)
        .padding(1)
        .accessibilityIdentifier("pks-workspace-switcher")
    }

    private func action(_ title: String, _ symbol: String, _ perform: @escaping () -> Void) -> some View {
        Button {
            dismiss()
            perform()
        } label: {
            Label(language.text(title), systemImage: symbol)
                .font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                .padding(9).contentShape(Rectangle())
        }.buttonStyle(WorkspaceChoiceStyle(selected: false))
    }
}

private struct WorkspaceChoiceStyle: ButtonStyle {
    let selected: Bool
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                selected ? Color.accentColor.opacity(0.09)
                    : Color.primary.opacity(configuration.isPressed ? 0.10 : hovered ? 0.05 : 0),
                in: RoundedRectangle(cornerRadius: 9)
            )
            .onHover { hovered = $0 }
    }
}
