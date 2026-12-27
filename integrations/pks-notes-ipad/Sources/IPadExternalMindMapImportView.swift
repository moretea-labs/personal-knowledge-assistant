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
                return try LeafspanOPMLMindMapImport.markdown(from: data)
            }
            return try LeafspanOPMLMindMapImport.markdown(from: targetURL)
        case "xmind":
            return try loadWithOptionalCoordination(at: targetURL) { resolvedURL in
                try LeafspanXMindImport.markdown(from: resolvedURL)
            }
        case "mindnode":
            return try loadWithOptionalCoordination(at: targetURL) { resolvedURL in
                try LeafspanMindNodeImport.markdown(from: resolvedURL)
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

    private static func loadWithOptionalCoordination(
        at url: URL,
        reader: (URL) throws -> String
    ) throws -> String {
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
        var readResult: Result<String, Error>?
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
    @State private var markdown = ""
    @State private var selectionRequest: Int?
    @State private var isLoaded = false
    @State private var isImporting = false
    @State private var loadError: String?
    @State private var importError: String?
    @State private var isDownloadingCloud = false
    @State private var downloadElapsedSeconds = 0
    @State private var downloadCancelledByUser = false
    @State private var reloadToken = 0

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

    var body: some View {
        Group {
            if isImportable {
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
                            downloadCancelledByUser = false
                            reloadToken += 1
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
                            IPadCloudDownloadTracker.shared.cancel(for: url)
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
                        }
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
        .task(id: "\(url.standardizedFileURL.path)#\(reloadToken)") {
            guard isImportable else { return }
            isLoaded = false
            loadError = nil
            isDownloadingCloud = false
            downloadElapsedSeconds = 0
            downloadCancelledByUser = false
            selectionRequest = nil

            do {
                let targetURL = url
                let parsedMarkdown = try await Task.detached(priority: .userInitiated) {
                    try IPadExternalMindMapImportLoader.loadMarkdown(from: targetURL)
                }.value
                guard !Task.isCancelled else { return }
                markdown = parsedMarkdown
                isLoaded = true
            } catch IPadExternalMindMapImportLoader.LoadError.cloudPlaceholderNotDownloaded {
                guard !Task.isCancelled, !downloadCancelledByUser else { return }
                await waitForCloudPlaceholderAndReload()
            } catch {
                guard !Task.isCancelled else { return }
                markdown = ""
                loadError = error.localizedDescription
            }
        }
        .toolbar {
            if isImportable, isLoaded, loadError == nil {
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

    private func waitForCloudPlaceholderAndReload() async {
        isDownloadingCloud = true
        let targetURL = url.standardizedFileURL
        let maxWaitSeconds = 30
        for tick in 0..<(maxWaitSeconds * 2) {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, !downloadCancelledByUser else {
                isDownloadingCloud = false
                return
            }
            downloadElapsedSeconds = (tick + 1) / 2
            let stillEvicted = await Task.detached(priority: .utility) {
                LeafspanCloudFileInspector.hasEvictedPlaceholder(at: targetURL)
                    || LeafspanCloudFileInspector.isDataless(targetURL)
            }.value
            if !stillEvicted {
                isDownloadingCloud = false
                do {
                    let parsedMarkdown = try await Task.detached(priority: .userInitiated) {
                        try IPadExternalMindMapImportLoader.loadMarkdown(from: targetURL)
                    }.value
                    guard !Task.isCancelled else { return }
                    markdown = parsedMarkdown
                    isLoaded = true
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    markdown = ""
                    loadError = error.localizedDescription
                    return
                }
            }
        }
        isDownloadingCloud = false
        loadError = IPadExternalMindMapImportLoader.LoadError.cloudPlaceholderNotDownloaded.errorDescription
    }

    private func importAsMarkdown() {
        guard !isImporting else { return }
        isImporting = true
        let destination = availableMarkdownDestination()
        let content = markdown
        Task {
            defer { isImporting = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    guard !IPadExternalMindMapImportLoader.isSymbolicLink(at: destination) else {
                        throw CocoaError(.fileWriteNoPermission)
                    }
                    try LeafspanCoordinatedFileIO.coordinatedWrite(Data(content.utf8), to: destination)
                }.value
                guard !Task.isCancelled else { return }
                workspace.registerCreatedDocument(at: destination, kind: .markdown, selectImmediately: true)
                guard workspace.selectedDocument?.url.standardizedFileURL.path
                        == destination.standardizedFileURL.path else {
                    throw CocoaError(.fileReadUnknown)
                }
                importError = nil
            } catch {
                guard !Task.isCancelled else { return }
                importError = error.localizedDescription
            }
        }
    }

    private func availableMarkdownDestination() -> URL {
        IPadExternalMindMapImportLoader.availableMarkdownDestination(nextTo: url)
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

