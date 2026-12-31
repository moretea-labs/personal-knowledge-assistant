import Foundation

/// Vault-wide link health diagnostics computed from `LeafspanWorkspaceIndex` (`LINK-01`).
///
/// Respects locked/protected note paths so private notes never leak into diagnostics.
public struct LeafspanVaultLinkHealthReport: Equatable, Sendable {
    public let totalDocuments: Int
    public let brokenLinks: [LeafspanResolvedLink]
    public let ambiguousLinks: [LeafspanResolvedLink]
    public let orphanDocuments: [LeafspanIndexedDocument]

    public var issueCount: Int {
        brokenLinks.count + ambiguousLinks.count
    }

    public var isHealthy: Bool {
        brokenLinks.isEmpty && ambiguousLinks.isEmpty && orphanDocuments.isEmpty
    }

    public init(
        totalDocuments: Int,
        brokenLinks: [LeafspanResolvedLink],
        ambiguousLinks: [LeafspanResolvedLink],
        orphanDocuments: [LeafspanIndexedDocument]
    ) {
        self.totalDocuments = totalDocuments
        self.brokenLinks = brokenLinks
        self.ambiguousLinks = ambiguousLinks
        self.orphanDocuments = orphanDocuments
    }
}

public extension LeafspanWorkspaceIndex {
    /// Overlays an unsaved in-memory Markdown draft into the workspace index so
    /// cross-document graphs and link diagnostics update immediately without
    /// waiting for disk autosave.
    func overlayingMarkdownDraft(
        relativePath: String,
        markdown: String
    ) -> LeafspanWorkspaceIndex {
        let normalized = Self.normalizeRelativePath(relativePath)
        guard !normalized.isEmpty else { return self }
        let ext = (normalized as NSString).pathExtension.lowercased()
        guard ext == "md" || ext == "markdown" else { return self }

        var updated = self
        let existing = updated.document(at: normalized)
        let fallbackTitle = URL(fileURLWithPath: normalized)
            .deletingPathExtension()
            .lastPathComponent
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(
            markdown,
            fallbackTitle: fallbackTitle
        )
        let liveDoc = LeafspanIndexedDocument(
            relativePath: normalized,
            title: parsed.title,
            kind: .markdown,
            fingerprint: LeafspanDocumentFingerprint(
                fileSize: Int64(markdown.utf8.count),
                modifiedAt: existing?.fingerprint.modifiedAt ?? 0
            ),
            headings: parsed.headings,
            outgoingLinks: parsed.outgoingLinks,
            searchableText: parsed.searchableText
        )
        updated.upsert(liveDoc)
        return updated
    }
}

public extension LeafspanDocumentLinkGraphBuilder {
    /// Convenience wrapper that validates `workspaceRoot` containment and overlays
    /// an active Markdown file's unsaved in-memory draft into `existingIndex`.
    static func overlayingMarkdownDraft(
        into existingIndex: LeafspanWorkspaceIndex,
        workspaceRoot: URL,
        fileURL: URL,
        markdown: String
    ) -> LeafspanWorkspaceIndex {
        let rootURL = workspaceRoot.standardizedFileURL
        guard existingIndex.workspaceRootPath == rootURL.path,
              let rel = LeafspanDocumentLinkGraphLayout.relativePath(of: fileURL, in: rootURL) else {
            return existingIndex
        }
        return existingIndex.overlayingMarkdownDraft(relativePath: rel, markdown: markdown)
    }

    /// Computes a vault-wide link health report (broken links, ambiguous links, and
    /// orphan Markdown/Leafnote documents) while excluding locked/protected paths.
    static func vaultLinkHealth(
        from index: LeafspanWorkspaceIndex,
        protectedRelativePaths: Set<String> = []
    ) -> LeafspanVaultLinkHealthReport {
        let normalizedProtected = Set(
            protectedRelativePaths.map { LeafspanWorkspaceIndex.normalizeRelativePath($0) }
        )
        let visibleDocs = index.allDocuments
            .filter { !normalizedProtected.contains($0.relativePath) }
            .sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }

        var broken: [LeafspanResolvedLink] = []
        var ambiguous: [LeafspanResolvedLink] = []
        var resolvedOutgoingCountByPath: [String: Int] = [:]
        var resolvedIncomingCountByPath: [String: Int] = [:]

        for doc in visibleDocs {
            let outgoing = index.outgoingLinks(from: doc.relativePath)
            for item in outgoing {
                switch item.status {
                case .resolved(let targetPath, _):
                    if !normalizedProtected.contains(targetPath) {
                        resolvedOutgoingCountByPath[doc.relativePath, default: 0] += 1
                        if targetPath != doc.relativePath {
                            resolvedIncomingCountByPath[targetPath, default: 0] += 1
                        }
                    }
                case .broken:
                    broken.append(item)
                case .ambiguous(let candidates):
                    let visibleCandidates = candidates.filter {
                        !normalizedProtected.contains(LeafspanWorkspaceIndex.normalizeRelativePath($0))
                    }
                    if !visibleCandidates.isEmpty {
                        ambiguous.append(
                            LeafspanResolvedLink(
                                sourceRelativePath: item.sourceRelativePath,
                                link: item.link,
                                status: .ambiguous(candidates: visibleCandidates)
                            )
                        )
                    }
                }
            }
        }

        let orphans = visibleDocs.filter { doc in
            guard doc.kind == .markdown || doc.kind == .leafnote else { return false }
            let outCount = resolvedOutgoingCountByPath[doc.relativePath, default: 0]
            let inCount = resolvedIncomingCountByPath[doc.relativePath, default: 0]
            return outCount == 0 && inCount == 0
        }

        return LeafspanVaultLinkHealthReport(
            totalDocuments: visibleDocs.count,
            brokenLinks: broken,
            ambiguousLinks: ambiguous,
            orphanDocuments: orphans
        )
    }
}

/// Result of retargeting or disambiguating links inside a Markdown document.
public struct LeafspanLinkRewriteResult: Equatable, Sendable {
    public let markdown: String
    public let replacementCount: Int
    public let newTarget: String

    public init(markdown: String, replacementCount: Int, newTarget: String) {
        self.markdown = markdown
        self.replacementCount = replacementCount
        self.newTarget = newTarget
    }
}

/// Pure, syntax-aware Markdown link repair engine for retargeting broken links
/// to existing notes and disambiguating ambiguous wikilinks/Markdown links.
///
/// Preserves `#heading` anchors, `|alias` display labels, `!` embed markers,
/// and skips YAML frontmatter, fenced code blocks, and inline code spans.
public enum LeafspanDocumentLinkRepair: Sendable {
    public enum Failure: LocalizedError, Equatable, Sendable {
        case invalidPath(String)
        case unreadableDocument(String)

        public var errorDescription: String? {
            let lang = LeafspanStudyLanguage.resolve()
            switch self {
            case .invalidPath(let path):
                switch lang {
                case .english: return "Cannot repair link outside the workspace: \(path)"
                case .simplifiedChinese: return "无法修复工作区之外的链接：\(path)"
                case .japanese: return "ワークスペース外のリンクは修復できません：\(path)"
                }
            case .unreadableDocument(let path):
                switch lang {
                case .english: return "Could not read note to repair links: \(path)"
                case .simplifiedChinese: return "无法读取笔记以修复链接：\(path)"
                case .japanese: return "リンク修復のためにノートを読み込めませんでした：\(path)"
                }
            }
        }
    }

    /// Returns whether `sourceRelativePath` is a Markdown file whose links can be
    /// rewritten in place (`.md` / `.markdown`). Non-Markdown sources such as
    /// `.leafnote` canvas/OCR references can still create missing target notes,
    /// but cannot be rewritten as Markdown text.
    public static func supportsInPlaceLinkRewrite(sourceRelativePath: String) -> Bool {
        let ext = (sourceRelativePath as NSString).pathExtension.lowercased()
        return ext == "md" || ext == "markdown"
    }

    /// Extracts the default search query stem for relinking a broken link target.
    public static func suggestedRelinkQuery(for link: LeafspanIndexedLink) -> String {
        URL(fileURLWithPath: link.targetPathComponent)
            .deletingPathExtension()
            .lastPathComponent
    }

    /// Clears `current` when the broken link is no longer present in `brokenLinks`
    /// (for example after `Create` or an external edit resolves it).
    public static func reconciledRelinkTarget(
        _ current: LeafspanResolvedLink?,
        in brokenLinks: [LeafspanResolvedLink]
    ) -> LeafspanResolvedLink? {
        guard let current else { return nil }
        return brokenLinks.first(where: { $0.id == current.id })
    }

    /// Returns candidate documents for relinking a broken link, ranking title/path
    /// matches via `LeafspanDocumentLinkGraphBuilder.locateNodes` when `query` is
    /// non-empty and falling back to sorted non-excluded documents otherwise.
    public static func relinkCandidates(
        in index: LeafspanWorkspaceIndex,
        query: String,
        limit: Int,
        excludingRelativePaths: Set<String> = []
    ) -> [LeafspanIndexedDocument] {
        guard limit > 0 else { return [] }
        let normalizedExcluded = Set(
            excludingRelativePaths.map { LeafspanWorkspaceIndex.normalizeRelativePath($0) }
        )
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return Array(
                index.allDocuments
                    .filter { !normalizedExcluded.contains(LeafspanWorkspaceIndex.normalizeRelativePath($0.relativePath)) }
                    .sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
                    .prefix(limit)
            )
        }
        return LeafspanDocumentLinkGraphBuilder.locateNodes(
            in: index,
            query: trimmed,
            limit: limit,
            excludingRelativePaths: normalizedExcluded
        ).compactMap { index.document(at: $0.relativePath) }
    }

    /// Computes the cleanest wikilink target for `targetRelativePath`.
    /// Strips `.md`/`.markdown` extensions for Markdown notes, and keeps folder
    /// qualification when `preferFolderQualified` is true or multiple notes in
    /// `index` share the same basename.
    public static func preferredWikiLinkTarget(
        toRelativePath targetRelativePath: String,
        in index: LeafspanWorkspaceIndex? = nil,
        preferFolderQualified: Bool = false
    ) -> String {
        let normalized = LeafspanWorkspaceIndex.normalizeRelativePath(targetRelativePath)
        let stripped = stripMarkdownExtension(normalized)
        guard !preferFolderQualified, let index else {
            return stripped
        }
        let stem = (stripped as NSString).lastPathComponent
        let lowerStem = stem.lowercased()
        let matchesSameStem = index.allDocuments.filter { doc in
            let docStripped = stripMarkdownExtension(doc.relativePath)
            return (docStripped as NSString).lastPathComponent.lowercased() == lowerStem
        }
        return matchesSameStem.count <= 1 ? stem : stripped
    }

    /// Computes a clean relative Markdown link destination from `sourceRelativePath`
    /// to `targetRelativePath`.
    public static func preferredMarkdownLinkTarget(
        fromSourceRelativePath sourceRelativePath: String?,
        toRelativePath targetRelativePath: String
    ) -> String {
        let normalizedTarget = LeafspanWorkspaceIndex.normalizeRelativePath(targetRelativePath)
        guard let sourceRelativePath, !sourceRelativePath.isEmpty else {
            return encodeMarkdownPath(normalizedTarget)
        }
        let normalizedSource = LeafspanWorkspaceIndex.normalizeRelativePath(sourceRelativePath)
        let sourceParts = normalizedSource.split(separator: "/").dropLast().map(String.init)
        let targetParts = normalizedTarget.split(separator: "/").map(String.init)

        var common = 0
        while common < sourceParts.count && common < targetParts.count && sourceParts[common] == targetParts[common] {
            common += 1
        }
        let ups = Array(repeating: "..", count: sourceParts.count - common)
        let remainder = targetParts.dropFirst(common)
        let joined = (ups + remainder).joined(separator: "/")
        return encodeMarkdownPath(joined.isEmpty ? normalizedTarget : joined)
    }

    /// Rewrites all wikilinks and relative Markdown links matching `rawTarget`
    /// inside `markdown` to point to `targetRelativePath`.
    ///
    /// Returns `nil` when no matching links were found outside frontmatter/code.
    public static func retargetLink(
        in markdown: String,
        matchingRawTarget rawTarget: String,
        toRelativePath targetRelativePath: String,
        sourceRelativePath: String? = nil,
        index: LeafspanWorkspaceIndex? = nil,
        preferFolderQualified: Bool = false
    ) -> LeafspanLinkRewriteResult? {
        let matchKeys = normalizedMatchKeys(for: rawTarget)
        guard !matchKeys.isEmpty else { return nil }

        let wikiTarget = preferredWikiLinkTarget(
            toRelativePath: targetRelativePath,
            in: index,
            preferFolderQualified: preferFolderQualified
        )
        let mdTarget = preferredMarkdownLinkTarget(
            fromSourceRelativePath: sourceRelativePath,
            toRelativePath: targetRelativePath
        )

        let lines = splitPreservingLineEndings(markdown)
        var outLines: [String] = []
        outLines.reserveCapacity(lines.count)

        var inFrontmatter = false
        var fenceChar: Character? = nil
        var fenceLen = 0
        var totalReplacements = 0

        for (idx, lineWithEnding) in lines.enumerated() {
            let (line, ending) = separateLineEnding(lineWithEnding)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if idx == 0 && trimmed == "---" {
                inFrontmatter = true
                outLines.append(lineWithEnding)
                continue
            }
            if inFrontmatter {
                if trimmed == "---" || trimmed == "..." {
                    inFrontmatter = false
                }
                outLines.append(lineWithEnding)
                continue
            }

            if let openFence = detectFenceMarker(in: trimmed) {
                if let active = fenceChar {
                    if openFence.char == active && openFence.count >= fenceLen && openFence.restIsEmpty {
                        fenceChar = nil
                        fenceLen = 0
                    }
                } else {
                    fenceChar = openFence.char
                    fenceLen = openFence.count
                }
                outLines.append(lineWithEnding)
                continue
            }

            if fenceChar != nil {
                outLines.append(lineWithEnding)
                continue
            }

            let (rewrittenLine, lineCount) = rewriteLinksInLine(
                line,
                matchKeys: matchKeys,
                wikiTarget: wikiTarget,
                mdTarget: mdTarget
            )
            totalReplacements += lineCount
            outLines.append(rewrittenLine + ending)
        }

        guard totalReplacements > 0 else { return nil }
        return LeafspanLinkRewriteResult(
            markdown: outLines.joined(),
            replacementCount: totalReplacements,
            newTarget: wikiTarget
        )
    }

    /// Cloud-coordinated, symlink-contained in-place link rewrite for a Markdown
    /// file on disk (used when repairing links in non-active notes from Vault Link Health).
    @discardableResult
    public static func rewriteLinkInFile(
        at sourceURL: URL,
        workspaceRoot: URL,
        matchingRawTarget rawTarget: String,
        toRelativePath targetRelativePath: String,
        index: LeafspanWorkspaceIndex? = nil,
        preferFolderQualified: Bool = false,
        fileManager: FileManager = .default
    ) throws -> LeafspanLinkRewriteResult? {
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        let ext = sourceURL.pathExtension.lowercased()
        guard ext == "md" || ext == "markdown" else {
            return nil
        }
        let validatedURL: URL
        switch LeafspanPathSecurity.validateContainedURL(
            sourceURL,
            in: canonicalRoot,
            allowSymlinks: false,
            fileManager: fileManager
        ) {
        case .success(let url):
            validatedURL = url
        case .failure:
            throw Failure.invalidPath(sourceURL.lastPathComponent)
        }

        let data: Data
        do {
            data = try LeafspanCoordinatedFileIO.coordinatedRead(from: validatedURL, fileManager: fileManager)
        } catch {
            throw Failure.unreadableDocument(validatedURL.lastPathComponent)
        }

        let decoded: LeafspanDecodedText
        switch LeafspanTextEncodingPolicy.decode(data) {
        case .success(let value):
            decoded = value
        case .failure:
            throw Failure.unreadableDocument(validatedURL.lastPathComponent)
        }

        let sourceRel = LeafspanDocumentLinkGraphLayout.relativePath(of: validatedURL, in: canonicalRoot)
        guard let result = retargetLink(
            in: decoded.textNormalizedLF,
            matchingRawTarget: rawTarget,
            toRelativePath: targetRelativePath,
            sourceRelativePath: sourceRel,
            index: index,
            preferFolderQualified: preferFolderQualified
        ) else {
            return nil
        }

        let outputData = LeafspanTextEncodingPolicy.encode(
            result.markdown,
            preservingLineEnding: decoded.originalLineEnding,
            encoding: decoded.encoding
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(
            outputData,
            to: validatedURL,
            fileManager: fileManager
        )
        return result
    }

    // MARK: - Internal Helpers

    private static func stripMarkdownExtension(_ path: String) -> String {
        let lower = path.lowercased()
        if lower.hasSuffix(".markdown") {
            return String(path.dropLast(".markdown".count))
        }
        if lower.hasSuffix(".md") {
            return String(path.dropLast(".md".count))
        }
        return path
    }

    private static func encodeMarkdownPath(_ path: String) -> String {
        path.replacingOccurrences(of: " ", with: "%20")
    }

    private static func normalizeLinkPathPreservingPrefixes(_ path: String) -> String {
        var cleaned = path
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        guard !cleaned.isEmpty else { return "" }
        let isRootRelative = cleaned.hasPrefix("/")
        while cleaned.hasPrefix("/") { cleaned.removeFirst() }
        var components: [String] = []
        for part in cleaned.split(separator: "/") {
            if part == "." { continue }
            if part == ".." {
                if !isRootRelative && (components.isEmpty || components.last == "..") {
                    components.append("..")
                } else if !components.isEmpty {
                    components.removeLast()
                }
            } else {
                components.append(String(part))
            }
        }
        let joined = components.joined(separator: "/")
        if isRootRelative {
            return joined.isEmpty ? "/" : "/" + joined
        }
        return joined
    }

    private static func normalizedMatchKeys(for rawTarget: String) -> Set<String> {
        let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let pathPart: String
        if let hash = trimmed.firstIndex(of: "#") {
            pathPart = String(trimmed[..<hash]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            pathPart = trimmed
        }
        guard !pathPart.isEmpty else { return [] }

        let decoded = pathPart.removingPercentEncoding ?? pathPart
        var keys: Set<String> = []
        let variants = [
            pathPart,
            decoded,
            normalizeLinkPathPreservingPrefixes(pathPart),
            normalizeLinkPathPreservingPrefixes(decoded),
        ]
        for variant in variants where !variant.isEmpty {
            let lowered = variant.lowercased()
            keys.insert(lowered)
            keys.insert(stripMarkdownExtension(lowered))
        }
        return keys
    }

    private static func matchesTarget(_ candidatePath: String, matchKeys: Set<String>) -> Bool {
        let trimmed = candidatePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let decoded = trimmed.removingPercentEncoding ?? trimmed
        let normalized = normalizeLinkPathPreservingPrefixes(decoded).lowercased()
        let rawLower = trimmed.lowercased()
        return matchKeys.contains(rawLower)
            || matchKeys.contains(stripMarkdownExtension(rawLower))
            || matchKeys.contains(normalized)
            || matchKeys.contains(stripMarkdownExtension(normalized))
    }

    private static func rewriteLinksInLine(
        _ line: String,
        matchKeys: Set<String>,
        wikiTarget: String,
        mdTarget: String
    ) -> (String, Int) {
        let chars = Array(line)
        let n = chars.count
        var result = ""
        result.reserveCapacity(line.count)
        var i = 0
        var count = 0

        while i < n {
            // Skip inline code spans (`...`, ``...``, etc.)
            if chars[i] == "`" {
                var ticks = 0
                while i + ticks < n && chars[i + ticks] == "`" { ticks += 1 }
                var j = i + ticks
                var closed = false
                while j < n {
                    if chars[j] == "`" {
                        var closeTicks = 0
                        while j + closeTicks < n && chars[j + closeTicks] == "`" { closeTicks += 1 }
                        if closeTicks == ticks {
                            result.append(String(chars[i..<(j + closeTicks)]))
                            i = j + closeTicks
                            closed = true
                            break
                        }
                        j += closeTicks
                    } else {
                        j += 1
                    }
                }
                if !closed {
                    result.append(String(chars[i..<(i + ticks)]))
                    i += ticks
                }
                continue
            }

            // Escaped character
            if chars[i] == "\\" && i + 1 < n {
                result.append(chars[i])
                result.append(chars[i + 1])
                i += 2
                continue
            }

            // WikiLink: [[...]] (preserving any preceding `!` naturally)
            if chars[i] == "[" && i + 1 < n && chars[i + 1] == "[" {
                if let closeIdx = findDoubleCloseBracket(in: chars, from: i + 2) {
                    let inner = String(chars[(i + 2)..<closeIdx])
                    if let rewrittenInner = rewriteWikiLinkInner(inner, matchKeys: matchKeys, newTarget: wikiTarget) {
                        result.append("[[")
                        result.append(rewrittenInner)
                        result.append("]]")
                        count += 1
                        i = closeIdx + 2
                        continue
                    }
                }
            }

            // Markdown link: [label](destination)
            if chars[i] == "[" && (i + 1 >= n || chars[i + 1] != "[") {
                if let parsed = parseMarkdownLink(in: chars, from: i),
                   let rewrittenDest = rewriteMarkdownDestination(parsed.destination, matchKeys: matchKeys, newTarget: mdTarget) {
                    result.append("[")
                    result.append(parsed.label)
                    result.append("](")
                    result.append(rewrittenDest)
                    result.append(")")
                    count += 1
                    i = parsed.endIndex
                    continue
                }
            }

            result.append(chars[i])
            i += 1
        }

        return (result, count)
    }

    private static func findDoubleCloseBracket(in chars: [Character], from start: Int) -> Int? {
        var j = start
        while j + 1 < chars.count {
            if chars[j] == "]" && chars[j + 1] == "]" {
                return j
            }
            if chars[j] == "[" && chars[j + 1] == "[" {
                return nil
            }
            j += 1
        }
        return nil
    }

    private static func rewriteWikiLinkInner(
        _ inner: String,
        matchKeys: Set<String>,
        newTarget: String
    ) -> String? {
        let pipeIdx = inner.firstIndex(of: "|")
        let targetAndAnchor = pipeIdx.map { String(inner[..<$0]) } ?? inner
        let aliasSuffix = pipeIdx.map { String(inner[$0...]) } ?? ""

        let hashIdx = targetAndAnchor.firstIndex(of: "#")
        let targetPath = hashIdx.map { String(targetAndAnchor[..<$0]) } ?? targetAndAnchor
        let anchorSuffix = hashIdx.map { String(targetAndAnchor[$0...]) } ?? ""

        guard matchesTarget(targetPath, matchKeys: matchKeys) else { return nil }
        return newTarget + anchorSuffix + aliasSuffix
    }

    private struct ParsedMarkdownLink {
        let label: String
        let destination: String
        let endIndex: Int
    }

    private static func parseMarkdownLink(in chars: [Character], from start: Int) -> ParsedMarkdownLink? {
        let n = chars.count
        var j = start + 1
        var bracketDepth = 1
        while j < n && bracketDepth > 0 {
            if chars[j] == "\\" && j + 1 < n {
                j += 2
                continue
            }
            if chars[j] == "[" { bracketDepth += 1 }
            else if chars[j] == "]" { bracketDepth -= 1 }
            j += 1
        }
        guard bracketDepth == 0 else { return nil }
        let labelEnd = j - 1
        guard j < n && chars[j] == "(" else { return nil }

        let destStart = j + 1
        var k = destStart
        var parenDepth = 1
        while k < n && parenDepth > 0 {
            if chars[k] == "\\" && k + 1 < n {
                k += 2
                continue
            }
            if chars[k] == "(" { parenDepth += 1 }
            else if chars[k] == ")" { parenDepth -= 1 }
            k += 1
        }
        guard parenDepth == 0 else { return nil }
        let destEnd = k - 1
        return ParsedMarkdownLink(
            label: String(chars[(start + 1)..<labelEnd]),
            destination: String(chars[destStart..<destEnd]),
            endIndex: k
        )
    }

    private static func rewriteMarkdownDestination(
        _ rawDestination: String,
        matchKeys: Set<String>,
        newTarget: String
    ) -> String? {
        let trimmed = rawDestination.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") || lowered.hasPrefix("mailto:") {
            return nil
        }

        let isAngleBracketed = trimmed.hasPrefix("<")
        let targetToken: String
        let trailingTitle: String
        if isAngleBracketed, let closeAngle = trimmed.firstIndex(of: ">") {
            targetToken = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeAngle])
            trailingTitle = String(trimmed[trimmed.index(after: closeAngle)...])
        } else if let spaceIdx = trimmed.firstIndex(where: { $0.isWhitespace }) {
            targetToken = String(trimmed[..<spaceIdx])
            trailingTitle = String(trimmed[spaceIdx...])
        } else {
            targetToken = trimmed
            trailingTitle = ""
        }

        let hashIdx = targetToken.firstIndex(of: "#")
        let pathPart = hashIdx.map { String(targetToken[..<$0]) } ?? targetToken
        let anchorSuffix = hashIdx.map { String(targetToken[$0...]) } ?? ""

        guard matchesTarget(pathPart, matchKeys: matchKeys) else { return nil }

        let rebuiltTarget = isAngleBracketed
            ? "<\(newTarget.removingPercentEncoding ?? newTarget)\(anchorSuffix)>"
            : "\(newTarget)\(anchorSuffix)"
        return rebuiltTarget + trailingTitle
    }

    private struct FenceMarker {
        let char: Character
        let count: Int
        let restIsEmpty: Bool
    }

    private static func detectFenceMarker(in trimmedLine: String) -> FenceMarker? {
        guard let first = trimmedLine.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in trimmedLine {
            if ch == first { count += 1 } else { break }
        }
        guard count >= 3 else { return nil }
        let rest = trimmedLine.dropFirst(count).trimmingCharacters(in: .whitespaces)
        return FenceMarker(char: first, count: count, restIsEmpty: rest.isEmpty)
    }

    private static func splitPreservingLineEndings(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            current.append(ch)
            if ch == "\n" {
                result.append(current)
                current = ""
            } else if ch == "\r" {
                if i + 1 < chars.count && chars[i + 1] == "\n" {
                    current.append("\n")
                    i += 1
                }
                result.append(current)
                current = ""
            }
            i += 1
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }

    private static func separateLineEnding(_ line: String) -> (String, String) {
        if line.hasSuffix("\r\n") {
            return (String(line.dropLast(2)), "\r\n")
        }
        if line.hasSuffix("\n") {
            return (String(line.dropLast(1)), "\n")
        }
        if line.hasSuffix("\r") {
            return (String(line.dropLast(1)), "\r")
        }
        return (line, "")
    }
}
