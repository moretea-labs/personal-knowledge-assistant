import SwiftUI

struct WorkspaceSwitcher: View {
    let vaults: [RegisteredVault]
    let currentPath: String?
    let onOpen: (RegisteredVault) -> Bool
    let onAdd: () -> Void
    var onOpenCloudDrive: ((URL) -> Void)? = nil
    let onManage: () -> Void
    let onReveal: () -> Void
    let onRefresh: () -> Void
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var cloudDrives: [DetectedCloudDrive] = WorkspaceCloudDriveDiscovery.detectedDrives()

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
                    HStack(spacing: 7) {
                        LeafspanIcon(.search, size: 13.5)
                            .foregroundStyle(Color.primary.opacity(0.55))
                        TextField(language.text("Search workspaces…"), text: $query)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .accessibilityIdentifier("pks-workspace-search")
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 30)
                    .background(
                        Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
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
                        VStack(spacing: 2) {
                            ForEach(matches) { vault in
                                let current = vault.path == currentPath
                                Button {
                                    if onOpen(vault) { dismiss() }
                                } label: {
                                    HStack(spacing: 8) {
                                        if WorkspaceCloudDriveDiscovery.providerName(for: vault.path) != nil {
                                            Image(systemName: "icloud")
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(current ? Color.accentColor : Color.primary.opacity(0.65))
                                                .frame(width: 18)
                                        } else {
                                            LeafspanIcon(.folder, size: 15)
                                                .foregroundStyle(current ? Color.accentColor : Color.primary.opacity(0.65))
                                                .frame(width: 18)
                                        }
                                        Text(vault.name)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(current ? .primary : Color.primary.opacity(0.88))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer(minLength: 8)
                                        if current {
                                            LeafspanIcon(.check, size: 14)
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
                Rectangle()
                    .fill(NotesGeometry.chromeHairline(for: colorScheme))
                    .frame(height: 0.5)
            }

            if let onOpenCloudDrive, !cloudDrives.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.localized(en: "Cloud Drives", zh: "云盘工作区", ja: "クラウドドライブ"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, 6)
                        .padding(.bottom, 2)

                    ForEach(cloudDrives) { drive in
                        Button {
                            dismiss()
                            onOpenCloudDrive(drive.url)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: drive.symbolName)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Color.primary.opacity(0.68))
                                    .frame(width: 18)
                                Text(drive.displayName)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.primary.opacity(0.88))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 9)
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(WorkspaceChoiceStyle(selected: false))
                        .help(drive.url.path)
                        .accessibilityIdentifier("pks-workspace-cloud-\(drive.providerName.lowercased().replacingOccurrences(of: " ", with: "-"))")
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 6)

                Rectangle()
                    .fill(NotesGeometry.chromeHairline(for: colorScheme))
                    .frame(height: 0.5)
            }

            HStack(spacing: 4) {
                Button {
                    dismiss()
                    onAdd()
                } label: {
                    HStack(spacing: 7) {
                        LeafspanIcon(.folderPlus, size: 15)
                            .foregroundStyle(Color.primary.opacity(0.72))
                        Text(language.text("Add Workspace…"))
                            .font(.system(size: 12, weight: .medium))
                    }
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
                    LeafspanIcon(.slidersHorizontal, size: 15)
                        .foregroundStyle(Color.primary.opacity(0.72))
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
                        LeafspanIcon(.externalLink, size: 15)
                            .foregroundStyle(Color.primary.opacity(0.72))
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
                        LeafspanIcon(.rotateCw, size: 15)
                            .foregroundStyle(Color.primary.opacity(0.72))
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
