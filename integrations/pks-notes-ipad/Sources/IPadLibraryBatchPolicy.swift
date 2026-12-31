import Foundation
import LeafspanShared

/// Pure feed-visibility and selection rules shared between `IPadLibraryHubView`,
/// `IPadLibraryShelfHeader`, and `IPadShortNotesFeedView`.
enum IPadLibraryFeedControlsPolicy {
    enum ShortNoteTapBehavior: Equatable {
        case toggleBatchSelection
        case toggleMergeSelection
        case openDocument
    }

    static func isShortNotesFeedActive(
        section: IPadLibrarySection,
        selectedTag: String?,
        selectedFrontmatterFilter: LeafspanFrontmatterFilter? = nil,
        currentFolder: LeafspanDocument?,
        isSearchActive: Bool
    ) -> Bool {
        !isSearchActive
            && section == .shortNotes
            && selectedTag == nil
            && selectedFrontmatterFilter == nil
            && currentFolder == nil
    }

    static func showsSortAndDisplayModeControls(isShortNotesFeedActive: Bool) -> Bool {
        !isShortNotesFeedActive
    }

    static func showsSelectModeControl(isSearchActive: Bool, displayedItemsCount: Int) -> Bool {
        !isSearchActive && displayedItemsCount > 0
    }

    static func tapBehavior(
        isBatchSelecting: Bool,
        isMergeSelecting: Bool
    ) -> ShortNoteTapBehavior {
        if isBatchSelecting {
            return .toggleBatchSelection
        }
        if isMergeSelecting {
            return .toggleMergeSelection
        }
        return .openDocument
    }

    static func allowsMergeSelectionContextMenu(
        isBatchSelecting: Bool,
        shortNotesCount: Int
    ) -> Bool {
        !isBatchSelecting && LeafspanShortNotesFilter.canEnterMerge(itemCount: shortNotesCount)
    }

    static func shouldClearMergeSelection(isBatchSelecting: Bool) -> Bool {
        isBatchSelecting
    }

    static func prunedMergeSelection(
        _ selection: Set<URL>,
        visibleURLs: Set<URL>
    ) -> Set<URL> {
        let normalizedVisible = Set(visibleURLs.map(\.standardizedFileURL))
        return Set(selection.map(\.standardizedFileURL).filter { normalizedVisible.contains($0) })
    }

    static func shouldExitMergeSelection(
        isMergeSelecting: Bool,
        visibleCount: Int
    ) -> Bool {
        isMergeSelecting && visibleCount < 2
    }

    static func shouldPreserveNativeOrder(
        section: IPadLibrarySection,
        selectedTag: String?,
        selectedFrontmatterFilter: LeafspanFrontmatterFilter? = nil
    ) -> Bool {
        selectedTag == nil
            && selectedFrontmatterFilter == nil
            && (section == .recent || section == .shortNotes)
    }

    static func effectiveCurrentFolder(
        section: IPadLibrarySection,
        selectedTag: String?,
        selectedFrontmatterFilter: LeafspanFrontmatterFilter?,
        folderStack: [LeafspanDocument]
    ) -> LeafspanDocument? {
        guard section == .all, selectedTag == nil, selectedFrontmatterFilter == nil else { return nil }
        return folderStack.last
    }

    static func shouldShowFolderBreadcrumb(
        section: IPadLibrarySection,
        selectedTag: String?,
        selectedFrontmatterFilter: LeafspanFrontmatterFilter?,
        folderStack: [LeafspanDocument],
        isSearchActive: Bool
    ) -> Bool {
        !folderStack.isEmpty
            && section == .all
            && selectedTag == nil
            && selectedFrontmatterFilter == nil
            && !isSearchActive
    }

    static func isSectionActive(
        _ candidate: IPadLibrarySection,
        selectedSection: IPadLibrarySection,
        selectedTag: String?,
        selectedFrontmatterFilter: LeafspanFrontmatterFilter?,
        isSearchActive: Bool
    ) -> Bool {
        selectedSection == candidate
            && selectedTag == nil
            && selectedFrontmatterFilter == nil
            && !isSearchActive
    }

    static func isCompactTypeFilterActive(
        selectedSection: IPadLibrarySection,
        selectedTag: String?,
        selectedFrontmatterFilter: LeafspanFrontmatterFilter?,
        isSearchActive: Bool
    ) -> Bool {
        selectedSection.isCompactTypeFilter
            && selectedTag == nil
            && selectedFrontmatterFilter == nil
            && !isSearchActive
    }

    static func frontmatterDisplayLabel(_ filter: LeafspanFrontmatterFilter) -> String {
        filter.value.map { "\(filter.key):\($0)" } ?? "\(filter.key):*"
    }

    static func shouldExitSelectionMode(
        isSelecting: Bool,
        displayedItemsCount: Int
    ) -> Bool {
        isSelecting && displayedItemsCount == 0
    }

    /// Resolves the ordered `LeafspanDocument` slice matching the currently visible
    /// Short Notes feed so batch selection ("Select All", header count, delete, move,
    /// and favorite) never targets notes hidden by an active feed filter or App Lock.
    static func displayedShortNoteDocuments(
        notes: [LeafspanShortNote],
        documents: [LeafspanDocument],
        filter: LeafspanShortNotesFilter,
        workspaceRoot: URL?,
        protectedPaths: Set<String>
    ) -> [LeafspanDocument] {
        let filteredNotes = IPadLockedNotePrivacyPolicy.filterShortNotes(
            notes,
            by: filter,
            workspaceRoot: workspaceRoot,
            protectedPaths: protectedPaths
        )
        guard !filteredNotes.isEmpty, !documents.isEmpty else { return [] }
        let rootStd = workspaceRoot?.standardizedFileURL
        var byPath: [String: LeafspanDocument] = [:]
        var byFilename: [String: LeafspanDocument] = [:]
        for doc in documents {
            let path = doc.url.standardizedFileURL.path
            if byPath[path] == nil {
                byPath[path] = doc
            }
            let filename = doc.url.lastPathComponent
            if byFilename[filename] == nil {
                byFilename[filename] = doc
            }
        }
        var resolved: [LeafspanDocument] = []
        var seenIDs = Set<String>()
        for note in filteredNotes {
            let doc: LeafspanDocument?
            if let rootStd {
                let targetPath = rootStd.appendingPathComponent(note.relativePath).standardizedFileURL.path
                doc = byPath[targetPath]
            } else {
                doc = byFilename[URL(fileURLWithPath: note.relativePath).lastPathComponent]
            }
            if let doc, seenIDs.insert(doc.id).inserted {
                resolved.append(doc)
            }
        }
        return resolved
    }
}

/// Pure selection and destination-filtering rules for batch operations in the iPad Library Hub.
enum IPadLibraryBatchPolicy {
    /// Formats the batch favorite/unfavorite toast using the actual number of toggled items.
    static func favoriteToast(changedCount: Int, unfavorited: Bool) -> String? {
        guard changedCount > 0 else { return nil }
        return unfavorited
            ? String(format: String(localized: "Removed %d from Favorites"), changedCount)
            : String(format: String(localized: "Added %d to Favorites"), changedCount)
    }

    /// Returns all selected items that can be moved between folders (openable documents and folders).
    static func movableDocuments(from selectedDocuments: [LeafspanDocument]) -> [LeafspanDocument] {
        selectedDocuments.filter { $0.kind.opensInsideLeafspan || $0.kind == .folder }
    }

    /// Returns true when every document in `items` already resides directly inside `folderURL`.
    static func allItemsReside(in folderURL: URL, items: [LeafspanDocument]) -> Bool {
        guard !items.isEmpty else { return false }
        let targetPath = folderURL.standardizedFileURL.resolvingSymlinksInPath().path
        return items.allSatisfy { item in
            item.url.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent().path == targetPath
        }
    }

    /// Returns candidate destination folders for a batch move, excluding any selected folder,
    /// any folder nested inside a selected folder, and `currentFolder` when all selected
    /// movable items already reside directly inside it.
    static func destinationFolders(
        from allFolders: [LeafspanDocument],
        excludingSelected selectedDocuments: [LeafspanDocument],
        currentFolder: LeafspanDocument? = nil
    ) -> [LeafspanDocument] {
        let selectedFolders = selectedDocuments.filter { $0.kind == .folder }
        let selectedFolderIDs = Set(selectedFolders.map(\.id))
        let selectedFolderURLs = selectedFolders.map { $0.url.standardizedFileURL }
        let movable = movableDocuments(from: selectedDocuments)
        let currentFolderIDToExclude: String? = {
            guard let currentFolder, allItemsReside(in: currentFolder.url, items: movable) else { return nil }
            return currentFolder.id
        }()

        return allFolders.filter { candidate in
            if candidate.id == currentFolderIDToExclude {
                return false
            }
            if selectedFolderIDs.contains(candidate.id) {
                return false
            }
            let candidateURL = candidate.url.standardizedFileURL
            return !selectedFolderURLs.contains { selectedURL in
                LeafspanWorkspacePathUtilities.isDescendant(candidateURL, ofFolder: selectedURL)
            }
        }
    }

    /// Formats a plural-aware batch move toast, surfacing partial failures honestly.
    static func moveToast(movedCount: Int, failedCount: Int = 0) -> String? {
        if movedCount > 0 && failedCount == 0 {
            return movedCount == 1
                ? String(localized: "Moved 1 item")
                : String(format: String(localized: "Moved %d items"), movedCount)
        }
        if movedCount > 0 && failedCount > 0 {
            return String(format: String(localized: "Moved %d items; %d could not be moved"), movedCount, failedCount)
        }
        if failedCount > 0 {
            return failedCount == 1
                ? String(localized: "1 item could not be moved")
                : String(format: String(localized: "%d items could not be moved"), failedCount)
        }
        return nil
    }

    /// Formats a plural-aware batch delete toast, surfacing partial failures honestly.
    static func deleteToast(deletedCount: Int, failedCount: Int = 0) -> String? {
        if deletedCount > 0 && failedCount == 0 {
            return deletedCount == 1
                ? String(localized: "Moved 1 item to Recently Deleted")
                : String(format: String(localized: "Moved %d items to Recently Deleted"), deletedCount)
        }
        if deletedCount > 0 && failedCount > 0 {
            return String(format: String(localized: "Moved %d items to Recently Deleted; %d could not be deleted"), deletedCount, failedCount)
        }
        if failedCount > 0 {
            return failedCount == 1
                ? String(localized: "1 item could not be deleted")
                : String(format: String(localized: "%d items could not be deleted"), failedCount)
        }
        return nil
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
        guard !appLock.isLocked else { return false }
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
            guard !appLock.isLocked, LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRootStd) else { return }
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
            toastFormatter: { moveToast(movedCount: $0, failedCount: $1) },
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
            toastFormatter: { deleteToast(deletedCount: $0, failedCount: $1) },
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
        toastFormatter: @escaping @MainActor (Int, Int) -> String?,
        onProcessedDocumentIDs: @escaping @MainActor (Set<String>) -> Void,
        onExitSelectionMode: @escaping @MainActor () -> Void,
        onShowToast: @escaping @MainActor (String) -> Void
    ) {
        guard !appLock.isLocked, let expectedRoot = workspace.root?.standardizedFileURL else { return }
        let partitioned = appLock.partitionDocumentsByProtection(items)
        var unlockedProcessedIDs = Set<String>()
        for item in partitioned.unlocked where perform(item) {
            unlockedProcessedIDs.insert(item.id)
        }
        let unlockedFailedCount = partitioned.unlocked.count - unlockedProcessedIDs.count
        if !unlockedProcessedIDs.isEmpty {
            onProcessedDocumentIDs(unlockedProcessedIDs)
        }

        guard !partitioned.protected.isEmpty else {
            if unlockedFailedCount == 0 {
                onExitSelectionMode()
            }
            if let message = toastFormatter(unlockedProcessedIDs.count, unlockedFailedCount) {
                onShowToast(message)
            }
            return
        }

        if let message = toastFormatter(unlockedProcessedIDs.count, unlockedFailedCount) {
            onShowToast(message)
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
            guard !appLock.isLocked, LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
            var protectedProcessedIDs = Set<String>()
            for item in partitioned.protected where perform(item) {
                protectedProcessedIDs.insert(item.id)
            }
            if !protectedProcessedIDs.isEmpty {
                onProcessedDocumentIDs(protectedProcessedIDs)
            }
            let protectedFailedCount = partitioned.protected.count - protectedProcessedIDs.count
            if protectedFailedCount == 0 {
                onExitSelectionMode()
            }
            if let message = toastFormatter(protectedProcessedIDs.count, protectedFailedCount) {
                onShowToast(message)
            } else {
                onShowToast(CocoaError(.fileWriteUnknown).localizedDescription)
            }
        }
    }
}
