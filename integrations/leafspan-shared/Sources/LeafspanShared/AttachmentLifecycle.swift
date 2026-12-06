import Foundation

public struct LeafspanOrphanedAttachment: Equatable, Sendable {
    public let url: URL
    public let relativePath: String
    public let byteSize: UInt64

    public init(url: URL, relativePath: String, byteSize: UInt64) {
        self.url = url
        self.relativePath = relativePath
        self.byteSize = byteSize
    }
}

public struct LeafspanAttachmentAuditReport: Equatable, Sendable {
    public let scannedNotes: Int
    public let scannedAttachments: Int
    public let orphanedAttachments: [LeafspanOrphanedAttachment]

    public var reclaimableBytes: UInt64 {
        orphanedAttachments.reduce(0) { $0 + $1.byteSize }
    }

    public init(
        scannedNotes: Int,
        scannedAttachments: Int,
        orphanedAttachments: [LeafspanOrphanedAttachment]
    ) {
        self.scannedNotes = scannedNotes
        self.scannedAttachments = scannedAttachments
        self.orphanedAttachments = orphanedAttachments
    }
}

public enum LeafspanAttachmentAuditor: Sendable {
    public static let noteExtensions: Set<String> = ["md", "markdown"]
    public static let attachmentExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "svg"
    ]

    public static func audit(
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> LeafspanAttachmentAuditReport {
        let root = workspaceRoot.standardizedFileURL
        let rootPath = root.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return LeafspanAttachmentAuditReport(scannedNotes: 0, scannedAttachments: 0, orphanedAttachments: [])
        }

        var noteURLs: [URL] = []
        var attachmentURLs: [(url: URL, size: UInt64)] = []

        while let next = enumerator.nextObject() as? URL {
            guard let values = try? next.resourceValues(
                forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
            ) else { continue }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            let ext = next.pathExtension.lowercased()
            if values.isDirectory == true {
                if ext == "leafnote" || ext == "mindmap" || ext == "xmind" {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values.isRegularFile == true else { continue }
            let std = next.standardizedFileURL
            if noteExtensions.contains(ext) {
                noteURLs.append(std)
            } else if attachmentExtensions.contains(ext) {
                let size = UInt64(max(0, values.fileSize ?? 0))
                attachmentURLs.append((std, size))
            }
        }

        var referencedExactPaths: Set<String> = []
        var referencedWikiNames: Set<String> = []

        for noteURL in noteURLs {
            guard let content = try? String(contentsOf: noteURL, encoding: .utf8) else { continue }
            let noteDir = noteURL.deletingLastPathComponent()
            for target in extractMarkdownTargets(from: content) {
                if let resolved = resolveRelativeTarget(target, from: noteDir, workspaceRoot: root) {
                    referencedExactPaths.insert(resolved.path)
                }
            }
            for wiki in extractWikiTargets(from: content) {
                let clean = wiki.split(separator: "|", maxSplits: 1).first.map(String.init) ?? wiki
                let trimmed = clean.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if let resolved = resolveRelativeTarget(trimmed, from: noteDir, workspaceRoot: root) {
                    referencedExactPaths.insert(resolved.path)
                }
                let name = URL(fileURLWithPath: trimmed).lastPathComponent.lowercased()
                if !name.isEmpty {
                    referencedWikiNames.insert(name)
                }
            }
        }

        var orphaned: [LeafspanOrphanedAttachment] = []
        for (attURL, size) in attachmentURLs {
            let path = attURL.path
            let name = attURL.lastPathComponent.lowercased()
            if referencedExactPaths.contains(path) || referencedWikiNames.contains(name) {
                continue
            }
            let rel = path.hasPrefix(rootPrefix) ? String(path.dropFirst(rootPrefix.count)) : attURL.lastPathComponent
            orphaned.append(LeafspanOrphanedAttachment(url: attURL, relativePath: rel, byteSize: size))
        }

        orphaned.sort { $0.relativePath < $1.relativePath }
        return LeafspanAttachmentAuditReport(
            scannedNotes: noteURLs.count,
            scannedAttachments: attachmentURLs.count,
            orphanedAttachments: orphaned
        )
    }

    private static func resolveRelativeTarget(_ raw: String, from noteDir: URL, workspaceRoot: URL) -> URL? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("<") && cleaned.hasSuffix(">") && cleaned.count >= 2 {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        if let hashIdx = cleaned.firstIndex(of: "#") {
            cleaned = String(cleaned[..<hashIdx])
        }
        if let queryIdx = cleaned.firstIndex(of: "?") {
            cleaned = String(cleaned[..<queryIdx])
        }
        cleaned = cleaned.removingPercentEncoding ?? cleaned
        guard !cleaned.isEmpty,
              !cleaned.contains("://") else {
            return nil
        }
        if cleaned.hasPrefix("/") {
            return workspaceRoot.appendingPathComponent(String(cleaned.dropFirst())).standardizedFileURL
        }
        return noteDir.appendingPathComponent(cleaned).standardizedFileURL
    }

    private static func extractMarkdownTargets(from content: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"!?\[[^\]]*\]\(([^)\n]+)\)"#) else {
            return []
        }
        let ns = content as NSString
        return regex.matches(in: content, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            return ns.substring(with: match.range(at: 1))
        }
    }

    private static func extractWikiTargets(from content: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"!?\[\[([^\]\n]+)\]\]"#) else {
            return []
        }
        let ns = content as NSString
        return regex.matches(in: content, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            return ns.substring(with: match.range(at: 1))
        }
    }
}
