import Foundation
import LeafspanShared

enum IPadLibraryDropAction: Equatable {
    case move(sourceURL: URL)
    case importExternal(sourceURL: URL)
    case ignored
}

enum IPadLibraryDropPolicy {
    static func deduplicatedURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        result.reserveCapacity(urls.count)
        for url in urls {
            let key = url.standardizedFileURL.resolvingSymlinksInPath().path
            if seen.insert(key).inserted {
                result.append(url)
            }
        }
        return result
    }

    static func classify(
        droppedURL: URL,
        destinationFolder: URL,
        workspaceRoot: URL
    ) -> IPadLibraryDropAction {
        guard droppedURL.isFileURL else { return .ignored }
        guard !LeafspanPathSecurity.isSymbolicLink(at: droppedURL) else { return .ignored }

        let srcStd = droppedURL.standardizedFileURL.resolvingSymlinksInPath()
        let dstStd = destinationFolder.standardizedFileURL.resolvingSymlinksInPath()
        let rootStd = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()

        if LeafspanWorkspacePathUtilities.isDescendant(srcStd, ofFolder: rootStd) {
            if srcStd.path == dstStd.path {
                return .ignored
            }
            if srcStd.deletingLastPathComponent().path == dstStd.path {
                return .ignored
            }
            if LeafspanWorkspacePathUtilities.isDescendant(dstStd, ofFolder: srcStd) {
                return .ignored
            }
            return .move(sourceURL: droppedURL)
        }

        let kind = LeafspanDocumentKind(url: droppedURL)
        guard kind.opensInsideLeafspan else { return .ignored }
        return .importExternal(sourceURL: droppedURL)
    }

    static func fallbackDocument(for sourceURL: URL) -> LeafspanDocument {
        var isDir: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDir)
        return LeafspanDocument(
            url: sourceURL,
            kind: LeafspanDocumentKind(url: sourceURL, isDirectory: isDir.boolValue)
        )
    }

    static func summaryToast(
        movedCount: Int,
        importedCount: Int,
        destinationName: String
    ) -> String? {
        if movedCount > 0 && importedCount == 0 {
            return movedCount == 1
                ? String(format: String(localized: "Moved 1 item to %@"), destinationName)
                : String(format: String(localized: "Moved %d items to %@"), movedCount, destinationName)
        }
        if importedCount > 0 && movedCount == 0 {
            return importedCount == 1
                ? String(format: String(localized: "Imported 1 item to %@"), destinationName)
                : String(format: String(localized: "Imported %d items to %@"), importedCount, destinationName)
        }
        if movedCount > 0 && importedCount > 0 {
            return String(format: String(localized: "Moved %d and imported %d items to %@"), movedCount, importedCount, destinationName)
        }
        return nil
    }

    static func droppedFeedbackToast(
        movedCount: Int,
        importedCount: Int,
        failedImportCount: Int,
        ignoredCount: Int,
        destinationName: String
    ) -> String? {
        if let summary = summaryToast(
            movedCount: movedCount,
            importedCount: importedCount,
            destinationName: destinationName
        ) {
            return summary
        }
        if failedImportCount > 0 {
            return failedImportCount == 1
                ? String(localized: "1 item could not be imported")
                : String(format: String(localized: "%d items could not be imported"), failedImportCount)
        }
        if ignoredCount > 0 {
            return ignoredCount == 1
                ? String(localized: "Item skipped (already here or unsupported)")
                : String(format: String(localized: "%d items skipped (already here or unsupported)"), ignoredCount)
        }
        return nil
    }
}
