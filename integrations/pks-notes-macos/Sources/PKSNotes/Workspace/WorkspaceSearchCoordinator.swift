import Foundation
import Darwin
import LeafspanShared

/// Owns macOS workspace & library search orchestration (`ARCH-03` / `IDX-01` seam).
///
/// Writes search results directly into `WorkspaceSearchPresentationState` so
/// search updates never invalidate root `NotesModel.objectWillChange`.
@MainActor
final class WorkspaceSearchCoordinator {
    struct Host {
        let root: () -> URL?
        let files: () -> [NoteItem]
        let selected: () -> URL?
        let draft: () -> String
        let globalFileIndexReady: () -> Bool
        let globalFileIndexRevision: () -> UInt64
        let globalQuickOpenEntries: () -> [NoteTreePresentation.QuickOpenEntry]
        let ensureGlobalFileIndex: () async -> Bool
        let libraryProvider: () -> any LibrarySearchProviding
    }

    private let presentation: WorkspaceSearchPresentationState
    private var searchTask: Task<Void, Never>?

    init(presentation: WorkspaceSearchPresentationState) {
        self.presentation = presentation
    }

    func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
    }

    /// Returns whether `candidate` is a real directory strictly contained within
    /// the selected workspace. The workspace root itself is always a valid scope.
    func isSearchableWorkspaceDirectory(_ candidate: URL, host: Host) -> Bool {
        guard let workspaceRoot = host.root() else { return false }
        let directory = candidate.standardizedFileURL
        let rootURL = workspaceRoot.standardizedFileURL
        if directory == rootURL { return true }

        let rootPath = rootURL.path
        let canonicalRootPath = rootURL.resolvingSymlinksInPath().path
        guard WorkspaceFiles.fileStampIfContained(
            directory, inRootPath: rootPath, canonicalRootPath: canonicalRootPath
        ) != nil, !WorkspaceFiles.isOpaqueDocumentPackage(directory) else { return false }
        var info = Darwin.stat()
        return directory.path.withCString({ Darwin.lstat($0, &info) }) == 0
            && (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
    }

    /// Search the active workspace with the existing bounded Markdown body reader.
    /// Quick Open remains the file inventory; a folder scope filters that same
    /// projection and uses the folder as the containment root—never a second index.
    func searchWorkspace(
        _ query: String,
        within directory: URL? = nil,
        onPartial: (@MainActor (WorkspaceSearch.Result) -> Void)? = nil,
        host: Host
    ) async -> WorkspaceSearch.Result {
        guard let workspaceRoot = host.root() else { return WorkspaceSearch.Result() }
        let searchRoot = directory?.standardizedFileURL ?? workspaceRoot
        if let directory, !isSearchableWorkspaceDirectory(directory, host: host) {
            return WorkspaceSearch.Result()
        }
        let searchRootPath = searchRoot.standardizedFileURL.path
        let searchPrefix = searchRootPath.hasSuffix("/") ? searchRootPath : searchRootPath + "/"
        let isNestedScope = !LeafspanWorkspacePathUtilities.isSamePath(searchRoot, workspaceRoot)

        if !host.globalFileIndexReady() {
            let loadedFiles = host.files()
            let currentNote = host.selected()
            let partialEntries = await Task.detached(priority: .userInitiated) {
                let entries = NoteTreePresentation.quickOpenEntries(
                    loadedFiles,
                    prioritizedFiles: currentNote.map { [$0] } ?? []
                )
                return isNestedScope
                    ? entries.filter { $0.item.url.standardizedFileURL.path.hasPrefix(searchPrefix) }
                    : entries
            }.value
            guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(host.root(), workspaceRoot) else {
                return WorkspaceSearch.Result()
            }

            if !partialEntries.isEmpty {
                let partialTask = Task.detached(priority: .userInitiated) {
                    WorkspaceSearch.search(
                        entries: partialEntries,
                        root: searchRoot,
                        query: query,
                        searchBodies: false,
                        limits: .init(files: 0, bytesPerFile: 0, totalBytes: 0, results: 20)
                    )
                }
                let partial = await withTaskCancellationHandler(operation: {
                    await partialTask.value
                }, onCancel: {
                    partialTask.cancel()
                })
                guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(host.root(), workspaceRoot) else {
                    return WorkspaceSearch.Result()
                }
                if !partial.hits.isEmpty {
                    onPartial?(partial)
                }
            }
        }

        return await localWorkspaceSearch(
            query, workspaceRoot: workspaceRoot, searchRoot: searchRoot,
            searchPrefix: searchPrefix, isNestedScope: isNestedScope, searchBodies: true,
            host: host
        )
    }

    private func localWorkspaceSearch(
        _ query: String, workspaceRoot: URL, searchRoot: URL,
        searchPrefix: String, isNestedScope: Bool, searchBodies: Bool,
        host: Host
    ) async -> WorkspaceSearch.Result {
        var latestResult: WorkspaceSearch.Result?
        for _ in 0..<3 {
            guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(host.root(), workspaceRoot) else {
                return WorkspaceSearch.Result()
            }
            guard await host.ensureGlobalFileIndex() else {
                if Task.isCancelled || !LeafspanWorkspacePathUtilities.isSamePath(host.root(), workspaceRoot) {
                    return WorkspaceSearch.Result()
                }
                continue
            }
            guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(host.root(), workspaceRoot) else {
                return WorkspaceSearch.Result()
            }
            let snapshotRevision = host.globalFileIndexRevision()
            // Reuse the complete-vault Quick Open projection; do not create another index.
            let allEntries = host.globalQuickOpenEntries()
            let scopedEntries = isNestedScope
                ? allEntries.filter {
                    $0.item.url.standardizedFileURL.path.hasPrefix(searchPrefix)
                }
                : allEntries
            let ignoreRules = GlobalSearchPreferences.combinedIgnoreRules(forWorkspaceRoot: workspaceRoot)
            let rootPath = workspaceRoot.standardizedFileURL.path
            let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            let entries = ignoreRules.rules.isEmpty
                ? scopedEntries
                : scopedEntries.filter { entry in
                    let path = entry.item.url.standardizedFileURL.path
                    guard path.hasPrefix(rootPrefix) else { return true }
                    let relative = String(path.dropFirst(rootPrefix.count))
                    return !ignoreRules.isIgnored(relativePath: relative, isDirectory: entry.item.isFolder)
                }
            let currentNote = host.selected()
            let currentDraft = host.draft()
            let localTask = Task.detached(priority: .userInitiated) {
                WorkspaceSearch.search(
                    entries: entries, root: searchRoot, query: query,
                    draftURL: currentNote, draft: currentDraft,
                    searchBodies: searchBodies
                )
            }
            let result = await withTaskCancellationHandler(operation: {
                await localTask.value
            }, onCancel: {
                localTask.cancel()
            })
            guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(host.root(), workspaceRoot) else {
                return WorkspaceSearch.Result()
            }
            latestResult = result
            if host.globalFileIndexRevision() == snapshotRevision {
                return result
            }
            // Retry to join the newest snapshot after a concurrent local patch or
            // external iCloud/FSEvents invalidation. If continuous external churn
            // keeps bumping the revision across all attempts, return the most recent
            // valid snapshot result rather than falsely reporting zero matches.
        }
        return latestResult ?? WorkspaceSearch.Result()
    }

    func search(host: Host) {
        // The local workspace remains searchable without the optional related-knowledge service.
        cancelSearch()
        let text = presentation.query.trimmingCharacters(in: .whitespacesAndNewlines)
        presentation.hits = []
        presentation.searchFailed = false
        guard !text.isEmpty else {
            presentation.searching = false
            presentation.searchStatus = ""
            return
        }

        presentation.searching = true
        presentation.searchStatus = AppLanguage.current.text("Searching…")
        searchTask = Task { [weak self] in
            guard let self else { return }
            let workspaceRoot = host.root()
            let searchRoot = workspaceRoot ?? URL(fileURLWithPath: "/")
            let rootPath = searchRoot.standardizedFileURL.path
            let searchPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            let local = await self.localWorkspaceSearch(
                text, workspaceRoot: searchRoot, searchRoot: searchRoot,
                searchPrefix: searchPrefix, isNestedScope: false, searchBodies: true,
                host: host
            )
            guard !Task.isCancelled,
                  self.presentation.query.trimmingCharacters(in: .whitespacesAndNewlines) == text,
                  LeafspanWorkspacePathUtilities.isSamePath(host.root(), workspaceRoot) else { return }

            // Publish local matches immediately; the optional library request must
            // never hold workspace search behind its network timeout.
            self.presentation.hits = local.hits
            self.presentation.searchStatus = self.localSearchStatus(local, providerAvailable: nil, root: workspaceRoot)
            var providerAvailable = false
            do {
                let remote = try await host.libraryProvider().search(text, mode: "auto", limit: 30, excludeURI: nil)
                guard !Task.isCancelled,
                      self.presentation.query.trimmingCharacters(in: .whitespacesAndNewlines) == text,
                      LeafspanWorkspacePathUtilities.isSamePath(host.root(), workspaceRoot) else { return }
                self.presentation.hits = WorkspaceSearch.merging(local: local.hits, remote: remote)
                providerAvailable = true
            } catch {
                guard !Task.isCancelled,
                      self.presentation.query.trimmingCharacters(in: .whitespacesAndNewlines) == text,
                      LeafspanWorkspacePathUtilities.isSamePath(host.root(), workspaceRoot) else { return }
            }

            self.presentation.searchFailed = workspaceRoot == nil && !providerAvailable
            self.presentation.searchStatus = self.localSearchStatus(local, providerAvailable: providerAvailable, root: workspaceRoot)
            self.presentation.searching = false
            self.searchTask = nil
        }
    }

    private func localSearchStatus(
        _ local: WorkspaceSearch.Result,
        providerAvailable: Bool?,
        root: URL?
    ) -> String {
        Self.formattedSearchStatus(
            groupedCount: SearchResultGroup.group(presentation.hits).count,
            coverage: local.coverage,
            providerAvailable: providerAvailable,
            root: root,
            language: AppLanguage.current
        )
    }

    static func formattedSearchStatus(
        groupedCount: Int,
        coverage: WorkspaceSearch.Coverage,
        providerAvailable: Bool?,
        root: URL?,
        language: AppLanguage
    ) -> String {
        let source: String = if root == nil {
            language.text("Knowledge Library")
        } else if providerAvailable == true {
            language.localized(
                en: "Directory + Library",
                zh: "目录 + 资料库",
                ja: "ディレクトリ + ライブラリ"
            )
        } else {
            language.localized(en: "Directory", zh: "目录", ja: "ディレクトリ")
        }
        var status = "\(groupedCount) \(language.text("documents")) · \(source)"
        if providerAvailable == false { status += " · " + language.text("Library search unavailable") }
        if coverage.limited { status += " · " + language.text("Partial results") }
        if coverage.skippedFiles > 0 {
            status += " · \(coverage.skippedFiles) " + language.text("bodies not searched")
        }
        return status
    }
}
