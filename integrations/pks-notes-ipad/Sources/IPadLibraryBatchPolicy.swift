import Foundation
import LeafspanShared

/// Pure selection and destination-filtering rules for batch operations in the iPad Library Hub.
enum IPadLibraryBatchPolicy {
    /// Returns all selected items that can be moved between folders (openable documents and folders).
    static func movableDocuments(from selectedDocuments: [LeafspanDocument]) -> [LeafspanDocument] {
        selectedDocuments.filter { $0.kind.opensInsideLeafspan || $0.kind == .folder }
    }

    /// Returns candidate destination folders for a batch move, excluding any selected folder
    /// and any folder nested inside a selected folder.
    static func destinationFolders(
        from allFolders: [LeafspanDocument],
        excludingSelected selectedDocuments: [LeafspanDocument]
    ) -> [LeafspanDocument] {
        let selectedFolders = selectedDocuments.filter { $0.kind == .folder }
        guard !selectedFolders.isEmpty else { return allFolders }

        let selectedFolderIDs = Set(selectedFolders.map(\.id))
        let selectedFolderURLs = selectedFolders.map { $0.url.standardizedFileURL }

        return allFolders.filter { candidate in
            if selectedFolderIDs.contains(candidate.id) {
                return false
            }
            let candidateURL = candidate.url.standardizedFileURL
            return !selectedFolderURLs.contains { selectedURL in
                LeafspanWorkspacePathUtilities.isDescendant(candidateURL, ofFolder: selectedURL)
            }
        }
    }

    /// Executes drop moves so unlocked notes proceed even if biometric authorization
    /// for protected notes is cancelled, and aborts protected moves if the workspace switches.
    @MainActor
    @discardableResult
    static func performPartitionedDropMoves(
        moveDocs: [LeafspanDocument],
        importedCount: Int,
        destination: URL,
        destinationName: String,
        expectedRoot: URL,
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController,
        onShowToast: @escaping @MainActor (String) -> Void
    ) -> Bool {
        let partitioned = appLock.partitionDocumentsByProtection(moveDocs)
        var unlockedMovedCount = 0
        for doc in partitioned.unlocked where workspace.moveDocument(doc, toFolder: destination) {
            unlockedMovedCount += 1
        }

        if let immediateToast = IPadLibraryDropPolicy.summaryToast(
            movedCount: unlockedMovedCount,
            importedCount: importedCount,
            destinationName: destinationName
        ) {
            onShowToast(immediateToast)
        }

        guard !partitioned.protected.isEmpty else {
            return unlockedMovedCount > 0 || importedCount > 0
        }

        let expectedRootStd = expectedRoot.standardizedFileURL
        appLock.performAfterUnlock(
            forDocuments: partitioned.protected,
            batchReason: String(localized: "Unlock Leafspan to view your notes."),
            onDenied: { errorMessage in
                if let errorMessage, !errorMessage.isEmpty {
                    onShowToast(errorMessage)
                }
            }
        ) {
            guard workspace.root?.standardizedFileURL == expectedRootStd else { return }
            var protectedMovedCount = 0
            for doc in partitioned.protected where workspace.moveDocument(doc, toFolder: destination) {
                protectedMovedCount += 1
            }
            if let moveToast = IPadLibraryDropPolicy.summaryToast(
                movedCount: protectedMovedCount,
                importedCount: 0,
                destinationName: destinationName
            ) {
                onShowToast(moveToast)
            }
        }
        return true
    }

    @MainActor
    static func performPartitionedBatchMove(
        _ items: [LeafspanDocument],
        to destinationURL: URL,
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController,
        onProcessedDocumentIDs: @escaping @MainActor (Set<String>) -> Void,
        onExitSelectionMode: @escaping @MainActor () -> Void,
        onShowToast: @escaping @MainActor (String) -> Void
    ) {
        performPartitionedBatchAction(
            items,
            workspace: workspace,
            appLock: appLock,
            perform: { workspace.moveDocument($0, toFolder: destinationURL) },
            toastFormatter: { String(format: String(localized: "Moved %d items"), $0) },
            onProcessedDocumentIDs: onProcessedDocumentIDs,
            onExitSelectionMode: onExitSelectionMode,
            onShowToast: onShowToast
        )
    }

    @MainActor
    static func performPartitionedBatchDelete(
        _ targets: [LeafspanDocument],
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController,
        onProcessedDocumentIDs: @escaping @MainActor (Set<String>) -> Void,
        onExitSelectionMode: @escaping @MainActor () -> Void,
        onShowToast: @escaping @MainActor (String) -> Void
    ) {
        performPartitionedBatchAction(
            targets,
            workspace: workspace,
            appLock: appLock,
            perform: { workspace.deleteDocument($0) },
            toastFormatter: { String(format: String(localized: "Moved %d items to Recently Deleted"), $0) },
            onProcessedDocumentIDs: onProcessedDocumentIDs,
            onExitSelectionMode: onExitSelectionMode,
            onShowToast: onShowToast
        )
    }

    @MainActor
    private static func performPartitionedBatchAction(
        _ items: [LeafspanDocument],
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController,
        perform: @escaping @MainActor (LeafspanDocument) -> Bool,
        toastFormatter: @escaping @MainActor (Int) -> String,
        onProcessedDocumentIDs: @escaping @MainActor (Set<String>) -> Void,
        onExitSelectionMode: @escaping @MainActor () -> Void,
        onShowToast: @escaping @MainActor (String) -> Void
    ) {
        guard let expectedRoot = workspace.root?.standardizedFileURL else { return }
        let partitioned = appLock.partitionDocumentsByProtection(items)
        var unlockedProcessedIDs = Set<String>()
        for item in partitioned.unlocked where perform(item) {
            unlockedProcessedIDs.insert(item.id)
        }
        if !unlockedProcessedIDs.isEmpty {
            onProcessedDocumentIDs(unlockedProcessedIDs)
        }

        guard !partitioned.protected.isEmpty else {
            onExitSelectionMode()
            if !unlockedProcessedIDs.isEmpty {
                onShowToast(toastFormatter(unlockedProcessedIDs.count))
            }
            return
        }

        if !unlockedProcessedIDs.isEmpty {
            onShowToast(toastFormatter(unlockedProcessedIDs.count))
        }
        appLock.performAfterUnlock(
            forDocuments: partitioned.protected,
            batchReason: String(localized: "Unlock Leafspan to view your notes."),
            onDenied: { errorMessage in
                if let errorMessage, !errorMessage.isEmpty {
                    onShowToast(errorMessage)
                }
            }
        ) {
            guard workspace.root?.standardizedFileURL == expectedRoot else { return }
            var protectedProcessedCount = 0
            for item in partitioned.protected where perform(item) {
                protectedProcessedCount += 1
            }
            onExitSelectionMode()
            if protectedProcessedCount > 0 {
                onShowToast(toastFormatter(protectedProcessedCount))
            }
        }
    }
}
