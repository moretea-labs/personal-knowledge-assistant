import Foundation

public protocol LeafspanWorkspaceAccessing: Sendable {
    func beginAccess(to url: URL) -> Bool
    func endAccess(to url: URL)
}

public struct SecurityScopedWorkspaceAccess: LeafspanWorkspaceAccessing {
    public init() {}

    public func beginAccess(to url: URL) -> Bool {
        url.startAccessingSecurityScopedResource()
    }

    public func endAccess(to url: URL) {
        url.stopAccessingSecurityScopedResource()
    }
}

public enum LeafspanWorkspaceScanner {
    private static let ignoredDirectoryNames: Set<String> = [
        "node_modules",
        ".build",
        "DerivedData",
        "__pycache__",
        ".Trash",
        "Pods",
        "venv",
        ".venv",
        "dist",
        "build",
        "target",
        ".next",
        "Caches"
    ]

    public static func scan(
        root: URL,
        recursive: Bool = true,
        maxDepth: Int = 8
    ) throws -> [LeafspanDocument] {
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let ignoreRules = LeafspanIgnoreRules.load(fromWorkspaceRoot: canonicalRoot)
        return try scanInternal(
            workspaceRoot: canonicalRoot,
            currentDirectory: canonicalRoot,
            ignoreRules: ignoreRules,
            recursive: recursive,
            depth: 0,
            maxDepth: maxDepth
        )
    }

    private static func scanInternal(
        workspaceRoot: URL,
        currentDirectory: URL,
        ignoreRules: LeafspanIgnoreRules,
        recursive: Bool,
        depth: Int,
        maxDepth: Int
    ) throws -> [LeafspanDocument] {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .isHiddenKey,
            .contentModificationDateKey
        ]
        let urls = try FileManager.default.contentsOfDirectory(
            at: currentDirectory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )

        let rootPrefix = workspaceRoot.path.hasSuffix("/") ? workspaceRoot.path : workspaceRoot.path + "/"

        return urls.compactMap { url -> LeafspanDocument? in
            guard let values = try? url.resourceValues(forKeys: keys) else {
                return nil
            }
            if values.isHidden == true || values.isSymbolicLink == true {
                return nil
            }
            guard case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
                url,
                in: workspaceRoot,
                allowSymlinks: false
            ) else {
                return nil
            }

            let relPath = validatedURL.path.hasPrefix(rootPrefix)
                ? String(validatedURL.path.dropFirst(rootPrefix.count))
                : validatedURL.lastPathComponent
            let isDir = values.isDirectory == true
            if ignoreRules.isIgnored(relativePath: relPath, isDirectory: isDir) {
                return nil
            }

            let modifiedAt = values.contentModificationDate
            if isDir {
                let packageKind = LeafspanDocumentKind(url: validatedURL)
                if packageKind == .mindMap || packageKind == .handwritten {
                    return LeafspanDocument(url: validatedURL, kind: packageKind, modifiedAt: modifiedAt)
                }
                if ignoredDirectoryNames.contains(validatedURL.lastPathComponent) {
                    return nil
                }
                let children: [LeafspanDocument]
                if recursive, depth < maxDepth {
                    children = (try? scanInternal(
                        workspaceRoot: workspaceRoot,
                        currentDirectory: validatedURL,
                        ignoreRules: ignoreRules,
                        recursive: true,
                        depth: depth + 1,
                        maxDepth: maxDepth
                    )) ?? []
                } else {
                    children = []
                }
                return LeafspanDocument(url: validatedURL, kind: .folder, children: children, modifiedAt: modifiedAt)
            }

            guard values.isRegularFile == true else { return nil }
            let kind = LeafspanDocumentKind(url: validatedURL)
            guard kind.opensInsideLeafspan else { return nil }
            return LeafspanDocument(url: validatedURL, kind: kind, modifiedAt: modifiedAt)
        }
        .sorted {
            if $0.kind == .folder, $1.kind != .folder { return true }
            if $0.kind != .folder, $1.kind == .folder { return false }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}
