import Foundation

/// Canonical indexed record for one document in a workspace (`IDX-01`).
///
/// Keyed by normalized workspace-relative path (`relativePath`) so files with
/// identical basenames in different directories remain strictly distinct.
public struct LeafspanIndexedDocument: Identifiable, Equatable, Sendable {
    public var id: String { relativePath }
    public let relativePath: String
    public let title: String
    public let kind: LeafspanIndexedDocumentKind
    public let fingerprint: LeafspanDocumentFingerprint
    public let headings: [LeafspanIndexedHeading]
    public let outgoingLinks: [LeafspanIndexedLink]
    public let searchableText: String

    public init(
        relativePath: String,
        title: String,
        kind: LeafspanIndexedDocumentKind,
        fingerprint: LeafspanDocumentFingerprint,
        headings: [LeafspanIndexedHeading] = [],
        outgoingLinks: [LeafspanIndexedLink] = [],
        searchableText: String = ""
    ) {
        self.relativePath = LeafspanWorkspaceIndex.normalizeRelativePath(relativePath)
        self.title = title
        self.kind = kind
        self.fingerprint = fingerprint
        self.headings = headings
        self.outgoingLinks = outgoingLinks
        self.searchableText = searchableText
    }
}

/// Resolution status for an outgoing link in `LeafspanWorkspaceIndex`.
public enum LeafspanLinkResolutionStatus: Equatable, Hashable, Sendable {
    case resolved(targetRelativePath: String, anchorExists: Bool?)
    case ambiguous(candidates: [String])
    case broken(rawTarget: String)
}

/// A resolved (or explicitly broken/ambiguous) link edge between workspace documents.
public struct LeafspanResolvedLink: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let sourceRelativePath: String
    public let link: LeafspanIndexedLink
    public let status: LeafspanLinkResolutionStatus

    public var targetRelativePath: String? {
        if case .resolved(let path, _) = status { return path }
        return nil
    }

    public var isBroken: Bool {
        if case .broken = status { return true }
        return false
    }

    public var isAmbiguous: Bool {
        if case .ambiguous = status { return true }
        return false
    }

    public var ambiguousCandidates: [String] {
        if case .ambiguous(let candidates) = status { return candidates }
        return []
    }

    public init(
        sourceRelativePath: String,
        link: LeafspanIndexedLink,
        status: LeafspanLinkResolutionStatus
    ) {
        self.sourceRelativePath = sourceRelativePath
        self.link = link
        self.status = status
        let targetKey: String
        switch status {
        case .resolved(let path, _): targetKey = path
        case .ambiguous(let candidates): targetKey = "ambiguous:" + candidates.joined(separator: ",")
        case .broken(let raw): targetKey = "broken:" + raw
        }
        self.id = "\(sourceRelativePath)#\(link.lineNumber)->\(targetKey)#\(link.headingAnchor ?? "")"
    }
}

/// Unified search match returned by `LeafspanWorkspaceIndex`.
public struct LeafspanIndexSearchHit: Identifiable, Equatable, Sendable {
    public var id: String { relativePath }
    public let relativePath: String
    public let title: String
    public let kind: LeafspanIndexedDocumentKind
    public let matchedHeading: LeafspanIndexedHeading?
    public let snippet: String
    public let score: Int

    public init(
        relativePath: String,
        title: String,
        kind: LeafspanIndexedDocumentKind,
        matchedHeading: LeafspanIndexedHeading?,
        snippet: String,
        score: Int
    ) {
        self.relativePath = relativePath
        self.title = title
        self.kind = kind
        self.matchedHeading = matchedHeading
        self.snippet = snippet
        self.score = score
    }
}

/// Unified, rebuildable, incremental derived workspace index (`IDX-01`).
///
/// Serves search, outgoing links, backlinks, broken-link diagnostics, and the
/// cross-document link graph from a single derived projection while keeping
/// original Markdown, `.leafnote`, and PDF files as the sole canonical truth.
public struct LeafspanWorkspaceIndex: Equatable, Sendable {
    public let workspaceRootPath: String
    public private(set) var revision: UInt64
    private var documentsByPath: [String: LeafspanIndexedDocument]
    private var pathsByLowercasePath: [String: String]
    private var pathsByStemLower: [String: [String]]

    public var documentCount: Int { documentsByPath.count }
    public var allDocuments: [LeafspanIndexedDocument] {
        documentsByPath.values.sorted { $0.relativePath < $1.relativePath }
    }

    public init(workspaceRootPath: String, revision: UInt64 = 0) {
        self.workspaceRootPath = URL(fileURLWithPath: workspaceRootPath).standardizedFileURL.path
        self.revision = revision
        self.documentsByPath = [:]
        self.pathsByLowercasePath = [:]
        self.pathsByStemLower = [:]
    }

    /// Guard for async callers so stale results from a prior workspace or revision
    /// are never published onto the active UI state.
    public func isCurrent(workspaceRootPath: String, revision: UInt64) -> Bool {
        let normalized = URL(fileURLWithPath: workspaceRootPath).standardizedFileURL.path
        return self.workspaceRootPath == normalized && self.revision == revision
    }

    public func document(at relativePath: String) -> LeafspanIndexedDocument? {
        documentsByPath[Self.normalizeRelativePath(relativePath)]
    }

    /// Incremental upsert: skips re-indexing if the fingerprint is unchanged.
    @discardableResult
    public mutating func upsert(_ document: LeafspanIndexedDocument) -> Bool {
        let key = document.relativePath
        if let existing = documentsByPath[key], existing == document {
            return false
        }
        if documentsByPath[key] != nil {
            removeLookupEntries(for: key)
        }
        documentsByPath[key] = document
        insertLookupEntries(for: key)
        revision &+= 1
        return true
    }

    /// Incremental markdown upsert that skips parsing if the fingerprint matches.
    @discardableResult
    public mutating func upsertMarkdownIfChanged(
        relativePath: String,
        fingerprint: LeafspanDocumentFingerprint,
        contentProvider: () -> String
    ) -> Bool {
        let key = Self.normalizeRelativePath(relativePath)
        if let existing = documentsByPath[key], existing.fingerprint == fingerprint {
            return false
        }
        let fallbackTitle = URL(fileURLWithPath: key).deletingPathExtension().lastPathComponent
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(contentProvider(), fallbackTitle: fallbackTitle)
        let doc = LeafspanIndexedDocument(
            relativePath: key,
            title: parsed.title,
            kind: .markdown,
            fingerprint: fingerprint,
            headings: parsed.headings,
            outgoingLinks: parsed.outgoingLinks,
            searchableText: parsed.searchableText
        )
        return upsert(doc)
    }

    /// Incremental `.leafnote` upsert that skips parsing if the fingerprint matches.
    @discardableResult
    public mutating func upsertLeafnoteIfChanged(
        relativePath: String,
        fingerprint: LeafspanDocumentFingerprint,
        descriptorProvider: () -> LeafspanInkDocumentDescriptor?
    ) -> Bool {
        let key = Self.normalizeRelativePath(relativePath)
        if let existing = documentsByPath[key], existing.fingerprint == fingerprint {
            return false
        }
        let fallbackTitle = URL(fileURLWithPath: key).deletingPathExtension().lastPathComponent
        guard let descriptor = descriptorProvider() else {
            let doc = LeafspanIndexedDocument(
                relativePath: key,
                title: fallbackTitle,
                kind: .leafnote,
                fingerprint: fingerprint
            )
            return upsert(doc)
        }
        let parsed = LeafspanWorkspaceIndexParser.parseLeafnote(descriptor: descriptor, fallbackTitle: fallbackTitle)
        let doc = LeafspanIndexedDocument(
            relativePath: key,
            title: parsed.title,
            kind: .leafnote,
            fingerprint: fingerprint,
            headings: [],
            outgoingLinks: parsed.outgoingLinks,
            searchableText: parsed.searchableText
        )
        return upsert(doc)
    }

    @discardableResult
    public mutating func remove(relativePath: String) -> Bool {
        let key = Self.normalizeRelativePath(relativePath)
        guard documentsByPath.removeValue(forKey: key) != nil else { return false }
        removeLookupEntries(for: key)
        revision &+= 1
        return true
    }

    @discardableResult
    public mutating func rename(from oldRelativePath: String, to newRelativePath: String) -> Bool {
        let oldKey = Self.normalizeRelativePath(oldRelativePath)
        let newKey = Self.normalizeRelativePath(newRelativePath)
        guard oldKey != newKey, let existing = documentsByPath.removeValue(forKey: oldKey) else {
            return false
        }
        removeLookupEntries(for: oldKey)
        let moved = LeafspanIndexedDocument(
            relativePath: newKey,
            title: existing.title,
            kind: existing.kind,
            fingerprint: existing.fingerprint,
            headings: existing.headings,
            outgoingLinks: existing.outgoingLinks,
            searchableText: existing.searchableText
        )
        documentsByPath[newKey] = moved
        insertLookupEntries(for: newKey)
        revision &+= 1
        return true
    }

    /// Rebuilds the index completely from a workspace directory on disk, enforcing
    /// symlink containment, iCloud dataless guards, bundle exclusions, bounded reads,
    /// and content-protected file redaction.
    public static func rebuild(
        workspaceRoot: URL,
        fileManager: FileManager = .default,
        maxBytesPerFile: Int = 2 * 1024 * 1024,
        additionalIgnoreRules: LeafspanIgnoreRules = .default,
        protectedFilePaths: Set<String> = []
    ) -> LeafspanWorkspaceIndex {
        let root = workspaceRoot.standardizedFileURL
        let rootPath = root.path
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let canonicalRootPath = canonicalRoot.path
        let normalizedProtectedPaths = normalizeProtectedFilePaths(protectedFilePaths)
        let skippedBundleExtensions: Set<String> = ["leafnote", "mindnode", "app", "xcworkspace", "xcodeproj"]
        let fileIgnoreRules = LeafspanIgnoreRules.load(fromWorkspaceRoot: canonicalRoot, fileManager: fileManager)
        let ignoreRules = additionalIgnoreRules.rules.isEmpty
            ? fileIgnoreRules
            : LeafspanIgnoreRules(rules: fileIgnoreRules.rules + additionalIgnoreRules.rules)
        let rootIsSymlink = (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
        let enumRoot = rootIsSymlink ? canonicalRoot : root
        let enumPrefix = enumRoot.path == "/" ? "/" : (enumRoot.path.hasSuffix("/") ? enumRoot.path : enumRoot.path + "/")

        var index = LeafspanWorkspaceIndex(workspaceRootPath: rootPath, revision: 0)
        guard let enumerator = fileManager.enumerator(
            at: enumRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return index
        }

        while let item = enumerator.nextObject() as? URL {
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let isDir = values?.isDirectory == true
            if values?.isSymbolicLink == true {
                if isDir { enumerator.skipDescendants() }
                continue
            }

            let standardized = item.standardizedFileURL
            guard standardized.path.hasPrefix(enumPrefix) else { continue }
            let relative = String(standardized.path.dropFirst(enumPrefix.count))
            if ignoreRules.isIgnored(relativePath: relative, isDirectory: isDir) {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            let ext = standardized.pathExtension.lowercased()

            if ext == "leafnote" {
                enumerator.skipDescendants()
                indexLeafnotePackage(
                    standardized,
                    relativePath: relative,
                    rootPath: rootPath,
                    canonicalRootPath: canonicalRootPath,
                    maxBytesPerFile: maxBytesPerFile,
                    protectedFilePaths: normalizedProtectedPaths,
                    fileManager: fileManager,
                    into: &index
                )
                continue
            }

            if values?.isDirectory == true {
                if skippedBundleExtensions.contains(ext) {
                    enumerator.skipDescendants()
                }
                continue
            }

            indexRegularDocument(
                standardized,
                relativePath: relative,
                extensionLowercased: ext,
                rootPath: rootPath,
                canonicalRootPath: canonicalRootPath,
                maxBytesPerFile: maxBytesPerFile,
                protectedFilePaths: normalizedProtectedPaths,
                fileManager: fileManager,
                into: &index
            )
        }
        return index
    }

    private static func normalizeProtectedFilePaths(_ paths: Set<String>) -> Set<String> {
        guard !paths.isEmpty else { return [] }
        var normalized: Set<String> = []
        normalized.reserveCapacity(paths.count * 2)
        for path in paths where !path.isEmpty {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            normalized.insert(url.path)
            normalized.insert(url.resolvingSymlinksInPath().standardizedFileURL.path)
        }
        return normalized
    }

    private static func isProtectedFile(_ url: URL, protectedFilePaths: Set<String>) -> Bool {
        guard !protectedFilePaths.isEmpty else { return false }
        let std = url.standardizedFileURL.path
        if protectedFilePaths.contains(std) { return true }
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL.path
        return protectedFilePaths.contains(canonical)
    }

    private static func indexLeafnotePackage(
        _ packageURL: URL,
        relativePath: String,
        rootPath: String,
        canonicalRootPath: String,
        maxBytesPerFile: Int,
        protectedFilePaths: Set<String>,
        fileManager: FileManager,
        into index: inout LeafspanWorkspaceIndex
    ) {
        guard LeafspanSearchFileAccess.fileStampIfContained(
            packageURL,
            inRootPath: rootPath,
            canonicalRootPath: canonicalRootPath
        ) != nil else {
            return
        }
        if isProtectedFile(packageURL, protectedFilePaths: protectedFilePaths) {
            let fallbackFP = fileFingerprint(at: packageURL, fileManager: fileManager)
            index.upsertLeafnoteIfChanged(relativePath: relativePath, fingerprint: fallbackFP) { nil }
            return
        }
        guard let descriptorURL = LeafspanSearchFileAccess.resolveLeafnoteDescriptorURL(
            for: packageURL,
            fileManager: fileManager
        ),
        let stamp = LeafspanSearchFileAccess.fileStampIfContained(
            descriptorURL,
            inRootPath: rootPath,
            canonicalRootPath: canonicalRootPath
        ),
        !LeafspanSearchFileAccess.isDataless(descriptorURL),
        !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: descriptorURL, fileManager: fileManager),
        stamp.size > 0,
        stamp.size <= Int64(maxBytesPerFile) else {
            let fallbackFP = fileFingerprint(at: packageURL, fileManager: fileManager)
            index.upsertLeafnoteIfChanged(relativePath: relativePath, fingerprint: fallbackFP) { nil }
            return
        }

        let fp = fingerprint(from: stamp)
        index.upsertLeafnoteIfChanged(relativePath: relativePath, fingerprint: fp) {
            LeafspanSearchFileAccess.readLeafnoteDescriptor(descriptorURL, maxBytes: maxBytesPerFile)?.descriptor
        }
    }

    private static func indexRegularDocument(
        _ fileURL: URL,
        relativePath: String,
        extensionLowercased ext: String,
        rootPath: String,
        canonicalRootPath: String,
        maxBytesPerFile: Int,
        protectedFilePaths: Set<String>,
        fileManager: FileManager,
        into index: inout LeafspanWorkspaceIndex
    ) {
        let kind = LeafspanIndexedDocumentKind.from(pathExtension: ext)
        guard kind == .markdown || kind == .pdf else { return }
        guard let stamp = LeafspanSearchFileAccess.fileStampIfContained(
            fileURL,
            inRootPath: rootPath,
            canonicalRootPath: canonicalRootPath
        ) else {
            return
        }
        let fp = fingerprint(from: stamp)
        switch kind {
        case .markdown:
            if isProtectedFile(fileURL, protectedFilePaths: protectedFilePaths) {
                let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent
                index.upsert(LeafspanIndexedDocument(
                    relativePath: relativePath,
                    title: fallbackTitle,
                    kind: .markdown,
                    fingerprint: fp
                ))
                return
            }
            guard !LeafspanSearchFileAccess.isDataless(fileURL),
                  !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: fileURL, fileManager: fileManager),
                  stamp.size <= Int64(maxBytesPerFile) else {
                return
            }
            let text: String
            if stamp.size == 0 {
                text = ""
            } else {
                guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: fileURL, fileManager: fileManager),
                      data.count <= maxBytesPerFile,
                      case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
                    return
                }
                text = decoded.textNormalizedLF
            }
            index.upsertMarkdownIfChanged(relativePath: relativePath, fingerprint: fp) { text }
        case .pdf:
            let title = fileURL.deletingPathExtension().lastPathComponent
            index.upsert(LeafspanIndexedDocument(
                relativePath: relativePath,
                title: title,
                kind: .pdf,
                fingerprint: fp
            ))
        case .leafnote, .other:
            break
        }
    }

    /// Outgoing links resolved from one workspace document.
    public func outgoingLinks(from relativePath: String) -> [LeafspanResolvedLink] {
        let key = Self.normalizeRelativePath(relativePath)
        guard let doc = documentsByPath[key] else { return [] }
        return doc.outgoingLinks.map { link in
            LeafspanResolvedLink(
                sourceRelativePath: key,
                link: link,
                status: resolve(link: link, fromRelativePath: key)
            )
        }
    }

    /// Incoming backlinks pointing to one workspace document (excluding self-links).
    public func backlinks(to relativePath: String) -> [LeafspanResolvedLink] {
        let targetKey = Self.normalizeRelativePath(relativePath)
        var incoming: [LeafspanResolvedLink] = []
        for sourcePath in documentsByPath.keys.sorted() where sourcePath != targetKey {
            guard let doc = documentsByPath[sourcePath] else { continue }
            for link in doc.outgoingLinks {
                let status = resolve(link: link, fromRelativePath: sourcePath)
                if case .resolved(let resolvedTarget, _) = status, resolvedTarget == targetKey {
                    incoming.append(LeafspanResolvedLink(
                        sourceRelativePath: sourcePath,
                        link: link,
                        status: status
                    ))
                }
            }
        }
        return incoming
    }

    /// Broken links across one document or the entire workspace.
    public func brokenLinks(in relativePath: String? = nil) -> [LeafspanResolvedLink] {
        if let relativePath {
            return outgoingLinks(from: relativePath).filter(\.isBroken)
        }
        var results: [LeafspanResolvedLink] = []
        for path in documentsByPath.keys.sorted() {
            results.append(contentsOf: outgoingLinks(from: path).filter(\.isBroken))
        }
        return results
    }

    /// Unified search over titles, relative paths, headings, and bounded document text
    /// covering both Markdown and `.leafnote` documents.
    public func search(query: String, limit: Int = 30) -> [LeafspanIndexSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        let foldedQuery = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let tokens = foldedQuery.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return [] }

        var hits: [LeafspanIndexSearchHit] = []
        for doc in documentsByPath.values {
            if let hit = scoreDocument(doc, foldedQuery: foldedQuery, tokens: tokens) {
                hits.append(hit)
            }
        }

        hits.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.relativePath < rhs.relativePath
        }
        return Array(hits.prefix(limit))
    }

    // MARK: - Resolution & Normalization

    public static func normalizeRelativePath(_ path: String) -> String {
        var cleaned = path.replacingOccurrences(of: "\\", with: "/")
        while cleaned.hasPrefix("./") { cleaned.removeFirst(2) }
        while cleaned.hasPrefix("/") { cleaned.removeFirst() }
        var components: [String] = []
        for part in cleaned.split(separator: "/") {
            if part == "." { continue }
            if part == ".." {
                if !components.isEmpty { components.removeLast() }
            } else {
                components.append(String(part))
            }
        }
        return components.joined(separator: "/")
    }

    private static func resolvingRelativePathWithinRoot(_ path: String) -> String? {
        var cleaned = path.replacingOccurrences(of: "\\", with: "/")
        while cleaned.hasPrefix("./") { cleaned.removeFirst(2) }
        while cleaned.hasPrefix("/") { cleaned.removeFirst() }
        var components: [String] = []
        for part in cleaned.split(separator: "/") {
            if part == "." { continue }
            if part == ".." {
                if components.isEmpty { return nil }
                components.removeLast()
            } else {
                components.append(String(part))
            }
        }
        return components.joined(separator: "/")
    }

    private func resolve(link: LeafspanIndexedLink, fromRelativePath sourcePath: String) -> LeafspanLinkResolutionStatus {
        let raw = link.targetPathComponent.replacingOccurrences(of: "\\", with: "/")
        let sourceDir = (sourcePath as NSString).deletingLastPathComponent

        if raw == "." || raw == ".." {
            return .broken(rawTarget: link.rawTarget)
        }

        // 1. Explicit root-relative (`/a/b`) or relative (`./a`, `../b`) or nested path (`dir/note`)
        if raw.hasPrefix("/") {
            guard let rootCandidate = Self.resolvingRelativePathWithinRoot(String(raw.dropFirst())),
                  let resolved = lookupExactOrWithExtension(rootCandidate) else {
                return .broken(rawTarget: link.rawTarget)
            }
            return .resolved(targetRelativePath: resolved, anchorExists: verifyAnchor(link.headingAnchor, in: resolved))
        }

        if raw.hasPrefix("./") || raw.hasPrefix("../") || raw.contains("/") {
            let combined = sourceDir.isEmpty ? raw : sourceDir + "/" + raw
            if let relativeCandidate = Self.resolvingRelativePathWithinRoot(combined),
               let resolved = lookupExactOrWithExtension(relativeCandidate) {
                return .resolved(targetRelativePath: resolved, anchorExists: verifyAnchor(link.headingAnchor, in: resolved))
            }
            if !raw.hasPrefix("./") && !raw.hasPrefix("../"),
               let vaultCandidate = Self.resolvingRelativePathWithinRoot(raw),
               let resolved = lookupExactOrWithExtension(vaultCandidate) {
                return .resolved(targetRelativePath: resolved, anchorExists: verifyAnchor(link.headingAnchor, in: resolved))
            }
            return .broken(rawTarget: link.rawTarget)
        }

        // 2. Same-directory exact match takes precedence over vault-wide stem match
        let siblingCandidate = sourceDir.isEmpty ? raw : sourceDir + "/" + raw
        if let resolved = lookupExactOrWithExtension(Self.normalizeRelativePath(siblingCandidate)) {
            return .resolved(targetRelativePath: resolved, anchorExists: verifyAnchor(link.headingAnchor, in: resolved))
        }

        // 3. Vault-wide exact path or stem match with strict same-name disambiguation
        if let resolved = lookupExactOrWithExtension(Self.normalizeRelativePath(raw)) {
            return .resolved(targetRelativePath: resolved, anchorExists: verifyAnchor(link.headingAnchor, in: resolved))
        }

        let stemKey = Self.stemLowercase(raw)
        if let candidates = pathsByStemLower[stemKey], !candidates.isEmpty {
            let sorted = candidates.sorted()
            if sorted.count == 1 {
                let target = sorted[0]
                return .resolved(targetRelativePath: target, anchorExists: verifyAnchor(link.headingAnchor, in: target))
            }
            return .ambiguous(candidates: sorted)
        }

        return .broken(rawTarget: link.rawTarget)
    }

    private func lookupExactOrWithExtension(_ candidate: String) -> String? {
        let lower = candidate.lowercased()
        if let exact = pathsByLowercasePath[lower] { return exact }
        for ext in [".md", ".markdown", ".leafnote", ".pdf"] {
            if let matched = pathsByLowercasePath[lower + ext] {
                return matched
            }
        }
        return nil
    }

    private func verifyAnchor(_ anchor: String?, in targetRelativePath: String) -> Bool? {
        guard let anchor, !anchor.isEmpty else { return nil }
        guard let doc = documentsByPath[targetRelativePath], doc.kind == .markdown else {
            return nil
        }
        let targetSlug = LeafspanWorkspaceIndexParser.headingSlug(anchor)
        return doc.headings.contains { $0.slug == targetSlug }
    }

    private static func containsFolded(_ text: String, _ needle: String) -> Bool {
        text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private func scoreDocument(
        _ doc: LeafspanIndexedDocument,
        foldedQuery: String,
        tokens: [String]
    ) -> LeafspanIndexSearchHit? {
        var score = 0
        if doc.title.compare(foldedQuery, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
            score += 120
        } else if Self.containsFolded(doc.title, foldedQuery) {
            score += 80
        }
        if Self.containsFolded(doc.relativePath, foldedQuery) {
            score += 50
        }

        var matchedHeading: LeafspanIndexedHeading?
        for heading in doc.headings {
            if Self.containsFolded(heading.text, foldedQuery) {
                matchedHeading = heading
                score += 65
                break
            }
        }

        var snippet = ""
        if Self.containsFolded(doc.searchableText, foldedQuery) {
            score += 40
            snippet = extractSnippet(from: doc.searchableText, matching: tokens.first ?? foldedQuery)
        } else if tokens.count > 1 && tokens.allSatisfy({
            Self.containsFolded(doc.title, $0)
                || Self.containsFolded(doc.relativePath, $0)
                || Self.containsFolded(doc.searchableText, $0)
        }) {
            score += 30
            snippet = extractSnippet(from: doc.searchableText, matching: tokens[0])
        }

        guard score > 0 else { return nil }
        if snippet.isEmpty {
            snippet = matchedHeading?.text ?? doc.relativePath
        }
        return LeafspanIndexSearchHit(
            relativePath: doc.relativePath,
            title: doc.title,
            kind: doc.kind,
            matchedHeading: matchedHeading,
            snippet: snippet,
            score: score
        )
    }

    private func extractSnippet(from text: String, matching token: String) -> String {
        guard let range = text.range(of: token, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return String(text.prefix(120)).replacingOccurrences(of: "\n", with: " ")
        }
        let start = text.index(range.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
        return String(text[start..<end])
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private mutating func insertLookupEntries(for key: String) {
        pathsByLowercasePath[key.lowercased()] = key
        let stem = Self.stemLowercase(key)
        var list = pathsByStemLower[stem] ?? []
        if !list.contains(key) {
            list.append(key)
            pathsByStemLower[stem] = list
        }
    }

    private mutating func removeLookupEntries(for key: String) {
        pathsByLowercasePath.removeValue(forKey: key.lowercased())
        let stem = Self.stemLowercase(key)
        if var list = pathsByStemLower[stem] {
            list.removeAll { $0 == key }
            if list.isEmpty {
                pathsByStemLower.removeValue(forKey: stem)
            } else {
                pathsByStemLower[stem] = list
            }
        }
    }

    private static func stemLowercase(_ path: String) -> String {
        let filename = (path as NSString).lastPathComponent
        let stem = (filename as NSString).deletingPathExtension
        return (stem.isEmpty ? filename : stem).lowercased()
    }

    private static func fingerprint(from stamp: LeafspanSearchFileStamp) -> LeafspanDocumentFingerprint {
        let mod = TimeInterval(stamp.modificationSeconds) + TimeInterval(stamp.modificationNanoseconds) / 1_000_000_000.0
        return LeafspanDocumentFingerprint(fileSize: stamp.size, modifiedAt: mod)
    }

    private static func fileFingerprint(at url: URL, fileManager: FileManager) -> LeafspanDocumentFingerprint {
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path) else {
            return LeafspanDocumentFingerprint(fileSize: 0, modifiedAt: 0)
        }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mod = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return LeafspanDocumentFingerprint(fileSize: size, modifiedAt: mod)
    }
}
