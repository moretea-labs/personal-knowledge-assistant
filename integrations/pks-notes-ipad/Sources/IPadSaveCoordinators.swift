import Foundation
import LeafspanShared
import UIKit

extension Notification.Name {
    static let leafspanMarkdownDidSave = Notification.Name("leafspan.ipad.markdownDidSave")
    static let leafspanInkPackageDidSave = Notification.Name("leafspan.ipad.inkPackageDidSave")
    static let leafspanDocumentFlushPendingEdits = Notification.Name("leafspan.ipad.documentFlushPendingEdits")
    static let leafspanDocumentDidRestore = Notification.Name("leafspan.ipad.documentDidRestore")
}

final class IPadMarkdownMemoryCache: @unchecked Sendable {
    static let shared = IPadMarkdownMemoryCache()

    private final class Box {
        let state: LeafspanMarkdownDocumentState
        init(_ state: LeafspanMarkdownDocumentState) { self.state = state }
    }

    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 16
        c.totalCostLimit = 8 * 1024 * 1024
        return c
    }()
    private let lock = NSLock()
    private var keysByPath: [String: Set<NSString>] = [:]
    private var latestByPath: [String: Box] = [:]
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.evictAll()
        }
    }

    private func cacheKey(for url: URL) -> NSString {
        let path = url.standardizedFileURL.path
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let modDate = attrs?[.modificationDate] as? Date
        let mtimeMs = Int64(((modDate?.timeIntervalSince1970 ?? 0) * 1000).rounded())
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return "\(path)#\(mtimeMs)#\(size)" as NSString
    }

    /// Zero-I/O cache lookup keyed solely by normalized path for SwiftUI `init()`.
    /// Disk freshness is reconciled asynchronously by `.task(id:)`.
    func cachedFast(for url: URL) -> LeafspanMarkdownDocumentState? {
        let path = url.standardizedFileURL.path
        lock.lock()
        let box = latestByPath[path]
        lock.unlock()
        return box?.state
    }

    private func validatedCacheKey(for url: URL) -> NSString? {
        guard !IPadCoordinatedFileReader.isEvictedPlaceholder(at: url) else {
            return nil
        }
        let path = url.standardizedFileURL.path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let modDate = attrs[.modificationDate] as? Date,
              let size = (attrs[.size] as? NSNumber)?.int64Value else {
            return nil
        }
        let mtimeMs = Int64((modDate.timeIntervalSince1970 * 1000).rounded())
        return "\(path)#\(mtimeMs)#\(size)" as NSString
    }

    func cached(for url: URL) -> LeafspanMarkdownDocumentState? {
        cache.object(forKey: cacheKey(for: url))?.state
    }

    /// Returns a cached document only when the file is locally materialized and
    /// its on-disk modification timestamp and byte size match the cached entry.
    func cachedIfFresh(for url: URL) -> LeafspanMarkdownDocumentState? {
        guard let key = validatedCacheKey(for: url) else {
            return nil
        }
        return cache.object(forKey: key)?.state
    }

    func store(_ state: LeafspanMarkdownDocumentState, for url: URL) {
        let path = url.standardizedFileURL.path
        let key = cacheKey(for: url)
        let box = Box(state)
        let cost = max(1, state.draft.utf8.count)
        cache.setObject(box, forKey: key, cost: cost)
        lock.lock()
        keysByPath[path, default: []].insert(key)
        if latestByPath.count >= 16, latestByPath[path] == nil {
            latestByPath.removeAll(keepingCapacity: true)
        }
        latestByPath[path] = box
        lock.unlock()
    }

    func invalidate(url: URL) {
        let path = url.standardizedFileURL.path
        lock.lock()
        let keys = keysByPath.removeValue(forKey: path) ?? []
        latestByPath.removeValue(forKey: path)
        lock.unlock()
        for key in keys {
            cache.removeObject(forKey: key)
        }
    }

    func invalidateSubtree(url: URL) {
        let stdURL = url.standardizedFileURL
        let stdPath = stdURL.path
        let canonicalPath = stdURL.resolvingSymlinksInPath().standardizedFileURL.path
        let candidates = Set([stdPath, canonicalPath])
        let prefixes = candidates.map { $0 == "/" ? "/" : ($0.hasSuffix("/") ? $0 : $0 + "/") }

        lock.lock()
        let matchingPaths = Set(keysByPath.keys).union(latestByPath.keys).filter { path in
            candidates.contains(path) || prefixes.contains(where: { path.hasPrefix($0) })
        }
        var keysToRemove: [NSString] = []
        for path in matchingPaths {
            if let keys = keysByPath.removeValue(forKey: path) {
                keysToRemove.append(contentsOf: keys)
            }
            latestByPath.removeValue(forKey: path)
        }
        lock.unlock()

        for key in keysToRemove {
            cache.removeObject(forKey: key)
        }
    }

    func evictAll() {
        cache.removeAllObjects()
        lock.lock()
        keysByPath.removeAll()
        latestByPath.removeAll()
        lock.unlock()
    }
}

struct IPadMarkdownLoadResult: Sendable {
    let state: LeafspanMarkdownDocumentState
    let usedFreshCache: Bool
}

enum IPadMarkdownDocumentLoader {
    static func load(
        from url: URL,
        bypassCache: Bool
    ) async throws -> IPadMarkdownLoadResult {
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: url)
        try Task.checkCancellation()
        return try await Task.detached(priority: .userInitiated) {
            if !bypassCache,
               let cachedFresh = IPadMarkdownMemoryCache.shared.cachedIfFresh(for: url) {
                return IPadMarkdownLoadResult(state: cachedFresh, usedFreshCache: true)
            }
            let diskState = try LeafspanPerfSignpost.measure(.markdownLoad, label: "IPadMarkdownLoad") {
                try IPadCoordinatedFileReader.loadMarkdown(from: url)
            }.value
            return IPadMarkdownLoadResult(state: diskState, usedFreshCache: false)
        }.value
    }
}

private enum IPadSaveCoordinatorPathMatcher {
    struct Scope {
        let stdURL: URL
        let stdPath: String
        let canonicalPath: String
        let stdPrefix: String
        let canonicalPrefix: String

        init(url: URL) {
            let std = url.standardizedFileURL
            let can = std.resolvingSymlinksInPath().standardizedFileURL
            self.stdURL = std
            self.stdPath = std.path
            self.canonicalPath = can.path
            self.stdPrefix = std.path == "/" ? "/" : std.path + "/"
            self.canonicalPrefix = can.path == "/" ? "/" : can.path + "/"
        }

        func matches(_ key: String) -> Bool {
            key == canonicalPath
                || key == stdPath
                || key.hasPrefix(canonicalPrefix)
                || key.hasPrefix(stdPrefix)
        }

        func matchesTarget(_ url: URL) -> Bool {
            let target = Scope(url: url)
            return matches(target.canonicalPath) || matches(target.stdPath)
        }

        func containsOrEquals(createdURL: URL) -> Bool {
            let created = Scope(url: createdURL)
            if created.canonicalPath == canonicalPath || created.stdPath == stdPath {
                return true
            }
            return canonicalPath.hasPrefix(created.canonicalPrefix) || stdPath.hasPrefix(created.stdPrefix)
        }
    }

    static func key(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL.path
    }

    static func rebasedURL(
        for entryURL: URL,
        from oldScope: Scope,
        to newRootURL: URL
    ) -> URL {
        if let rebased = LeafspanWorkspacePathUtilities.rebasedURL(
            for: entryURL,
            oldRoot: oldScope.stdURL,
            newRoot: newRootURL.standardizedFileURL
        ) {
            return rebased
        }
        let canonicalOld = URL(fileURLWithPath: oldScope.canonicalPath)
        let canonicalEntry = entryURL.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        if let rebased = LeafspanWorkspacePathUtilities.rebasedURL(
            for: canonicalEntry,
            oldRoot: canonicalOld,
            newRoot: newRootURL.standardizedFileURL
        ) {
            return rebased
        }
        return newRootURL.standardizedFileURL
    }

    static func removeGhost(_ ghostURL: URL, pruningEmptyAncestorsUpTo rootURL: URL?) {
        let fm = FileManager.default
        if fm.fileExists(atPath: ghostURL.path) {
            try? fm.removeItem(at: ghostURL)
        }
        guard let rootURL else { return }
        let rootPath = rootURL.standardizedFileURL.path
        var dir = ghostURL.deletingLastPathComponent().standardizedFileURL
        while dir.path == rootPath || dir.path.hasPrefix(rootPath == "/" ? "/" : rootPath + "/") {
            guard let contents = try? fm.contentsOfDirectory(atPath: dir.path), contents.isEmpty else {
                break
            }
            try? fm.removeItem(at: dir)
            if dir.path == rootPath { break }
            dir = dir.deletingLastPathComponent().standardizedFileURL
        }
    }
}

private struct IPadDeletionFence {
    let token: UUID
    let ghostURL: URL
    let rootDeletedURL: URL?
}

/// Serializes Markdown saves and coordinated reads/tag mutations per canonical
/// file path so closing/reopening a note or editing tags never races an
/// in-flight background write, and fences delete/rename/move against resurrection.
@MainActor
final class IPadMarkdownSaveCoordinator {
    static let shared = IPadMarkdownSaveCoordinator()

    struct RelocationPreparation {
        fileprivate let oldScope: IPadSaveCoordinatorPathMatcher.Scope
        fileprivate let newURL: URL
    }

    struct DeletionPreparation {
        fileprivate let scope: IPadSaveCoordinatorPathMatcher.Scope
    }

    private struct Entry {
        let id: UUID
        let targetURL: URL
        let task: Task<Void, Never>
    }

    private struct OwnWriteRecord {
        let expectedPriorModifiedAt: Date?
        let writtenModifiedAt: Date?
    }

    private var inFlightByPath: [String: Entry] = [:]
    private var lastOwnWriteByPath: [String: OwnWriteRecord] = [:]
    private var pendingSnapshotByPath: [String: (url: URL, snapshot: LeafspanMarkdownDocumentState)] = [:]
    private var activeWorkerByPath: [String: (entryID: UUID, task: Task<LeafspanMarkdownDocumentState, Error>)] = [:]
    private var generationByPath: [String: UInt64] = [:]
    private var activeDeletionFences: [String: IPadDeletionFence] = [:]

    private static func key(for url: URL) -> String {
        IPadSaveCoordinatorPathMatcher.key(for: url)
    }

    func clearDeletionFence(at url: URL) {
        let createdScope = IPadSaveCoordinatorPathMatcher.Scope(url: url)
        let keysToClear = activeDeletionFences.keys.filter { key in
            guard let fence = activeDeletionFences[key] else { return false }
            return createdScope.matches(key)
                || createdScope.matchesTarget(fence.ghostURL)
                || IPadSaveCoordinatorPathMatcher.Scope(url: fence.ghostURL).containsOrEquals(createdURL: url)
        }
        for key in keysToClear {
            activeDeletionFences.removeValue(forKey: key)
        }
    }

    func prepareDeletion(at url: URL) -> DeletionPreparation {
        DeletionPreparation(scope: IPadSaveCoordinatorPathMatcher.Scope(url: url))
    }

    func commitDeletion(_ preparation: DeletionPreparation) {
        let scope = preparation.scope
        IPadMarkdownMemoryCache.shared.invalidateSubtree(url: scope.stdURL)
        let matchingKeys = Set(inFlightByPath.keys)
            .union(pendingSnapshotByPath.keys)
            .union(activeWorkerByPath.keys)
            .filter { scope.matches($0) }

        for key in matchingKeys {
            generationByPath[key, default: 0] &+= 1
            activeWorkerByPath.removeValue(forKey: key)?.task.cancel()
            let pendingURL = pendingSnapshotByPath.removeValue(forKey: key)?.url
            lastOwnWriteByPath.removeValue(forKey: key)

            if let entry = inFlightByPath[key] {
                let ghostURL = pendingURL ?? entry.targetURL
                scheduleGhostCleanup(key: key, entryTask: entry.task, ghostURL: ghostURL, scope: scope)
            }
        }
    }

    func prepareRelocation(from oldURL: URL, to newURL: URL) -> RelocationPreparation {
        RelocationPreparation(
            oldScope: IPadSaveCoordinatorPathMatcher.Scope(url: oldURL),
            newURL: newURL.standardizedFileURL
        )
    }

    func finishRelocation(_ preparation: RelocationPreparation) {
        let oldScope = preparation.oldScope
        let newRootURL = preparation.newURL
        IPadMarkdownMemoryCache.shared.invalidateSubtree(url: oldScope.stdURL)
        IPadMarkdownMemoryCache.shared.invalidateSubtree(url: newRootURL)
        clearDeletionFence(at: newRootURL)

        let matchingKeys = Set(inFlightByPath.keys)
            .union(pendingSnapshotByPath.keys)
            .union(activeWorkerByPath.keys)
            .filter { oldScope.matches($0) }

        var pendingToReplay: [(url: URL, snapshot: LeafspanMarkdownDocumentState)] = []
        for key in matchingKeys {
            let pending = pendingSnapshotByPath.removeValue(forKey: key)
            generationByPath[key, default: 0] &+= 1
            activeWorkerByPath.removeValue(forKey: key)?.task.cancel()
            lastOwnWriteByPath.removeValue(forKey: key)

            let oldEntryURL = pending?.url ?? inFlightByPath[key]?.targetURL
            if let entry = inFlightByPath[key], let ghostURL = oldEntryURL {
                scheduleGhostCleanup(key: key, entryTask: entry.task, ghostURL: ghostURL, scope: oldScope)
            }

            if var snapshot = pending?.snapshot, let oldEntryURL {
                let migratedURL = IPadSaveCoordinatorPathMatcher.rebasedURL(
                    for: oldEntryURL,
                    from: oldScope,
                    to: newRootURL
                )
                snapshot.rebindFileURL(migratedURL)
                if let currentMod = (try? FileManager.default.attributesOfItem(atPath: migratedURL.path)[.modificationDate]) as? Date {
                    snapshot.advanceDiskModifiedAt(currentMod)
                }
                pendingToReplay.append((migratedURL, snapshot))
            }
        }

        for item in pendingToReplay {
            enqueueSave(item.snapshot, for: item.url)
        }
    }

    private func scheduleGhostCleanup(
        key: String,
        entryTask: Task<Void, Never>,
        ghostURL: URL,
        scope: IPadSaveCoordinatorPathMatcher.Scope
    ) {
        let rootDeletedURL = ghostURL.standardizedFileURL.path == scope.stdPath ? nil : scope.stdURL
        let token = UUID()
        activeDeletionFences[key] = IPadDeletionFence(
            token: token,
            ghostURL: ghostURL,
            rootDeletedURL: rootDeletedURL
        )
        Task { @MainActor [weak self] in
            await entryTask.value
            guard let self, self.activeDeletionFences[key]?.token == token else { return }
            self.activeDeletionFences.removeValue(forKey: key)
            IPadSaveCoordinatorPathMatcher.removeGhost(ghostURL, pruningEmptyAncestorsUpTo: rootDeletedURL)
        }
    }

    /// Synchronously primes the in-memory Markdown cache with `snapshot` and
    /// schedules a serialized disk write for `url`.
    @discardableResult
    func enqueueSave(
        _ snapshot: LeafspanMarkdownDocumentState,
        for url: URL,
        onComplete: (@MainActor (Result<LeafspanMarkdownDocumentState, Error>) -> Void)? = nil
    ) -> Task<Void, Never> {
        let targetURL = url.standardizedFileURL
        let pathKey = Self.key(for: targetURL)
        clearDeletionFence(at: targetURL)
        IPadMarkdownMemoryCache.shared.store(snapshot, for: targetURL)

        let enqueuedGeneration = generationByPath[pathKey, default: 0]
        pendingSnapshotByPath[pathKey] = (targetURL, snapshot)

        return enqueueSerialized(pathKey: pathKey, targetURL: targetURL) { [weak self] entryID in
            guard let self, self.generationByPath[pathKey, default: 0] == enqueuedGeneration else { return }
            await self.runSaveWorker(
                snapshot: snapshot,
                targetURL: targetURL,
                pathKey: pathKey,
                entryID: entryID,
                enqueuedGeneration: enqueuedGeneration,
                onComplete: onComplete
            )
        }
    }

    private func runSaveWorker(
        snapshot: LeafspanMarkdownDocumentState,
        targetURL: URL,
        pathKey: String,
        entryID: UUID,
        enqueuedGeneration: UInt64,
        onComplete: (@MainActor (Result<LeafspanMarkdownDocumentState, Error>) -> Void)?
    ) async {
        var effectiveSnapshot = snapshot
        if let ownRecord = lastOwnWriteByPath[pathKey],
           effectiveSnapshot.diskModifiedAt == ownRecord.expectedPriorModifiedAt {
            effectiveSnapshot.advanceDiskModifiedAt(ownRecord.writtenModifiedAt)
        }
        let bgToken = IPadBackgroundTaskGuard.begin(named: "com.moretea.pks.notes.save.markdown")
        defer { bgToken.end() }
        let worker = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try LeafspanMarkdownFileIO.save(effectiveSnapshot, to: targetURL)
        }
        activeWorkerByPath[pathKey] = (entryID, worker)
        defer {
            if activeWorkerByPath[pathKey]?.entryID == entryID {
                activeWorkerByPath.removeValue(forKey: pathKey)
            }
        }
        do {
            var isInitialAttempt = true
            let saved = try await IPadTransientSaveRetryPolicy.default.execute(
                shouldContinue: { [weak self] in
                    guard let self else { return false }
                    return self.generationByPath[pathKey, default: 0] == enqueuedGeneration
                }
            ) {
                if isInitialAttempt {
                    isInitialAttempt = false
                    return try await worker.value
                }
                let retryWorker = Task.detached(priority: .utility) {
                    try Task.checkCancellation()
                    return try LeafspanMarkdownFileIO.save(effectiveSnapshot, to: targetURL)
                }
                self.activeWorkerByPath[pathKey] = (entryID, retryWorker)
                return try await retryWorker.value
            }
            guard generationByPath[pathKey, default: 0] == enqueuedGeneration else { return }
            if saved.lastConflictCopyURL == nil {
                lastOwnWriteByPath[pathKey] = OwnWriteRecord(
                    expectedPriorModifiedAt: snapshot.diskModifiedAt,
                    writtenModifiedAt: saved.diskModifiedAt
                )
            }
            IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
            IPadMarkdownMemoryCache.shared.invalidate(url: targetURL)
            IPadMarkdownMemoryCache.shared.store(saved, for: targetURL)
            LeafspanWorkspaceSearchCache.shared.invalidate(path: targetURL.path)
            NotificationCenter.default.post(name: .leafspanMarkdownDidSave, object: targetURL)
            if let conflictURL = saved.lastConflictCopyURL {
                NotificationCenter.default.post(name: .leafspanMarkdownDidSave, object: conflictURL.standardizedFileURL)
            }
            onComplete?(.success(saved))
        } catch is CancellationError {
            return
        } catch {
            guard generationByPath[pathKey, default: 0] == enqueuedGeneration else { return }
            onComplete?(.failure(error))
        }
    }

    func waitForPendingSaves(at url: URL) async {
        let pathKey = Self.key(for: url)
        while let current = inFlightByPath[pathKey] {
            await current.task.value
        }
    }

    func performSerializedMutation<T: Sendable>(
        at url: URL,
        mutatesDocument: Bool = true,
        shouldExecute: (@MainActor () -> Bool)? = nil,
        operation: @escaping @Sendable (URL) throws -> T
    ) async throws -> T {
        let targetURL = url.standardizedFileURL
        let pathKey = Self.key(for: targetURL)
        let enqueuedGeneration = generationByPath[pathKey, default: 0]
        var outcome: Result<T, Error>!
        let barrier = enqueueSerialized(pathKey: pathKey, targetURL: targetURL) { [weak self] _ in
            guard let self, self.generationByPath[pathKey, default: 0] == enqueuedGeneration else {
                outcome = .failure(CancellationError())
                return
            }
            if let shouldExecute, !shouldExecute() {
                outcome = .failure(CancellationError())
                return
            }
            do {
                let value = try await Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try operation(targetURL)
                }.value
                guard self.generationByPath[pathKey, default: 0] == enqueuedGeneration else {
                    outcome = .failure(CancellationError())
                    return
                }
                if mutatesDocument {
                    IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
                    IPadMarkdownMemoryCache.shared.invalidate(url: targetURL)
                    LeafspanWorkspaceSearchCache.shared.invalidate(path: targetURL.path)
                    NotificationCenter.default.post(name: .leafspanMarkdownDidSave, object: targetURL)
                }
                outcome = .success(value)
            } catch {
                outcome = .failure(error)
            }
        }
        await barrier.value
        return try outcome.get()
    }

    @discardableResult
    private func enqueueSerialized(
        pathKey: String,
        targetURL: URL,
        work: @escaping @MainActor (UUID) async -> Void
    ) -> Task<Void, Never> {
        let previous = inFlightByPath[pathKey]?.task
        let entryID = UUID()
        let task = Task { @MainActor [weak self] in
            if let previous {
                await previous.value
            }
            defer {
                if self?.inFlightByPath[pathKey]?.id == entryID {
                    self?.inFlightByPath.removeValue(forKey: pathKey)
                    self?.lastOwnWriteByPath.removeValue(forKey: pathKey)
                    self?.pendingSnapshotByPath.removeValue(forKey: pathKey)
                }
            }
            await work(entryID)
        }
        inFlightByPath[pathKey] = Entry(id: entryID, targetURL: targetURL, task: task)
        return task
    }
}

/// Serializes `.leafnote` package writes per canonical bundle path across view
/// instances so closing, swapping panes, or quickly reopening a handwritten
/// note never races an in-flight payload or descriptor save.
@MainActor
final class IPadInkPackageSaveCoordinator {
    static let shared = IPadInkPackageSaveCoordinator()

    struct RelocationPreparation {
        fileprivate let oldScope: IPadSaveCoordinatorPathMatcher.Scope
        fileprivate let newURL: URL
    }

    struct DeletionPreparation {
        fileprivate let scope: IPadSaveCoordinatorPathMatcher.Scope
    }

    private struct Entry {
        let id: UUID
        let targetURL: URL
        let task: Task<Void, Never>
        var isExecuting: Bool = false
    }

    private var inFlightByPath: [String: Entry] = [:]
    private var generationByPath: [String: UInt64] = [:]
    private var relocatedURLByPath: [String: URL] = [:]
    private var activeDeletionFences: [String: IPadDeletionFence] = [:]

    private static func key(for url: URL) -> String {
        IPadSaveCoordinatorPathMatcher.key(for: url)
    }

    func clearDeletionFence(at url: URL) {
        let createdScope = IPadSaveCoordinatorPathMatcher.Scope(url: url)
        let keysToClear = activeDeletionFences.keys.filter { key in
            guard let fence = activeDeletionFences[key] else { return false }
            return createdScope.matches(key)
                || createdScope.matchesTarget(fence.ghostURL)
                || IPadSaveCoordinatorPathMatcher.Scope(url: fence.ghostURL).containsOrEquals(createdURL: url)
        }
        for key in keysToClear {
            activeDeletionFences.removeValue(forKey: key)
        }
    }

    func prepareDeletion(at url: URL) -> DeletionPreparation {
        DeletionPreparation(scope: IPadSaveCoordinatorPathMatcher.Scope(url: url))
    }

    func commitDeletion(_ preparation: DeletionPreparation) {
        let scope = preparation.scope
        let matchingKeys = Set(inFlightByPath.keys)
            .union(relocatedURLByPath.keys)
            .filter { key in
                scope.matches(key) || (relocatedURLByPath[key].map { scope.matchesTarget($0) } ?? false)
            }

        for key in matchingKeys {
            generationByPath[key, default: 0] &+= 1
            let relocatedTarget = relocatedURLByPath.removeValue(forKey: key)
            if let entry = inFlightByPath[key] {
                scheduleGhostCleanup(
                    key: key,
                    entryTask: entry.task,
                    ghostURL: relocatedTarget ?? entry.targetURL,
                    scope: scope
                )
            }
        }
    }

    func prepareRelocation(from oldURL: URL, to newURL: URL) -> RelocationPreparation {
        RelocationPreparation(
            oldScope: IPadSaveCoordinatorPathMatcher.Scope(url: oldURL),
            newURL: newURL.standardizedFileURL
        )
    }

    func finishRelocation(_ preparation: RelocationPreparation) {
        let oldScope = preparation.oldScope
        let newRootURL = preparation.newURL
        clearDeletionFence(at: newRootURL)

        let matchingKeys = Set(inFlightByPath.keys)
            .union(relocatedURLByPath.keys)
            .filter { key in
                oldScope.matches(key) || (relocatedURLByPath[key].map { oldScope.matchesTarget($0) } ?? false)
            }

        for key in matchingKeys {
            let sourceURL = relocatedURLByPath[key] ?? inFlightByPath[key]?.targetURL
            guard let sourceURL else { continue }
            relocatedURLByPath[key] = IPadSaveCoordinatorPathMatcher.rebasedURL(
                for: sourceURL,
                from: oldScope,
                to: newRootURL
            )
            if let entry = inFlightByPath[key], entry.isExecuting {
                scheduleGhostCleanup(
                    key: key,
                    entryTask: entry.task,
                    ghostURL: entry.targetURL,
                    scope: oldScope
                )
            }
        }
    }

    private func scheduleGhostCleanup(
        key: String,
        entryTask: Task<Void, Never>,
        ghostURL: URL,
        scope: IPadSaveCoordinatorPathMatcher.Scope
    ) {
        let rootDeletedURL = ghostURL.standardizedFileURL.path == scope.stdPath ? nil : scope.stdURL
        let token = UUID()
        activeDeletionFences[key] = IPadDeletionFence(
            token: token,
            ghostURL: ghostURL,
            rootDeletedURL: rootDeletedURL
        )
        Task { @MainActor [weak self] in
            await entryTask.value
            guard let self, self.activeDeletionFences[key]?.token == token else { return }
            self.activeDeletionFences.removeValue(forKey: key)
            IPadSaveCoordinatorPathMatcher.removeGhost(ghostURL, pruningEmptyAncestorsUpTo: rootDeletedURL)
        }
    }

    @discardableResult
    func enqueueWrite(
        for url: URL,
        write: @escaping @MainActor () async throws -> Void,
        onError: (@MainActor (Error) -> Void)? = nil
    ) -> Task<Void, Never> {
        enqueueWrite(for: url, write: { _ in try await write() }, onError: onError)
    }

    @discardableResult
    func enqueueWrite(
        for url: URL,
        write: @escaping @MainActor (URL) async throws -> Void,
        onError: (@MainActor (Error) -> Void)? = nil
    ) -> Task<Void, Never> {
        let targetURL = url.standardizedFileURL
        let pathKey = Self.key(for: targetURL)
        clearDeletionFence(at: targetURL)
        let enqueuedGeneration = generationByPath[pathKey, default: 0]
        let previous = inFlightByPath[pathKey]?.task
        let entryID = UUID()
        let task = Task { @MainActor [weak self] in
            if let previous {
                await previous.value
            }
            defer {
                if self?.inFlightByPath[pathKey]?.id == entryID {
                    self?.inFlightByPath.removeValue(forKey: pathKey)
                    self?.relocatedURLByPath.removeValue(forKey: pathKey)
                }
            }
            guard let self, self.generationByPath[pathKey, default: 0] == enqueuedGeneration else { return }
            await self.executeWrite(
                targetURL: targetURL,
                pathKey: pathKey,
                enqueuedGeneration: enqueuedGeneration,
                write: write,
                onError: onError
            )
        }
        inFlightByPath[pathKey] = Entry(id: entryID, targetURL: targetURL, task: task)
        return task
    }

    private func executeWrite(
        targetURL: URL,
        pathKey: String,
        enqueuedGeneration: UInt64,
        write: @escaping @MainActor (URL) async throws -> Void,
        onError: (@MainActor (Error) -> Void)?
    ) async {
        let bgToken = IPadBackgroundTaskGuard.begin(named: "com.moretea.pks.notes.save.inkPackage")
        defer { bgToken.end() }
        let resolvedAtStart = relocatedURLByPath[pathKey] ?? targetURL
        inFlightByPath[pathKey]?.isExecuting = true
        let writeWithRetry: @MainActor (URL) async throws -> Void = { [weak self] destination in
            try await IPadTransientSaveRetryPolicy.default.execute(
                shouldContinue: {
                    guard let self else { return false }
                    return self.generationByPath[pathKey, default: 0] == enqueuedGeneration
                }
            ) {
                try await write(destination)
            }
        }
        do {
            try await writeWithRetry(resolvedAtStart)
            guard generationByPath[pathKey, default: 0] == enqueuedGeneration else { return }
            if let relocatedAfter = relocatedURLByPath[pathKey],
               relocatedAfter.standardizedFileURL != resolvedAtStart.standardizedFileURL {
                try await writeWithRetry(relocatedAfter)
                guard generationByPath[pathKey, default: 0] == enqueuedGeneration else { return }
                IPadShelfThumbnailCache.shared.invalidate(url: relocatedAfter)
                LeafspanWorkspaceSearchCache.shared.invalidateSubtree(path: relocatedAfter.path)
                NotificationCenter.default.post(name: .leafspanInkPackageDidSave, object: relocatedAfter.standardizedFileURL)
            } else {
                IPadShelfThumbnailCache.shared.invalidate(url: resolvedAtStart)
                LeafspanWorkspaceSearchCache.shared.invalidateSubtree(path: resolvedAtStart.path)
                NotificationCenter.default.post(name: .leafspanInkPackageDidSave, object: resolvedAtStart.standardizedFileURL)
            }
        } catch is CancellationError {
            return
        } catch {
            guard generationByPath[pathKey, default: 0] == enqueuedGeneration else { return }
            if let relocatedAfter = relocatedURLByPath[pathKey],
               relocatedAfter.standardizedFileURL != resolvedAtStart.standardizedFileURL {
                do {
                    try await writeWithRetry(relocatedAfter)
                    guard generationByPath[pathKey, default: 0] == enqueuedGeneration else { return }
                    IPadShelfThumbnailCache.shared.invalidate(url: relocatedAfter)
                    LeafspanWorkspaceSearchCache.shared.invalidateSubtree(path: relocatedAfter.path)
                    NotificationCenter.default.post(name: .leafspanInkPackageDidSave, object: relocatedAfter.standardizedFileURL)
                } catch is CancellationError {
                    return
                } catch {
                    onError?(error)
                }
            } else {
                onError?(error)
            }
        }
    }

    func waitForPendingWrites(at url: URL) async {
        let pathKey = Self.key(for: url)
        while let current = inFlightByPath[pathKey] {
            await current.task.value
        }
    }

    func performSerializedMutation<T: Sendable>(
        at url: URL,
        operation: @escaping @Sendable (URL) throws -> T
    ) async throws -> T {
        let targetURL = url.standardizedFileURL
        let pathKey = Self.key(for: targetURL)
        let enqueuedGeneration = generationByPath[pathKey, default: 0]
        var outcome: Result<T, Error> = .failure(CancellationError())
        var hasExecuted = false
        let task = enqueueWrite(for: targetURL) { resolvedURL in
            guard !hasExecuted else { return }
            hasExecuted = true
            guard self.generationByPath[pathKey, default: 0] == enqueuedGeneration else {
                outcome = .failure(CancellationError())
                return
            }
            do {
                let value = try await Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try operation(resolvedURL)
                }.value
                outcome = .success(value)
            } catch {
                outcome = .failure(error)
            }
        }
        await task.value
        return try outcome.get()
    }
}

@MainActor
enum IPadWorkspaceSaveLifecycle {
    static func clearDeletionFences(at url: URL) {
        IPadMarkdownSaveCoordinator.shared.clearDeletionFence(at: url)
        IPadInkPackageSaveCoordinator.shared.clearDeletionFence(at: url)
    }

    static func invalidateAllCachesSubtree(at url: URL) {
        let std = url.standardizedFileURL
        IPadShelfThumbnailCache.shared.invalidateSubtree(url: std)
        LeafspanWorkspaceSearchCache.shared.invalidateSubtree(path: std.path)
        IPadMarkdownMemoryCache.shared.invalidateSubtree(url: std)
        IPadPDFDocumentMemoryCache.shared.invalidateSubtree(url: std)
        IPadExternalMindMapImportDraftCache.shared.invalidateSubtree(url: std)
    }

    static func flushPendingEditsBeforeRelocation(inScope url: URL) {
        NotificationCenter.default.post(
            name: .leafspanDocumentFlushPendingEdits,
            object: url.standardizedFileURL,
            userInfo: ["isRelocation": true]
        )
    }

    static func performRelocation(from oldURL: URL, to newURL: URL) throws {
        flushPendingEditsBeforeRelocation(inScope: oldURL)
        let mdRelocation = IPadMarkdownSaveCoordinator.shared.prepareRelocation(from: oldURL, to: newURL)
        let inkRelocation = IPadInkPackageSaveCoordinator.shared.prepareRelocation(from: oldURL, to: newURL)
        try LeafspanCoordinatedFileIO.coordinatedMove(from: oldURL, to: newURL)
        IPadMarkdownSaveCoordinator.shared.finishRelocation(mdRelocation)
        IPadInkPackageSaveCoordinator.shared.finishRelocation(inkRelocation)
    }

    static func performDeletion(at url: URL) throws {
        let mdDeletion = IPadMarkdownSaveCoordinator.shared.prepareDeletion(at: url)
        let inkDeletion = IPadInkPackageSaveCoordinator.shared.prepareDeletion(at: url)
        try LeafspanCoordinatedFileIO.coordinatedRemove(at: url)
        IPadMarkdownSaveCoordinator.shared.commitDeletion(mdDeletion)
        IPadInkPackageSaveCoordinator.shared.commitDeletion(inkDeletion)
    }

    @discardableResult
    static func performMoveToTrash(
        at url: URL,
        kind: LeafspanDocumentKind,
        workspaceRoot: URL,
        lockedRelativePaths: [String] = []
    ) throws -> LeafspanTrashedDocument {
        let mdDeletion = IPadMarkdownSaveCoordinator.shared.prepareDeletion(at: url)
        let inkDeletion = IPadInkPackageSaveCoordinator.shared.prepareDeletion(at: url)
        let trashed = try LeafspanDocumentTrashManager.moveToTrash(
            itemURL: url,
            kind: kind,
            workspaceRoot: workspaceRoot,
            lockedRelativePaths: lockedRelativePaths
        )
        IPadMarkdownSaveCoordinator.shared.commitDeletion(mdDeletion)
        IPadInkPackageSaveCoordinator.shared.commitDeletion(inkDeletion)
        return trashed
    }

    static func waitForPendingSaves(at url: URL) async {
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: url)
    }

    static func flushPendingEditsAndWait(for document: LeafspanDocument) async {
        await flushPendingEditsAndWait(forURL: document.url, kind: document.kind)
    }

    static func flushPendingEditsAndWait(forURL url: URL, kind: LeafspanDocumentKind) async {
        let docURL = url.standardizedFileURL
        await MainActor.run {
            NotificationCenter.default.post(name: .leafspanDocumentFlushPendingEdits, object: docURL)
        }
        if kind == .markdown {
            await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: docURL)
        } else if kind == .pdf {
            await IPadPDFPendingFlushCoordinator.shared.waitForPendingFlushes(at: docURL)
        } else if kind == .handwritten {
            await IPadInkPackageSaveCoordinator.shared.waitForPendingWrites(at: docURL)
        }
    }

    private static func performSerializedHistoryOperation<T: Sendable>(
        for document: LeafspanDocument,
        mutatesDocument: Bool,
        flushPendingEdits: Bool,
        canMutate: @MainActor () -> Bool,
        operation: @escaping @Sendable (URL) throws -> T
    ) async throws -> T {
        let docURL = document.url.standardizedFileURL
        if flushPendingEdits {
            await flushPendingEditsAndWait(for: document)
        }
        guard canMutate() else {
            throw CancellationError()
        }
        switch document.kind {
        case .markdown:
            return try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(
                at: docURL,
                mutatesDocument: mutatesDocument
            ) { targetURL in
                try operation(targetURL)
            }
        case .pdf:
            return try await IPadPDFWriteCoordinator.shared.performSerialized {
                try operation(docURL)
            }
        case .folder, .image, .mindMap, .handwritten, .other:
            return try await Task.detached(priority: .userInitiated) {
                try operation(docURL)
            }.value
        }
    }

    @discardableResult
    static func performManualVersionSnapshot(
        for document: LeafspanDocument,
        workspaceRoot: URL,
        label: String = "Manual Snapshot",
        canMutate: @MainActor () -> Bool = { true }
    ) async throws -> LeafspanDocumentVersionEntry? {
        let rootURL = workspaceRoot.standardizedFileURL
        return try await performSerializedHistoryOperation(
            for: document,
            mutatesDocument: false,
            flushPendingEdits: true,
            canMutate: canMutate
        ) { targetURL in
            try LeafspanDocumentVersionHistory.recordSnapshot(
                for: targetURL,
                workspaceRoot: rootURL,
                label: label
            )
        }
    }

    static func performVersionDelete(
        _ entry: LeafspanDocumentVersionEntry,
        for document: LeafspanDocument,
        workspaceRoot: URL,
        canMutate: @MainActor () -> Bool = { true }
    ) async throws {
        let rootURL = workspaceRoot.standardizedFileURL
        try await performSerializedHistoryOperation(
            for: document,
            mutatesDocument: false,
            flushPendingEdits: false,
            canMutate: canMutate
        ) { targetURL in
            try LeafspanDocumentVersionHistory.deleteSnapshot(
                entry,
                for: targetURL,
                workspaceRoot: rootURL
            )
        }
    }

    @discardableResult
    static func performVersionRestore(
        _ entry: LeafspanDocumentVersionEntry,
        for document: LeafspanDocument,
        workspaceRoot: URL,
        canMutate: @MainActor () -> Bool = { true }
    ) async throws -> LeafspanVersionRestoreResult {
        let docURL = document.url.standardizedFileURL
        let rootURL = workspaceRoot.standardizedFileURL
        let result = try await performSerializedHistoryOperation(
            for: document,
            mutatesDocument: true,
            flushPendingEdits: true,
            canMutate: canMutate
        ) { targetURL in
            try LeafspanDocumentVersionHistory.restoreVersion(
                entry,
                to: targetURL,
                workspaceRoot: rootURL
            )
        }
        invalidateAllCachesSubtree(at: docURL)
        NotificationCenter.default.post(name: .leafspanDocumentDidRestore, object: docURL)
        return result
    }

    static func migrateStudyNotePreferences(fromPath oldPath: String, toPath newPath: String?) {
        let studyPrefix = "leafspan.ipad.study-note."
        let defaults = UserDefaults.standard
        for (key, rawVal) in defaults.dictionaryRepresentation() where key.hasPrefix(studyPrefix) {
            let pdfPath = String(key.dropFirst(studyPrefix.count))
            let notePath = rawVal as? String

            let nextPDFPath = LeafspanWorkspacePathUtilities.rebasedPath(pdfPath, oldRootPath: oldPath, newRootPath: newPath)
            let nextNotePath = notePath.flatMap {
                LeafspanWorkspacePathUtilities.rebasedPath($0, oldRootPath: oldPath, newRootPath: newPath)
            }

            if nextPDFPath != pdfPath {
                defaults.removeObject(forKey: key)
                if let nextPDFPath, let nextNotePath {
                    defaults.set(nextNotePath, forKey: studyPrefix + nextPDFPath)
                }
            } else if nextNotePath != notePath {
                if let nextNotePath {
                    defaults.set(nextNotePath, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }
        LeafspanPDFBookmarkStore.shared.migrateBookmarks(fromPath: oldPath, toPath: newPath)
    }
}

struct IPadDocumentLocationChange: Equatable, Sendable {
    let oldURL: URL
    let newURL: URL?
    let rebasedURL: URL?

    static func match(from notification: Notification, documentURL: URL) -> IPadDocumentLocationChange? {
        guard let oldURL = notification.userInfo?["oldURL"] as? URL,
              LeafspanWorkspacePathUtilities.isSameOrDescendant(documentURL, of: oldURL) else {
            return nil
        }
        let newURL = notification.userInfo?["newURL"] as? URL
        let rebasedURL = newURL.flatMap {
            LeafspanWorkspacePathUtilities.rebasedURL(for: documentURL, oldRoot: oldURL, newRoot: $0)
        }
        return IPadDocumentLocationChange(oldURL: oldURL, newURL: newURL, rebasedURL: rebasedURL)
    }

    static func matchesFlushNotification(
        _ notification: Notification,
        documentURL: URL
    ) -> (matches: Bool, isRelocation: Bool) {
        guard let scopeURL = notification.object as? URL,
              LeafspanWorkspacePathUtilities.isSameOrDescendant(documentURL, of: scopeURL) else {
            return (false, false)
        }
        let isRelocation = (notification.userInfo?["isRelocation"] as? Bool) == true
        return (true, isRelocation)
    }
}
