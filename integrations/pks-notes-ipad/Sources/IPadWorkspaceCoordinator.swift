import Foundation
import LeafspanShared

@MainActor
final class IPadWorkspaceCoordinator: ObservableObject {
    typealias WorkspaceStats = IPadWorkspaceStats
    typealias SectionCounts = IPadWorkspaceSectionCounts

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
    @Published private(set) var evictedShortNotesCount: Int = 0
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
    @Published private(set) var trashedItemCount: Int = 0
    @Published private(set) var trashRevision: Int = 0
    @Published private(set) var tagIndex: LeafspanTagIndex = .empty
    private var rawTagIndex: LeafspanTagIndex = .empty
    @Published private(set) var availableTemplates: [LeafspanNoteTemplate] = []
    private var documentsByPath: [String: LeafspanDocument] = [:]
    @Published private(set) var searchResult = LeafspanWorkspaceSearch.Result()
    @Published private(set) var isSearching = false
    @Published var searchQuery = ""
    @Published private(set) var favoriteLocators: Set<String> = []

    private let access = SecurityScopedWorkspaceAccess()
    private var accessingURL: URL?
    private(set) var searchEntries: [LeafspanSearchEntry] = []
    private var scanTask: Task<Void, Never>?
    private var indexTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var shortNoteTask: Task<Void, Never>?
    private var widgetSnapshotSyncTask: Task<Void, Never>?
    private var shareFoldersSyncTask: Task<Void, Never>?
    private var didAttemptWorkspaceRestore = false
    var onDocumentLocationChanged: ((URL, URL?) -> Void)?
    var onLockedDocumentsRestored: (([URL]) -> Void)?
    var contentProtectedNotePathsProvider: (() -> Set<String>)?
    var lockedNotePathsProvider: (() -> Set<String>)?
    var isAppLockEnabledProvider: (() -> Bool)?

    private var contentProtectedPaths: Set<String> {
        contentProtectedNotePathsProvider?() ?? []
    }

    private var lockedPathsForWidget: Set<String> {
        lockedNotePathsProvider?() ?? contentProtectedNotePathsProvider?() ?? []
    }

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
        let expectedRoot = root?.standardizedFileURL
        let snapshot = await IPadWorkspaceMaintenanceService.scanStorageInventory(workspaceRoot: root)
        guard !Task.isCancelled, root?.standardizedFileURL == expectedRoot else { return }
        storageInventory = snapshot
    }

    @discardableResult
    func clearRebuildableCaches() async -> UInt64 {
        let expectedRoot = root?.standardizedFileURL
        let reclaimed = await IPadWorkspaceMaintenanceService.clearRebuildableCaches(workspaceRoot: root)
        guard !Task.isCancelled, root?.standardizedFileURL == expectedRoot else { return reclaimed }
        maintenanceStatus.lastSuccessAt = Date()
        maintenanceStatus.lastErrorSummary = nil
        await refreshStorageInventory()
        return reclaimed
    }

    func refreshCloudConflicts() async {
        let expectedRoot = root?.standardizedFileURL
        let conflicts = await IPadWorkspaceMaintenanceService.scanCloudConflicts(workspaceRoot: root)
        guard !Task.isCancelled, root?.standardizedFileURL == expectedRoot else { return }
        unresolvedCloudConflicts = conflicts
    }

    @discardableResult
    func resolveCloudConflict(
        _ item: LeafspanCloudConflictItem,
        strategy: LeafspanCloudConflictResolutionStrategy,
        canMutate: (@MainActor () -> Bool)? = nil
    ) async throws -> URL? {
        let expectedRoot = root?.standardizedFileURL
        let archivedURL = try await IPadWorkspaceMaintenanceService.resolveCloudConflict(
            item,
            strategy: strategy,
            workspaceRoot: root,
            canMutate: { [weak self] in
                guard let self, !Task.isCancelled else { return false }
                guard self.root?.standardizedFileURL == expectedRoot else { return false }
                return canMutate?() ?? true
            }
        )
        guard !Task.isCancelled, root?.standardizedFileURL == expectedRoot else { return archivedURL }
        await refreshCloudConflicts()
        guard !Task.isCancelled, root?.standardizedFileURL == expectedRoot else { return archivedURL }
        reconcileResolvedConflictState(item: item, strategy: strategy, resultURL: archivedURL)
        if archivedURL != nil || strategy != .keepBoth {
            refresh()
        }
        return archivedURL
    }

    private func reconcileResolvedConflictState(
        item: LeafspanCloudConflictItem,
        strategy: LeafspanCloudConflictResolutionStrategy,
        resultURL: URL?
    ) {
        let followUp = IPadWorkspaceMaintenanceService.conflictResolutionFollowUp(
            item: item,
            strategy: strategy,
            resultURL: resultURL
        )
        if let copyStd = followUp.copyURL {
            reconcileDocumentLocationChange(from: copyStd, to: followUp.keptCopyURL)
            if selectedDocument?.url.standardizedFileURL == copyStd {
                selectedDocument = followUp.keptCopyURL.map {
                    LeafspanDocument(url: $0, kind: LeafspanDocumentKind(url: $0), modifiedAt: Date())
                }
            }
        }
        if let restoredOriginal = followUp.restoredOriginalURL {
            NotificationCenter.default.post(name: .leafspanDocumentDidRestore, object: restoredOriginal)
        }
    }

    @discardableResult
    func requestCloudDownload(for item: LeafspanCloudConflictItem) async throws -> URL {
        let expectedRoot = root?.standardizedFileURL
        let target = try await IPadWorkspaceMaintenanceService.requestCloudDownload(for: item.url)
        guard !Task.isCancelled, root?.standardizedFileURL == expectedRoot else { return target }
        await refreshCloudConflicts()
        return target
    }

    func verifyWorkspaceIntegrity() async {
        guard let root else {
            maintenanceStatus.lastIntegrityCheckAt = Date()
            maintenanceStatus.lastIntegrityStatus = .unavailable
            return
        }
        let expectedRoot = root.standardizedFileURL
        let result = await IPadWorkspaceMaintenanceService.verifyIntegrity(workspaceRoot: root)
        guard !Task.isCancelled, self.root?.standardizedFileURL == expectedRoot else { return }
        unresolvedCloudConflicts = result.conflicts
        maintenanceStatus.deferredCount = result.datalessCount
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
            let shallowOutcome = await IPadWorkspaceDocumentTree.scanSummary(root: currentRoot, recursive: false, priority: .userInitiated)
            guard let self, !Task.isCancelled, self.root?.standardizedFileURL == currentRoot.standardizedFileURL else { return }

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
            let fullOutcome = await IPadWorkspaceDocumentTree.scanSummary(root: currentRoot, recursive: true, priority: .utility)
            guard !Task.isCancelled, self.root == currentRoot else { return }

            self.hasCompletedFullScan = true
            if case .success(let summary) = fullOutcome {
                self.applyFullScanSummary(summary, currentRoot: currentRoot, refreshRequest: refreshRequest)
            }
        }
    }

    private func clearWorkspaceDerivedState() {
        hasCompletedFullScan = false
        documents = []
        flattenedOpenableDocuments = []
        markdownDocuments = []
        shortNoteDocuments = []
        shortNotes = []
        evictedShortNotesCount = 0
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
        rawTagIndex = .empty
        availableTemplates = []
        unresolvedCloudConflicts = []
        storageInventory = nil
        openTabs = []
        selectedDocument = nil
        trashedItemCount = 0
        trashRevision &+= 1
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
        _ summary: IPadWorkspaceSummary,
        currentRoot: URL,
        refreshRequest: IPadWorkspaceRefreshSelectionPolicy.Request
    ) {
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
        drainWidgetOutboxIfNeeded()
        drainShareInboxIfNeeded()
        if let target = refreshRequest.resolvedTarget(currentSelection: selectedDocument, currentRevision: selectionRevision, availableByPath: summary.byPath) {
            selectedDocument = target
        }

        scheduleDeferredIndexRebuild(pruneCaches: true, validPaths: validPaths, scanConflicts: true)
        refreshTrashedItemCountInBackground(for: currentRoot)
    }

    private func refreshTrashedItemCountInBackground(for expectedRoot: URL) {
        let baselineTrashRevision = trashRevision
        Task.detached(priority: .utility) { [weak self] in
            let count = LeafspanDocumentTrashManager.listTrashed(workspaceRoot: expectedRoot).count
            await MainActor.run { [weak self] in
                guard let self,
                      self.root == expectedRoot,
                      self.trashRevision == baselineTrashRevision else { return }
                if self.trashedItemCount != count {
                    self.trashedItemCount = count
                    self.trashRevision &+= 1
                }
            }
        }
    }

    func refreshTrashedItemCount() {
        let count = trashedDocuments().count
        if trashedItemCount != count {
            trashedItemCount = count
            trashRevision &+= 1
        }
    }

    private func applySummary(_ summary: IPadWorkspaceSummary) {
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
        self.syncShareFoldersSnapshot()
    }

    @discardableResult func refreshShortNotes() -> Task<Void, Never>? {
        shortNoteTask?.cancel()
        guard let currentRoot = root else {
            shortNoteDocuments = []
            shortNotes = []
            evictedShortNotesCount = 0
            return nil
        }
        let docsSnapshot = markdownDocuments
        let lockedPaths = lockedPathsForWidget
        let appLockEnabled = isAppLockEnabledProvider?() ?? false
        let task = Task { [weak self] in
            let collected = await IPadShortNoteService.collectAndSyncInBackground(
                from: docsSnapshot,
                workspaceRoot: currentRoot,
                lockedNotePaths: lockedPaths,
                appLockEnabled: appLockEnabled
            )
            guard let self, !Task.isCancelled, self.root?.standardizedFileURL == currentRoot.standardizedFileURL else { return }
            var changed = false
            if self.shortNoteDocuments != collected.documents {
                self.shortNoteDocuments = collected.documents
                changed = true
            }
            if self.shortNotes != collected.notes {
                self.shortNotes = collected.notes
                changed = true
            }
            if self.evictedShortNotesCount != collected.evictedCount {
                self.evictedShortNotesCount = collected.evictedCount
                changed = true
            }
            if changed {
                self.libraryRevision &+= 1
            }
        }
        shortNoteTask = task
        return task
    }

    func syncWidgetShortNotesSnapshot() {
        widgetSnapshotSyncTask?.cancel()
        guard let currentRoot = root else { return }
        let notesSnapshot = shortNotes
        let lockedPaths = lockedPathsForWidget
        let appLockEnabled = isAppLockEnabledProvider?() ?? false
        let workspaceName = currentRoot.lastPathComponent
        widgetSnapshotSyncTask = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return }
            let widgetNotes = IPadLockedNotePrivacyPolicy.widgetVisibleShortNotes(
                notesSnapshot,
                workspaceRoot: currentRoot,
                lockedNotePaths: lockedPaths,
                appLockEnabled: appLockEnabled
            )
            guard !Task.isCancelled else { return }
            IPadShortNoteService.syncWidgetSnapshot(shortNotes: widgetNotes, workspaceName: workspaceName)
        }
    }

    func syncShareFoldersSnapshot() {
        shareFoldersSyncTask?.cancel()
        guard let currentRoot = root else { return }
        let foldersSnapshot = allFolders
        let lockedPaths = lockedPathsForWidget
        let appLockEnabled = isAppLockEnabledProvider?() ?? false
        shareFoldersSyncTask = IPadShareInboxService.syncFoldersSnapshotInBackground(
            folders: foldersSnapshot,
            workspaceRoot: currentRoot,
            lockedPaths: lockedPaths,
            appLockEnabled: appLockEnabled
        )
    }

    func drainWidgetOutboxIfNeeded() {
        guard let currentRoot = root else { return }
        Task { [weak self] in
            let result = await IPadShortNoteService.drainWidgetOutboxInBackground(workspaceRoot: currentRoot)
            guard let self, !Task.isCancelled, self.root?.standardizedFileURL == currentRoot.standardizedFileURL else { return }
            if result.droppedCount > 0 || result.errorMessage != nil {
                self.errorMessage = IPadShortNoteService.mergedOutboxDropWarning(
                    existingError: self.errorMessage,
                    droppedCount: result.droppedCount,
                    errorMessage: result.errorMessage
                )
            }
            if result.importedCount > 0 {
                self.refresh()
            }
        }
    }

    func drainShareInboxIfNeeded() {
        guard let currentRoot = root else { return }
        Task { [weak self] in
            let result = await IPadShareInboxService.drainInboxInBackground(workspaceRoot: currentRoot)
            guard let self, !Task.isCancelled, self.root?.standardizedFileURL == currentRoot.standardizedFileURL else { return }
            if result.quarantinedCount > 0, self.errorMessage == nil {
                self.errorMessage = result.lastErrorMessage
                    ?? String(localized: "Some shared items could not be imported and were moved to quarantine.")
            }
            guard result.importedCount > 0 else { return }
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
        rebuildWikiLinkCandidates()
        libraryRevision &+= 1
    }

    private func rebuildWikiLinkCandidates() {
        let visibleDocs = IPadLockedNotePrivacyPolicy.filterDocuments(
            flattenedOpenableDocuments,
            protectedPaths: contentProtectedPaths
        )
        let candidates = visibleDocs.map { LeafspanWikiLinkCandidate(document: $0, workspaceRoot: root) }
        if wikiLinkCandidates != candidates {
            wikiLinkCandidates = candidates
        }
    }

    private func scheduleDeferredIndexRebuild(
        pruneCaches: Bool = false,
        validPaths: Set<String> = [],
        scanConflicts: Bool = false
    ) {
        guard let currentRoot = root else { return }
        let snapshot = documents
        let existingEntries = searchEntries
        indexTask?.cancel()
        // Defer pinyin search index slightly so opening & rendering the first doc gets 100% CPU priority.
        indexTask = Task { [weak self] in
            guard let result = await IPadWorkspaceMaintenanceService.buildDeferredIndex(
                documents: snapshot,
                root: currentRoot,
                existingEntries: existingEntries,
                pruneCaches: pruneCaches,
                validPaths: validPaths,
                scanConflicts: scanConflicts
            ) else {
                return
            }
            guard let self, !Task.isCancelled, self.root?.standardizedFileURL == currentRoot.standardizedFileURL else { return }
            self.searchEntries = result.entries
            self.rawTagIndex = result.tagIndex
            let filteredTagIndex = IPadLockedNotePrivacyPolicy.filterTagIndex(
                result.tagIndex,
                protectedPaths: self.contentProtectedPaths
            )
            if self.tagIndex != filteredTagIndex {
                self.tagIndex = filteredTagIndex
                self.libraryRevision &+= 1
            }
            if self.availableTemplates != result.templates {
                self.availableTemplates = result.templates
            }
            if let conflicts = result.conflicts {
                self.unresolvedCloudConflicts = conflicts
            }
            if !self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.updateSearch(self.searchQuery)
            }
        }
    }

    func reconcileContentProtectionChange() {
        rebuildWikiLinkCandidates()
        let filteredTagIndex = IPadLockedNotePrivacyPolicy.filterTagIndex(
            rawTagIndex,
            protectedPaths: contentProtectedPaths
        )
        if tagIndex != filteredTagIndex {
            tagIndex = filteredTagIndex
            libraryRevision &+= 1
        }
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updateSearch(searchQuery)
        }
    }

    private func applyLocalInsert(_ doc: LeafspanDocument, selectOnDeepRefresh: Bool = true) {
        guard let root else {
            refresh()
            return
        }
        guard let updated = IPadWorkspaceDocumentTree.applyingInsert(doc, into: documents, root: root) else {
            refresh(selecting: selectOnDeepRefresh ? doc.url : nil)
            return
        }
        applySummary(IPadWorkspaceDocumentTree.summarize(updated))
        scheduleDeferredIndexRebuild()
    }

    private func applyLocalRemove(id: String) {
        let updated = IPadWorkspaceDocumentTree.removing(id: id, from: documents)
        applySummary(IPadWorkspaceDocumentTree.summarize(updated))
        scheduleDeferredIndexRebuild()
    }

    private func applyLocalReplace(old: LeafspanDocument, with newDoc: LeafspanDocument) {
        guard let root else {
            refresh()
            return
        }
        guard let updated = IPadWorkspaceDocumentTree.applyingReplace(old: old, with: newDoc, in: documents, root: root) else {
            refresh(selecting: newDoc.url)
            return
        }
        applySummary(IPadWorkspaceDocumentTree.summarize(updated))
        if old.kind == .folder && !old.children.isEmpty {
            refresh()
        } else {
            scheduleDeferredIndexRebuild()
        }
    }

    func documents(matchingTag tag: String) -> [LeafspanDocument] {
        let matchedPaths = rawTagIndex.paths(matchingTag: tag, includeChildren: true)
        guard !matchedPaths.isEmpty else { return [] }
        let protectedPaths = contentProtectedPaths
        return markdownDocuments.filter {
            let path = $0.url.standardizedFileURL.path
            return matchedPaths.contains(path)
                && !IPadLockedNotePrivacyPolicy.isProtectedURL($0.url, protectedPaths: protectedPaths)
        }
    }

    func metadataSearchHits(for query: String) -> [LeafspanSearchHit] {
        let protectedPaths = contentProtectedPaths
        let visibleDocsByPath = protectedPaths.isEmpty
            ? documentsByPath
            : documentsByPath.filter {
                !IPadLockedNotePrivacyPolicy.isProtectedURL($0.value.url, protectedPaths: protectedPaths)
            }
        return rawTagIndex.searchHits(forQuery: query, documentsByPath: visibleDocsByPath)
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

        let protectedPaths = contentProtectedPaths
        let metaHits = metadataSearchHits(for: trimmed)
        let initialLockedHits = IPadLockedNotePrivacyPolicy.titleOnlyMatches(
            for: trimmed,
            in: flattenedOpenableDocuments,
            protectedPaths: protectedPaths
        )
        if !metaHits.isEmpty || !initialLockedHits.isEmpty {
            searchResult = LeafspanWorkspaceSearch.Result(
                hits: IPadLockedNotePrivacyPolicy.mergeLibraryHits(
                    metaHits: metaHits,
                    searchHits: [],
                    lockedTitleHits: initialLockedHits
                )
            )
        }

        let entries = searchEntries
        let fallbackDocuments = entries.isEmpty ? documents : []
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }

            let worker = Task.detached(priority: .userInitiated) {
                IPadWorkspaceMaintenanceService.runWorkspaceSearch(
                    entries: entries,
                    fallbackDocuments: fallbackDocuments,
                    root: root,
                    query: trimmed,
                    protectedPaths: protectedPaths
                )
            }
            let searchOutput = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }

            guard !Task.isCancelled, self.root == root, searchQuery == query else { return }
            if let builtEntries = searchOutput.builtEntries, self.searchEntries.isEmpty {
                self.searchEntries = builtEntries
            }
            let liveProtectedPaths = contentProtectedPaths
            let safeMetaHits = metadataSearchHits(for: trimmed)
            let safeSearchHits = IPadLockedNotePrivacyPolicy.sanitizedHits(
                searchOutput.result.hits,
                protectedPaths: liveProtectedPaths,
                resolveURL: { [weak self] hit in
                    self?.document(withID: hit.uri)?.url ?? hit.localFileURL
                }
            )
            let lockedTitleHits = IPadLockedNotePrivacyPolicy.titleOnlyMatches(
                for: trimmed,
                in: flattenedOpenableDocuments,
                protectedPaths: liveProtectedPaths
            )
            searchResult = LeafspanWorkspaceSearch.Result(
                hits: IPadLockedNotePrivacyPolicy.mergeLibraryHits(
                    metaHits: safeMetaHits,
                    searchHits: safeSearchHits,
                    lockedTitleHits: lockedTitleHits
                )
            )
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
        documentsByPath[id] ?? IPadWorkspaceDocumentTree.findDocument(path: id, in: documents)
    }

    @discardableResult
    func createNewFolder(name: String, inDirectory customDir: URL? = nil) -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
        do {
            let created = try IPadWorkspaceDocumentFactory.createFolder(name: name, in: dir)
            applyLocalInsert(created)
            return created
        } catch {
            setErrorMessage(error)
            return nil
        }
    }

    @discardableResult
    func createNewNote(
        title: String = "",
        inDirectory customDir: URL? = nil,
        initialContent: String? = nil,
        selectImmediately: Bool = true
    ) -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
        do {
            let created = try IPadWorkspaceDocumentFactory.createNote(
                title: title,
                in: dir,
                initialContent: initialContent
            )
            applyLocalInsert(created, selectOnDeepRefresh: selectImmediately)
            if selectImmediately { selectedDocument = created }
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return created
        } catch {
            setErrorMessage(error)
            return nil
        }
    }

    @discardableResult
    func quickCapture(
        text: String,
        title: String = "",
        tags: [String] = [],
        inDirectory customDir: URL? = nil,
        openAfterSave: Bool = false,
        source: String? = nil
    ) -> LeafspanDocument? {
        let trimmedBody = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty, let targetRoot = customDir ?? creationDirectory() else { return nil }
        do {
            let outcome = try IPadWorkspaceDocumentFactory.quickCapture(
                trimmedBody: trimmedBody,
                title: title,
                tags: tags,
                in: targetRoot,
                workspaceRoot: root,
                source: source
            )
            applyLocalInsert(outcome.document, selectOnDeepRefresh: openAfterSave)
            if outcome.isShortNote { refreshShortNotes() }
            if openAfterSave { selectedDocument = outcome.document }
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return outcome.document
        } catch {
            setErrorMessage(error)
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
            setErrorMessage(error)
        }
    }

    @discardableResult
    func duplicateDocument(_ document: LeafspanDocument) -> LeafspanDocument? {
        guard document.kind != .folder else { return nil }
        let destination = LeafspanWorkspacePathUtilities.uniqueDuplicateURL(
            for: document.url,
            copySuffix: "Copy"
        )
        do {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: destination)
            try LeafspanSafeFileCopier.copyItemSafely(from: document.url, to: destination, workspaceRoot: root)
            let duplicated = LeafspanDocument(url: destination, kind: document.kind, modifiedAt: Date())
            applyLocalInsert(duplicated)
            return duplicated
        } catch {
            setErrorMessage(error)
            return nil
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
            setErrorMessage(error)
            return false
        }
    }

    private func commitRelocation(of document: LeafspanDocument, to destination: URL) throws {
        try IPadWorkspaceSaveLifecycle.performRelocation(from: document.url, to: destination)
        if let currentRoot = root {
            do {
                _ = try LeafspanDocumentVersionHistory.relocateHistory(
                    from: document.url,
                    to: destination,
                    workspaceRoot: currentRoot,
                    isDirectory: document.kind == .folder
                )
            } catch {
                NSLog(
                    "[IPadWorkspaceCoordinator] Version history relocation failed (%@ -> %@): %@",
                    document.url.path,
                    destination.path,
                    error.localizedDescription
                )
                errorMessage = String(localized: "Version history could not be moved with this item.")
            }
        }
        _ = applyRelocationState(of: document, to: destination)
    }

    @discardableResult
    private func applyRelocationState(of document: LeafspanDocument, to destination: URL, selectImmediately: Bool = false) -> LeafspanDocument {
        let sourceDoc = self.document(at: document.url) ?? document
        let wasSelected = selectedDocument?.id == sourceDoc.id
        let selectedDescendant = LeafspanWorkspacePathUtilities.isDescendant(selectedDocument?.url, ofFolder: sourceDoc.url)
        reconcileDocumentLocationChange(from: sourceDoc.url, to: destination)
        let rebasedChildren = LeafspanWorkspacePathUtilities.rebasedSubtree(sourceDoc.children, oldRoot: sourceDoc.url, newRoot: destination)
        let relocated = LeafspanDocument(url: destination, kind: sourceDoc.kind, children: rebasedChildren, modifiedAt: Date())
        applyLocalReplace(old: sourceDoc, with: relocated)
        if wasSelected || selectImmediately {
            selectedDocument = relocated
        } else if selectedDescendant, let currentSel = selectedDocument,
                  let migrated = LeafspanWorkspacePathUtilities.rebasedURL(for: currentSel.url, oldRoot: sourceDoc.url, newRoot: destination) {
            selectedDocument = self.document(at: migrated) ?? LeafspanDocument(url: migrated, kind: currentSel.kind)
        }
        return relocated
    }

    @discardableResult
    func promoteShortNote(
        _ document: LeafspanDocument,
        selectImmediately: Bool = true,
        appLock: IPadAppLockController? = nil
    ) async -> LeafspanDocument? {
        guard let currentRoot = root else { return nil }
        let expectedRoot = currentRoot.standardizedFileURL
        do {
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(for: document)
            guard root?.standardizedFileURL == expectedRoot else { return nil }
            let isSourceLocked = !IPadLockedNotePrivacyPolicy.trashedLockedRelativePaths(
                for: document.url,
                isFolder: false,
                lockedPaths: lockedPathsForWidget
            ).isEmpty
            let newURL = try await IPadShortNoteService.promoteToLongNoteAsync(
                at: document.url,
                workspaceRoot: expectedRoot,
                isSourceLocked: isSourceLocked
            )
            guard root?.standardizedFileURL == expectedRoot else {
                IPadShortNoteService.reconcileStalePromoteLocation(
                    from: document.url,
                    to: newURL,
                    appLock: appLock
                )
                return nil
            }
            let promoted = applyRelocationState(of: document, to: newURL, selectImmediately: selectImmediately)
            appLock?.reconcileLocationChange(from: document.url, to: newURL)
            refreshTrashedItemCount()
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return promoted
        } catch {
            if root?.standardizedFileURL == expectedRoot { setErrorMessage(error) }
            return nil
        }
    }

    @discardableResult
    func deleteDocument(_ document: LeafspanDocument) -> Bool {
        do {
            let wasSelected = selectedDocument?.id == document.id
            let selectedDescendant = LeafspanWorkspacePathUtilities.isDescendant(selectedDocument?.url, ofFolder: document.url)
            if let currentRoot = root {
                let lockedRelativePaths = IPadLockedNotePrivacyPolicy.trashedLockedRelativePaths(
                    for: document.url,
                    isFolder: document.kind == .folder,
                    lockedPaths: lockedPathsForWidget
                )
                try IPadWorkspaceSaveLifecycle.performMoveToTrash(
                    at: document.url,
                    kind: document.kind,
                    workspaceRoot: currentRoot,
                    lockedRelativePaths: lockedRelativePaths
                )
            } else {
                try IPadWorkspaceSaveLifecycle.performDeletion(at: document.url)
            }
            reconcileDocumentLocationChange(from: document.url, to: nil)
            if wasSelected || selectedDescendant {
                selectedDocument = nil
            }
            applyLocalRemove(id: document.id)
            trashedItemCount = trashedDocuments().count
            trashRevision &+= 1
            return true
        } catch {
            setErrorMessage(error)
            return false
        }
    }

    func trashedDocuments() -> [LeafspanTrashedDocument] {
        guard let currentRoot = root else { return [] }
        return LeafspanDocumentTrashManager.listTrashed(workspaceRoot: currentRoot)
    }

    @discardableResult
    func restoreTrashedDocumentOrThrow(_ entry: LeafspanTrashedDocument) throws -> LeafspanDocumentRestoreResult {
        guard let currentRoot = root else {
            throw LeafspanDocumentTrashError.outsideWorkspace
        }
        let result = try LeafspanDocumentTrashManager.restore(entry.id, workspaceRoot: currentRoot)
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: result.restoredURL)
        IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: result.restoredURL)
        let restoredLockedURLs = IPadLockedNotePrivacyPolicy.restoredLockedURLs(for: result)
        if !restoredLockedURLs.isEmpty {
            onLockedDocumentsRestored?(restoredLockedURLs)
        }
        trashedItemCount = trashedDocuments().count
        trashRevision &+= 1
        refresh(selecting: selectedDocument?.url)
        return result
    }

    @discardableResult
    func restoreTrashedDocument(_ entry: LeafspanTrashedDocument) -> LeafspanDocumentRestoreResult? {
        do {
            return try restoreTrashedDocumentOrThrow(entry)
        } catch {
            setErrorMessage(error)
            return nil
        }
    }

    func permanentlyDeleteTrashedDocumentOrThrow(_ entry: LeafspanTrashedDocument) throws {
        guard let currentRoot = root else {
            throw LeafspanDocumentTrashError.outsideWorkspace
        }
        try LeafspanDocumentTrashManager.permanentlyDelete(entry.id, workspaceRoot: currentRoot)
        trashedItemCount = trashedDocuments().count
        trashRevision &+= 1
    }

    @discardableResult
    func permanentlyDeleteTrashedDocument(_ entry: LeafspanTrashedDocument) -> Bool {
        do {
            try permanentlyDeleteTrashedDocumentOrThrow(entry)
            return true
        } catch {
            setErrorMessage(error)
            return false
        }
    }

    @discardableResult
    func emptyRecentlyDeletedOrThrow() throws -> Int {
        guard let currentRoot = root else {
            throw LeafspanDocumentTrashError.outsideWorkspace
        }
        defer {
            trashedItemCount = trashedDocuments().count
            trashRevision &+= 1
        }
        return try LeafspanDocumentTrashManager.emptyTrash(workspaceRoot: currentRoot)
    }

    @discardableResult
    func emptyRecentlyDeleted() -> Int {
        do {
            return try emptyRecentlyDeletedOrThrow()
        } catch {
            setErrorMessage(error)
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
        let newStd = newURL?.standardizedFileURL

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

        let reconciled = IPadWorkspaceRelocationHelper.reconcileLocationCollections(
            oldURL: oldStd,
            newURL: newStd,
            openTabs: openTabs,
            recentPaths: recentPaths,
            favoriteLocators: favoriteLocators,
            relativeLocator: { relativeLocator(for: $0) }
        )
        openTabs = reconciled.openTabs
        if reconciled.recentPaths != recentPaths {
            recentPaths = reconciled.recentPaths
            UserDefaults.standard.set(reconciled.recentPaths, forKey: "leafspan.ipad.recentDocuments")
        }
        if let nextFavs = reconciled.favoriteLocators {
            favoriteLocators = nextFavs
            persistFavorites()
        }

        IPadWorkspaceSaveLifecycle.migrateStudyNotePreferences(fromPath: oldStd.path, toPath: newStd?.path)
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
        let candidates = IPadLockedNotePrivacyPolicy.filterDocuments(
            flattenedOpenableDocuments,
            protectedPaths: contentProtectedPaths
        )
        return await LeafspanBacklinkScanner.scan(
            target: target,
            candidates: candidates,
            readContent: { url in
                (try? IPadCoordinatedFileReader.loadMarkdown(from: url))?.draft
            }
        )
    }

    func outlinks(for source: LeafspanDocument) async -> LeafspanOutlinkScanResult {
        let protectedPaths = contentProtectedPaths
        guard !IPadLockedNotePrivacyPolicy.isProtectedURL(source.url, protectedPaths: protectedPaths) else {
            return LeafspanOutlinkScanResult()
        }
        return await LeafspanOutlinkScanner.scan(
            source: source,
            candidates: flattenedOpenableDocuments,
            workspaceRoot: root,
            readContent: { url in
                (try? IPadCoordinatedFileReader.loadMarkdown(from: url))?.draft
            }
        )
    }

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
        IPadWorkspaceRelocationHelper.creationDirectory(root: root, selectedDocument: selectedDocument)
    }

    @discardableResult
    func createNewMindMap(title: String, inDirectory customDir: URL? = nil) -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
        do {
            let created = try IPadWorkspaceDocumentFactory.createMindMap(title: title, in: dir)
            applyLocalInsert(created)
            selectedDocument = created
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return created
        } catch {
            setErrorMessage(error)
            return nil
        }
    }

    @discardableResult
    func importDocument(from sourceURL: URL, inDirectory customDir: URL? = nil, selectImmediately: Bool = true) -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
        do {
            let imported = try IPadWorkspaceDocumentFactory.importDocument(
                from: sourceURL,
                into: dir,
                workspaceRoot: root
            )
            applyLocalInsert(imported)
            if selectImmediately {
                selectedDocument = imported
            }
            return imported
        } catch {
            setErrorMessage(error)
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
        let expectedRoot = root?.standardizedFileURL
        do {
            let created = try await IPadWorkspaceDocumentFactory.createHandwrittenNote(
                title: title,
                canvasMode: canvasMode,
                paperPreset: paperPreset,
                orientation: orientation,
                starterTemplate: starterTemplate,
                in: dir
            )
            guard !Task.isCancelled, root?.standardizedFileURL == expectedRoot else { return nil }
            applyLocalInsert(created, selectOnDeepRefresh: selectImmediately)
            if selectImmediately {
                selectedDocument = created
            }
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return created
        } catch {
            if !Task.isCancelled, root?.standardizedFileURL == expectedRoot { setErrorMessage(error) }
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
        do {
            let doc = try IPadWorkspaceDocumentFactory.createNoteFromTemplate(
                template,
                in: dir,
                workspaceRoot: root,
                title: title
            )
            applyLocalInsert(doc)
            selectedDocument = doc
            return doc
        } catch {
            setErrorMessage(error)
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
            setErrorMessage(error)
        }
    }

    @discardableResult
    func createStarterGuide(inDirectory customDir: URL? = nil) async -> LeafspanDocument? {
        guard let dir = customDir ?? creationDirectory() else { return nil }
        let expectedRoot = root?.standardizedFileURL
        do {
            let guide = try await IPadWorkspaceDocumentFactory.createStarterGuide(in: dir)
            guard !Task.isCancelled, root?.standardizedFileURL == expectedRoot else { return nil }
            applyLocalInsert(guide.folder)
            selectedDocument = guide.welcome
            refresh(selecting: guide.welcome.url)
            return guide.welcome
        } catch {
            if !Task.isCancelled, root?.standardizedFileURL == expectedRoot { setErrorMessage(error) }
            return nil
        }
    }

    func resolveLeafnoteDocument(
        target: String,
        relativeTo baseURL: URL?
    ) -> LeafspanDocument? {
        IPadWorkspaceDocumentFactory.resolveLeafnoteDocument(
            target: target,
            relativeTo: baseURL,
            workspaceRoot: root,
            handwrittenDocuments: handwrittenDocuments,
            lookupDocument: { document(at: $0) }
        )
    }

    func releaseAccess() {
        scanTask?.cancel()
        indexTask?.cancel()
        searchTask?.cancel()
        shortNoteTask?.cancel()
        widgetSnapshotSyncTask?.cancel()
        shareFoldersSyncTask?.cancel()
        guard let accessingURL else { return }
        access.endAccess(to: accessingURL)
        self.accessingURL = nil
    }

    private func activateWorkspaceAsync(_ url: URL, persistBookmark: Bool) async {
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

    private func activateWorkspace(_ url: URL, persistBookmark: Bool) {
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
        if let activationError = IPadWorkspaceRelocationHelper.activationErrorMessage(for: accessStatus) {
            if didStart { access.endAccess(to: url) }
            if activationError.clearBookmark {
                IPadWorkspaceBookmarkStore.clear()
            }
            if let path = activationError.reauthPath {
                reauthorizationRequiredPath = path
            }
            errorMessage = activationError.message
            root = nil
            clearWorkspaceDerivedState()
            isLoadingWorkspace = false
            return
        }
        reauthorizationRequiredPath = nil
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

    private func setErrorMessage(_ error: Error) {
        if case LeafspanSafeCopyError.cloudPlaceholderNotDownloaded = error {
            errorMessage = String(localized: "This file is stored in iCloud and has not finished downloading.")
        } else {
            errorMessage = error.localizedDescription
        }
    }
}
