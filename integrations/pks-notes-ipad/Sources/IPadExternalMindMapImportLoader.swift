import Foundation
import LeafspanShared
import OSLog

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
        let pdfs: [LeafspanImportedMindNodePDF]

        init(
            markdown: String,
            images: [LeafspanImportedXMindImage],
            pdfs: [LeafspanImportedMindNodePDF] = []
        ) {
            self.markdown = markdown
            self.images = images
            self.pdfs = pdfs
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
                let imported = try LeafspanMindNodeImport.importDocument(from: resolvedURL)
                let images = imported.images.map {
                    LeafspanImportedXMindImage(marker: $0.marker, stem: $0.stem, pngData: $0.pngData)
                }
                return LoadedDocument(
                    markdown: imported.markdown,
                    images: images,
                    pdfs: imported.pdfs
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
        pdfs: [LeafspanImportedMindNodePDF] = [],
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

            for pdf in pdfs where content.contains(pdf.marker) {
                guard let stored = LeafspanAttachmentImporter.storeAttachment(
                    pdf.pdfData,
                    for: destination,
                    in: effectiveRoot,
                    stem: pdf.stem,
                    fileExtension: "pdf",
                    deduplicateSameScopeContent: true,
                    fileManager: fileManager
                ) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                if !stored.deduplicated {
                    createdAttachmentURLs.append(stored.fileURL)
                }
                content = content.replacingOccurrences(of: pdf.marker, with: stored.relativePath)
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
