import Foundation

/// Derived in-memory workspace index of local `#tag`s and YAML frontmatter properties.
/// Never creates or persists any hidden database file.
public struct LeafspanTagIndex: Equatable, Sendable {
    public let documentsByPath: [String: LeafspanDocumentMetadata]
    public let tags: [LeafspanTagSummary]
    public let frontmatterKeys: [String]

    public static let empty = LeafspanTagIndex(documentsByPath: [:], tags: [], frontmatterKeys: [])

    public init(
        documentsByPath: [String: LeafspanDocumentMetadata],
        tags: [LeafspanTagSummary],
        frontmatterKeys: [String]
    ) {
        self.documentsByPath = documentsByPath
        self.tags = tags
        self.frontmatterKeys = frontmatterKeys
    }

    /// Builds a derived index from local Markdown files inside `root`, honoring ignore rules,
    /// symlink containment, evicted cloud placeholder guards, and strict UTF-8/UTF-16 decoding.
    public static func build(
        from documents: [LeafspanDocument],
        root: URL,
        maxFiles: Int = 2000,
        maxBytesPerFile: Int = 512 * 1024,
        shouldInclude: (URL) -> Bool = { _ in true }
    ) -> LeafspanTagIndex {
        let standardizedRoot = root.standardizedFileURL
        let canonicalRoot = standardizedRoot.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = standardizedRoot.path
        let canonicalRootPath = canonicalRoot.path
        let rootPrefix = normalizedFolderPrefix(rootPath)
        let canonicalPrefix = normalizedFolderPrefix(canonicalRootPath)
        let fm = FileManager.default
        let ignoreRules = LeafspanIgnoreRules.load(fromWorkspaceRoot: canonicalRoot, fileManager: fm)

        var contentsByPath: [String: String] = [:]
        var inspected = 0

        func walk(_ list: [LeafspanDocument]) {
            for doc in list {
                guard inspected < maxFiles else { return }
                let standardized = doc.url.standardizedFileURL
                let relPath = relativePath(
                    for: standardized,
                    rootPrefix: rootPrefix,
                    canonicalPrefix: canonicalPrefix
                )
                if doc.kind == .folder {
                    if let relPath, ignoreRules.isIgnored(relativePath: relPath, isDirectory: true) {
                        continue
                    }
                    walk(doc.children)
                    continue
                }
                guard doc.kind == .markdown, shouldInclude(standardized) else { continue }
                if let relPath, ignoreRules.isIgnored(relativePath: relPath, isDirectory: false) {
                    continue
                }
                guard let text = readContainedMarkdownIfIndexable(
                    standardized,
                    rootPath: rootPath,
                    canonicalRootPath: canonicalRootPath,
                    maxBytesPerFile: maxBytesPerFile,
                    fileManager: fm
                ) else {
                    continue
                }
                inspected += 1
                contentsByPath[standardized.path] = text
            }
        }

        walk(documents)
        return build(fromContentsByPath: contentsByPath)
    }

    /// Builds a derived index by enumerating local Markdown files directly under `root`.
    /// Skips hidden files/folders, `.leafspanignore` rules, and package bundles
    /// (`.leafnote`, `.mindnode`, `.app`, `.git`) while enforcing symlink containment,
    /// evicted placeholder safety, and strict UTF-8/UTF-16 decoding.
    public static func build(
        root: URL,
        maxFiles: Int = 2000,
        maxBytesPerFile: Int = 512 * 1024,
        shouldInclude: (URL) -> Bool = { _ in true }
    ) -> LeafspanTagIndex {
        let standardizedRoot = root.standardizedFileURL
        let canonicalRoot = standardizedRoot.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = standardizedRoot.path
        let canonicalRootPath = canonicalRoot.path
        let fm = FileManager.default
        let skippedBundleExtensions: Set<String> = ["leafnote", "mindnode", "app", "xcworkspace", "xcodeproj"]
        let ignoreRules = LeafspanIgnoreRules.load(fromWorkspaceRoot: canonicalRoot, fileManager: fm)
        let rootIsSymlink = (try? standardizedRoot.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
        let enumRoot = rootIsSymlink ? canonicalRoot : standardizedRoot
        let enumPrefix = normalizedFolderPrefix(enumRoot.path)
        let canonicalPrefix = normalizedFolderPrefix(canonicalRootPath)

        guard let enumerator = fm.enumerator(
            at: enumRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return .empty
        }

        var contentsByPath: [String: String] = [:]
        var inspected = 0

        for case let url as URL in enumerator {
            guard inspected < maxFiles else { break }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let isDir = values?.isDirectory == true
            if values?.isSymbolicLink == true {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            let standardized = url.standardizedFileURL
            let relPath = relativePath(
                for: standardized,
                rootPrefix: enumPrefix,
                canonicalPrefix: canonicalPrefix
            ) ?? standardized.lastPathComponent
            if ignoreRules.isIgnored(relativePath: relPath, isDirectory: isDir) {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            let ext = url.pathExtension.lowercased()
            if isDir {
                if skippedBundleExtensions.contains(ext) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard ext == "md" || ext == "markdown", shouldInclude(standardized) else { continue }
            guard let text = readContainedMarkdownIfIndexable(
                standardized,
                rootPath: rootPath,
                canonicalRootPath: canonicalRootPath,
                maxBytesPerFile: maxBytesPerFile,
                fileManager: fm
            ) else {
                continue
            }
            inspected += 1
            contentsByPath[standardized.path] = text
        }

        return build(fromContentsByPath: contentsByPath)
    }

    private static func normalizedFolderPrefix(_ path: String) -> String {
        if path == "/" { return "/" }
        return path.hasSuffix("/") ? path : path + "/"
    }

    private static func relativePath(
        for standardizedURL: URL,
        rootPrefix: String,
        canonicalPrefix: String
    ) -> String? {
        let path = standardizedURL.path
        if path.hasPrefix(rootPrefix) {
            return String(path.dropFirst(rootPrefix.count))
        }
        if canonicalPrefix != rootPrefix, path.hasPrefix(canonicalPrefix) {
            return String(path.dropFirst(canonicalPrefix.count))
        }
        return nil
    }

    private static func readContainedMarkdownIfIndexable(
        _ standardizedURL: URL,
        rootPath: String,
        canonicalRootPath: String,
        maxBytesPerFile: Int,
        fileManager: FileManager
    ) -> String? {
        guard let stamp = LeafspanSearchFileAccess.fileStampIfContained(
            standardizedURL,
            inRootPath: rootPath,
            canonicalRootPath: canonicalRootPath
        ) else {
            return nil
        }
        guard stamp.size > 0,
              stamp.size <= Int64(maxBytesPerFile),
              !LeafspanSearchFileAccess.isDataless(standardizedURL),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: standardizedURL, fileManager: fileManager) else {
            return nil
        }
        return LeafspanSearchFileAccess.readLocalMarkdown(standardizedURL, maxBytes: maxBytesPerFile)?.text
    }

    /// Pure in-memory builder from `[path: markdownContent]`.
    public static func build(fromContentsByPath contentsByPath: [String: String]) -> LeafspanTagIndex {
        var metadataByPath: [String: LeafspanDocumentMetadata] = [:]
        for (path, content) in contentsByPath.sorted(by: { $0.key < $1.key }) {
            metadataByPath[path] = LeafspanTagAndFrontmatterParser.parse(markdown: content, path: path)
        }
        return build(fromMetadataByPath: metadataByPath)
    }

    /// Returns an index containing only documents whose paths satisfy `shouldIncludePath`,
    /// recomputing tag counts and frontmatter keys without disk I/O.
    public func filtering(where shouldIncludePath: (String) -> Bool) -> LeafspanTagIndex {
        let filteredDocs = documentsByPath.filter { shouldIncludePath($0.key) }
        guard filteredDocs.count != documentsByPath.count else { return self }
        return Self.build(fromMetadataByPath: filteredDocs)
    }

    private static func build(
        fromMetadataByPath metadataByPath: [String: LeafspanDocumentMetadata]
    ) -> LeafspanTagIndex {
        var displayNameByKey: [String: String] = [:]
        var directDocsByTag: [String: Set<String>] = [:]
        var hierarchicalDocsByTag: [String: Set<String>] = [:]
        var allKeys = Set<String>()

        for (path, meta) in metadataByPath.sorted(by: { $0.key < $1.key }) {
            if let fm = meta.frontmatter {
                for key in fm.orderedKeys {
                    allKeys.insert(key)
                }
            }

            for tag in meta.allTags {
                let lower = tag.lowercased()
                if displayNameByKey[lower] == nil {
                    displayNameByKey[lower] = tag
                }
                directDocsByTag[lower, default: []].insert(path)
                hierarchicalDocsByTag[lower, default: []].insert(path)

                // Also attribute to parent prefixes for hierarchical tags (`study/math` -> `study`).
                let parts = tag.split(separator: "/")
                if parts.count > 1 {
                    var prefix = ""
                    for idx in 0..<(parts.count - 1) {
                        prefix = prefix.isEmpty ? String(parts[idx]) : "\(prefix)/\(parts[idx])"
                        let prefixLower = prefix.lowercased()
                        if displayNameByKey[prefixLower] == nil {
                            displayNameByKey[prefixLower] = prefix
                        }
                        hierarchicalDocsByTag[prefixLower, default: []].insert(path)
                    }
                }
            }
        }

        let summaries = hierarchicalDocsByTag.map { key, docs in
            LeafspanTagSummary(
                id: key,
                name: displayNameByKey[key] ?? key,
                directCount: directDocsByTag[key]?.count ?? 0,
                documentCount: docs.count
            )
        }
        .sorted { lhs, rhs in
            if lhs.documentCount != rhs.documentCount {
                return lhs.documentCount > rhs.documentCount
            }
            return lhs.id < rhs.id
        }

        return LeafspanTagIndex(
            documentsByPath: metadataByPath,
            tags: summaries,
            frontmatterKeys: allKeys.sorted()
        )
    }

    public func metadata(forPath path: String) -> LeafspanDocumentMetadata? {
        documentsByPath[path]
    }

    /// Returns document paths matching `tag` (and optionally its hierarchical children like `tag/sub`).
    public func paths(matchingTag tag: String, includeChildren: Bool = true) -> Set<String> {
        guard let normalized = LeafspanTagAndFrontmatterParser.normalizeTag(tag)?.lowercased() else {
            return []
        }
        let childPrefix = normalized + "/"
        var matched = Set<String>()
        for (path, meta) in documentsByPath {
            let hit = meta.allTags.contains { candidate in
                let lower = candidate.lowercased()
                return lower == normalized || (includeChildren && lower.hasPrefix(childPrefix))
            }
            if hit {
                matched.insert(path)
            }
        }
        return matched
    }

    /// Returns document paths matching a frontmatter `key:value` filter.
    public func paths(matchingFrontmatter filter: LeafspanFrontmatterFilter) -> Set<String> {
        if filter.key == "tag" || filter.key == "tags" {
            if let value = filter.value {
                return paths(matchingTag: value, includeChildren: true)
            }
            return Set(documentsByPath.compactMap { $0.value.allTags.isEmpty ? nil : $0.key })
        }

        var matched = Set<String>()
        for (path, meta) in documentsByPath {
            guard let fm = meta.frontmatter else { continue }
            let values = fm.values(forKey: filter.key)
            guard !values.isEmpty else { continue }
            if let expected = filter.value {
                if values.contains(where: { $0.localizedCaseInsensitiveContains(expected) }) {
                    matched.insert(path)
                }
            } else {
                matched.insert(path)
            }
        }
        return matched
    }

    /// Returns true when a query uses `#tag` or frontmatter `key:value` metadata syntax.
    public static func isMetadataQuery(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("#") {
            let rawTag = String(trimmed.dropFirst())
            return LeafspanTagAndFrontmatterParser.normalizeTag(rawTag) != nil
        }
        return LeafspanFrontmatterFilter.parse(trimmed) != nil
    }

    /// Evaluates `#tag` or `key:value` queries for Quick Open / workspace search.
    public func searchHits(
        forQuery query: String,
        documentsByPath docs: [String: LeafspanDocument]
    ) -> [LeafspanSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let matchedPaths: Set<String>
        let snippetPrefix: String

        if trimmed.hasPrefix("#") {
            let rawTag = String(trimmed.dropFirst())
            guard let normalized = LeafspanTagAndFrontmatterParser.normalizeTag(rawTag) else {
                return []
            }
            matchedPaths = paths(matchingTag: normalized, includeChildren: true)
            snippetPrefix = "#\(normalized)"
        } else if let fmFilter = LeafspanFrontmatterFilter.parse(trimmed) {
            matchedPaths = paths(matchingFrontmatter: fmFilter)
            snippetPrefix = fmFilter.value.map { "\(fmFilter.key): \($0)" } ?? "\(fmFilter.key): *"
        } else {
            return []
        }

        return matchedPaths.compactMap { path -> LeafspanSearchHit? in
            guard let doc = docs[path] else { return nil }
            let meta = documentsByPath[path]
            let tagList = meta?.allTags.prefix(4).map { "#\($0)" }.joined(separator: " ")
            let snippet: String
            if let tagList, !tagList.isEmpty {
                snippet = "\(snippetPrefix) · \(tagList)"
            } else {
                snippet = snippetPrefix
            }
            return LeafspanSearchHit(
                documentId: doc.id,
                chunkId: "meta:\(doc.id)",
                title: doc.name,
                uri: doc.id,
                sourceType: "local",
                snippet: snippet,
                score: 1.2,
                headingPath: meta?.frontmatter?.status
            )
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
