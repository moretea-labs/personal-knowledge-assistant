import LeafspanShared
import SwiftUI
import UIKit

@MainActor
final class IPadExternalMindMapImportDraftCache {
    struct CachedDraft: Equatable {
        var markdown: String
        let baselineMarkdown: String
        let images: [LeafspanImportedXMindImage]
        let pdfs: [LeafspanImportedMindNodePDF]

        init(
            markdown: String,
            baselineMarkdown: String,
            images: [LeafspanImportedXMindImage],
            pdfs: [LeafspanImportedMindNodePDF] = []
        ) {
            self.markdown = markdown
            self.baselineMarkdown = baselineMarkdown
            self.images = images
            self.pdfs = pdfs
        }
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
        pdfs: [LeafspanImportedMindNodePDF] = [],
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
            images: images,
            pdfs: pdfs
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
        pdfs: [LeafspanImportedMindNodePDF] = [],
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
                        pdfs: pdfs,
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
    @State private var importedPDFs: [LeafspanImportedMindNodePDF] = []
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
                importedPDFs = cached.pdfs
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
                importedPDFs = loaded.pdfs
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
                importedPDFs = []
                loadError = error.localizedDescription
            }
        }
        .onChange(of: markdown) { _, newValue in
            guard isLoaded, !isContentProtected else { return }
            IPadExternalMindMapImportDraftCache.shared.save(
                markdown: newValue,
                baselineMarkdown: loadedBaselineMarkdown,
                images: importedImages,
                pdfs: importedPDFs,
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
        importedPDFs = []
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
                    importedPDFs = loaded.pdfs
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
                    importedPDFs = []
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
        let pdfs = importedPDFs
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
                    pdfs: pdfs,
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

