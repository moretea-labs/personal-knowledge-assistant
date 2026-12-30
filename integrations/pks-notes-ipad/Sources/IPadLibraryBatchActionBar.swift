import LeafspanShared
import SwiftUI

struct IPadLibraryBatchActionBar: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController

    let cachedDisplayedItems: [LeafspanDocument]
    @Binding var selectedDocumentIDs: Set<String>
    let selectedDocuments: [LeafspanDocument]
    let selectedOpenableDocuments: [LeafspanDocument]
    let allSelectedAreFavorites: Bool
    var currentFolder: LeafspanDocument? = nil
    let isCompact: Bool
    let onRequestBatchDelete: () -> Void
    let onExitSelectionMode: () -> Void
    let onShowToast: (String) -> Void

    var body: some View {
        let count = selectedDocumentIDs.count
        let allSelected = !cachedDisplayedItems.isEmpty && count == cachedDisplayedItems.count
        let movableDocs = IPadLibraryBatchPolicy.movableDocuments(from: selectedDocuments)
        return IPadFloatingGlassPill(cornerRadius: 20) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                Text(String(format: String(localized: "%d selected"), count))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(appearance.theme.ink)
                    .padding(.leading, 6)
                    .accessibilityIdentifier("leafspan.library.batch.count")

                Button {
                    if allSelected {
                        selectedDocumentIDs.removeAll()
                    } else {
                        selectedDocumentIDs = Set(cachedDisplayedItems.map(\.id))
                    }
                } label: {
                    Text(allSelected ? String(localized: "Deselect All") : String(localized: "Select All"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appearance.theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(appearance.theme.selectionFill))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.library.batch.selectAll")

                Rectangle()
                    .fill(appearance.theme.hairline)
                    .frame(width: 0.75, height: 18)

                Button {
                    guard !appLock.isLocked else { return }
                    let targets = selectedOpenableDocuments
                    guard !targets.isEmpty else { return }
                    let shouldUnfavorite = allSelectedAreFavorites
                    var changedCount = 0
                    for doc in targets {
                        if shouldUnfavorite == workspace.isFavorite(doc) {
                            workspace.toggleFavorite(doc)
                            changedCount += 1
                        }
                    }
                    if let toast = IPadLibraryBatchPolicy.favoriteToast(
                        changedCount: changedCount,
                        unfavorited: shouldUnfavorite
                    ) {
                        onShowToast(toast)
                    }
                } label: {
                    Label(
                        allSelectedAreFavorites ? String(localized: "Unfavorite") : String(localized: "Favorite"),
                        systemImage: allSelectedAreFavorites ? "star.slash" : "star"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(selectedOpenableDocuments.isEmpty ? appearance.theme.mutedInk : appearance.theme.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .disabled(selectedOpenableDocuments.isEmpty)
                .accessibilityIdentifier("leafspan.library.batch.favorite")

                if let rootURL = workspace.root {
                    let includeRoot = !IPadLibraryBatchPolicy.allItemsReside(in: rootURL, items: movableDocs)
                    let destinationFolders = IPadLibraryBatchPolicy.destinationFolders(
                        from: workspace.allFolders,
                        excludingSelected: selectedDocuments,
                        currentFolder: currentFolder
                    )
                    let hasValidDestination = !movableDocs.isEmpty && (includeRoot || !destinationFolders.isEmpty)
                    Menu {
                        if includeRoot {
                            Button {
                                moveItems(movableDocs, to: rootURL)
                            } label: {
                                Label(String(localized: "Workspace Root"), systemImage: "house")
                            }
                        }
                        ForEach(destinationFolders) { folder in
                            Button {
                                moveItems(movableDocs, to: folder.url)
                            } label: {
                                Label(folder.name, systemImage: "folder")
                            }
                        }
                    } label: {
                        Label(String(localized: "Move"), systemImage: "folder")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(!hasValidDestination ? appearance.theme.mutedInk : appearance.theme.ink)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                    }
                    .disabled(!hasValidDestination)
                    .accessibilityIdentifier("leafspan.library.batch.move")
                }

                Button(role: .destructive) {
                    onRequestBatchDelete()
                } label: {
                    Label(String(localized: "Delete"), systemImage: "trash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(count == 0 ? appearance.theme.mutedInk : Color.red)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .disabled(count == 0)
                .accessibilityIdentifier("leafspan.library.batch.delete")

                Rectangle()
                    .fill(appearance.theme.hairline)
                    .frame(width: 0.75, height: 18)

                Button {
                    onExitSelectionMode()
                } label: {
                    Text(String(localized: "Cancel"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("leafspan.library.batch.cancel")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .fixedSize(horizontal: !isCompact, vertical: true)
        }
    }

    private func moveItems(_ items: [LeafspanDocument], to destinationURL: URL) {
        IPadLibraryBatchPolicy.performPartitionedBatchMove(
            items,
            to: destinationURL,
            workspace: workspace,
            appLock: appLock,
            onProcessedDocumentIDs: { selectedDocumentIDs.subtract($0) },
            onExitSelectionMode: onExitSelectionMode,
            onShowToast: onShowToast
        )
    }
}
