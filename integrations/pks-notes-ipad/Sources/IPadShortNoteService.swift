import Foundation
import LeafspanShared
#if canImport(WidgetKit)
import WidgetKit
#endif

extension Notification.Name {
    static let leafspanDeepLink = Notification.Name("leafspan.deepLink")
}

enum IPadShortNoteService {
    private static let widgetSyncLock = NSLock()
    private static let outboxDrainLock = NSLock()
    private static var lastWidgetSyncSignature: String = ""

    struct OutboxDrainResult: Sendable {
        let importedURLs: [URL]
        let droppedCount: Int
        let errorMessage: String?

        init(importedURLs: [URL], droppedCount: Int, errorMessage: String? = nil) {
            self.importedURLs = importedURLs
            self.droppedCount = droppedCount
            self.errorMessage = errorMessage
        }

        var importedCount: Int { importedURLs.count }
        var lastImportedURL: URL? { importedURLs.last }
    }
    private static func runDetachedCancellable<T: Sendable>(
        priority: TaskPriority = .userInitiated,
        operation: @Sendable @escaping () throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        let worker = Task.detached(priority: priority) {
            try Task.checkCancellation()
            return try operation()
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func runDetachedCancellable<T: Sendable>(
        priority: TaskPriority = .utility,
        operation: @Sendable @escaping () -> T
    ) async -> T {
        let worker = Task.detached(priority: priority) {
            operation()
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    static func collectAndSyncInBackground(
        from markdownDocuments: [LeafspanDocument],
        workspaceRoot: URL,
        lockedNotePaths: Set<String> = [],
        appLockEnabled: Bool = false
    ) async -> (documents: [LeafspanDocument], notes: [LeafspanShortNote], evictedCount: Int) {
        guard !Task.isCancelled else { return ([], [], 0) }
        let workspaceName = workspaceRoot.lastPathComponent
        return await runDetachedCancellable(priority: .utility) {
            guard !Task.isCancelled else { return ([], [], 0) }
            let result = collectShortNotesReport(from: markdownDocuments, workspaceRoot: workspaceRoot)
            guard !Task.isCancelled else { return result }
            let widgetNotes = IPadLockedNotePrivacyPolicy.widgetVisibleShortNotes(
                result.notes,
                workspaceRoot: workspaceRoot,
                lockedNotePaths: lockedNotePaths,
                appLockEnabled: appLockEnabled
            )
            guard !Task.isCancelled else { return result }
            syncWidgetSnapshot(shortNotes: widgetNotes, workspaceName: workspaceName)
            return result
        }
    }

    static func drainWidgetOutboxInBackground(
        workspaceRoot: URL,
        containerURL: URL? = LeafspanWidgetSharedStore.containerURL()
    ) async -> OutboxDrainResult {
        guard !Task.isCancelled else {
            return OutboxDrainResult(importedURLs: [], droppedCount: 0)
        }
        return await runDetachedCancellable(priority: .utility) {
            guard !Task.isCancelled else {
                return OutboxDrainResult(importedURLs: [], droppedCount: 0)
            }
            return drainWidgetOutboxReport(workspaceRoot: workspaceRoot, containerURL: containerURL)
        }
    }

    static func collectShortNotes(
        from markdownDocuments: [LeafspanDocument],
        workspaceRoot: URL?
    ) -> (documents: [LeafspanDocument], notes: [LeafspanShortNote]) {
        let report = collectShortNotesReport(from: markdownDocuments, workspaceRoot: workspaceRoot)
        return (report.documents, report.notes)
    }

    static func collectShortNotesReport(
        from markdownDocuments: [LeafspanDocument],
        workspaceRoot: URL?
    ) -> (documents: [LeafspanDocument], notes: [LeafspanShortNote], evictedCount: Int) {
        guard let root = workspaceRoot else { return ([], [], 0) }
        var matchedDocs: [LeafspanDocument] = []
        var parsedNotes: [LeafspanShortNote] = []
        var evictedPaths = Set<String>()

        for doc in markdownDocuments {
            let relPath = relativePath(for: doc.url, workspaceRoot: root)
            let isInFolder = LeafspanShortNoteParser.isInShortNotesFolder(relativePath: relPath)
            let standardized = doc.url.standardizedFileURL
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: standardized)
                || LeafspanCloudFileInspector.isDataless(standardized) {
                if isInFolder {
                    evictedPaths.insert(standardized.path)
                }
                continue
            }
            let diskModifiedAt = ((try? FileManager.default.attributesOfItem(atPath: standardized.path)[.modificationDate]) as? Date)
                ?? doc.modifiedAt
                ?? Date.distantPast
            guard let content = readTextIfShortNoteCandidate(url: doc.url, isInShortNotesFolder: isInFolder),
                  let note = LeafspanShortNoteParser.parse(
                    markdown: content,
                    relativePath: relPath,
                    modifiedAt: diskModifiedAt
                  ) else {
                continue
            }
            matchedDocs.append(doc)
            parsedNotes.append(note)
        }

        let sortedIndices = parsedNotes.indices.sorted { lhs, rhs in
            let l = parsedNotes[lhs]
            let r = parsedNotes[rhs]
            if l.isPinned != r.isPinned { return l.isPinned && !r.isPinned }
            if l.createdAt != r.createdAt { return l.createdAt > r.createdAt }
            return l.modifiedAt > r.modifiedAt
        }
        let hiddenEvicted = LeafspanShortNoteStore.countEvictedShortNotesInShortNotesFolder(
            workspaceRoot: root,
            excludingPaths: evictedPaths
        )

        return (
            sortedIndices.map { matchedDocs[$0] },
            sortedIndices.map { parsedNotes[$0] },
            evictedPaths.count + hiddenEvicted
        )
    }

    static func createShortNote(
        body: String,
        title: String? = nil,
        tags: [String],
        isPinned: Bool = false,
        source: String? = nil,
        createdAt: Date = Date(),
        workspaceRoot: URL
    ) throws -> URL {
        let folder = try ensureShortNotesDirectory(in: workspaceRoot)

        let trimmedTitle = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName: String
        if !trimmedTitle.isEmpty {
            baseName = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
                trimmedTitle,
                fallback: LeafspanShortNoteParser.defaultFilename(for: createdAt).replacingOccurrences(of: ".md", with: "")
            )
        } else {
            baseName = LeafspanShortNoteParser.defaultFilename(for: createdAt)
                .replacingOccurrences(of: ".md", with: "")
        }
        let destination = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: folder,
            baseName: baseName,
            pathExtension: "md"
        )
        let normalizedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalBody: String
        if !trimmedTitle.isEmpty,
           !(normalizedBody.split(separator: "\n").first?.trimmingCharacters(in: .whitespaces).hasPrefix("# ") ?? false) {
            finalBody = "# \(trimmedTitle)\n\n\(normalizedBody)"
        } else {
            finalBody = normalizedBody
        }
        let markdown = LeafspanShortNoteParser.renderMarkdown(
            body: finalBody,
            tags: tags,
            createdAt: createdAt,
            isPinned: isPinned,
            source: source
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(markdown.utf8), to: destination)
        return destination
    }

    static func createQuickCaptureDocument(
        body: String,
        title: String,
        tags: [String],
        targetDirectory: URL,
        workspaceRoot: URL?,
        source: String?
    ) throws -> (url: URL, isShortNote: Bool) {
        let destination = try createShortNote(
            body: body,
            title: title,
            tags: tags,
            isPinned: false,
            source: source ?? "quick-capture",
            workspaceRoot: workspaceRoot ?? targetDirectory
        )
        return (destination, true)
    }

    struct PromoteResult: Sendable {
        let url: URL
        let didTrashOriginal: Bool
        let trashErrorMessage: String?
    }

    static func createQuickCaptureDocumentAsync(
        body: String,
        title: String,
        tags: [String],
        targetDirectory: URL,
        workspaceRoot: URL?,
        source: String?
    ) async throws -> (url: URL, isShortNote: Bool) {
        try await runDetachedCancellable(priority: .userInitiated) {
            try createQuickCaptureDocument(
                body: body,
                title: title,
                tags: tags,
                targetDirectory: targetDirectory,
                workspaceRoot: workspaceRoot,
                source: source
            )
        }
    }

    @MainActor
    static func togglePinSerialized(at url: URL) async throws -> Bool {
        try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(at: url) { targetURL in
            try togglePin(at: targetURL)
        }
    }

    @MainActor
    static func mergeToLongNoteSerialized(
        urls: [URL],
        title: String,
        workspaceRoot: URL,
        removeOriginals: Bool = false
    ) async throws -> URL {
        for url in urls {
            await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: url)
            try Task.checkCancellation()
        }
        return try await runDetachedCancellable(priority: .userInitiated) {
            try LeafspanShortNoteStore.mergeToLongNote(
                urls: urls,
                title: title,
                workspaceRoot: workspaceRoot,
                removeOriginals: removeOriginals
            )
        }
    }

    @MainActor
    static func performMergeToLongNote(
        urls: [URL],
        title: String,
        workspaceRoot: URL,
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController
    ) async throws -> (url: URL, shouldOpenImmediately: Bool) {
        let rootStd = workspaceRoot.standardizedFileURL
        let mergedURL = try await mergeToLongNoteSerialized(
            urls: urls,
            title: title,
            workspaceRoot: rootStd,
            removeOriginals: false
        )
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: mergedURL)
        IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: mergedURL)
        appLock.inheritLockIfAnySourceLocked(sourceURLs: urls, destinationURL: mergedURL)
        try Task.checkCancellation()
        guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, rootStd) else {
            throw CancellationError()
        }
        workspace.registerCreatedDocument(at: mergedURL, kind: .markdown, selectImmediately: false)
        return (mergedURL, !appLock.isNoteContentProtected(mergedURL))
    }

    static func togglePin(at url: URL) throws -> Bool {
        let target = url.standardizedFileURL
        if isSymbolicLink(at: target) {
            throw LeafspanPathSecurityError.symlinkDetected(target.path)
        }
        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target) else {
            throw LeafspanFrontmatterTagError.evictedPlaceholder
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: target)
        let decoded = try decodeNoteText(data)
        let wasPinned = LeafspanShortNoteParser.parse(markdown: decoded.textNormalizedLF, relativePath: target.path)?.isPinned ?? false
        let nextPinned = !wasPinned
        let updated = LeafspanShortNoteParser.updatingPinned(in: decoded.textNormalizedLF, isPinned: nextPinned)
        let encoded = LeafspanTextEncodingPolicy.encode(
            updated,
            preservingLineEnding: decoded.originalLineEnding,
            encoding: decoded.encoding
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(encoded, to: target)
        return nextPinned
    }

    static func promoteToLongNoteAsync(
        at url: URL,
        workspaceRoot: URL,
        isSourceLocked: Bool = false
    ) async throws -> URL {
        try await promoteToLongNoteReportAsync(
            at: url,
            workspaceRoot: workspaceRoot,
            isSourceLocked: isSourceLocked
        ).url
    }

    static func promoteToLongNoteReportAsync(
        at url: URL,
        workspaceRoot: URL,
        isSourceLocked: Bool = false
    ) async throws -> PromoteResult {
        try await runDetachedCancellable(priority: .userInitiated) {
            try promoteToLongNoteReport(
                at: url,
                workspaceRoot: workspaceRoot,
                isSourceLocked: isSourceLocked
            )
        }
    }

    static func promoteToLongNote(
        at url: URL,
        workspaceRoot: URL,
        isSourceLocked: Bool = false
    ) throws -> URL {
        try promoteToLongNoteReport(
            at: url,
            workspaceRoot: workspaceRoot,
            isSourceLocked: isSourceLocked
        ).url
    }

    static func promoteToLongNoteReport(
        at url: URL,
        workspaceRoot: URL,
        isSourceLocked: Bool = false,
        trashOriginal: ((URL, URL, [String]) throws -> Void)? = nil
    ) throws -> PromoteResult {
        let validatedURL = try LeafspanPathSecurity.validateContainedURL(
            url,
            in: workspaceRoot,
            allowSymlinks: false
        ).get()
        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedURL) else {
            throw LeafspanFrontmatterTagError.evictedPlaceholder
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: validatedURL)
        let decoded = try decodeNoteText(data)
        let relPath = relativePath(for: validatedURL, workspaceRoot: workspaceRoot)
        let parsed = LeafspanShortNoteParser.parse(markdown: decoded.textNormalizedLF, relativePath: relPath)
        let fallbackTitle = parsed?.title ?? validatedURL.deletingPathExtension().lastPathComponent
        let promoted = LeafspanShortNoteParser.promoteToLongNoteMarkdown(decoded.textNormalizedLF, fallbackTitle: fallbackTitle)

        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            fallbackTitle,
            fallback: String(localized: "Note")
        )
        let destination = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: workspaceRoot,
            baseName: safeBase,
            pathExtension: "md"
        )
        let encoded = LeafspanTextEncodingPolicy.encode(
            promoted,
            preservingLineEnding: decoded.originalLineEnding,
            encoding: decoded.encoding
        )
        try Task.checkCancellation()
        try LeafspanCoordinatedFileIO.coordinatedWrite(encoded, to: destination)
        var didTrashOriginal = true
        var trashErrorMessage: String?
        if destination.standardizedFileURL.resolvingSymlinksInPath() != validatedURL {
            let lockedPaths = isSourceLocked ? [""] : []
            do {
                if let trashOriginal {
                    try trashOriginal(validatedURL, workspaceRoot, lockedPaths)
                } else {
                    _ = try LeafspanDocumentTrashManager.moveToTrash(
                        itemURL: validatedURL,
                        kind: .markdown,
                        workspaceRoot: workspaceRoot,
                        lockedRelativePaths: lockedPaths
                    )
                }
            } catch {
                didTrashOriginal = false
                trashErrorMessage = error.localizedDescription
            }
        }
        return PromoteResult(
            url: destination,
            didTrashOriginal: didTrashOriginal,
            trashErrorMessage: trashErrorMessage
        )
    }

    static func hasLegacyQuickCapture(in workspaceRoot: URL?) -> Bool {
        guard let root = workspaceRoot else { return false }
        let legacyURL = root.appendingPathComponent("Quick Capture.md")
        guard case .success(let validated) = LeafspanPathSecurity.validateContainedURL(
            legacyURL,
            in: root,
            allowSymlinks: false
        ) else {
            return false
        }
        return FileManager.default.fileExists(atPath: validated.path)
    }

    @discardableResult
    static func migrateLegacyQuickCaptureIfNeeded(workspaceRoot: URL) throws -> Int {
        let legacyURL = workspaceRoot.appendingPathComponent("Quick Capture.md")
        guard FileManager.default.fileExists(atPath: legacyURL.path) || isSymbolicLink(at: legacyURL) else {
            return 0
        }
        let validatedLegacyURL = try LeafspanPathSecurity.validateContainedURL(
            legacyURL,
            in: workspaceRoot,
            allowSymlinks: false
        ).get()
        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedLegacyURL) else {
            throw LeafspanFrontmatterTagError.evictedPlaceholder
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: validatedLegacyURL)
        let decoded = try decodeNoteText(data)
        let drafts = LeafspanShortNoteParser.splitLegacyQuickCapture(decoded.textNormalizedLF)
        guard !drafts.isEmpty else { return 0 }

        let folder = try ensureShortNotesDirectory(in: workspaceRoot)

        for draft in drafts {
            let base = LeafspanShortNoteParser.defaultFilename(for: draft.createdAt)
                .replacingOccurrences(of: ".md", with: "")
            let dest = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
                directory: folder,
                baseName: base,
                pathExtension: "md"
            )
            let md = LeafspanShortNoteParser.renderMarkdown(
                body: draft.body,
                tags: draft.tags,
                createdAt: draft.createdAt,
                isPinned: false,
                source: draft.source
            )
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(md.utf8), to: dest)
        }

        let archiveURL = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: workspaceRoot,
            baseName: "Quick Capture (Migrated)",
            pathExtension: "md"
        )
        try LeafspanCoordinatedFileIO.coordinatedMove(from: validatedLegacyURL, to: archiveURL)
        return drafts.count
    }

    static func widgetSnapshotSignature(
        for items: [LeafspanWidgetShortNoteItem],
        workspaceName: String,
        containerURL: URL? = nil
    ) -> String {
        let containerKey = containerURL?.standardizedFileURL.path ?? "default"
        let serializedItems = items.map { item in
            [
                item.id,
                item.relativePath,
                item.title,
                item.preview,
                item.tags.joined(separator: ","),
                item.isPinned ? "1" : "0",
                String(item.createdAt.timeIntervalSince1970),
                String(item.modifiedAt.timeIntervalSince1970)
            ].joined(separator: "\u{1F}")
        }.joined(separator: "\u{1E}")
        return "\(containerKey)\u{1D}\(workspaceName)\u{1D}\(serializedItems)"
    }

    @discardableResult
    static func syncWidgetSnapshot(
        shortNotes: [LeafspanShortNote],
        workspaceName: String,
        containerURL: URL? = LeafspanWidgetSharedStore.containerURL(),
        reloadTimelines: () -> Void = {
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadAllTimelines()
            #endif
        }
    ) -> Bool {
        let items = Array(shortNotes.prefix(20).map { LeafspanWidgetShortNoteItem(from: $0) })
        let signature = widgetSnapshotSignature(
            for: items,
            workspaceName: workspaceName,
            containerURL: containerURL
        )
        let snapshot = LeafspanWidgetSnapshot(
            updatedAt: Date(),
            workspaceName: workspaceName,
            items: items
        )
        let didWrite: Bool = {
            widgetSyncLock.lock()
            defer { widgetSyncLock.unlock() }
            guard signature != lastWidgetSyncSignature else { return false }
            do {
                try LeafspanWidgetSharedStore.saveSnapshot(snapshot, to: containerURL)
            } catch {
                return false
            }
            lastWidgetSyncSignature = signature
            return true
        }()
        guard didWrite else { return false }
        reloadTimelines()
        return true
    }

    static func mergedOutboxDropWarning(
        existingError: String?,
        droppedCount: Int,
        errorMessage: String? = nil
    ) -> String? {
        var combined = existingError?.trimmingCharacters(in: .whitespacesAndNewlines)
        if droppedCount > 0 {
            let warning = String(
                format: String(localized: "%d quick notes from the widget could not be imported."),
                droppedCount
            )
            if let current = combined, !current.isEmpty {
                combined = current.contains(warning) ? current : "\(current)\n\(warning)"
            } else {
                combined = warning
            }
        }
        if let extra = errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !extra.isEmpty {
            if let current = combined, !current.isEmpty {
                combined = current.contains(extra) ? current : "\(current)\n\(extra)"
            } else {
                combined = extra
            }
        }
        return (combined?.isEmpty == false) ? combined : nil
    }

    @discardableResult
    static func drainWidgetOutbox(
        workspaceRoot: URL,
        containerURL: URL? = LeafspanWidgetSharedStore.containerURL()
    ) -> Int {
        drainWidgetOutboxReport(workspaceRoot: workspaceRoot, containerURL: containerURL).importedCount
    }

    static func drainWidgetOutboxReport(
        workspaceRoot: URL,
        containerURL: URL? = LeafspanWidgetSharedStore.containerURL()
    ) -> OutboxDrainResult {
        outboxDrainLock.lock()
        defer { outboxDrainLock.unlock() }
        let entries: [LeafspanWidgetOutboxEntry]
        do {
            entries = try LeafspanWidgetSharedStore.loadOutboxOrThrow(from: containerURL)
        } catch {
            let message: String
            if let cocoa = error as? CocoaError, cocoa.code == .fileReadCorruptFile {
                message = String(localized: "Widget quick-capture queue was corrupted and backed up for recovery.")
            } else {
                message = String(localized: "Widget quick-capture queue could not be read.")
            }
            return OutboxDrainResult(importedURLs: [], droppedCount: 0, errorMessage: message)
        }
        guard !entries.isEmpty else { return OutboxDrainResult(importedURLs: [], droppedCount: 0) }
        var drainedIDs = Set<String>()
        var permanentFailedIDs = Set<String>()
        var transientFailedIDs = Set<String>()
        var importedURLs: [URL] = []
        var syncErrors: [String] = []

        for entry in entries {
            let trimmedBody = entry.body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedBody.isEmpty else {
                drainedIDs.insert(entry.id)
                continue
            }
            do {
                let url = try createShortNote(
                    body: trimmedBody,
                    tags: entry.tags,
                    isPinned: false,
                    source: entry.source,
                    createdAt: entry.createdAt,
                    workspaceRoot: workspaceRoot
                )
                drainedIDs.insert(entry.id)
                importedURLs.append(url)
            } catch {
                if error is LeafspanPathSecurityError {
                    permanentFailedIDs.insert(entry.id)
                } else {
                    transientFailedIDs.insert(entry.id)
                }
            }
        }

        let removalIDs = drainedIDs.union(permanentFailedIDs)
        if !removalIDs.isEmpty {
            do {
                try LeafspanWidgetSharedStore.removeOutboxEntries(ids: removalIDs, in: containerURL)
            } catch {
                syncErrors.append(String(localized: "Imported widget quick notes could not be cleared from the queue."))
            }
        }
        var droppedCount = permanentFailedIDs.count
        if !transientFailedIDs.isEmpty {
            do {
                let outcome = try LeafspanWidgetSharedStore.recordOutboxRetries(
                    ids: transientFailedIDs,
                    in: containerURL
                )
                droppedCount += outcome.droppedIDs.count
            } catch {
                syncErrors.append(String(localized: "Failed widget quick-note retry state could not be updated."))
            }
        }
        let errorMessage = syncErrors.isEmpty ? nil : syncErrors.joined(separator: "\n")
        return OutboxDrainResult(
            importedURLs: importedURLs,
            droppedCount: droppedCount,
            errorMessage: errorMessage
        )
    }

    @MainActor
    static func refreshShortNotesIfNeeded(
        forSavedMarkdownAt url: URL,
        in coordinator: IPadWorkspaceCoordinator
    ) {
        if shouldImmediatelyRefreshShortNotesOnSave(
            url: url,
            knownShortNoteDocs: coordinator.shortNoteDocuments,
            workspaceRoot: coordinator.root
        ) {
            coordinator.refreshShortNotes()
            return
        }
        guard let currentRoot = coordinator.root else { return }
        Task { @MainActor [weak coordinator] in
            let isExternalShortNote = await Task.detached(priority: .utility) {
                hasShortNoteFrontmatterPrefix(at: url, workspaceRoot: currentRoot)
            }.value
            guard let coordinator,
                  !Task.isCancelled,
                  coordinator.root == currentRoot,
                  isExternalShortNote else {
                return
            }
            coordinator.refreshShortNotes()
        }
    }

    static func shouldImmediatelyRefreshShortNotesOnSave(
        url: URL,
        knownShortNoteDocs: [LeafspanDocument],
        workspaceRoot: URL?
    ) -> Bool {
        let knownURLs = Set(knownShortNoteDocs.map { $0.url.standardizedFileURL })
        return LeafspanShortNotesSyncPolicy.shouldImmediatelyRefreshForSavedURL(
            url,
            knownShortNoteURLs: knownURLs,
            workspaceRoot: workspaceRoot
        )
    }

    static func hasShortNoteFrontmatterPrefix(at url: URL, workspaceRoot: URL) -> Bool {
        LeafspanShortNotesSyncPolicy.hasShortNoteFrontmatterPrefix(
            at: url,
            workspaceRoot: workspaceRoot
        )
    }

    static func relativePath(for url: URL, workspaceRoot: URL) -> String {
        LeafspanShortNotesSyncPolicy.relativePath(for: url, workspaceRoot: workspaceRoot)
    }

    private static let maxScanBytesPerFile = 2 * 1024 * 1024

    private static func ensureShortNotesDirectory(in workspaceRoot: URL) throws -> URL {
        let folder = workspaceRoot.appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) || isSymbolicLink(at: folder) {
            return try LeafspanPathSecurity.validateContainedURL(folder, in: workspaceRoot, allowSymlinks: false).get()
        }
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
            at: folder,
            withIntermediateDirectories: true
        )
        return folder
    }

    private static func readTextIfShortNoteCandidate(url: URL, isInShortNotesFolder: Bool) -> String? {
        let standardized = url.standardizedFileURL
        guard !isSymbolicLink(at: standardized),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: standardized) else {
            return nil
        }
        if let values = try? standardized.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) {
            if values.isRegularFile == false {
                return nil
            }
            if let size = values.fileSize, size > maxScanBytesPerFile {
                return nil
            }
        }
        if isInShortNotesFolder {
            guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: standardized),
                  data.count <= maxScanBytesPerFile else {
                return nil
            }
            return try? decodeNoteText(data).textNormalizedLF
        }
        // Quick prefix check for YAML frontmatter without loading huge unrelated files unnecessarily.
        guard let handle = try? FileHandle(forReadingFrom: standardized) else { return nil }
        defer { try? handle.close() }
        guard let headData = try? handle.read(upToCount: 4096), !headData.isEmpty else {
            return nil
        }
        guard let head = decodeFrontmatterPrefix(from: headData) else {
            return nil
        }
        let trimmedHead = head.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmedHead.hasPrefix("---"),
              head.localizedCaseInsensitiveContains("short-note") else {
            return nil
        }
        guard let fullData = try? LeafspanCoordinatedFileIO.coordinatedRead(from: standardized),
              fullData.count <= maxScanBytesPerFile else {
            return nil
        }
        return try? decodeNoteText(fullData).textNormalizedLF
    }

    private static func isSymbolicLink(at url: URL) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            return true
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let type = attrs[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            return true
        }
        return false
    }

    private static func decodeNoteText(_ data: Data) throws -> LeafspanDecodedText {
        switch LeafspanTextEncodingPolicy.decode(data) {
        case .success(let decoded):
            return decoded
        case .failure(.binaryDataDetected):
            throw LeafspanTextEncodingError.binaryDataDetected
        case .failure(.unsupportedEncoding):
            guard !data.contains(0x00) else {
                throw LeafspanTextEncodingError.binaryDataDetected
            }
            let fallback = IPadCoordinatedFileReader.decodeText(from: data)
            return LeafspanDecodedText(
                textNormalizedLF: LeafspanLineEnding.normalizeToLF(fallback),
                encoding: .utf8,
                originalLineEnding: LeafspanLineEnding.detect(in: fallback)
            )
        }
    }

    private static func decodeFrontmatterPrefix(from data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) {
            return decodeUTF16Prefix(data, encoding: .utf16LittleEndian)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return decodeUTF16Prefix(data, encoding: .utf16BigEndian)
        }
        guard !data.contains(0x00) else {
            return nil
        }
        return IPadCoordinatedFileReader.decodePrefixText(from: data)
    }

    private static func decodeUTF16Prefix(_ data: Data, encoding: String.Encoding) -> String? {
        let evenLength = data.count - (data.count % 2)
        guard evenLength >= 2 else { return nil }
        let slice = data.prefix(evenLength)
        let raw = String(data: slice, encoding: encoding)
            ?? (evenLength >= 4 ? String(data: slice.dropLast(2), encoding: encoding) : nil)
        guard let raw else { return nil }
        return raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
    }
}

enum IPadShortNotePromoteCoordinator {
    @MainActor
    static func reconcileStalePromoteLocation(
        from oldURL: URL,
        to newURL: URL,
        didTrashOriginal: Bool = true,
        appLock: IPadAppLockController?
    ) {
        let oldStd = oldURL.standardizedFileURL
        let newStd = newURL.standardizedFileURL
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: newStd)
        IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: newStd)
        if didTrashOriginal {
            IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: oldStd)
            appLock?.reconcileLocationChange(from: oldStd, to: newStd)
            NotificationCenter.default.post(
                name: .leafspanDocumentLocationDidChange,
                object: nil,
                userInfo: ["oldURL": oldStd, "newURL": newStd]
            )
        } else {
            appLock?.inheritLockIfSourceLocked(sourceURL: oldStd, destinationURL: newStd)
        }
    }

    static func promoteTrashWarningMessage(detail: String?) -> String {
        let base = String(localized: "Promoted to Long Note, but the original short note could not be moved to Recently Deleted.")
        if let detail, !detail.isEmpty {
            return "\(base) (\(detail))"
        }
        return base
    }

    @MainActor
    @discardableResult
    static func performPromoteToLongNote(
        _ document: LeafspanDocument,
        selectImmediately: Bool = true,
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController? = nil,
        wasOneShotAuthorized: Bool = false,
        authorizedEpoch: UInt64? = nil
    ) async -> LeafspanDocument? {
        guard let currentRoot = workspace.root else { return nil }
        let expectedRoot = currentRoot.standardizedFileURL
        do {
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(for: document)
            let isProtectionAllowed: Bool = {
                guard let appLock else { return true }
                if appLock.isLocked { return false }
                if let authorizedEpoch, appLock.protectionEpoch != authorizedEpoch { return false }
                return wasOneShotAuthorized || !appLock.isNoteContentProtected(document.url)
            }()
            guard !Task.isCancelled,
                  LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                  isProtectionAllowed else {
                return nil
            }
            let isSourceLocked = !IPadLockedNotePrivacyPolicy.trashedLockedRelativePaths(
                for: document.url,
                isFolder: false,
                lockedPaths: workspace.lockedPathsForWidget
            ).isEmpty
            let report = try await IPadShortNoteService.promoteToLongNoteReportAsync(
                at: document.url,
                workspaceRoot: expectedRoot,
                isSourceLocked: isSourceLocked
            )
            let newURL = report.url
            guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
                reconcileStalePromoteLocation(
                    from: document.url,
                    to: newURL,
                    didTrashOriginal: report.didTrashOriginal,
                    appLock: appLock
                )
                return nil
            }
            let sourceNowProtected = appLock?.isNoteContentProtected(document.url) ?? false
            let shouldSelect = selectImmediately && !sourceNowProtected
            let promoted: LeafspanDocument
            if report.didTrashOriginal {
                promoted = workspace.applyRelocationState(of: document, to: newURL, selectImmediately: shouldSelect)
                appLock?.reconcileLocationChange(from: document.url, to: newURL)
                workspace.refreshTrashedItemCount()
            } else {
                workspace.registerCreatedDocument(at: newURL, kind: .markdown, selectImmediately: shouldSelect)
                appLock?.inheritLockIfSourceLocked(sourceURL: document.url, destinationURL: newURL)
                promoted = workspace.document(at: newURL) ?? LeafspanDocument(url: newURL, kind: .markdown, modifiedAt: Date())
                if !sourceNowProtected {
                    workspace.errorMessage = promoteTrashWarningMessage(detail: report.trashErrorMessage)
                }
            }
            AppReviewPromptPolicy.shared.recordPositiveMilestone()
            return promoted
        } catch is CancellationError {
            return nil
        } catch {
            if LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
               !(appLock?.isNoteContentProtected(document.url) ?? false) {
                workspace.setErrorMessage(error)
            }
            return nil
        }
    }
}
