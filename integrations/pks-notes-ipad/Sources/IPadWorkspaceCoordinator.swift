import Foundation
import LeafspanShared

@MainActor
final class IPadWorkspaceCoordinator: ObservableObject {
    @Published private(set) var root: URL?
    @Published private(set) var documents: [LeafspanDocument] = []
    @Published private(set) var openTabs: [LeafspanDocument] = []
    @Published var selectedDocument: LeafspanDocument? {
        didSet {
            selectionRevision &+= 1
            if let doc = selectedDocument, doc.kind.opensInsideLeafspan {
                recordOpenTab(doc)
                recordRecentDocument(doc)
            }
        }
    }
    private var selectionRevision: UInt64 = 0
    @Published private(set) var recentPaths: [String] = UserDefaults.standard.stringArray(forKey: "leafspan.ipad.recentDocuments") ?? []
    @Published var errorMessage: String?
    @Published private(set) var reauthorizationRequiredPath: String?
    @Published private(set) var unresolvedCloudConflicts: [LeafspanCloudConflictItem] = []
    @Published private(set) var storageInventory: LeafspanStorageInventorySnapshot?
    @Published private(set) var maintenanceStatus = LeafspanMaintenanceStatus(
        autoMaintenanceEnabled: UserDefaults.standard.object(forKey: "leafspan.maintenance.autoEnabled") as? Bool ?? true
    )

    @Published private(set) var isLoadingWorkspace = false
    @Published private(set) var isRestoringWorkspace = false
    @Published private(set) var hasCompletedFullScan = false
    @Published private(set) var flattenedOpenableDocuments: [LeafspanDocument] = []
    @Published private(set) var markdownDocuments: [LeafspanDocument] = []
    @Published private(set) var shortNoteDocuments: [LeafspanDocument] = []
    @Published private(set) var shortNotes: [LeafspanShortNote] = []
    @Published private(set) var handwrittenDocuments: [LeafspanDocument] = []
    @Published private(set) var pdfDocuments: [LeafspanDocument] = []
    @Published private(set) var mindMapDocuments: [LeafspanDocument] = []
    @Published private(set) var allFolders: [LeafspanDocument] = []
    @Published private(set) var workspaceStats = WorkspaceStats(notes: 0, pdfs: 0, mindMaps: 0, images: 0)
    @Published private(set) var sectionCounts = SectionCounts(all: 0, markdown: 0, handwritten: 0, pdfs: 0, mindMaps: 0)
    @Published private(set) var modificationDates: [String: Date] = [:]
    @Published private(set) var recentDocuments: [LeafspanDocument] = []
    @Published private(set) var favoriteDocuments: [LeafspanDocument] = []
    @Published private(set) var wikiLinkCandidates: [LeafspanWikiLinkCandidate] = []
    @Published private(set) var libraryRevision: Int = 0
    @Published private(set) var tagIndex: LeafspanTagIndex = .empty
    @Published private(set) var availableTemplates: [LeafspanNoteTemplate] = []
    private var documentsByPath: [String: LeafspanDocument] = [:]
    @Published private(set) var searchResult = LeafspanWorkspaceSearch.Result()
    @Published private(set) var isSearching = false
    @Published var searchQuery = ""

    private let access = SecurityScopedWorkspaceAccess()
    private var accessingURL: URL?
    private(set) var searchEntries: [LeafspanSearchEntry] = []
    private var scanTask: Task<Void, Never>?
    private var indexTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var shortNoteTask: Task<Void, Never>?
    private var didAttemptWorkspaceRestore = false
    var onDocumentLocationChanged: ((URL, URL?) -> Void)?

    func openWorkspace(_ url: URL) {
        activateWorkspace(url, persistBookmark: true)
    }

    func openWorkspaceForUITest(_ url: URL) {
        activateWorkspace(url, persistBookmark: false)
    }

    func setAutoMaintenanceEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "leafspan.maintenance.autoEnabled")
        maintenanceStatus.autoMaintenanceEnabled = enabled
    }

    func refreshStorageInventory() async {
        let roots = root.map { [$0] } ?? []
        let cacheDirs = IPadShelfThumbnailCache.shared.cacheDirectoryURL.map { [$0] } ?? []
        let snapshot = await Task.detached(priority: .utility) {
            LeafspanStorageInventoryScanner.scan(
                workspaceRoots: roots,
                cacheDirectories: cacheDirs
            )
        }.value
        storageInventory = snapshot
    }

    @discardableResult
    func clearRebuildableCaches() async -> UInt64 {
        let roots = root.map { [$0] } ?? []
        let cacheDirs = IPadShelfThumbnailCache.shared.cacheDirectoryURL.map { [$0] } ?? []
        IPadShelfThumbnailCache.shared.clearMemoryCaches()
        URLCache.shared.removeAllCachedResponses()
        LeafspanResourceGovernor.shared.updateMemoryPressure(.critical)
        LeafspanResourceGovernor.shared.updateMemoryPressure(.normal)
        let reclaimed = await Task.detached(priority: .utility) {
            LeafspanTempAndCacheCleaner.clearRebuildableCaches(
                cacheDirectories: cacheDirs,
                workspaceRoots: roots
            )
        }.value
        maintenanceStatus.lastSuccessAt = Date()
        maintenanceStatus.lastErrorSummary = nil
        await refreshStorageInventory()
        return reclaimed
    }

    func refreshCloudConflicts() async {
        guard let root else {
            unresolvedCloudConflicts = []
            return
        }
        let detected = await Task.detached(priority: .utility) {
            LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root)
        }.value
        unresolvedCloudConflicts = detected
    }

    @discardableResult
    func resolveCloudConflict(
        _ item: LeafspanCloudConflictItem,
        strategy: LeafspanCloudConflictResolutionStrategy
    ) async throws -> URL? {
        let workspaceRoot = root
        let archivedURL = try await Task.detached(priority: .userInitiated) { () -> URL? in
            if item.kind == .conflictCopy {
                return try LeafspanCloudConflictDetector.resolveStandaloneConflictCopy(
                    at: item.url,
                    strategy: strategy,
                    workspaceRoot: workspaceRoot
                )
            } else {
                return try LeafspanCloudConflictDetector.resolveConflict(
                    at: item.url,
                    strategy: strategy
                )
            }
        }.value
        await refreshCloudConflicts()
        if archivedURL != nil || strategy != .keepBoth {
            refresh()
        }
        return archivedURL
    }

    func verifyWorkspaceIntegrity() async {
        guard let root else {
            maintenanceStatus.lastIntegrityCheckAt = Date()
            maintenanceStatus.lastIntegrityStatus = .unavailable
            return
        }
        let result = await Task.detached(priority: .utility) {
            let conflicts = LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: root)
            let datalessCount = conflicts.filter { $0.kind == .evictedPlaceholder }.count
            return (conflicts, datalessCount)
        }.value
        unresolvedCloudConflicts = result.0
        maintenanceStatus.deferredCount = result.1
        maintenanceStatus.lastIntegrityCheckAt = Date()
        maintenanceStatus.lastIntegrityStatus = .healthy
        maintenanceStatus.lastSuccessAt = Date()
        maintenanceStatus.lastErrorSummary = nil
        await refreshStorageInventory()
    }

    func restoreLastWorkspaceIfAvailable() {
        guard !didAttemptWorkspaceRestore else { return }
        didAttemptWorkspaceRestore = true
        guard root == nil else { return }
        guard IPadWorkspaceBookmarkStore.hasSavedBookmark else {
            if let lastPath = UserDefaults.standard.string(forKey: "leafspan.ipad.workspace.lastPath") {
                reauthorizationRequiredPath = lastPath
                errorMessage = String(localized: "Workspace permission expired or was revoked. Choose the folder again to reauthorize.")
            }
            return
        }
        isLoadingWorkspace = true
        isRestoringWorkspace = true
        Task { [weak self] in
            let restored = await Task.detached(priority: .userInitiated) {
                IPadWorkspaceBookmarkStore.restore()
            }.value
            guard let self, !Task.isCancelled, self.root == nil else { return }
            if let restored {
                await self.activateWorkspaceAsync(restored.url, persistBookmark: restored.isStale)
            } else {
                if let lastPath = UserDefaults.standard.string(forKey: "leafspan.ipad.workspace.lastPath") {
                    self.reauthorizationRequiredPath = lastPath
                    self.errorMessage = String(localized: "Workspace permission expired or was revoked. Choose the folder again to reauthorize.")
                }
                self.isLoadingWorkspace = false
                self.isRestoringWorkspace = false
            }
        }
    }

    private struct WorkspaceSummary: Sendable {
        let scanned: [LeafspanDocument]
        let flat: [LeafspanDocument]
        let markdown: [LeafspanDocument]
        let handwritten: [LeafspanDocument]
        let pdfs: [LeafspanDocument]
        let mindMaps: [LeafspanDocument]
        let folders: [LeafspanDocument]
        let byPath: [String: LeafspanDocument]
        let stats: WorkspaceStats
        let counts: SectionCounts
        let mtimes: [String: Date]
    }

    private nonisolated static func summarize(_ scanned: [LeafspanDocument]) -> WorkspaceSummary {
        var flat: [LeafspanDocument] = []
        var markdownDocs: [LeafspanDocument] = []
        var handwrittenDocs: [LeafspanDocument] = []
        var pdfDocs: [LeafspanDocument] = []
        var mindMapDocs: [LeafspanDocument] = []
        var folders: [LeafspanDocument] = []
        var byPath: [String: LeafspanDocument] = [:]
        var mtimes: [String: Date] = [:]
        var images = 0

        func visit(_ items: [LeafspanDocument]) {
            for item in items {
                let path = item.id
                byPath[path] = item
                if let date = item.modifiedAt {
                    mtimes[path] = date
                }
                if item.kind == .folder {
                    folders.append(item)
                } else if item.kind.opensInsideLeafspan {
                    flat.append(item)
                    switch item.kind {
                    case .markdown: markdownDocs.append(item)
                    case .handwritten: handwrittenDocs.append(item)
                    case .pdf: pdfDocs.append(item)
                    case .mindMap: mindMapDocs.append(item)
                    case .image: images += 1
                    case .folder, .other: break
                    }
                }
                if !item.children.isEmpty {
                    visit(item.children)
                }
            }
        }
        visit(scanned)
        let stats = WorkspaceStats(
            notes: markdownDocs.count + handwrittenDocs.count,
            pdfs: pdfDocs.count,
            mindMaps: mindMapDocs.count,
            images: images
        )
        let counts = SectionCounts(
            all: flat.count,
            markdown: markdownDocs.count,
            handwritten: handwrittenDocs.count,
            pdfs: pdfDocs.count,
            mindMaps: mindMapDocs.count
        )
        return WorkspaceSummary(
            scanned: scanned,
            flat: flat,
            markdown: markdownDocs,
            handwritten: handwrittenDocs,
            pdfs: pdfDocs,
            mindMaps: mindMapDocs,
            folders: folders,
            byPath: byPath,
            stats: stats,
            counts: counts,
            mtimes: mtimes
        )
    }

    func refresh(selecting targetURL: URL? = nil) {
        guard let root else { return }
        scanTask?.cancel()
        indexTask?.cancel()
        hasCompletedFullScan = false

        let currentRoot = root
        let refreshRequest = IPadWorkspaceRefreshSelectionPolicy.Request(targetURL: targetURL, baselineRevision: selectionRevision)
        if documents.isEmpty { isLoadingWorkspace = true }

        scanTask = Task { [weak self] in
            // Phase 1: Instant top-level scan so sidebar populates immediately even in large iCloud vaults.
            let shallowOutcome = await Self.scanSummary(root: currentRoot, recursive: false, priority: .userInitiated)
            guard let self, !Task.isCancelled, self.root == currentRoot else { return }

            switch shallowOutcome {
            case .success(let summary):
                if self.documents.isEmpty {
                    self.applySummary(summary)
                    if let target = refreshRequest.resolvedTarget(currentSelection: self.selectedDocument, currentRevision: self.selectionRevision, availableByPath: summary.byPath) {
                        self.selectedDocument = target
                    }
                }
                self.isLoadingWorkspace = false
                self.errorMessage = nil
            case .failure(let error):
                self.resetWorkspaceAfterScanFailure(error)
                return
            }

            // Phase 2: Full recursive tree scan in background.
            let fullOutcome = await Self.scanSummary(root: currentRoot, recursive: true, priority: .utility)
            guard !Task.isCancelled, self.root == currentRoot else { return }

            self.hasCompletedFullScan = true
            if case .success(let summary) = fullOutcome {
                self.applyFullScanSummary(summary, currentRoot: currentRoot, refreshRequest: refreshRequest)
            }
        }
    }

    private static func scanSummary(root: URL, recursive: Bool, priority: TaskPriority) async -> Result<WorkspaceSummary, Error> {
        let worker = Task.detached(priority: priority) { () -> Result<WorkspaceSummary, Error> in
            do { return .success(Self.summarize(try IPadCoordinatedFileReader.scanWorkspace(root: root, recursive: recursive))) }
            catch { return .failure(error) }
        }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }

    private func clearWorkspaceDerivedState() {
        hasCompletedFullScan = false
        documents = []
        flattenedOpenableDocuments = []
        markdownDocuments = []
        shortNoteDocuments = []
        shortNotes = []
        handwrittenDocuments = []
        pdfDocuments = []
        mindMapDocuments = []
        allFolders = []
        documentsByPath = [:]
        workspaceStats = WorkspaceStats(notes: 0, pdfs: 0, mindMaps: 0, images: 0)
        sectionCounts = SectionCounts(all: 0, markdown: 0, handwritten: 0, pdfs: 0, mindMaps: 0)
        modificationDates = [:]
        recentDocuments = []
        favoriteDocuments = []
        wikiLinkCandidates = []
        searchEntries = []
        tagIndex = .empty
        availableTemplates = []
        unresolvedCloudConflicts = []
        storageInventory = nil
        openTabs = []
        selectedDocument = nil
        searchQuery = ""
        isSearching = false
        searchResult = LeafspanWorkspaceSearch.Result()
        libraryRevision &+= 1
    }

    private func resetWorkspaceAfterScanFailure(_ error: Error) {
        isLoadingWorkspace = false
        clearWorkspaceDerivedState()
        errorMessage = error.localizedDescription
    }

    private func applyFullScanSummary(
        _ summary: WorkspaceSummary,
        currentRoot: URL,
        refreshRequest: IPadWorkspaceRefreshSelectionPolicy.Request
    ) {
        let scanned = summary.scanned
        let currentRootPath = currentRoot.standardizedFileURL.path
        let rootPrefix = currentRootPath.hasSuffix("/") ? currentRootPath : currentRootPath + "/"
        let validPaths = Set(summary.byPath.keys)
        let prunedRecents = recentPaths.filter { path in
            !path.hasPrefix(rootPrefix) || validPaths.contains(path)
        }
        if prunedRecents != recentPaths {
            recentPaths = prunedRecents
            UserDefaults.standard.set(prunedRecents, forKey: "leafspan.ipad.recentDocuments")
        }

        applySummary(summary)
        drainShareInboxIfNeeded()
        if let target = refreshRequest.resolvedTarget(currentSelection: selectedDocument, currentRevision: selectionRevision, availableByPath: summary.byPath) {
            selectedDocument = target
        }

        let existingEntries = searchEntries
        // Defer pinyin search index slightly so opening & rendering the first doc gets 100% CPU priority.
        indexTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let indexWorker = Task.detached(priority: .background) {
                LeafspanWorkspaceSearchCache.shared.prune(underRoot: currentRootPath, keepingPaths: validPaths)
                IPadShelfThumbnailCache.shared.pruneStaleEntries(underRoot: currentRootPath, keepingPaths: validPaths)
                let entries = LeafspanSearchEntry.entries(from: scanned, reusing: existingEntries)
                let builtTagIndex = LeafspanTagIndex.build(from: scanned, root: currentRoot)
                let discoveredTemplates = LeafspanTemplateKit.discoverTemplates(in: currentRoot)
                let conflicts = LeafspanCloudConflictDetector.scanWorkspaceConflicts(root: currentRoot)
                return (entries, builtTagIndex, discoveredTemplates, conflicts)
            }
            let (builtEntries, builtTagIndex, discoveredTemplates, detectedConflicts) = await withTaskCancellationHandler {
                await indexWorker.value
            } onCancel: {
                indexWorker.cancel()
            }
            guard let self, !Task.isCancelled, self.root == currentRoot else { return }
            self.searchEntries = builtEntries
            if self.tagIndex != builtTagIndex {
                self.tagIndex = builtTagIndex
                self.libraryRevision &+= 1
            }
            if self.availableTemplates != discoveredTemplates {
                self.availableTemplates = discoveredTemplates
            }
            self.unresolvedCloudConflicts = detectedConflicts
            if !self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.updateSearch(self.searchQuery)
            }
        }
    }

    private func applySummary(_ summary: WorkspaceSummary) {
        self.documents = summary.scanned
        self.flattenedOpenableDocuments = summary.flat
        self.markdownDocuments = summary.markdown
        self.handwrittenDocuments = summary.handwritten
        self.pdfDocuments = summary.pdfs
        self.mindMapDocuments = summary.mindMaps
        self.allFolders = summary.folders
        self.documentsByPath = summary.byPath
        if self.workspaceStats != summary.stats {
            self.workspaceStats = summary.stats
        }
        if self.sectionCounts != summary.counts {
            self.sectionCounts = summary.counts
        }
        self.modificationDates = summary.mtimes
        self.rebuildDerivedCollections()
        self.refreshShortNotes()
        if let currentRoot = self.root {
            IPadShareInboxService.syncFoldersSnapshot(folders: summary.folders, workspaceRoot: currentRoot)
        }
    }

    @discardableResult func refreshShortNotes() -> Task<Void, Never>? {
        shortNoteTask?.cancel()
        guard let currentRoot = root else { shortNoteDocuments = []; shortNotes = []; return nil }
        let docsSnapshot = markdownDocuments
        let task = Task { [weak self] in
            let collected = await IPadShortNoteService.collectAndSyncInBackground(from: docsSnapshot, workspaceRoot: currentRoot)
            guard let self, !Task.isCancelled, self.root == currentRoot else { return }
            var changed = false
            if self.shortNoteDocuments != collected.documents {
                self.shortNoteDocuments = collected.documents
                changed = true
            }
            if self.shortNotes != collected.notes {
                self.shortNotes = collected.notes
                changed = true
            }
            if changed {
                self.libraryRevision &+= 1
            }
        }
        shortNoteTask = task; return task
    }

    func drainWidgetOutboxIfNeeded() {
        guard let currentRoot = root else { return }
        Task { [weak self] in
            let drained = await IPadShortNoteService.drainWidgetOutboxInBackground(workspaceRoot: currentRoot)
            guard let self, !Task.isCancelled, self.root == currentRoot, drained > 0 else { return }
            self.refresh()
        }
    }

    func drainShareInboxIfNeeded() {
        guard let currentRoot = root else { return }
        Task { [weak self] in
            let result = await IPadShareInboxService.drainInboxInBackground(workspaceRoot: currentRoot)
            guard let self, !Task.isCancelled, self.root == currentRoot, result.importedCount > 0 else { return }
            for url in result.importedURLs {
                IPadWorkspaceSaveLifecycle.clearDeletionFences(at: url)
            }
            self.refresh(selecting: result.lastImportedURL)
        }
    }

    private func rebuildDerivedCollections() {
        let all = flattenedOpenableDocuments
        let ordered = IPadWorkspaceRecentOrdering.buildOrderedRecent(
            recentPaths: recentPaths,
            documentsByPath: documentsByPath,
            allDocuments: all,
            modificationDates: modificationDates
        )
        if recentDocuments != ordered {
            recentDocuments = ordered
        }
        let favs = all.filter { isFavorite($0) }
        if favoriteDocuments != favs {
            favoriteDocuments = favs
        }
        let candidates = all.map { LeafspanWikiLinkCandidate(document: $0, workspaceRoot: root) }
        if wikiLinkCandidates != candidates {
            wikiLinkCandidates = candidates
        }
        libraryRevision &+= 1
    }

    private func scheduleSearchIndexRebuild() {
        guard let currentRoot = root else { return }
        let snapshot = documents
        let existingEntries = searchEntries
        indexTask?.cancel()
        indexTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let (builtEntries, builtTagIndex, discoveredTemplates) = await Task.detached(priority: .background) {
                (
                    LeafspanSearchEntry.entries(from: snapshot, reusing: existingEntries),
                    LeafspanTagIndex.build(from: snapshot, root: currentRoot),
                    LeafspanTemplateKit.discoverTemplates(in: currentRoot)
                )
            }.value
            guard let self, !Task.isCancelled, self.root == currentRoot else { return }
            self.searchEntries = builtEntries
            if self.tagIndex != builtTagIndex {
                self.tagIndex = builtTagIndex
                self.libraryRevision &+= 1
            }
            if self.availableTemplates != discoveredTemplates {
                self.availableTemplates = discoveredTemplates
            }
            if !self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.updateSearch(self.searchQuery)
            }
        }
    }

    private func applyLocalInsert(_ doc: LeafspanDocument, selectOnDeepRefresh: Bool = true) {
        guard let root else {
            refresh()
            return
        }
        let parentURL = doc.url.deletingLastPathComponent().standardizedFileURL
        let parentPath = parentURL.path
        let rootPath = root.standardizedFileURL.path
        let updated: [LeafspanDocument]
        if parentPath == rootPath {
            updated = Self.insertingSorted(doc, into: documents)
        } else if let patched = Self.inserting(doc, intoFolderPath: parentPath, in: documents) {
            updated = patched
        } else if parentURL.deletingLastPathComponent().standardizedFileURL.path == rootPath {
            let folder = LeafspanDocument(url: parentURL, kind: .folder, children: [doc], modifiedAt: Date())
            updated = Self.insertingSorted(folder, into: documents)
        } else {
            refresh(selecting: selectOnDeepRefresh ? doc.url : nil)
            return
        }
        applySummary(Self.summarize(updated))
        scheduleSearchIndexRebuild()
    }

    private func applyLocalRemove(id: String) {
        let updated = Self.removing(id: id, from: documents)
        applySummary(Self.summarize(updated))
        scheduleSearchIndexRebuild()
    }

    private func applyLocalReplace(old: LeafspanDocument, with newDoc: LeafspanDocument) {
        guard let root else {
            refresh()
            return
        }
        let withoutOld = Self.removing(id: old.id, from: documents)
        let parentPath = newDoc.url.deletingLastPathComponent().standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        let updated: [LeafspanDocument]
        if parentPath == rootPath {
            updated = Self.insertingSorted(newDoc, into: withoutOld)
        } else if let patched = Self.inserting(newDoc, intoFolderPath: parentPath, in: withoutOld) {
            updated = patched
        } else {
            refresh(selecting: newDoc.url)
            return
        }
        applySummary(Self.summarize(updated))
        if old.kind == .folder && !old.children.isEmpty {
            refresh()
        } else {
            scheduleSearchIndexRebuild()
        }
    }

    private static func insertingSorted(_ doc: LeafspanDocument, into list: [LeafspanDocument]) -> [LeafspanDocument] {
        var next = list.filter { $0.id != doc.id }
        next.append(doc)
        next.sort {
            if $0.kind == .folder, $1.kind != .folder { return true }
            if $0.kind != .folder, $1.kind == .folder { return false }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return next
    }

    private static func inserting(
        _ doc: LeafspanDocument,
        intoFolderPath targetPath: String,
        in list: [LeafspanDocument]
    ) -> [LeafspanDocument]? {
        for idx in list.indices {
            let item = list[idx]
            guard item.kind == .folder else { continue }
            if item.id == targetPath {
                var next = list
                let updatedChildren = insertingSorted(doc, into: item.children)
                next[idx] = LeafspanDocument(
                    url: item.url,
                    kind: .folder,
                    children: updatedChildren,
                    modifiedAt: Date()
                )
                return next
            }
            if targetPath.hasPrefix(item.id + "/"),
               let updatedChildren = inserting(doc, intoFolderPath: targetPath, in: item.children) {
                var next = list
                next[idx] = LeafspanDocument(
                    url: item.url,
                    kind: .folder,
                    children: updatedChildren,
                    modifiedAt: item.modifiedAt
                )
                return next
            }
        }
        return nil
    }

    private static func removing(id: String, from list: [LeafspanDocument]) -> [LeafspanDocument] {
        var result: [LeafspanDocument] = []
        result.reserveCapacity(list.count)
        for item in list {
            if item.id == id { continue }
            if item.kind == .folder && !item.children.isEmpty && id.hasPrefix(item.id + "/") {
                let updatedChildren = removing(id: id, from: item.children)
                result.append(LeafspanDocument(
                    url: item.url, kind: .folder, children: updatedChildren, modifiedAt: item.modifiedAt
                ))
            } else {
                result.append(item)
            }
        }
        return result
    }

    func documents(matchingTag tag: String) -> [LeafspanDocument] {
        let matchedPaths = tagIndex.paths(matchingTag: tag, includeChildren: true)
        guard !matchedPaths.isEmpty else { return [] }
        return markdownDocuments.filter { matchedPaths.contains($0.url.standardizedFileURL.path) }
    }

    func metadataSearchHits(for query: String) -> [LeafspanSearchHit] {
        tagIndex.searchHits(forQuery: query, documentsByPath: documentsByPath)
    }

    func updateSearch(_ query: String) {
        searchQuery = query
        searchTask?.cancel()

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let root else {
            searchResult = LeafspanWorkspaceSearch.Result()
            isSearching = false
            return
        }

        let metaHits = metadataSearchHits(for: trimmed)
        if !metaHits.isEmpty {
            searchResult = LeafspanWorkspaceSearch.Result(hits: metaHits)
        }

        let entries = searchEntries
        let fallbackDocuments = entries.isEmpty ? documents : []
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }

            let worker = Task.detached(priority: .userInitiated) { () -> ([LeafspanSearchEntry]?, LeafspanWorkspaceSearch.Result) in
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
                let result = LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
                    entries: effectiveEntries,
                    root: root,
                    query: trimmed,
                    cache: LeafspanWorkspaceSearchCache.shared
                )
                return (builtEntries, result)
            }
            let (builtEntries, result) = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }

            guard !Task.isCancelled, searchQuery == query else { return }
            if let builtEntries, self.searchEntries.isEmpty {
                self.searchEntries = builtEntries
            }
            if !metaHits.isEmpty {
                var seenURIs = Set<String>()
                var mergedHits: [LeafspanSearchHit] = []
                for hit in metaHits where seenURIs.insert(hit.uri).inserted {
                    mergedHits.append(hit)
                }
                for hit in result.hits where seenURIs.insert(hit.uri).inserted {
                    mergedHits.append(hit)
                }
                searchResult = LeafspanWorkspaceSearch.Result(hits: mergedHits)
            } else {
                searchResult = result
            }
            isSearching = false
        }
    }

    private func recordOpenTab(_ document: LeafspanDocument) {
        if let idx = openTabs.firstIndex(where: { $0.id == document.id }) {
            if openTabs[idx] != document {
                openTabs[idx] = document
            }
            return
        }
        var updated = openTabs
        updated.append(document)
        if updated.count > 8 {
            updated.removeFirst(updated.count - 8)
        }
        openTabs = updated
    }

    func closeTab(_ document: LeafspanDocument) {
        guard let idx = openTabs.firstIndex(where: { $0.id == document.id }) else { return }
        openTabs.remove(at: idx)
        if selectedDocument?.id == document.id {
            if openTabs.isEmpty {
                selectedDocument = nil
            } else {
                let nextIndex = min(idx, openTabs.count - 1)
                selectedDocument = openTabs[nextIndex]
            }
        }
    }

    func openSearchHit(_ hit: LeafspanSearchHit) {
        guard let target = hit.localFileURL else { return }
        selectDocument(at: target)
    }

    func selectDocument(at url: URL) {
        if let existing = document(at: url) {
            selectedDocument = existing
        } else if let candidate = IPadWorkspaceURLResolver.openableDocumentCandidate(at: url, in: root) {
            registerCreatedDocument(at: candidate.url, kind: candidate.kind, selectImmediately: true)
        } else {
            selectedDocument = nil
        }
    }

    func document(at url: URL) -> LeafspanDocument? {
        IPadWorkspaceURLResolver.resolveDocument(at: url, in: root, lookupByID: document(withID:))
    }

    func document(withID id: String) -> LeafspanDocument? {
        if let hit = documentsByPath[id] {
            return hit
        }
        return findDocument(path: id, in: documents)
    }


    struct WorkspaceStats: Equatable {
        let notes: Int
        let pdfs: Int
        let mindMaps: Int
        let images: Int
    }

    struct SectionCounts: Equatable {
        let all: Int
        let markdown: Int
        let handwritten: Int
        let pdfs: Int
        let mindMaps: Int
    }



    @discardableResult
    func createNewFolder(name: String, inDirectory customDir: URL? = nil) -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            name,
            fallback: String(localized: "Untitled Folder")
        )
        let candidate = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: dir,
            baseName: safeBase,
            pathExtension: nil
        )
        do {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: candidate)
            try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
                at: candidate,
                withIntermediateDirectories: true
            )
            let created = LeafspanDocument(url: candidate, kind: .folder, modifiedAt: Date())
            applyLocalInsert(created)
            return created
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func createNewNote(
        title: String = "", inDirectory customDir: URL? = nil,
        initialContent: String? = nil, selectImmediately: Bool = true
    ) -> LeafspanDocument? {
        guard let root = customDir ?? creationDirectory() else { return nil }
        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            title, fallback: String(localized: "Untitled Note")
        )
        let candidate = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: root, baseName: safeBase, pathExtension: "md"
        )
        let content = initialContent ?? "# \(safeBase)\n\n"
        do {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: candidate)
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(content.utf8), to: candidate)
            let created = LeafspanDocument(url: candidate, kind: .markdown, modifiedAt: Date())
            applyLocalInsert(created, selectOnDeepRefresh: selectImmediately)
            if selectImmediately { selectedDocument = created }
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return created
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func quickCapture(
        text: String, title: String = "", tags: [String] = [],
        inDirectory customDir: URL? = nil, openAfterSave: Bool = false, source: String? = nil
    ) -> LeafspanDocument? {
        let trimmedBody = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty, let targetRoot = customDir ?? creationDirectory() else { return nil }

        do {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: targetRoot)
            let result = try IPadShortNoteService.createQuickCaptureDocument(
                body: trimmedBody, title: title, tags: tags,
                targetDirectory: targetRoot, workspaceRoot: root, source: source
            )
            let created = LeafspanDocument(url: result.url, kind: .markdown, modifiedAt: Date())
            applyLocalInsert(created, selectOnDeepRefresh: openAfterSave)
            if result.isShortNote { refreshShortNotes() }
            if openAfterSave { selectedDocument = created }
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return created
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func renameDocument(_ document: LeafspanDocument, to newName: String) {
        guard let targetName = LeafspanWorkspacePathUtilities.sanitizedRenameFilename(
            newName,
            originalFilename: document.url.lastPathComponent,
            isFolder: document.kind == .folder
        ) else { return }
        let destination = document.url.deletingLastPathComponent().appendingPathComponent(targetName)
        guard destination.standardizedFileURL != document.url.standardizedFileURL else { return }
        do {
            try commitRelocation(of: document, to: destination)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func duplicateDocument(_ document: LeafspanDocument) {
        guard document.kind != .folder else { return }
        let destination = LeafspanWorkspacePathUtilities.uniqueDuplicateURL(
            for: document.url,
            copySuffix: "Copy"
        )
        do {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: destination)
            try LeafspanSafeFileCopier.copyItemSafely(from: document.url, to: destination, workspaceRoot: root)
            let duplicated = LeafspanDocument(url: destination, kind: document.kind, modifiedAt: Date())
            applyLocalInsert(duplicated)
        } catch LeafspanSafeCopyError.cloudPlaceholderNotDownloaded {
            errorMessage = String(localized: "This file is stored in iCloud and has not finished downloading.")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func moveDocument(_ document: LeafspanDocument, toFolder destinationFolder: URL) -> Bool {
        let destination = destinationFolder.appendingPathComponent(document.url.lastPathComponent)
        let srcStd = document.url.standardizedFileURL
        let dstStd = destination.standardizedFileURL
        guard srcStd != dstStd else { return false }
        if document.kind == .folder, LeafspanWorkspacePathUtilities.isDescendant(dstStd, ofFolder: srcStd) {
            return false
        }
        do {
            try commitRelocation(of: document, to: destination)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func commitRelocation(of document: LeafspanDocument, to destination: URL) throws {
        try IPadWorkspaceSaveLifecycle.performRelocation(from: document.url, to: destination)
        _ = applyRelocationState(of: document, to: destination)
    }

    @discardableResult
    private func applyRelocationState(of document: LeafspanDocument, to destination: URL, selectImmediately: Bool = false) -> LeafspanDocument {
        let wasSelected = selectedDocument?.id == document.id
        let selectedDescendant = LeafspanWorkspacePathUtilities.isDescendant(selectedDocument?.url, ofFolder: document.url)
        reconcileDocumentLocationChange(from: document.url, to: destination)
        let rebasedChildren = LeafspanWorkspacePathUtilities.rebasedSubtree(document.children, oldRoot: document.url, newRoot: destination)
        let relocated = LeafspanDocument(url: destination, kind: document.kind, children: rebasedChildren, modifiedAt: Date())
        applyLocalReplace(old: document, with: relocated)
        if wasSelected || selectImmediately {
            selectedDocument = relocated
        } else if selectedDescendant, let currentSel = selectedDocument,
                  let migrated = LeafspanWorkspacePathUtilities.rebasedURL(for: currentSel.url, oldRoot: document.url, newRoot: destination) {
            selectedDocument = self.document(at: migrated) ?? LeafspanDocument(url: migrated, kind: currentSel.kind)
        }
        return relocated
    }

    @discardableResult
    func promoteShortNote(_ document: LeafspanDocument, selectImmediately: Bool = true) async -> LeafspanDocument? {
        guard let currentRoot = root else { return nil }
        do {
            await IPadWorkspaceSaveLifecycle.waitForPendingSaves(at: document.url)
            let newURL = try await IPadShortNoteService.promoteToLongNoteAsync(at: document.url, workspaceRoot: currentRoot)
            guard root == currentRoot else { return nil }
            let promoted = applyRelocationState(of: document, to: newURL, selectImmediately: selectImmediately)
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return promoted
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func deleteDocument(_ document: LeafspanDocument) -> Bool {
        do {
            let wasSelected = selectedDocument?.id == document.id
            let selectedDescendant = LeafspanWorkspacePathUtilities.isDescendant(selectedDocument?.url, ofFolder: document.url)
            if let currentRoot = root {
                try IPadWorkspaceSaveLifecycle.performMoveToTrash(
                    at: document.url,
                    kind: document.kind,
                    workspaceRoot: currentRoot
                )
            } else {
                try IPadWorkspaceSaveLifecycle.performDeletion(at: document.url)
            }
            reconcileDocumentLocationChange(from: document.url, to: nil)
            if wasSelected || selectedDescendant {
                selectedDocument = nil
            }
            applyLocalRemove(id: document.id)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func trashedDocuments() -> [LeafspanTrashedDocument] {
        guard let currentRoot = root else { return [] }
        return LeafspanDocumentTrashManager.listTrashed(workspaceRoot: currentRoot)
    }

    @discardableResult
    func restoreTrashedDocument(_ entry: LeafspanTrashedDocument) -> LeafspanDocumentRestoreResult? {
        guard let currentRoot = root else { return nil }
        do {
            let result = try LeafspanDocumentTrashManager.restore(entry.id, workspaceRoot: currentRoot)
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: result.restoredURL)
            IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: result.restoredURL)
            refresh(selecting: selectedDocument?.url)
            return result
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func permanentlyDeleteTrashedDocument(_ entry: LeafspanTrashedDocument) -> Bool {
        guard let currentRoot = root else { return false }
        do {
            try LeafspanDocumentTrashManager.permanentlyDelete(entry.id, workspaceRoot: currentRoot)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func emptyRecentlyDeleted() -> Int {
        guard let currentRoot = root else { return 0 }
        do {
            return try LeafspanDocumentTrashManager.emptyTrash(workspaceRoot: currentRoot)
        } catch {
            errorMessage = error.localizedDescription
            return 0
        }
    }

    func registerCreatedDocument(at url: URL, kind: LeafspanDocumentKind, selectImmediately: Bool = true) {
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: url)
        let created = LeafspanDocument(url: url, kind: kind, modifiedAt: Date())
        applyLocalInsert(created, selectOnDeepRefresh: selectImmediately)
        if selectImmediately {
            selectedDocument = created
        }
    }

    private func reconcileDocumentLocationChange(from oldURL: URL, to newURL: URL?) {
        let oldStd = oldURL.standardizedFileURL
        let oldPath = oldStd.path
        let newStd = newURL?.standardizedFileURL
        let newPath = newStd?.path

        IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: oldStd)
        if let newStd {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: newStd)
            IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: newStd)
        }

        var locationInfo: [String: Any] = ["oldURL": oldStd]
        if let newStd {
            locationInfo["newURL"] = newStd
        }
        NotificationCenter.default.post(
            name: .leafspanDocumentLocationDidChange,
            object: nil,
            userInfo: locationInfo
        )

        // 1. Update openTabs (including descendants of renamed/moved/deleted folders)
        openTabs = openTabs.compactMap { tab in
            guard let migrated = LeafspanWorkspacePathUtilities.rebasedURL(
                for: tab.url,
                oldRoot: oldStd,
                newRoot: newStd
            ) else {
                return nil
            }
            if migrated.path == tab.url.standardizedFileURL.path {
                return tab
            }
            return LeafspanDocument(url: migrated, kind: tab.kind, children: tab.children, modifiedAt: Date())
        }

        // 2. Migrate or prune recentPaths
        var updatedRecents: [String] = []
        var seenRecent = Set<String>()
        for path in recentPaths {
            if let resolved = LeafspanWorkspacePathUtilities.rebasedPath(
                path,
                oldRootPath: oldPath,
                newRootPath: newPath
            ), seenRecent.insert(resolved).inserted {
                updatedRecents.append(resolved)
            }
        }
        if updatedRecents != recentPaths {
            recentPaths = updatedRecents
            UserDefaults.standard.set(updatedRecents, forKey: "leafspan.ipad.recentDocuments")
        }

        // 3. Migrate or prune favoriteLocators
        if let oldLoc = relativeLocator(for: oldStd) {
            let newLoc = newStd.flatMap { relativeLocator(for: $0) }
            let nextFavs = Set(
                favoriteLocators.compactMap {
                    LeafspanWorkspacePathUtilities.rebasedLocator($0, oldLocator: oldLoc, newLocator: newLoc)
                }
            )
            if nextFavs != favoriteLocators {
                favoriteLocators = nextFavs
                persistFavorites()
            }
        }

        // 4. Migrate or prune PDF study-note preferences (both when PDF moves and when note moves)
        IPadWorkspaceSaveLifecycle.migrateStudyNotePreferences(fromPath: oldPath, toPath: newPath)

        // 5. Notify foundation state (sessions, primary/companion bindings)
        onDocumentLocationChanged?(oldStd, newStd)
    }




    private func recordRecentDocument(_ doc: LeafspanDocument) {
        let path = doc.url.standardizedFileURL.path
        var next = recentPaths.filter { $0 != path }
        next.insert(path, at: 0)
        if next.count > 16 {
            next = Array(next.prefix(16))
        }
        recentPaths = next
        UserDefaults.standard.set(next, forKey: "leafspan.ipad.recentDocuments")
        rebuildDerivedCollections()
    }

    func backlinks(for target: LeafspanDocument) async -> [LeafspanDocument] {
        await LeafspanBacklinkScanner.scan(
            target: target,
            candidates: flattenedOpenableDocuments,
            readContent: { url in
                (try? IPadCoordinatedFileReader.loadMarkdown(from: url))?.draft
            }
        )
    }

    func outlinks(for source: LeafspanDocument) async -> LeafspanOutlinkScanResult {
        await LeafspanOutlinkScanner.scan(
            source: source,
            candidates: flattenedOpenableDocuments,
            workspaceRoot: root,
            readContent: { url in
                (try? IPadCoordinatedFileReader.loadMarkdown(from: url))?.draft
            }
        )
    }


    @Published private(set) var favoriteLocators: Set<String> = []

    func isFavorite(_ document: LeafspanDocument) -> Bool {
        guard let locator = relativeLocator(for: document.url) else { return false }
        return favoriteLocators.contains(locator)
    }

    func toggleFavorite(_ document: LeafspanDocument) {
        guard let locator = relativeLocator(for: document.url) else { return }
        if !favoriteLocators.insert(locator).inserted {
            favoriteLocators.remove(locator)
        }
        persistFavorites()
        rebuildDerivedCollections()
    }



    func relativeLocator(for url: URL) -> String? {
        LeafspanWorkspacePathUtilities.relativeLocator(for: url, in: root)
    }

    private var favoritesStorageKey: String? {
        guard let root else { return nil }
        return "leafspan.ipad.favorites." + root.standardizedFileURL.path
    }

    private func loadFavorites() {
        guard let key = favoritesStorageKey else {
            favoriteLocators = []
            return
        }
        favoriteLocators = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    private func persistFavorites() {
        guard let key = favoritesStorageKey else { return }
        UserDefaults.standard.set(Array(favoriteLocators).sorted(), forKey: key)
    }

    private func creationDirectory() -> URL? {
        guard let root else { return nil }
        let rootPath = root.standardizedFileURL.path
        if let selected = selectedDocument {
            let dir = selected.kind == .folder ? selected.url : selected.url.deletingLastPathComponent()
            let dirPath = dir.standardizedFileURL.path
            if dirPath == rootPath || dirPath.hasPrefix(rootPath + "/") {
                return dir
            }
        }
        return root
    }

    @discardableResult
    func createNewMindMap(title: String, inDirectory customDir: URL? = nil) -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
        let fallback = String(localized: "Untitled Mind Map")
        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(title, fallback: fallback)
        let candidate = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: dir,
            baseName: safeBase,
            pathExtension: "md"
        )
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = (trimmed.isEmpty || trimmed == "." || trimmed == "..") ? safeBase : trimmed
        let content = "# \(displayTitle)\n\n- \(String(localized: "Topic 1"))\n- \(String(localized: "Topic 2"))\n"
        do {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: candidate)
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(content.utf8), to: candidate)
            let created = LeafspanDocument(url: candidate, kind: .markdown, modifiedAt: Date())
            applyLocalInsert(created)
            selectedDocument = created
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return created
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func importDocument(from sourceURL: URL, inDirectory customDir: URL? = nil, selectImmediately: Bool = true) -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        let kind = LeafspanDocumentKind(url: sourceURL)
        guard kind.opensInsideLeafspan else {
            errorMessage = String(localized: "This file type cannot be opened in Leafspan.")
            return nil
        }

        let destination = LeafspanSafeFileCopier.importDestinationURL(
            for: sourceURL,
            in: dir,
            fallbackTitle: String(localized: "Untitled Note")
        )
        do {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: destination)
            try LeafspanSafeFileCopier.copyItemSafely(from: sourceURL, to: destination, workspaceRoot: root)
            let imported = LeafspanDocument(url: destination, kind: kind, modifiedAt: Date())
            applyLocalInsert(imported)
            if selectImmediately {
                selectedDocument = imported
            }
            return imported
        } catch LeafspanSafeCopyError.cloudPlaceholderNotDownloaded {
            errorMessage = String(localized: "This file is stored in iCloud and has not finished downloading.")
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }


    @discardableResult
    func createNewHandwrittenNote(
        title: String,
        canvasMode: LeafspanInkCanvasMode = .paged,
        paperPreset: LeafspanInkPaperPreset = .a4,
        orientation: LeafspanInkPageOrientation = .portrait,
        starterTemplate: LeafspanHandwrittenStarterTemplate = .blank,
        inDirectory customDir: URL? = nil,
        selectImmediately: Bool = true
    ) async -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            title,
            fallback: String(localized: "Handwritten Note")
        )
        let candidate = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: dir,
            baseName: safeBase,
            pathExtension: "leafnote"
        )
        let effectivePreset: LeafspanInkPaperPreset = canvasMode == .infinite ? .infinite : paperPreset
        let canvasSize = effectivePreset.canvasSize(orientation: orientation)
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let starter = LeafspanHandwrittenStarterTemplate.starterDiagram(
            for: starterTemplate,
            pageID: pageID,
            canvasSize: canvasSize,
            labels: LeafspanHandwrittenStarterTemplate.localizedLabels
        )
        let initialLayer = LeafspanInkLayerDescriptor(
            id: LeafspanInkLayerID(rawValue: "layer-page-1"),
            pageID: pageID
        )
        let descriptor = LeafspanInkDocumentDescriptor(
            canvasMode: canvasMode,
            paperPreset: effectivePreset,
            orientation: orientation,
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: canvasSize)
                )
            ],
            layers: [initialLayer],
            nodes: starter.nodes,
            connectors: starter.connectors
        )
        do {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: candidate)
            let packageStore = LeafspanInkPackageStore(rootURL: candidate)
            try await packageStore.createDocument(descriptor)
            let created = LeafspanDocument(url: candidate, kind: .handwritten, modifiedAt: Date())
            applyLocalInsert(created, selectOnDeepRefresh: selectImmediately)
            if selectImmediately {
                selectedDocument = created
            }
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return created
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func createNoteFromTemplate(
        _ template: LeafspanNoteTemplate,
        inDirectory customDir: URL? = nil,
        title: String? = nil
    ) -> LeafspanDocument? {
        guard let root, let dir = customDir ?? creationDirectory() else { return nil }
        let resolvedTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? title!.trimmingCharacters(in: .whitespacesAndNewlines)
            : template.name
        do {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: dir)
            let createdURL = try LeafspanTemplateKit.createNote(
                from: template,
                in: dir,
                workspaceRoot: root,
                title: resolvedTitle
            )
            let doc = LeafspanDocument(url: createdURL, kind: .markdown, modifiedAt: Date())
            applyLocalInsert(doc)
            selectedDocument = doc
            return doc
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func seedStarterTemplates() {
        guard let root else { return }
        do {
            _ = try LeafspanTemplateKit.seedStarterTemplates(in: root)
            availableTemplates = LeafspanTemplateKit.discoverTemplates(in: root)
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func createStarterGuide(inDirectory customDir: URL? = nil) async -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
        let language = LeafspanStarterGuideKit.Language.fromPreferredLanguages()
        do {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: dir)
            let result = try await LeafspanStarterGuideKit.createStarterGuide(
                in: dir,
                language: language
            )
            let welcomeDoc = LeafspanDocument(url: result.welcomeNoteURL, kind: .markdown, modifiedAt: Date())
            let folderDoc = LeafspanDocument(
                url: result.folderURL,
                kind: .folder,
                children: [welcomeDoc],
                modifiedAt: Date()
            )
            applyLocalInsert(folderDoc)
            selectedDocument = welcomeDoc
            refresh(selecting: result.welcomeNoteURL)
            return welcomeDoc
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func resolveLeafnoteDocument(
        target: String,
        relativeTo baseURL: URL?
    ) -> LeafspanDocument? {
        let (pathPart, _) = LeafspanMarkdownAttachmentDestination.splitPathAndFragment(target)
        guard !pathPart.isEmpty else { return nil }
        let decoded = pathPart.removingPercentEncoding ?? pathPart
        let normalizedName = decoded.lowercased().hasSuffix(".leafnote") ? decoded : decoded + ".leafnote"

        if let baseDir = baseURL?.deletingLastPathComponent() {
            let direct = baseDir.appendingPathComponent(normalizedName).standardizedFileURL
            if let found = document(at: direct) {
                return found
            }
            if let root {
                if case .success(let validated) = LeafspanPathSecurity.validateContainedURL(direct, in: root, allowSymlinks: false),
                   FileManager.default.fileExists(atPath: validated.path) {
                    return LeafspanDocument(url: validated, kind: .handwritten)
                }
            } else if FileManager.default.fileExists(atPath: direct.path) {
                return LeafspanDocument(url: direct, kind: .handwritten)
            }
        }

        if let root {
            let fromRoot = root.appendingPathComponent(normalizedName).standardizedFileURL
            if let found = document(at: fromRoot) {
                return found
            }
        }

        let targetLower = URL(fileURLWithPath: normalizedName).deletingPathExtension().lastPathComponent.lowercased()
        let normalizedLower = normalizedName.lowercased()
        return handwrittenDocuments.first { doc in
            doc.name.lowercased() == targetLower || doc.url.lastPathComponent.lowercased() == normalizedLower
        }
    }

    func releaseAccess() {
        scanTask?.cancel()
        indexTask?.cancel()
        searchTask?.cancel()
        shortNoteTask?.cancel()
        guard let accessingURL else { return }
        access.endAccess(to: accessingURL)
        self.accessingURL = nil
    }


    private func activateWorkspaceAsync(
        _ url: URL,
        persistBookmark: Bool
    ) async {
        releaseAccess()

        let didStart = access.beginAccess(to: url)
        let accessStatus = await Task.detached(priority: .userInitiated) {
            LeafspanWorkspaceAccessEvaluator.evaluate(
                resolvedURL: url,
                bookmarkIsStale: persistBookmark,
                securityScopeGranted: didStart,
                lastKnownPath: url.path
            )
        }.value

        guard !Task.isCancelled else {
            if didStart { access.endAccess(to: url) }
            isRestoringWorkspace = false
            return
        }

        finalizeWorkspaceActivation(
            url: url,
            didStart: didStart,
            accessStatus: accessStatus,
            persistBookmark: persistBookmark
        )
    }

    private func activateWorkspace(
        _ url: URL,
        persistBookmark: Bool
    ) {
        releaseAccess()
        let didStart = access.beginAccess(to: url)
        let accessStatus = LeafspanWorkspaceAccessEvaluator.evaluate(
            resolvedURL: url,
            bookmarkIsStale: persistBookmark,
            securityScopeGranted: didStart,
            lastKnownPath: url.path
        )
        finalizeWorkspaceActivation(
            url: url,
            didStart: didStart,
            accessStatus: accessStatus,
            persistBookmark: persistBookmark
        )
    }

    private func finalizeWorkspaceActivation(
        url: URL,
        didStart: Bool,
        accessStatus: LeafspanWorkspaceAccessStatus,
        persistBookmark: Bool
    ) {
        isRestoringWorkspace = false
        switch accessStatus {
        case .accessible:
            reauthorizationRequiredPath = nil
        case .permissionRevokedNeedsReauthorization(let lastKnownPath, _):
            if didStart { access.endAccess(to: url) }
            IPadWorkspaceBookmarkStore.clear()
            reauthorizationRequiredPath = lastKnownPath
            errorMessage = String(localized: "Workspace permission expired or was revoked. Choose the folder again to reauthorize.")
            root = nil
            clearWorkspaceDerivedState()
            isLoadingWorkspace = false
            return
        case .offlineOrEvicted(_, let detail):
            if didStart { access.endAccess(to: url) }
            errorMessage = detail
            root = nil
            clearWorkspaceDerivedState()
            isLoadingWorkspace = false
            return
        case .missingDirectory(let lastKnownPath):
            if didStart { access.endAccess(to: url) }
            IPadWorkspaceBookmarkStore.clear()
            reauthorizationRequiredPath = lastKnownPath
            errorMessage = String(localized: "Workspace folder could not be found. Choose it again.")
            root = nil
            clearWorkspaceDerivedState()
            isLoadingWorkspace = false
            return
        }

        accessingURL = didStart ? url : nil
        root = url
        UserDefaults.standard.set(url.standardizedFileURL.path, forKey: "leafspan.ipad.workspace.lastPath")
        clearWorkspaceDerivedState()

        if persistBookmark {
            Task.detached(priority: .utility) {
                try? IPadWorkspaceBookmarkStore.save(url)
            }
        }

        loadFavorites()
        refresh()
    }

    private func findDocument(
        path: String,
        in documents: [LeafspanDocument]
    ) -> LeafspanDocument? {
        for document in documents {
            if document.url.standardizedFileURL.path == path {
                return document
            }
            if let child = findDocument(path: path, in: document.children) {
                return child
            }
        }
        return nil
    }
}


extension LeafspanHandwrittenStarterTemplate {
    var localizedTitle: String {
        switch self {
        case .blank: String(localized: "Blank")
        case .flowchart: String(localized: "Flowchart")
        case .architecture: String(localized: "Architecture")
        case .cornell: String(localized: "Cornell Notes")
        }
    }

    static var localizedLabels: LeafspanHandwrittenStarterTemplate.Labels {
        Labels(
            start: String(localized: "Start"),
            process: String(localized: "Process"),
            decision: String(localized: "Decision"),
            done: String(localized: "Done"),
            retry: String(localized: "Retry"),
            yes: String(localized: "Yes"),
            no: String(localized: "No"),
            cuesAndQuestions: String(localized: "Cues & Questions"),
            notes: String(localized: "Notes"),
            summary: String(localized: "Summary")
        )
    }
}
