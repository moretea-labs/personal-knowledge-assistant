import Foundation
import LeafspanShared

enum IPadShareInboxService {
    private static let signatureLock = NSLock()
    private static var lastFoldersSignature: String?

    struct DrainResult: Sendable {
        let importedURLs: [URL]
        var importedCount: Int { importedURLs.count }
        var lastImportedURL: URL? { importedURLs.last }
    }

    static func syncFoldersSnapshot(folders: [LeafspanDocument], workspaceRoot: URL) {
        let rootPath = workspaceRoot.standardizedFileURL.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let workspaceName = workspaceRoot.lastPathComponent

        var options: [LeafspanShareFolderOption] = []
        var seen = Set<String>()
        for folder in folders {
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

        let signature = workspaceName + "\u{1D}" + options.map(\.relativePath).joined(separator: "\u{1E}")
        signatureLock.lock()
        let unchanged = (signature == lastFoldersSignature)
        if !unchanged {
            lastFoldersSignature = signature
        }
        signatureLock.unlock()
        guard !unchanged else { return }

        let snapshot = LeafspanShareFoldersSnapshot(
            updatedAt: Date(),
            workspaceName: workspaceName,
            folders: options
        )
        try? LeafspanShareImportSharedStore.saveFoldersSnapshot(snapshot)
    }

    static func drainInboxInBackground(workspaceRoot: URL) async -> DrainResult {
        await Task.detached(priority: .utility) {
            drainInbox(workspaceRoot: workspaceRoot)
        }.value
    }

    static func drainInbox(
        workspaceRoot: URL,
        containerURL: URL? = LeafspanShareImportSharedStore.containerURL()
    ) -> DrainResult {
        guard let containerURL else { return DrainResult(importedURLs: []) }
        let items = LeafspanShareImportSharedStore.loadInbox(from: containerURL)
        guard !items.isEmpty else { return DrainResult(importedURLs: []) }

        let fm = FileManager.default
        var drainedIDs = Set<String>()
        var importedURLs: [URL] = []

        for item in items {
            let sourceURL = LeafspanShareImportSharedStore.payloadURL(for: item, in: containerURL)
            guard fm.fileExists(atPath: sourceURL.path) else {
                drainedIDs.insert(item.id)
                continue
            }
            let safeFolder = LeafspanShareImportSharedStore.sanitizedRelativeFolderPath(item.targetFolderRelativePath) ?? ""
            let destinationDir: URL
            if safeFolder.isEmpty {
                destinationDir = workspaceRoot
            } else {
                destinationDir = workspaceRoot.appendingPathComponent(safeFolder, isDirectory: true)
            }
            do {
                if !fm.fileExists(atPath: destinationDir.path) {
                    try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
                }
                let ext = sourceURL.pathExtension
                let baseName = LeafspanShareImportSharedStore.sanitizedFilename(
                    item.displayName,
                    fallback: sourceURL.deletingPathExtension().lastPathComponent
                )
                let destination = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
                    directory: destinationDir,
                    baseName: baseName,
                    pathExtension: ext
                )
                try LeafspanSafeFileCopier.copyItemSafely(
                    from: sourceURL,
                    to: destination,
                    workspaceRoot: workspaceRoot
                )
                drainedIDs.insert(item.id)
                importedURLs.append(destination)
            } catch {
                // Keep item in inbox to retry on next foreground activation.
                continue
            }
        }

        if !drainedIDs.isEmpty {
            try? LeafspanShareImportSharedStore.removeItems(ids: drainedIDs, in: containerURL)
        }
        return DrainResult(importedURLs: importedURLs)
    }
}
