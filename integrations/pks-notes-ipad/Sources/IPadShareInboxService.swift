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

    private enum SingleDrainOutcome {
        case imported(URL)
        case permanentFailure(String?)
        case transientFailure(String)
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
        var quarantineError: String?
        var lastTransientError: String?
        var cleanupError: String?

        for item in items {
            switch drainSingleItem(item, workspaceRoot: workspaceRoot, containerURL: containerURL, fileManager: fm) {
            case .imported(let destination):
                drainedIDs.insert(item.id)
                importedURLs.append(destination)
            case .permanentFailure(let message):
                permanentFailedIDs.insert(item.id)
                if let message { quarantineError = message }
            case .transientFailure(let message):
                transientFailedIDs.insert(item.id)
                lastTransientError = message
            }
        }

        if !drainedIDs.isEmpty {
            do {
                try LeafspanShareImportSharedStore.removeItems(ids: drainedIDs, in: containerURL)
            } catch {
                cleanupError = error.localizedDescription
            }
        }
        var quarantinedCount = 0
        if !permanentFailedIDs.isEmpty || !transientFailedIDs.isEmpty {
            do {
                let outcome = try LeafspanShareImportSharedStore.recordFailedAttempts(
                    permanentIDs: permanentFailedIDs,
                    transientIDs: transientFailedIDs,
                    in: containerURL
                )
                quarantinedCount = outcome.quarantinedIDs.count
            } catch {
                cleanupError = cleanupError ?? error.localizedDescription
            }
        }
        let surfacedError = cleanupError ?? (quarantinedCount > 0 ? (quarantineError ?? lastTransientError) : nil)
        return DrainResult(
            importedURLs: importedURLs,
            quarantinedCount: quarantinedCount,
            lastErrorMessage: surfacedError
        )
    }

    private static func drainSingleItem(
        _ item: LeafspanShareInboxItem,
        workspaceRoot: URL,
        containerURL: URL,
        fileManager fm: FileManager
    ) -> SingleDrainOutcome {
        let sourceURL = LeafspanShareImportSharedStore.payloadURL(for: item, in: containerURL)
        let quarantineMessage = String(localized: "Some shared items could not be imported and were moved to quarantine.")
        if (try? fm.attributesOfItem(atPath: sourceURL.path)[.type] as? FileAttributeType) == .typeSymbolicLink {
            return .permanentFailure(quarantineMessage)
        }
        guard fm.fileExists(atPath: sourceURL.path) else {
            return .permanentFailure(nil)
        }
        guard let safeFolder = LeafspanShareImportSharedStore.sanitizedRelativeFolderPath(item.targetFolderRelativePath) else {
            return .permanentFailure(quarantineMessage)
        }
        let destinationDir = safeFolder.isEmpty
            ? workspaceRoot
            : workspaceRoot.appendingPathComponent(safeFolder, isDirectory: true)
        do {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: destinationDir.path, isDirectory: &isDir) {
                guard isDir.boolValue else {
                    return .permanentFailure(quarantineMessage)
                }
            } else {
                try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
            }
            let ext = sourceURL.pathExtension
            let fallbackBaseName = LeafspanShareImportSharedStore.normalizedBaseName(
                sourceURL.deletingPathExtension().lastPathComponent,
                pathExtension: ext,
                fallback: "item"
            )
            let baseName = LeafspanShareImportSharedStore.normalizedBaseName(
                item.displayName,
                pathExtension: ext,
                fallback: fallbackBaseName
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
            return .imported(destination)
        } catch {
            return isPermanentFailure(error)
                ? .permanentFailure(error.localizedDescription)
                : .transientFailure(error.localizedDescription)
        }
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
