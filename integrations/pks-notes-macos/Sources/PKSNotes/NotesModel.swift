import Foundation
import LeafspanShared
import Darwin
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import OSLog

@MainActor
final class NotesModel: ObservableObject {
    private static let workspaceLogger = Logger(
        subsystem: "com.moretea.pks.notes",
        category: "NotesModel"
    )
    @Published private(set) var root: URL? {
        didSet {
            canonicalRootPath = root?.standardizedFileURL.resolvingSymlinksInPath().path
        }
    }
    private var canonicalRootPath: String?
    @Published private(set) var registeredVaults: [RegisteredVault] = []
    @Published private(set) var files: [NoteItem] = []
    @Published private(set) var loadingFiles = false
    @Published private(set) var globalQuickOpenEntries: [NoteTreePresentation.QuickOpenEntry] = []
    /// Compatibility/debug view only. The complete vault no longer retains a
    /// second NoteItem array beside globalQuickOpenEntries.
    var globalFiles: [NoteItem] { globalQuickOpenEntries.map(\.item) }
    @Published private(set) var indexingFiles = false
    @Published private(set) var globalFileIndexReady = false
    @Published private(set) var globalFileIndexRevision: UInt64 = 0
    @Published private(set) var loadingNote = false
    @Published private(set) var loadingNoteFromCloud = false
    @Published private(set) var selected: URL? {
        didSet { publishDocumentContentState() }
    }
    @Published private(set) var anonymousDraftID: UUID? {
        didSet { publishDocumentContentState() }
    }
    @Published private(set) var anonymousDraftTitleOverride: String?
    @Published private(set) var lastPromotedAnonymousDraftID: UUID?
    @Published private(set) var savedDrafts: [AnonymousDraftSummary] = []
    @Published private(set) var previewPDF: URL?
    @Published private(set) var previewImage: URL?
    @Published private(set) var previewLeafnote: URL?
    @Published private(set) var previewLeafnotePage: Int?
    @Published private(set) var previewLeafnoteNavigationSequence: UInt64 = 0
    @Published private(set) var previewPDFPage: Int?
    @Published private(set) var previewPDFAnchor: PDFSourceAnchor?
    @Published private(set) var previewPDFNavigationSequence: UInt64 = 0
    @Published private(set) var previewPDFReloadSequence: UInt64 = 0
    private var draftStorage = ""
    var draft: String {
        get { draftStorage }
        set {
            draftStorage = newValue
            draftRevision &+= 1
            bodyRevision &+= 1
            invalidateMarkdownSemanticSnapshot()
            scheduleAutoSave()
            publishDocumentContentState()
        }
    }
    private(set) var autoSavePending = false {
        didSet { publishDocumentContentState() }
    }
    /// UI-only ownership marker for the one async file-operation path.
    /// Filesystem state remains authoritative; this prevents overlapping
    /// rename/move/copy mutations while hydration/link preparation is awaiting.
    @Published private(set) var fileOperationInProgress: URL?
    /// Rare path-identity event emitted only after a successful filesystem move/rename.
    /// Window-local presentation state consumes this; the filesystem stays authoritative.
    @Published private(set) var pathMutation: WorkspacePathMutation?
    @Published private(set) var pathRemoval: WorkspacePathRemoval?
    private var baselineStorage: String = ""
    private(set) var baseline: String {
        get { baselineStorage }
        set {
            baselineStorage = newValue
            publishDocumentContentState()
        }
    }

    /// Atomically replaces `baseline` and `draft` when opening a loaded note so
    /// switching documents never exposes a transient `isDirty == true` state, never
    /// schedules a redundant autosave comparison, and notifies `documentContentState` once.
    private func commitLoadedDocumentContent(_ content: String) {
        baselineStorage = content
        draftStorage = content
        draftRevision &+= 1
        bodyRevision &+= 1
        invalidateMarkdownSemanticSnapshot()
        persistenceCoordinator.cancelAutoSave()
        if autoSavePending { autoSavePending = false }
        publishDocumentContentState()
    }
    @Published private(set) var externalTitle: String?
    @Published private(set) var externalBody: String? {
        didSet { bodyRevision &+= 1 }
    }
    @Published private(set) var previewSource: SearchHit?
    @Published private(set) var transientExternalURL: URL?
    @Published private(set) var activeMatch: SearchHit?
    @Published private(set) var matchJumpSequence = 0
    @Published private(set) var matchedQuery = ""
    @Published private(set) var markdownAnchorRequest: MarkdownAnchorRequest?
    @Published var activePaneIsSecondary: Bool = false
    @Published var secondaryPaneHasMarkdown: Bool = false
    @Published var secondaryPaneHasPDF: Bool = false
    @Published var hasSecondaryPane: Bool = false
    let documentContentState = WorkspaceDocumentContentState()
    let searchState = WorkspaceSearchPresentationState()
    var query: String {
        get { searchState.query }
        set {
            guard newValue != searchState.query else { return }
            searchState.query = newValue
            searchCoordinator.cancelSearch()
            hits = []
            searching = false
            searchFailed = false
            searchStatus = ""
        }
    }
    private(set) var hits: [SearchHit] {
        get { searchState.hits }
        set { searchState.hits = newValue }
    }
    private(set) var searching: Bool {
        get { searchState.searching }
        set { searchState.searching = newValue }
    }
    @Published var message: String?
    private(set) var searchStatus: String {
        get { searchState.searchStatus }
        set { searchState.searchStatus = newValue }
    }
    private(set) var searchFailed: Bool {
        get { searchState.searchFailed }
        set { searchState.searchFailed = newValue }
    }
    let relationshipState = WorkspaceRelationshipPresentationState()
    private(set) var backlinks: [NoteBacklink] {
        get { relationshipState.backlinks }
        set {
            if relationshipState.backlinks != newValue {
                relationshipState.backlinks = newValue
            }
        }
    }
    private(set) var loadingBacklinks: Bool {
        get { relationshipState.loadingBacklinks }
        set {
            if relationshipState.loadingBacklinks != newValue {
                relationshipState.loadingBacklinks = newValue
            }
        }
    }
    private(set) var backlinkSkippedCloudFiles: Int {
        get { relationshipState.backlinkSkippedCloudFiles }
        set {
            if relationshipState.backlinkSkippedCloudFiles != newValue {
                relationshipState.backlinkSkippedCloudFiles = newValue
            }
        }
    }
    private(set) var relatedHits: [SearchHit] {
        get { relationshipState.relatedHits }
        set {
            let oldKey = relationshipState.relatedHits.map { "\($0.id)|\($0.title)|\($0.snippet ?? "")" }
            let newKey = newValue.map { "\($0.id)|\($0.title)|\($0.snippet ?? "")" }
            if oldKey != newKey {
                relationshipState.relatedHits = newValue
            }
        }
    }
    private(set) var loadingRelated: Bool {
        get { relationshipState.loadingRelated }
        set {
            if relationshipState.loadingRelated != newValue {
                relationshipState.loadingRelated = newValue
            }
        }
    }
    @Published private(set) var recentNotes: [URL] = []
    @Published private(set) var favoriteNotes: [URL] = []
    private(set) var relatedError: String? {
        get { relationshipState.relatedError }
        set {
            if relationshipState.relatedError != newValue {
                relationshipState.relatedError = newValue
            }
        }
    }

    let navigationHistory = DocumentNavigationHistory()
    var navigationVisits: [DocumentNavigationHistory.Visit] { navigationHistory.visits }
    var navigationIndex: Int { navigationHistory.index }
    var canNavigateBack: Bool { navigationHistory.canGoBack }
    var canNavigateForward: Bool { navigationHistory.canGoForward }
    var backDestinationName: String? { navigationHistory.backName }
    var forwardDestinationName: String? { navigationHistory.forwardName }

    func navigateBack(navigationDecision: UnsavedNoteDecision? = nil) {
        guard canNavigateBack else { return }
        navigateHistory(to: navigationIndex - 1, decision: navigationDecision)
    }

    func navigateForward(navigationDecision: UnsavedNoteDecision? = nil) {
        guard canNavigateForward else { return }
        navigateHistory(to: navigationIndex + 1, decision: navigationDecision)
    }

    private func navigateHistory(to index: Int, decision: UnsavedNoteDecision?) {
        guard !loadingNote, navigationVisits.indices.contains(index) else { return }
        let visit = navigationVisits[index]
        let isLeafnote = visit.url.pathExtension.lowercased() == "leafnote"
        openFile(
            visit.url,
            navigationDecision: decision,
            pdfPage: isLeafnote ? nil : visit.page,
            pdfAnchor: visit.anchor,
            leafnotePage: isLeafnote ? visit.page : nil,
            historyIndex: index
        )
    }

    /// Called only after the canonical document load has succeeded. Failed or
    /// cancelled navigation leaves both the cursor and forward branch intact.
    private func recordNavigation(_ url: URL, page: Int? = nil,
                                  anchor: PDFSourceAnchor? = nil, historyIndex: Int? = nil) {
        navigationHistory.record(.init(url: url, page: page, anchor: anchor), restoring: historyIndex)
    }

    // Lightweight render identities. They change with content mutations but never
    // become content authorities; views can invalidate derived work in O(1).
    private(set) var draftRevision: UInt64 = 0
    private(set) var bodyRevision: UInt64 = 0

    private func publishDocumentContentState() {
        documentContentState.update(
            draft: draft,
            revision: draftRevision,
            isDirty: isDirty,
            autoSavePending: autoSavePending
        )
    }

    private struct CachedNote: Sendable {
        let content: String
        let stamp: WorkspaceFileStamp
        let textEncoding: LeafspanTextEncodingKind
        let lineEnding: LeafspanLineEnding
    }

    private var savedFileStamp: WorkspaceFileStamp?
    private(set) var savedTextEncoding: LeafspanTextEncodingKind = .utf8
    private(set) var savedLineEnding: LeafspanLineEnding = .lf
    private let anonymousDraftStore: AnonymousDraftStore
    private let vaultRegistry: VaultRegistry
    private static let activeAnonymousDraftDefaultsKey = "LeafspanActiveAnonymousDraftID"
    private static let anonymousDraftFoldersDefaultsKey = "LeafspanAnonymousDraftFolders"
    private static let anonymousDraftWorkspacesDefaultsKey = "LeafspanAnonymousDraftWorkspaces"
    private var anonymousDraftFolder: URL?

    private var markdownSemanticSnapshotCache: MarkdownSemanticSnapshot?
    private var markdownSemanticTask: Task<MarkdownSemanticSnapshot?, Never>?
    private var markdownSemanticTaskKey: MarkdownSemanticSnapshot.Key?
    private var previewTask: Task<Void, Never>?
    private var noteLoadTask: Task<Void, Never>?
    @Published private(set) var requestedNote: URL?
    private var loadIdentity: UUID?
    private var pendingMatch: SearchHit?
    private var pendingMatchQuery: String?
    private var noteCache: [String: CachedNote] = [:]
    private var noteCacheOrder: [String] = []
    private var filePrefetchTask: Task<Void, Never>?
    private var filePrefetchPath: String?
    private var securityScopedFolder: URL?
    private lazy var relationshipCoordinator = WorkspaceRelationshipCoordinator(presentation: relationshipState)
    private lazy var searchCoordinator = WorkspaceSearchCoordinator(presentation: searchState)
    private let persistenceCoordinator = WorkspaceDocumentPersistenceCoordinator()
    private let imageImporter = WorkspaceImageImporter()
    private let libraryProvider: any LibrarySearchProviding
    private let librarySourceRegistry: EmbeddedPKSLibrarySourceRegistry
    private let workspaceTreeLoader: @Sendable (URL, Bool) -> [NoteItem]
    private let cloudConflictChecker: @Sendable (URL) -> Bool
    private var transientExternalOpenTask: Task<Void, Never>?
    private var libraryWorkspaceOpenTask: Task<Void, Never>?
    private var libraryWorkspaceOpenToken: UUID?
    private var securityScopedExternalResource: URL?
    private var fileRefreshTask: Task<Void, Never>?
    private var folderLoadTask: Task<Void, Never>?
    private var pendingFolderPaths: Set<String> = []
    private var pendingFolderQueue: [String] = []
    private var preferredFolderPath: String?
    private var loadedFolderPaths: Set<String> = []
    private var mutationRefreshTask: Task<Void, Never>?
    private var pendingMutationParentPaths: Set<String> = []
    private var mutationRefreshGeneration: UInt64 = 0
    private var globalFileScanTask: Task<WorkspaceFileIndexSnapshot, Never>?
    private var globalFileScanGeneration: UInt64 = 0
    private var globalFileIndexGeneration: UInt64 = 0
    private var globalFileIndexSnapshot: WorkspaceFileIndexSnapshot?
    private var markdownAnchorSequence: UInt64 = 0
    private var fileRefreshGeneration: UInt64 = 0
    private var workspaceMonitor: WorkspaceChangeMonitor?
    var isWorkspaceMonitoringActive: Bool { workspaceMonitor != nil }
    private var externalRefreshTask: Task<Void, Never>?
    private var externalNoteTask: Task<Void, Never>?
    private var pendingExternalPaths: Set<String> = []

    var isAnonymousDraft: Bool { anonymousDraftID != nil }
    var anonymousDraftSuggestedFolder: URL? { anonymousDraftFolder }
    var hasAnonymousDraftContent: Bool { isAnonymousDraft && AnonymousDraftStore.hasContent(draft) }
    var hasActiveMarkdownDocument: Bool { selected != nil || isAnonymousDraft }
    var isTransientExternalDocument: Bool { transientExternalURL != nil }

    var documentIdentity: String {
        transientExternalURL?.path
            ?? selected?.path
            ?? previewLeafnote?.standardizedFileURL.path
            ?? previewImage?.standardizedFileURL.path
            ?? anonymousDraftID.map { "draft:" + $0.uuidString }
            ?? previewSource?.documentId
            ?? ""
    }
    private func invalidateMarkdownSemanticSnapshot() {
        markdownSemanticTask?.cancel()
        markdownSemanticTask = nil
        markdownSemanticTaskKey = nil
        markdownSemanticSnapshotCache = nil
    }

    func cachedMarkdownSemanticSnapshot(
        expectedIdentity: String,
        expectedRevision: UInt64
    ) -> MarkdownSemanticSnapshot? {
        guard !expectedIdentity.isEmpty,
              documentIdentity == expectedIdentity,
              draftRevision == expectedRevision,
              hasActiveMarkdownDocument,
              externalBody == nil,
              !loadingNote else { return nil }
        let key = MarkdownSemanticSnapshot.Key(
            identity: expectedIdentity,
            revision: expectedRevision
        )
        if let cached = markdownSemanticSnapshotCache,
           cached.key == key {
            return cached
        }
        if let shared = SharedMarkdownSemanticSnapshotStore.shared.cached(
            identity: expectedIdentity,
            revision: expectedRevision,
            source: draft
        ) {
            markdownSemanticSnapshotCache = shared
            return shared
        }
        return nil
    }

    func markdownSemanticSnapshot(
        expectedIdentity: String,
        expectedRevision: UInt64
    ) async -> MarkdownSemanticSnapshot? {
        guard !expectedIdentity.isEmpty,
              documentIdentity == expectedIdentity,
              draftRevision == expectedRevision,
              hasActiveMarkdownDocument,
              externalBody == nil,
              !loadingNote else { return nil }

        let key = MarkdownSemanticSnapshot.Key(
            identity: expectedIdentity,
            revision: expectedRevision
        )
        if let cached = cachedMarkdownSemanticSnapshot(
            expectedIdentity: expectedIdentity,
            expectedRevision: expectedRevision
        ) {
            return cached
        }

        let task: Task<MarkdownSemanticSnapshot?, Never>
        if let current = markdownSemanticTask,
           markdownSemanticTaskKey == key {
            task = current
        } else {
            markdownSemanticTask?.cancel()
            let source = draft
            let created = Task.detached(priority: .userInitiated) {
                await SharedMarkdownSemanticSnapshotStore.shared.snapshot(
                    identity: key.identity,
                    revision: key.revision,
                    source: source
                )
            }
            markdownSemanticTask = created
            markdownSemanticTaskKey = key
            task = created
        }

        let result = await task.value
        guard documentIdentity == key.identity,
              draftRevision == key.revision else { return nil }

        if markdownSemanticTaskKey == key {
            markdownSemanticTask = nil
            markdownSemanticTaskKey = nil
        }
        if let result {
            markdownSemanticSnapshotCache = result
        }
        guard !Task.isCancelled else { return nil }
        return result
    }

    var displayTitle: String {
        if isAnonymousDraft {
            return anonymousDraftTitleOverride ?? "Untitled"
        }
        return externalTitle ?? previewLeafnote?.deletingPathExtension().lastPathComponent ?? previewImage?.lastPathComponent ?? previewPDF?.lastPathComponent
            ?? selected?.deletingPathExtension().lastPathComponent ?? previewSource?.title ?? "Leafspan"
    }
    var isDirty: Bool { (selected != nil || isAnonymousDraft) && (draft.utf8.count != baseline.utf8.count || draft != baseline) }
    var title: String {
        externalTitle ?? previewLeafnote?.deletingPathExtension().lastPathComponent ?? previewImage?.lastPathComponent ?? previewPDF?.lastPathComponent
            ?? selected?.lastPathComponent
            ?? (isAnonymousDraft
                ? (anonymousDraftTitleOverride ?? "Untitled")
                : "Select a note")
    }
    var body: String { externalBody ?? draft }
    var openingNoteName: String? {
        guard loadingNote, let requestedNote else { return nil }
        return requestedNote.deletingPathExtension().lastPathComponent
    }
    var groupedHits: [SearchResultGroup] { SearchResultGroup.group(hits) }
    var selectedIsFavorite: Bool {
        guard let selected else { return false }
        return favoriteNotes.contains(selected.standardizedFileURL)
    }

    func toggleFavorite(_ note: URL? = nil) {
        guard let root, let target = (note ?? selected)?.standardizedFileURL,
              WorkspaceFiles.contains(target, in: root) else { return }
        favoriteNotes = NoteNavigationStore.toggleFavorite(target, in: root)
    }

    private func reloadNavigationPreferences() {
        guard let root else {
            recentNotes = []
            favoriteNotes = []
            return
        }
        recentNotes = NoteNavigationStore.recent(in: root)
        favoriteNotes = NoteNavigationStore.favorites(in: root)
    }

    @discardableResult
    private func patchGlobalFileIndex(
        _ transform: (WorkspaceFileIndexSnapshot) -> WorkspaceFileIndexSnapshot
    ) -> Bool {
        guard globalFileIndexReady, let snapshot = globalFileIndexSnapshot else {
            return false
        }
        let updated = transform(snapshot)
        publishGlobalFileIndexSnapshot(updated)
        return true
    }

    @discardableResult
    private func applyPathRemoval(_ removal: WorkspacePathRemoval) -> Bool {
        guard let root else { return false }

        NoteNavigationStore.removePath(removal.url, in: root)
        PDFReadingPositionStore.removePath(removal.url)
        DocumentReadingModeStore.removePath(removal.url)
        DocumentEditorPositionStore.removePath(removal.url)
        navigationHistory.removePath(removal.url)
        removeAnonymousDraftFolders(using: removal, in: root)

        noteCache = removal.removingPathKeys(noteCache)
        noteCacheOrder.removeAll { removal.containsIdentity($0) || noteCache[$0] == nil }
        if let filePrefetchPath, removal.containsIdentity(filePrefetchPath) {
            self.filePrefetchPath = nil
        }

        if let previous = UserDefaults.standard.string(forKey: "PKSNotesLastOpenedMarkdown"),
           removal.containsIdentity(previous) {
            UserDefaults.standard.removeObject(forKey: "PKSNotesLastOpenedMarkdown")
        }

        let indexPatched = patchGlobalFileIndex { $0.removing(removal) }
        reloadNavigationPreferences()
        pathRemoval = removal
        return indexPatched
    }

    @discardableResult
    private func applyPathMutation(_ mutation: WorkspacePathMutation) -> Bool {
        guard let root else { return false }

        NoteNavigationStore.replacePath(mutation.oldURL, with: mutation.newURL, in: root)
        PDFReadingPositionStore.replacePath(mutation.oldURL, with: mutation.newURL)
        DocumentReadingModeStore.replacePath(mutation.oldURL, with: mutation.newURL)
        DocumentEditorPositionStore.replacePath(mutation.oldURL, with: mutation.newURL)
        navigationHistory.replacePath(mutation.oldURL, with: mutation.newURL)
        rebaseAnonymousDraftFolders(using: mutation, in: root)

        // Derived content cache follows the same identity transaction so a rename
        // does not force an unnecessary re-read or leave dead keys behind.
        noteCache = mutation.rebasingPathKeys(noteCache)
        var seenCacheKeys: Set<String> = []
        noteCacheOrder = noteCacheOrder.compactMap { key in
            let rebased = mutation.rebasedIdentity(key)
            guard noteCache[rebased] != nil, seenCacheKeys.insert(rebased).inserted else { return nil }
            return rebased
        }
        if let filePrefetchPath {
            self.filePrefetchPath = mutation.rebasedIdentity(filePrefetchPath)
        }

        if let previous = UserDefaults.standard.string(forKey: "PKSNotesLastOpenedMarkdown") {
            let rebased = mutation.rebasedIdentity(previous)
            if rebased != previous {
                UserDefaults.standard.set(rebased, forKey: "PKSNotesLastOpenedMarkdown")
            }
        }

        let indexPatched = patchGlobalFileIndex { $0.applying(mutation) }
        reloadNavigationPreferences()
        pathMutation = mutation
        return indexPatched
    }

    private func removeAnonymousDraftFolders(
        using removal: WorkspacePathRemoval,
        in root: URL
    ) {
        let workspace = root.standardizedFileURL
        if removal.contains(anonymousDraftFolder) {
            anonymousDraftFolder = workspace
        }

        let defaults = UserDefaults.standard
        guard var folders = defaults.dictionary(
            forKey: Self.anonymousDraftFoldersDefaultsKey
        ) as? [String: String],
        let workspaces = defaults.dictionary(
            forKey: Self.anonymousDraftWorkspacesDefaultsKey
        ) as? [String: String] else { return }

        var changed = false
        for (draftID, relativePath) in folders
        where workspaces[draftID] == workspace.path {
            let current = relativePath.isEmpty
                ? workspace
                : workspace.appendingPathComponent(
                    relativePath,
                    isDirectory: true
                ).standardizedFileURL
            if removal.contains(current), !relativePath.isEmpty {
                folders[draftID] = ""
                changed = true
            }
        }
        if changed {
            defaults.set(folders, forKey: Self.anonymousDraftFoldersDefaultsKey)
        }
    }

    private func rebaseAnonymousDraftFolders(
        using mutation: WorkspacePathMutation,
        in root: URL
    ) {
        let workspace = root.standardizedFileURL
        if let current = anonymousDraftFolder,
           let rebased = mutation.rebased(current) {
            anonymousDraftFolder = rebased
        }

        let defaults = UserDefaults.standard
        guard var folders = defaults.dictionary(
            forKey: Self.anonymousDraftFoldersDefaultsKey
        ) as? [String: String],
        let workspaces = defaults.dictionary(
            forKey: Self.anonymousDraftWorkspacesDefaultsKey
        ) as? [String: String] else { return }

        var changed = false
        for (draftID, relativePath) in folders
        where workspaces[draftID] == workspace.path {
            let current = relativePath.isEmpty
                ? workspace
                : workspace.appendingPathComponent(
                    relativePath,
                    isDirectory: true
                ).standardizedFileURL
            guard let rebased = mutation.rebased(current) else { continue }
            let nextRelative = rebased == workspace
                ? ""
                : String(rebased.path.dropFirst(workspace.path.count + 1))
            if folders[draftID] != nextRelative {
                folders[draftID] = nextRelative
                changed = true
            }
        }
        if changed {
            defaults.set(folders, forKey: Self.anonymousDraftFoldersDefaultsKey)
        }
    }

    /// Named notes retain the single-file writer. Anonymous drafts use a plain
    /// Markdown scratch file outside the workspace until the first explicit Save.
    private func scheduleAutoSave() {
        persistenceCoordinator.scheduleAutoSave(host: makePersistenceHost())
    }

    init(
        libraryProvider: any LibrarySearchProviding = EmbeddedPKSSearchProvider(),
        librarySourceRegistry: EmbeddedPKSLibrarySourceRegistry = EmbeddedPKSLibrarySourceRegistry(),
        anonymousDraftStore: AnonymousDraftStore = AnonymousDraftStore(),
        vaultRegistry: VaultRegistry = VaultRegistry(),
        workspaceTreeLoader: @escaping @Sendable (URL, Bool) -> [NoteItem] = {
            WorkspaceFiles.tree(in: $0, recursive: $1)
        },
        cloudConflictChecker: @escaping @Sendable (URL) -> Bool = {
            LeafspanCloudConflictDetector.hasUnresolvedCloudConflicts(at: $0)
        }
    ) {
        self.libraryProvider = libraryProvider
        self.librarySourceRegistry = librarySourceRegistry
        self.anonymousDraftStore = anonymousDraftStore
        self.workspaceTreeLoader = workspaceTreeLoader
        self.cloudConflictChecker = cloudConflictChecker
        self.vaultRegistry = vaultRegistry
        self.registeredVaults = vaultRegistry.all()
        self.savedDrafts = anonymousDraftStore.summaries()
        let preferences = UserDefaults.standard
        if let bookmark = preferences.data(forKey: "PKSNotesWorkspaceBookmark") {
            var stale = false
            let resolvedURL = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
            let scoped = resolvedURL?.startAccessingSecurityScopedResource() ?? false
            let status = LeafspanWorkspaceAccessEvaluator.evaluate(
                resolvedURL: resolvedURL,
                bookmarkIsStale: stale,
                securityScopeGranted: scoped,
                lastKnownPath: preferences.string(forKey: "PKSNotesWorkspace") ?? ""
            )
            switch status {
            case .accessible(let url, let needsRefresh):
                if scoped { securityScopedFolder = resolvedURL ?? url }
                if !needsRefresh {
                    openWorkspace(url)
                    return
                }
                if let refreshed = securityScopedBookmark(for: resolvedURL ?? url) {
                    preferences.set(refreshed, forKey: "PKSNotesWorkspaceBookmark")
                    openWorkspace(url)
                    return
                }
                if scoped { (resolvedURL ?? url).stopAccessingSecurityScopedResource() }
                securityScopedFolder = nil
                message = AppLanguage.current.text("Workspace access expired or was revoked. Choose the folder again to reauthorize.")
                return
            case .permissionRevokedNeedsReauthorization:
                if scoped { resolvedURL?.stopAccessingSecurityScopedResource() }
                message = AppLanguage.current.text("Workspace access expired or was revoked. Choose the folder again to reauthorize.")
                return
            case .offlineOrEvicted:
                if scoped { resolvedURL?.stopAccessingSecurityScopedResource() }
                message = AppLanguage.current.text("Workspace folder is currently unavailable offline in iCloud Drive.")
                return
            case .missingDirectory:
                if scoped { resolvedURL?.stopAccessingSecurityScopedResource() }
            }
        }
        if let configured = preferences.string(forKey: "PKSNotesWorkspace") {
            if configured.contains("/Mobile Documents/") {
                message = AppLanguage.current.text("Select the existing iCloud folder once to grant macOS access.")
            } else {
                let url = URL(fileURLWithPath: configured, isDirectory: true)
                if FileManager.default.fileExists(atPath: url.path) { openWorkspace(url) }
            }
        } else {
            message = AppLanguage.current.text("Choose your existing Markdown folder once. No account is required.")
        }
    }

    func chooseWorkspace(initialDirectory: URL? = nil) {
        cancelPendingLibraryWorkspaceOpen()
        let panel = NSOpenPanel()
        panel.message = AppLanguage.current.text("Choose the existing Markdown directory (no import or duplication)")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = initialDirectory ?? (root ?? WorkspaceFiles.defaultVault()).deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }

        // Keep the old scope and bookmark until the user accepts the navigation.
        let acquiredScope = url.startAccessingSecurityScopedResource()
        guard openWorkspace(url) else {
            if acquiredScope { url.stopAccessingSecurityScopedResource() }
            return
        }
        if let previous = securityScopedFolder { previous.stopAccessingSecurityScopedResource() }
        securityScopedFolder = acquiredScope ? url : nil
        let activeRoot = root ?? url
        if let bookmark = securityScopedBookmark(for: url) {
            UserDefaults.standard.set(bookmark, forKey: "PKSNotesWorkspaceBookmark")
            registerVault(activeRoot, bookmarkData: bookmark)
        } else {
            // An old bookmark must never silently reopen a different workspace.
            UserDefaults.standard.removeObject(forKey: "PKSNotesWorkspaceBookmark")
            message = AppLanguage.current.text("Folder opened, but macOS could not save permanent access. Choose it again next launch.")
        }
    }

    /// Register the already-open workspace on first app appearance after an upgrade.
    /// No test-only model construction or direct path assignment grants a new bookmark.
    func registerActiveWorkspaceIfNeeded() {
        guard let root else { return }
        let grantURL = securityScopedFolder ?? root
        guard let bookmark = securityScopedBookmark(for: grantURL) else { return }
        UserDefaults.standard.set(bookmark, forKey: "PKSNotesWorkspaceBookmark")
        registerVault(root, bookmarkData: bookmark)
    }

    @discardableResult
    func openRegisteredVault(_ vault: RegisteredVault) -> Bool {
        cancelPendingLibraryWorkspaceOpen()
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: vault.bookmarkData,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else {
            message = AppLanguage.current.text("This Workspace is no longer available. Choose it again.")
            return false
        }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let acquiredScope = url.startAccessingSecurityScopedResource()
        let refreshedBookmark = securityScopedBookmark(for: url)
        guard !stale || refreshedBookmark != nil else {
            if acquiredScope { url.stopAccessingSecurityScopedResource() }
            message = AppLanguage.current.text("Folder opened, but macOS could not save permanent access. Choose it again next launch.")
            return false
        }
        let bookmark = refreshedBookmark ?? vault.bookmarkData
        if root == resolved {
            if acquiredScope {
                if let previous = securityScopedFolder { previous.stopAccessingSecurityScopedResource() }
                securityScopedFolder = url
            }
            UserDefaults.standard.set(bookmark, forKey: "PKSNotesWorkspaceBookmark")
            if vault.path != resolved.path { vaultRegistry.remove(path: vault.path) }
            registerVault(resolved, bookmarkData: bookmark)
            return true
        }

        guard openWorkspace(url) else {
            if acquiredScope { url.stopAccessingSecurityScopedResource() }
            return false
        }
        if let previous = securityScopedFolder { previous.stopAccessingSecurityScopedResource() }
        securityScopedFolder = acquiredScope ? url : nil
        UserDefaults.standard.set(bookmark, forKey: "PKSNotesWorkspaceBookmark")
        if vault.path != resolved.path { vaultRegistry.remove(path: vault.path) }
        registerVault(resolved, bookmarkData: bookmark)
        return true
    }

    func forgetRegisteredVault(_ vault: RegisteredVault) {
        guard root?.standardizedFileURL.resolvingSymlinksInPath().path != vault.path else {
            message = AppLanguage.current.text("Switch to another directory before removing the current one.")
            return
        }
        vaultRegistry.remove(path: vault.path)
        registeredVaults = vaultRegistry.all()
    }

    private func registerVault(_ url: URL, bookmarkData: Data) {
        vaultRegistry.register(url: url, bookmarkData: bookmarkData)
        registeredVaults = vaultRegistry.all()
    }

    private func securityScopedBookmark(for url: URL) -> Data? {
        try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    private func replaceTransientExternalAccess(with resource: URL?) {
        // Every successful startAccessing call owns one matching stop. Even when
        // two files share the same granted folder, replace the old access count
        // with the newly acquired one instead of leaking a nested scope.
        securityScopedExternalResource?.stopAccessingSecurityScopedResource()
        securityScopedExternalResource = resource
    }

    private func clearTransientExternalPresentation() {
        transientExternalOpenTask?.cancel()
        transientExternalOpenTask = nil
        replaceTransientExternalAccess(with: nil)
        if transientExternalURL != nil { transientExternalURL = nil }
        if externalTitle != nil { externalTitle = nil }
        if externalBody != nil { externalBody = nil }
        if previewSource != nil { previewSource = nil }
        if activeMatch != nil { activeMatch = nil }
        if !matchedQuery.isEmpty { matchedQuery = "" }
    }

    private func cancelPendingLibraryWorkspaceOpen() {
        libraryWorkspaceOpenToken = nil
        libraryWorkspaceOpenTask?.cancel()
        libraryWorkspaceOpenTask = nil
    }

    private func finishLibraryWorkspaceOpen(_ token: UUID) {
        guard libraryWorkspaceOpenToken == token else { return }
        libraryWorkspaceOpenToken = nil
        libraryWorkspaceOpenTask = nil
    }

    /// Search results from an explicitly granted library source join the normal
    /// Workspace/document route. Files outside every granted source retain the
    /// existing session-only preview behavior.
    private func openLibrarySearchResult(_ file: URL, source hit: SearchHit, query resolvedQuery: String) {
        cancelPendingLibraryWorkspaceOpen()
        let token = UUID()
        libraryWorkspaceOpenToken = token
        libraryWorkspaceOpenTask = Task { [weak self] in
            guard let self else { return }
            let match = await self.librarySourceRegistry.source(containing: file)
            guard !Task.isCancelled, self.libraryWorkspaceOpenToken == token else { return }

            guard let match else {
                self.finishLibraryWorkspaceOpen(token)
                self.openTransientFile(file, source: hit, query: resolvedQuery)
                return
            }

            var info = Darwin.stat()
            guard file.path.withCString({ Darwin.lstat($0, &info) }) == 0,
                  (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
                self.finishLibraryWorkspaceOpen(token)
                self.message = AppLanguage.current.text("The original file is no longer available.")
                return
            }

            guard WorkspaceFiles.opensInsideLeafspan(file) else {
                self.finishLibraryWorkspaceOpen(token)
                self.openTransientFile(file, source: hit, query: resolvedQuery)
                return
            }

            let vault = RegisteredVault(
                path: match.root.path,
                name: match.source.name,
                bookmarkData: match.source.bookmark,
                lastOpenedAt: Date()
            )
            self.finishLibraryWorkspaceOpen(token)
            guard self.openRegisteredVault(vault) else { return }

            self.openWorkspaceSearchResult(file, hit: hit, query: resolvedQuery)
        }
    }

    private func acquireTransientExternalAccess(for file: URL) async -> URL? {
        if file.startAccessingSecurityScopedResource() {
            return file
        }
        guard let match = await librarySourceRegistry.source(containing: file) else {
            return nil
        }
        return match.root.startAccessingSecurityScopedResource() ? match.root : nil
    }

    @discardableResult
    func openWorkspace(_ url: URL, navigationDecision: UnsavedNoteDecision? = nil) -> Bool {
        cancelPendingLibraryWorkspaceOpen()
        guard let resolved = WorkspaceFiles.canonicalDirectoryURL(url) else {
            message = AppLanguage.current.text("Choose an existing Markdown folder."); return false
        }
        if root == resolved { return true }
        guard confirmLeavingNote(decision: navigationDecision) else { return false }

        clearTransientExternalPresentation()
        previewTask?.cancel()
        cancelNoteLoad()
        cancelFilePrefetch()
        relationshipCoordinator.resetForWorkspaceSwitch()
        // Stop observing the old workspace before publishing the new one.
        workspaceMonitor = nil
        externalRefreshTask?.cancel()
        externalNoteTask?.cancel()
        pendingExternalPaths.removeAll()
        navigationHistory.reset()
        root = resolved
        workspaceMonitor = WorkspaceChangeMonitor(root: resolved) { [weak self] paths, requiresFullRescan in
            Task { @MainActor [weak self] in
                self?.noteExternalPaths(paths, in: resolved, requiresFullRescan: requiresFullRescan)
            }
        }
        if workspaceMonitor == nil {
            Self.workspaceLogger.error("Workspace file monitoring is unavailable.")
        } else {
            Self.workspaceLogger.info("Workspace file monitoring is active.")
        }
        query = ""
        message = nil
        UserDefaults.standard.set(resolved.path, forKey: "PKSNotesWorkspace")
        reloadNavigationPreferences()
        files = []
        backlinks = []
        loadingBacklinks = false
        relatedHits = []
        loadingRelated = false
        relatedError = nil
        refresh()
        selected = nil
        previewPDF = nil
        previewImage = nil
        previewLeafnote = nil
        previewPDFPage = nil
        previewPDFAnchor = nil
        markdownAnchorRequest = nil
        externalTitle = nil
        externalBody = nil
        previewSource = nil
        activeMatch = nil
        draft = ""
        baseline = ""
        if !restoreActiveAnonymousDraftIfPresent() {
            restoreLastOpenedNote(in: resolved)
        }
        return true
    }

    /// Reopen only a previously selected Markdown file inside this exact workspace.
    /// The original file remains authoritative and reading still happens off-main.
    private func restoreLastOpenedNote(in root: URL) {
        let defaults = UserDefaults.standard
        let legacyKey = "PKSNotesLastOpenedMarkdown"
        let url: URL
        if let saved = NoteNavigationStore.lastOpened(in: root, defaults: defaults) {
            url = saved
        } else if let legacyPath = defaults.string(forKey: legacyKey) {
            let legacyURL = URL(fileURLWithPath: legacyPath).standardizedFileURL
            guard WorkspaceFiles.contains(legacyURL, in: root),
                  NoteNavigationStore.relativePath(legacyURL, in: root) != nil else { return }
            url = legacyURL
            NoteNavigationStore.recordLastOpened(url, in: root, defaults: defaults)
        } else {
            return
        }

        guard ["md", "markdown"].contains(url.pathExtension.lowercased()) else {
            NoteNavigationStore.clearLastOpened(in: root, defaults: defaults)
            if defaults.string(forKey: legacyKey) == url.path {
                defaults.removeObject(forKey: legacyKey)
            }
            return
        }

        var info = Darwin.stat()
        let status = url.path.withCString { Darwin.lstat($0, &info) }
        guard status == 0 else {
            if errno == ENOENT || errno == ENOTDIR {
                NoteNavigationStore.clearLastOpened(in: root, defaults: defaults)
                if defaults.string(forKey: legacyKey) == url.path {
                    defaults.removeObject(forKey: legacyKey)
                }
                message = AppLanguage.current.text("Last opened note is no longer available. Choose another note.")
            } else {
                // Preserve the per-Vault path for retry when metadata access failed.
                openNote(url, reportFailure: true)
            }
            return
        }
        guard (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            NoteNavigationStore.clearLastOpened(in: root, defaults: defaults)
            if defaults.string(forKey: legacyKey) == url.path {
                defaults.removeObject(forKey: legacyKey)
            }
            message = AppLanguage.current.text("Last opened note is no longer available. Choose another note.")
            return
        }
        openNote(url, reportFailure: false)
    }

    private func invalidateGlobalFileIndex() {
        // Index invalidation and the user's search session are independent.
        // In-flight searches validate snapshot revision before publication.
        globalFileScanTask?.cancel()
        globalFileScanTask = nil
        globalFileIndexGeneration &+= 1
        globalFileIndexRevision &+= 1
        globalFileIndexReady = false
        globalQuickOpenEntries = []
        globalFileIndexSnapshot = nil
        indexingFiles = false
    }

    func refresh(preserveGlobalFileIndex: Bool = false) {
        guard let root else { return }
        fileRefreshTask?.cancel()
        folderLoadTask?.cancel()
        mutationRefreshTask?.cancel()
        folderLoadTask = nil
        mutationRefreshTask = nil
        mutationRefreshGeneration &+= 1
        pendingFolderPaths.removeAll()
        pendingFolderQueue.removeAll(keepingCapacity: true)
        pendingMutationParentPaths.removeAll()
        preferredFolderPath = nil
        loadedFolderPaths.removeAll()
        if !preserveGlobalFileIndex {
            invalidateGlobalFileIndex()
        }

        fileRefreshGeneration &+= 1
        let generation = fileRefreshGeneration
        loadingFiles = true

        // The sidebar only needs the current directory. Descendants are loaded
        // after disclosure, so a collapsed vault never pays recursive I/O.
        let treeLoader = workspaceTreeLoader
        fileRefreshTask = Task.detached(priority: .userInitiated) { [weak self] in
            let shallow = treeLoader(root, false)
            guard !Task.isCancelled else { return }
            await self?.publishFiles(shallow, root: root, generation: generation)
        }
    }

    private func publishFiles(_ scanned: [NoteItem], root: URL, generation: UInt64) {
        guard self.root == root, fileRefreshGeneration == generation else { return }
        files = scanned
        loadingFiles = false
        fileRefreshTask = nil
        reloadNavigationPreferences()
        startPendingFolderLoad()
    }

    /// Return true only when the current complete index already describes every
    /// changed path. Existing indexed regular files are content/metadata changes;
    /// a new path, removed indexed path, directory event or incomplete scan still
    /// requires structural invalidation.
    private func externalBatchIsContentOnly(_ changedPaths: Set<String>) -> Bool {
        guard globalFileIndexReady, let snapshot = globalFileIndexSnapshot,
              !changedPaths.isEmpty else { return false }
        for rawPath in changedPaths {
            let url = URL(fileURLWithPath: rawPath).standardizedFileURL
            var info = Darwin.stat()
            let status = url.path.withCString { Darwin.lstat($0, &info) }
            guard status == 0,
                  (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  snapshot.contains(url) else { return false }
        }
        return true
    }

    private func externalBatchCanReuseGlobalFileIndex(_ changedPaths: Set<String>) -> Bool {
        guard globalFileIndexReady, let snapshot = globalFileIndexSnapshot,
              let root else { return false }

        let rootPath = root.standardizedFileURL.path
        let indexedPaths = Set(snapshot.quickOpenEntries.map {
            $0.item.url.standardizedFileURL.path
        })

        for rawPath in changedPaths {
            let url = URL(fileURLWithPath: rawPath).standardizedFileURL
            let path = url.path
            if path == rootPath { return false }

            var info = Darwin.stat()
            let status = path.withCString { Darwin.lstat($0, &info) }
            if status == 0 {
                let kind = info.st_mode & mode_t(S_IFMT)
                guard kind == mode_t(S_IFREG), indexedPaths.contains(path) else {
                    return false
                }
                continue
            }

            // Missing paths are harmless only if the current snapshot already no
            // longer contains that exact identity or any descendant (for example,
            // a clean-note external rename was already rebased above).
            let prefix = path + "/"
            if indexedPaths.contains(path)
                || indexedPaths.contains(where: { $0.hasPrefix(prefix) }) {
                return false
            }
        }
        return true
    }

    /// FSEvents is an invalidation hint, never an alternate file inventory.
    /// Coalesce bursts and refresh only materialized directories. A changed open
    /// note is reloaded only if the user has no unsaved edits.
    func noteExternalPaths(
        _ paths: [String], in observedRoot: URL, requiresFullRescan: Bool = false
    ) {
        guard let root, root == observedRoot else { return }
        Self.workspaceLogger.info(
            "Received external workspace batch: paths=\(paths.count, privacy: .public), fullRescan=\(requiresFullRescan, privacy: .public)"
        )
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path
        var pathsToRefresh = paths
        if requiresFullRescan {
            // FSEvents explicitly reports when its event history is incomplete.
            // Re-read the root and every directory already materialized in the UI;
            // collapsed descendants remain lazy and will be scanned when expanded.
            pathsToRefresh.append(base)
            pathsToRefresh.append(contentsOf: loadedFolderPaths)
            if let previewPDF {
                pathsToRefresh.append(previewPDF.path)
            }
        }
        let normalizedPaths = pathsToRefresh.compactMap {
            WorkspaceFiles.observedPath($0, in: root)
        }
        pendingExternalPaths.formUnion(normalizedPaths)
        guard !pendingExternalPaths.isEmpty else { return }
        externalRefreshTask?.cancel()
        externalRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled, let self, self.root == observedRoot else { return }
            let changed = self.pendingExternalPaths
            self.pendingExternalPaths.removeAll()
            self.externalRefreshTask = nil
            let indexRevisionBeforeReconcile = self.globalFileIndexRevision
            await self.followExternallyRenamedCleanNote()
            guard !Task.isCancelled, self.root == observedRoot else { return }
            self.discardMissingLoadedSubtrees()
            self.reloadNavigationPreferences()
            Self.workspaceLogger.info("Reconciled Recent/Favorites after external workspace batch.")
            if let previewPDF = self.previewPDF?.standardizedFileURL.resolvingSymlinksInPath(),
               changed.contains(where: {
                   URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath() == previewPDF
               }) {
                self.reloadPreviewPDF()
            }
            let contentOnly = self.externalBatchIsContentOnly(changed)
            let globalIndexHandled = contentOnly
                || self.externalBatchCanReuseGlobalFileIndex(changed)
            if globalIndexHandled
                && self.globalFileIndexRevision == indexRevisionBeforeReconcile {
                // Content changed but inventory did not. Relationships and
                // in-flight Search still need a new queryable-workspace revision.
                self.globalFileIndexRevision &+= 1
            }

            var parents: Set<URL> = []
            for path in changed {
                let url = URL(fileURLWithPath: path).standardizedFileURL
                parents.insert(url.deletingLastPathComponent())
                // Directory events may include only their own path.
                parents.insert(url)
            }
            if !contentOnly {
                self.scheduleFilesystemMutationRefresh(
                    parentFolders: Array(parents),
                    globalIndexHandled: globalIndexHandled
                )
            }
            self.refreshExternallyChangedNote()
        }
    }

    private func followExternallyRenamedCleanNote() async {
        guard let oldNote = selected, !loadingNote, !isDirty,
              ["md", "markdown"].contains(oldNote.pathExtension.lowercased()),
              let savedStamp = savedFileStamp,
              WorkspaceFiles.fileStamp(oldNote) == nil
        else { return }

        let parent = oldNote.deletingLastPathComponent()
        let worker = Task.detached(priority: .utility) { () -> [URL] in
            let candidates = (try? FileManager.default.contentsOfDirectory(
                at: parent,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []

            var matches: [URL] = []
            matches.reserveCapacity(2)
            for url in candidates {
                guard !Task.isCancelled else { return [] }
                guard ["md", "markdown"].contains(url.pathExtension.lowercased()),
                      let stamp = WorkspaceFiles.fileStamp(url),
                      stamp.device == savedStamp.device,
                      stamp.inode == savedStamp.inode else {
                    continue
                }
                matches.append(url.standardizedFileURL)
                // We only follow a unique inode match. Once ambiguity is known,
                // scanning the rest of a very large directory cannot change the result.
                if matches.count > 1 { return matches }
            }
            return matches
        }

        let matches = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }

        guard !Task.isCancelled,
              selected?.standardizedFileURL == oldNote.standardizedFileURL,
              !loadingNote,
              !isDirty,
              savedFileStamp == savedStamp,
              WorkspaceFiles.fileStamp(oldNote) == nil,
              matches.count == 1,
              let newNote = matches.first else {
            return
        }

        applyPathMutation(.init(oldURL: oldNote, newURL: newNote))
        persistenceCoordinator.cancelAutoSave()
        if autoSavePending { autoSavePending = false }
        loadNote(newNote, preservePDFPreview: true)
    }

    private func refreshExternallyChangedNote() {
        guard let root, let selected, !loadingNote else { return }
        let currentStamp = WorkspaceFiles.fileStamp(selected)
        guard currentStamp != savedFileStamp else { return }
        guard currentStamp != nil, WorkspaceFiles.contains(selected, in: root) else {
            message = AppLanguage.current.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
            return
        }
        guard !isDirty else {
            message = AppLanguage.current.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
            return
        }

        let expectedRevision = draftRevision
        externalNoteTask?.cancel()
        externalNoteTask = Task.detached(priority: .utility) { [weak self] in
            do {
                let loaded = try await WorkspaceFiles.readDecodedForOpening(selected)
                guard !Task.isCancelled else { return }
                await self?.applyExternalNote(
                    loaded.decoded.textNormalizedLF, stamp: loaded.stamp,
                    textEncoding: loaded.decoded.encoding, lineEnding: loaded.decoded.originalLineEnding,
                    note: selected, root: root, expectedRevision: expectedRevision
                )
            } catch is CancellationError {
                return
            } catch {
                await self?.failExternalNoteRefresh(
                    note: selected,
                    root: root,
                    expectedRevision: expectedRevision,
                    reason: error.localizedDescription
                )
            }
        }
    }

    private func failExternalNoteRefresh(
        note: URL,
        root expectedRoot: URL,
        expectedRevision: UInt64,
        reason: String
    ) {
        guard root == expectedRoot, selected == note, !loadingNote,
              !isDirty, draftRevision == expectedRevision else { return }
        externalNoteTask = nil
        message = "\(AppLanguage.current.text("Cannot open the note")): \(reason)"
    }

    private func applyExternalNote(
        _ text: String, stamp: WorkspaceFileStamp, textEncoding: LeafspanTextEncodingKind,
        lineEnding: LeafspanLineEnding, note: URL,
        root expectedRoot: URL, expectedRevision: UInt64
    ) {
        guard root == expectedRoot, selected == note, !loadingNote,
              !isDirty, draftRevision == expectedRevision,
              WorkspaceFiles.fileStamp(note) == stamp else { return }
        baseline = text
        draft = text
        savedFileStamp = stamp
        savedTextEncoding = textEncoding
        savedLineEnding = lineEnding
        cacheNote(note, content: text, stamp: stamp, textEncoding: textEncoding, lineEnding: lineEnding)
        activeMatch = nil
        externalNoteTask = nil
    }

    /// A local filesystem mutation only invalidates the global derived index and
    /// re-reads parent directories that are currently materialized in the UI.
    /// Directory membership still comes exclusively from a fresh filesystem scan.
    private func scheduleFilesystemMutationRefresh(
        parentFolders: [URL],
        globalIndexHandled: Bool = false
    ) {
        guard let root else { return }
        if !globalIndexHandled {
            invalidateGlobalFileIndex()
        }

        let canonicalRoot = root.standardizedFileURL
        let rootPath = canonicalRoot.path
        for parent in parentFolders {
            let normalized = parent.standardizedFileURL.path
            guard normalized == rootPath || normalized.hasPrefix(rootPath + "/") else { continue }
            if normalized == rootPath || loadedFolderPaths.contains(normalized) {
                pendingMutationParentPaths.insert(normalized)
            }
        }
        startPendingMutationRefresh()
    }

    private func discardMissingLoadedSubtrees() {
        let missing = loadedFolderPaths.filter { path in
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard !WorkspaceFiles.isOpaqueDocumentPackage(url) else { return true }
            var info = Darwin.stat()
            let status = path.withCString { Darwin.lstat($0, &info) }
            return status != 0 || (info.st_mode & mode_t(S_IFMT)) != mode_t(S_IFDIR)
        }
        for path in missing.sorted(by: { $0.count < $1.count }) {
            discardLoadedSubtree(URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    private func discardLoadedSubtree(_ item: URL) {
        let target = item.standardizedFileURL.path
        func outside(_ path: String) -> Bool {
            path != target && !path.hasPrefix(target + "/")
        }
        loadedFolderPaths = Set(loadedFolderPaths.filter(outside))
        pendingFolderPaths = Set(pendingFolderPaths.filter(outside))
        pendingFolderQueue.removeAll { !outside($0) }
        pendingMutationParentPaths = Set(pendingMutationParentPaths.filter(outside))
        if let preferredFolderPath, !outside(preferredFolderPath) {
            self.preferredFolderPath = nil
        }
    }

    private func startPendingMutationRefresh() {
        guard mutationRefreshTask == nil, let root,
              !pendingMutationParentPaths.isEmpty else { return }

        let rootPath = root.standardizedFileURL.path
        let target = pendingMutationParentPaths.min {
            let lhsDepth = $0.split(separator: "/").count
            let rhsDepth = $1.split(separator: "/").count
            if lhsDepth != rhsDepth { return lhsDepth < rhsDepth }
            return $0.localizedStandardCompare($1) == .orderedAscending
        }!
        pendingMutationParentPaths.remove(target)
        let generation = mutationRefreshGeneration

        mutationRefreshTask = Task { [weak self] in
            let scanner = Task.detached(priority: .userInitiated) {
                let folder = URL(fileURLWithPath: target, isDirectory: true).standardizedFileURL
                return (folder, WorkspaceFiles.tree(in: folder, recursive: false))
            }
            let refreshed = await withTaskCancellationHandler {
                await scanner.value
            } onCancel: {
                scanner.cancel()
            }

            guard let self, self.mutationRefreshGeneration == generation else { return }
            self.mutationRefreshTask = nil
            guard !Task.isCancelled, self.root == root else { return }

            if refreshed.0.path == rootPath {
                self.files = WorkspaceFiles.preservingLoadedChildren(
                    refreshed.1,
                    from: self.files
                )
            } else if self.loadedFolderPaths.contains(refreshed.0.path) {
                self.files = WorkspaceFiles.replacingChildren(
                    in: self.files,
                    folder: refreshed.0,
                    with: refreshed.1
                )
            }
            self.startPendingMutationRefresh()
        }
    }

    private func rebuildPendingFolderQueue(rootPath: String) {
        let ranked = pendingFolderPaths.compactMap { path -> (path: String, depth: Int)? in
            guard path.hasPrefix(rootPath + "/"),
                  !loadedFolderPaths.contains(path) else { return nil }
            return (path, path.split(separator: "/").count)
        }
        pendingFolderPaths = Set(ranked.map(\.path))
        // Reverse priority order so popLast() returns shallowest, then lexical.
        // Sorting happens only when the expanded set changes, not after every load.
        pendingFolderQueue = ranked.sorted {
            if $0.depth != $1.depth { return $0.depth > $1.depth }
            return $0.path.localizedStandardCompare($1.path) == .orderedDescending
        }.map(\.path)
    }

    /// Pick the next materializable directory on one preferred deep path.
    /// The existing pending set remains the only queue authority: this is merely
    /// a priority hint that walks the path shallow-to-deep so each child can be
    /// published into an already materialized parent.
    static func preferredPendingFolder(in pending: Set<String>, toward preferredLeaf: String) -> String? {
        var selected: String?
        var selectedDepth = Int.max
        for candidate in pending
        where candidate == preferredLeaf || preferredLeaf.hasPrefix(candidate + "/") {
            let depth = candidate.split(separator: "/").count
            if depth < selectedDepth {
                selected = candidate
                selectedDepth = depth
            }
        }
        return selected
    }

    func loadExpandedFolders(_ paths: Set<String>) {
        guard let root else { return }
        let rootPath = root.standardizedFileURL.path
        let expanded = Set(paths.compactMap { path -> String? in
            let normalized = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
            return normalized.hasPrefix(rootPath + "/") ? normalized : nil
        })

        // A folder collapsed before its queued read starts should consume no I/O.
        // Already-loaded children stay as a presentation cache for cheap reopen.
        pendingFolderPaths.formIntersection(expanded)
        pendingFolderPaths.formUnion(expanded.filter { !loadedFolderPaths.contains($0) })
        rebuildPendingFolderQueue(rootPath: rootPath)
        if let preferredFolderPath, !expanded.contains(preferredFolderPath) {
            self.preferredFolderPath = nil
        }
        startPendingFolderLoad()
    }

    /// Prioritize one already-expanded deep path (for example the active note)
    /// without introducing another tree/index. The scheduler derives each next
    /// ancestor from the same pending set used by normal disclosure loading.
    func prioritizeExpandedPath(_ paths: Set<String>, toward targetFolder: URL) {
        guard let root else { return }
        let rootPath = root.standardizedFileURL.path
        let target = targetFolder.standardizedFileURL.path
        guard target.hasPrefix(rootPath + "/") else { return }

        let expanded = Set(paths.compactMap { path -> String? in
            let normalized = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
            return normalized.hasPrefix(rootPath + "/") ? normalized : nil
        })
        guard expanded.contains(target) else { return }

        pendingFolderPaths.formUnion(expanded.filter { !loadedFolderPaths.contains($0) })
        preferredFolderPath = target
        rebuildPendingFolderQueue(rootPath: rootPath)
        startPendingFolderLoad()
    }

    /// Direct user expansion outranks restored/background disclosure work.
    func loadExpandedFolder(_ folder: URL) {
        guard let root else { return }
        let rootPath = root.standardizedFileURL.path
        let normalized = folder.standardizedFileURL.path
        guard normalized.hasPrefix(rootPath + "/") else { return }

        // Re-expansion is also a lightweight filesystem reconciliation point.
        // FSEvents is an invalidation hint, so a missed event must not leave stale
        // directory rows in a cached, already-loaded subtree.
        if loadedFolderPaths.contains(normalized) {
            discardMissingLoadedSubtrees()
            scheduleFilesystemMutationRefresh(parentFolders: [folder, folder.deletingLastPathComponent()])
            return
        }

        preferredFolderPath = normalized
        if pendingFolderPaths.insert(normalized).inserted {
            // Direct user disclosure is immediately eligible even before the
            // SwiftUI expanded-set callback rebuilds the background queue.
            pendingFolderQueue.append(normalized)
        }
        startPendingFolderLoad()
    }

    private func startPendingFolderLoad() {
        guard folderLoadTask == nil, !loadingFiles, let root,
              !pendingFolderPaths.isEmpty else { return }

        let rootPath = root.standardizedFileURL.path
        var target: String?
        if let preferred = preferredFolderPath,
           preferred.hasPrefix(rootPath + "/"),
           let next = Self.preferredPendingFolder(in: pendingFolderPaths, toward: preferred),
           !loadedFolderPaths.contains(next) {
            pendingFolderPaths.remove(next)
            target = next
            if next == preferred {
                preferredFolderPath = nil
            }
        } else if let preferred = preferredFolderPath,
                  !preferred.hasPrefix(rootPath + "/") || loadedFolderPaths.contains(preferred) {
            preferredFolderPath = nil
        }

        while target == nil, let candidate = pendingFolderQueue.popLast() {
            guard pendingFolderPaths.remove(candidate) != nil,
                  candidate.hasPrefix(rootPath + "/"),
                  !loadedFolderPaths.contains(candidate) else { continue }
            target = candidate
        }

        guard let target else {
            pendingFolderPaths.removeAll()
            pendingFolderQueue.removeAll(keepingCapacity: true)
            preferredFolderPath = nil
            return
        }

        let generation = fileRefreshGeneration
        folderLoadTask = Task { [weak self] in
            let loader = Task.detached(priority: .userInitiated) {
                let folder = URL(fileURLWithPath: target, isDirectory: true).standardizedFileURL
                return (folder, WorkspaceFiles.tree(in: folder, recursive: false))
            }
            let loaded = await withTaskCancellationHandler {
                await loader.value
            } onCancel: {
                loader.cancel()
            }

            guard let self, self.fileRefreshGeneration == generation else { return }
            self.folderLoadTask = nil
            guard !Task.isCancelled, self.root == root else { return }

            // Mark loaded before publishing @Published files so the synchronous
            // SwiftUI receive path cannot enqueue the same folder again.
            self.loadedFolderPaths.insert(loaded.0.path)
            self.files = WorkspaceFiles.replacingChildren(
                in: self.files,
                folder: loaded.0,
                with: loaded.1
            )
            self.startPendingFolderLoad()
        }
    }

    private func publishGlobalFileIndexSnapshot(
        _ snapshot: WorkspaceFileIndexSnapshot
    ) {
        globalFileIndexSnapshot = snapshot
        globalQuickOpenEntries = snapshot.quickOpenEntries
        globalFileIndexReady = true
        globalFileIndexRevision &+= 1
    }

    private func ensureGlobalFileIndex() async -> Bool {
        for _ in 0..<3 {
            guard let root, !Task.isCancelled else { return false }
            if globalFileIndexReady { return true }
            let generation = globalFileIndexGeneration
            let scan: Task<WorkspaceFileIndexSnapshot, Never>
            if let current = globalFileScanTask, globalFileScanGeneration == generation {
                scan = current
            } else {
                indexingFiles = true
                let task = Task.detached(priority: .utility) {
                    var quickOpenEntries: [NoteTreePresentation.QuickOpenEntry] = []
                    var markdownFiles: [URL] = []
                    var insertionOrder = 0
                    let tokenCache = NoteTreePresentation.TransliterationTokenCache(reservingCapacity: 1_024)
                    WorkspaceFiles.visitFlatFiles(in: root) { url in
                        let item = NoteItem(url: url, children: nil)
                        quickOpenEntries.append(.init(item: item, insertionOrder: insertionOrder, tokenCache: tokenCache))
                        insertionOrder += 1
                        if item.isMarkdown { markdownFiles.append(url) }
                    }
                    guard !Task.isCancelled else {
                        return WorkspaceFileIndexSnapshot(root: root, quickOpenEntries: [], linkCandidates: .empty)
                    }
                    NoteTreePresentation.sortQuickOpenEntries(&quickOpenEntries)
                    return WorkspaceFileIndexSnapshot(root: root, quickOpenEntries: quickOpenEntries, markdownFiles: markdownFiles)
                }
                globalFileScanTask = task; globalFileScanGeneration = generation; scan = task
            }
            let snapshot = await scan.value
            guard self.root == root, !Task.isCancelled else { return false }
            if globalFileIndexGeneration != generation { continue }
            publishGlobalFileIndexSnapshot(snapshot)
            indexingFiles = false
            if globalFileScanGeneration == generation { globalFileScanTask = nil }
            return true
        }
        return globalFileIndexReady
    }

    func prepareGlobalFileIndex() {
        guard root != nil, !globalFileIndexReady else { return }
        Task { [weak self] in
            _ = await self?.ensureGlobalFileIndex()
        }
    }

    /// Quick Open keeps a complete-vault snapshot for performance, but iCloud or
    /// external tools can add files without going through this model's mutation path.
    /// Callers use this only as a bounded fallback after a cached query returns no hits.
    func refreshGlobalFileIndex() {
        guard root != nil else { return }
        invalidateGlobalFileIndex()
        prepareGlobalFileIndex()
    }

    enum UnsavedNoteDecision {
        case save, discard, cancel
    }

    /// Shared for quit, note switching, cross-source previews and workspace changes.
    /// Discard only authorizes the destination; the old draft is kept if opening fails.
    func confirmLeavingNote(decision: UnsavedNoteDecision? = nil) -> Bool {
        if isAnonymousDraft {
            if let decision {
                switch decision {
                case .save: return saveAs()
                case .discard:
                    discardAnonymousDraft()
                    return true
                case .cancel:
                    return false
                }
            }
            guard persistAnonymousDraft() else { return false }
            detachActiveAnonymousDraft()
            return true
        }
        guard isDirty else { return true }
        // Ordinary navigation flushes pending autosave without a modal confirmation.
        // On an external edit conflict, keep the existing Save/Discard/Cancel guard.
        if decision == nil {
            save()
            if !isDirty { return true }
        }
        let selectedDecision: UnsavedNoteDecision
        if let decision {
            selectedDecision = decision
        } else {
            let alert = NSAlert()
            let language = AppLanguage.current
            alert.messageText = language.text("Unsaved Markdown changes")
            alert.informativeText = language.resolved == .simplifiedChinese
                ? "离开此笔记前保存对「\(title)」的更改？"
                : "Save changes to \(title) before leaving this note?"
            alert.addButton(withTitle: language.text("Save"))
            alert.addButton(withTitle: language.text("Cancel"))
            alert.addButton(withTitle: language.text("Discard Changes"))
            switch alert.runModal() {
            case .alertFirstButtonReturn: selectedDecision = .save
            case .alertThirdButtonReturn: selectedDecision = .discard
            default: selectedDecision = .cancel
            }
        }
        switch selectedDecision {
        case .save:
            save()
            return !isDirty // Never navigate after a save or external-conflict failure.
        case .discard: return true
        case .cancel: return false
        }
    }

    func beginAnonymousDraft(
        in parentFolder: URL? = nil,
        initialContent: String = "# ",
        navigationDecision: UnsavedNoteDecision? = nil
    ) -> Bool {
        guard let root else {
            message = AppLanguage.current.text("Choose a notes folder before creating a note.")
            return false
        }
        let folder = (parentFolder ?? selected?.deletingLastPathComponent() ?? root).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard (folder == root || WorkspaceFiles.contains(folder, in: root)),
              FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            message = AppLanguage.current.text("Choose a folder inside the selected directory.")
            return false
        }
        guard confirmLeavingNote(decision: navigationDecision) else { return false }

        clearTransientExternalPresentation()
        cancelNoteLoad()
        previewTask?.cancel()
        cancelFilePrefetch()
        relationshipCoordinator.cancelTasks()
        selected = nil
        previewPDF = nil
        previewImage = nil
        previewLeafnote = nil
        previewPDFPage = nil
        previewPDFAnchor = nil
        externalTitle = nil
        externalBody = nil
        previewSource = nil
        activeMatch = nil
        markdownAnchorRequest = nil
        backlinks = []
        relatedHits = []
        loadingBacklinks = false
        loadingRelated = false
        relatedError = nil
        savedFileStamp = nil
        lastPromotedAnonymousDraftID = nil
        anonymousDraftID = UUID()
        anonymousDraftTitleOverride = nil
        anonymousDraftFolder = folder
        if let anonymousDraftID {
            rememberAnonymousDraftFolder(folder, id: anonymousDraftID)
        }
        baseline = "# "
        if autoSavePending { autoSavePending = false }
        draft = initialContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "# "
            : initialContent
        if let anonymousDraftID {
            UserDefaults.standard.set(
                anonymousDraftID.uuidString,
                forKey: Self.activeAnonymousDraftDefaultsKey
            )
        }
        refreshSavedDrafts()
        message = nil
        return true
    }

    func openAnonymousDraft(_ id: UUID) -> Bool {
        if anonymousDraftID == id { return true }
        guard let content = try? anonymousDraftStore.load(id),
              AnonymousDraftStore.hasContent(content) else {
            try? anonymousDraftStore.remove(id)
            forgetAnonymousDraftFolder(id)
            refreshSavedDrafts()
            message = AppLanguage.current.text("This draft is no longer available.")
            return false
        }
        guard confirmLeavingNote() else { return false }
        activateAnonymousDraft(id, content: content, folder: rememberedAnonymousDraftFolder(for: id))
        return true
    }

    func confirmClosingNote(decision: UnsavedNoteDecision? = nil) -> Bool {
        guard isAnonymousDraft else { return confirmLeavingNote(decision: decision) }
        persistenceCoordinator.cancelAutoSave()
        guard persistAnonymousDraft() else { return false }
        guard hasAnonymousDraftContent else {
            discardAnonymousDraft()
            return true
        }

        let selectedDecision: UnsavedNoteDecision
        if let decision {
            selectedDecision = decision
        } else {
            let alert = NSAlert()
            let language = AppLanguage.current
            alert.messageText = language.text("Unsaved Markdown changes")
            alert.informativeText = language.resolved == .simplifiedChinese
                ? "保存这个未命名草稿，还是丢弃它？"
                : "Save this unnamed draft to the selected directory, or discard it?"
            alert.addButton(withTitle: language.text("Save"))
            alert.addButton(withTitle: language.text("Discard Changes"))
            alert.addButton(withTitle: language.text("Cancel"))
            switch alert.runModal() {
            case .alertFirstButtonReturn: selectedDecision = .save
            case .alertSecondButtonReturn: selectedDecision = .discard
            default: selectedDecision = .cancel
            }
        }
        switch selectedDecision {
        case .save: return saveAs()
        case .discard:
            discardAnonymousDraft()
            return true
        case .cancel:
            return false
        }
    }

    func saveAs() -> Bool {
        guard let root, isAnonymousDraft, hasAnonymousDraftContent else { return false }
        persistenceCoordinator.cancelAutoSave()
        guard persistAnonymousDraft() else { return false }

        let folder = anonymousDraftFolder.flatMap {
            ($0 == root || WorkspaceFiles.contains($0, in: root)) ? $0 : nil
        } ?? root
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.directoryURL = folder
        panel.nameFieldStringValue = WorkspaceFiles.nextAvailableNoteName(
            basedOn: anonymousDraftTitleOverride ?? AnonymousDraftStore.title(from: draft),
            in: folder
        ) ?? "Untitled.md"
        panel.canCreateDirectories = false
        panel.isExtensionHidden = false
        panel.prompt = AppLanguage.current.text("Save")
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return saveAnonymousDraft(to: url)
    }

    @discardableResult
    func renameAnonymousDraft(_ id: UUID, to enteredName: String) -> Bool {
        guard anonymousDraftID == id else { return false }
        guard AnonymousDraftStore.normalizedDisplayName(enteredName) != nil else {
            message = AppLanguage.current.text("Enter a filename without slashes or special path characters.")
            return false
        }
        do {
            anonymousDraftTitleOverride = try anonymousDraftStore.rename(id, to: enteredName)
            refreshSavedDrafts()
            message = nil
            return true
        } catch {
            message = "\(AppLanguage.current.text("Save failed")): \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func saveAnonymousDraft(to url: URL) -> Bool {
        guard let root, let id = anonymousDraftID else { return false }
        var target = url.standardizedFileURL
        if target.pathExtension.isEmpty { target.appendPathExtension("md") }
        guard ["md", "markdown"].contains(target.pathExtension.lowercased()),
              WorkspaceFiles.contains(target, in: root) else {
            message = AppLanguage.current.text("Save the note inside the selected directory.")
            return false
        }
        guard !FileManager.default.fileExists(atPath: target.path) else {
            message = AppLanguage.current.text("Cannot create note. The filename may already exist.")
            return false
        }

        let content = AnonymousDraftStore.hasContent(draft) ? draft : ""
        guard createNewMarkdownFile(at: target, initialContent: content) else { return false }
        guard let stamp = WorkspaceFiles.fileStamp(target) else {
            _ = rollbackNewNoteIfUnchanged(target, expectedContent: content)
            message = AppLanguage.current.text("Save failed")
            return false
        }
        persistenceCoordinator.cancelAutoSave()
        anonymousDraftID = nil
        anonymousDraftTitleOverride = nil
        anonymousDraftFolder = nil
        UserDefaults.standard.removeObject(forKey: Self.activeAnonymousDraftDefaultsKey)
        forgetAnonymousDraftFolder(id)
        try? anonymousDraftStore.remove(id)
        lastPromotedAnonymousDraftID = id
        selected = target
        previewPDF = nil
        previewImage = nil
        previewLeafnote = nil
        previewPDFPage = nil
        previewPDFAnchor = nil
        externalTitle = nil
        externalBody = nil
        previewSource = nil
        activeMatch = nil
        backlinks = []
        backlinkSkippedCloudFiles = 0
        loadingBacklinks = false
        relatedHits = []
        loadingRelated = false
        relatedError = nil
        baseline = content
        savedFileStamp = stamp
        savedTextEncoding = .utf8
        savedLineEnding = .lf
        draft = content
        cacheNote(target, content: content, stamp: stamp, textEncoding: .utf8, lineEnding: .lf)
        NoteNavigationStore.recordLastOpened(target, in: root)
        UserDefaults.standard.set(target.path, forKey: "PKSNotesLastOpenedMarkdown")
        refreshSavedDrafts()
        message = nil
        return true
    }

    private func autoSaveAnonymousDraft(id: UUID, expectedRevision: UInt64) async {
        guard !loadingNote, anonymousDraftID == id else { return }
        let snapshot = draft
        let store = anonymousDraftStore
        let expectedGeneration = store.currentGeneration(for: id)
        let hasContent = AnonymousDraftStore.hasContent(snapshot)
        let outcome: (wrote: Bool, error: String?) = await Task.detached(priority: .utility) {
            if Task.isCancelled { return (false, nil) }
            do {
                if hasContent {
                    let saved = try store.save(snapshot, id: id, expectedGeneration: expectedGeneration)
                    return (saved, nil)
                } else {
                    try store.remove(id)
                    return (true, nil)
                }
            } catch {
                return (false, error.localizedDescription)
            }
        }.value

        guard anonymousDraftID == id else { return }
        if let writeError = outcome.error {
            if autoSavePending { autoSavePending = false }
            message = AppLanguage.current.text("Save failed") + ": " + writeError
        } else if outcome.wrote {
            baseline = snapshot
            if draftRevision == expectedRevision, autoSavePending {
                autoSavePending = false
            }
            refreshSavedDrafts()
        }
    }

    private func persistAnonymousDraft() -> Bool {
        guard let id = anonymousDraftID else { return true }
        do {
            if AnonymousDraftStore.hasContent(draft) {
                try anonymousDraftStore.save(draft, id: id)
            } else {
                try anonymousDraftStore.remove(id)
            }
            baseline = draft
            if autoSavePending { autoSavePending = false }
            refreshSavedDrafts()
            return true
        } catch {
            if autoSavePending { autoSavePending = false }
            message = AppLanguage.current.text("Save failed") + ": " + error.localizedDescription
            return false
        }
    }

    private func detachActiveAnonymousDraft() {
        guard let activeDraftID = anonymousDraftID else { return }
        if !AnonymousDraftStore.hasContent(draft) {
            forgetAnonymousDraftFolder(activeDraftID)
        }
        persistenceCoordinator.cancelAutoSave()
        anonymousDraftID = nil
        anonymousDraftTitleOverride = nil
        lastPromotedAnonymousDraftID = nil
        anonymousDraftFolder = nil
        UserDefaults.standard.removeObject(forKey: Self.activeAnonymousDraftDefaultsKey)
        selected = nil
        savedFileStamp = nil
        baseline = ""
        draft = ""
        if autoSavePending { autoSavePending = false }
        refreshSavedDrafts()
    }

    @discardableResult
    func discardSavedDraft(_ id: UUID) -> Bool {
        let active = anonymousDraftID == id
        if active { persistenceCoordinator.cancelAutoSave() }
        do {
            try anonymousDraftStore.remove(id)
        } catch {
            message = "\(AppLanguage.current.text("Cannot discard draft")): \(error.localizedDescription)"
            if active { scheduleAutoSave() }
            return false
        }
        forgetAnonymousDraftFolder(id)
        if active { detachActiveAnonymousDraft() }
        else { refreshSavedDrafts() }
        message = nil
        return true
    }

    private func discardAnonymousDraft() {
        if let id = anonymousDraftID {
            try? anonymousDraftStore.remove(id)
            forgetAnonymousDraftFolder(id)
        }
        detachActiveAnonymousDraft()
    }

    private func activateAnonymousDraft(_ id: UUID, content: String, folder: URL?) {
        clearTransientExternalPresentation()
        cancelNoteLoad()
        previewTask?.cancel()
        cancelFilePrefetch()
        selected = nil
        previewPDF = nil
        previewImage = nil
        previewLeafnote = nil
        previewPDFPage = nil
        previewPDFAnchor = nil
        externalTitle = nil
        externalBody = nil
        previewSource = nil
        activeMatch = nil
        markdownAnchorRequest = nil
        relationshipCoordinator.cancelTasks()
        backlinks = []
        backlinkSkippedCloudFiles = 0
        loadingBacklinks = false
        relatedHits = []
        loadingRelated = false
        relatedError = nil
        anonymousDraftID = id
        anonymousDraftTitleOverride = anonymousDraftStore.displayNameOverride(for: id)
        anonymousDraftFolder = folder
        savedFileStamp = nil
        baseline = content
        draft = content
        if autoSavePending { autoSavePending = false }
        UserDefaults.standard.set(id.uuidString, forKey: Self.activeAnonymousDraftDefaultsKey)
        refreshSavedDrafts()
        message = nil
    }

    private func restoreActiveAnonymousDraftIfPresent() -> Bool {
        refreshSavedDrafts()
        let defaults = UserDefaults.standard
        guard let raw = defaults.string(forKey: Self.activeAnonymousDraftDefaultsKey),
              let id = UUID(uuidString: raw) else {
            defaults.removeObject(forKey: Self.activeAnonymousDraftDefaultsKey)
            return false
        }
        guard let content = try? anonymousDraftStore.load(id),
              AnonymousDraftStore.hasContent(content) else {
            try? anonymousDraftStore.remove(id)
            forgetAnonymousDraftFolder(id)
            defaults.removeObject(forKey: Self.activeAnonymousDraftDefaultsKey)
            refreshSavedDrafts()
            return false
        }
        activateAnonymousDraft(id, content: content, folder: rememberedAnonymousDraftFolder(for: id))
        return true
    }

    private func rememberAnonymousDraftFolder(_ folder: URL, id: UUID) {
        guard let root else { return }
        let workspace = root.standardizedFileURL
        let target = folder.standardizedFileURL
        guard target == workspace || WorkspaceFiles.contains(target, in: workspace) else { return }

        let rootPath = workspace.path
        let relativePath = target == workspace
            ? ""
            : String(target.path.dropFirst(rootPath.count + 1))
        let key = id.uuidString.lowercased()
        let defaults = UserDefaults.standard
        var folders = defaults.dictionary(forKey: Self.anonymousDraftFoldersDefaultsKey) as? [String: String] ?? [:]
        var workspaces = defaults.dictionary(forKey: Self.anonymousDraftWorkspacesDefaultsKey) as? [String: String] ?? [:]
        folders[key] = relativePath
        workspaces[key] = rootPath
        defaults.set(folders, forKey: Self.anonymousDraftFoldersDefaultsKey)
        defaults.set(workspaces, forKey: Self.anonymousDraftWorkspacesDefaultsKey)
    }

    private func rememberedAnonymousDraftFolder(for id: UUID) -> URL? {
        guard let root else { return nil }
        let workspace = root.standardizedFileURL
        let defaults = UserDefaults.standard
        let key = id.uuidString.lowercased()
        guard let folders = defaults.dictionary(forKey: Self.anonymousDraftFoldersDefaultsKey) as? [String: String],
              let workspaces = defaults.dictionary(forKey: Self.anonymousDraftWorkspacesDefaultsKey) as? [String: String],
              let relativePath = folders[key],
              let recordedWorkspace = workspaces[key] else {
            return workspace
        }
        guard recordedWorkspace == workspace.path else {
            // A saved draft may outlive a Vault switch. Never reinterpret its
            // relative folder inside a different Vault that happens to share
            // the same directory name.
            return workspace
        }

        let candidate = relativePath.isEmpty
            ? workspace
            : workspace.appendingPathComponent(relativePath, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard (candidate == workspace || WorkspaceFiles.contains(candidate, in: workspace)),
              FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            forgetAnonymousDraftFolder(id)
            return workspace
        }
        return candidate
    }

    private func forgetAnonymousDraftFolder(_ id: UUID) {
        let defaults = UserDefaults.standard
        let key = id.uuidString.lowercased()

        if var folders = defaults.dictionary(forKey: Self.anonymousDraftFoldersDefaultsKey) as? [String: String] {
            folders.removeValue(forKey: key)
            if folders.isEmpty {
                defaults.removeObject(forKey: Self.anonymousDraftFoldersDefaultsKey)
            } else {
                defaults.set(folders, forKey: Self.anonymousDraftFoldersDefaultsKey)
            }
        }

        if var workspaces = defaults.dictionary(forKey: Self.anonymousDraftWorkspacesDefaultsKey) as? [String: String] {
            workspaces.removeValue(forKey: key)
            if workspaces.isEmpty {
                defaults.removeObject(forKey: Self.anonymousDraftWorkspacesDefaultsKey)
            } else {
                defaults.set(workspaces, forKey: Self.anonymousDraftWorkspacesDefaultsKey)
            }
        }
    }

    func refreshSavedDrafts() {
        savedDrafts = anonymousDraftStore.summaries()
    }

    /// Open a supported file outside the active Workspace as a session-only,
    /// read-only overlay. It never becomes a tree item, Recent entry, Quick Open
    /// result, or relaunch target; the underlying Workspace document stays intact.
    func openTransientFile(_ url: URL, source: SearchHit? = nil, query overrideQuery: String? = nil) {
        cancelPendingLibraryWorkspaceOpen()
        let file = url.standardizedFileURL
        let resolvedQuery = (overrideQuery ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        if transientExternalURL?.standardizedFileURL == file {
            if let source { previewSource = source; activateSearchMatch(source, query: resolvedQuery) }
            return
        }
        if let root, WorkspaceFiles.contains(file, in: root) {
            if let source { openWorkspaceSearchResult(file, hit: source, query: resolvedQuery) } else { openFile(file) }
            return
        }
        guard WorkspaceFiles.opensInsideLeafspan(file) else {
            openInDefaultApp(file)
            return
        }

        transientExternalOpenTask?.cancel()
        transientExternalOpenTask = Task { [weak self] in
            guard let self else { return }
            let scope = await self.acquireTransientExternalAccess(for: file)
            guard !Task.isCancelled else {
                scope?.stopAccessingSecurityScopedResource()
                return
            }

            var info = Darwin.stat()
            guard file.path.withCString({ Darwin.lstat($0, &info) }) == 0,
                  (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  scope != nil || FileManager.default.isReadableFile(atPath: file.path) else {
                scope?.stopAccessingSecurityScopedResource()
                self.message = AppLanguage.current.resolved == .simplifiedChinese
                    ? "无法读取这个临时文件。请重新选择其所在文件夹以授权访问。"
                    : "This temporary file is not readable. Choose its folder again to grant access."
                return
            }

            let ext = file.pathExtension.lowercased()
            if ["md", "markdown"].contains(ext) {
                do {
                    let loaded = try await Task.detached(priority: .userInitiated) {
                        try await WorkspaceFiles.readDecodedForOpening(file)
                    }.value
                    guard !Task.isCancelled else {
                        scope?.stopAccessingSecurityScopedResource()
                        return
                    }
                    self.presentTransientExternalFile(file, body: loaded.decoded.textNormalizedLF, source: source, matchedQuery: resolvedQuery, securityScope: scope)
                } catch {
                    scope?.stopAccessingSecurityScopedResource()
                    self.message = AppLanguage.current.resolved == .simplifiedChinese
                        ? "无法打开这个临时 Markdown 文件。"
                        : "Could not open this temporary Markdown file."
                }
            } else {
                self.presentTransientExternalFile(file, body: "", source: source, matchedQuery: resolvedQuery, securityScope: scope)
            }
        }
    }

    private func presentTransientExternalFile(_ file: URL, body: String, source: SearchHit?, matchedQuery resolvedQuery: String, securityScope: URL?) {
        guard !Task.isCancelled else {
            securityScope?.stopAccessingSecurityScopedResource()
            return
        }
        cancelNoteLoad()
        cancelFilePrefetch()
        transientExternalOpenTask = nil
        replaceTransientExternalAccess(with: securityScope)
        transientExternalURL = file
        externalTitle = file.lastPathComponent
        externalBody = body
        previewSource = source
        if let source { activateSearchMatch(source, query: resolvedQuery) } else { activeMatch = nil; matchedQuery = "" }
        message = nil
    }

    func closeTransientExternalDocument() {
        clearTransientExternalPresentation()
    }

    /// The one local-file dispatch path shared by the tree, Markdown links and search.
    func openFile(
        _ url: URL,
        navigationDecision: UnsavedNoteDecision? = nil,
        pdfPage: Int? = nil,
        pdfAnchor: PDFSourceAnchor? = nil,
        leafnotePage: Int? = nil,
        historyIndex: Int? = nil
    ) {
        cancelPendingLibraryWorkspaceOpen()
        if markdownAnchorRequest != nil {
            markdownAnchorRequest = nil
        }
        guard let root else {
            message = AppLanguage.current.text("File is outside the selected directory."); return
        }
        let resolvedRootPath = canonicalRootPath ?? root.standardizedFileURL.resolvingSymlinksInPath().path
        guard WorkspaceFiles.contains(url, inCanonicalRootPath: resolvedRootPath) else {
            message = AppLanguage.current.text("File is outside the selected directory."); return
        }
        var info = Darwin.stat()
        guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG)
              || ((info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
                  && WorkspaceFiles.isOpaqueDocumentPackage(url)) else {
            message = AppLanguage.current.text("The original file is no longer available."); return
        }

        if WorkspaceFiles.opensInsideLeafspan(url) {
            clearTransientExternalPresentation()
        }

        let ext = url.pathExtension.lowercased()
        if ["md", "markdown"].contains(ext) {
            // openFile already proved workspace containment and regular-file type.
            // Reuse the POSIX stamp from lstat so cached switches complete without
            // another stat or a loading-state flash.
            let knownStamp = (info.st_flags & UInt32(SF_DATALESS)) == 0
                ? WorkspaceFileStamp(stat: info)
                : nil
            openValidatedNote(
                url,
                navigationDecision: navigationDecision,
                preservePDFPreview: false,
                historyIndex: historyIndex,
                knownStamp: knownStamp
            )
        } else if ext == "pdf" {
            openPDFFile(url, navigationDecision: navigationDecision, pdfPage: pdfPage, pdfAnchor: pdfAnchor, historyIndex: historyIndex)
        } else if ext == "leafnote" {
            openLeafnoteFile(url, navigationDecision: navigationDecision, leafnotePage: leafnotePage, historyIndex: historyIndex)
        } else if WorkspaceFiles.isSupportedImage(url) {
            openImageFile(url, navigationDecision: navigationDecision, historyIndex: historyIndex)
        } else {
            // Do not replace the current note when handing a file to another app.
            openInDefaultApp(url)
        }
    }

    private func openPDFFile(_ url: URL, navigationDecision: UnsavedNoteDecision?, pdfPage: Int?, pdfAnchor: PDFSourceAnchor?, historyIndex: Int?) {
        // The actual reader becomes the sole waiter. Cancelling this task does not
        // cancel a File Provider download already requested during hover warmup.
        cancelFilePrefetch()
        if previewPDF == url {
            applyPDFNavigationTarget(page: pdfPage, anchor: pdfAnchor, resetWhenUnspecified: false)
            recordNavigation(url, page: previewPDFPage, anchor: previewPDFAnchor, historyIndex: historyIndex)
            return
        }
        let preservesActiveNote = navigationDecision == nil && selected != nil && externalBody == nil
        if !preservesActiveNote { guard confirmLeavingNote(decision: navigationDecision) else { return } }
        cancelNoteLoad()
        previewTask?.cancel()
        if !preservesActiveNote {
            if selected != nil { selected = nil }
            if !baseline.isEmpty { baseline = "" }
            // Avoid re-running draft didSet/autosave scheduling for the
            // already-empty editor while opening a PDF from an idle workspace.
            if !draft.isEmpty { draft = "" }
        }
        applyPDFNavigationTarget(page: pdfPage, anchor: pdfAnchor, resetWhenUnspecified: true)
        clearPDFNeighboringPreviewState()
        // Publish the new PDF identity last so the first SwiftUI render sees
        // the final page/anchor and already-cleared neighboring UI state.
        previewPDF = url
        recordNavigation(url, page: previewPDFPage, anchor: previewPDFAnchor, historyIndex: historyIndex)
    }

    private func applyPDFNavigationTarget(page pdfPage: Int?, anchor pdfAnchor: PDFSourceAnchor?, resetWhenUnspecified: Bool) {
        if let pdfAnchor {
            if previewPDFAnchor != pdfAnchor { previewPDFAnchor = pdfAnchor }
            if previewPDFPage != pdfAnchor.page { previewPDFPage = pdfAnchor.page }
        } else if let pdfPage {
            if previewPDFAnchor != nil { previewPDFAnchor = nil }
            if previewPDFPage != pdfPage { previewPDFPage = pdfPage }
        } else if resetWhenUnspecified {
            if previewPDFAnchor != nil { previewPDFAnchor = nil }
            if previewPDFPage != nil { previewPDFPage = nil }
        }
        if pdfAnchor != nil || pdfPage != nil { previewPDFNavigationSequence &+= 1 }
    }

    private func clearPDFNeighboringPreviewState() {
        if externalTitle != nil { externalTitle = nil }
        if externalBody != nil { externalBody = nil }
        if previewSource != nil { previewSource = nil }
        if activeMatch != nil { activeMatch = nil }
        if !backlinks.isEmpty { backlinks = [] }
        relationshipCoordinator.cancelTasks()
        if loadingBacklinks { loadingBacklinks = false }
        if !relatedHits.isEmpty { relatedHits = [] }
        if loadingRelated { loadingRelated = false }
        if relatedError != nil { relatedError = nil }
        if message != nil { message = nil }
        if previewImage != nil { previewImage = nil }
        if previewLeafnote != nil { previewLeafnote = nil }
    }

    private func resetDocumentPreviewState() {
        cancelNoteLoad(); previewTask?.cancel(); relationshipCoordinator.cancelTasks()
        selected = nil; previewPDF = nil; previewPDFPage = nil; previewPDFAnchor = nil
        previewImage = nil; previewLeafnote = nil; previewLeafnotePage = nil
        baseline = ""; if !draft.isEmpty { draft = "" }; savedFileStamp = nil
        externalTitle = nil; externalBody = nil; previewSource = nil; activeMatch = nil
        backlinks = []; backlinkSkippedCloudFiles = 0; loadingBacklinks = false
        relatedHits = []; loadingRelated = false; relatedError = nil; message = nil
    }

    private func openLeafnoteFile(_ url: URL, navigationDecision: UnsavedNoteDecision?, leafnotePage: Int?, historyIndex: Int?) {
        cancelFilePrefetch()
        let requestedPage = leafnotePage.map { max(1, $0) }
        if previewLeafnote == url {
            if let requestedPage { previewLeafnotePage = requestedPage; previewLeafnoteNavigationSequence &+= 1 }
            recordNavigation(url, page: previewLeafnotePage, historyIndex: historyIndex)
            return
        }
        guard confirmLeavingNote(decision: navigationDecision) else { return }
        resetDocumentPreviewState()
        previewLeafnote = url
        previewLeafnotePage = requestedPage
        if requestedPage != nil { previewLeafnoteNavigationSequence &+= 1 }
        recordNavigation(url, page: requestedPage, historyIndex: historyIndex)
    }

    private func openImageFile(_ url: URL, navigationDecision: UnsavedNoteDecision?, historyIndex: Int?) {
        cancelFilePrefetch()
        if previewImage == url { recordNavigation(url, historyIndex: historyIndex); return }
        guard confirmLeavingNote(decision: navigationDecision) else { return }
        resetDocumentPreviewState()
        // Publish the image identity after every competing document surface is clear.
        previewImage = url
        recordNavigation(url, historyIndex: historyIndex)
    }

    func openNote(_ url: URL, navigationDecision: UnsavedNoteDecision? = nil,
                  reportFailure: Bool = true) {
        guard let root, WorkspaceFiles.contains(url, in: root),
              ["md", "markdown"].contains(url.pathExtension.lowercased()) else {
            if reportFailure {
                message = AppLanguage.current.text("Only Markdown files inside the selected directory can be edited.")
            }
            return
        }
        openValidatedNote(url, navigationDecision: navigationDecision,
                          preservePDFPreview: false, reportFailure: reportFailure)
    }

    /// Loads one Markdown note beside the active PDF while keeping the canonical
    /// selected/draft/baseline/save session as the only editable document authority.
    func openStudyNote(_ url: URL, navigationDecision: UnsavedNoteDecision? = nil) {
        guard previewPDF != nil else {
            openNote(url, navigationDecision: navigationDecision)
            return
        }
        guard let root, WorkspaceFiles.contains(url, in: root),
              ["md", "markdown"].contains(url.pathExtension.lowercased()) else {
            message = AppLanguage.current.text("Only Markdown files inside the selected directory can be edited.")
            return
        }
        openValidatedNote(url, navigationDecision: navigationDecision, preservePDFPreview: true)
    }

    private func openValidatedNote(
        _ url: URL,
        navigationDecision: UnsavedNoteDecision?,
        preservePDFPreview: Bool,
        reportFailure: Bool = true,
        historyIndex: Int? = nil,
        knownStamp: WorkspaceFileStamp? = nil
    ) {
        if requestedNote == url { return }
        if selected == url {
            cancelNoteLoad() // A re-selection wins over another pending file load.
            if !preservePDFPreview, previewPDF != nil { closePDFPreview() }
            recordNavigation(url, historyIndex: historyIndex)
            return
        }
        guard confirmLeavingNote(decision: navigationDecision) else { return }
        loadNote(
            url,
            preservePDFPreview: preservePDFPreview,
            reportFailure: reportFailure,
            historyIndex: historyIndex,
            knownStamp: knownStamp
        )
    }

    func markFilesDownloaded(_ urls: [URL]) { for u in urls { files = WorkspaceFiles.clearingCloudOnly(in: files, for: u) } }
    private func cancelNoteLoad() {
        noteLoadTask?.cancel()
        noteLoadTask = nil
        if requestedNote != nil {
            requestedNote = nil
        }
        loadIdentity = nil
        pendingMatch = nil
        pendingMatchQuery = nil
        if loadingNote { loadingNote = false }; if loadingNoteFromCloud { loadingNoteFromCloud = false }
    }

    /// Warm exactly one strongly signalled local target (for example a hovered row).
    /// Never hydrate a dataless cloud file from hover/keyboard transit: File Provider
    /// downloads continue after task cancellation, so sweeping across a book list could
    /// otherwise start several hundred-megabyte transfers that compete with the file
    /// the user actually chose to open.
    func prefetchFile(_ url: URL) {
        let candidate = url.standardizedFileURL
        let ext = candidate.pathExtension.lowercased()
        guard let root,
              selected?.standardizedFileURL != candidate,
              previewPDF?.standardizedFileURL != candidate,
              ["md", "markdown", "pdf"].contains(ext) else { return }

        let canonicalRoot = root.standardizedFileURL
        let key = candidate.path
        // Keep pointer/keyboard transit cheap. The dwell lets a newer target cancel
        // before containment or File Provider metadata work begins.
        guard key.hasPrefix(canonicalRoot.path + "/") else { return }
        if filePrefetchPath == key { return }

        filePrefetchTask?.cancel()
        filePrefetchPath = key
        filePrefetchTask = Task.detached(priority: .utility) {
            do { try await Task.sleep(for: .milliseconds(120)) }
            catch { return }
            guard !Task.isCancelled,
                  WorkspaceFiles.contains(candidate, in: canonicalRoot),
                  !WorkspaceFiles.isDataless(candidate),
                  !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: candidate) else { return }
            // Local files need no content prefetch; touching the cheap file stamp keeps
            // this intent path metadata-only and cannot start a cloud transfer.
            _ = WorkspaceFiles.fileStamp(candidate)
        }
    }

    private func cancelFilePrefetch() {
        filePrefetchTask?.cancel()
        filePrefetchTask = nil
        filePrefetchPath = nil
    }

    private func loadNote(_ url: URL, preservePDFPreview: Bool = false,
                          reportFailure: Bool = true, historyIndex: Int? = nil,
                          knownStamp: WorkspaceFileStamp? = nil) {
        cancelNoteLoad()
        previewTask?.cancel()
        cancelFilePrefetch()

        let identity = UUID()
        // Fast path: when openFile already verified the POSIX stamp via lstat and our
        // in-memory cache matches byte-for-byte, publish synchronously without flashing
        // loadingNote or bouncing through a detached task.
        if let knownStamp,
           let cached = noteCache[url.path],
           cached.stamp == knownStamp {
            requestedNote = url
            loadIdentity = identity
            finishOpeningNote(
                url,
                identity: identity,
                content: cached.content,
                stamp: knownStamp,
                textEncoding: cached.textEncoding,
                lineEnding: cached.lineEnding,
                preservePDFPreview: preservePDFPreview,
                historyIndex: historyIndex
            )
            return
        }

        requestedNote = url
        loadIdentity = identity
        loadingNote = true; loadingNoteFromCloud = noteCache[url.path] == nil && WorkspaceFiles.isKnownCloudOnly(url, in: files)
        if message != nil { message = nil }

        // iCloud File Provider can block while hydrating files. Never read Markdown
        // on the main actor; only publish a successful, current request. A small
        // POSIX-stamp-validated cache avoids decoding unchanged contents and also
        // detects atomic replacement / same-mtime external writes.
        let cached = noteCache[url.path]
        noteLoadTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                guard let initialStamp = WorkspaceFiles.fileStamp(url) else {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                let content: String
                let resolvedStamp: WorkspaceFileStamp
                let resolvedEncoding: LeafspanTextEncodingKind
                let resolvedLineEnding: LeafspanLineEnding
                if let cached, cached.stamp == initialStamp {
                    content = cached.content
                    resolvedStamp = initialStamp
                    resolvedEncoding = cached.textEncoding
                    resolvedLineEnding = cached.lineEnding
                } else {
                    let loaded = try await WorkspaceFiles.readDecodedForOpening(url)
                    content = loaded.decoded.textNormalizedLF
                    resolvedStamp = loaded.stamp
                    resolvedEncoding = loaded.decoded.encoding
                    resolvedLineEnding = loaded.decoded.originalLineEnding
                }
                guard !Task.isCancelled else { return }
                await self?.finishOpeningNote(
                    url,
                    identity: identity,
                    content: content,
                    stamp: resolvedStamp,
                    textEncoding: resolvedEncoding,
                    lineEnding: resolvedLineEnding,
                    preservePDFPreview: preservePDFPreview,
                    historyIndex: historyIndex
                )
            } catch {
                guard !Task.isCancelled else { return }
                await self?.failOpeningNote(url, identity: identity,
                                            reason: error.localizedDescription,
                                            reportFailure: reportFailure)
            }
        }
    }

    private func finishOpeningNote(_ url: URL, identity: UUID, content: String,
                                   stamp: WorkspaceFileStamp,
                                   textEncoding: LeafspanTextEncodingKind = .utf8,
                                   lineEnding: LeafspanLineEnding = .lf,
                                   preservePDFPreview: Bool = false,
                                   historyIndex: Int? = nil) {
        guard requestedNote == url, loadIdentity == identity else { return }
        recordNavigation(url, historyIndex: historyIndex)
        if previewImage != nil { previewImage = nil }
        if previewLeafnote != nil { previewLeafnote = nil }
        if !preservePDFPreview {
            if previewPDF != nil { previewPDF = nil }
            if previewPDFPage != nil { previewPDFPage = nil }
        }
        commitLoadedDocumentContent(content)
        selected = url
        savedFileStamp = stamp
        savedTextEncoding = textEncoding
        savedLineEnding = lineEnding
        cacheNote(url, content: content, stamp: stamp, textEncoding: textEncoding, lineEnding: lineEnding)
        if externalBody != nil { externalBody = nil }
        if externalTitle != nil { externalTitle = nil }
        if previewSource != nil { previewSource = nil }
        if let pendingMatch {
            activateSearchMatch(pendingMatch, query: pendingMatchQuery ?? query)
        } else {
            if activeMatch != nil { activeMatch = nil }
            if !matchedQuery.isEmpty { matchedQuery = "" }
        }
        let wasCloud = loadingNoteFromCloud
        cancelNoteLoad()
        if wasCloud { files = WorkspaceFiles.clearingCloudOnly(in: files, for: url) }
        if let root {
            NoteNavigationStore.recordLastOpened(url, in: root)
            let updatedRecents = NoteNavigationStore.recordRecentFast(url, existing: recentNotes, in: root)
            if recentNotes != updatedRecents { recentNotes = updatedRecents }
            requestRecentHydration(excluding: url, in: root)
        }
        UserDefaults.standard.set(url.path, forKey: "PKSNotesLastOpenedMarkdown")
        relationshipCoordinator.cancelTasks()
        if !backlinks.isEmpty { backlinks = [] }
        if backlinkSkippedCloudFiles != 0 { backlinkSkippedCloudFiles = 0 }
        if loadingBacklinks { loadingBacklinks = false }
        if !relatedHits.isEmpty { relatedHits = [] }
        if loadingRelated { loadingRelated = false }
        if relatedError != nil { relatedError = nil }
        if message != nil { message = nil }
    }

    private func evictNoteCache(at url: URL) {
        let std = url.standardizedFileURL.path, raw = url.path
        noteCache.removeValue(forKey: std); noteCache.removeValue(forKey: raw); noteCacheOrder.removeAll { $0 == std || $0 == raw }
    }
    func reloadUnmodifiedNoteIfOpen(at url: URL) {
        let target = url.standardizedFileURL; evictNoteCache(at: target)
        guard selected?.standardizedFileURL == target, !isDirty, requestedNote == nil else { return }
        loadNote(target, preservePDFPreview: previewPDF != nil, reportFailure: false)
    }
    func setShortNoteOperationInProgress(_ url: URL?) { fileOperationInProgress = url }
    func applyShortNotePromotion(from oldURL: URL, to newURL: URL, wasActive: Bool) {
        if wasActive { clearActiveSurfaceForRemovedNote() }
        let indexPatched = applyPathMutation(.init(oldURL: oldURL, newURL: newURL)); evictNoteCache(at: oldURL); evictNoteCache(at: newURL)
        scheduleFilesystemMutationRefresh(parentFolders: [oldURL.deletingLastPathComponent(), newURL.deletingLastPathComponent()], globalIndexHandled: indexPatched)
    }
    private func clearActiveSurfaceForRemovedNote() {
        cancelNoteLoad(); previewTask?.cancel(); persistenceCoordinator.cancelAutoSave(); if autoSavePending { autoSavePending = false }
        selected = nil; previewPDF = nil; previewImage = nil; previewLeafnote = nil; previewLeafnotePage = nil; draft = ""; baseline = ""; savedFileStamp = nil; externalTitle = nil; externalBody = nil; previewSource = nil; activeMatch = nil
    }

    private func cacheNote(_ url: URL, content: String, stamp: WorkspaceFileStamp, textEncoding: LeafspanTextEncodingKind, lineEnding: LeafspanLineEnding) {
        let key = url.path
        noteCache[key] = CachedNote(content: content, stamp: stamp, textEncoding: textEncoding, lineEnding: lineEnding)
        noteCacheOrder.removeAll { $0 == key }
        noteCacheOrder.append(key)
        while noteCacheOrder.count > 10 {
            let evicted = noteCacheOrder.removeFirst()
            noteCache.removeValue(forKey: evicted)
        }
    }

    /// Recent history is the strongest cheap signal for the next navigation target.
    /// Request hydration for only two neighbors and never read their contents here;
    /// File Provider remains the storage owner and loadNote remains the sole reader.
    private func requestRecentHydration(excluding active: URL, in root: URL) {
        let candidates = Array(recentNotes.lazy
            .filter { $0.standardizedFileURL != active.standardizedFileURL }
            .prefix(2))
        guard !candidates.isEmpty else { return }

        Task.detached(priority: .utility) {
            for candidate in candidates {
                let fm = FileManager.default
                guard !Task.isCancelled,
                      ["md", "markdown"].contains(candidate.pathExtension.lowercased()),
                      WorkspaceFiles.contains(candidate, in: root) else { continue }
                let hasHiddenPlaceholder = !fm.fileExists(atPath: candidate.path)
                    && LeafspanCloudFileInspector.hasEvictedPlaceholder(at: candidate, fileManager: fm)
                if hasHiddenPlaceholder {
                    let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: candidate)
                    do {
                        try fm.startDownloadingUbiquitousItem(at: placeholder)
                    } catch {
                        Self.workspaceLogger.error("Prefetch startDownloadingUbiquitousItem failed for \(placeholder.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    }
                } else if fm.isUbiquitousItem(at: candidate), WorkspaceFiles.isDataless(candidate) {
                    do {
                        try fm.startDownloadingUbiquitousItem(at: candidate)
                    } catch {
                        Self.workspaceLogger.error("Prefetch startDownloadingUbiquitousItem failed for \(candidate.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
        }
    }

    func closePDFPreview() {
        previewPDF = nil
        previewPDFPage = nil
        previewPDFAnchor = nil
        relationshipCoordinator.cancelBacklinks()
        backlinks = []
        loadingBacklinks = false
    }

    func closeStudyNote() {
        guard let pdf = previewPDF, selected != nil else { return }
        if isDirty {
            save()
        }
        selected = nil
        draft = ""
        baseline = ""
        if autoSavePending { autoSavePending = false }
        relationshipCoordinator.cancelBacklinks()
        backlinks = []
        loadingBacklinks = false
        relationshipCoordinator.loadBacklinks(for: pdf, host: makeRelationshipHost())
    }

    func reloadPreviewPDF() {
        let transientPDF = transientExternalURL?.pathExtension.lowercased() == "pdf"
        guard previewPDF != nil || transientPDF else { return }
        previewPDFReloadSequence &+= 1
    }

    private func makeRelationshipHost() -> WorkspaceRelationshipCoordinator.Host {
        WorkspaceRelationshipCoordinator.Host(
            root: { [weak self] in self?.root },
            selected: { [weak self] in self?.selected },
            previewPDF: { [weak self] in self?.previewPDF },
            previewLeafnote: { [weak self] in self?.previewLeafnote },
            previewImage: { [weak self] in self?.previewImage },
            draft: { [weak self] in self?.draft ?? "" },
            globalFileIndexReady: { [weak self] in self?.globalFileIndexReady ?? false },
            globalFileIndexSnapshot: { [weak self] in self?.globalFileIndexSnapshot },
            globalFileIndexRevision: { [weak self] in self?.globalFileIndexRevision ?? 0 },
            ensureGlobalFileIndex: { [weak self] in await self?.ensureGlobalFileIndex() ?? false },
            libraryProvider: { [weak self] in self?.libraryProvider },
            message: { [weak self] in self?.message },
            setMessage: { [weak self] in self?.message = $0 },
            openSourceLink: { [weak self] in self?.openSourceLink($0) },
            requestMarkdownAnchor: { [weak self] fragment, note in
                self?.requestMarkdownAnchor(fragment, note: note)
            },
            requestMarkdownAnchorIfNavigationStarted: { [weak self] fragment, note in
                self?.requestMarkdownAnchorIfNavigationStarted(fragment, note: note)
            },
            openFile: { [weak self] url, page, anchor, leafnotePage in
                self?.openFile(url, pdfPage: page, pdfAnchor: anchor, leafnotePage: leafnotePage)
            }
        )
    }

    func loadRelationships() {
        let primaryTarget = previewPDF ?? selected ?? previewLeafnote ?? previewImage
        loadRelationships(for: primaryTarget, draftText: previewPDF == nil && selected != nil ? draft : nil)
    }

    func loadRelationships(for targetURL: URL?, draftText: String? = nil) {
        relationshipCoordinator.loadRelationships(
            for: targetURL,
            draftText: draftText,
            host: makeRelationshipHost()
        )
    }

    func loadBacklinks() {
        let target = previewPDF ?? selected ?? previewLeafnote ?? previewImage
        relationshipCoordinator.loadBacklinks(for: target, host: makeRelationshipHost())
    }

    /// Cloud-only backlinks remain excluded by default: opt in to a bounded
    /// download batch instead of silently hydrating an entire large vault.
    func loadMoreCloudBacklinks(for explicitTarget: URL? = nil) {
        relationshipCoordinator.loadMoreCloudBacklinks(for: explicitTarget, host: makeRelationshipHost())
    }

    private func failOpeningNote(_ url: URL, identity: UUID, reason: String,
                                 reportFailure: Bool = true) {
        guard requestedNote == url, loadIdentity == identity else { return }
        cancelNoteLoad()
        if reportFailure {
            message = "\(AppLanguage.current.text("Cannot open the note")): \(reason)"
        } else {
            // Existing restore targets can fail transiently (for example iCloud hydration).
            // Preserve the pointer and give one actionable retry hint.
            message = AppLanguage.current.text("Could not reopen the last note. Select it again to retry.")
        }
    }

    private func makePersistenceHost() -> WorkspaceDocumentPersistenceCoordinator.Host {
        WorkspaceDocumentPersistenceCoordinator.Host(
            root: { [weak self] in self?.root },
            selected: { [weak self] in self?.selected },
            anonymousDraftID: { [weak self] in self?.anonymousDraftID },
            isAnonymousDraft: { [weak self] in self?.isAnonymousDraft ?? false },
            hasAnonymousDraftContent: { [weak self] in self?.hasAnonymousDraftContent ?? false },
            loadingNote: { [weak self] in self?.loadingNote ?? false },
            isDirty: { [weak self] in self?.isDirty ?? false },
            draft: { [weak self] in self?.draft ?? "" },
            baseline: { [weak self] in self?.baseline ?? "" },
            setBaseline: { [weak self] value in self?.baseline = value },
            draftRevision: { [weak self] in self?.draftRevision ?? 0 },
            autoSavePending: { [weak self] in self?.autoSavePending ?? false },
            setAutoSavePending: { [weak self] value in self?.autoSavePending = value },
            savedFileStamp: { [weak self] in self?.savedFileStamp },
            setSavedFileStamp: { [weak self] value in self?.savedFileStamp = value },
            savedLineEnding: { [weak self] in self?.savedLineEnding ?? .lf },
            savedTextEncoding: { [weak self] in self?.savedTextEncoding ?? .utf8 },
            cloudConflictChecker: cloudConflictChecker,
            cacheNote: { [weak self] note, content, stamp, textEncoding, lineEnding in
                self?.cacheNote(note, content: content, stamp: stamp, textEncoding: textEncoding, lineEnding: lineEnding)
            },
            setMessage: { [weak self] value in self?.message = value },
            saveAs: { [weak self] in self?.saveAs() ?? false },
            autoSaveAnonymousDraft: { [weak self] id, expectedRevision in
                await self?.autoSaveAnonymousDraft(id: id, expectedRevision: expectedRevision)
            },
            createRecoveredNote: { [weak self] name, folder, content in
                self?.newNote(named: name, in: folder, initialContent: content, activateAfterCreation: false)
            }
        )
    }

    @discardableResult
    func saveAsync() async -> Bool {
        await persistenceCoordinator.saveAsync(host: makePersistenceHost())
    }

    func save() {
        persistenceCoordinator.save(host: makePersistenceHost())
    }

    /// Preserve a conflicted draft using the existing exclusive note writer.
    /// Never overwrite the external edit or discard/navigate away from the draft.
    @discardableResult
    func saveDraftCopy() -> URL? {
        persistenceCoordinator.saveDraftCopy(host: makePersistenceHost())
    }

    /// Appends a portable PDF page reference without replacing the target note.
    /// O_APPEND keeps this capture path additive even if another process writes the file.
    @discardableResult
    func appendPDFReference(
        pdf: URL,
        page: Int,
        commentary: String? = nil,
        selectedText: String? = nil,
        anchor: PDFSourceAnchor? = nil,
        to note: URL,
        mindMapNodeID: Int? = nil
    ) async -> Bool {
        guard !Task.isCancelled else { return false }
        guard let root,
              ["md", "markdown"].contains(note.pathExtension.lowercased()),
              WorkspaceFiles.contains(note, in: root),
              WorkspaceFiles.contains(pdf, in: root),
              let snippet = PDFPageReference.noteSnippet(
                for: pdf,
                page: page,
                root: root,
                commentary: commentary,
                selectedText: selectedText,
                anchor: anchor
              )
        else {
            message = AppLanguage.current.text("Could not add PDF page to note.")
            return false
        }

        var info = Darwin.stat()
        guard note.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            message = AppLanguage.current.text("The original file is no longer available.")
            return false
        }

        if selected?.standardizedFileURL == note.standardizedFileURL {
            return appendPDFReferenceToActiveNote(snippet, note: note, mindMapNodeID: mindMapNodeID)
        }

        // A structural node only belongs to the active Markdown editor.
        // Background captures into other notes remain simple additive appends.
        guard mindMapNodeID == nil else {
            message = AppLanguage.current.text("Link target not available in this directory.")
            return false
        }
        return await appendPDFReferenceToBackgroundNote(snippet, note: note, root: root)
    }

    private func appendPDFReferenceToActiveNote(
        _ snippet: String,
        note: URL,
        mindMapNodeID: Int?
    ) -> Bool {
        guard !loadingNote, requestedNote == nil else {
            message = AppLanguage.current.text("Opening note…")
            return false
        }

        if let mindMapNodeID {
            guard let updated = MindMapOutline.appendBlockToNodeBody(
                snippet, in: draft, nodeID: mindMapNodeID
            ) else {
                message = AppLanguage.current.text("Link target not available in this directory.")
                return false
            }
            draft = updated
        } else {
            draft += "\n\n\(snippet)\n"
        }
        save()
        guard !isDirty else { return false }
        // Content changed, but the filesystem tree did not. Avoid a full recursive
        // workspace rescan on the study-capture hot path.
        message = "\(AppLanguage.current.text("Added PDF page to note")): \(note.deletingPathExtension().lastPathComponent)"
        return true
    }

    private func appendPDFReferenceToBackgroundNote(
        _ snippet: String,
        note: URL,
        root: URL
    ) async -> Bool {
        do {
            // A note selected from the library may still be a dataless File Provider
            // placeholder. Hydrate it through the same bounded path used by note opening
            // before attempting the additive write.
            try await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(note)
            try Task.checkCancellation()
        } catch is CancellationError {
            return false
        } catch {
            let failure = AppLanguage.current.text("Could not add PDF page to note.")
            message = "\(failure) \(error.localizedDescription)"
            return false
        }

        guard self.root?.standardizedFileURL == root.standardizedFileURL,
              WorkspaceFiles.contains(note, in: root) else {
            message = AppLanguage.current.text("The original file is no longer available.")
            return false
        }
        // A background capture target may become the active editor while
        // File Provider hydration runs. Never bypass that editor's unsaved draft.
        guard selected?.standardizedFileURL != note.standardizedFileURL else {
            message = AppLanguage.current.text("Could not add PDF page to note.")
            return false
        }
        var hydratedInfo = Darwin.stat()
        guard note.path.withCString({ Darwin.lstat($0, &hydratedInfo) }) == 0,
              (hydratedInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            message = AppLanguage.current.text("The original file is no longer available.")
            return false
        }

        let descriptor = note.path.withCString { Darwin.open($0, O_RDWR | O_APPEND) }
        guard descriptor >= 0 else {
            message = AppLanguage.current.text("Could not add PDF page to note.")
            return false
        }

        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            let lineEnding = try Self.detectLineEnding(fileDescriptor: descriptor)
            let adaptedSnippet = snippet.replacingOccurrences(of: "\n", with: lineEnding)
            try handle.write(contentsOf: Data("\(lineEnding)\(lineEnding)\(adaptedSnippet)\(lineEnding)".utf8))
            try handle.close()
            NotificationCenter.default.post(name: .leafspanMacMarkdownDidSave, object: note.standardizedFileURL)
            // Appending to an existing note does not alter file-tree shape.
            message = "\(AppLanguage.current.text("Added PDF page to note")): \(note.deletingPathExtension().lastPathComponent)"
            return true
        } catch {
            try? handle.close()
            message = "\(AppLanguage.current.text("Could not add PDF page to note.")) \(error.localizedDescription)"
            return false
        }
    }

    private static func detectLineEnding(fileDescriptor descriptor: Int32) throws -> String {
        // Inspect a bounded prefix of the same file descriptor before the
        // additive write; a CRLF note must not gain bare LF on PDF capture.
        var prefix = [UInt8](repeating: 0, count: 8_192)
        let count = prefix.withUnsafeMutableBytes {
            Darwin.pread(descriptor, $0.baseAddress, $0.count, 0)
        }
        guard count >= 0 else { throw CocoaError(.fileReadUnknown) }
        guard let index = prefix[..<count].firstIndex(where: { $0 == 10 || $0 == 13 }) else {
            return "\n"
        }
        if prefix[index] == 13 {
            return index + 1 < count && prefix[index + 1] == 10 ? "\r\n" : "\r"
        }
        return "\n"
    }

    @discardableResult
    @MainActor
    func createNewWhiteboard(
        named baseName: String = "Whiteboard",
        in directory: URL? = nil
    ) async -> URL? {
        guard let root else { return nil }
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let targetDir = (directory ?? resolvedRoot).standardizedFileURL.resolvingSymlinksInPath()
        guard targetDir == resolvedRoot || WorkspaceFiles.contains(targetDir, in: resolvedRoot) else {
            message = AppLanguage.current.text("Invalid note path.")
            return nil
        }

        let fm = FileManager.default
        let trimmed = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = trimmed.isEmpty ? "Whiteboard" : trimmed
        var candidate = targetDir.appendingPathComponent(stem + ".leafnote", isDirectory: true)
        var suffix = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = targetDir.appendingPathComponent("\(stem) \(suffix).leafnote", isDirectory: true)
            suffix += 1
        }

        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let descriptor = LeafspanInkDocumentDescriptor(
            canvasMode: .infinite,
            paperPreset: .infinite,
            orientation: .landscape,
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(
                        canvasSize: LeafspanInkPaperPreset.infinite.canvasSize(orientation: .landscape)
                    )
                )
            ],
            layers: [
                LeafspanInkLayerDescriptor(
                    id: LeafspanInkLayerID(rawValue: "layer-page-1"),
                    pageID: pageID
                )
            ]
        )

        do {
            let store = LeafspanInkPackageStore(rootURL: candidate)
            try await store.createDocument(descriptor)
            let indexPatched = patchGlobalFileIndex { $0.adding([candidate]) }
            scheduleFilesystemMutationRefresh(parentFolders: [targetDir], globalIndexHandled: indexPatched)
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            openFile(candidate)
            return candidate
        } catch {
            message = error.localizedDescription
            return nil
        }
    }

    /// A PDF capture creates its note at the workspace root, independent of
    /// whichever nested Markdown note is currently selected. Naming and writing
    /// use the existing exclusive note writer; the PDF stays visible beside it.
    @discardableResult
    func createNoteFromPDFCapture(
        pdf: URL,
        page: Int,
        commentary: String?,
        selectedText: String?,
        anchor: PDFSourceAnchor?,
        customTitle: String? = nil,
        destinationFolder: URL? = nil,
        useReferenceStyle: Bool = false
    ) -> URL? {
        guard let root,
              WorkspaceFiles.contains(pdf, in: root) else {
            message = AppLanguage.current.text("Could not add PDF page to note.")
            return nil
        }
        let initialBody: String
        if useReferenceStyle,
           let destination = PDFCitationReferenceComposer.destination(
            for: pdf, page: page, root: root, anchor: anchor
           ) {
            initialBody = PDFCitationReferenceComposer.appendingReferenceCitation(
                quote: selectedText,
                commentary: commentary,
                destination: destination,
                page: page,
                to: ""
            )
        } else if let snippet = PDFPageReference.noteSnippet(
            for: pdf, page: page, root: root, commentary: commentary,
            selectedText: selectedText, anchor: anchor
        ) {
            initialBody = "\(snippet)\n"
        } else {
            message = AppLanguage.current.text("Could not add PDF page to note.")
            return nil
        }
        let targetFolder: URL = {
            if let destinationFolder, WorkspaceFiles.contains(destinationFolder, in: root) {
                return destinationFolder
            }
            return root
        }()
        let trimmedCustom = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawBaseName = trimmedCustom.isEmpty
            ? "\(pdf.deletingPathExtension().lastPathComponent) · p.\(page)"
            : trimmedCustom
        guard let filename = WorkspaceFiles.nextAvailableNoteName(
            basedOn: rawBaseName,
            in: targetFolder
        ) else {
            message = AppLanguage.current.text("Could not add PDF page to note.")
            return nil
        }
        return newNote(named: filename, in: targetFolder, initialContent: initialBody,
                       preservePDFPreview: true)
    }

    /// The sole writer for newly created workspace Markdown files. O_EXCL
    /// closes the check/write race; attachment writes are rolled back on failure.
    private func createNewMarkdownFile(
        at url: URL,
        initialContent: String,
        importedImages: [MindNodePackage.ImportedImage] = [],
        importedPDFs: [MindNodePackage.ImportedPDF] = []
    ) -> Bool {
        guard let root, WorkspaceFiles.contains(url, in: root) else {
            message = AppLanguage.current.text("Invalid note path.")
            return false
        }
        let folder = url.deletingLastPathComponent()
        let descriptor = url.path.withCString {
            Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o644))
        }
        guard descriptor >= 0 else {
            message = AppLanguage.current.text("Cannot create note. The filename may already exist.")
            return false
        }

        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var createdAttachments: [(url: URL, data: Data)] = []
        do {
            var content = initialContent
            for image in importedImages {
                guard content.contains(image.marker),
                      let relative = WorkspaceFiles.storeAttachment(
                          image.png, for: url, in: root, stem: image.stem, fileExtension: "png"
                      ) else { throw CocoaError(.fileWriteUnknown) }
                createdAttachments.append((
                    folder.appendingPathComponent(relative).standardizedFileURL, image.png
                ))
                content = content.replacingOccurrences(of: image.marker, with: relative)
            }
            for pdf in importedPDFs {
                guard content.contains(pdf.marker),
                      let relative = WorkspaceFiles.storeAttachment(
                          pdf.data, for: url, in: root, stem: pdf.stem, fileExtension: "pdf"
                      ) else { throw CocoaError(.fileWriteUnknown) }
                createdAttachments.append((
                    folder.appendingPathComponent(relative).standardizedFileURL, pdf.data
                ))
                content = content.replacingOccurrences(of: pdf.marker, with: relative)
            }
            try handle.write(contentsOf: Data(content.utf8))
            try handle.close()
            let indexPatched = patchGlobalFileIndex {
                $0.adding([url] + createdAttachments.map(\.url))
            }
            scheduleFilesystemMutationRefresh(parentFolders: [folder], globalIndexHandled: indexPatched)
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return true
        } catch {
            try? handle.close()
            for attachment in createdAttachments {
                if !WorkspaceFiles.isDataless(attachment.url),
                   !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: attachment.url),
                   (try? Data(contentsOf: attachment.url)) == attachment.data {
                    try? LeafspanCoordinatedFileIO.coordinatedRemove(at: attachment.url)
                }
            }
            try? LeafspanCoordinatedFileIO.coordinatedRemove(at: url)
            message = AppLanguage.current.text("Cannot create note") + ": " + error.localizedDescription
            return false
        }
    }

    /// Plain blank notes use beginAnonymousDraft. This path creates named,
    /// imported or structured Markdown files through the shared O_EXCL writer.
    @discardableResult
    func newNote(named name: String? = nil, in parentFolder: URL? = nil,
                 navigationDecision: UnsavedNoteDecision? = nil,
                 initialContent: String? = nil,
                 importedImages: [MindNodePackage.ImportedImage] = [],
                 importedPDFs: [MindNodePackage.ImportedPDF] = [],
                 preservePDFPreview: Bool = false,
                 activateAfterCreation: Bool = true) -> URL? {
        guard let root else {
            message = AppLanguage.current.text("Choose a notes folder before creating a note."); return nil
        }
        // An explicit folder action takes precedence over the currently open note.
        let folder = (parentFolder ?? selected?.deletingLastPathComponent() ?? root).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard (folder == root || WorkspaceFiles.contains(folder, in: root)),
              FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            message = AppLanguage.current.text("Choose a folder inside the selected directory."); return nil
        }
        if name == nil, initialContent == nil, importedImages.isEmpty, importedPDFs.isEmpty,
           activateAfterCreation {
            _ = beginAnonymousDraft(in: folder, navigationDecision: navigationDecision)
            return nil
        }
        let filename: String
        if let name {
            guard let normalized = WorkspaceFiles.safeNewNoteName(name) else {
                message = AppLanguage.current.text("Enter a simple note name without slashes."); return nil
            }
            filename = normalized
        } else {
            guard let available = WorkspaceFiles.nextUntitledName(in: folder) else {
                message = AppLanguage.current.text("No available filename for a new note."); return nil
            }
            filename = available
        }
        let url = folder.appendingPathComponent(filename)
        guard WorkspaceFiles.contains(url, in: root) else {
            message = AppLanguage.current.text("Invalid note path."); return nil
        }
        if activateAfterCreation {
            guard confirmLeavingNote(decision: navigationDecision) else { return nil }
        }

        let content = initialContent
            ?? (name == nil ? "" : "# " + url.deletingPathExtension().lastPathComponent + "\n\n")
        guard createNewMarkdownFile(
            at: url,
            initialContent: content,
            importedImages: importedImages,
            importedPDFs: importedPDFs
        ) else { return nil }
        if activateAfterCreation {
            loadNote(url, preservePDFPreview: preservePDFPreview)
        }
        return url

    }

    /// Structured imports keep their potentially large attachment transaction
    /// off MainActor. NotesModel still owns validation and publication.
    @discardableResult
    func newImportedNoteAsync(
        named name: String,
        in parentFolder: URL,
        initialContent: String,
        importedImages: [MindNodePackage.ImportedImage] = [],
        importedPDFs: [MindNodePackage.ImportedPDF] = []
    ) async -> URL? {
        guard let root else {
            message = AppLanguage.current.text("Choose a notes folder before creating a note.")
            return nil
        }

        let expectedRoot = root.standardizedFileURL
        let folder = parentFolder.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard (folder == expectedRoot || WorkspaceFiles.contains(folder, in: expectedRoot)),
              FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            message = AppLanguage.current.text("Choose a folder inside the selected directory.")
            return nil
        }
        guard let filename = WorkspaceFiles.safeNewNoteName(name) else {
            message = AppLanguage.current.text("Enter a simple note name without slashes.")
            return nil
        }
        let url = folder.appendingPathComponent(filename).standardizedFileURL
        guard WorkspaceFiles.contains(url, in: expectedRoot) else {
            message = AppLanguage.current.text("Invalid note path.")
            return nil
        }
        guard confirmLeavingNote() else { return nil }

        let outcome = await Task.detached(priority: .userInitiated) {
            Result {
                try WorkspaceImportedNoteWriter.write(
                    noteURL: url,
                    root: expectedRoot,
                    initialContent: initialContent,
                    importedImages: importedImages,
                    importedPDFs: importedPDFs
                )
            }
        }.value

        guard root.standardizedFileURL == expectedRoot else {
            // The import belongs to the workspace in which it started. Do not
            // publish old-workspace filesystem state into a newly-selected vault.
            return nil
        }

        switch outcome {
        case .success(let written):
            let indexPatched = patchGlobalFileIndex {
                $0.adding([written.noteURL] + written.attachmentURLs)
            }
            scheduleFilesystemMutationRefresh(
                parentFolders: [folder],
                globalIndexHandled: indexPatched
            )
            loadNote(written.noteURL)
            message = nil
            return written.noteURL

        case .failure(let error):
            if case WorkspaceImportedNoteWriter.Failure.destinationExists = error {
                message = AppLanguage.current.text(
                    "Cannot create note. The filename may already exist."
                )
            } else {
                message = AppLanguage.current.text("Cannot create note")
            }
            return nil
        }
    }

    /// Roll back a file created by this process only when it is still exactly
    /// the content we created. This is not a general delete path and never
    /// removes an existing/user-modified note.
    @discardableResult
    func rollbackNewNoteIfUnchanged(_ note: URL, expectedContent: String) -> Bool {
        guard let root,
              WorkspaceFiles.contains(note, in: root),
              ["md", "markdown"].contains(note.pathExtension.lowercased()) else { return false }
        var info = Darwin.stat()
        guard note.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              (info.st_flags & UInt32(SF_DATALESS)) == 0,
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: note),
              let current = try? String(contentsOf: note, encoding: .utf8),
              current == expectedContent else { return false }
        do {
            try LeafspanCoordinatedFileIO.coordinatedRemove(at: note)
            let indexPatched = patchGlobalFileIndex {
                $0.removing(.init(url: note))
            }
            scheduleFilesystemMutationRefresh(
                parentFolders: [note.deletingLastPathComponent()],
                globalIndexHandled: indexPatched
            )
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func newFolder(named enteredName: String, in parentFolder: URL? = nil) -> URL? {
        guard let root else {
            message = AppLanguage.current.text("Choose a notes folder before creating a folder.")
            return nil
        }

        let parent = (parentFolder ?? selected?.deletingLastPathComponent() ?? root).standardizedFileURL
        var parentInfo = Darwin.stat()
        guard (parent == root.standardizedFileURL || WorkspaceFiles.contains(parent, in: root)),
              parent.path.withCString({ Darwin.lstat($0, &parentInfo) }) == 0,
              (parentInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            message = AppLanguage.current.text("Choose a folder inside the selected directory.")
            return nil
        }

        let name = enteredName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.hasPrefix("."),
              !name.contains("/"), !name.contains("\\"), !name.contains(":"),
              !name.contains("\0") else {
            message = AppLanguage.current.text("Enter a folder name without slashes or special path characters.")
            return nil
        }

        let destination = parent.appendingPathComponent(name, isDirectory: true).standardizedFileURL
        guard WorkspaceFiles.contains(destination, in: root) else {
            message = AppLanguage.current.text("Invalid folder path.")
            return nil
        }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            message = AppLanguage.current.text("A file or folder with this name already exists.")
            return nil
        }

        do {
            try FileManager.default.createDirectory(
                at: destination,
                withIntermediateDirectories: false
            )
            scheduleFilesystemMutationRefresh(
                parentFolders: [parent],
                globalIndexHandled: true
            )
            message = nil
            return destination
        } catch {
            message = "\(AppLanguage.current.text("Cannot create folder")): \(error.localizedDescription)"
            return nil
        }
    }

    /// A directory scope is valid only for a real, non-package directory inside
    /// the selected workspace. The workspace root itself is always a valid scope.
    private func makeSearchHost() -> WorkspaceSearchCoordinator.Host {
        WorkspaceSearchCoordinator.Host(
            root: { [weak self] in self?.root },
            files: { [weak self] in self?.files ?? [] },
            selected: { [weak self] in self?.selected },
            draft: { [weak self] in self?.draft ?? "" },
            globalFileIndexReady: { [weak self] in self?.globalFileIndexReady ?? false },
            globalFileIndexRevision: { [weak self] in self?.globalFileIndexRevision ?? 0 },
            globalQuickOpenEntries: { [weak self] in self?.globalQuickOpenEntries ?? [] },
            ensureGlobalFileIndex: { [weak self] in await self?.ensureGlobalFileIndex() ?? false },
            libraryProvider: { [weak self] in self?.libraryProvider ?? EmbeddedPKSSearchProvider() }
        )
    }

    func isSearchableWorkspaceDirectory(_ candidate: URL) -> Bool {
        searchCoordinator.isSearchableWorkspaceDirectory(candidate, host: makeSearchHost())
    }

    func searchWorkspace(
        _ query: String,
        within directory: URL? = nil,
        onPartial: (@MainActor (WorkspaceSearch.Result) -> Void)? = nil
    ) async -> WorkspaceSearch.Result {
        await searchCoordinator.searchWorkspace(query, within: directory, onPartial: onPartial, host: makeSearchHost())
    }

    func search() {
        searchCoordinator.search(host: makeSearchHost())
    }

    private func requestMarkdownAnchor(
        _ fragment: String,
        note: URL,
        sectionID: Int? = nil
    ) {
        let clean = fragment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty || sectionID != nil else { return }
        markdownAnchorSequence &+= 1
        markdownAnchorRequest = MarkdownAnchorRequest(
            note: note.standardizedFileURL,
            fragment: clean,
            sectionID: sectionID,
            sequence: markdownAnchorSequence
        )
    }

    func requestMarkdownHeadingNavigation(_ heading: MarkdownOutlineHeading) {
        guard let selected else { return }
        requestMarkdownAnchor(
            heading.title,
            note: selected,
            sectionID: heading.sectionID
        )
    }

    func requestMarkdownLineNavigation(_ lineIndex: Int) {
        guard let selected else { return }
        let identity = documentIdentity
        let revision = draftRevision
        let cachedSection: Int?
        if let cached = cachedMarkdownSemanticSnapshot(
            expectedIdentity: identity,
            expectedRevision: revision
        ), cached.lineStartOffsets.indices.contains(lineIndex) {
            cachedSection = MarkdownOutline.previewSectionID(
                containingLineIndex: lineIndex,
                sectionStartLines: cached.rawPreviewSectionStartLines
            )
        } else {
            cachedSection = nil
        }
        guard let sectionID = cachedSection ?? MarkdownOutline.previewSectionID(
            containingLineIndex: lineIndex,
            in: body
        ) else { return }
        requestMarkdownAnchor("", note: selected, sectionID: sectionID)
    }

    func requestMarkdownAnchorIfNavigationStarted(_ fragment: String?, note: URL) {
        guard let fragment else { return }
        let target = note.standardizedFileURL
        guard selected?.standardizedFileURL == target
                || requestedNote?.standardizedFileURL == target
        else { return }
        requestMarkdownAnchor(fragment, note: target)
    }

    func relationshipLinkPresentations(
        for links: [MindMapLink],
        from sourceNote: URL
    ) async -> [RelationshipLinkPresentation]? {
        await relationshipCoordinator.relationshipLinkPresentations(
            for: links,
            from: sourceNote,
            host: makeRelationshipHost()
        )
    }

    @discardableResult
    func resolveLocalKnowledgeLinkURL(
        _ target: String,
        relativeTo linkSource: URL? = nil
    ) -> URL? {
        relationshipCoordinator.resolveLocalKnowledgeLinkURL(
            target,
            relativeTo: linkSource,
            host: makeRelationshipHost()
        )
    }

    func openKnowledgeLink(
        _ target: String,
        relativeTo linkSource: URL? = nil,
        onUnresolved: (() -> Void)? = nil,
        openResolved: ((_ resolved: URL, _ fragment: String?) -> Void)? = nil
    ) -> Bool {
        relationshipCoordinator.openKnowledgeLink(
            target,
            relativeTo: linkSource,
            onUnresolved: onUnresolved,
            openResolved: openResolved,
            host: makeRelationshipHost()
        )
    }

    static func leafnotePage(fromFragment rawFragment: String?) -> Int? {
        WorkspaceRelationshipCoordinator.leafnotePage(fromFragment: rawFragment)
    }

    /// Markdown preview and relationship panels use the same resolver, fallback
    /// index, Markdown heading navigation and PDF anchor handling.
    func openInternalLink(
        _ url: URL,
        relativeTo linkSource: URL? = nil,
        onUnresolved: (() -> Void)? = nil,
        openResolved: ((_ resolved: URL, _ fragment: String?) -> Void)? = nil
    ) -> Bool {
        guard url.scheme == nil || url.isFileURL else { return false }
        return openKnowledgeLink(
            url.relativeString,
            relativeTo: linkSource,
            onUnresolved: onUnresolved,
            openResolved: openResolved
        )
    }

    /// Only owned regular files and real directories inside the active vault
    /// may be renamed or moved to Finder Trash.
    func canManage(_ item: URL) -> Bool {
        guard let root, WorkspaceFiles.contains(item, in: root) else { return false }
        var info = Darwin.stat()
        guard item.path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return false }
        return [mode_t(S_IFREG), mode_t(S_IFDIR)].contains(info.st_mode & mode_t(S_IFMT))
    }

    private func isInside(_ url: URL?, item: URL) -> Bool {
        guard let url else { return false }
        let lhs = url.standardizedFileURL.path
        let rhs = item.standardizedFileURL.path
        return lhs == rhs || lhs.hasPrefix(rhs + "/")
    }

    /// Returns the actual macOS Trash destination, which can be restored by
    /// Finder. Never call removeItem for user-owned documents.
    @discardableResult
    func moveToTrash(_ item: URL, navigationDecision: UnsavedNoteDecision? = nil) -> URL? {
        guard fileOperationInProgress == nil else {
            message = AppLanguage.current.text("Another file operation is still in progress.")
            return nil
        }
        let target = item.standardizedFileURL
        guard canManage(target) else {
            message = AppLanguage.current.text("Only existing files inside the notes folder can be moved to Trash.")
            return nil
        }
        var targetInfo = Darwin.stat()
        guard target.path.withCString({ Darwin.lstat($0, &targetInfo) }) == 0 else {
            message = AppLanguage.current.text("The original file is no longer available.")
            return nil
        }
        let targetIsDirectory = (targetInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
        let affectsCurrent = isInside(selected, item: target)
            || isInside(previewPDF, item: target)
            || isInside(previewImage, item: target)
            || isInside(previewLeafnote, item: target)
        if affectsCurrent && !confirmLeavingNote(decision: navigationDecision) { return nil }

        let indexContainedTarget = targetIsDirectory
            || globalFileIndexSnapshot?.contains(target) == true
        do {
            var destination: NSURL?
            try FileManager.default.trashItem(at: target, resultingItemURL: &destination)
            if affectsCurrent || isInside(requestedNote, item: target) {
                clearActiveSurfaceForRemovedNote()
            }
            let indexPatched = applyPathRemoval(.init(url: target))
            LeafspanWorkspaceSearchCache.shared.invalidate(path: target.standardizedFileURL.path)
            if targetIsDirectory { discardLoadedSubtree(target) }
            scheduleFilesystemMutationRefresh(
                parentFolders: [target.deletingLastPathComponent()],
                globalIndexHandled: indexPatched && indexContainedTarget
            )
            message = nil
            return destination as URL?
        } catch {
            message = "\(AppLanguage.current.text("Could not move to Trash")): \(error.localizedDescription)"
            return nil
        }
    }

    private struct RelocationSurfaceSnapshot {
        let selected, pdf, image, leafnote, requested: URL?
        let draftRevision: UInt64
        let affected: Bool
    }

    private struct PreparedRelocationLinks {
        let own: WorkspaceLinkRelocation.Prepared?
        let related: WorkspaceLinkRelocation.RelatedPlan
    }

    private struct ValidatedCopyRequest {
        let target, folder, destination, root: URL
        let targetIsDirectory: Bool
    }

    /// Rename in-place without changing the original file type or moving it
    /// outside the selected workspace. For folders, rebase an open descendant.
    @discardableResult
    func renameItem(_ item: URL, to enteredName: String,
                    navigationDecision: UnsavedNoteDecision? = nil) async -> URL? {
        let target = item.standardizedFileURL
        guard canManage(target) else {
            message = AppLanguage.current.text("Only existing files inside the notes folder can be renamed.")
            return nil
        }
        let stem = enteredName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty, stem != ".", stem != "..", !stem.hasPrefix("."),
              !stem.contains("/"), !stem.contains("\\"), !stem.contains(":"),
              !stem.contains("\0") else {
            message = AppLanguage.current.text("Enter a filename without slashes or special path characters.")
            return nil
        }
        let isOpaquePackage = WorkspaceFiles.isOpaqueDocumentPackage(target)
        let isFolder = !isOpaquePackage && ((try? target.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true)
        let suffix = isFolder || target.pathExtension.isEmpty ? "" : "." + target.pathExtension
        let bareName = !suffix.isEmpty && stem.lowercased().hasSuffix(suffix.lowercased())
            ? String(stem.dropLast(suffix.count)) : stem
        guard !bareName.isEmpty else { message = AppLanguage.current.text("Enter a valid filename."); return nil }
        let destination = target.deletingLastPathComponent()
            .appendingPathComponent(bareName + suffix).standardizedFileURL
        guard let root, WorkspaceFiles.contains(destination, in: root) else {
            message = AppLanguage.current.text("The new name is outside the notes folder."); return nil
        }
        if destination == target { return target }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            message = AppLanguage.current.text("A file or folder with this name already exists."); return nil
        }
        return await relocateItem(
            from: target,
            to: destination,
            isDirectory: isFolder,
            root: root,
            parentFolders: [target.deletingLastPathComponent()],
            failureKey: "Could not rename file",
            navigationDecision: navigationDecision
        )
    }

    @discardableResult
    func copyItem(_ item: URL, to directory: URL) async -> URL? {
        guard let request = validateCopyRequest(item: item, to: directory) else { return nil }
        let target = request.target
        let folder = request.folder
        let destination = request.destination
        let targetIsDirectory = request.targetIsDirectory
        let root = request.root

        let selectedInsideCopy = isInside(selected, item: target)
        if selectedInsideCopy && isDirty {
            guard await saveAsync(), !isDirty else { return nil }
        }
        guard fileOperationInProgress == nil else {
            message = AppLanguage.current.text("Another file operation is still in progress.")
            return nil
        }
        fileOperationInProgress = target
        defer {
            if fileOperationInProgress?.standardizedFileURL == target {
                fileOperationInProgress = nil
            }
        }

        if !targetIsDirectory {
            guard await hydrateCopySourceIfNeeded(target, root: root) else { return nil }
        }

        let selectedBeforeCopy = selected
        let draftRevisionBeforeCopy = draftRevision
        let isMarkdown = ["md", "markdown"].contains(target.pathExtension.lowercased())
        guard let repair = await prepareCopyLinkRepair(
            from: target,
            to: destination,
            isDirectory: targetIsDirectory,
            isMarkdown: isMarkdown,
            root: root
        ) else { return nil }

        guard selected == selectedBeforeCopy,
              (!selectedInsideCopy || draftRevision == draftRevisionBeforeCopy),
              repair.direct.map({ WorkspaceLinkRelocation.sourceIsCurrent($0, at: target) }) ?? true,
              repair.folder.map(WorkspaceLinkRelocation.relatedSourcesAreCurrent) ?? true else {
            message = AppLanguage.current.text("The file changed while preparing the file operation. Try again.")
            return nil
        }

        let copyError = await Task.detached(priority: .userInitiated) { () -> String? in
            do {
                try FileManager.default.copyItem(at: target, to: destination)
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
        if let copyError {
            message = "\(AppLanguage.current.text("Could not copy item")): \(copyError)"
            return nil
        }

        finalizeCopyOutcome(
            from: target,
            to: destination,
            folder: folder,
            directRepair: repair.direct,
            folderRepair: repair.folder
        )
        return destination
    }

    @discardableResult
    func moveItem(_ item: URL, to directory: URL,
                  navigationDecision: UnsavedNoteDecision? = nil) async -> URL? {
        let target = item.standardizedFileURL
        let folder = directory.standardizedFileURL
        guard canManage(target), let root,
              (folder == root.standardizedFileURL || WorkspaceFiles.contains(folder, in: root)) else {
            message = AppLanguage.current.text("Choose a destination inside the notes folder."); return nil
        }
        var info = Darwin.stat()
        guard folder.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            message = AppLanguage.current.text("Choose an existing destination folder."); return nil
        }
        var targetInfo = Darwin.stat()
        guard target.path.withCString({ Darwin.lstat($0, &targetInfo) }) == 0 else {
            message = AppLanguage.current.text("The original item is no longer available."); return nil
        }
        let targetIsDirectory = (targetInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
        if targetIsDirectory && (folder == target || folder.path.hasPrefix(target.path + "/")) {
            message = AppLanguage.current.text("A folder cannot be moved inside itself."); return nil
        }

        let destination = folder.appendingPathComponent(target.lastPathComponent).standardizedFileURL
        if destination == target { return target }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            message = AppLanguage.current.text("The destination already contains an item with this name."); return nil
        }
        return await relocateItem(
            from: target,
            to: destination,
            isDirectory: targetIsDirectory,
            root: root,
            parentFolders: [target.deletingLastPathComponent(), folder],
            failureKey: "Could not move item",
            navigationDecision: navigationDecision
        )
    }

    private func relocateItem(
        from target: URL,
        to destination: URL,
        isDirectory: Bool,
        root: URL,
        parentFolders: [URL],
        failureKey: String,
        navigationDecision: UnsavedNoteDecision?
    ) async -> URL? {
        let snapshot = captureRelocationSurfaceSnapshot(for: target)
        if snapshot.affected && !confirmLeavingNote(decision: navigationDecision) { return nil }
        if !snapshot.affected && isDirty {
            guard await saveAsync(), !isDirty else { return nil }
        }
        guard fileOperationInProgress == nil else {
            message = AppLanguage.current.text("Another file operation is still in progress.")
            return nil
        }
        fileOperationInProgress = target
        defer {
            if fileOperationInProgress?.standardizedFileURL == target {
                fileOperationInProgress = nil
            }
        }
        guard let plans = await prepareRelocationLinks(
            from: target,
            to: destination,
            isDirectory: isDirectory,
            root: root
        ) else { return nil }

        let selectedRelatedEdit = snapshot.selected.flatMap { selected in
            plans.related.edits.first {
                $0.source.standardizedFileURL == selected.standardizedFileURL
            }
        }
        guard verifyRelocationStateUnchanged(
            target: target,
            snapshot: snapshot,
            plans: plans,
            selectedRelatedEdit: selectedRelatedEdit
        ) else { return nil }

        do {
            try LeafspanCoordinatedFileIO.coordinatedMove(from: target, to: destination)
            finalizeRelocation(
                from: target,
                to: destination,
                isDirectory: isDirectory,
                parentFolders: parentFolders,
                snapshot: snapshot,
                plans: plans,
                selectedRelatedEdit: selectedRelatedEdit
            )
            return destination
        } catch {
            message = "\(AppLanguage.current.text(failureKey)): \(error.localizedDescription)"
            return nil
        }
    }

    private func captureRelocationSurfaceSnapshot(for target: URL) -> RelocationSurfaceSnapshot {
        let affected = isInside(selected, item: target)
            || isInside(previewPDF, item: target)
            || isInside(previewImage, item: target)
            || isInside(previewLeafnote, item: target)
            || isInside(requestedNote, item: target)
        return RelocationSurfaceSnapshot(
            selected: selected, pdf: previewPDF, image: previewImage,
            leafnote: previewLeafnote, requested: requestedNote,
            draftRevision: draftRevision, affected: affected
        )
    }

    private func prepareRelocationLinks(
        from target: URL,
        to destination: URL,
        isDirectory: Bool,
        root: URL
    ) async -> PreparedRelocationLinks? {
        invalidateGlobalFileIndex()
        guard await ensureGlobalFileIndex(), self.root == root else {
            message = AppLanguage.current.text("The file changed while preparing the path change. Try again.")
            return nil
        }
        guard let fileIndex = globalFileIndexSnapshot else {
            message = AppLanguage.current.text("The file index is not ready. Try again.")
            return nil
        }
        let ownLinkRepair: WorkspaceLinkRelocation.Prepared?
        do {
            ownLinkRepair = isDirectory ? nil
                : try await WorkspaceLinkRelocation.prepare(
                    from: target,
                    to: destination,
                    root: root,
                    fileIndex: fileIndex
                )
        } catch {
            message = "\(AppLanguage.current.text("Could not prepare path change")): \(error.localizedDescription)"
            return nil
        }
        let relatedLinkRepair: WorkspaceLinkRelocation.RelatedPlan
        do {
            relatedLinkRepair = try await WorkspaceLinkRelocation.prepareRelatedSources(
                from: target,
                to: destination,
                movingIsDirectory: isDirectory,
                root: root,
                fileIndex: fileIndex
            )
        } catch {
            message = "\(AppLanguage.current.text("Could not prepare path change")): \(error.localizedDescription)"
            return nil
        }
        return PreparedRelocationLinks(own: ownLinkRepair, related: relatedLinkRepair)
    }

    private func verifyRelocationStateUnchanged(
        target: URL,
        snapshot: RelocationSurfaceSnapshot,
        plans: PreparedRelocationLinks,
        selectedRelatedEdit: WorkspaceLinkRelocation.RelatedEdit?
    ) -> Bool {
        let surfacesUnchanged = selected == snapshot.selected
            && previewPDF == snapshot.pdf
            && previewImage == snapshot.image
            && previewLeafnote == snapshot.leafnote
            && requestedNote == snapshot.requested
        let draftUnchanged = (!snapshot.affected || draftRevision == snapshot.draftRevision)
            && (selectedRelatedEdit == nil || (!isDirty && draftRevision == snapshot.draftRevision))
        let sourcesCurrent = (plans.own.map({ WorkspaceLinkRelocation.sourceIsCurrent($0, at: target) }) ?? true)
            && WorkspaceLinkRelocation.relatedSourcesAreCurrent(plans.related)
        guard surfacesUnchanged, draftUnchanged, sourcesCurrent else {
            message = selectedRelatedEdit != nil && isDirty
                ? AppLanguage.current.text("Save or resolve the current note before changing this path because one of its links must be updated.")
                : AppLanguage.current.text("The file changed while preparing the path change. Try again.")
            return false
        }
        return true
    }

    private func finalizeRelocation(
        from target: URL,
        to destination: URL,
        isDirectory: Bool,
        parentFolders: [URL],
        snapshot: RelocationSurfaceSnapshot,
        plans: PreparedRelocationLinks,
        selectedRelatedEdit: WorkspaceLinkRelocation.RelatedEdit?
    ) {
        let repaired = plans.own.map { WorkspaceLinkRelocation.apply($0, to: destination) }
        let relatedRepaired = WorkspaceLinkRelocation.apply(plans.related)
        if relatedRepaired, !snapshot.affected, let edit = selectedRelatedEdit,
           selected?.standardizedFileURL == edit.source.standardizedFileURL,
           draft == edit.original, baseline == edit.original {
            persistenceCoordinator.cancelAutoSave()
            baseline = edit.updated
            draft = edit.updated
            persistenceCoordinator.cancelAutoSave()
            if autoSavePending { autoSavePending = false }
            savedFileStamp = WorkspaceFiles.fileStamp(edit.destination)
        }
        rebaseRelocatedSurfaces(snapshot: snapshot, from: target, to: destination)
        LeafspanWorkspaceSearchCache.shared.invalidate(path: target.standardizedFileURL.path)
        LeafspanWorkspaceSearchCache.shared.invalidate(path: destination.standardizedFileURL.path)
        let indexPatched = applyPathMutation(.init(oldURL: target, newURL: destination))
        if isDirectory {
            // Rebuild the lazy tree conservatively, while preserving the complete
            // flat-file snapshot when the exact path rebase already updated it.
            refresh(preserveGlobalFileIndex: indexPatched)
        } else {
            scheduleFilesystemMutationRefresh(
                parentFolders: parentFolders,
                globalIndexHandled: indexPatched
            )
        }
        updateRelocationStatusMessage(
            ownRepaired: repaired,
            relatedRepaired: relatedRepaired,
            plans: plans
        )
    }

    private func rebaseRelocatedSurfaces(
        snapshot: RelocationSurfaceSnapshot,
        from target: URL,
        to destination: URL
    ) {
        func rebased(_ url: URL?) -> URL? {
            guard let url, isInside(url, item: target) else { return nil }
            let lhs = url.standardizedFileURL.path
            let rhs = target.standardizedFileURL.path
            if lhs == rhs { return destination }
            return destination.appendingPathComponent(String(lhs.dropFirst(rhs.count + 1)))
        }

        if let newSelected = rebased(snapshot.selected) ?? rebased(snapshot.requested) {
            loadNote(newSelected)
        } else if let newPDF = rebased(snapshot.pdf) {
            previewPDF = newPDF
        } else if let newImage = rebased(snapshot.image) {
            previewImage = newImage
        } else if let newLeafnote = rebased(snapshot.leafnote) {
            previewLeafnote = newLeafnote
        }
    }

    private func updateRelocationStatusMessage(
        ownRepaired: Bool?,
        relatedRepaired: Bool,
        plans: PreparedRelocationLinks
    ) {
        let skippedLinkSources = plans.related.skippedCloudFiles + plans.related.skippedUnavailableFiles
        if ownRepaired == false || !relatedRepaired || plans.related.skippedAmbiguousLinks > 0 {
            message = AppLanguage.current.text("Path changed, but some related links could not be preserved. Review affected notes.")
        } else if skippedLinkSources > 0 {
            message = "\(AppLanguage.current.text("Path changed. Some cloud-only or unavailable notes were not checked for links.")) (\(skippedLinkSources))"
        } else if plans.own?.hasChanges == true || !plans.related.edits.isEmpty {
            message = AppLanguage.current.text("Path changed and related links were updated.")
        } else {
            message = nil
        }
    }

    private func validateCopyRequest(item: URL, to directory: URL) -> ValidatedCopyRequest? {
        let target = item.standardizedFileURL
        let folder = directory.standardizedFileURL
        guard canManage(target), let root,
              (folder == root.standardizedFileURL || WorkspaceFiles.contains(folder, in: root)) else {
            message = AppLanguage.current.text("Choose a destination inside the notes folder.")
            return nil
        }
        var info = Darwin.stat()
        guard folder.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            message = AppLanguage.current.text("Choose an existing destination folder.")
            return nil
        }
        var targetInfo = Darwin.stat()
        guard target.path.withCString({ Darwin.lstat($0, &targetInfo) }) == 0 else {
            message = AppLanguage.current.text("The original item is no longer available.")
            return nil
        }
        let targetIsDirectory = (targetInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
        if targetIsDirectory && (folder == target || folder.path.hasPrefix(target.path + "/")) {
            message = AppLanguage.current.text("A folder cannot be copied inside itself.")
            return nil
        }
        let destination = folder.appendingPathComponent(target.lastPathComponent).standardizedFileURL
        guard destination != target, !FileManager.default.fileExists(atPath: destination.path) else {
            message = AppLanguage.current.text("The destination already contains an item with this name.")
            return nil
        }
        return ValidatedCopyRequest(target: target, folder: folder, destination: destination, root: root, targetIsDirectory: targetIsDirectory)
    }

    private func hydrateCopySourceIfNeeded(_ target: URL, root: URL) async -> Bool {
        guard !Task.isCancelled else { return false }
        do {
            // A single iCloud file may be a dataless placeholder. Materialize
            // the selected source before FileManager copies its contents.
            try await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(target)
            try Task.checkCancellation()
        } catch is CancellationError {
            return false
        } catch {
            let failure = AppLanguage.current.text("Could not copy item")
            message = "\(failure): \(error.localizedDescription)"
            return false
        }

        guard self.root?.standardizedFileURL == root.standardizedFileURL,
              WorkspaceFiles.contains(target, in: root) else {
            message = AppLanguage.current.text("The original item is no longer available.")
            return false
        }
        var hydratedTargetInfo = Darwin.stat()
        guard target.path.withCString({ Darwin.lstat($0, &hydratedTargetInfo) }) == 0,
              (hydratedTargetInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            message = AppLanguage.current.text("The original item is no longer available.")
            return false
        }
        return true
    }

    private func prepareCopyLinkRepair(
        from target: URL,
        to destination: URL,
        isDirectory: Bool,
        isMarkdown: Bool,
        root: URL
    ) async -> (direct: WorkspaceLinkRelocation.Prepared?, folder: WorkspaceLinkRelocation.RelatedPlan?)? {
        guard isDirectory || isMarkdown else { return (nil, nil) }
        invalidateGlobalFileIndex()
        guard await ensureGlobalFileIndex(), self.root == root else {
            message = AppLanguage.current.text("The file changed while preparing the file operation. Try again.")
            return nil
        }
        guard let fileIndex = globalFileIndexSnapshot else {
            message = AppLanguage.current.text("The file index is not ready. Try again.")
            return nil
        }
        if isDirectory {
            do {
                let folderRepair = try await WorkspaceLinkRelocation.prepareCopiedSources(
                    from: target,
                    to: destination,
                    root: root,
                    fileIndex: fileIndex
                )
                return (nil, folderRepair)
            } catch {
                message = "\(AppLanguage.current.text("Could not prepare file operation")): \(error.localizedDescription)"
                return nil
            }
        }
        do {
            let directRepair = try await WorkspaceLinkRelocation.prepare(
                from: target,
                to: destination,
                root: root,
                fileIndex: fileIndex
            )
            return (directRepair, nil)
        } catch {
            message = "\(AppLanguage.current.text("Could not prepare file operation")): \(error.localizedDescription)"
            return nil
        }
    }

    private func finalizeCopyOutcome(
        from target: URL,
        to destination: URL,
        folder: URL,
        directRepair: WorkspaceLinkRelocation.Prepared?,
        folderRepair: WorkspaceLinkRelocation.RelatedPlan?
    ) {
        let directRepaired = directRepair.map { WorkspaceLinkRelocation.apply($0, to: destination) }
        let folderRepaired = folderRepair.map(WorkspaceLinkRelocation.apply)
        let indexPatched = patchGlobalFileIndex {
            $0.copyingSubtree(from: target, to: destination)
        }
        scheduleFilesystemMutationRefresh(
            parentFolders: [folder],
            globalIndexHandled: indexPatched
        )

        let skippedLinkSources = (folderRepair?.skippedCloudFiles ?? 0)
            + (folderRepair?.skippedUnavailableFiles ?? 0)
        if directRepaired == false || folderRepaired == false {
            message = AppLanguage.current.text("Copied, but some links could not be preserved. Review the copy.")
        } else if skippedLinkSources > 0 {
            message = "\(AppLanguage.current.text("Copied. Some cloud-only or unavailable notes were not checked for relative links.")) (\(skippedLinkSources))"
        } else if directRepair != nil || !(folderRepair?.edits.isEmpty ?? true) {
            message = AppLanguage.current.text("Copied and related links were updated.")
        } else {
            message = nil
        }
    }

    func revealInFinder(_ file: URL) {
        guard file.isFileURL, FileManager.default.fileExists(atPath: file.path) else {
            message = AppLanguage.current.text("The original file is not available locally.")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }

    func openInDefaultApp(_ file: URL) {
        guard file.isFileURL, FileManager.default.fileExists(atPath: file.path) else {
            message = AppLanguage.current.text("The original file is not available locally.")
            return
        }
        if NSWorkspace.shared.open(file) {
            message = "\(AppLanguage.current.text("Opened with default app")): \(file.lastPathComponent)"
        } else {
            message = "\(AppLanguage.current.text("No application could open")) \(file.lastPathComponent)."
        }
    }

    func openSourceLink(_ url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        NSWorkspace.shared.open(url)
    }

    private func makeImageImporterHost() -> WorkspaceImageImporter.Host {
        WorkspaceImageImporter.Host(
            root: { [weak self] in self?.root },
            selected: { [weak self] in self?.selected },
            registerAddedAttachment: { [weak self] addedURL, parentFolders in
                guard let self else { return }
                let indexPatched = self.patchGlobalFileIndex { $0.adding([addedURL]) }
                self.scheduleFilesystemMutationRefresh(
                    parentFolders: parentFolders,
                    globalIndexHandled: indexPatched
                )
            }
        )
    }

    func importClipboardImageAsync(for targetNote: URL? = nil) async -> String? {
        await imageImporter.importClipboardImageAsync(for: targetNote, host: makeImageImporterHost())
    }

    func importImageAsync(from sourceURL: URL) async -> String? {
        await imageImporter.importImageAsync(from: sourceURL, host: makeImageImporterHost())
    }

    func importClipboardImage() -> String? {
        imageImporter.importClipboardImage(host: makeImageImporterHost())
    }

    func importImage(from sourceURL: URL) -> String? {
        imageImporter.importImage(from: sourceURL, host: makeImageImporterHost())
    }

    func copySource(_ value: String) {
        NSPasteboard.general.clearContents()
        if !NSPasteboard.general.setString(value, forType: .string) {
            message = AppLanguage.current.text("Unable to copy source location.")
        }
    }

    func openResult(_ hit: SearchHit, query overrideQuery: String? = nil) {
        cancelPendingLibraryWorkspaceOpen()
        let resolvedQuery = (overrideQuery ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        if let file = hit.localFileURL {
            if let root, WorkspaceFiles.contains(file, in: root) {
                openWorkspaceSearchResult(file, hit: hit, query: resolvedQuery)
            } else {
                openLibrarySearchResult(file, source: hit, query: resolvedQuery)
            }
            return
        }
        if let webURL = hit.webURL {
            cancelPendingLibraryWorkspaceOpen()
            NSWorkspace.shared.open(webURL)
            return
        }
        cancelPendingLibraryWorkspaceOpen()
        message = AppLanguage.current.resolved == .simplifiedChinese
            ? "该搜索结果没有可离线访问的本地文件"
            : "This search result has no local file available offline."
    }

    private func openWorkspaceSearchResult(_ file: URL, hit: SearchHit, query resolvedQuery: String) {
        guard ["md", "markdown"].contains(file.pathExtension.lowercased()) else {
            openFile(file)
            return
        }
        let target = file.standardizedFileURL
        if selected?.standardizedFileURL != target || requestedNote != nil {
            openFile(file)
            if requestedNote?.standardizedFileURL == target {
                pendingMatch = hit
                pendingMatchQuery = resolvedQuery
                return
            }
            guard selected?.standardizedFileURL == target && requestedNote == nil else { return }
        }
        activateSearchMatch(hit, query: resolvedQuery)
    }

    private func activateSearchMatch(_ hit: SearchHit, query rawQuery: String) {
        activeMatch = hit
        matchedQuery = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        matchJumpSequence &+= 1
    }
}
