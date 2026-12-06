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
        try scanInternal(root: root, recursive: recursive, depth: 0, maxDepth: maxDepth)
    }

    private static func scanInternal(
        root: URL,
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
            at: root,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )

        return urls.compactMap { url -> LeafspanDocument? in
            guard let values = try? url.resourceValues(forKeys: keys) else {
                return nil
            }
            if values.isHidden == true || values.isSymbolicLink == true {
                return nil
            }

            let modifiedAt = values.contentModificationDate
            if values.isDirectory == true {
                let packageKind = LeafspanDocumentKind(url: url)
                if packageKind == .mindMap || packageKind == .handwritten {
                    return LeafspanDocument(url: url, kind: packageKind, modifiedAt: modifiedAt)
                }
                if ignoredDirectoryNames.contains(url.lastPathComponent) {
                    return nil
                }
                let children: [LeafspanDocument]
                if recursive, depth < maxDepth {
                    children = (try? scanInternal(
                        root: url,
                        recursive: true,
                        depth: depth + 1,
                        maxDepth: maxDepth
                    )) ?? []
                } else {
                    children = []
                }
                return LeafspanDocument(url: url, kind: .folder, children: children, modifiedAt: modifiedAt)
            }

            guard values.isRegularFile == true else { return nil }
            let kind = LeafspanDocumentKind(url: url)
            guard kind.opensInsideLeafspan else { return nil }
            return LeafspanDocument(url: url, kind: kind, modifiedAt: modifiedAt)
        }
        .sorted {
            if $0.kind == .folder, $1.kind != .folder { return true }
            if $0.kind != .folder, $1.kind == .folder { return false }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}
