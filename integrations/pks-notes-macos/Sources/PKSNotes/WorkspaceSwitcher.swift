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
        VStack(spacing: 0) {
            if vaults.count > 1 || (vaults.count == 1 && vaults[0].path != currentPath) {
                if vaults.count > 5 {
                    TextField(language.text("Search workspaces…"), text: $query)
                        .textFieldStyle(.plain)
                        .accessibilityIdentifier("pks-workspace-search")
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                        .padding(.bottom, 4)
                }

                if matches.isEmpty {
                    Text(language.text("No matching workspaces."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(matches) { vault in
                                let current = vault.path == currentPath
                                Button {
                                    if onOpen(vault) { dismiss() }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: current ? "folder.fill" : "folder")
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 18)
                                        Text(vault.name)
                                            .font(.system(size: 12.5, weight: current ? .semibold : .regular))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer(minLength: 8)
                                        if current {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .padding(.horizontal, 9)
                                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(WorkspaceChoiceStyle(selected: current))
                                .help(vault.path)
                                .accessibilityLabel(vault.name)
                                .accessibilityHint(vault.path)
                                .accessibilityValue(current ? language.text("Current") : "")
                                .accessibilityIdentifier("pks-workspace-choice-\(vault.id)")
                            }
                        }
                        .padding(6)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: min(220, CGFloat(matches.count) * 38 + 12))
                }
                Divider()
            }

            HStack(spacing: 5) {
                Button {
                    dismiss()
                    onAdd()
                } label: {
                    Label(language.text("Add Workspace…"), systemImage: "folder.badge.plus")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                }
                .buttonStyle(WorkspaceChoiceStyle(selected: false))
                .accessibilityIdentifier("pks-workspace-add")

                Button {
                    dismiss()
                    onManage()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(WorkspaceChoiceStyle(selected: false))
                .help(language.text("Manage Workspaces…"))
                .accessibilityLabel(language.text("Manage Workspaces…"))
                .accessibilityIdentifier("pks-workspace-manage")

                if currentPath != nil {
                    Button {
                        dismiss()
                        onReveal()
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(WorkspaceChoiceStyle(selected: false))
                    .help(language.text("Show in Finder"))
                    .accessibilityLabel(language.text("Show in Finder"))
                    .accessibilityIdentifier("pks-workspace-reveal")

                    Button {
                        dismiss()
                        onRefresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(WorkspaceChoiceStyle(selected: false))
                    .help(language.text("Refresh Files"))
                    .accessibilityLabel(language.text("Refresh Files"))
                    .accessibilityIdentifier("pks-workspace-refresh")
                }
            }
            .padding(7)
        }
        .frame(width: 286)
        .leafspanTransientPanelSurface(cornerRadius: 13)
        .padding(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(language.text("Workspace"))
        .accessibilityIdentifier("pks-workspace-switcher")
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
                in: RoundedRectangle(cornerRadius: 8)
            )
            .onHover { hovered = $0 }
            .pointingHandCursor()
    }
}
