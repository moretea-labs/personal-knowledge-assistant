import Foundation
import LeafspanShared

enum IPadWorkspaceRelocationHelper {
    struct ReconciledCollections {
        let openTabs: [LeafspanDocument]
        let recentPaths: [String]
        let favoriteLocators: Set<String>?
    }

    static func reconcileLocationCollections(
        oldURL: URL,
        newURL: URL?,
        openTabs: [LeafspanDocument],
        recentPaths: [String],
        favoriteLocators: Set<String>,
        relativeLocator: (URL) -> String?
    ) -> ReconciledCollections {
        let oldStd = oldURL.standardizedFileURL
        let oldPath = oldStd.path
        let newStd = newURL?.standardizedFileURL
        let newPath = newStd?.path

        let updatedTabs = openTabs.compactMap { tab -> LeafspanDocument? in
            guard let migrated = LeafspanWorkspacePathUtilities.rebasedURL(
                for: tab.url,
                oldRoot: oldStd,
                newRoot: newStd
            ) else {
                return nil
            }
            if migrated.path == tab.url.standardizedFileURL.path {
                return tab
            }
            return LeafspanDocument(url: migrated, kind: tab.kind, children: tab.children, modifiedAt: Date())
        }

        var updatedRecents: [String] = []
        var seenRecent = Set<String>()
        for path in recentPaths {
            if let resolved = LeafspanWorkspacePathUtilities.rebasedPath(
                path,
                oldRootPath: oldPath,
                newRootPath: newPath
            ), seenRecent.insert(resolved).inserted {
                updatedRecents.append(resolved)
            }
        }

        var updatedFavorites: Set<String>?
        if let oldLoc = relativeLocator(oldStd) {
            let newLoc = newStd.flatMap { relativeLocator($0) }
            let nextFavs = Set(
                favoriteLocators.compactMap {
                    LeafspanWorkspacePathUtilities.rebasedLocator($0, oldLocator: oldLoc, newLocator: newLoc)
                }
            )
            if nextFavs != favoriteLocators {
                updatedFavorites = nextFavs
            }
        }

        return ReconciledCollections(
            openTabs: updatedTabs,
            recentPaths: updatedRecents,
            favoriteLocators: updatedFavorites
        )
    }

    static func creationDirectory(root: URL?, selectedDocument: LeafspanDocument?) -> URL? {
        guard let root else { return nil }
        let rootPath = root.standardizedFileURL.path
        if let selected = selectedDocument {
            let dir = selected.kind == .folder ? selected.url : selected.url.deletingLastPathComponent()
            let dirPath = dir.standardizedFileURL.path
            if dirPath == rootPath || dirPath.hasPrefix(rootPath + "/") {
                return dir
            }
        }
        return root
    }

    static func activationErrorMessage(for status: LeafspanWorkspaceAccessStatus) -> (reauthPath: String?, clearBookmark: Bool, message: String)? {
        switch status {
        case .accessible:
            return nil
        case .permissionRevokedNeedsReauthorization(let lastKnownPath, _):
            return (
                lastKnownPath,
                true,
                String(localized: "Workspace permission expired or was revoked. Choose the folder again to reauthorize.")
            )
        case .offlineOrEvicted(_, let detail):
            return (nil, false, detail)
        case .missingDirectory(let lastKnownPath):
            return (
                lastKnownPath,
                true,
                String(localized: "Workspace folder could not be found. Choose it again.")
            )
        }
    }
}
