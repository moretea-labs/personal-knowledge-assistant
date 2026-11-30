import SwiftUI

struct VaultManagerView: View {
    let vaults: [RegisteredVault]
    let currentPath: String?
    let onOpen: (RegisteredVault) -> Bool
    let onForget: (RegisteredVault) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pendingRemoval: RegisteredVault?

    private var language: AppLanguage { .current }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(language.text("Manage Workspaces"))
                        .font(.title3.weight(.semibold))
                    Text(language.text("Registered folders are local shortcuts. Removing a Workspace here never deletes its files."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(language.text("Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            if vaults.isEmpty {
                ContentUnavailableView(
                    language.text("No registered Workspaces"),
                    systemImage: "folder"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(vaults) { vault in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(vault.name)
                                .font(.headline)
                                .lineLimit(1)
                            Text(vault.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 12)
                        if vault.path == currentPath {
                            Label(language.text("Current"), systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Button(language.text("Open")) {
                                if onOpen(vault) { dismiss() }
                            }
                            Button(role: .destructive) {
                                pendingRemoval = vault
                            } label: {
                                Label(language.text("Remove from List"), systemImage: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
        .padding(20)
        .frame(minWidth: 540, minHeight: 380)
        .confirmationDialog(
            language.text("Remove Workspace?"),
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(language.text("Remove from List"), role: .destructive) {
                if let pendingRemoval { onForget(pendingRemoval) }
                pendingRemoval = nil
            }
            Button(language.text("Cancel"), role: .cancel) {
                pendingRemoval = nil
            }
        } message: {
            Text(language.text("The folder and its files will not be deleted."))
        }
        .accessibilityIdentifier("pks-vault-manager")
    }
}
