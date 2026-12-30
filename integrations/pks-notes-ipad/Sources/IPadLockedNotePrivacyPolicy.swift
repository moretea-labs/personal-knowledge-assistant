import Foundation
import LeafspanShared

/// Pure privacy-redaction and lock-target resolution rules for locked notes,
/// including cloud conflict copies and evicted `.icloud` placeholders.
enum IPadLockedNotePrivacyPolicy {
    static func candidateLogicalURLs(for url: URL) -> [URL] {
        var candidates: [URL] = []
        var seen = Set<String>()
        func appendWithSymlink(_ candidate: URL) {
            let std = candidate.standardizedFileURL
            if seen.insert(std.path).inserted {
                candidates.append(std)
            }
            let resolved = std.resolvingSymlinksInPath().standardizedFileURL
            if seen.insert(resolved.path).inserted {
                candidates.append(resolved)
            }
        }
        appendWithSymlink(url)
        if let logicalName = LeafspanCloudFileInspector.logicalFilename(forEvictedPlaceholderNamed: url.lastPathComponent) {
            let logicalURL = url.deletingLastPathComponent().appendingPathComponent(logicalName, isDirectory: false)
            appendWithSymlink(logicalURL)
        }
        for candidate in candidates where LeafspanCloudConflictDetector.isConflictCopyFilename(candidate.lastPathComponent) {
            if let original = LeafspanCloudConflictDetector.originalDocumentURL(forConflictCopy: candidate) {
                appendWithSymlink(original)
            }
        }
        return candidates
    }

    static func matchingProtectedPath(for url: URL, protectedPaths: Set<String>) -> String? {
        guard !protectedPaths.isEmpty else { return nil }
        for candidate in candidateLogicalURLs(for: url) {
            if protectedPaths.contains(candidate.path) {
                return candidate.path
            }
        }
        return nil
    }

    static func isProtectedURL(_ url: URL, protectedPaths: Set<String>) -> Bool {
        matchingProtectedPath(for: url, protectedPaths: protectedPaths) != nil
    }

    static func isDocumentAccessProtected(
        _ url: URL,
        isAppLocked: Bool,
        protectedPaths: Set<String>
    ) -> Bool {
        isAppLocked || isProtectedURL(url, protectedPaths: protectedPaths)
    }

    static func conflictProtectedURL(
        _ item: LeafspanCloudConflictItem,
        protectedPaths: Set<String>
    ) -> URL? {
        guard let matched = matchingProtectedPath(for: item.url, protectedPaths: protectedPaths) else {
            return nil
        }
        return URL(fileURLWithPath: matched)
    }

    static func isConflictProtected(
        _ item: LeafspanCloudConflictItem,
        protectedPaths: Set<String>
    ) -> Bool {
        conflictProtectedURL(item, protectedPaths: protectedPaths) != nil
    }

    static func filterSearchEntries(
        _ entries: [LeafspanSearchEntry],
        protectedPaths: Set<String>
    ) -> [LeafspanSearchEntry] {
        guard !protectedPaths.isEmpty else { return entries }
        return entries.filter { !isProtectedURL($0.item.url, protectedPaths: protectedPaths) }
    }

    static func filterDocuments(
        _ documents: [LeafspanDocument],
        protectedPaths: Set<String>
    ) -> [LeafspanDocument] {
        guard !protectedPaths.isEmpty else { return documents }
        return documents.filter { !isProtectedURL($0.url, protectedPaths: protectedPaths) }
    }

    static func eligibleInsertableAssets(
        from documents: [LeafspanDocument],
        protectedPaths: Set<String>
    ) -> [LeafspanDocument] {
        filterDocuments(documents, protectedPaths: protectedPaths).filter {
            $0.kind == .handwritten || $0.kind == .image
        }
    }

    static func eligibleCompanionDocuments(
        from documents: [LeafspanDocument],
        excludingDocumentID: String?,
        protectedPaths: Set<String>
    ) -> [LeafspanDocument] {
        filterDocuments(documents, protectedPaths: protectedPaths).filter {
            $0.id != excludingDocumentID
        }
    }

    static func canInsertAsset(
        sourceNoteURL: URL,
        assetURL: URL,
        isAppLocked: Bool,
        protectedPaths: Set<String>
    ) -> Bool {
        !isAppLocked
            && !isProtectedURL(sourceNoteURL, protectedPaths: protectedPaths)
            && !isProtectedURL(assetURL, protectedPaths: protectedPaths)
    }

    static func canChooseStudyNote(
        pdfURL: URL,
        studyNoteURL: URL,
        isAppLocked: Bool,
        protectedPaths: Set<String>
    ) -> Bool {
        !isAppLocked
            && !isProtectedURL(pdfURL, protectedPaths: protectedPaths)
            && !isProtectedURL(studyNoteURL, protectedPaths: protectedPaths)
    }

    static func canOpenCompanion(
        targetURL: URL,
        isAppLocked: Bool,
        protectedPaths: Set<String>
    ) -> Bool {
        !isAppLocked && !isProtectedURL(targetURL, protectedPaths: protectedPaths)
    }

    static func titleOnlyMatches(
        for query: String,
        in documents: [LeafspanDocument],
        protectedPaths: Set<String>
    ) -> [LeafspanSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !protectedPaths.isEmpty,
              !LeafspanTagIndex.isMetadataQuery(trimmed) else {
            return []
        }
        return documents.compactMap { doc in
            guard doc.kind.opensInsideLeafspan,
                  isProtectedURL(doc.url, protectedPaths: protectedPaths),
                  doc.name.localizedCaseInsensitiveContains(trimmed)
                    || doc.url.lastPathComponent.localizedCaseInsensitiveContains(trimmed) else {
                return nil
            }
            return LeafspanSearchHit(
                documentId: doc.id,
                chunkId: nil,
                title: doc.name,
                uri: doc.id,
                sourceType: "local",
                snippet: nil,
                score: 0.95,
                headingPath: nil
            )
        }
    }

    static func sanitizedHits(
        _ hits: [LeafspanSearchHit],
        protectedPaths: Set<String>,
        resolveURL: (LeafspanSearchHit) -> URL?
    ) -> [LeafspanSearchHit] {
        guard !protectedPaths.isEmpty else { return hits }
        return hits.compactMap { hit in
            guard let targetURL = resolveURL(hit) ?? hit.localFileURL,
                  isProtectedURL(targetURL, protectedPaths: protectedPaths) else {
                return hit
            }
            if hit.chunkId != nil || hit.headingPath != nil || (hit.snippet?.isEmpty == false) {
                return nil
            }
            return hit
        }
    }

    static func mergeLibraryHits(
        metaHits: [LeafspanSearchHit],
        searchHits: [LeafspanSearchHit],
        lockedTitleHits: [LeafspanSearchHit]
    ) -> [LeafspanSearchHit] {
        var seenURIs = Set<String>()
        var merged: [LeafspanSearchHit] = []
        for hit in metaHits where seenURIs.insert(hit.uri).inserted {
            merged.append(hit)
        }
        for hit in searchHits where seenURIs.insert(hit.uri).inserted {
            merged.append(hit)
        }
        for hit in lockedTitleHits where seenURIs.insert(hit.uri).inserted {
            merged.append(hit)
        }
        return merged
    }

    static func isShortNoteProtected(
        _ note: LeafspanShortNote,
        workspaceRoot: URL?,
        protectedPaths: Set<String>
    ) -> Bool {
        guard let workspaceRoot, !protectedPaths.isEmpty else { return false }
        let url = workspaceRoot.standardizedFileURL
            .appendingPathComponent(note.relativePath)
            .standardizedFileURL
        return isProtectedURL(url, protectedPaths: protectedPaths)
    }

    static func visibleShortNotesForMetadata(
        _ notes: [LeafspanShortNote],
        workspaceRoot: URL?,
        protectedPaths: Set<String>
    ) -> [LeafspanShortNote] {
        guard !protectedPaths.isEmpty else { return notes }
        return notes.filter {
            !isShortNoteProtected($0, workspaceRoot: workspaceRoot, protectedPaths: protectedPaths)
        }
    }

    static func filterShortNotes(
        _ notes: [LeafspanShortNote],
        by filter: LeafspanShortNotesFilter,
        workspaceRoot: URL?,
        protectedPaths: Set<String>
    ) -> [LeafspanShortNote] {
        let base = filter == .all
            ? notes
            : visibleShortNotesForMetadata(notes, workspaceRoot: workspaceRoot, protectedPaths: protectedPaths)
        return LeafspanShortNotesFilter.filter(base, by: filter)
    }

    static func reconciledShortNoteFilter(
        _ current: LeafspanShortNotesFilter,
        for notes: [LeafspanShortNote],
        workspaceRoot: URL?,
        protectedPaths: Set<String>
    ) -> LeafspanShortNotesFilter {
        let visibleNotes = visibleShortNotesForMetadata(
            notes,
            workspaceRoot: workspaceRoot,
            protectedPaths: protectedPaths
        )
        return LeafspanShortNotesFilter.reconciled(current, for: visibleNotes)
    }

    static func shortNoteFilterForEnteringMerge(
        current: LeafspanShortNotesFilter,
        notes: [LeafspanShortNote],
        workspaceRoot: URL?,
        protectedPaths: Set<String>
    ) -> LeafspanShortNotesFilter {
        guard LeafspanShortNotesFilter.canEnterMerge(itemCount: notes.count) else {
            return current
        }
        let visibleFiltered = filterShortNotes(
            notes,
            by: current,
            workspaceRoot: workspaceRoot,
            protectedPaths: protectedPaths
        )
        return visibleFiltered.count >= 2 ? current : .all
    }

    static func widgetVisibleShortNotes(
        _ notes: [LeafspanShortNote],
        workspaceRoot: URL,
        lockedNotePaths: Set<String>,
        appLockEnabled: Bool
    ) -> [LeafspanShortNote] {
        guard !appLockEnabled else { return [] }
        guard !lockedNotePaths.isEmpty else { return notes }
        let rootStd = workspaceRoot.standardizedFileURL
        return notes.filter { note in
            let url = rootStd.appendingPathComponent(note.relativePath).standardizedFileURL
            return !isProtectedURL(url, protectedPaths: lockedNotePaths)
        }
    }

    static func trashedLockedRelativePaths(
        for itemURL: URL,
        isFolder: Bool,
        lockedPaths: Set<String>
    ) -> [String] {
        guard !lockedPaths.isEmpty else { return [] }
        if !isFolder {
            return isProtectedURL(itemURL, protectedPaths: lockedPaths) ? [""] : []
        }

        let stdFolder = itemURL.standardizedFileURL
        let resolvedFolder = stdFolder.resolvingSymlinksInPath().standardizedFileURL
        var folderPrefixes: [String] = []
        for folderPath in [stdFolder.path, resolvedFolder.path] {
            let prefix = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
            if !folderPrefixes.contains(prefix) {
                folderPrefixes.append(prefix)
            }
        }

        var relativePaths: [String] = []
        for lockedPath in lockedPaths {
            let lockedURL = URL(fileURLWithPath: lockedPath).standardizedFileURL
            let candidates = [
                lockedURL.path,
                lockedURL.resolvingSymlinksInPath().standardizedFileURL.path
            ]
            for candidate in candidates {
                if let matchedPrefix = folderPrefixes.first(where: { candidate.hasPrefix($0) }) {
                    let rel = String(candidate.dropFirst(matchedPrefix.count))
                    if !rel.isEmpty {
                        relativePaths.append(rel)
                        break
                    }
                }
            }
        }
        return LeafspanDocumentTrashManager.sanitizeLockedRelativePaths(relativePaths)
    }

    static func restoredLockedURLs(for result: LeafspanDocumentRestoreResult) -> [URL] {
        let base = result.restoredURL.standardizedFileURL
        let sanitized = LeafspanDocumentTrashManager.sanitizeLockedRelativePaths(result.lockedRelativePaths)
        var urls: [URL] = []
        var seen = Set<String>()
        for rel in sanitized {
            let target = rel.isEmpty
                ? base
                : base.appendingPathComponent(rel, isDirectory: false).standardizedFileURL
            if seen.insert(target.path).inserted {
                urls.append(target)
            }
        }
        return urls
    }

    static func filterTagIndex(
        _ tagIndex: LeafspanTagIndex,
        protectedPaths: Set<String>
    ) -> LeafspanTagIndex {
        guard !protectedPaths.isEmpty, !tagIndex.documentsByPath.isEmpty else { return tagIndex }
        return tagIndex.filtering { path in
            !isProtectedURL(URL(fileURLWithPath: path), protectedPaths: protectedPaths)
        }
    }

    static func filterNoteSources(
        _ sources: [(url: URL, title: String)],
        protectedPaths: Set<String>
    ) -> [(url: URL, title: String)] {
        guard !protectedPaths.isEmpty else { return sources }
        return sources.filter { !isProtectedURL($0.url, protectedPaths: protectedPaths) }
    }

    static func isProtectedStudyNote(
        _ studyNoteURL: URL?,
        protectedPaths: Set<String>
    ) -> Bool {
        guard let studyNoteURL, !protectedPaths.isEmpty else { return false }
        return isProtectedURL(studyNoteURL, protectedPaths: protectedPaths)
    }

    static func canMutateStudyNote(
        _ studyNoteURL: URL?,
        protectedPaths: Set<String>
    ) -> Bool {
        guard let studyNoteURL else { return false }
        return !isProtectedURL(studyNoteURL, protectedPaths: protectedPaths)
    }

    static func shareableFolderOptions(
        from folders: [LeafspanDocument],
        workspaceRoot: URL,
        lockedPaths: Set<String>,
        appLockEnabled: Bool
    ) -> (workspaceName: String, folders: [LeafspanShareFolderOption]) {
        guard !appLockEnabled else {
            return (workspaceName: "", folders: [])
        }

        let rootPath = workspaceRoot.standardizedFileURL.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var options: [LeafspanShareFolderOption] = []
        var seen = Set<String>()

        for folder in folders {
            guard !isProtectedURL(folder.url, protectedPaths: lockedPaths),
                  !hasProtectedAncestor(folder.url, protectedPaths: lockedPaths) else {
                continue
            }
            let folderPath = folder.url.standardizedFileURL.path
            guard folderPath.hasPrefix(rootPrefix) else { continue }
            let rawRelative = String(folderPath.dropFirst(rootPrefix.count))
            guard let safeRelative = LeafspanShareImportSharedStore.sanitizedRelativeFolderPath(rawRelative),
                  !safeRelative.isEmpty,
                  seen.insert(safeRelative).inserted else {
                continue
            }
            options.append(LeafspanShareFolderOption(relativePath: safeRelative, displayName: safeRelative))
        }
        options.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        return (workspaceName: workspaceRoot.lastPathComponent, folders: options)
    }

    static func canShareAfterFlush(
        isAppLocked: Bool,
        currentRoot: URL?,
        expectedRoot: URL?,
        currentProtectionEpoch: UInt64,
        expectedProtectionEpoch: UInt64,
        wasProtectedBeforeAuth: Bool,
        isContentProtectedNow: Bool,
        fileExists: Bool
    ) -> Bool {
        guard !isAppLocked,
              fileExists,
              LeafspanWorkspacePathUtilities.isSamePath(currentRoot, expectedRoot),
              currentProtectionEpoch == expectedProtectionEpoch else {
            return false
        }
        return wasProtectedBeforeAuth || !isContentProtectedNow
    }

    @MainActor
    static func performProtectedShare(
        for document: LeafspanDocument,
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController,
        flushPendingEdits: @escaping @MainActor (LeafspanDocument) async -> Void = { doc in
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(for: doc)
        },
        share: @escaping @MainActor (URL) -> Void
    ) {
        let expectedRoot = workspace.root?.standardizedFileURL
        let expectedEpoch = appLock.protectionEpoch
        let wasProtected = appLock.isNoteContentProtected(document.url)
        appLock.performAfterUnlock(
            forDocuments: [document],
            batchReason: String(localized: "Unlock Leafspan to view your notes."),
            onDenied: { errorMessage in
                if let errorMessage, !errorMessage.isEmpty {
                    workspace.errorMessage = errorMessage
                }
            }
        ) {
            guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
            Task { @MainActor in
                await flushPendingEdits(document)
                guard canShareAfterFlush(
                    isAppLocked: appLock.isLocked,
                    currentRoot: workspace.root,
                    expectedRoot: expectedRoot,
                    currentProtectionEpoch: appLock.protectionEpoch,
                    expectedProtectionEpoch: expectedEpoch,
                    wasProtectedBeforeAuth: wasProtected,
                    isContentProtectedNow: appLock.isNoteContentProtected(document.url),
                    fileExists: FileManager.default.fileExists(atPath: document.url.path)
                ) else { return }
                share(document.url)
            }
        }
    }

    private static func hasProtectedAncestor(_ url: URL, protectedPaths: Set<String>) -> Bool {
        guard !protectedPaths.isEmpty else { return false }
        for candidate in candidateLogicalURLs(for: url) {
            let candidatePath = candidate.path
            for protectedPath in protectedPaths {
                let prefix = protectedPath.hasSuffix("/") ? protectedPath : protectedPath + "/"
                if candidatePath.hasPrefix(prefix) {
                    return true
                }
            }
        }
        return false
    }
}

enum IPadRootModalActionPolicy {
    struct ScopedDirectoryRequest: Equatable {
        let parentURL: URL?
        let expectedRoot: URL?
    }

    struct DeleteConfirmationRequest: Equatable {
        let document: LeafspanDocument
        let expectedRoot: URL?
    }

    struct AuthorizedDocumentRequest: Equatable {
        let document: LeafspanDocument
        let expectedRoot: URL?
        let authorizedEpoch: UInt64
        let wasOneShotAuthorized: Bool
    }

    static func isActionPermitted(
        expectedRoot: URL?,
        currentRoot: URL?,
        isAppLocked: Bool
    ) -> Bool {
        guard !isAppLocked,
              let expected = expectedRoot?.standardizedFileURL,
              let current = currentRoot?.standardizedFileURL else {
            return false
        }
        return expected == current
    }

    static func canCommitAuthorizedDocumentAction(
        _ request: AuthorizedDocumentRequest,
        currentRoot: URL?,
        isAppLocked: Bool,
        currentProtectionEpoch: UInt64,
        protectedDocumentURLs: [URL]
    ) -> Bool {
        guard isActionPermitted(
            expectedRoot: request.expectedRoot,
            currentRoot: currentRoot,
            isAppLocked: isAppLocked
        ),
        currentProtectionEpoch == request.authorizedEpoch else {
            return false
        }
        return request.wasOneShotAuthorized || protectedDocumentURLs.isEmpty
    }

    static func shouldDismissAuthorizedDocumentModal(
        _ request: AuthorizedDocumentRequest,
        currentRoot: URL?,
        isAppLocked: Bool,
        currentProtectionEpoch: UInt64,
        protectedDocumentURLs: [URL]
    ) -> Bool {
        !canCommitAuthorizedDocumentAction(
            request,
            currentRoot: currentRoot,
            isAppLocked: isAppLocked,
            currentProtectionEpoch: currentProtectionEpoch,
            protectedDocumentURLs: protectedDocumentURLs
        )
    }

    @MainActor
    @discardableResult
    static func performProtectedRename(
        request: AuthorizedDocumentRequest,
        newName: String,
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController
    ) -> Bool {
        guard canCommitAuthorizedDocumentAction(
            request,
            currentRoot: workspace.root,
            isAppLocked: appLock.isLocked,
            currentProtectionEpoch: appLock.protectionEpoch,
            protectedDocumentURLs: appLock.protectedDocumentURLs(in: [request.document])
        ) else {
            return false
        }
        workspace.renameDocument(request.document, to: newName)
        return true
    }

    @MainActor
    static func performProtectedDelete(
        request: DeleteConfirmationRequest,
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController
    ) {
        guard isActionPermitted(
            expectedRoot: request.expectedRoot,
            currentRoot: workspace.root,
            isAppLocked: appLock.isLocked
        ) else {
            return
        }
        let wasProtected = !appLock.protectedDocumentURLs(in: [request.document]).isEmpty
        appLock.performAfterUnlock(
            forDocuments: [request.document],
            batchReason: String(localized: "Unlock Leafspan to view your notes."),
            onDenied: { errorMessage in
                if let errorMessage, !errorMessage.isEmpty {
                    workspace.errorMessage = errorMessage
                }
            }
        ) {
            let authorized = AuthorizedDocumentRequest(
                document: request.document,
                expectedRoot: request.expectedRoot,
                authorizedEpoch: appLock.protectionEpoch,
                wasOneShotAuthorized: wasProtected
            )
            guard canCommitAuthorizedDocumentAction(
                authorized,
                currentRoot: workspace.root,
                isAppLocked: appLock.isLocked,
                currentProtectionEpoch: appLock.protectionEpoch,
                protectedDocumentURLs: appLock.protectedDocumentURLs(in: [request.document])
            ) else {
                return
            }
            workspace.deleteDocument(request.document)
        }
    }

    @MainActor
    static func performAsyncCreateNote(
        title: String,
        parentURL: URL?,
        expectedRoot: URL?,
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState,
        appLock: IPadAppLockController
    ) async {
        await Task.yield()
        guard !Task.isCancelled,
              isActionPermitted(
                  expectedRoot: expectedRoot,
                  currentRoot: workspace.root,
                  isAppLocked: appLock.isLocked
              ) else {
            return
        }
        if let created = workspace.createNewNote(title: title, inDirectory: parentURL) {
            foundation.updateSession(document: created) { $0.presentationMode = .edit }
        }
    }

    @MainActor
    static func performAsyncCreateMindMap(
        title: String,
        parentURL: URL?,
        expectedRoot: URL?,
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState,
        appLock: IPadAppLockController
    ) async {
        await Task.yield()
        guard !Task.isCancelled,
              isActionPermitted(
                  expectedRoot: expectedRoot,
                  currentRoot: workspace.root,
                  isAppLocked: appLock.isLocked
              ) else {
            return
        }
        if let created = workspace.createNewMindMap(title: title, inDirectory: parentURL) {
            foundation.updateSession(document: created) { $0.presentationMode = .mindMap }
        }
    }

    @MainActor
    static func performAsyncCreateHandwritten(
        title: String,
        canvasMode: LeafspanInkCanvasMode,
        paperPreset: LeafspanInkPaperPreset,
        orientation: LeafspanInkPageOrientation,
        starterTemplate: LeafspanHandwrittenStarterTemplate,
        parentURL: URL?,
        expectedRoot: URL?,
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController
    ) async {
        guard isActionPermitted(
            expectedRoot: expectedRoot,
            currentRoot: workspace.root,
            isAppLocked: appLock.isLocked
        ) else {
            return
        }
        _ = await workspace.createNewHandwrittenNote(
            title: title,
            canvasMode: canvasMode,
            paperPreset: paperPreset,
            orientation: orientation,
            starterTemplate: starterTemplate,
            inDirectory: parentURL
        )
    }
}
