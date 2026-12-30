import LeafspanShared
import OSLog
import SwiftUI
import UIKit

enum IPadExternalMindMapImportLoader {
    enum LoadError: LocalizedError, Equatable {
        case unsupported
        case cloudPlaceholderNotDownloaded
        case cloudDownloadFailed(String)

        var errorDescription: String? {
            switch self {
            case .unsupported:
                return String(localized: "This mind map format is not yet available for direct import on iPad. Open it in Leafspan on Mac to convert it to editable Markdown.")
            case .cloudPlaceholderNotDownloaded:
                return String(localized: "This file is stored in iCloud and has not finished downloading.")
            case .cloudDownloadFailed(let detail):
                return detail
            }
        }
    }

    struct LoadedDocument: Equatable, Sendable {
        let markdown: String
        let images: [LeafspanImportedXMindImage]
    }

    private static let maxOPMLBytes = 5 * 1024 * 1024

    static func isSymbolicLink(at url: URL, fileManager: FileManager = .default) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            return true
        }
        if let attrs = try? fileManager.attributesOfItem(atPath: url.path),
           let type = attrs[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            return true
        }
        return false
    }

    static func itemExistsOrSymlink(at url: URL, fileManager: FileManager = .default) -> Bool {
        fileManager.fileExists(atPath: url.path)
            || isSymbolicLink(at: url, fileManager: fileManager)
            || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url, fileManager: fileManager)
    }

    static func loadMarkdown(from url: URL, fileManager: FileManager = .default) throws -> String {
        try loadDocument(from: url, fileManager: fileManager).markdown
    }

    static func loadDocument(from url: URL, fileManager: FileManager = .default) throws -> LoadedDocument {
        let targetURL = url.standardizedFileURL
        let ext = targetURL.pathExtension.lowercased()
        guard ext == "opml" || ext == "xmind" || ext == "mindnode" else {
            throw LoadError.unsupported
        }

        let scoped = targetURL.startAccessingSecurityScopedResource()
        defer {
            if scoped { targetURL.stopAccessingSecurityScopedResource() }
        }

        guard !isSymbolicLink(at: targetURL, fileManager: fileManager) else {
            throw symlinkError(forExtension: ext)
        }

        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: targetURL, fileManager: fileManager),
           !fileManager.fileExists(atPath: targetURL.path) {
            let downloadTarget = LeafspanCloudFileInspector.downloadTargetURL(for: targetURL, fileManager: fileManager)
            do {
                try fileManager.startDownloadingUbiquitousItem(at: downloadTarget)
            } catch {
                Logger(subsystem: "com.moretea.pks.notes", category: "cloud-import")
                    .error("startDownloadingUbiquitousItem failed for \(downloadTarget.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                throw LoadError.cloudDownloadFailed(error.localizedDescription)
            }
            throw LoadError.cloudPlaceholderNotDownloaded
        }

        switch ext {
        case "opml":
            if LeafspanCloudFileInspector.isDataless(targetURL) {
                let data = try IPadCoordinatedFileReader.readData(from: targetURL)
                guard data.count <= maxOPMLBytes else {
                    throw LeafspanOPMLMindMapImport.Failure.tooLarge
                }
                return LoadedDocument(
                    markdown: try LeafspanOPMLMindMapImport.markdown(from: data),
                    images: []
                )
            }
            return LoadedDocument(
                markdown: try LeafspanOPMLMindMapImport.markdown(from: targetURL),
                images: []
            )
        case "xmind":
            return try loadWithOptionalCoordination(at: targetURL) { resolvedURL in
                let imported = try LeafspanXMindImport.importDocument(from: resolvedURL)
                return LoadedDocument(markdown: imported.markdown, images: imported.images)
            }
        case "mindnode":
            return try loadWithOptionalCoordination(at: targetURL) { resolvedURL in
                LoadedDocument(
                    markdown: try LeafspanMindNodeImport.markdown(from: resolvedURL),
                    images: []
                )
            }
        default:
            throw LoadError.unsupported
        }
    }

    private static func symlinkError(forExtension ext: String) -> Error {
        switch ext {
        case "opml": return LeafspanOPMLMindMapImport.Failure.invalid
        case "xmind": return LeafspanXMindImport.Failure.malformed
        default: return LeafspanMindNodeImport.Failure.malformed
        }
    }

    private static func loadWithOptionalCoordination<T>(
        at url: URL,
        reader: (URL) throws -> T
    ) throws -> T {
        guard LeafspanCloudFileInspector.isDataless(url) else {
            return try reader(url)
        }
        let downloadTarget = LeafspanCloudFileInspector.downloadTargetURL(for: url)
        var triggerError: Error?
        do {
            try FileManager.default.startDownloadingUbiquitousItem(at: downloadTarget)
        } catch {
            triggerError = error
            Logger(subsystem: "com.moretea.pks.notes", category: "cloud-import")
                .error("startDownloadingUbiquitousItem failed for \(downloadTarget.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
        var coordinationError: NSError?
        var readResult: Result<T, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            readResult = Result {
                guard !isSymbolicLink(at: coordinatedURL),
                      !LeafspanCloudFileInspector.isDataless(coordinatedURL) else {
                    if let triggerError {
                        throw LoadError.cloudDownloadFailed(triggerError.localizedDescription)
                    }
                    throw LoadError.cloudPlaceholderNotDownloaded
                }
                return try reader(coordinatedURL)
            }
        }
        if let readResult {
            return try readResult.get()
        }
        if let coordinationError {
            throw coordinationError
        }
        if let triggerError {
            throw LoadError.cloudDownloadFailed(triggerError.localizedDescription)
        }
        throw LoadError.cloudPlaceholderNotDownloaded
    }

    static func importMarkdownToWorkspace(
        markdown: String,
        images: [LeafspanImportedXMindImage],
        destination: URL,
        workspaceRoot: URL?,
        fileManager: FileManager = .default
    ) throws {
        guard !isSymbolicLink(at: destination, fileManager: fileManager) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let effectiveRoot: URL
        if let workspaceRoot,
           case .success = LeafspanPathSecurity.validateContainedURL(
               destination,
               in: workspaceRoot.standardizedFileURL.resolvingSymlinksInPath(),
               allowSymlinks: false,
               fileManager: fileManager
           ) {
            effectiveRoot = workspaceRoot
        } else {
            effectiveRoot = destination.deletingLastPathComponent()
        }

        var content = markdown
        var createdAttachmentURLs: [URL] = []
        do {
            for image in images where content.contains(image.marker) {
                guard let stored = LeafspanAttachmentImporter.storeAttachment(
                    image.pngData,
                    for: destination,
                    in: effectiveRoot,
                    stem: image.stem,
                    fileExtension: "png",
                    deduplicateSameScopeContent: true,
                    fileManager: fileManager
                ) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                if !stored.deduplicated {
                    createdAttachmentURLs.append(stored.fileURL)
                }
                content = content.replacingOccurrences(of: image.marker, with: stored.relativePath)
            }

            let outcome = try LeafspanCoordinatedFileIO.coordinatedCreateExclusive(
                at: destination,
                fileManager: fileManager
            ) { handle, _ in
                try handle.write(contentsOf: Data(content.utf8))
            }
            switch outcome {
            case .created:
                return
            case .collision:
                throw CocoaError(.fileWriteFileExists)
            case .failed:
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            for attachmentURL in createdAttachmentURLs {
                try? LeafspanCoordinatedFileIO.coordinatedRemove(at: attachmentURL, fileManager: fileManager)
            }
            throw error
        }
    }
}

@MainActor
final class IPadExternalMindMapImportDraftCache {
    struct CachedDraft: Equatable {
        var markdown: String
        let baselineMarkdown: String
        let images: [LeafspanImportedXMindImage]
    }

    static let shared = IPadExternalMindMapImportDraftCache()
    private var draftsByURL: [URL: CachedDraft] = [:]

    func draft(for url: URL) -> CachedDraft? {
        draftsByURL[url.standardizedFileURL]
    }

    func save(
        markdown: String,
        baselineMarkdown: String,
        images: [LeafspanImportedXMindImage],
        for url: URL
    ) {
        let key = url.standardizedFileURL
        guard markdown != baselineMarkdown else {
            draftsByURL.removeValue(forKey: key)
            return
        }
        draftsByURL[key] = CachedDraft(
            markdown: markdown,
            baselineMarkdown: baselineMarkdown,
            images: images
        )
    }

    func clear(for url: URL) {
        draftsByURL.removeValue(forKey: url.standardizedFileURL)
    }

    func invalidateSubtree(url: URL) {
        let stdURL = url.standardizedFileURL
        let stdPath = stdURL.path
        let canonicalPath = stdURL.resolvingSymlinksInPath().standardizedFileURL.path
        let candidates = Set([stdPath, canonicalPath])
        let prefixes = candidates.map { $0 == "/" ? "/" : ($0.hasSuffix("/") ? $0 : $0 + "/") }

        let keysToRemove = draftsByURL.keys.filter { key in
            let keyPath = key.standardizedFileURL.path
            let keyCanonicalPath = key.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL.path
            return candidates.contains(keyPath)
                || candidates.contains(keyCanonicalPath)
                || prefixes.contains(where: { keyPath.hasPrefix($0) || keyCanonicalPath.hasPrefix($0) })
        }
        for key in keysToRemove {
            draftsByURL.removeValue(forKey: key)
        }
    }

    func clearAll() {
        draftsByURL.removeAll()
    }
}

enum IPadExternalMindMapImportPolicy {
    @MainActor
    static func performImportAsMarkdown(
        sourceURL: URL,
        markdown: String,
        images: [LeafspanImportedXMindImage],
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController,
        expectedRoot: URL? = nil
    ) async throws -> URL {
        guard !appLock.isLocked, !appLock.isNoteContentProtected(sourceURL) else {
            throw CocoaError(.fileReadNoPermission)
        }
        let resolvedExpectedRoot = (expectedRoot ?? workspace.root)?.standardizedFileURL
        guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, resolvedExpectedRoot) else {
            throw CancellationError()
        }
        let workspaceRoot = resolvedExpectedRoot

        var destination: URL?
        var lastError: Error?
        for _ in 0..<8 {
            guard !Task.isCancelled, !appLock.isLocked, !appLock.isNoteContentProtected(sourceURL),
                  LeafspanWorkspacePathUtilities.isSamePath(workspace.root, resolvedExpectedRoot) else {
                throw CancellationError()
            }
            let candidate = IPadExternalMindMapImportLoader.availableMarkdownDestination(nextTo: sourceURL)
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: candidate)
            IPadWorkspaceSaveLifecycle.invalidateAllCachesSubtree(at: candidate)
            do {
                try await Task.detached(priority: .userInitiated) {
                    try IPadExternalMindMapImportLoader.importMarkdownToWorkspace(
                        markdown: markdown,
                        images: images,
                        destination: candidate,
                        workspaceRoot: workspaceRoot
                    )
                }.value
                destination = candidate
                break
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                lastError = error
                continue
            }
        }
        guard let destination else {
            throw lastError ?? CocoaError(.fileWriteFileExists)
        }

        IPadExternalMindMapImportDraftCache.shared.clear(for: sourceURL)
        appLock.inheritLockIfSourceLocked(sourceURL: sourceURL, destinationURL: destination)
        guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, resolvedExpectedRoot) else {
            if Task.isCancelled {
                throw CancellationError()
            }
            return destination
        }
        guard !Task.isCancelled else {
            workspace.registerCreatedDocument(at: destination, kind: .markdown, selectImmediately: false)
            throw CancellationError()
        }
        let shouldSelect = !appLock.isLocked && !appLock.isNoteContentProtected(destination)
        workspace.registerCreatedDocument(at: destination, kind: .markdown, selectImmediately: shouldSelect)
        return destination
    }
}

struct ExternalMindMapImportView: View {
    private enum SourceFormat {
        case opml
        case xmind
        case mindNode
        case unsupported
    }

    let url: URL

    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appLock: IPadAppLockController
    @State private var markdown = ""
    @State private var loadedBaselineMarkdown = ""
    @State private var importedImages: [LeafspanImportedXMindImage] = []
    @State private var selectionRequest: Int?
    @State private var isLoaded = false
    @State private var isImporting = false
    @State private var importTask: Task<Void, Never>?
    @State private var loadError: String?
    @State private var importError: String?
    @State private var showsDiscardChangesDialog = false
    @State private var pendingDiscardAction: (() -> Void)?
    @State private var isDownloadingCloud = false
    @State private var downloadElapsedSeconds = 0
    @State private var downloadCancelledByUser = false
    @State private var reloadToken = 0

    private var hasPendingPreviewEdits: Bool {
        isLoaded && markdown != loadedBaselineMarkdown
    }

    private var sourceFormat: SourceFormat {
        switch url.pathExtension.lowercased() {
        case "opml":
            .opml
        case "xmind":
            .xmind
        case "mindnode":
            .mindNode
        default:
            .unsupported
        }
    }

    private var isImportable: Bool {
        sourceFormat != .unsupported
    }

    private var isContentProtected: Bool {
        appLock.isLocked || appLock.isNoteContentProtected(url)
    }

    private var lockedDocumentPlaceholder: LeafspanDocument {
        workspace.document(at: url)
            ?? LeafspanDocument(url: url, kind: LeafspanDocumentKind(url: url), modifiedAt: Date())
    }

    var body: some View {
        Group {
            if isContentProtected {
                IPadLockedNoteGateView(document: lockedDocumentPlaceholder)
            } else if isImportable {
                if let loadError {
                    ContentUnavailableView {
                        Label(
                            String(localized: "Unable to Import Mind Map"),
                            systemImage: "exclamationmark.triangle"
                        )
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button(String(localized: "Retry")) {
                            if hasPendingPreviewEdits {
                                pendingDiscardAction = {
                                    IPadExternalMindMapImportDraftCache.shared.clear(for: url)
                                    downloadCancelledByUser = false
                                    reloadToken += 1
                                }
                                showsDiscardChangesDialog = true
                            } else {
                                downloadCancelledByUser = false
                                reloadToken += 1
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("leafspan.mindmapImport.retry")
                    }
                    .accessibilityIdentifier("leafspan.mindmapImport.error")
                } else if isDownloadingCloud {
                    VStack(spacing: 14) {
                        ProgressView()
                            .controlSize(.large)
                        Text(String(localized: "Downloading from iCloud…"))
                            .font(.headline)
                        Text(
                            downloadElapsedSeconds > 0
                                ? String(format: String(localized: "Waiting for cloud download (%ds)…"), downloadElapsedSeconds)
                                : String(localized: "Check your connection if download does not start.")
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        Button(String(localized: "Cancel"), role: .cancel) {
                            downloadCancelledByUser = true
                            isDownloadingCloud = false
                            let cancelTarget = LeafspanCloudFileInspector.downloadTargetURL(for: url)
                            IPadCloudDownloadTracker.shared.cancel(for: cancelTarget)
                            if cancelTarget != url.standardizedFileURL {
                                IPadCloudDownloadTracker.shared.cancel(for: url)
                            }
                            loadError = String(localized: "Cloud download cancelled. Tap Retry to try again.")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("leafspan.mindmapImport.cancelDownload")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("leafspan.mindmapImport.downloading")
                } else if isLoaded {
                    IPadMindMapPreview(
                        markdown: $markdown,
                        selectionRequest: $selectionRequest,
                        onCommit: { transaction in
                            markdown = transaction.afterSource
                            selectionRequest = transaction.afterSelectionID
                        },
                        allowsExport: false
                    )
                } else {
                    ProgressView()
                        .controlSize(.large)
                }
            } else {
                ContentUnavailableView(
                    String(localized: "Mind Map Import"),
                    systemImage: "point.3.connected.trianglepath.dotted",
                    description: Text(
                        String(localized: "This mind map format is not yet available for direct import on iPad. Open it in Leafspan on Mac to convert it to editable Markdown.")
                    )
                )
            }
        }
        .task(id: "\(url.standardizedFileURL.path)#\(reloadToken)#\(isContentProtected)") {
            guard !isContentProtected else {
                clearLoadedPreviewState()
                return
            }
            guard isImportable else { return }
            isLoaded = false
            loadError = nil
            isDownloadingCloud = false
            downloadElapsedSeconds = 0
            downloadCancelledByUser = false
            selectionRequest = nil

            if let cached = IPadExternalMindMapImportDraftCache.shared.draft(for: url) {
                markdown = cached.markdown
                loadedBaselineMarkdown = cached.baselineMarkdown
                importedImages = cached.images
                isLoaded = true
                return
            }

            do {
                let targetURL = url
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try IPadExternalMindMapImportLoader.loadDocument(from: targetURL)
                }.value
                guard !Task.isCancelled, !appLock.isNoteContentProtected(url) else {
                    if appLock.isNoteContentProtected(url) { clearLoadedPreviewState() }
                    return
                }
                markdown = loaded.markdown
                loadedBaselineMarkdown = loaded.markdown
                importedImages = loaded.images
                isLoaded = true
            } catch IPadExternalMindMapImportLoader.LoadError.cloudPlaceholderNotDownloaded {
                guard !Task.isCancelled, !downloadCancelledByUser, !appLock.isNoteContentProtected(url) else {
                    if appLock.isNoteContentProtected(url) { clearLoadedPreviewState() }
                    return
                }
                await waitForCloudPlaceholderAndReload()
            } catch {
                guard !Task.isCancelled, !appLock.isNoteContentProtected(url) else {
                    if appLock.isNoteContentProtected(url) { clearLoadedPreviewState() }
                    return
                }
                markdown = ""
                loadedBaselineMarkdown = ""
                importedImages = []
                loadError = error.localizedDescription
            }
        }
        .onChange(of: markdown) { _, newValue in
            guard isLoaded, !isContentProtected else { return }
            IPadExternalMindMapImportDraftCache.shared.save(
                markdown: newValue,
                baselineMarkdown: loadedBaselineMarkdown,
                images: importedImages,
                for: url
            )
        }
        .toolbar {
            if !isContentProtected, isImportable, isLoaded, loadError == nil {
                if hasPendingPreviewEdits {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive) {
                            pendingDiscardAction = {
                                IPadExternalMindMapImportDraftCache.shared.clear(for: url)
                                markdown = loadedBaselineMarkdown
                            }
                            showsDiscardChangesDialog = true
                        } label: {
                            Text(String(localized: "Discard Edits"))
                        }
                        .disabled(isImporting)
                        .accessibilityIdentifier("leafspan.mindmapImport.discardEdits")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Text(String(localized: "Edited"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("leafspan.mindmapImport.editedBadge")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        importAsMarkdown()
                    } label: {
                        Label(
                            String(localized: "Import as Markdown"),
                            systemImage: "square.and.arrow.down"
                        )
                    }
                    .disabled(isImporting)
                    .accessibilityIdentifier("leafspan.mindmapImport.importAsMarkdown")
                }
            }
        }
        .confirmationDialog(
            String(localized: "Discard Preview Edits?"),
            isPresented: $showsDiscardChangesDialog,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Discard"), role: .destructive) {
                let action = pendingDiscardAction
                pendingDiscardAction = nil
                action?()
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                pendingDiscardAction = nil
            }
        } message: {
            Text(String(localized: "Unsaved changes to this mind map preview have not been imported as Markdown yet."))
        }
        .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
            if isContentProtected {
                importTask?.cancel()
                importTask = nil
                isImporting = false
                clearLoadedPreviewState()
            }
        }
        .onChange(of: appLock.isLocked) { _, isLocked in
            if isLocked {
                importTask?.cancel()
                importTask = nil
                isImporting = false
                IPadExternalMindMapImportDraftCache.shared.clearAll()
                clearLoadedPreviewState()
            }
        }
        .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
            importTask?.cancel()
            importTask = nil
            isImporting = false
        }
        .onDisappear {
            importTask?.cancel()
            importTask = nil
            isImporting = false
        }
        .alert(
            String(localized: "Unable to Import Mind Map"),
            isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                importError = nil
            }
        } message: {
            Text(importError ?? "")
        }
    }

    private func clearLoadedPreviewState() {
        markdown = ""
        loadedBaselineMarkdown = ""
        importedImages = []
        selectionRequest = nil
        isLoaded = false
        isDownloadingCloud = false
        downloadElapsedSeconds = 0
        loadError = nil
        importError = nil
        showsDiscardChangesDialog = false
        pendingDiscardAction = nil
    }

    private func waitForCloudPlaceholderAndReload() async {
        isDownloadingCloud = true
        let targetURL = url.standardizedFileURL
        let expectedRoot = workspace.root?.standardizedFileURL
        let maxWaitSeconds = 30
        for tick in 0..<(maxWaitSeconds * 2) {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, !downloadCancelledByUser, !appLock.isNoteContentProtected(url),
                  LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
                isDownloadingCloud = false
                if appLock.isNoteContentProtected(url) { clearLoadedPreviewState() }
                return
            }
            downloadElapsedSeconds = (tick + 1) / 2
            let stillEvicted = await Task.detached(priority: .utility) {
                LeafspanCloudFileInspector.hasEvictedPlaceholder(at: targetURL)
                    || LeafspanCloudFileInspector.isDataless(targetURL)
            }.value
            if !stillEvicted {
                isDownloadingCloud = false
                guard !Task.isCancelled, !appLock.isNoteContentProtected(url) else {
                    if appLock.isNoteContentProtected(url) { clearLoadedPreviewState() }
                    return
                }
                do {
                    let loaded = try await Task.detached(priority: .userInitiated) {
                        try IPadExternalMindMapImportLoader.loadDocument(from: targetURL)
                    }.value
                    guard !Task.isCancelled, !appLock.isNoteContentProtected(url),
                          LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
                        if appLock.isNoteContentProtected(url) { clearLoadedPreviewState() }
                        return
                    }
                    markdown = loaded.markdown
                    loadedBaselineMarkdown = loaded.markdown
                    importedImages = loaded.images
                    isLoaded = true
                    return
                } catch {
                    guard !Task.isCancelled, !appLock.isNoteContentProtected(url),
                          LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
                        if appLock.isNoteContentProtected(url) { clearLoadedPreviewState() }
                        return
                    }
                    markdown = ""
                    loadedBaselineMarkdown = ""
                    importedImages = []
                    loadError = error.localizedDescription
                    return
                }
            }
        }
        isDownloadingCloud = false
        guard !Task.isCancelled, !appLock.isNoteContentProtected(url) else {
            if appLock.isNoteContentProtected(url) { clearLoadedPreviewState() }
            return
        }
        loadError = IPadExternalMindMapImportLoader.LoadError.cloudPlaceholderNotDownloaded.errorDescription
    }

    private func importAsMarkdown() {
        guard !isImporting, !isContentProtected else { return }
        isImporting = true
        let content = markdown
        let images = importedImages
        let sourceURL = url
        let expectedRoot = workspace.root?.standardizedFileURL
        importTask?.cancel()
        importTask = Task {
            defer {
                isImporting = false
                importTask = nil
            }
            do {
                let destination = try await IPadExternalMindMapImportPolicy.performImportAsMarkdown(
                    sourceURL: sourceURL,
                    markdown: content,
                    images: images,
                    workspace: workspace,
                    appLock: appLock,
                    expectedRoot: expectedRoot
                )
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
                    return
                }
                if !appLock.isNoteContentProtected(destination),
                   workspace.selectedDocument?.url.standardizedFileURL.path
                        != destination.standardizedFileURL.path {
                    throw CocoaError(.fileReadUnknown)
                }
                importError = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      !appLock.isNoteContentProtected(sourceURL),
                      LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
                    return
                }
                importError = error.localizedDescription
            }
        }
    }
}

extension IPadExternalMindMapImportLoader {
    static func availableMarkdownDestination(
        nextTo url: URL,
        fileManager: FileManager = .default
    ) -> URL {
        let directory = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent

        let direct = directory
            .appendingPathComponent(stem)
            .appendingPathExtension("md")
        guard itemExistsOrSymlink(at: direct, fileManager: fileManager) else {
            return direct
        }

        let imported = directory
            .appendingPathComponent(stem + " Imported")
            .appendingPathExtension("md")
        guard itemExistsOrSymlink(at: imported, fileManager: fileManager) else {
            return imported
        }

        var suffix = 2
        while true {
            let candidate = directory
                .appendingPathComponent(stem + " Imported " + String(suffix))
                .appendingPathExtension("md")
            if !itemExistsOrSymlink(at: candidate, fileManager: fileManager) {
                return candidate
            }
            suffix += 1
        }
    }
}

