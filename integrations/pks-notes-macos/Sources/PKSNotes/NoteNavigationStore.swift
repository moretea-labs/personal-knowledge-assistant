import Foundation
import Darwin

/// Persists only lightweight navigation metadata. Markdown files remain the content authority.
enum NoteNavigationStore {
    static let recentLimit = 12
    private static let recentKey = "PKSNotesRecentByWorkspace"
    private static let favoritesKey = "PKSNotesFavoritesByWorkspace"
    private static let lastOpenedKey = "PKSNotesLastOpenedByWorkspace"
    private static let expandedFoldersKey = "PKSNotesExpandedFoldersByWorkspace"
    private static let treeScrollAnchorKey = "PKSNotesTreeScrollAnchorByWorkspace"

    static func recent(in root: URL, defaults: UserDefaults = .standard) -> [URL] {
        load(key: recentKey, root: root, defaults: defaults)
    }

    static func favorites(in root: URL, defaults: UserDefaults = .standard) -> [URL] {
        load(key: favoritesKey, root: root, defaults: defaults)
    }

    static func lastOpened(in root: URL, defaults: UserDefaults = .standard) -> URL? {
        guard let relative = storedLastOpenedPath(root: root, defaults: defaults) else { return nil }
        let url = root.appendingPathComponent(relative).standardizedFileURL
        guard relativePath(url, in: root) != nil,
              WorkspaceFiles.contains(url, in: root),
              ["md", "markdown"].contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }

    static func recordLastOpened(_ note: URL, in root: URL,
                                 defaults: UserDefaults = .standard) {
        guard let relative = relativePath(note, in: root),
              ["md", "markdown"].contains(note.pathExtension.lowercased()) else { return }
        writeLastOpened(relative, root: root, defaults: defaults)
    }

    static func clearLastOpened(in root: URL, defaults: UserDefaults = .standard) {
        writeLastOpened(nil, root: root, defaults: defaults)
    }

    static func expandedFolders(in root: URL, defaults: UserDefaults = .standard) -> Set<String> {
        Set(storedPaths(key: expandedFoldersKey, root: root, defaults: defaults).compactMap { relative in
            let url = root.appendingPathComponent(relative, isDirectory: true).standardizedFileURL
            guard relativePath(url, in: root) != nil,
                  WorkspaceFiles.contains(url, in: root),
                  isDirectory(url) else { return nil }
            return url.path
        })
    }

    static func setExpandedFolders(_ folders: Set<String>, in root: URL,
                                   defaults: UserDefaults = .standard) {
        let paths = folders.compactMap {
            relativePath(URL(fileURLWithPath: $0, isDirectory: true), in: root)
        }
        write(deduplicated(paths).sorted(), key: expandedFoldersKey, root: root, defaults: defaults)
    }

    /// Stores a stable row identity rather than a pixel offset so layout changes
    /// do not invalidate the user's place in a Vault's file tree.
    static func treeScrollAnchor(in root: URL, defaults: UserDefaults = .standard) -> URL? {
        guard let relative = storedPath(key: treeScrollAnchorKey, root: root, defaults: defaults) else {
            return nil
        }
        let url = root.appendingPathComponent(relative).standardizedFileURL
        guard relativePath(url, in: root) != nil,
              WorkspaceFiles.contains(url, in: root),
              isTreeItem(url) else { return nil }
        return url
    }

    static func setTreeScrollAnchor(_ item: URL, in root: URL,
                                    defaults: UserDefaults = .standard) {
        guard let relative = relativePath(item, in: root),
              WorkspaceFiles.contains(item, in: root),
              isTreeItem(item) else { return }
        writePath(relative, key: treeScrollAnchorKey, root: root, defaults: defaults)
    }

    @discardableResult
    static func recordRecent(_ note: URL, in root: URL,
                             defaults: UserDefaults = .standard) -> [URL] {
        guard let relative = relativePath(note, in: root) else {
            return recent(in: root, defaults: defaults)
        }
        var paths = storedPaths(key: recentKey, root: root, defaults: defaults)
        paths.removeAll { $0 == relative }
        paths.insert(relative, at: 0)
        if paths.count > recentLimit { paths.removeLast(paths.count - recentLimit) }
        write(paths, key: recentKey, root: root, defaults: defaults)
        return load(key: recentKey, root: root, defaults: defaults)
    }

    /// Hot-path variant for document switching: persists the updated relative path list
    /// and updates the in-memory `existing` list in O(1) without re-running `lstat` /
    /// symlink containment checks across all 12 recent files on the main thread.
    @discardableResult
    static func recordRecentFast(
        _ note: URL,
        existing: [URL],
        in root: URL,
        defaults: UserDefaults = .standard
    ) -> [URL] {
        guard let relative = relativePath(note, in: root) else { return existing }
        var paths = storedPaths(key: recentKey, root: root, defaults: defaults)
        if paths.first != relative {
            paths.removeAll { $0 == relative }
            paths.insert(relative, at: 0)
            if paths.count > recentLimit { paths.removeLast(paths.count - recentLimit) }
            write(paths, key: recentKey, root: root, defaults: defaults)
        }
        let std = note.standardizedFileURL
        guard ["md", "markdown"].contains(std.pathExtension.lowercased()) else { return existing }
        var updated = existing
        updated.removeAll { $0.standardizedFileURL == std }
        updated.insert(std, at: 0)
        if updated.count > recentLimit { updated.removeLast(updated.count - recentLimit) }
        return updated
    }

    @discardableResult
    static func toggleFavorite(_ note: URL, in root: URL,
                               defaults: UserDefaults = .standard) -> [URL] {
        guard let relative = relativePath(note, in: root) else {
            return favorites(in: root, defaults: defaults)
        }
        var paths = storedPaths(key: favoritesKey, root: root, defaults: defaults)
        if let index = paths.firstIndex(of: relative) {
            paths.remove(at: index)
        } else {
            paths.insert(relative, at: 0)
        }
        write(paths, key: favoritesKey, root: root, defaults: defaults)
        return load(key: favoritesKey, root: root, defaults: defaults)
    }

    static func replacePath(_ old: URL, with new: URL, in root: URL,
                            defaults: UserDefaults = .standard) {
        guard let oldRelative = relativePath(old, in: root),
              let newRelative = relativePath(new, in: root) else { return }

        for key in [recentKey, favoritesKey, expandedFoldersKey] {
            let changed = storedPaths(key: key, root: root, defaults: defaults).map {
                rebased($0, from: oldRelative, to: newRelative)
            }
            let normalized = key == expandedFoldersKey
                ? Array(Set(changed)).sorted()
                : deduplicated(changed)
            write(normalized, key: key, root: root, defaults: defaults)
        }

        if let last = storedLastOpenedPath(root: root, defaults: defaults),
           last == oldRelative || last.hasPrefix(oldRelative + "/") {
            writeLastOpened(rebased(last, from: oldRelative, to: newRelative),
                            root: root, defaults: defaults)
        }
        if let anchor = storedPath(key: treeScrollAnchorKey, root: root, defaults: defaults),
           anchor == oldRelative || anchor.hasPrefix(oldRelative + "/") {
            writePath(rebased(anchor, from: oldRelative, to: newRelative),
                      key: treeScrollAnchorKey, root: root, defaults: defaults)
        }
    }

    static func removePath(_ item: URL, in root: URL,
                           defaults: UserDefaults = .standard) {
        guard let relative = relativePath(item, in: root) else { return }
        let prefix = relative + "/"
        for key in [recentKey, favoritesKey, expandedFoldersKey] {
            let kept = storedPaths(key: key, root: root, defaults: defaults)
                .filter { $0 != relative && !$0.hasPrefix(prefix) }
            write(kept, key: key, root: root, defaults: defaults)
        }
        if let last = storedLastOpenedPath(root: root, defaults: defaults),
           last == relative || last.hasPrefix(prefix) {
            clearLastOpened(in: root, defaults: defaults)
        }
        if let anchor = storedPath(key: treeScrollAnchorKey, root: root, defaults: defaults),
           anchor == relative || anchor.hasPrefix(prefix) {
            writePath(nil, key: treeScrollAnchorKey, root: root, defaults: defaults)
        }
    }

    static func relativePath(_ url: URL, in root: URL) -> String? {
        let base = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let relative = String(path.dropFirst(prefix.count))
        return relative.isEmpty ? nil : relative
    }

    private static func load(key: String, root: URL, defaults: UserDefaults) -> [URL] {
        let canonicalRootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        return storedPaths(key: key, root: root, defaults: defaults).compactMap { relative in
            let url = root.appendingPathComponent(relative).standardizedFileURL
            guard WorkspaceFiles.contains(url, inCanonicalRootPath: canonicalRootPath),
                  ["md", "markdown"].contains(url.pathExtension.lowercased()) else { return nil }
            var info = Darwin.stat()
            guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0,
                  (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { return nil }
            return url
        }
    }

    private static func storedPath(key: String, root: URL, defaults: UserDefaults) -> String? {
        guard let dictionary = defaults.dictionary(forKey: key),
              let path = dictionary[root.standardizedFileURL.path] as? String,
              !path.isEmpty else { return nil }
        return path
    }

    private static func pruned(_ dictionary: [String: Any], keeping activeKey: String) -> [String: Any] {
        guard dictionary.count > 64 else { return dictionary }
        var kept: [String: Any] = [:]
        kept.reserveCapacity(min(dictionary.count, 64))
        for (path, value) in dictionary {
            if path == activeKey || path.withCString({ Darwin.access($0, F_OK) == 0 }) {
                kept[path] = value
            }
        }
        return kept
    }

    private static func writePath(_ path: String?, key: String, root: URL, defaults: UserDefaults) {
        let workspacePath = root.standardizedFileURL.path
        var dictionary = pruned(defaults.dictionary(forKey: key) ?? [:], keeping: workspacePath)
        if let path { dictionary[workspacePath] = path }
        else { dictionary.removeValue(forKey: workspacePath) }
        defaults.set(dictionary, forKey: key)
    }

    private static func isTreeItem(_ url: URL) -> Bool {
        var info = Darwin.stat()
        return url.path.withCString {
            guard lstat($0, &info) == 0 else { return false }
            let kind = info.st_mode & mode_t(S_IFMT)
            return kind == mode_t(S_IFDIR) || kind == mode_t(S_IFREG)
        }
    }

    private static func storedLastOpenedPath(root: URL, defaults: UserDefaults) -> String? {
        guard let dictionary = defaults.dictionary(forKey: lastOpenedKey),
              let path = dictionary[root.standardizedFileURL.path] as? String,
              !path.isEmpty else { return nil }
        return path
    }

    private static func writeLastOpened(_ relative: String?, root: URL, defaults: UserDefaults) {
        let key = root.standardizedFileURL.path
        var dictionary = pruned(defaults.dictionary(forKey: lastOpenedKey) ?? [:], keeping: key)
        if let relative { dictionary[key] = relative }
        else { dictionary.removeValue(forKey: key) }
        defaults.set(dictionary, forKey: lastOpenedKey)
    }

    private static func storedPaths(key: String, root: URL, defaults: UserDefaults) -> [String] {
        guard let dictionary = defaults.dictionary(forKey: key),
              let paths = dictionary[root.standardizedFileURL.path] as? [String] else { return [] }
        return paths
    }

    private static func write(_ paths: [String], key: String, root: URL, defaults: UserDefaults) {
        let workspacePath = root.standardizedFileURL.path
        var dictionary = pruned(defaults.dictionary(forKey: key) ?? [:], keeping: workspacePath)
        dictionary[workspacePath] = paths
        defaults.set(dictionary, forKey: key)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var info = Darwin.stat()
        return url.path.withCString {
            Darwin.lstat($0, &info) == 0
                && (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
        }
    }

    private static func rebased(_ path: String, from oldRelative: String, to newRelative: String) -> String {
        if path == oldRelative { return newRelative }
        let prefix = oldRelative + "/"
        guard path.hasPrefix(prefix) else { return path }
        return newRelative + String(path.dropFirst(oldRelative.count))
    }

    private static func deduplicated(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }
}
