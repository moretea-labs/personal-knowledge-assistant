import Foundation
import LeafspanShared

struct IPadWorkspaceDeferredIndexResult: Sendable {
    let entries: [LeafspanSearchEntry]
    let tagIndex: LeafspanTagIndex
    let templates: [LeafspanNoteTemplate]
    let conflicts: [LeafspanCloudConflictItem]?
}

enum IPadWorkspaceMaintenanceService {
    enum ConflictResolutionError: Error, Equatable {
        case aborted
    }

    struct ConflictResolutionFollowUp: Sendable, Equatable {
        let copyURL: URL?
        let keptCopyURL: URL?
        let restoredOriginalURL: URL?
    }

    struct WorkspaceSearchWorkerResult: Sendable {
        let builtEntries: [LeafspanSearchEntry]?
        let result: LeafspanWorkspaceSearch.Result
    }

    @MainActor
    static func scanStorageInventory(workspaceRoot: URL?) async -> LeafspanStorageInventorySnapshot {
        let roots = workspaceRoot.map { [$0] } ?? []
        let cacheDirs = IPadShelfThumbnailCache.shared.cacheDirectoryURL.map { [$0] } ?? []
        return await Task.detached(priority: .utility) {
            LeafspanStorageInventoryScanner.scan(
                workspaceRoots: roots,
                cacheDirectories: cacheDirs
            )
        }.value
    }

    @MainActor
    static func clearRebuildableCaches(workspaceRoot: URL?) async -> UInt64 {
        let roots = workspaceRoot.map { [$0] } ?? []
        let cacheDirs = IPadShelfThumbnailCache.shared.cacheDirectoryURL.map { [$0] } ?? []
        IPadShelfThumbnailCache.shared.clearMemoryCaches()
        URLCache.shared.removeAllCachedResponses()
        LeafspanResourceGovernor.shared.updateMemoryPressure(.critical)
        LeafspanResourceGovernor.shared.updateMemoryPressure(.normal)
        return await Task.detached(priority: .utility) {
            LeafspanTempAndCacheCleaner.clearRebuildableCaches(
                cacheDirectories: cacheDirs,
                workspaceRoots: roots
            )
        }.value
    }

    static func scanCloudConflicts(workspaceRoot: URL?) async -> [LeafspanCloudConflictItem] {
        guard let workspaceRoot else { return [] }
        return await Task.detached(priority: .utility) {
            LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: workspaceRoot)
        }.value
    }

    @MainActor
    static func resolveCloudConflict(
        _ item: LeafspanCloudConflictItem,
        strategy: LeafspanCloudConflictResolutionStrategy,
        workspaceRoot: URL?,
        canMutate: (@MainActor () -> Bool)? = nil
    ) async throws -> URL? {
        if let canMutate, !canMutate() {
            throw ConflictResolutionError.aborted
        }
        let copyURL: URL? = item.kind == .conflictCopy ? item.url.standardizedFileURL : nil
        let targetOriginalURL = targetOriginalURL(for: item)

        await flushAffectedConflictDocuments(copyURL: copyURL, targetOriginalURL: targetOriginalURL)

        if let canMutate, !canMutate() {
            throw ConflictResolutionError.aborted
        }

        let removesCopy = (copyURL != nil) && !isKeepBothStrategy(strategy)
        let mdDeletion = removesCopy ? copyURL.map { IPadMarkdownSaveCoordinator.shared.prepareDeletion(at: $0) } : nil
        let inkDeletion = removesCopy ? copyURL.map { IPadInkPackageSaveCoordinator.shared.prepareDeletion(at: $0) } : nil
        let mutatesTarget = isReplaceOriginalStrategy(strategy)

        let resultURL = try await executeSerializedConflictResolution(
            item: item,
            strategy: strategy,
            workspaceRoot: workspaceRoot,
            targetOriginalURL: targetOriginalURL,
            mutatesTarget: mutatesTarget
        )

        if let mdDeletion { IPadMarkdownSaveCoordinator.shared.commitDeletion(mdDeletion) }
        if let inkDeletion { IPadInkPackageSaveCoordinator.shared.commitDeletion(inkDeletion) }
        if let copyURL { IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: copyURL) }
        if let targetOriginalURL { IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: targetOriginalURL) }
        if isKeepBothStrategy(strategy), let keptURL = resultURL {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: keptURL)
            IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: keptURL)
        }
        return resultURL
    }

    static func targetOriginalURL(for item: LeafspanCloudConflictItem) -> URL? {
        switch item.kind {
        case .conflictCopy:
            return LeafspanCloudConflictDetector.originalDocumentURL(forConflictCopy: item.url)?.standardizedFileURL
        case .unresolvedFileProviderVersions:
            return item.url.standardizedFileURL
        case .evictedPlaceholder:
            return nil
        }
    }

    @MainActor
    static func flushAffectedConflictDocuments(copyURL: URL?, targetOriginalURL: URL?) async {
        if let copyURL {
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(
                forURL: copyURL,
                kind: LeafspanDocumentKind(url: copyURL)
            )
        }
        if let targetOriginalURL, targetOriginalURL != copyURL {
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(
                forURL: targetOriginalURL,
                kind: LeafspanDocumentKind(url: targetOriginalURL)
            )
        }
    }

    private static func isKeepBothStrategy(_ strategy: LeafspanCloudConflictResolutionStrategy) -> Bool {
        if case .keepBoth = strategy { return true }
        return false
    }

    private static func isReplaceOriginalStrategy(_ strategy: LeafspanCloudConflictResolutionStrategy) -> Bool {
        if case .keepConflictCopyAndArchiveCurrent = strategy { return true }
        return false
    }

    @MainActor
    private static func executeSerializedConflictResolution(
        item: LeafspanCloudConflictItem,
        strategy: LeafspanCloudConflictResolutionStrategy,
        workspaceRoot: URL?,
        targetOriginalURL: URL?,
        mutatesTarget: Bool
    ) async throws -> URL? {
        let operation: @Sendable () throws -> URL? = {
            if item.kind == .conflictCopy {
                return try LeafspanCloudConflictDetector.resolveStandaloneConflictCopy(
                    at: item.url,
                    strategy: strategy,
                    workspaceRoot: workspaceRoot
                )
            }
            return try LeafspanCloudConflictDetector.resolveConflict(
                at: item.url,
                strategy: strategy,
                workspaceRoot: workspaceRoot
            )
        }

        guard let targetOriginalURL else {
            return try await Task.detached(priority: .userInitiated) {
                try operation()
            }.value
        }

        switch LeafspanDocumentKind(url: targetOriginalURL) {
        case .markdown:
            return try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(
                at: targetOriginalURL,
                mutatesDocument: mutatesTarget
            ) { _ in
                try operation()
            }
        case .pdf:
            return try await IPadPDFWriteCoordinator.shared.performSerialized {
                try operation()
            }
        case .handwritten:
            return try await IPadInkPackageSaveCoordinator.shared.performSerializedMutation(at: targetOriginalURL) { _ in
                try operation()
            }
        case .folder, .image, .mindMap, .other:
            return try await Task.detached(priority: .userInitiated) {
                try operation()
            }.value
        }
    }

    static func requestCloudDownload(for url: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try LeafspanCloudConflictDetector.requestDownloadForEvictedItem(at: url)
        }.value
    }

    static func verifyIntegrity(workspaceRoot: URL) async -> (conflicts: [LeafspanCloudConflictItem], datalessCount: Int) {
        await Task.detached(priority: .utility) {
            let conflicts = LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: workspaceRoot)
            let datalessCount = conflicts.filter { $0.kind == .evictedPlaceholder }.count
            return (conflicts, datalessCount)
        }.value
    }

    static func buildDeferredIndex(
        documents: [LeafspanDocument],
        root: URL,
        existingEntries: [LeafspanSearchEntry],
        pruneCaches: Bool,
        validPaths: Set<String>,
        scanConflicts: Bool
    ) async -> IPadWorkspaceDeferredIndexResult? {
        try? await Task.sleep(for: .milliseconds(900))
        guard !Task.isCancelled else { return nil }
        let rootPath = root.standardizedFileURL.path
        let worker = Task.detached(priority: .background) {
            if pruneCaches {
                LeafspanWorkspaceSearchCache.shared.prune(underRoot: rootPath, keepingPaths: validPaths)
                IPadShelfThumbnailCache.shared.pruneStaleEntries(underRoot: rootPath, keepingPaths: validPaths)
            }
            let entries = LeafspanSearchEntry.entries(from: documents, reusing: existingEntries)
            let builtTagIndex = LeafspanTagIndex.build(from: documents, root: root)
            let discoveredTemplates = LeafspanTemplateKit.discoverTemplates(in: root)
            let conflicts = scanConflicts ? LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root) : nil
            return IPadWorkspaceDeferredIndexResult(
                entries: entries,
                tagIndex: builtTagIndex,
                templates: discoveredTemplates,
                conflicts: conflicts
            )
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    static func conflictResolutionFollowUp(
        item: LeafspanCloudConflictItem,
        strategy: LeafspanCloudConflictResolutionStrategy,
        resultURL: URL?
    ) -> ConflictResolutionFollowUp {
        let copyURL = item.kind == .conflictCopy ? item.url.standardizedFileURL : nil
        let keptCopyURL: URL? = if copyURL != nil, case .keepBoth = strategy {
            resultURL?.standardizedFileURL
        } else {
            nil
        }
        let restoredOriginalURL: URL? = if case .keepConflictCopyAndArchiveCurrent = strategy {
            targetOriginalURL(for: item)
        } else {
            nil
        }
        return ConflictResolutionFollowUp(
            copyURL: copyURL,
            keptCopyURL: keptCopyURL,
            restoredOriginalURL: restoredOriginalURL
        )
    }

    static func runWorkspaceSearch(
        entries: [LeafspanSearchEntry],
        fallbackDocuments: [LeafspanDocument],
        root: URL,
        query: String,
        protectedPaths: Set<String>
    ) -> WorkspaceSearchWorkerResult {
        let builtEntries: [LeafspanSearchEntry]?
        let effectiveEntries: [LeafspanSearchEntry]
        if entries.isEmpty && !fallbackDocuments.isEmpty {
            let generated = LeafspanSearchEntry.entries(from: fallbackDocuments)
            builtEntries = generated
            effectiveEntries = generated
        } else {
            builtEntries = nil
            effectiveEntries = entries
        }
        let searchableEntries = IPadLockedNotePrivacyPolicy.filterSearchEntries(
            effectiveEntries,
            protectedPaths: protectedPaths
        )
        let result = searchableEntries.isEmpty
            ? LeafspanWorkspaceSearch.Result()
            : LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
                entries: searchableEntries,
                root: root,
                query: query,
                cache: LeafspanWorkspaceSearchCache.shared
            )
        return WorkspaceSearchWorkerResult(builtEntries: builtEntries, result: result)
    }
}
