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
    public let skippedCloudPlaceholderCount: Int

    public var isCloudAuditIncomplete: Bool {
        skippedCloudPlaceholderCount > 0
    }

    public var reclaimableBytes: UInt64 {
        orphanedAttachments.reduce(0) { $0 + $1.byteSize }
    }

    public init(
        scannedNotes: Int,
        scannedSidecars: Int = 0,
        scannedAttachments: Int,
        orphanedAttachments: [LeafspanOrphanedAttachment],
        referenceGraph: LeafspanAttachmentReferenceGraph = LeafspanAttachmentReferenceGraph(),
        skippedCloudPlaceholderCount: Int = 0
    ) {
        self.scannedNotes = scannedNotes
        self.scannedSidecars = scannedSidecars
        self.scannedAttachments = scannedAttachments
        self.orphanedAttachments = orphanedAttachments
        self.referenceGraph = referenceGraph
        self.skippedCloudPlaceholderCount = skippedCloudPlaceholderCount
    }
}

public enum LeafspanAttachmentAuditor: Sendable {
    public static let noteExtensions: Set<String> = ["md", "markdown"]
    public static let bundleExtensions: Set<String> = ["leafnote", "mindmap", "xmind"]
    public static let attachmentExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "svg"
    ]
    public static let scopedAttachmentExtensions: Set<String> = ["pdf"]
    public static let scopedAttachmentDirectories: Set<String> = [
        "attachments", "resources", "assets"
    ]

    private static let trashFolderComponents = [".leafspan", "attachment-trash"]

    private struct WorkspaceScanResult {
        let noteURLs: [URL]
        let sidecarURLs: [URL]
        let attachmentURLs: [(url: URL, rel: String, size: UInt64, isEvicted: Bool)]
        let skippedCloudPlaceholderCount: Int
    }

    private struct ReferenceScanContext {
        let workspaceRoot: URL
        let rootPrefix: String
        let attachmentByPath: [String: String]
        let attachmentPathsByLowerName: [String: [String]]
        let fileManager: FileManager
    }

    private struct SourceLocation {
        let sourceRel: String
        let sourceFolder: String
        let sourceDir: URL
    }

    public static func audit(
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> LeafspanAttachmentAuditReport {
        let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
        var isRootDir: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isRootDir), isRootDir.boolValue else {
            return LeafspanAttachmentAuditReport(
                scannedNotes: 0,
                scannedSidecars: 0,
                scannedAttachments: 0,
                orphanedAttachments: []
            )
        }
        let rootPath = root.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let ignoreRules = LeafspanIgnoreRules.load(fromWorkspaceRoot: root, fileManager: fileManager)

        guard let scan = scanWorkspace(
            root: root,
            rootPrefix: rootPrefix,
            ignoreRules: ignoreRules,
            fileManager: fileManager
        ) else {
            return LeafspanAttachmentAuditReport(
                scannedNotes: 0,
                scannedSidecars: 0,
                scannedAttachments: 0,
                orphanedAttachments: []
            )
        }

        let context = makeReferenceScanContext(
            workspaceRoot: root,
            rootPrefix: rootPrefix,
            attachmentURLs: scan.attachmentURLs,
            fileManager: fileManager
        )

        var edges: [LeafspanAttachmentReferenceEdge] = []
        var referencedByAttachmentPath: [String: Set<String>] = [:]
        var skippedCloudCount = scan.skippedCloudPlaceholderCount
        var unreadableSourceCount = 0

        collectNoteReferences(
            noteURLs: scan.noteURLs,
            context: context,
            edges: &edges,
            referencedByAttachmentPath: &referencedByAttachmentPath,
            skippedCloudCount: &skippedCloudCount,
            unreadableSourceCount: &unreadableSourceCount
        )
        collectSidecarReferences(
            sidecarURLs: scan.sidecarURLs,
            context: context,
            edges: &edges,
            referencedByAttachmentPath: &referencedByAttachmentPath,
            skippedCloudCount: &skippedCloudCount,
            unreadableSourceCount: &unreadableSourceCount
        )

        let (nodes, orphaned) = buildNodesAndOrphans(
            attachmentURLs: scan.attachmentURLs,
            referencedByAttachmentPath: referencedByAttachmentPath,
            suppressOrphans: skippedCloudCount > 0 || unreadableSourceCount > 0
        )

        let graph = LeafspanAttachmentReferenceGraph(edges: edges, attachmentNodes: nodes)
        return LeafspanAttachmentAuditReport(
            scannedNotes: scan.noteURLs.count,
            scannedSidecars: scan.sidecarURLs.count,
            scannedAttachments: scan.attachmentURLs.count,
            orphanedAttachments: orphaned,
            referenceGraph: graph,
            skippedCloudPlaceholderCount: skippedCloudCount
        )
    }

    private static func scanWorkspace(
        root: URL,
        rootPrefix: String,
        ignoreRules: LeafspanIgnoreRules,
        fileManager: FileManager
    ) -> WorkspaceScanResult? {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            return nil
        }

        var noteURLs: [URL] = []
        var sidecarURLs: [URL] = []
        var attachmentURLs: [(url: URL, rel: String, size: UInt64, isEvicted: Bool)] = []
        var skippedCloudPlaceholderCount = 0

        while let next = enumerator.nextObject() as? URL {
            guard let values = try? next.resourceValues(
                forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
            ) else { continue }
            if values.isSymbolicLink == true {
                if values.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            guard case .success(let validated) = LeafspanPathSecurity.validateContainedURL(
                next,
                in: root,
                allowSymlinks: false,
                fileManager: fileManager
            ) else {
                if values.isDirectory == true { enumerator.skipDescendants() }
                continue
            }

            let name = validated.lastPathComponent
            let rel = relativePath(of: validated, rootPrefix: rootPrefix)
            let isDir = values.isDirectory == true
            if ignoreRules.isIgnored(relativePath: rel, isDirectory: isDir) {
                if isDir { enumerator.skipDescendants() }
                continue
            }

            if isDir {
                handleScannedDirectory(
                    std: validated,
                    root: root,
                    name: name,
                    rel: rel,
                    ext: validated.pathExtension.lowercased(),
                    enumerator: enumerator,
                    fileManager: fileManager,
                    sidecarURLs: &sidecarURLs,
                    skippedCloudPlaceholderCount: &skippedCloudPlaceholderCount
                )
                continue
            }

            guard values.isRegularFile == true, name != ".DS_Store" else { continue }
            classifyRegularFile(
                validated,
                name: name,
                rel: rel,
                fileSize: values.fileSize,
                fileManager: fileManager,
                noteURLs: &noteURLs,
                sidecarURLs: &sidecarURLs,
                attachmentURLs: &attachmentURLs,
                skippedCloudPlaceholderCount: &skippedCloudPlaceholderCount
            )
        }

        return WorkspaceScanResult(
            noteURLs: noteURLs,
            sidecarURLs: sidecarURLs,
            attachmentURLs: attachmentURLs,
            skippedCloudPlaceholderCount: skippedCloudPlaceholderCount
        )
    }

    private static func classifyRegularFile(
        _ validated: URL,
        name: String,
        rel: String,
        fileSize: Int?,
        fileManager: FileManager,
        noteURLs: inout [URL],
        sidecarURLs: inout [URL],
        attachmentURLs: inout [(url: URL, rel: String, size: UInt64, isEvicted: Bool)],
        skippedCloudPlaceholderCount: inout Int
    ) {
        if let unwrappedName = unwrappedICloudPlaceholderName(name) {
            let unwrappedExt = (unwrappedName as NSString).pathExtension.lowercased()
            let relFolder = (rel as NSString).deletingLastPathComponent
            let unwrappedRel = relFolder.isEmpty ? unwrappedName : "\(relFolder)/\(unwrappedName)"
            if noteExtensions.contains(unwrappedExt)
                || bundleExtensions.contains(unwrappedExt)
                || isLeafspanSidecarRelativePath(unwrappedRel, ext: unwrappedExt) {
                skippedCloudPlaceholderCount += 1
            }
            return
        }

        let ext = validated.pathExtension.lowercased()
        let isEvicted = LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validated, fileManager: fileManager)
        if isLeafspanSidecarRelativePath(rel, ext: ext) {
            if isEvicted { skippedCloudPlaceholderCount += 1 } else { sidecarURLs.append(validated) }
            return
        }
        if rel.hasPrefix(".leafspan/") { return }

        if noteExtensions.contains(ext) {
            if isEvicted { skippedCloudPlaceholderCount += 1 } else { noteURLs.append(validated) }
        } else if isTrackableAttachment(url: validated, relativePath: rel, ext: ext) {
            let size = UInt64(max(0, fileSize ?? 0))
            attachmentURLs.append((validated, rel, size, isEvicted))
        }
    }

    private static func unwrappedICloudPlaceholderName(_ filename: String) -> String? {
        guard filename.hasPrefix("."),
              filename.hasSuffix(".icloud"),
              filename.count > ".icloud".count + 1 else {
            return nil
        }
        let start = filename.index(after: filename.startIndex)
        let end = filename.index(filename.endIndex, offsetBy: -".icloud".count)
        let inner = String(filename[start..<end])
        return inner.isEmpty ? nil : inner
    }

    private static func isLeafspanSidecarRelativePath(_ rel: String, ext: String) -> Bool {
        rel.hasPrefix(".leafspan/") && !rel.hasPrefix(".leafspan/attachment-trash/") && ext == "json"
    }

    private static func handleScannedDirectory(
        std: URL,
        root: URL,
        name: String,
        rel: String,
        ext: String,
        enumerator: FileManager.DirectoryEnumerator,
        fileManager: FileManager,
        sidecarURLs: inout [URL],
        skippedCloudPlaceholderCount: inout Int
    ) {
        if name == ".git" || name == ".Trash" || rel == ".leafspan/attachment-trash" {
            enumerator.skipDescendants()
            return
        }
        if bundleExtensions.contains(ext) {
            // Collect package sidecar JSON inside document bundles, then skip internal bundle assets.
            let candidates = [
                std.appendingPathComponent("manifest.json"),
                std.appendingPathComponent("document.json"),
                std.appendingPathComponent("content.json"),
                std.appendingPathComponent("metadata.json")
            ]
            for candidate in candidates {
                guard case .success(let validatedCandidate) = LeafspanPathSecurity.validateContainedURL(
                    candidate,
                    in: root,
                    allowSymlinks: false,
                    fileManager: fileManager
                ) else {
                    continue
                }
                if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedCandidate, fileManager: fileManager) {
                    skippedCloudPlaceholderCount += 1
                    continue
                }
                if fileManager.fileExists(atPath: validatedCandidate.path) {
                    sidecarURLs.append(validatedCandidate)
                }
            }
            enumerator.skipDescendants()
        }
    }

    private static func makeReferenceScanContext(
        workspaceRoot: URL,
        rootPrefix: String,
        attachmentURLs: [(url: URL, rel: String, size: UInt64, isEvicted: Bool)],
        fileManager: FileManager
    ) -> ReferenceScanContext {
        let attachmentByPath: [String: String] = Dictionary(
            attachmentURLs.map { ($0.url.path, $0.rel) },
            uniquingKeysWith: { existing, _ in existing }
        )
        var attachmentPathsByLowerName: [String: [String]] = [:]
        for item in attachmentURLs {
            attachmentPathsByLowerName[item.url.lastPathComponent.lowercased(), default: []].append(item.url.path)
        }
        return ReferenceScanContext(
            workspaceRoot: workspaceRoot,
            rootPrefix: rootPrefix,
            attachmentByPath: attachmentByPath,
            attachmentPathsByLowerName: attachmentPathsByLowerName,
            fileManager: fileManager
        )
    }

    private static func collectNoteReferences(
        noteURLs: [URL],
        context: ReferenceScanContext,
        edges: inout [LeafspanAttachmentReferenceEdge],
        referencedByAttachmentPath: inout [String: Set<String>],
        skippedCloudCount: inout Int,
        unreadableSourceCount: inout Int
    ) {
        for noteURL in noteURLs {
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: noteURL, fileManager: context.fileManager) {
                skippedCloudCount += 1
                continue
            }
            guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: noteURL, fileManager: context.fileManager),
                  case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
                unreadableSourceCount += 1
                continue
            }
            let content = decoded.textNormalizedLF
            let sourceRel = relativePath(of: noteURL, rootPrefix: context.rootPrefix)
            let source = SourceLocation(
                sourceRel: sourceRel,
                sourceFolder: (sourceRel as NSString).deletingLastPathComponent,
                sourceDir: noteURL.deletingLastPathComponent()
            )

            var extracted: [(String, LeafspanAttachmentReferenceKind)] = []
            LeafspanAttachmentReferenceParser.extractReferences(from: content, into: &extracted)

            for item in extracted {
                recordReference(
                    rawTarget: item.0,
                    kind: item.1,
                    source: source,
                    context: context,
                    edges: &edges,
                    referencedByAttachmentPath: &referencedByAttachmentPath
                )
            }
        }
    }

    private static func collectSidecarReferences(
        sidecarURLs: [URL],
        context: ReferenceScanContext,
        edges: inout [LeafspanAttachmentReferenceEdge],
        referencedByAttachmentPath: inout [String: Set<String>],
        skippedCloudCount: inout Int,
        unreadableSourceCount: inout Int
    ) {
        for sidecarURL in sidecarURLs {
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: sidecarURL, fileManager: context.fileManager) {
                skippedCloudCount += 1
                continue
            }
            guard let jsonObject = decodeSidecarJSON(at: sidecarURL, fileManager: context.fileManager) else {
                unreadableSourceCount += 1
                continue
            }
            let sourceRel = relativePath(of: sidecarURL, rootPrefix: context.rootPrefix)
            let source = SourceLocation(
                sourceRel: sourceRel,
                sourceFolder: (sourceRel as NSString).deletingLastPathComponent,
                sourceDir: sidecarURL.deletingLastPathComponent()
            )
            for (raw, kind) in LeafspanAttachmentReferenceParser.extractSidecarTargets(from: jsonObject) {
                recordReference(
                    rawTarget: raw,
                    kind: kind,
                    source: source,
                    context: context,
                    edges: &edges,
                    referencedByAttachmentPath: &referencedByAttachmentPath
                )
            }
        }
    }

    private static func decodeSidecarJSON(at url: URL, fileManager: FileManager) -> Any? {
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url, fileManager: fileManager),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            return nil
        }
        return try? JSONSerialization.jsonObject(with: Data(decoded.textNormalizedLF.utf8))
    }

    private static func buildNodesAndOrphans(
        attachmentURLs: [(url: URL, rel: String, size: UInt64, isEvicted: Bool)],
        referencedByAttachmentPath: [String: Set<String>],
        suppressOrphans: Bool
    ) -> (nodes: [LeafspanAttachmentNodeSummary], orphaned: [LeafspanOrphanedAttachment]) {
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
            if !suppressOrphans && !item.isEvicted && sources.isEmpty {
                orphaned.append(
                    LeafspanOrphanedAttachment(url: item.url, relativePath: item.rel, byteSize: item.size)
                )
            }
        }

        nodes.sort { $0.relativePath < $1.relativePath }
        orphaned.sort { $0.relativePath < $1.relativePath }
        return (nodes, orphaned)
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

    private static func makeEdge(
        source: SourceLocation,
        targetRel: String?,
        rawTarget: String,
        kind: LeafspanAttachmentReferenceKind,
        isResolved: Bool
    ) -> LeafspanAttachmentReferenceEdge {
        let isCrossFolder: Bool
        if let targetRel {
            isCrossFolder = (targetRel as NSString).deletingLastPathComponent != source.sourceFolder
        } else {
            isCrossFolder = false
        }
        return LeafspanAttachmentReferenceEdge(
            sourceRelativePath: source.sourceRel,
            targetRelativePath: targetRel,
            rawTarget: rawTarget,
            kind: kind,
            isCrossFolder: isCrossFolder,
            isResolved: isResolved
        )
    }

    private static func recordReference(
        rawTarget: String,
        kind: LeafspanAttachmentReferenceKind,
        source: SourceLocation,
        context: ReferenceScanContext,
        edges: inout [LeafspanAttachmentReferenceEdge],
        referencedByAttachmentPath: inout [String: Set<String>]
    ) {
        let cleaned = cleanTarget(rawTarget, isWiki: kind == .wikiLink || kind == .wikiEmbed)
        guard !cleaned.isEmpty, !cleaned.contains("://"), !cleaned.hasPrefix("mailto:"), !cleaned.hasPrefix("data:") else {
            return
        }

        if kind == .wikiLink || kind == .wikiEmbed {
            recordWikiReference(
                cleaned: cleaned,
                rawTarget: rawTarget,
                kind: kind,
                source: source,
                context: context,
                edges: &edges,
                referencedByAttachmentPath: &referencedByAttachmentPath
            )
            return
        }

        recordStandardReference(
            cleaned: cleaned,
            rawTarget: rawTarget,
            kind: kind,
            source: source,
            context: context,
            edges: &edges,
            referencedByAttachmentPath: &referencedByAttachmentPath
        )
    }

    private static func recordWikiReference(
        cleaned initialCleaned: String,
        rawTarget: String,
        kind: LeafspanAttachmentReferenceKind,
        source: SourceLocation,
        context: ReferenceScanContext,
        edges: inout [LeafspanAttachmentReferenceEdge],
        referencedByAttachmentPath: inout [String: Set<String>]
    ) {
        var cleaned = initialCleaned
        if let aliasIdx = cleaned.firstIndex(of: "|") {
            cleaned = String(cleaned[..<aliasIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let hashIdx = cleaned.firstIndex(of: "#") {
            cleaned = String(cleaned[..<hashIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else { return }

        if cleaned.contains("/") {
            recordPathWikiReference(
                cleaned: cleaned,
                rawTarget: rawTarget,
                kind: kind,
                source: source,
                context: context,
                edges: &edges,
                referencedByAttachmentPath: &referencedByAttachmentPath
            )
            return
        }

        recordBasenameWikiReference(
            cleaned: cleaned,
            rawTarget: rawTarget,
            kind: kind,
            source: source,
            context: context,
            edges: &edges,
            referencedByAttachmentPath: &referencedByAttachmentPath
        )
    }

    private static func recordPathWikiReference(
        cleaned: String,
        rawTarget: String,
        kind: LeafspanAttachmentReferenceKind,
        source: SourceLocation,
        context: ReferenceScanContext,
        edges: inout [LeafspanAttachmentReferenceEdge],
        referencedByAttachmentPath: inout [String: Set<String>]
    ) {
        let relCandidate = resolveRelativeTarget(cleaned, from: source.sourceDir, workspaceRoot: context.workspaceRoot)
            .flatMap { isWithinWorkspace($0, context: context) ? $0 : nil }
        let rootCandidate = resolveFromWorkspaceRoot(cleaned, workspaceRoot: context.workspaceRoot)
            .flatMap { isWithinWorkspace($0, context: context) ? $0 : nil }
        let resolved: URL?
        if let relCandidate,
           context.attachmentByPath[relCandidate.path] != nil || context.fileManager.fileExists(atPath: relCandidate.path) {
            resolved = relCandidate
        } else if let rootCandidate,
                  context.attachmentByPath[rootCandidate.path] != nil || context.fileManager.fileExists(atPath: rootCandidate.path) {
            resolved = rootCandidate
        } else {
            resolved = rootCandidate ?? relCandidate
        }
        guard let resolved else {
            if isAttachmentLikePath(cleaned) {
                edges.append(
                    makeEdge(
                        source: source,
                        targetRel: nil,
                        rawTarget: rawTarget,
                        kind: kind,
                        isResolved: false
                    )
                )
            }
            return
        }

        let targetRel = relativePath(of: resolved, rootPrefix: context.rootPrefix)
        let resolvedExists = context.attachmentByPath[resolved.path] != nil
            || context.fileManager.fileExists(atPath: resolved.path)
        if context.attachmentByPath[resolved.path] != nil {
            referencedByAttachmentPath[resolved.path, default: []].insert(source.sourceRel)
        }
        edges.append(
            makeEdge(
                source: source,
                targetRel: targetRel,
                rawTarget: rawTarget,
                kind: kind,
                isResolved: resolvedExists
            )
        )
    }

    private static func recordBasenameWikiReference(
        cleaned: String,
        rawTarget: String,
        kind: LeafspanAttachmentReferenceKind,
        source: SourceLocation,
        context: ReferenceScanContext,
        edges: inout [LeafspanAttachmentReferenceEdge],
        referencedByAttachmentPath: inout [String: Set<String>]
    ) {
        let lowerName = URL(fileURLWithPath: cleaned).lastPathComponent.lowercased()
        if let matchedPaths = context.attachmentPathsByLowerName[lowerName], !matchedPaths.isEmpty {
            for path in matchedPaths {
                referencedByAttachmentPath[path, default: []].insert(source.sourceRel)
                if let targetRel = context.attachmentByPath[path] {
                    edges.append(
                        makeEdge(
                            source: source,
                            targetRel: targetRel,
                            rawTarget: rawTarget,
                            kind: kind,
                            isResolved: true
                        )
                    )
                }
            }
        } else if isAttachmentLikePath(cleaned) {
            edges.append(
                makeEdge(
                    source: source,
                    targetRel: nil,
                    rawTarget: rawTarget,
                    kind: kind,
                    isResolved: false
                )
            )
        }
    }

    private static func recordStandardReference(
        cleaned: String,
        rawTarget: String,
        kind: LeafspanAttachmentReferenceKind,
        source: SourceLocation,
        context: ReferenceScanContext,
        edges: inout [LeafspanAttachmentReferenceEdge],
        referencedByAttachmentPath: inout [String: Set<String>]
    ) {
        let resolved: URL?
        if kind == .sidecarReference {
            resolved = resolveSidecarTarget(cleaned, from: source.sourceDir, context: context)
        } else {
            resolved = resolveRelativeTarget(cleaned, from: source.sourceDir, workspaceRoot: context.workspaceRoot)
        }

        guard let resolved else { return }
        guard isWithinWorkspace(resolved, context: context) else {
            if isAttachmentLikePath(cleaned) {
                edges.append(makeEdge(source: source, targetRel: nil, rawTarget: rawTarget, kind: kind, isResolved: false))
            }
            return
        }
        let resolvedPath = resolved.path
        let targetRel = relativePath(of: resolved, rootPrefix: context.rootPrefix)

        if context.attachmentByPath[resolvedPath] != nil {
            referencedByAttachmentPath[resolvedPath, default: []].insert(source.sourceRel)
            edges.append(makeEdge(source: source, targetRel: targetRel, rawTarget: rawTarget, kind: kind, isResolved: true))
        } else if context.fileManager.fileExists(atPath: resolvedPath) {
            edges.append(makeEdge(source: source, targetRel: targetRel, rawTarget: rawTarget, kind: kind, isResolved: true))
        } else if isAttachmentLikePath(cleaned) {
            edges.append(makeEdge(source: source, targetRel: targetRel, rawTarget: rawTarget, kind: kind, isResolved: false))
        }
    }

    private static func resolveSidecarTarget(
        _ cleaned: String,
        from sourceDir: URL,
        context: ReferenceScanContext
    ) -> URL? {
        var candidates: [URL] = []
        if let rootURL = resolveFromWorkspaceRoot(cleaned, workspaceRoot: context.workspaceRoot) {
            candidates.append(rootURL)
        }
        if let relURL = resolveRelativeTarget(cleaned, from: sourceDir, workspaceRoot: context.workspaceRoot) {
            candidates.append(relURL)
        }
        let bundleExt = sourceDir.pathExtension.lowercased()
        if bundleExtensions.contains(bundleExt),
           let parentURL = resolveRelativeTarget(
               cleaned,
               from: sourceDir.deletingLastPathComponent(),
               workspaceRoot: context.workspaceRoot
           ) {
            candidates.append(parentURL)
        }
        if let existing = candidates.first(where: { candidate in
            isWithinWorkspace(candidate, context: context)
                && (context.attachmentByPath[candidate.path] != nil
                    || context.fileManager.fileExists(atPath: candidate.path))
        }) {
            return existing
        }
        return candidates.first(where: { isWithinWorkspace($0, context: context) }) ?? candidates.first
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
                // Strip optional Markdown title suffix (`"Title"`, `'Title'`, or trailing `(Title)`)
                // without truncating filenames like `Screenshot (1).png`.
                if let quoteRange = cleaned.range(of: #"\s+["']"#, options: .regularExpression) {
                    cleaned = String(cleaned[..<quoteRange.lowerBound])
                } else if let parenTitleRange = cleaned.range(of: #"\s+\([^)]*\)$"#, options: .regularExpression) {
                    cleaned = String(cleaned[..<parenTitleRange.lowerBound])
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

    private static func isWithinWorkspace(_ url: URL, context: ReferenceScanContext) -> Bool {
        let stdPath = url.standardizedFileURL.path
        guard stdPath == context.workspaceRoot.path || stdPath.hasPrefix(context.rootPrefix) else {
            return false
        }
        if context.fileManager.fileExists(atPath: stdPath) {
            let resolvedPath = url.standardizedFileURL.resolvingSymlinksInPath().path
            return resolvedPath == context.workspaceRoot.path || resolvedPath.hasPrefix(context.rootPrefix)
        }
        return true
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
}

private enum LeafspanAttachmentReferenceParser {
    static func extractReferences(
        from content: String,
        into results: inout [(String, LeafspanAttachmentReferenceKind)]
    ) {
        let bomStripped = content.hasPrefix("\u{FEFF}") ? String(content.dropFirst()) : content
        let lines = LeafspanPreviewCodeFence.splitLinesNormalized(bomStripped)
        var activeFence: LeafspanPreviewCodeFence?

        for line in lines {
            if let fence = activeFence {
                if fence.isClosed(by: line) {
                    activeFence = nil
                }
                continue
            }
            if let opening = LeafspanPreviewCodeFence.parse(line) {
                activeFence = opening
                continue
            }
            let stripped = LeafspanWorkspaceIndexParser.stripInlineCodeSpans(line)
            extractMarkdownTargets(fromLine: stripped, into: &results)
            extractMarkdownReferenceDefinitions(fromLine: stripped, into: &results)
            extractWikiTargets(fromLine: stripped, into: &results)
            extractHTMLTargets(fromLine: stripped, into: &results)
        }
    }

    private static func extractMarkdownTargets(
        fromLine line: String,
        into results: inout [(String, LeafspanAttachmentReferenceKind)]
    ) {
        var cursor = line.startIndex
        while let openBracket = line[cursor...].firstIndex(of: "[") {
            if LeafspanWorkspaceIndexParser.isEscaped(in: line, at: openBracket) {
                cursor = line.index(after: openBracket)
                continue
            }
            let isImage: Bool
            if openBracket > line.startIndex {
                let bangIdx = line.index(before: openBracket)
                isImage = line[bangIdx] == "!" && !LeafspanWorkspaceIndexParser.isEscaped(in: line, at: bangIdx)
            } else {
                isImage = false
            }
            let nextIdx = line.index(after: openBracket)
            if nextIdx < line.endIndex && line[nextIdx] == "[" {
                cursor = line.index(after: nextIdx)
                continue
            }
            guard let closeBracket = LeafspanWorkspaceIndexParser.closingBracketIndex(in: line, from: nextIdx) else {
                cursor = nextIdx
                continue
            }
            let afterBracket = line.index(after: closeBracket)
            guard afterBracket < line.endIndex, line[afterBracket] == "(" else {
                cursor = nextIdx
                continue
            }
            let targetStart = line.index(after: afterBracket)
            guard let closeParen = LeafspanWorkspaceIndexParser.closingLinkParenIndex(in: line, from: targetStart) else {
                cursor = targetStart
                continue
            }
            let rawTarget = String(line[targetStart..<closeParen])
            results.append((rawTarget, isImage ? .markdownEmbed : .markdownLink))
            // Re-scan nested bracketed content (e.g., `[![thumb](a.png)](b.pdf)`).
            cursor = line[nextIdx..<closeBracket].contains("[") ? nextIdx : line.index(after: closeParen)
        }
    }

    private static func extractMarkdownReferenceDefinitions(
        fromLine line: String,
        into results: inout [(String, LeafspanAttachmentReferenceKind)]
    ) {
        guard let regex = referenceDefinitionRegex else { return }
        let ns = line as NSString
        for match in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges > 1 else { continue }
            results.append((ns.substring(with: match.range(at: 1)), .markdownReferenceDefinition))
        }
    }

    private static func extractWikiTargets(
        fromLine line: String,
        into results: inout [(String, LeafspanAttachmentReferenceKind)]
    ) {
        var cursor = line.startIndex
        while let openRange = line.range(of: "[[", range: cursor..<line.endIndex) {
            if LeafspanWorkspaceIndexParser.isEscaped(in: line, at: openRange.lowerBound) {
                cursor = line.index(after: openRange.lowerBound)
                continue
            }
            let isEmbed: Bool
            if openRange.lowerBound > line.startIndex {
                let bangIdx = line.index(before: openRange.lowerBound)
                isEmbed = line[bangIdx] == "!" && !LeafspanWorkspaceIndexParser.isEscaped(in: line, at: bangIdx)
            } else {
                isEmbed = false
            }
            guard let closeRange = line.range(of: "]]", range: openRange.upperBound..<line.endIndex) else {
                break
            }
            cursor = closeRange.upperBound
            let target = String(line[openRange.upperBound..<closeRange.lowerBound])
            if !target.isEmpty {
                results.append((target, isEmbed ? .wikiEmbed : .wikiLink))
            }
        }
    }

    private static func extractHTMLTargets(
        fromLine line: String,
        into results: inout [(String, LeafspanAttachmentReferenceKind)]
    ) {
        let ns = line as NSString
        for regex in htmlTargetRegexes {
            for match in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                guard match.numberOfRanges > 1 else { continue }
                results.append((ns.substring(with: match.range(at: 1)), .htmlEmbed))
            }
        }
    }

    private static let referenceDefinitionRegex = try? NSRegularExpression(
        pattern: #"^\s{0,3}\[[^\]\n]+\]:\s*(<[^>\n]+>|[^\s\n]+)"#
    )

    private static let htmlTargetRegexes: [NSRegularExpression] = [
        #"<(?:img|embed|source)\b[^>]*\bsrc\s*=\s*["']([^"'\n]+)["']"#,
        #"<object\b[^>]*\bdata\s*=\s*["']([^"'\n]+)["']"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    static func extractSidecarTargets(from json: Any) -> [(String, LeafspanAttachmentReferenceKind)] {
        var targets: [(String, LeafspanAttachmentReferenceKind)] = []
        if let dict = json as? [String: Any] {
            if let annotations = dict["annotations"] as? [String: Any] {
                for key in annotations.keys where isSidecarCandidatePath(key) {
                    targets.append((key, .sidecarReference))
                }
            }
            for (_, value) in dict {
                targets.append(contentsOf: extractSidecarTargets(from: value))
            }
        } else if let array = json as? [Any] {
            for item in array {
                targets.append(contentsOf: extractSidecarTargets(from: item))
            }
        } else if let str = json as? String {
            if isSidecarCandidatePath(str) {
                targets.append((str, .sidecarReference))
            } else if str.contains("[") || str.contains("<") {
                var embedded: [(String, LeafspanAttachmentReferenceKind)] = []
                extractReferences(from: str, into: &embedded)
                for (raw, kind) in embedded {
                    let mappedKind: LeafspanAttachmentReferenceKind =
                        (kind == .wikiLink || kind == .wikiEmbed) ? kind : .sidecarReference
                    targets.append((raw, mappedKind))
                }
            }
        }
        return targets
    }

    private static func isSidecarCandidatePath(_ candidate: String) -> Bool {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count < 1024, !trimmed.contains("\n"), !trimmed.contains("://") else {
            return false
        }
        let ext = URL(fileURLWithPath: trimmed).pathExtension.lowercased()
        return LeafspanAttachmentAuditor.attachmentExtensions.contains(ext)
            || LeafspanAttachmentAuditor.scopedAttachmentExtensions.contains(ext)
    }
}

