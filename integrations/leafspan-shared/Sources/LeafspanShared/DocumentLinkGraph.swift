import CoreGraphics
import Foundation

/// Directed relationship between two real workspace documents (`LINK-01`).
///
/// Only explicit document references (wikilinks, relative Markdown links, and
/// `.leafnote` node references) produce edges—never tag overlap or guessed links.
public enum LeafspanDocumentLinkDirection: String, Equatable, Hashable, Sendable {
    case outgoing
    case incoming
    case bidirectional
}

/// A real workspace document node rendered in the cross-document link graph (`LINK-01`).
public struct LeafspanDocumentLinkNode: Identifiable, Equatable, Sendable {
    public var id: String { relativePath }
    public let relativePath: String
    public let title: String
    public let kind: LeafspanIndexedDocumentKind
    public let hopDistance: Int
    public let isCenter: Bool
    public let directionFromCenter: LeafspanDocumentLinkDirection?
    public let outgoingCount: Int
    public let incomingCount: Int
    public let brokenLinkCount: Int
    public let isExpanded: Bool
    public let canExpand: Bool
    public let normalizedPosition: CGPoint

    public init(
        relativePath: String,
        title: String,
        kind: LeafspanIndexedDocumentKind,
        hopDistance: Int,
        isCenter: Bool,
        directionFromCenter: LeafspanDocumentLinkDirection?,
        outgoingCount: Int,
        incomingCount: Int,
        brokenLinkCount: Int,
        isExpanded: Bool,
        canExpand: Bool,
        normalizedPosition: CGPoint
    ) {
        self.relativePath = relativePath
        self.title = title
        self.kind = kind
        self.hopDistance = hopDistance
        self.isCenter = isCenter
        self.directionFromCenter = directionFromCenter
        self.outgoingCount = outgoingCount
        self.incomingCount = incomingCount
        self.brokenLinkCount = brokenLinkCount
        self.isExpanded = isExpanded
        self.canExpand = canExpand
        self.normalizedPosition = normalizedPosition
    }
}

/// A real cross-document edge in the link graph carrying heading anchor metadata (`LINK-01`).
public struct LeafspanDocumentLinkEdge: Identifiable, Equatable, Sendable {
    public let id: String
    public let fromRelativePath: String
    public let toRelativePath: String
    public let direction: LeafspanDocumentLinkDirection
    public let headingAnchors: [String]
    public let referenceCount: Int

    public init(
        id: String,
        fromRelativePath: String,
        toRelativePath: String,
        direction: LeafspanDocumentLinkDirection,
        headingAnchors: [String],
        referenceCount: Int
    ) {
        self.id = id
        self.fromRelativePath = fromRelativePath
        self.toRelativePath = toRelativePath
        self.direction = direction
        self.headingAnchors = headingAnchors
        self.referenceCount = referenceCount
    }
}

/// Snapshot of the real cross-document link graph anchored on one workspace document (`LINK-01`).
public struct LeafspanDocumentLinkGraph: Equatable, Sendable {
    public let workspaceRootPath: String
    public let indexRevision: UInt64
    public let centerRelativePath: String
    public let nodes: [LeafspanDocumentLinkNode]
    public let edges: [LeafspanDocumentLinkEdge]
    public let brokenLinks: [LeafspanResolvedLink]
    public let ambiguousLinks: [LeafspanResolvedLink]

    public var isEmpty: Bool { edges.isEmpty && brokenLinks.isEmpty && ambiguousLinks.isEmpty }
    public var centerNode: LeafspanDocumentLinkNode? { nodes.first(where: \.isCenter) }

    public init(
        workspaceRootPath: String,
        indexRevision: UInt64,
        centerRelativePath: String,
        nodes: [LeafspanDocumentLinkNode],
        edges: [LeafspanDocumentLinkEdge],
        brokenLinks: [LeafspanResolvedLink],
        ambiguousLinks: [LeafspanResolvedLink]
    ) {
        self.workspaceRootPath = workspaceRootPath
        self.indexRevision = indexRevision
        self.centerRelativePath = centerRelativePath
        self.nodes = nodes
        self.edges = edges
        self.brokenLinks = brokenLinks
        self.ambiguousLinks = ambiguousLinks
    }
}

/// Pure, deterministic builder for real cross-document link graphs (`LINK-01`).
///
/// Supports 1-hop default focus, on-demand multi-hop expansion (`expandedPaths`),
/// heading-anchor preservation, broken-link diagnostics without fake nodes,
/// and workspace-wide search-to-locate.
public enum LeafspanDocumentLinkGraphBuilder {
    private struct DirectedPair: Hashable {
        let from: String
        let to: String
    }

    public static func locateNodes(
        in index: LeafspanWorkspaceIndex,
        query: String,
        limit: Int = 20,
        excludingRelativePaths: Set<String> = []
    ) -> [LeafspanIndexSearchHit] {
        guard limit > 0 else { return [] }
        guard !excludingRelativePaths.isEmpty else {
            return index.search(query: query, limit: limit)
        }
        let excluded = Set(excludingRelativePaths.map { LeafspanWorkspaceIndex.normalizeRelativePath($0) })
        let fetchLimit = max(limit, min(index.documentCount, limit + excluded.count))
        return Array(
            index.search(query: query, limit: fetchLimit)
                .filter { !excluded.contains(LeafspanWorkspaceIndex.normalizeRelativePath($0.relativePath)) }
                .prefix(limit)
        )
    }

    public static func build(
        from index: LeafspanWorkspaceIndex,
        centeredAt relativePath: String,
        expandedPaths: Set<String> = [],
        maxNodes: Int = 36,
        protectedRelativePaths: Set<String> = []
    ) -> LeafspanDocumentLinkGraph {
        let centerKey = LeafspanWorkspaceIndex.normalizeRelativePath(relativePath)
        let normalizedProtected = Set(protectedRelativePaths.map { LeafspanWorkspaceIndex.normalizeRelativePath($0) })
        guard index.document(at: centerKey) != nil,
              !normalizedProtected.contains(centerKey) else {
            return LeafspanDocumentLinkGraph(
                workspaceRootPath: index.workspaceRootPath,
                indexRevision: index.revision,
                centerRelativePath: centerKey,
                nodes: [],
                edges: [],
                brokenLinks: [],
                ambiguousLinks: []
            )
        }

        let cap = max(2, maxNodes)
        let normalizedExpanded = Set(expandedPaths.map { LeafspanWorkspaceIndex.normalizeRelativePath($0) })
        var hopByPath: [String: Int] = [centerKey: 0]
        var frontier: [String] = [centerKey]
        var next = 0
        var directedAnchors: [DirectedPair: Set<String>] = [:]
        var directedCounts: [DirectedPair: Int] = [:]
        var brokenLinks: [LeafspanResolvedLink] = []
        var ambiguousLinks: [LeafspanResolvedLink] = []
        var expandedActual: Set<String> = []

        // Follow graph distance, not filename order: a requested deep expansion
        // becomes eligible only once an adjacent expansion makes it visible.
        while next < frontier.count {
            let source = frontier[next]
            next += 1
            guard let sourceHop = hopByPath[source] else { continue }
            expandedActual.insert(source)

            func reveal(_ neighbor: String) {
                guard hopByPath[neighbor] == nil, hopByPath.count < cap else { return }
                hopByPath[neighbor] = sourceHop + 1
                if normalizedExpanded.contains(neighbor), !normalizedProtected.contains(neighbor) {
                    frontier.append(neighbor)
                }
            }

            for resolved in index.outgoingLinks(from: source) {
                switch resolved.status {
                case .resolved(let target, _): reveal(target)
                case .broken:
                    if source == centerKey { brokenLinks.append(resolved) }
                case .ambiguous(let candidates):
                    if source == centerKey,
                       let filtered = visibleAmbiguousLink(
                           resolved,
                           candidates: candidates,
                           protectedRelativePaths: normalizedProtected
                       ) {
                        ambiguousLinks.append(filtered)
                    }
                }
            }

            for backlink in index.backlinks(to: source) {
                reveal(backlink.sourceRelativePath)
            }
        }

        // The source owns each occurrence. Backlinks drive traversal only; counting
        // both projections doubles references when both endpoints are expanded.
        for source in hopByPath.keys {
            for resolved in index.outgoingLinks(from: source) {
                guard case .resolved(let target, _) = resolved.status,
                      target != source, hopByPath[target] != nil,
                      expandedActual.contains(source) || expandedActual.contains(target)
                else { continue }
                let pair = DirectedPair(from: source, to: target)
                directedCounts[pair, default: 0] += 1
                if let anchor = resolved.link.headingAnchor, !anchor.isEmpty {
                    directedAnchors[pair, default: []].insert(anchor)
                }
            }
        }

        let edges = collapseDirectedEdges(directedCounts: directedCounts, directedAnchors: directedAnchors)
        let nodes = layoutNodes(
            index: index,
            centerKey: centerKey,
            hopByPath: hopByPath,
            expandedActual: expandedActual,
            directedCounts: directedCounts,
            protectedRelativePaths: normalizedProtected
        )

        return LeafspanDocumentLinkGraph(
            workspaceRootPath: index.workspaceRootPath,
            indexRevision: index.revision,
            centerRelativePath: centerKey,
            nodes: nodes,
            edges: edges,
            brokenLinks: brokenLinks,
            ambiguousLinks: ambiguousLinks
        )
    }

    private static func visibleAmbiguousLink(
        _ resolved: LeafspanResolvedLink,
        candidates: [String],
        protectedRelativePaths: Set<String>
    ) -> LeafspanResolvedLink? {
        let visibleCandidates = candidates.filter {
            !protectedRelativePaths.contains(LeafspanWorkspaceIndex.normalizeRelativePath($0))
        }
        guard !visibleCandidates.isEmpty else { return nil }
        return LeafspanResolvedLink(
            sourceRelativePath: resolved.sourceRelativePath,
            link: resolved.link,
            status: .ambiguous(candidates: visibleCandidates)
        )
    }

    private static func collapseDirectedEdges(
        directedCounts: [DirectedPair: Int],
        directedAnchors: [DirectedPair: Set<String>]
    ) -> [LeafspanDocumentLinkEdge] {
        var visitedPairs: Set<DirectedPair> = []
        var edges: [LeafspanDocumentLinkEdge] = []

        for pair in directedCounts.keys.sorted(by: { ($0.from, $0.to) < ($1.from, $1.to) }) {
            if visitedPairs.contains(pair) { continue }
            let reverse = DirectedPair(from: pair.to, to: pair.from)
            let forwardCount = directedCounts[pair] ?? 0
            let reverseCount = directedCounts[reverse] ?? 0
            visitedPairs.insert(pair)

            if reverseCount > 0 {
                visitedPairs.insert(reverse)
                let combinedAnchors = (directedAnchors[pair] ?? []).union(directedAnchors[reverse] ?? []).sorted()
                edges.append(LeafspanDocumentLinkEdge(
                    id: "\(pair.from)<->\(pair.to)",
                    fromRelativePath: pair.from,
                    toRelativePath: pair.to,
                    direction: .bidirectional,
                    headingAnchors: combinedAnchors,
                    referenceCount: forwardCount + reverseCount
                ))
            } else {
                let anchors = (directedAnchors[pair] ?? []).sorted()
                edges.append(LeafspanDocumentLinkEdge(
                    id: "\(pair.from)->\(pair.to)",
                    fromRelativePath: pair.from,
                    toRelativePath: pair.to,
                    direction: .outgoing,
                    headingAnchors: anchors,
                    referenceCount: forwardCount
                ))
            }
        }
        return edges
    }

    private static func layoutNodes(
        index: LeafspanWorkspaceIndex,
        centerKey: String,
        hopByPath: [String: Int],
        expandedActual: Set<String>,
        directedCounts: [DirectedPair: Int],
        protectedRelativePaths: Set<String>
    ) -> [LeafspanDocumentLinkNode] {
        let groupedByHop = Dictionary(grouping: hopByPath.keys, by: { hopByPath[$0] ?? 1 })
        var nodes: [LeafspanDocumentLinkNode] = []
        nodes.reserveCapacity(hopByPath.count)

        for hop in groupedByHop.keys.sorted() {
            let paths = (groupedByHop[hop] ?? []).sorted()
            for (idx, path) in paths.enumerated() {
                guard let doc = index.document(at: path) else { continue }
                let isProtected = protectedRelativePaths.contains(path)
                let position = radialPosition(hop: hop, index: idx, totalInRing: paths.count)
                let outgoingAll = isProtected ? [] : index.outgoingLinks(from: path)
                let resolvedOutCount = isProtected ? 0 : outgoingAll.filter { $0.targetRelativePath != nil && $0.targetRelativePath != path }.count
                let brokenCount = isProtected ? 0 : outgoingAll.filter(\.isBroken).count
                let backlinks = isProtected ? [] : index.backlinks(to: path)
                let incomingCount = isProtected ? 0 : backlinks.count
                let hasUnrevealedNeighbor = !isProtected && (
                    outgoingAll.contains { resolved in
                        if let target = resolved.targetRelativePath, hopByPath[target] == nil {
                            return true
                        }
                        return false
                    } || backlinks.contains { hopByPath[$0.sourceRelativePath] == nil }
                )

                let directionFromCenter: LeafspanDocumentLinkDirection?
                if path == centerKey {
                    directionFromCenter = nil
                } else {
                    let hasOut = (directedCounts[DirectedPair(from: centerKey, to: path)] ?? 0) > 0
                    let hasIn = (directedCounts[DirectedPair(from: path, to: centerKey)] ?? 0) > 0
                    if hasOut && hasIn { directionFromCenter = .bidirectional }
                    else if hasOut { directionFromCenter = .outgoing }
                    else if hasIn { directionFromCenter = .incoming }
                    else { directionFromCenter = nil }
                }

                let isExpanded = !isProtected && expandedActual.contains(path)
                let canExpand = !isProtected && !isExpanded && hasUnrevealedNeighbor
                nodes.append(LeafspanDocumentLinkNode(
                    relativePath: path,
                    title: doc.title,
                    kind: doc.kind,
                    hopDistance: hop,
                    isCenter: path == centerKey,
                    directionFromCenter: directionFromCenter,
                    outgoingCount: resolvedOutCount,
                    incomingCount: incomingCount,
                    brokenLinkCount: brokenCount,
                    isExpanded: isExpanded,
                    canExpand: canExpand,
                    normalizedPosition: position
                ))
            }
        }
        return nodes
    }

    private static func radialPosition(hop: Int, index: Int, totalInRing: Int) -> CGPoint {
        guard hop > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let angle = (Double(index) / Double(max(1, totalInRing))) * (.pi * 2.0) - (.pi / 2.0)
        let baseRadiusX = hop == 1 ? 0.30 : 0.43
        let baseRadiusY = hop == 1 ? 0.28 : 0.41
        let stagger = totalInRing > 6 && index % 2 == 1 ? 0.04 : 0.0
        let x = min(0.94, max(0.06, 0.5 + cos(angle) * (baseRadiusX + stagger)))
        let y = min(0.90, max(0.10, 0.5 + sin(angle) * (baseRadiusY + stagger)))
        return CGPoint(x: x, y: y)
    }
}


/// Safely creates a missing Markdown note from a broken wikilink or relative
/// Markdown link inside the active workspace without overwriting existing files
/// or allowing path traversal outside the workspace root.
public enum LeafspanBrokenLinkNoteCreator: Sendable {
    public enum Failure: LocalizedError, Equatable, Sendable {
        case invalidTarget(String)
        case outsideWorkspace(String)

        public var errorDescription: String? {
            localizedDescription(for: .resolve())
        }

        public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
            switch self {
            case .invalidTarget(let target):
                return language.localized(
                    en: "Cannot create a Markdown note from link target \"\(target)\".",
                    zh: "无法根据链接目标“\(target)”创建 Markdown 笔记。",
                    ja: "リンク先「\(target)」から Markdown ノートを作成できません。"
                )
            case .outsideWorkspace(let target):
                return language.localized(
                    en: "Link target \"\(target)\" resolves outside the active workspace.",
                    zh: "链接目标“\(target)”超出了当前工作区范围。",
                    ja: "リンク先「\(target)」は現在のワークスペース外を指しています。"
                )
            }
        }
    }

    /// Computes the canonical Markdown file URL for a broken link target, or
    /// returns `nil` for web URLs, empty targets, non-Markdown files, or paths
    /// that escape `workspaceRoot`.
    public static func proposedNoteURL(
        for rawTarget: String,
        relativeTo sourceURL: URL,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        var cleaned = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("[[") && cleaned.hasSuffix("]]") && cleaned.count >= 4 {
            cleaned = String(cleaned.dropFirst(2).dropLast(2))
        }
        if let pipeIndex = cleaned.firstIndex(of: "|") {
            cleaned = String(cleaned[..<pipeIndex])
        }
        if let hashIndex = cleaned.firstIndex(of: "#") {
            cleaned = String(cleaned[..<hashIndex])
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("<") && cleaned.hasSuffix(">") && cleaned.count >= 2 {
            cleaned = String(cleaned.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty, !hasDisallowedScheme(cleaned) else { return nil }

        let decoded = (cleaned.removingPercentEncoding ?? cleaned)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decoded.isEmpty,
              !decoded.hasSuffix("/"),
              !decoded.contains(where: { $0 == "\0" || $0.isNewline }),
              !hasDisallowedScheme(decoded) else {
            return nil
        }

        let components = decoded.split(separator: "/").map(String.init)
        guard !components.isEmpty,
              !components.contains(where: { $0.contains(":") }),
              let lastComponent = components.last,
              lastComponent != ".",
              lastComponent != ".." else {
            return nil
        }

        let isRootRelative = decoded.hasPrefix("/")
        let relativeSubpath = components.joined(separator: "/")
        let ext = (lastComponent as NSString).pathExtension.lowercased()
        let finalSubpath: String
        if ext.isEmpty {
            finalSubpath = relativeSubpath + ".md"
        } else if ext == "md" || ext == "markdown" {
            finalSubpath = relativeSubpath
        } else {
            return nil
        }

        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        let baseDir = isRootRelative
            ? canonicalRoot
            : sourceURL.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath()
        guard baseDir.path == canonicalRoot.path || baseDir.path.hasPrefix(rootPrefix) else {
            return nil
        }
        let candidate = baseDir.appendingPathComponent(finalSubpath).standardizedFileURL

        guard candidate.path.hasPrefix(rootPrefix),
              candidate.path != canonicalRoot.path,
              isDeepestExistingAncestorContained(
                  of: candidate.deletingLastPathComponent(),
                  in: canonicalRoot,
                  rootPrefix: rootPrefix,
                  fileManager: fileManager
              ),
              case .success = LeafspanPathSecurity.validateContainedURL(
                  candidate,
                  in: canonicalRoot,
                  allowSymlinks: false,
                  fileManager: fileManager
              ) else {
            return nil
        }
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: candidate.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return nil
        }
        return candidate
    }

    private static func hasDisallowedScheme(_ target: String) -> Bool {
        let lowered = target.lowercased()
        return lowered.hasPrefix("http://")
            || lowered.hasPrefix("https://")
            || lowered.hasPrefix("mailto:")
            || lowered.hasPrefix("tel:")
            || lowered.hasPrefix("file://")
            || lowered.hasPrefix("data:")
            || lowered.hasPrefix("javascript:")
    }

    private static func isDeepestExistingAncestorContained(
        of directory: URL,
        in canonicalRoot: URL,
        rootPrefix: String,
        fileManager: FileManager
    ) -> Bool {
        var probe = directory
        while !fileManager.fileExists(atPath: probe.path) {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }
        let resolved = probe.resolvingSymlinksInPath()
        return resolved.path == canonicalRoot.path || resolved.path.hasPrefix(rootPrefix)
    }

    /// Creates a new Markdown note with a level-1 title heading using
    /// `LeafspanCoordinatedFileIO` (cloud-drive safe). If the file already
    /// exists, returns its URL without modifying existing content.
    @discardableResult
    public static func createMissingNote(
        for rawTarget: String,
        relativeTo sourceURL: URL,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        guard let targetURL = proposedNoteURL(
            for: rawTarget,
            relativeTo: sourceURL,
            workspaceRoot: workspaceRoot,
            fileManager: fileManager
        ) else {
            throw Failure.invalidTarget(rawTarget)
        }
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: targetURL.path, isDirectory: &isDirectory) {
            if isDirectory.boolValue {
                throw Failure.invalidTarget(rawTarget)
            }
            return targetURL
        }
        if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: targetURL, fileManager: fileManager) {
            return targetURL
        }
        let title = targetURL.deletingPathExtension().lastPathComponent
        let starterContent = "# \(title)\n\n"
        try LeafspanCoordinatedFileIO.coordinatedWrite(
            Data(starterContent.utf8),
            to: targetURL,
            fileManager: fileManager
        )
        return targetURL
    }

    /// Returns whether a broken link target inside `sourceRelativePath` can safely
    /// create a missing Markdown note inside `workspaceRoot` (excluding `.leafnote`,
    /// `.pdf`, images, URL schemes, and path traversal/symlinks).
    public static func canCreateMissingNote(
        for rawTarget: String,
        sourceRelativePath: String,
        workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        guard let sourceURL = LeafspanDocumentLinkGraphLayout.containedDocumentURL(
            forRelativePath: sourceRelativePath,
            in: workspaceRoot,
            fileManager: fileManager
        ) else {
            return false
        }
        return proposedNoteURL(
            for: rawTarget,
            relativeTo: sourceURL,
            workspaceRoot: workspaceRoot,
            fileManager: fileManager
        ) != nil
    }
}

/// Shared canvas inset layout and symlink-safe relative path resolution for
/// cross-document Link Graph views on macOS and iPadOS (`LINK-01`).
public enum LeafspanDocumentLinkGraphLayout: Sendable {
    public static func canvasPoint(
        for normalized: CGPoint,
        in size: CGSize,
        horizontalInsetMax: CGFloat = 44,
        verticalInsetMax: CGFloat = 24
    ) -> CGPoint {
        guard size.width > 1, size.height > 1 else { return .zero }
        let horizontalInset = min(horizontalInsetMax, size.width * 0.16)
        let verticalInset = min(verticalInsetMax, size.height * 0.14)
        let usableWidth = max(1, size.width - horizontalInset * 2)
        let usableHeight = max(1, size.height - verticalInset * 2)
        let clampedX = min(1, max(0, normalized.x))
        let clampedY = min(1, max(0, normalized.y))
        return CGPoint(
            x: horizontalInset + clampedX * usableWidth,
            y: verticalInset + clampedY * usableHeight
        )
    }

    public static func relativePath(of url: URL, in root: URL) -> String? {
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = rootPath == "/" ? "/" : (rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
        let targetPath = url.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard targetPath.hasPrefix(prefix) else { return nil }
        let rel = String(targetPath.dropFirst(prefix.count))
        guard !rel.isEmpty else { return nil }
        return LeafspanWorkspaceIndex.normalizeRelativePath(rel)
    }

    /// Resolves a workspace-relative document path safely inside `workspaceRoot`,
    /// rejecting empty paths, root itself, traversal segments, and symlinks.
    public static func containedDocumentURL(
        forRelativePath relativePath: String,
        in workspaceRoot: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        let slashNormalized = relativePath.replacingOccurrences(of: "\\", with: "/")
        guard !slashNormalized.isEmpty,
              !slashNormalized.hasPrefix("/") else {
            return nil
        }
        let segments = slashNormalized.split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.contains(".."), !segments.contains(".") else {
            return nil
        }
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        let candidate = canonicalRoot.appendingPathComponent(slashNormalized).standardizedFileURL
        guard candidate.path != canonicalRoot.path,
              case .success = LeafspanPathSecurity.validateContainedURL(
                  candidate,
                  in: canonicalRoot,
                  allowSymlinks: false,
                  fileManager: fileManager
              ) else {
            return nil
        }
        return candidate
    }
}
