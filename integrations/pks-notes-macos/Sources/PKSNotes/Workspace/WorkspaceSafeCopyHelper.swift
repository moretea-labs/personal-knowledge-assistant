import Darwin
import Foundation
import LeafspanShared

/// Validates and hydrates regular files, `.leafnote` bundles, and folders
/// before copying inside a macOS workspace, rejecting symlinks and evicted
/// iCloud placeholders before any destination bytes are written.
enum WorkspaceSafeCopyHelper {
    static func hydrateAndValidateSource(
        _ target: URL,
        isDirectory: Bool
    ) async throws {
        if isDirectory {
            let hydrationTargets = try await Task.detached(priority: .userInitiated) {
                try collectDirectoryHydrationTargets(at: target)
            }.value
            for entryURL in hydrationTargets {
                try Task.checkCancellation()
                try await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(entryURL)
            }
        } else {
            try await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(target)
        }
    }

    static func collectDirectoryHydrationTargets(at directory: URL) throws -> [URL] {
        let fm = FileManager.default
        if LeafspanPathSecurity.isSymbolicLink(at: directory, fileManager: fm) {
            throw LeafspanSafeCopyError.symlinkNotAllowed(directory.lastPathComponent)
        }
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else {
            return []
        }
        var targets: [URL] = []
        var seenPaths = Set<String>()
        for case let entryURL as URL in enumerator {
            if LeafspanPathSecurity.isSymbolicLink(at: entryURL, fileManager: fm) {
                throw LeafspanSafeCopyError.symlinkNotAllowed(entryURL.lastPathComponent)
            }
            guard LeafspanCloudFileInspector.isDataless(entryURL) else { continue }
            let logicalURL: URL
            if let logicalName = LeafspanCloudFileInspector.logicalFilename(
                forEvictedPlaceholderNamed: entryURL.lastPathComponent
            ) {
                logicalURL = entryURL
                    .deletingLastPathComponent()
                    .appendingPathComponent(logicalName, isDirectory: false)
                    .standardizedFileURL
            } else {
                logicalURL = entryURL.standardizedFileURL
            }
            if seenPaths.insert(logicalURL.path).inserted {
                targets.append(logicalURL)
            }
        }
        return targets
    }

    static func copyFailureReason(for error: Error) -> String {
        if let safeCopyError = error as? LeafspanSafeCopyError {
            switch safeCopyError {
            case .symlinkNotAllowed(let name):
                return "\(AppLanguage.current.text("Symbolic links cannot be copied into the workspace.")) (\(name))"
            case .cloudPlaceholderNotDownloaded:
                return AppLanguage.current.text("This file is stored in iCloud and has not finished downloading.")
            case .destinationAlreadyExists:
                return AppLanguage.current.text("The destination already contains an item with this name.")
            }
        }
        return error.localizedDescription
    }
}
