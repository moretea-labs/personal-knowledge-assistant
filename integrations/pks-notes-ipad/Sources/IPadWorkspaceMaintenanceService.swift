import Foundation
import LeafspanShared

struct IPadWorkspaceDeferredIndexResult: Sendable {
    let entries: [LeafspanSearchEntry]
    let tagIndex: LeafspanTagIndex
    let templates: [LeafspanNoteTemplate]
    let conflicts: [LeafspanCloudConflictItem]?
}

enum IPadWorkspaceMaintenanceService {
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

    static func resolveCloudConflict(
        _ item: LeafspanCloudConflictItem,
        strategy: LeafspanCloudConflictResolutionStrategy,
        workspaceRoot: URL?
    ) async throws -> URL? {
        try await Task.detached(priority: .userInitiated) { () -> URL? in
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
        }.value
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
}
