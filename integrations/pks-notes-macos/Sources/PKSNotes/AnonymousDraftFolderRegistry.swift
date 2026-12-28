import Foundation
import LeafspanShared

/// Tracks the workspace-relative target folder for each unsaved anonymous draft
/// and keeps stored mappings consistent across folder moves, deletes, and vault switches.
enum AnonymousDraftFolderRegistry {
    static let foldersDefaultsKey = "LeafspanAnonymousDraftFolders"
    static let workspacesDefaultsKey = "LeafspanAnonymousDraftWorkspaces"

    static func remember(
        _ folder: URL,
        id: UUID,
        in root: URL?,
        defaults: UserDefaults = .standard
    ) {
        guard let root else { return }
        let workspace = root.standardizedFileURL
        let target = folder.standardizedFileURL
        guard target == workspace || WorkspaceFiles.contains(target, in: workspace) else { return }

        let rootPath = workspace.path
        let relativePath = target == workspace
            ? ""
            : String(target.path.dropFirst(rootPath.count + 1))
        let key = id.uuidString.lowercased()
        var folders = defaults.dictionary(forKey: foldersDefaultsKey) as? [String: String] ?? [:]
        var workspaces = defaults.dictionary(forKey: workspacesDefaultsKey) as? [String: String] ?? [:]
        folders[key] = relativePath
        workspaces[key] = rootPath
        defaults.set(folders, forKey: foldersDefaultsKey)
        defaults.set(workspaces, forKey: workspacesDefaultsKey)
    }

    static func rememberedFolder(
        for id: UUID,
        in root: URL?,
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default
    ) -> URL? {
        guard let root else { return nil }
        let workspace = root.standardizedFileURL
        let key = id.uuidString.lowercased()
        guard let folders = defaults.dictionary(forKey: foldersDefaultsKey) as? [String: String],
              let workspaces = defaults.dictionary(forKey: workspacesDefaultsKey) as? [String: String],
              let relativePath = folders[key],
              let recordedWorkspace = workspaces[key] else {
            return workspace
        }
        guard recordedWorkspace == workspace.path else {
            // A saved draft may outlive a Vault switch. Never reinterpret its
            // relative folder inside a different Vault that happens to share
            // the same directory name.
            return workspace
        }

        let candidate = relativePath.isEmpty
            ? workspace
            : workspace.appendingPathComponent(relativePath, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard (candidate == workspace || WorkspaceFiles.contains(candidate, in: workspace)),
              fileManager.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            forget(id, defaults: defaults)
            return workspace
        }
        return candidate
    }

    static func forget(_ id: UUID, defaults: UserDefaults = .standard) {
        let key = id.uuidString.lowercased()

        if var folders = defaults.dictionary(forKey: foldersDefaultsKey) as? [String: String] {
            folders.removeValue(forKey: key)
            if folders.isEmpty {
                defaults.removeObject(forKey: foldersDefaultsKey)
            } else {
                defaults.set(folders, forKey: foldersDefaultsKey)
            }
        }

        if var workspaces = defaults.dictionary(forKey: workspacesDefaultsKey) as? [String: String] {
            workspaces.removeValue(forKey: key)
            if workspaces.isEmpty {
                defaults.removeObject(forKey: workspacesDefaultsKey)
            } else {
                defaults.set(workspaces, forKey: workspacesDefaultsKey)
            }
        }
    }

    static func removeFolders(
        using removal: WorkspacePathRemoval,
        in root: URL,
        currentFolder: URL?,
        defaults: UserDefaults = .standard
    ) -> URL? {
        let workspace = root.standardizedFileURL
        let nextCurrent = removal.contains(currentFolder) ? workspace : currentFolder
        updateWorkspaceMappings(in: workspace, defaults: defaults) { current, relativePath in
            guard removal.contains(current), !relativePath.isEmpty else { return nil }
            return ""
        }
        return nextCurrent
    }

    static func rebaseFolders(
        using mutation: WorkspacePathMutation,
        in root: URL,
        currentFolder: URL?,
        defaults: UserDefaults = .standard
    ) -> URL? {
        let workspace = root.standardizedFileURL
        let nextCurrent: URL? = if let currentFolder, let rebased = mutation.rebased(currentFolder) {
            rebased
        } else {
            currentFolder
        }
        updateWorkspaceMappings(in: workspace, defaults: defaults) { current, relativePath in
            guard let rebased = mutation.rebased(current) else { return nil }
            let nextRelative = rebased == workspace
                ? ""
                : String(rebased.path.dropFirst(workspace.path.count + 1))
            return nextRelative != relativePath ? nextRelative : nil
        }
        return nextCurrent
    }

    private static func updateWorkspaceMappings(
        in workspace: URL,
        defaults: UserDefaults,
        transform: (URL, String) -> String?
    ) {
        guard var folders = defaults.dictionary(forKey: foldersDefaultsKey) as? [String: String],
              let workspaces = defaults.dictionary(forKey: workspacesDefaultsKey) as? [String: String] else {
            return
        }

        var changed = false
        for (draftID, relativePath) in folders where workspaces[draftID] == workspace.path {
            let current = relativePath.isEmpty
                ? workspace
                : workspace.appendingPathComponent(relativePath, isDirectory: true).standardizedFileURL
            if let updated = transform(current, relativePath) {
                folders[draftID] = updated
                changed = true
            }
        }
        if changed {
            defaults.set(folders, forKey: foldersDefaultsKey)
        }
    }
}
