import Foundation
import LeafspanShared

enum IPadShareInboxService {
    private static let signatureLock = NSLock()
    private static let drainLock = NSLock()
    private static var lastFoldersSignature: String?

    struct DrainResult: Sendable {
        let importedURLs: [URL]
        let quarantinedCount: Int
        let lastErrorMessage: String?

        init(
            importedURLs: [URL],
            quarantinedCount: Int = 0,
            lastErrorMessage: String? = nil
        ) {
            self.importedURLs = importedURLs
            self.quarantinedCount = quarantinedCount
            self.lastErrorMessage = lastErrorMessage
        }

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
        drainLock.lock()
        defer { drainLock.unlock() }
        guard let containerURL else { return DrainResult(importedURLs: []) }
        let items = LeafspanShareImportSharedStore.loadInbox(from: containerURL)
        guard !items.isEmpty else { return DrainResult(importedURLs: []) }

        let fm = FileManager.default
        var drainedIDs = Set<String>()
        var permanentFailedIDs = Set<String>()
        var transientFailedIDs = Set<String>()
        var importedURLs: [URL] = []
        var lastError: String?

        for item in items {
            let sourceURL = LeafspanShareImportSharedStore.payloadURL(for: item, in: containerURL)
            if (try? fm.attributesOfItem(atPath: sourceURL.path)[.type] as? FileAttributeType) == .typeSymbolicLink {
                permanentFailedIDs.insert(item.id)
                lastError = String(localized: "Some shared items could not be imported and were moved to quarantine.")
                continue
            }
            guard fm.fileExists(atPath: sourceURL.path) else {
                permanentFailedIDs.insert(item.id)
                continue
            }
            guard let safeFolder = LeafspanShareImportSharedStore.sanitizedRelativeFolderPath(item.targetFolderRelativePath) else {
                permanentFailedIDs.insert(item.id)
                lastError = String(localized: "Some shared items could not be imported and were moved to quarantine.")
                continue
            }
            let destinationDir = safeFolder.isEmpty
                ? workspaceRoot
                : workspaceRoot.appendingPathComponent(safeFolder, isDirectory: true)
            do {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: destinationDir.path, isDirectory: &isDir) {
                    guard isDir.boolValue else {
                        permanentFailedIDs.insert(item.id)
                        lastError = String(localized: "Some shared items could not be imported and were moved to quarantine.")
                        continue
                    }
                } else {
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
                lastError = error.localizedDescription
                if isPermanentFailure(error) {
                    permanentFailedIDs.insert(item.id)
                } else {
                    transientFailedIDs.insert(item.id)
                }
            }
        }

        if !drainedIDs.isEmpty {
            try? LeafspanShareImportSharedStore.removeItems(ids: drainedIDs, in: containerURL)
        }
        var quarantinedCount = 0
        if !permanentFailedIDs.isEmpty || !transientFailedIDs.isEmpty {
            let outcome = try? LeafspanShareImportSharedStore.recordFailedAttempts(
                permanentIDs: permanentFailedIDs,
                transientIDs: transientFailedIDs,
                in: containerURL
            )
            quarantinedCount = outcome?.quarantinedIDs.count ?? 0
        }
        return DrainResult(
            importedURLs: importedURLs,
            quarantinedCount: quarantinedCount,
            lastErrorMessage: quarantinedCount > 0 ? lastError : nil
        )
    }

    private static func isPermanentFailure(_ error: Error) -> Bool {
        if let safeError = error as? LeafspanSafeCopyError {
            switch safeError {
            case .symlinkNotAllowed:
                return true
            case .cloudPlaceholderNotDownloaded, .destinationAlreadyExists:
                return false
            }
        }
        if error is LeafspanPathSecurityError {
            return true
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            let code = CocoaError.Code(rawValue: nsError.code)
            return code == .fileWriteInvalidFileName || code == .fileNoSuchFile || code == .fileReadNoSuchFile
        }
        return false
    }
}
