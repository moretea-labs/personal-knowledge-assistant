import Foundation
import LeafspanShared

struct EmbeddedPKSLibrarySource: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let bookmark: Data
    let lastKnownPath: String
    let createdAt: Date
}

enum EmbeddedPKSLibraryError: Error {
    case overlapsWorkspace
    case bookmarkCreationFailed
    case bookmarkResolutionFailed
    case folderUnavailable
    case datalessPlaceholder
    case enumerationFailed
    case operationInProgress
}

actor EmbeddedPKSLibrarySourceRegistry {
    static let defaultsKey = "LeafspanEmbeddedPKSLibrarySourcesV1"

    private let suiteName: String?
    private let defaultsKey: String
    private var pendingPurgesKey: String { defaultsKey + ".pendingPurges" }
    private let encoder = PropertyListEncoder()
    private let decoder = PropertyListDecoder()

    init(
        suiteName: String? = nil,
        defaultsKey: String = EmbeddedPKSLibrarySourceRegistry.defaultsKey
    ) {
        self.suiteName = suiteName
        self.defaultsKey = defaultsKey
    }

    func sources() -> [EmbeddedPKSLibrarySource] {
        guard let data = defaults().data(forKey: defaultsKey),
              let decoded = try? decoder.decode([EmbeddedPKSLibrarySource].self, from: data)
        else { return [] }
        return decoded
    }

    /// Resolve the explicitly granted library source that owns a local search result.
    /// Canonical containment rejects symlink escapes and never treats a path as a grant.
    func source(containing file: URL) -> (source: EmbeddedPKSLibrarySource, root: URL)? {
        let candidate = file.standardizedFileURL
        for source in sources() {
            guard let root = try? Self.resolve(source),
                  WorkspaceFiles.contains(candidate, in: root) else { continue }
            return (source, root)
        }
        return nil
    }

    @discardableResult
    func add(folder: URL, excludingWorkspace workspace: URL?) throws -> EmbeddedPKSLibrarySource {
        let resolved = Self.canonical(folder)
        if let workspace, Self.overlaps(resolved, Self.canonical(workspace)) {
            throw EmbeddedPKSLibraryError.overlapsWorkspace
        }

        var current = sources()
        let existingIndex = current.firstIndex(where: {
            Self.canonical(URL(fileURLWithPath: $0.lastKnownPath)) == resolved
        })

        // An explicit folder selection is also a permission renewal. Do not
        // return an old or revoked bookmark for the same path.
        let bookmark: Data
        do {
            bookmark = try folder.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            throw EmbeddedPKSLibraryError.bookmarkCreationFailed
        }

        let previous = existingIndex.map { current[$0] }
        let pendingPurges = Set(pendingPurgeSourceIDs())
        let reusablePreviousID = previous.flatMap { pendingPurges.contains($0.id) ? nil : $0.id }
        let source = EmbeddedPKSLibrarySource(
            id: reusablePreviousID ?? "leafspan-library-\(UUID().uuidString.lowercased())",
            name: resolved.lastPathComponent.isEmpty ? resolved.path : resolved.lastPathComponent,
            bookmark: bookmark,
            lastKnownPath: resolved.path,
            createdAt: reusablePreviousID != nil ? (previous?.createdAt ?? Date()) : Date()
        )
        if let existingIndex {
            current[existingIndex] = source
        } else {
            current.append(source)
        }
        try persist(current)
        return source
    }

    func remove(id: String) throws {
        try persist(sources().filter { $0.id != id })
    }

    func pendingPurgeSourceIDs() -> [String] {
        defaults().stringArray(forKey: pendingPurgesKey) ?? []
    }

    func markPendingPurge(id: String) {
        var current = pendingPurgeSourceIDs()
        guard !current.contains(id) else { return }
        current.append(id)
        defaults().set(current, forKey: pendingPurgesKey)
    }

    func clearPendingPurge(id: String) {
        let updated = pendingPurgeSourceIDs().filter { $0 != id }
        if updated.isEmpty {
            defaults().removeObject(forKey: pendingPurgesKey)
        } else {
            defaults().set(updated, forKey: pendingPurgesKey)
        }
    }

    func removeAll() {
        defaults().removeObject(forKey: defaultsKey)
        defaults().removeObject(forKey: pendingPurgesKey)
    }

    static func resolve(_ source: EmbeddedPKSLibrarySource) throws -> URL {
        var stale = false
        do {
            let url = try URL(
                resolvingBookmarkData: source.bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
            guard !stale else { throw EmbeddedPKSLibraryError.bookmarkResolutionFailed }
            return canonical(url)
        } catch {
            throw EmbeddedPKSLibraryError.bookmarkResolutionFailed
        }
    }

    static func overlaps(_ lhs: URL, _ rhs: URL) -> Bool {
        let left = canonical(lhs).path
        let right = canonical(rhs).path
        if left == right { return true }
        let leftPrefix = left.hasSuffix("/") ? left : left + "/"
        let rightPrefix = right.hasSuffix("/") ? right : right + "/"
        return left.hasPrefix(rightPrefix) || right.hasPrefix(leftPrefix)
    }

    private static func canonical(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    private func persist(_ sources: [EmbeddedPKSLibrarySource]) throws {
        defaults().set(try encoder.encode(sources), forKey: defaultsKey)
    }

    private func defaults() -> UserDefaults {
        if let suiteName, let scoped = UserDefaults(suiteName: suiteName) {
            return scoped
        }
        return .standard
    }
}

struct EmbeddedPKSLibraryIndexSummary: Equatable, Sendable {
    let scannedFiles: Int
    let indexedContentFiles: Int
    let metadataOnlyFiles: Int
    let deferredFiles: Int
    let deletedDocuments: Int
    let skippedUnchangedFiles: Int
    let maintenance: EmbeddedPKSStorageMaintenance?

    init(
        scannedFiles: Int,
        indexedContentFiles: Int,
        metadataOnlyFiles: Int,
        deferredFiles: Int,
        deletedDocuments: Int,
        skippedUnchangedFiles: Int = 0,
        maintenance: EmbeddedPKSStorageMaintenance? = nil
    ) {
        self.scannedFiles = scannedFiles
        self.indexedContentFiles = indexedContentFiles
        self.metadataOnlyFiles = metadataOnlyFiles
        self.deferredFiles = deferredFiles
        self.deletedDocuments = deletedDocuments
        self.skippedUnchangedFiles = skippedUnchangedFiles
        self.maintenance = maintenance
    }
}

actor EmbeddedPKSLibraryIndexer {
    private struct FileStamp: Equatable {
        let modifiedTimeInterval: TimeInterval?
        let fileSize: Int
        let deviceID: UInt64?
        let inode: UInt64?
        let contentAvailable: Bool
        let pdfContentEnabled: Bool
    }

    private static func fileIdentity(atPath path: String) -> (deviceID: UInt64, inode: UInt64)? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return (UInt64(bitPattern: Int64(info.st_dev)), UInt64(info.st_ino))
    }

    static let maximumTextBytes = 8 * 1024 * 1024
    static let contentExtensions: Set<String> = ["md", "markdown", "txt"]
    static let metadataOnlyExtensions: Set<String> = ["pdf"]

    private let core: EmbeddedPKSCore
    private let fileManager: FileManager
    private let isDataless: @Sendable (URL) -> Bool
    private var pdfContentScope: LeafspanPDFContentScopePolicy
    private var lastKnownStampsBySource: [String: [String: FileStamp]] = [:]
    private var lastKnownConfigFingerprint: String?

    init(
        core: EmbeddedPKSCore,
        fileManager: FileManager = .default,
        isDataless: @escaping @Sendable (URL) -> Bool = {
            WorkspaceFiles.isDataless($0) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: $0)
        },
        pdfContentScope: LeafspanPDFContentScopePolicy = .disabled
    ) {
        self.core = core
        self.fileManager = fileManager
        self.isDataless = isDataless
        self.pdfContentScope = pdfContentScope
    }

    func setPDFContentScope(_ policy: LeafspanPDFContentScopePolicy) {
        guard policy != pdfContentScope else { return }
        pdfContentScope = policy
        lastKnownStampsBySource.removeAll()
    }

    func clearStamps(forSourceID sourceID: String) {
        lastKnownStampsBySource.removeValue(forKey: sourceID)
    }

    func pruneStamps(keepingSourceIDs activeIDs: Set<String>) {
        for sourceID in Array(lastKnownStampsBySource.keys) where !activeIDs.contains(sourceID) {
            lastKnownStampsBySource.removeValue(forKey: sourceID)
        }
    }

    private struct RefreshState {
        var nextStamps: [String: FileStamp] = [:]
        var seen: [String] = []
        var scanned = 0
        var contentIndexed = 0
        var metadataOnly = 0
        var deferred = 0
        var skippedUnchanged = 0

        init(capacity: Int) {
            nextStamps.reserveCapacity(capacity)
        }
    }

    private static let refreshResourceKeys: [URLResourceKey] = [
        .isRegularFileKey,
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .creationDateKey,
        .contentModificationDateKey
    ]

    func refresh(
        _ source: EmbeddedPKSLibrarySource,
        shouldContinue: (@Sendable () async -> Bool)? = nil
    ) async throws -> EmbeddedPKSLibraryIndexSummary {
        try Task.checkCancellation()
        let root = try EmbeddedPKSLibrarySourceRegistry.resolve(source)
        let accessed = root.startAccessingSecurityScopedResource()
        defer {
            if accessed { root.stopAccessingSecurityScopedResource() }
        }

        try validateRootDirectory(root)
        let ignoreRules = GlobalSearchPreferences.combinedIgnoreRules(
            forWorkspaceRoot: root,
            fileManager: fileManager
        )
        let fileURLs = try Self.enumeratedFiles(
            at: root,
            keys: Self.refreshResourceKeys,
            fileManager: fileManager,
            isDataless: isDataless,
            ignoreRules: ignoreRules
        )

        // Constrain all indexed files to the granted root, including symlink targets.
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        await reconcileIndexVersionStamps(forSourceID: source.id)

        let previousStamps = lastKnownStampsBySource[source.id] ?? [:]
        var state = RefreshState(capacity: fileURLs.count)
        let resourceKeySet = Set(Self.refreshResourceKeys)
        let formatter = ISO8601DateFormatter()

        for fileURL in fileURLs {
            try await checkShouldContinue(shouldContinue)
            try await processEnumeratedFile(
                fileURL,
                source: source,
                root: root,
                rootPrefix: rootPrefix,
                resourceKeySet: resourceKeySet,
                previousStamps: previousStamps,
                formatter: formatter,
                state: &state
            )
        }

        try await checkShouldContinue(shouldContinue)
        let report = try await core.finalizeWithReport(sourceId: source.id, seenURIs: state.seen)
        lastKnownStampsBySource[source.id] = state.nextStamps
        return EmbeddedPKSLibraryIndexSummary(
            scannedFiles: state.scanned,
            indexedContentFiles: state.contentIndexed,
            metadataOnlyFiles: state.metadataOnly,
            deferredFiles: state.deferred,
            deletedDocuments: report.deleted,
            skippedUnchangedFiles: state.skippedUnchanged,
            maintenance: report.maintenance
        )
    }

    private func validateRootDirectory(_ root: URL) throws {
        // A dataless directory can be enumerated only after File Provider downloads it.
        // Keep the existing index intact and ask the user to materialize it explicitly.
        guard !isDataless(root) else {
            throw EmbeddedPKSLibraryError.datalessPlaceholder
        }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw EmbeddedPKSLibraryError.folderUnavailable
        }
    }

    private func reconcileIndexVersionStamps(forSourceID sourceID: String) async {
        guard let versionStatus = try? await core.indexVersionStatus() else { return }
        if let previousFingerprint = lastKnownConfigFingerprint,
           previousFingerprint != versionStatus.configFingerprint {
            lastKnownStampsBySource.removeAll()
        } else if versionStatus.pendingReindexCount > 0 {
            lastKnownStampsBySource.removeValue(forKey: sourceID)
        }
        lastKnownConfigFingerprint = versionStatus.configFingerprint
    }

    private func checkShouldContinue(_ shouldContinue: (@Sendable () async -> Bool)?) async throws {
        try Task.checkCancellation()
        if let shouldContinue, !(await shouldContinue()) {
            throw CancellationError()
        }
    }

    private func processEnumeratedFile(
        _ fileURL: URL,
        source: EmbeddedPKSLibrarySource,
        root: URL,
        rootPrefix: String,
        resourceKeySet: Set<URLResourceKey>,
        previousStamps: [String: FileStamp],
        formatter: ISO8601DateFormatter,
        state: inout RefreshState
    ) async throws {
        let ext = fileURL.pathExtension.lowercased()
        guard Self.contentExtensions.contains(ext) || Self.metadataOnlyExtensions.contains(ext)
        else { return }

        let values = try fileURL.resourceValues(forKeys: resourceKeySet)
        guard values.isRegularFile == true, values.isSymbolicLink != true else { return }

        let canonical = fileURL.standardizedFileURL.resolvingSymlinksInPath()
        guard canonical.path.hasPrefix(rootPrefix) else { return }

        if isDataless(canonical) {
            // Do not read a File Provider placeholder. Keep its path in the seen set
            // so existing indexed content survives until the file is materialized.
            state.seen.append(canonical.path)
            state.scanned += 1
            state.deferred += 1
            return
        }

        let byteCount = values.fileSize ?? 0
        let modInterval = values.contentModificationDate?.timeIntervalSince1970
        let identity = Self.fileIdentity(atPath: canonical.path)
        if let prev = previousStamps[canonical.path],
           matchesFileStamp(prev, byteCount: byteCount, modInterval: modInterval, identity: identity) {
            state.nextStamps[canonical.path] = prev
            state.seen.append(canonical.path)
            state.scanned += 1
            state.skippedUnchanged += 1
            if prev.contentAvailable { state.contentIndexed += 1 } else { state.metadataOnly += 1 }
            return
        }

        let (text, pdfIndexStatus) = try extractIndexableContent(
            from: canonical,
            ext: ext,
            byteCount: byteCount,
            root: root
        )
        let contentAvailable = text != nil
        let resolvedStatus = pdfIndexStatus ?? (contentAvailable ? "indexed" : "metadata_only")

        _ = try await core.index(EmbeddedPKSDocument(
            sourceId: source.id,
            sourceName: source.name,
            rootURI: root.path,
            uri: canonical.path,
            title: canonical.lastPathComponent,
            text: text,
            createdAt: values.creationDate.map { formatter.string(from: $0) },
            modifiedAt: values.contentModificationDate.map { formatter.string(from: $0) },
            documentType: Self.documentType(forExtension: ext),
            indexStatus: resolvedStatus
        ))
        state.nextStamps[canonical.path] = FileStamp(
            modifiedTimeInterval: modInterval,
            fileSize: byteCount,
            deviceID: identity?.deviceID,
            inode: identity?.inode,
            contentAvailable: contentAvailable,
            pdfContentEnabled: pdfContentScope.enabled
        )
        state.seen.append(canonical.path)
        state.scanned += 1
        if contentAvailable { state.contentIndexed += 1 } else { state.metadataOnly += 1 }
    }

    private func matchesFileStamp(
        _ stamp: FileStamp,
        byteCount: Int,
        modInterval: TimeInterval?,
        identity: (deviceID: UInt64, inode: UInt64)?
    ) -> Bool {
        stamp.fileSize == byteCount
            && stamp.modifiedTimeInterval == modInterval
            && stamp.deviceID == identity?.deviceID
            && stamp.inode == identity?.inode
            && stamp.pdfContentEnabled == pdfContentScope.enabled
    }

    private func extractIndexableContent(
        from canonical: URL,
        ext: String,
        byteCount: Int,
        root: URL
    ) throws -> (text: String?, pdfIndexStatus: String?) {
        if Self.contentExtensions.contains(ext), byteCount <= Self.maximumTextBytes {
            do {
                let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: canonical)
                let decoded = try LeafspanTextEncodingPolicy.decode(data).get()
                return (decoded.textNormalizedLF, nil)
            } catch {
                // Transient file errors or unreadable text must not replace indexed
                // chunks with metadata-only and silently lose searchable content.
                throw EmbeddedPKSLibraryError.enumerationFailed
            }
        }
        guard ext == "pdf", pdfContentScope.enabled else { return (nil, nil) }
        let extraction = LeafspanPDFContentExtractor.extract(
            from: canonical,
            workspaceRoot: root,
            policy: pdfContentScope,
            fileSizeBytes: byteCount,
            isDataless: false
        )
        let pdfStatus: String
        switch extraction.indexStatus {
        case .indexedNative, .indexedOCR:
            pdfStatus = "indexed"
        case .skippedDataless:
            pdfStatus = "deferred"
        case .disabledMetadataOnly, .noExtractableTextMetadataOnly, .skippedOversize, .skippedUnsafePath:
            pdfStatus = "metadata_only"
        }
        return (extraction.text, pdfStatus)
    }

    private static func documentType(forExtension ext: String) -> String {
        switch ext {
        case "pdf": return "pdf"
        case "txt": return "text"
        default: return "note"
        }
    }

    func purgeExpiredIndexData(retentionDays: UInt32 = 30) async -> EmbeddedPKSExpiredIndexPurgeResult? {
        try? await core.purgeExpiredIndexData(retentionDays: retentionDays)
    }

    static func enumeratedFiles(
        at root: URL,
        keys: [URLResourceKey],
        fileManager: FileManager,
        isDataless: @Sendable (URL) -> Bool,
        ignoreRules: LeafspanIgnoreRules = .default
    ) throws -> [URL] {
        // A partial scan must not mark unseen indexed documents as deleted.
        // Inaccessible File Provider/iCloud subdirectories are not deletions.
        var enumerationError: Error?
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, error in
                enumerationError = error
                return false
            }
        ) else {
            throw EmbeddedPKSLibraryError.enumerationFailed
        }
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var files: [URL] = []
        while let next = enumerator.nextObject() as? URL {
            let values = try next.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let isDir = values.isDirectory == true
            let nextPath = next.standardizedFileURL.resolvingSymlinksInPath().path
            if nextPath.hasPrefix(rootPrefix) {
                let relative = String(nextPath.dropFirst(rootPrefix.count))
                if ignoreRules.isIgnored(relativePath: relative, isDirectory: isDir) {
                    if isDir { enumerator.skipDescendants() }
                    continue
                }
            }
            if values.isSymbolicLink == true {
                // Never recurse through a link, even when its target is inside the grant.
                enumerator.skipDescendants()
                continue
            }
            if isDir && isDataless(next) {
                // Descending into a cloud-only folder may hydrate it. Abort the source
                // refresh so finalize cannot purge the folder's previously indexed children.
                enumerator.skipDescendants()
                throw EmbeddedPKSLibraryError.datalessPlaceholder
            }
            files.append(next)
        }
        guard enumerationError == nil else {
            throw EmbeddedPKSLibraryError.enumerationFailed
        }
        return files
    }
}


/// Single-flight, cooldown-gated background reconciler for opted-in embedded libraries.
/// Closes the launch & periodic reconciliation loop without blocking UI or reviving removed sources.
actor EmbeddedPKSLibraryReconciler {
    static let shared = EmbeddedPKSLibraryReconciler()
    static let defaultCooldown: TimeInterval = 15 * 60
    static let defaultExpiredPurgeCooldown: TimeInterval = 24 * 60 * 60

    private let registry: EmbeddedPKSLibrarySourceRegistry
    private let userDefaults: UserDefaults
    private var core: EmbeddedPKSCore?
    private let cooldown: TimeInterval
    private let now: @Sendable () -> Date
    private var pdfContentScope: LeafspanPDFContentScopePolicy
    private final class WatchedSource {
        let root: URL
        let accessed: Bool
        let monitor: WorkspaceChangeMonitor

        init?(root: URL, accessed: Bool, onChange: @escaping @Sendable () -> Void) {
            self.root = root
            self.accessed = accessed
            guard let monitor = WorkspaceChangeMonitor(root: root, onChanges: { _, _ in
                onChange()
            }) else {
                if accessed { root.stopAccessingSecurityScopedResource() }
                return nil
            }
            self.monitor = monitor
        }

        deinit {
            if accessed { root.stopAccessingSecurityScopedResource() }
        }
    }

    private static let maxWatchedSources = 8
    private static let maxPendingSources = 64
    private var indexer: EmbeddedPKSLibraryIndexer?
    private var isReconciling = false
    private var pendingSourceIDs: Set<String> = []
    private var sourceEpochs: [String: UInt64] = [:]
    private var debounceTasksBySourceID: [String: Task<Void, Never>] = [:]
    private var watchersBySourceID: [String: WatchedSource] = [:]
    private(set) var lastReconciledAt: Date?
    private var lastExpiredPurgeAt: Date?

    init(
        registry: EmbeddedPKSLibrarySourceRegistry = EmbeddedPKSLibrarySourceRegistry(),
        core: EmbeddedPKSCore? = nil,
        cooldown: TimeInterval = EmbeddedPKSLibraryReconciler.defaultCooldown,
        userDefaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.registry = registry
        self.userDefaults = userDefaults
        self.core = core
        self.cooldown = cooldown
        self.now = now
        self.pdfContentScope = Self.configuredPDFContentScope(userDefaults: userDefaults)
    }

    private static func configuredPDFContentScope(userDefaults: UserDefaults) -> LeafspanPDFContentScopePolicy {
        let enabled = userDefaults.object(forKey: EmbeddedPKSLibrarySettingsModel.pdfContentIndexingKey) as? Bool ?? false
        return enabled ? .nativeOnly : .disabled
    }

    func updatePDFContentScope(_ policy: LeafspanPDFContentScopePolicy) async {
        pdfContentScope = policy
        await indexer?.setPDFContentScope(policy)
    }

    nonisolated func scheduleReconcile() {
        Task.detached(priority: .utility) {
            _ = await self.reconcileIfNeeded()
        }
    }

    /// Retry any persisted source-removal intents that previously failed or were interrupted
    /// across the non-atomic registry / SQLite boundary.
    @discardableResult
    func drainPendingPurges() async -> Int {
        let pendingIDs = await registry.pendingPurgeSourceIDs()
        guard !pendingIDs.isEmpty, let core = resolveOrRecoverCore() else { return 0 }
        var purgedCount = 0
        for sourceID in pendingIDs {
            await invalidateSource(id: sourceID)
            do {
                _ = try await core.purgeSource(sourceId: sourceID)
                try? await registry.remove(id: sourceID)
                await registry.clearPendingPurge(id: sourceID)
                purgedCount += 1
            } catch {
                continue
            }
        }
        return purgedCount
    }

    @discardableResult
    func reconcileIfNeeded(force: Bool = false) async -> EmbeddedPKSLibraryIndexSummary? {
        guard !isReconciling else { return nil }
        let hasPendingPurges = !(await registry.pendingPurgeSourceIDs()).isEmpty
        var sources = await registry.sources()
        guard !sources.isEmpty || hasPendingPurges else { return nil }

        let currentTime = now()
        if !force, !hasPendingPurges, let lastReconciledAt, currentTime.timeIntervalSince(lastReconciledAt) < cooldown {
            return nil
        }

        isReconciling = true
        defer { isReconciling = false }

        if hasPendingPurges {
            _ = await drainPendingPurges()
            sources = await registry.sources()
        }

        await syncWatchers()
        guard !sources.isEmpty else {
            lastReconciledAt = now()
            return EmbeddedPKSLibraryIndexSummary(
                scannedFiles: 0,
                indexedContentFiles: 0,
                metadataOnlyFiles: 0,
                deferredFiles: 0,
                deletedDocuments: 0
            )
        }

        guard let indexer = resolveIndexer() else { return nil }
        let currentScope = Self.configuredPDFContentScope(userDefaults: userDefaults)
        pdfContentScope = currentScope
        await indexer.setPDFContentScope(currentScope)
        let activeIDs = Set(sources.map(\.id))
        await indexer.pruneStamps(keepingSourceIDs: activeIDs)

        var scanned = 0
        var content = 0
        var metadata = 0
        var deferred = 0
        var deleted = 0
        var skippedUnchanged = 0
        var lastMaintenance: EmbeddedPKSStorageMaintenance?

        for source in sources {
            if Task.isCancelled { break }
            let expectedEpoch = sourceEpochs[source.id, default: 0]
            let sourceID = source.id
            // Re-verify registry membership and epoch before and during refreshing
            // so a concurrently removed source cannot be resurrected.
            guard await isSourceValid(id: sourceID, expectedEpoch: expectedEpoch) else { continue }
            if let summary = try? await indexer.refresh(source, shouldContinue: { [weak self] in
                guard let self else { return false }
                return await self.isSourceValid(id: sourceID, expectedEpoch: expectedEpoch)
            }) {
                scanned += summary.scannedFiles
                content += summary.indexedContentFiles
                metadata += summary.metadataOnlyFiles
                deferred += summary.deferredFiles
                deleted += summary.deletedDocuments
                skippedUnchanged += summary.skippedUnchangedFiles
                if let maintenance = summary.maintenance {
                    lastMaintenance = maintenance
                }
            }
        }

        lastReconciledAt = now()

        if lastExpiredPurgeAt == nil || currentTime.timeIntervalSince(lastExpiredPurgeAt!) >= Self.defaultExpiredPurgeCooldown {
            if await indexer.purgeExpiredIndexData(retentionDays: 30) != nil {
                lastExpiredPurgeAt = currentTime
            }
        }

        drainPendingSourceIfNeeded()

        return EmbeddedPKSLibraryIndexSummary(
            scannedFiles: scanned,
            indexedContentFiles: content,
            metadataOnlyFiles: metadata,
            deferredFiles: deferred,
            deletedDocuments: deleted,
            skippedUnchangedFiles: skippedUnchanged,
            maintenance: lastMaintenance
        )
    }

    func syncWatchers() async {
        let sources = await registry.sources()
        let activeIDs = Set(sources.map(\.id))
        for existingID in Array(watchersBySourceID.keys) where !activeIDs.contains(existingID) {
            debounceTasksBySourceID[existingID]?.cancel()
            debounceTasksBySourceID.removeValue(forKey: existingID)
            watchersBySourceID.removeValue(forKey: existingID)
        }
        for source in sources.prefix(Self.maxWatchedSources) {
            guard watchersBySourceID[source.id] == nil,
                  let root = try? EmbeddedPKSLibrarySourceRegistry.resolve(source) else {
                continue
            }
            let accessed = root.startAccessingSecurityScopedResource()
            let sourceID = source.id
            if let watched = WatchedSource(root: root, accessed: accessed, onChange: { [weak self] in
                Task { await self?.scheduleDebouncedSourceReconcile(sourceID: sourceID) }
            }) {
                watchersBySourceID[sourceID] = watched
            }
        }
    }

    func scheduleDebouncedSourceReconcile(sourceID: String, delayNanoseconds: UInt64 = 2_000_000_000) {
        debounceTasksBySourceID[sourceID]?.cancel()
        debounceTasksBySourceID[sourceID] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled else { return }
            _ = await self?.reconcileSource(id: sourceID)
        }
    }

    /// Fence out any in-flight or pending background reconciliation for a source being removed.
    func invalidateSource(id sourceID: String) async {
        sourceEpochs[sourceID, default: 0] &+= 1
        pendingSourceIDs.remove(sourceID)
        debounceTasksBySourceID[sourceID]?.cancel()
        debounceTasksBySourceID.removeValue(forKey: sourceID)
        watchersBySourceID.removeValue(forKey: sourceID)
        await indexer?.clearStamps(forSourceID: sourceID)
    }

    @discardableResult
    func reconcileSource(id sourceID: String) async -> EmbeddedPKSLibraryIndexSummary? {
        if isReconciling {
            if pendingSourceIDs.count < Self.maxPendingSources {
                pendingSourceIDs.insert(sourceID)
            }
            return nil
        }
        let pendingPurges = await registry.pendingPurgeSourceIDs()
        guard !pendingPurges.contains(sourceID),
              let source = await registry.sources().first(where: { $0.id == sourceID }),
              let indexer = resolveIndexer() else {
            return nil
        }
        let currentScope = Self.configuredPDFContentScope(userDefaults: userDefaults)
        pdfContentScope = currentScope
        await indexer.setPDFContentScope(currentScope)
        isReconciling = true
        defer { isReconciling = false }
        let expectedEpoch = sourceEpochs[sourceID, default: 0]
        let summary = try? await indexer.refresh(source, shouldContinue: { [weak self] in
            guard let self else { return false }
            return await self.isSourceValid(id: sourceID, expectedEpoch: expectedEpoch)
        })
        drainPendingSourceIfNeeded()
        return summary
    }

    private func isSourceValid(id sourceID: String, expectedEpoch: UInt64) async -> Bool {
        guard sourceEpochs[sourceID, default: 0] == expectedEpoch else { return false }
        if await registry.pendingPurgeSourceIDs().contains(sourceID) {
            return false
        }
        return await registry.sources().contains { $0.id == sourceID }
    }

    private func drainPendingSourceIfNeeded() {
        guard !pendingSourceIDs.isEmpty else { return }
        let next = pendingSourceIDs.removeFirst()
        scheduleDebouncedSourceReconcile(sourceID: next, delayNanoseconds: 250_000_000)
    }

    private func resolveIndexer() -> EmbeddedPKSLibraryIndexer? {
        if let indexer { return indexer }
        guard let core = resolveOrRecoverCore() else { return nil }
        let created = EmbeddedPKSLibraryIndexer(core: core, pdfContentScope: pdfContentScope)
        self.indexer = created
        return created
    }

    private func resolveOrRecoverCore() -> EmbeddedPKSCore? {
        if let core { return core }
        guard EmbeddedPKSCore.isAvailable,
              let url = try? EmbeddedPKSCore.defaultDatabaseURL() else {
            return nil
        }
        if let opened = try? EmbeddedPKSCore(databaseURL: url) {
            core = opened
            return opened
        }
        _ = try? EmbeddedPKSCore.recoverIfCorrupt(databaseURL: url)
        if let recovered = try? EmbeddedPKSCore(databaseURL: url) {
            core = recovered
            return recovered
        }
        return nil
    }
}
