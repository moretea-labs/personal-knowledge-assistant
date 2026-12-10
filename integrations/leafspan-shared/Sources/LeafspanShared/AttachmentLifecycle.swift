import CryptoKit
import Darwin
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

public enum LeafspanAttachmentReferenceKind: String, Equatable, Sendable, Codable {
    case markdownLink
    case markdownEmbed
    case markdownReferenceDefinition
    case wikiLink
    case wikiEmbed
    case htmlEmbed
    case sidecarReference
}

public struct LeafspanAttachmentReferenceEdge: Equatable, Sendable {
    public let sourceRelativePath: String
    public let targetRelativePath: String?
    public let rawTarget: String
    public let kind: LeafspanAttachmentReferenceKind
    public let isCrossFolder: Bool
    public let isResolved: Bool

    public init(
        sourceRelativePath: String,
        targetRelativePath: String?,
        rawTarget: String,
        kind: LeafspanAttachmentReferenceKind,
        isCrossFolder: Bool,
        isResolved: Bool
    ) {
        self.sourceRelativePath = sourceRelativePath
        self.targetRelativePath = targetRelativePath
        self.rawTarget = rawTarget
        self.kind = kind
        self.isCrossFolder = isCrossFolder
        self.isResolved = isResolved
    }
}

public struct LeafspanAttachmentNodeSummary: Equatable, Sendable {
    public let relativePath: String
    public let url: URL
    public let byteSize: UInt64
    public let referencedBy: [String]

    public var referenceCount: Int { referencedBy.count }

    public init(relativePath: String, url: URL, byteSize: UInt64, referencedBy: [String]) {
        self.relativePath = relativePath
        self.url = url
        self.byteSize = byteSize
        self.referencedBy = referencedBy
    }
}

public struct LeafspanAttachmentReferenceGraph: Equatable, Sendable {
    public let edges: [LeafspanAttachmentReferenceEdge]
    public let attachmentNodes: [LeafspanAttachmentNodeSummary]

    public var brokenReferences: [LeafspanAttachmentReferenceEdge] {
        edges.filter { !$0.isResolved }
    }

    public init(
        edges: [LeafspanAttachmentReferenceEdge] = [],
        attachmentNodes: [LeafspanAttachmentNodeSummary] = []
    ) {
        self.edges = edges
        self.attachmentNodes = attachmentNodes
    }

    public func referencingSources(forAttachmentRelativePath path: String) -> [String] {
        attachmentNodes.first(where: { $0.relativePath == path })?.referencedBy ?? []
    }
}

public struct LeafspanAttachmentAuditReport: Equatable, Sendable {
    public let scannedNotes: Int
    public let scannedSidecars: Int
    public let scannedAttachments: Int
    public let orphanedAttachments: [LeafspanOrphanedAttachment]
    public let referenceGraph: LeafspanAttachmentReferenceGraph

    public var reclaimableBytes: UInt64 {
        orphanedAttachments.reduce(0) { $0 + $1.byteSize }
    }

    public init(
        scannedNotes: Int,
        scannedSidecars: Int = 0,
        scannedAttachments: Int,
        orphanedAttachments: [LeafspanOrphanedAttachment],
        referenceGraph: LeafspanAttachmentReferenceGraph = LeafspanAttachmentReferenceGraph()
    ) {
        self.scannedNotes = scannedNotes
        self.scannedSidecars = scannedSidecars
        self.scannedAttachments = scannedAttachments
        self.orphanedAttachments = orphanedAttachments
        self.referenceGraph = referenceGraph
    }
}

public enum LeafspanAttachmentAuditor: Sendable {
    public static let noteExtensions: Set<String> = ["md", "markdown"]
    public static let attachmentExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "svg"
    ]
    public static let scopedAttachmentExtensions: Set<String> = ["pdf"]
    public static let scopedAttachmentDirectories: Set<String> = [
        "attachments", "resources", "assets"
    ]

    private static let trashFolderComponents = [".leafspan", "attachment-trash"]

    public static func audit(
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> LeafspanAttachmentAuditReport {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = root.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            return LeafspanAttachmentAuditReport(
                scannedNotes: 0,
                scannedSidecars: 0,
                scannedAttachments: 0,
                orphanedAttachments: []
            )
        }

        var noteURLs: [URL] = []
        var sidecarURLs: [URL] = []
        var attachmentURLs: [(url: URL, rel: String, size: UInt64)] = []

        while let next = enumerator.nextObject() as? URL {
            guard let values = try? next.resourceValues(
                forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
            ) else { continue }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }

            let name = next.lastPathComponent
            let std = next.standardizedFileURL
            let rel = relativePath(of: std, rootPrefix: rootPrefix)
            let ext = next.pathExtension.lowercased()

            if values.isDirectory == true {
                if name == ".git" || name == ".Trash" || rel == ".leafspan/attachment-trash" {
                    enumerator.skipDescendants()
                    continue
                }
                if ext == "leafnote" || ext == "mindmap" || ext == "xmind" {
                    // Collect package sidecar JSON inside document bundles, then skip internal bundle assets.
                    let candidates = [
                        std.appendingPathComponent("document.json"),
                        std.appendingPathComponent("content.json"),
                        std.appendingPathComponent("metadata.json")
                    ]
                    for candidate in candidates where fileManager.fileExists(atPath: candidate.path) {
                        sidecarURLs.append(candidate.standardizedFileURL)
                    }
                    enumerator.skipDescendants()
                    continue
                }
                continue
            }

            guard values.isRegularFile == true else { continue }
            if name == ".DS_Store" { continue }

            // Sidecar JSON files inside `.leafspan/` (excluding attachment-trash).
            if rel.hasPrefix(".leafspan/") && !rel.hasPrefix(".leafspan/attachment-trash/") {
                if ext == "json" {
                    sidecarURLs.append(std)
                }
                continue
            }

            if noteExtensions.contains(ext) {
                noteURLs.append(std)
            } else if isTrackableAttachment(url: std, relativePath: rel, ext: ext) {
                let size = UInt64(max(0, values.fileSize ?? 0))
                attachmentURLs.append((std, rel, size))
            }
        }

        let attachmentByPath: [String: String] = Dictionary(
            uniqueKeysWithValues: attachmentURLs.map { ($0.url.path, $0.rel) }
        )
        var attachmentPathsByLowerName: [String: [String]] = [:]
        for item in attachmentURLs {
            attachmentPathsByLowerName[item.url.lastPathComponent.lowercased(), default: []].append(item.url.path)
        }

        var edges: [LeafspanAttachmentReferenceEdge] = []
        var referencedByAttachmentPath: [String: Set<String>] = [:]

        for noteURL in noteURLs {
            guard let content = try? String(contentsOf: noteURL, encoding: .utf8) else { continue }
            let noteDir = noteURL.deletingLastPathComponent()
            let sourceRel = relativePath(of: noteURL, rootPrefix: rootPrefix)
            let sourceFolder = (sourceRel as NSString).deletingLastPathComponent

            var extracted: [(raw: String, kind: LeafspanAttachmentReferenceKind)] = []
            extracted.append(contentsOf: extractMarkdownTargets(from: content))
            extracted.append(contentsOf: extractMarkdownReferenceDefinitions(from: content))
            extracted.append(contentsOf: extractWikiTargets(from: content))
            extracted.append(contentsOf: extractHTMLTargets(from: content))

            for item in extracted {
                recordReference(
                    rawTarget: item.raw,
                    kind: item.kind,
                    sourceRel: sourceRel,
                    sourceFolder: sourceFolder,
                    sourceDir: noteDir,
                    workspaceRoot: root,
                    rootPrefix: rootPrefix,
                    attachmentByPath: attachmentByPath,
                    attachmentPathsByLowerName: attachmentPathsByLowerName,
                    fileManager: fileManager,
                    edges: &edges,
                    referencedByAttachmentPath: &referencedByAttachmentPath
                )
            }
        }

        for sidecarURL in sidecarURLs {
            guard let data = try? Data(contentsOf: sidecarURL),
                  let jsonObject = try? JSONSerialization.jsonObject(with: data) else { continue }
            let sourceRel = relativePath(of: sidecarURL, rootPrefix: rootPrefix)
            let sourceDir = sidecarURL.deletingLastPathComponent()
            let sourceFolder = (sourceRel as NSString).deletingLastPathComponent
            let targets = extractSidecarTargets(from: jsonObject)
            for raw in targets {
                recordReference(
                    rawTarget: raw,
                    kind: .sidecarReference,
                    sourceRel: sourceRel,
                    sourceFolder: sourceFolder,
                    sourceDir: sourceDir,
                    workspaceRoot: root,
                    rootPrefix: rootPrefix,
                    attachmentByPath: attachmentByPath,
                    attachmentPathsByLowerName: attachmentPathsByLowerName,
                    fileManager: fileManager,
                    edges: &edges,
                    referencedByAttachmentPath: &referencedByAttachmentPath
                )
            }
        }

        var nodes: [LeafspanAttachmentNodeSummary] = []
        var orphaned: [LeafspanOrphanedAttachment] = []

        for item in attachmentURLs {
            let sources = (referencedByAttachmentPath[item.url.path] ?? []).sorted()
            nodes.append(
                LeafspanAttachmentNodeSummary(
                    relativePath: item.rel,
                    url: item.url,
                    byteSize: item.size,
                    referencedBy: sources
                )
            )
            if sources.isEmpty {
                orphaned.append(
                    LeafspanOrphanedAttachment(url: item.url, relativePath: item.rel, byteSize: item.size)
                )
            }
        }

        nodes.sort { $0.relativePath < $1.relativePath }
        orphaned.sort { $0.relativePath < $1.relativePath }

        let graph = LeafspanAttachmentReferenceGraph(edges: edges, attachmentNodes: nodes)
        return LeafspanAttachmentAuditReport(
            scannedNotes: noteURLs.count,
            scannedSidecars: sidecarURLs.count,
            scannedAttachments: attachmentURLs.count,
            orphanedAttachments: orphaned,
            referenceGraph: graph
        )
    }

    private static func isTrackableAttachment(url: URL, relativePath: String, ext: String) -> Bool {
        if attachmentExtensions.contains(ext) {
            return true
        }
        if scopedAttachmentExtensions.contains(ext) {
            let components = relativePath.split(separator: "/").map { $0.lowercased() }
            if components.dropLast().contains(where: { scopedAttachmentDirectories.contains($0) }) {
                return true
            }
        }
        return false
    }

    private static func relativePath(of url: URL, rootPrefix: String) -> String {
        let path = url.standardizedFileURL.path
        if path.hasPrefix(rootPrefix) {
            return String(path.dropFirst(rootPrefix.count))
        }
        return url.lastPathComponent
    }

    private static func recordReference(
        rawTarget: String,
        kind: LeafspanAttachmentReferenceKind,
        sourceRel: String,
        sourceFolder: String,
        sourceDir: URL,
        workspaceRoot: URL,
        rootPrefix: String,
        attachmentByPath: [String: String],
        attachmentPathsByLowerName: [String: [String]],
        fileManager: FileManager,
        edges: inout [LeafspanAttachmentReferenceEdge],
        referencedByAttachmentPath: inout [String: Set<String>]
    ) {
        var cleaned = cleanTarget(rawTarget, isWiki: kind == .wikiLink || kind == .wikiEmbed)
        guard !cleaned.isEmpty, !cleaned.contains("://"), !cleaned.hasPrefix("mailto:"), !cleaned.hasPrefix("data:") else {
            return
        }

        if kind == .wikiLink || kind == .wikiEmbed {
            if let aliasIdx = cleaned.firstIndex(of: "|") {
                cleaned = String(cleaned[..<aliasIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let hashIdx = cleaned.firstIndex(of: "#") {
                cleaned = String(cleaned[..<hashIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !cleaned.isEmpty else { return }

            if cleaned.contains("/") {
                let relCandidate = resolveRelativeTarget(cleaned, from: sourceDir, workspaceRoot: workspaceRoot)
                let rootCandidate = resolveFromWorkspaceRoot(cleaned, workspaceRoot: workspaceRoot)
                let resolved: URL?
                if let relCandidate, attachmentByPath[relCandidate.path] != nil || fileManager.fileExists(atPath: relCandidate.path) {
                    resolved = relCandidate
                } else if let rootCandidate, attachmentByPath[rootCandidate.path] != nil || fileManager.fileExists(atPath: rootCandidate.path) {
                    resolved = rootCandidate
                } else {
                    resolved = rootCandidate ?? relCandidate
                }
                if let resolved {
                    let targetRel = relativePath(of: resolved, rootPrefix: rootPrefix)
                    let resolvedExists = attachmentByPath[resolved.path] != nil || fileManager.fileExists(atPath: resolved.path)
                    if attachmentByPath[resolved.path] != nil {
                        referencedByAttachmentPath[resolved.path, default: []].insert(sourceRel)
                    }
                    let targetFolder = (targetRel as NSString).deletingLastPathComponent
                    edges.append(
                        LeafspanAttachmentReferenceEdge(
                            sourceRelativePath: sourceRel,
                            targetRelativePath: targetRel,
                            rawTarget: rawTarget,
                            kind: kind,
                            isCrossFolder: targetFolder != sourceFolder,
                            isResolved: resolvedExists
                        )
                    )
                }
                return
            }

            let lowerName = URL(fileURLWithPath: cleaned).lastPathComponent.lowercased()
            if let matchedPaths = attachmentPathsByLowerName[lowerName], !matchedPaths.isEmpty {
                for path in matchedPaths {
                    referencedByAttachmentPath[path, default: []].insert(sourceRel)
                    if let targetRel = attachmentByPath[path] {
                        let targetFolder = (targetRel as NSString).deletingLastPathComponent
                        edges.append(
                            LeafspanAttachmentReferenceEdge(
                                sourceRelativePath: sourceRel,
                                targetRelativePath: targetRel,
                                rawTarget: rawTarget,
                                kind: kind,
                                isCrossFolder: targetFolder != sourceFolder,
                                isResolved: true
                            )
                        )
                    }
                }
            } else if isAttachmentLikePath(cleaned) {
                edges.append(
                    LeafspanAttachmentReferenceEdge(
                        sourceRelativePath: sourceRel,
                        targetRelativePath: nil,
                        rawTarget: rawTarget,
                        kind: kind,
                        isCrossFolder: false,
                        isResolved: false
                    )
                )
            }
            return
        }

        let resolved: URL?
        if kind == .sidecarReference {
            resolved = resolveFromWorkspaceRoot(cleaned, workspaceRoot: workspaceRoot)
                ?? resolveRelativeTarget(cleaned, from: sourceDir, workspaceRoot: workspaceRoot)
        } else {
            resolved = resolveRelativeTarget(cleaned, from: sourceDir, workspaceRoot: workspaceRoot)
        }

        guard let resolved else { return }
        let resolvedPath = resolved.path
        let targetRel = relativePath(of: resolved, rootPrefix: rootPrefix)
        let targetFolder = (targetRel as NSString).deletingLastPathComponent
        let isAttachment = attachmentByPath[resolvedPath] != nil

        if isAttachment {
            referencedByAttachmentPath[resolvedPath, default: []].insert(sourceRel)
            edges.append(
                LeafspanAttachmentReferenceEdge(
                    sourceRelativePath: sourceRel,
                    targetRelativePath: targetRel,
                    rawTarget: rawTarget,
                    kind: kind,
                    isCrossFolder: targetFolder != sourceFolder,
                    isResolved: true
                )
            )
        } else if fileManager.fileExists(atPath: resolvedPath) {
            edges.append(
                LeafspanAttachmentReferenceEdge(
                    sourceRelativePath: sourceRel,
                    targetRelativePath: targetRel,
                    rawTarget: rawTarget,
                    kind: kind,
                    isCrossFolder: targetFolder != sourceFolder,
                    isResolved: true
                )
            )
        } else if isAttachmentLikePath(cleaned) {
            edges.append(
                LeafspanAttachmentReferenceEdge(
                    sourceRelativePath: sourceRel,
                    targetRelativePath: targetRel,
                    rawTarget: rawTarget,
                    kind: kind,
                    isCrossFolder: targetFolder != sourceFolder,
                    isResolved: false
                )
            )
        }
    }

    private static func isAttachmentLikePath(_ cleaned: String) -> Bool {
        let ext = URL(fileURLWithPath: cleaned).pathExtension.lowercased()
        if attachmentExtensions.contains(ext) { return true }
        if scopedAttachmentExtensions.contains(ext) {
            let lower = cleaned.lowercased()
            return lower.contains("attachments/") || lower.contains("resources/") || lower.contains("assets/")
        }
        return false
    }

    private static func cleanTarget(_ raw: String, isWiki: Bool) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isWiki {
            if cleaned.hasPrefix("<"), let closeIdx = cleaned.firstIndex(of: ">") {
                cleaned = String(cleaned[cleaned.index(after: cleaned.startIndex)..<closeIdx])
            } else {
                // Strip optional Markdown title suffix: `path/to/img.png "Title"` or `'Title'`
                if let quoteRange = cleaned.range(of: #"\s+["'(]"#, options: .regularExpression) {
                    cleaned = String(cleaned[..<quoteRange.lowerBound])
                }
            }
            if let hashIdx = cleaned.firstIndex(of: "#") {
                cleaned = String(cleaned[..<hashIdx])
            }
            if let queryIdx = cleaned.firstIndex(of: "?") {
                cleaned = String(cleaned[..<queryIdx])
            }
        }
        cleaned = (cleaned.removingPercentEncoding ?? cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned
    }

    private static func resolveFromWorkspaceRoot(_ cleaned: String, workspaceRoot: URL) -> URL? {
        let trimmed = cleaned.hasPrefix("/") ? String(cleaned.dropFirst()) : cleaned
        guard !trimmed.isEmpty else { return nil }
        return workspaceRoot.appendingPathComponent(trimmed).standardizedFileURL
    }

    private static func resolveRelativeTarget(_ cleaned: String, from noteDir: URL, workspaceRoot: URL) -> URL? {
        guard !cleaned.isEmpty, !cleaned.contains("://") else { return nil }
        if cleaned.hasPrefix("/") {
            return workspaceRoot.appendingPathComponent(String(cleaned.dropFirst())).standardizedFileURL
        }
        return noteDir.appendingPathComponent(cleaned).standardizedFileURL
    }

    private static func extractMarkdownTargets(from content: String) -> [(String, LeafspanAttachmentReferenceKind)] {
        guard let regex = try? NSRegularExpression(pattern: #"(!?)\[[^\]]*\]\(([^)\n]+)\)"#) else {
            return []
        }
        let ns = content as NSString
        return regex.matches(in: content, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges > 2 else { return nil }
            let bang = ns.substring(with: match.range(at: 1))
            let target = ns.substring(with: match.range(at: 2))
            return (target, bang == "!" ? .markdownEmbed : .markdownLink)
        }
    }

    private static func extractMarkdownReferenceDefinitions(from content: String) -> [(String, LeafspanAttachmentReferenceKind)] {
        guard let regex = try? NSRegularExpression(
            pattern: #"^\s*\[[^\]]+\]:\s*(<[^>]+>|[^\s\n]+)"#,
            options: [.anchorsMatchLines]
        ) else {
            return []
        }
        let ns = content as NSString
        return regex.matches(in: content, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            return (ns.substring(with: match.range(at: 1)), .markdownReferenceDefinition)
        }
    }

    private static func extractWikiTargets(from content: String) -> [(String, LeafspanAttachmentReferenceKind)] {
        guard let regex = try? NSRegularExpression(pattern: #"(!?)\[\[([^\]\n]+)\]\]"#) else {
            return []
        }
        let ns = content as NSString
        return regex.matches(in: content, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges > 2 else { return nil }
            let bang = ns.substring(with: match.range(at: 1))
            let target = ns.substring(with: match.range(at: 2))
            return (target, bang == "!" ? .wikiEmbed : .wikiLink)
        }
    }

    private static func extractHTMLTargets(from content: String) -> [(String, LeafspanAttachmentReferenceKind)] {
        var results: [(String, LeafspanAttachmentReferenceKind)] = []
        let patterns = [
            #"<(?:img|embed|source)\b[^>]*\bsrc\s*=\s*["']([^"'\n]+)["']"#,
            #"<object\b[^>]*\bdata\s*=\s*["']([^"'\n]+)["']"#
        ]
        let ns = content as NSString
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: content, range: NSRange(location: 0, length: ns.length)) {
                guard match.numberOfRanges > 1 else { continue }
                results.append((ns.substring(with: match.range(at: 1)), .htmlEmbed))
            }
        }
        return results
    }

    private static func extractSidecarTargets(from json: Any) -> [String] {
        var targets: [String] = []
        if let dict = json as? [String: Any] {
            if let annotations = dict["annotations"] as? [String: Any] {
                for key in annotations.keys where isSidecarCandidatePath(key) {
                    targets.append(key)
                }
            }
            for (_, value) in dict {
                targets.append(contentsOf: extractSidecarTargets(from: value))
            }
        } else if let array = json as? [Any] {
            for item in array {
                targets.append(contentsOf: extractSidecarTargets(from: item))
            }
        } else if let str = json as? String, isSidecarCandidatePath(str) {
            targets.append(str)
        }
        return targets
    }

    private static func isSidecarCandidatePath(_ candidate: String) -> Bool {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count < 1024, !trimmed.contains("\n"), !trimmed.contains("://") else {
            return false
        }
        let ext = URL(fileURLWithPath: trimmed).pathExtension.lowercased()
        return attachmentExtensions.contains(ext) || scopedAttachmentExtensions.contains(ext)
    }
}

// MARK: - Reversible Workspace Attachment Trash / Recycle Bin

public struct LeafspanTrashedAttachmentRecord: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let originalRelativePath: String
    public let fileName: String
    public let byteSize: UInt64
    public let sha256: String
    public let trashedAt: Date
    public let noteContext: String?

    public init(
        id: String,
        originalRelativePath: String,
        fileName: String,
        byteSize: UInt64,
        sha256: String,
        trashedAt: Date,
        noteContext: String? = nil
    ) {
        self.id = id
        self.originalRelativePath = originalRelativePath
        self.fileName = fileName
        self.byteSize = byteSize
        self.sha256 = sha256
        self.trashedAt = trashedAt
        self.noteContext = noteContext
    }
}

public struct LeafspanTrashedAttachment: Equatable, Sendable, Identifiable {
    public let record: LeafspanTrashedAttachmentRecord
    public let trashedFileURL: URL

    public var id: String { record.id }

    public init(record: LeafspanTrashedAttachmentRecord, trashedFileURL: URL) {
        self.record = record
        self.trashedFileURL = trashedFileURL
    }
}

public struct LeafspanAttachmentRestoreResult: Equatable, Sendable {
    public let restoredURL: URL
    public let restoredRelativePath: String
    public let disambiguated: Bool

    public init(restoredURL: URL, restoredRelativePath: String, disambiguated: Bool) {
        self.restoredURL = restoredURL
        self.restoredRelativePath = restoredRelativePath
        self.disambiguated = disambiguated
    }
}

public enum LeafspanAttachmentTrashError: Error, Equatable, LocalizedError {
    case outsideWorkspace
    case symbolicLinkNotAllowed
    case missingSourceFile
    case invalidTrashRecord
    case missingTrashedFile

    public var errorDescription: String? {
        switch self {
        case .outsideWorkspace: return "Attachment path is outside the workspace root."
        case .symbolicLinkNotAllowed: return "Symbolic links cannot be moved into the attachment recycle bin."
        case .missingSourceFile: return "The original attachment file no longer exists."
        case .invalidTrashRecord: return "The attachment recycle bin record is invalid."
        case .missingTrashedFile: return "The trashed attachment payload is missing."
        }
    }
}

public enum LeafspanAttachmentTrashManager: Sendable {
    public static func trashDirectoryURL(for workspaceRoot: URL) -> URL {
        workspaceRoot.standardizedFileURL
            .appendingPathComponent(".leafspan", isDirectory: true)
            .appendingPathComponent("attachment-trash", isDirectory: true)
    }

    public static func moveToTrash(
        orphaned: LeafspanOrphanedAttachment,
        workspaceRoot: URL,
        noteContext: String? = nil,
        fileManager: FileManager = .default
    ) throws -> LeafspanTrashedAttachment {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let source = orphaned.url.standardizedFileURL

        var info = Darwin.stat()
        guard source.path.withCString({ Darwin.lstat($0, &info) }) == 0 else {
            throw LeafspanAttachmentTrashError.missingSourceFile
        }
        if (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) {
            throw LeafspanAttachmentTrashError.symbolicLinkNotAllowed
        }
        let resolvedSource = source.resolvingSymlinksInPath()
        guard resolvedSource.path.hasPrefix(rootPrefix) else {
            throw LeafspanAttachmentTrashError.outsideWorkspace
        }

        let data = try Data(contentsOf: resolvedSource)
        let digest = sha256Hex(of: data)
        let id = UUID().uuidString
        let fileName = resolvedSource.lastPathComponent
        let entryDir = trashDirectoryURL(for: root).appendingPathComponent(id, isDirectory: true)
        try fileManager.createDirectory(at: entryDir, withIntermediateDirectories: true)

        let trashedFileURL = entryDir.appendingPathComponent(fileName, isDirectory: false)
        try fileManager.moveItem(at: resolvedSource, to: trashedFileURL)

        let record = LeafspanTrashedAttachmentRecord(
            id: id,
            originalRelativePath: orphaned.relativePath,
            fileName: fileName,
            byteSize: UInt64(data.count),
            sha256: digest,
            trashedAt: Date(),
            noteContext: noteContext
        )
        let manifestURL = entryDir.appendingPathComponent("manifest.json", isDirectory: false)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(record)
        try manifestData.write(to: manifestURL, options: .atomic)

        return LeafspanTrashedAttachment(record: record, trashedFileURL: trashedFileURL)
    }

    public static func listTrashed(
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> [LeafspanTrashedAttachment] {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let trashDir = trashDirectoryURL(for: root)
        guard let entries = try? fileManager.contentsOfDirectory(
            at: trashDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var items: [LeafspanTrashedAttachment] = []

        for entryDir in entries {
            let manifestURL = entryDir.appendingPathComponent("manifest.json", isDirectory: false)
            guard let data = try? Data(contentsOf: manifestURL),
                  let record = try? decoder.decode(LeafspanTrashedAttachmentRecord.self, from: data) else {
                continue
            }
            let payloadURL = entryDir.appendingPathComponent(record.fileName, isDirectory: false)
            guard fileManager.fileExists(atPath: payloadURL.path) else { continue }
            items.append(LeafspanTrashedAttachment(record: record, trashedFileURL: payloadURL))
        }

        return items.sorted { $0.record.trashedAt > $1.record.trashedAt }
    }

    public static func restore(
        _ id: String,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) throws -> LeafspanAttachmentRestoreResult {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let entryDir = trashDirectoryURL(for: root).appendingPathComponent(id, isDirectory: true)
        let manifestURL = entryDir.appendingPathComponent("manifest.json", isDirectory: false)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: manifestURL),
              let record = try? decoder.decode(LeafspanTrashedAttachmentRecord.self, from: data) else {
            throw LeafspanAttachmentTrashError.invalidTrashRecord
        }

        let payloadURL = entryDir.appendingPathComponent(record.fileName, isDirectory: false)
        guard fileManager.fileExists(atPath: payloadURL.path) else {
            throw LeafspanAttachmentTrashError.missingTrashedFile
        }

        let intendedDestination = root.appendingPathComponent(record.originalRelativePath).standardizedFileURL
        guard intendedDestination.path.hasPrefix(rootPrefix) else {
            throw LeafspanAttachmentTrashError.outsideWorkspace
        }

        let parentDir = intendedDestination.deletingLastPathComponent()
        try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var finalDestination = intendedDestination
        var disambiguated = false
        if fileManager.fileExists(atPath: finalDestination.path) {
            let stem = intendedDestination.deletingPathExtension().lastPathComponent
            let ext = intendedDestination.pathExtension
            var found = false
            for idx in 1...10_000 {
                let candidateName = ext.isEmpty ? "\(stem)-restored-\(idx)" : "\(stem)-restored-\(idx).\(ext)"
                let candidate = parentDir.appendingPathComponent(candidateName)
                if !fileManager.fileExists(atPath: candidate.path) {
                    finalDestination = candidate
                    disambiguated = true
                    found = true
                    break
                }
            }
            if !found {
                throw LeafspanAttachmentTrashError.invalidTrashRecord
            }
        }

        try fileManager.moveItem(at: payloadURL, to: finalDestination)
        try? fileManager.removeItem(at: entryDir)

        let rel = finalDestination.path.hasPrefix(rootPrefix)
            ? String(finalDestination.path.dropFirst(rootPrefix.count))
            : finalDestination.lastPathComponent
        return LeafspanAttachmentRestoreResult(
            restoredURL: finalDestination,
            restoredRelativePath: rel,
            disambiguated: disambiguated
        )
    }

    public static func permanentlyDelete(
        _ id: String,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) throws {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let entryDir = trashDirectoryURL(for: root).appendingPathComponent(id, isDirectory: true)
        guard fileManager.fileExists(atPath: entryDir.path) else {
            throw LeafspanAttachmentTrashError.invalidTrashRecord
        }
        try fileManager.removeItem(at: entryDir)
    }

    static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Semantics-Preserving Attachment Import & Content Deduplication

public struct LeafspanStoredAttachmentResult: Equatable, Sendable {
    public let relativePath: String
    public let fileURL: URL
    public let deduplicated: Bool

    public init(relativePath: String, fileURL: URL, deduplicated: Bool) {
        self.relativePath = relativePath
        self.fileURL = fileURL
        self.deduplicated = deduplicated
    }
}

public enum LeafspanAttachmentImporter: Sendable {
    public static func storeAttachment(
        _ data: Data,
        for noteURL: URL,
        in workspaceRoot: URL,
        stem: String,
        fileExtension: String,
        allowedExtensions: Set<String> = ["png", "pdf"],
        deduplicateSameScopeContent: Bool = true,
        fileManager: FileManager = .default
    ) -> LeafspanStoredAttachmentResult? {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let note = noteURL.standardizedFileURL
        let resolvedNote = note.resolvingSymlinksInPath()
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"

        let ext = fileExtension.lowercased()
        guard resolvedNote.path.hasPrefix(rootPrefix),
              ["md", "markdown"].contains(note.pathExtension.lowercased()),
              allowedExtensions.contains(ext),
              !data.isEmpty,
              stem.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            return nil
        }

        let folder = note.deletingLastPathComponent().appendingPathComponent("attachments", isDirectory: true)
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let resolvedFolder = folder.standardizedFileURL.resolvingSymlinksInPath()
            guard resolvedFolder.path.hasPrefix(rootPrefix) else { return nil }

            if deduplicateSameScopeContent {
                if let existing = findIdenticalAttachment(
                    matching: data,
                    extension: ext,
                    in: resolvedFolder,
                    fileManager: fileManager
                ) {
                    return LeafspanStoredAttachmentResult(
                        relativePath: "attachments/" + existing.lastPathComponent,
                        fileURL: existing,
                        deduplicated: true
                    )
                }
            }

            for index in 1...10_000 {
                let suffix = index == 1 ? "" : "-\(index)"
                let filename = stem + suffix + "." + ext
                let destination = folder.appendingPathComponent(filename)
                let descriptor = destination.path.withCString {
                    Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o644))
                }
                if descriptor < 0 {
                    if errno == EEXIST { continue }
                    return nil
                }
                let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                do {
                    try handle.write(contentsOf: data)
                    try handle.close()
                    return LeafspanStoredAttachmentResult(
                        relativePath: "attachments/" + filename,
                        fileURL: destination.standardizedFileURL,
                        deduplicated: false
                    )
                } catch {
                    try? handle.close()
                    if (try? Data(contentsOf: destination)) == data {
                        try? fileManager.removeItem(at: destination)
                    }
                    return nil
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    private static func findIdenticalAttachment(
        matching data: Data,
        extension ext: String,
        in folder: URL,
        fileManager: FileManager
    ) -> URL? {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let targetCount = data.count
        var targetHash: String?

        for candidate in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard candidate.pathExtension.lowercased() == ext,
                  let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true,
                  values.fileSize == targetCount else {
                continue
            }
            guard let candidateData = try? Data(contentsOf: candidate) else { continue }
            if targetHash == nil {
                targetHash = LeafspanAttachmentTrashManager.sha256Hex(of: data)
            }
            if LeafspanAttachmentTrashManager.sha256Hex(of: candidateData) == targetHash {
                return candidate.standardizedFileURL
            }
        }
        return nil
    }
}
